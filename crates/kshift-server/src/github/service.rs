use std::{collections::HashMap, pin::Pin, sync::Arc, time::Duration};

use chrono::{DateTime, Utc};
use contract::{v1, ApiError, GitHubService};
use domain::integration::{
    compute_freshness, GitHubConnectionState, GitHubEffectiveAccess, GitHubFreshness,
    GitHubObjectKind, GitHubPermissionDecision, GitHubPermissionReason,
};
use futures_util::Stream;
use prost::Message;
use sqlx::PgPool;
use tokio::sync::mpsc;
use tokio_stream::wrappers::ReceiverStream;
use tokio_util::sync::CancellationToken;
use tonic::{Request, Response, Status};
use uuid::Uuid;

use crate::{
    auth::{load_user, AuthenticatedUser, TokenAuthenticator},
    config::GitHubIntegrationConfig,
};

use super::{
    client::refresh_user_access_token,
    model::{
        GitHubCredentials, GitHubFetchError, GitHubFetchRequest, GitHubFetchResponse,
        GitHubRemoteConfig, GitHubSource,
    },
    repository::{self, BindingRecord, GitHubRepositoryPageData, ObjectRecord},
    secret::SecretResolver,
    sync_worker::InstallationTokenSource,
};

const PERMISSION_CACHE_TTL: Duration = Duration::from_secs(5 * 60);
const MAX_PAGE_SIZE: u32 = 100;
type RefreshLockMap = HashMap<(Uuid, String), Arc<tokio::sync::Mutex<()>>>;

/// Read-only GitHub integration service.
#[derive(Clone)]
pub struct GitHubApi {
    pool: PgPool,
    auth: TokenAuthenticator,
    source: Arc<dyn GitHubSource>,
    secrets: Arc<dyn SecretResolver>,
    token_source: Arc<dyn InstallationTokenSource>,
    config: GitHubIntegrationConfig,
    shutdown: CancellationToken,
    refresh_locks: Arc<tokio::sync::Mutex<RefreshLockMap>>,
}

impl GitHubApi {
    /// Construct the integration service adapter.
    pub fn new(
        pool: PgPool,
        auth: TokenAuthenticator,
        source: Arc<dyn GitHubSource>,
        secrets: Arc<dyn SecretResolver>,
        token_source: Arc<dyn InstallationTokenSource>,
        config: GitHubIntegrationConfig,
        shutdown: CancellationToken,
    ) -> Self {
        Self {
            pool,
            auth,
            source,
            secrets,
            token_source,
            config,
            shutdown,
            refresh_locks: Arc::new(tokio::sync::Mutex::new(HashMap::new())),
        }
    }

    async fn authenticate<T>(&self, request: &Request<T>) -> Result<AuthenticatedUser, ApiError> {
        let user_id = self.auth.authenticate_metadata(request.metadata())?;
        load_user(&self.pool, user_id).await
    }

    async fn installation_token(
        &self,
        connection: &repository::ConnectionRecord,
    ) -> Result<super::secret::SecretValue, ApiError> {
        let remote = remote_config(connection, &self.config);
        self.token_source
            .installation_token(&remote, self.secrets.clone())
            .await
            .map_err(fetch_error_to_api)
    }

    async fn authorize_binding(
        &self,
        actor: &AuthenticatedUser,
        project_id: Uuid,
        binding_id: Uuid,
        required: GitHubEffectiveAccess,
    ) -> Result<
        (
            BindingRecord,
            repository::ConnectionRecord,
            GitHubPermissionDecision,
        ),
        ApiError,
    > {
        let role =
            repository::project_role(&self.pool, actor.id, actor.is_admin, project_id).await?;
        if !role.can_read() {
            return Err(ApiError::PermissionDenied);
        }
        if required != GitHubEffectiveAccess::Read && !role.can_write() {
            return Err(ApiError::PermissionDenied);
        }
        let (binding, connection) =
            repository::load_binding_connection(&self.pool, project_id, binding_id).await?;
        if connection.state != GitHubConnectionState::Active.as_str() {
            return Err(ApiError::FailedPrecondition(
                "GitHub connection is not active".to_owned(),
            ));
        }
        let permission = self
            .verify_user_permission(actor, &binding, &connection)
            .await?;
        if !permission.allowed || !permission.effective_access.can_read() {
            return Err(ApiError::PermissionDenied);
        }
        if required == GitHubEffectiveAccess::Write
            && !matches!(
                permission.effective_access,
                GitHubEffectiveAccess::Write | GitHubEffectiveAccess::Admin
            )
        {
            return Err(ApiError::PermissionDenied);
        }
        Ok((binding, connection, permission))
    }

    async fn verify_user_permission(
        &self,
        actor: &AuthenticatedUser,
        binding: &BindingRecord,
        connection: &repository::ConnectionRecord,
    ) -> Result<GitHubPermissionDecision, ApiError> {
        let identity = repository::load_user_identity(&self.pool, actor.id, &connection.host)
            .await?
            .ok_or(ApiError::PermissionDenied)?;
        if identity.state != "active" {
            return Err(ApiError::PermissionDenied);
        }
        let now = Utc::now();
        if let Some(cache) =
            repository::load_repository_access(&self.pool, identity.id, binding.repository_uuid)
                .await?
        {
            if now - cache.checked_at
                <= chrono::Duration::from_std(PERMISSION_CACHE_TTL)
                    .unwrap_or_else(|_| chrono::Duration::minutes(5))
            {
                return Ok(GitHubPermissionDecision {
                    allowed: cache.effective_access.can_read(),
                    effective_access: cache.effective_access,
                    reason: if cache.effective_access.can_read() {
                        GitHubPermissionReason::Allowed
                    } else {
                        GitHubPermissionReason::GithubRepoDenied
                    },
                    checked_at: cache.checked_at,
                    source_version: cache.source_version,
                    github_user_id: Some(identity.github_user_id),
                });
            }
        }
        let identity = self
            .refresh_identity_if_needed(identity, connection)
            .await?;
        let user_token =
            repository::resolve_secret(self.secrets.as_ref(), &identity.access_secret_ref).await?;
        let installation_token = self.installation_token(connection).await?;
        let credentials = GitHubCredentials {
            installation_token,
            user_token: Some(user_token),
            github_login: Some(identity.login.clone()),
        };
        let remote = remote_config(connection, &self.config);
        let response = self
            .source
            .fetch(
                &remote,
                &credentials,
                GitHubFetchRequest::RepositoryPermission {
                    full_name: binding.full_name.clone(),
                    github_user_id: identity.github_user_id,
                    github_login: identity.login.clone(),
                },
            )
            .await;
        match response {
            Ok(GitHubFetchResponse::Permission(probe)) => {
                repository::cache_repository_access(
                    &self.pool,
                    identity.id,
                    binding.repository_uuid,
                    probe.effective_access,
                    probe.source_version.as_deref(),
                    now,
                )
                .await?;
                Ok(GitHubPermissionDecision {
                    allowed: probe.effective_access.can_read(),
                    effective_access: probe.effective_access,
                    reason: if probe.effective_access.can_read() {
                        GitHubPermissionReason::Allowed
                    } else {
                        GitHubPermissionReason::GithubRepoDenied
                    },
                    checked_at: now,
                    source_version: probe.source_version,
                    github_user_id: Some(probe.github_user_id),
                })
            }
            Ok(_) => Err(ApiError::Internal),
            Err(error)
                if matches!(
                    error.class,
                    domain::integration::GitHubSyncErrorClass::Unauthorized
                        | domain::integration::GitHubSyncErrorClass::Forbidden
                ) =>
            {
                Err(ApiError::PermissionDenied)
            }
            Err(error) if error.retryable() => Err(ApiError::FailedPrecondition(
                "permission_unverified".to_owned(),
            )),
            Err(error) => Err(fetch_error_to_api(error)),
        }
    }

    async fn refresh_identity_if_needed(
        &self,
        identity: repository::UserIdentityRecord,
        connection: &repository::ConnectionRecord,
    ) -> Result<repository::UserIdentityRecord, ApiError> {
        if identity.access_expires_at > Utc::now() + chrono::Duration::seconds(30) {
            return Ok(identity);
        }
        let key = (identity.user_id, connection.host.clone());
        let lock = {
            let mut locks = self.refresh_locks.lock().await;
            locks
                .entry(key)
                .or_insert_with(|| Arc::new(tokio::sync::Mutex::new(())))
                .clone()
        };
        let _guard = lock.lock().await;
        let latest = repository::load_user_identity(&self.pool, identity.user_id, &connection.host)
            .await?
            .ok_or(ApiError::PermissionDenied)?;
        if latest.refresh_generation != identity.refresh_generation {
            return Ok(latest);
        }
        if latest.access_expires_at > Utc::now() + chrono::Duration::seconds(30) {
            return Ok(latest);
        }
        let refresh_token =
            repository::resolve_secret(self.secrets.as_ref(), &latest.refresh_secret_ref).await?;
        let client_secret =
            repository::resolve_secret(self.secrets.as_ref(), &connection.client_secret_ref)
                .await?;
        let refreshed = match refresh_user_access_token(
            &connection.web_base,
            &connection.client_id,
            client_secret.as_str(),
            refresh_token.as_str(),
            self.config.request_timeout,
            &self.config.user_agent,
        )
        .await
        {
            Ok(refreshed) => refreshed,
            Err(_) => {
                repository::mark_user_reauth_required(&self.pool, latest.id).await?;
                return Err(ApiError::PermissionDenied);
            }
        };
        self.secrets
            .replace(&latest.access_secret_ref, refreshed.access_token.as_str())
            .await
            .map_err(|_| ApiError::Internal)?;
        if let Some(refresh_token) = refreshed.refresh_token.as_ref() {
            self.secrets
                .replace(&latest.refresh_secret_ref, refresh_token.as_str())
                .await
                .map_err(|_| ApiError::Internal)?;
        }
        let granted_permissions = refreshed
            .scope
            .as_deref()
            .map(|scope| serde_json::json!({ "scope": scope }))
            .unwrap_or_else(|| serde_json::json!({}));
        repository::update_user_token_metadata(
            &self.pool,
            latest.id,
            refreshed.access_expires_at,
            refreshed.refresh_expires_at,
            &granted_permissions,
            latest.refresh_generation,
        )
        .await?;
        repository::load_user_identity(&self.pool, identity.user_id, &connection.host)
            .await?
            .ok_or(ApiError::PermissionDenied)
    }
}

#[tonic::async_trait]
impl GitHubService for GitHubApi {
    async fn configure_git_hub_connection(
        &self,
        request: Request<v1::ConfigureGitHubConnectionRequest>,
    ) -> Result<Response<v1::ConfigureGitHubConnectionResponse>, Status> {
        let actor = self
            .authenticate(&request)
            .await
            .map_err(|e| e.to_status())?;
        if !actor.is_admin {
            return Err(ApiError::PermissionDenied.to_status());
        }
        let input = request.into_inner();
        validate_https_base(&input.web_base, "web_base")?;
        validate_https_base(&input.rest_base, "rest_base")?;
        validate_https_base(&input.graphql_url, "graphql_url")?;
        if input.host.trim().is_empty() || input.app_id <= 0 || input.installation_id <= 0 {
            return Err(ApiError::InvalidArgument(
                "host, app_id and installation_id are required".to_owned(),
            )
            .to_status());
        }
        if input.client_id.trim().is_empty()
            || input.app_private_key_ref.trim().is_empty()
            || input.client_secret_ref.trim().is_empty()
        {
            return Err(ApiError::InvalidArgument(
                "client_id and secret references are required".to_owned(),
            )
            .to_status());
        }
        let connection_id = input.connection_id.as_deref().map(parse_uuid).transpose()?;
        let connection = repository::configure_connection(
            &self.pool,
            actor.id,
            connection_id,
            input.host.trim(),
            input.web_base.trim(),
            input.rest_base.trim(),
            input.graphql_url.trim(),
            input.app_id,
            &input.client_id,
            input.installation_id,
            &input.app_private_key_ref,
            &input.client_secret_ref,
            input.webhook_secret_ref.as_deref(),
            &input.provider_version,
            &input.capability_profile,
        )
        .await
        .map_err(|e| e.to_status())?;
        let remote = remote_config(&connection, &self.config);
        if let Ok(token) = self
            .token_source
            .installation_token(&remote, self.secrets.clone())
            .await
        {
            let credentials = GitHubCredentials {
                installation_token: token,
                user_token: None,
                github_login: None,
            };
            if self
                .source
                .fetch(
                    &remote,
                    &credentials,
                    GitHubFetchRequest::InstallationRepositories {
                        cursor: None,
                        limit: 1,
                    },
                )
                .await
                .is_ok()
            {
                repository::activate_connection(&self.pool, connection.id)
                    .await
                    .map_err(|e| e.to_status())?;
            }
        }
        Ok(Response::new(v1::ConfigureGitHubConnectionResponse {
            connection: Some(connection_to_proto(&connection, connection.state.as_str())),
        }))
    }

    async fn register_git_hub_user_authorization(
        &self,
        request: Request<v1::RegisterGitHubUserAuthorizationRequest>,
    ) -> Result<Response<v1::RegisterGitHubUserAuthorizationResponse>, Status> {
        let actor = self
            .authenticate(&request)
            .await
            .map_err(|e| e.to_status())?;
        let input = request.into_inner();
        let connection_id = parse_uuid(&input.connection_id)?;
        if !input.access_secret_ref.starts_with("envelope:")
            || !input.refresh_secret_ref.starts_with("envelope:")
            || input.login.trim().is_empty()
            || input.github_user_id <= 0
        {
            return Err(ApiError::InvalidArgument(
                "user authorization must provide identity and envelope: secret references"
                    .to_owned(),
            )
            .to_status());
        }
        let access_expires_at = parse_timestamp(
            input
                .access_expires_at
                .as_ref()
                .ok_or_else(|| {
                    ApiError::InvalidArgument("access_expires_at is required".to_owned())
                })
                .map_err(|e| e.to_status())?,
        )?;
        if access_expires_at <= Utc::now() {
            return Err(ApiError::InvalidArgument(
                "access_expires_at must be in the future".to_owned(),
            )
            .to_status());
        }
        let granted_permissions: serde_json::Value =
            serde_json::from_str(if input.granted_permissions_json.trim().is_empty() {
                "{}"
            } else {
                &input.granted_permissions_json
            })
            .map_err(|_| {
                ApiError::InvalidArgument("granted_permissions_json is invalid".to_owned())
                    .to_status()
            })?;
        let identity = repository::register_user_identity(
            &self.pool,
            actor.id,
            connection_id,
            input.github_user_id,
            &input.login,
            &input.access_secret_ref,
            &input.refresh_secret_ref,
            access_expires_at,
            input
                .refresh_expires_at
                .as_ref()
                .map(parse_timestamp)
                .transpose()?,
            &granted_permissions,
        )
        .await
        .map_err(|e| e.to_status())?;
        Ok(Response::new(v1::RegisterGitHubUserAuthorizationResponse {
            github_user_id: identity.github_user_id.to_string(),
            login: identity.login,
            state: identity.state,
            checked_at: Some(timestamp(Utc::now())),
        }))
    }

    async fn list_git_hub_repositories(
        &self,
        request: Request<v1::ListGitHubRepositoriesRequest>,
    ) -> Result<Response<v1::ListGitHubRepositoriesResponse>, Status> {
        let actor = self
            .authenticate(&request)
            .await
            .map_err(|e| e.to_status())?;
        if !actor.is_admin {
            return Err(ApiError::PermissionDenied.to_status());
        }
        let input = request.into_inner();
        let connection_id = parse_uuid(&input.connection_id)?;
        let connection = repository::load_connection(&self.pool, connection_id)
            .await
            .map_err(|e| e.to_status())?;
        let token = self
            .installation_token(&connection)
            .await
            .map_err(|e| e.to_status())?;
        let credentials = GitHubCredentials {
            installation_token: token,
            user_token: None,
            github_login: None,
        };
        let remote = remote_config(&connection, &self.config);
        let response = self
            .source
            .fetch(
                &remote,
                &credentials,
                GitHubFetchRequest::InstallationRepositories {
                    cursor: input.page_token,
                    limit: page_size(input.page_size),
                },
            )
            .await
            .map_err(|error| fetch_error_to_api(error).to_status())?;
        let GitHubFetchResponse::Repositories(page) = response else {
            return Err(ApiError::Internal.to_status());
        };
        Ok(Response::new(v1::ListGitHubRepositoriesResponse {
            repositories: page.repositories.iter().map(repository_to_proto).collect(),
            next_page_token: page.next_cursor,
        }))
    }

    async fn list_git_hub_bindings(
        &self,
        request: Request<v1::ListGitHubBindingsRequest>,
    ) -> Result<Response<v1::ListGitHubBindingsResponse>, Status> {
        let actor = self
            .authenticate(&request)
            .await
            .map_err(|e| e.to_status())?;
        let project_id = parse_uuid(&request.get_ref().project_id)?;
        repository::project_role(&self.pool, actor.id, actor.is_admin, project_id)
            .await
            .map_err(|e| e.to_status())?;
        let bindings = repository::list_bindings(&self.pool, project_id)
            .await
            .map_err(|e| e.to_status())?;
        let permission = if let Some(binding) = bindings.first() {
            let connection = repository::load_connection(&self.pool, binding.connection_id)
                .await
                .map_err(|e| e.to_status())?;
            self.verify_user_permission(&actor, binding, &connection)
                .await
                .map_err(|e| e.to_status())?
        } else {
            GitHubPermissionDecision {
                allowed: true,
                effective_access: GitHubEffectiveAccess::Read,
                reason: GitHubPermissionReason::Allowed,
                checked_at: Utc::now(),
                source_version: None,
                github_user_id: None,
            }
        };
        Ok(Response::new(v1::ListGitHubBindingsResponse {
            bindings: bindings
                .iter()
                .map(|binding| binding_to_proto(binding, &self.config))
                .collect(),
            permission: Some(permission_to_proto(&permission)),
        }))
    }

    async fn bind_git_hub_repository(
        &self,
        request: Request<v1::BindGitHubRepositoryRequest>,
    ) -> Result<Response<v1::BindGitHubRepositoryResponse>, Status> {
        let actor = self
            .authenticate(&request)
            .await
            .map_err(|e| e.to_status())?;
        let input = request.into_inner();
        let project_id = parse_uuid(&input.project_id)?;
        let role = repository::project_role(&self.pool, actor.id, actor.is_admin, project_id)
            .await
            .map_err(|e| e.to_status())?;
        if !role.can_manage_members() {
            return Err(ApiError::PermissionDenied.to_status());
        }
        let connection_id = parse_uuid(&input.connection_id)?;
        let connection = repository::load_connection(&self.pool, connection_id)
            .await
            .map_err(|e| e.to_status())?;
        let token = self
            .installation_token(&connection)
            .await
            .map_err(|e| e.to_status())?;
        let credentials = GitHubCredentials {
            installation_token: token,
            user_token: None,
            github_login: None,
        };
        let remote = remote_config(&connection, &self.config);
        let mut cursor = None;
        let mut selected = None;
        for _ in 0..100 {
            let response = self
                .source
                .fetch(
                    &remote,
                    &credentials,
                    GitHubFetchRequest::InstallationRepositories {
                        cursor: cursor.clone(),
                        limit: 100,
                    },
                )
                .await
                .map_err(|error| fetch_error_to_api(error).to_status())?;
            let GitHubFetchResponse::Repositories(page) = response else {
                return Err(ApiError::Internal.to_status());
            };
            selected = page
                .repositories
                .into_iter()
                .find(|repository| repository.repository_id == input.repository_id);
            if selected.is_some() || page.exhausted || page.next_cursor.is_none() {
                break;
            }
            cursor = page.next_cursor;
        }
        let repository = selected
            .ok_or_else(|| {
                ApiError::NotFound(
                    "GitHub repository is not available to this installation".to_owned(),
                )
            })
            .map_err(|e| e.to_status())?;
        let metadata =
            serde_json::to_value(&repository).map_err(|_| ApiError::Internal.to_status())?;
        let binding = repository::bind_repository(
            &self.pool,
            actor.id,
            project_id,
            connection_id,
            &GitHubRepositoryPageData {
                repository_id: repository.repository_id,
                full_name: repository.full_name,
                visibility: repository.visibility,
                default_branch: repository.default_branch,
                archived: repository.archived,
                source_url: repository.source_url,
                external_updated_at: repository.external_updated_at,
                metadata,
            },
        )
        .await
        .map_err(|e| e.to_status())?;
        Ok(Response::new(v1::BindGitHubRepositoryResponse {
            binding: Some(binding_to_proto(&binding, &self.config)),
        }))
    }

    #[allow(clippy::result_large_err)]
    async fn list_git_hub_objects(
        &self,
        request: Request<v1::ListGitHubObjectsRequest>,
    ) -> Result<Response<v1::ListGitHubObjectsResponse>, Status> {
        let actor = self
            .authenticate(&request)
            .await
            .map_err(|e| e.to_status())?;
        let input = request.into_inner();
        let project_id = parse_uuid(&input.project_id)?;
        let binding_id = input.binding_id.as_deref().map(parse_uuid).transpose()?;
        let binding = repository::load_binding(&self.pool, project_id, binding_id)
            .await
            .map_err(|e| e.to_status())?;
        let (_binding, _connection, permission) = self
            .authorize_binding(&actor, project_id, binding.id, GitHubEffectiveAccess::Read)
            .await
            .map_err(|e| e.to_status())?;
        let limit = page_size(input.page_size);
        let offset = input
            .page_token
            .as_deref()
            .unwrap_or("0")
            .parse::<i64>()
            .map_err(|_| {
                ApiError::InvalidArgument("page_token is invalid".to_owned()).to_status()
            })?;
        let kinds = input
            .kinds
            .iter()
            .map(|kind| object_kind_from_proto(*kind))
            .collect::<Result<Vec<_>, _>>()?;
        let objects = repository::list_objects(
            &self.pool,
            project_id,
            Some(binding.id),
            &kinds,
            input.include_tombstoned,
            i64::from(limit),
            offset,
        )
        .await
        .map_err(|e| e.to_status())?;
        Ok(Response::new(v1::ListGitHubObjectsResponse {
            objects: objects
                .iter()
                .map(|object| object_to_proto(object, effective_freshness(&binding, &self.config)))
                .collect(),
            next_page_token: (objects.len() == limit as usize)
                .then(|| (offset + i64::from(limit)).to_string()),
            permission: Some(permission_to_proto(&permission)),
        }))
    }

    async fn get_git_hub_source_document(
        &self,
        request: Request<v1::GetGitHubSourceDocumentRequest>,
    ) -> Result<Response<v1::GetGitHubSourceDocumentResponse>, Status> {
        let actor = self
            .authenticate(&request)
            .await
            .map_err(|e| e.to_status())?;
        let input = request.into_inner();
        let project_id = parse_uuid(&input.project_id)?;
        let object_id = parse_uuid(&input.object_id)?;
        let object = repository::load_object(&self.pool, project_id, object_id)
            .await
            .map_err(|e| e.to_status())?;
        let (binding, connection, permission) = self
            .authorize_binding(
                &actor,
                project_id,
                object.binding_id,
                GitHubEffectiveAccess::Read,
            )
            .await
            .map_err(|e| e.to_status())?;
        let installation_token = self
            .installation_token(&connection)
            .await
            .map_err(|e| e.to_status())?;
        let identity = repository::load_user_identity(&self.pool, actor.id, &connection.host)
            .await
            .map_err(|e| e.to_status())?
            .ok_or_else(|| ApiError::PermissionDenied.to_status())?;
        let user_token =
            repository::resolve_secret(self.secrets.as_ref(), &identity.access_secret_ref)
                .await
                .map_err(|e| e.to_status())?;
        let credentials = GitHubCredentials {
            installation_token,
            user_token: Some(user_token),
            github_login: Some(identity.login),
        };
        let remote = remote_config(&connection, &self.config);
        let kind =
            GitHubObjectKind::parse(&object.kind).ok_or_else(|| ApiError::Internal.to_status())?;
        let object_number = object
            .metadata
            .get("number")
            .and_then(serde_json::Value::as_u64);
        let fetch = self
            .source
            .fetch(
                &remote,
                &credentials,
                GitHubFetchRequest::SourceDocument {
                    full_name: binding.full_name.clone(),
                    kind,
                    external_object_id: object.external_object_id.clone(),
                    object_number,
                    cursor: input.comment_page_token.clone(),
                    limit: page_size(input.comment_page_size),
                },
            )
            .await;
        let document = match fetch {
            Ok(GitHubFetchResponse::SourceDocument(document)) => {
                repository::store_source_document(
                    &self.pool,
                    project_id,
                    &object,
                    &document.body_markdown,
                    document.body_is_truncated,
                    &document.comments,
                    self.retention_days(),
                )
                .await
                .map_err(|e| e.to_status())?;
                document
            }
            Ok(_) => return Err(ApiError::Internal.to_status()),
            Err(error) if error.retryable() => {
                let stored = repository::load_source_document(&self.pool, object.id)
                    .await
                    .map_err(|e| e.to_status())?;
                let Some(stored) = stored else {
                    return Err(fetch_error_to_api(error).to_status());
                };
                let comments = repository::load_comments(
                    &self.pool,
                    object.id,
                    i64::from(page_size(input.comment_page_size)),
                    input
                        .comment_page_token
                        .as_deref()
                        .unwrap_or("0")
                        .parse()
                        .unwrap_or(0),
                )
                .await
                .map_err(|e| e.to_status())?;
                return Ok(Response::new(v1::GetGitHubSourceDocumentResponse {
                    object: Some(object_to_proto(
                        &object,
                        effective_freshness(&binding, &self.config),
                    )),
                    body_markdown: stored.body_markdown,
                    body_is_truncated: stored.is_truncated,
                    comments: comments.iter().map(comment_to_proto).collect(),
                    next_comment_page_token: None,
                    permission: Some(permission_to_proto(&permission)),
                }));
            }
            Err(error) => return Err(fetch_error_to_api(error).to_status()),
        };
        Ok(Response::new(v1::GetGitHubSourceDocumentResponse {
            object: Some(object_to_proto(
                &object,
                effective_freshness(&binding, &self.config),
            )),
            body_markdown: document.body_markdown,
            body_is_truncated: document.body_is_truncated,
            comments: document
                .comments
                .iter()
                .map(source_comment_to_proto)
                .collect(),
            next_comment_page_token: document.next_cursor,
            permission: Some(permission_to_proto(&permission)),
        }))
    }

    async fn get_git_hub_sync_status(
        &self,
        request: Request<v1::GetGitHubSyncStatusRequest>,
    ) -> Result<Response<v1::GetGitHubSyncStatusResponse>, Status> {
        let actor = self
            .authenticate(&request)
            .await
            .map_err(|e| e.to_status())?;
        let input = request.into_inner();
        let project_id = parse_uuid(&input.project_id)?;
        let binding_id = parse_uuid(&input.binding_id)?;
        let (binding, _connection, _permission) = self
            .authorize_binding(&actor, project_id, binding_id, GitHubEffectiveAccess::Read)
            .await
            .map_err(|e| e.to_status())?;
        let rate_limit = repository::load_rate_limit(&self.pool, binding.connection_id)
            .await
            .map_err(|e| e.to_status())?;
        let scan_generation_value = sqlx::query_scalar::<_, i64>(
            "SELECT scan_generation FROM kshift.github_sync_state WHERE binding_id = $1",
        )
        .bind(binding.id)
        .fetch_one(&self.pool)
        .await
        .map_err(|_| ApiError::Internal.to_status())?;
        let scan_generation =
            u64::try_from(scan_generation_value).map_err(|_| ApiError::Internal.to_status())?;
        Ok(Response::new(v1::GetGitHubSyncStatusResponse {
            binding: Some(binding_to_proto(&binding, &self.config)),
            rate_limit: rate_limit.map(|(remaining, reset_at, retry_after_seconds)| {
                v1::GitHubRateLimit {
                    remaining,
                    reset_at: reset_at.map(timestamp),
                    retry_after_seconds,
                }
            }),
            scan_generation,
        }))
    }

    async fn trigger_git_hub_reconcile(
        &self,
        request: Request<v1::TriggerGitHubReconcileRequest>,
    ) -> Result<Response<v1::TriggerGitHubReconcileResponse>, Status> {
        let actor = self
            .authenticate(&request)
            .await
            .map_err(|e| e.to_status())?;
        let input = request.into_inner();
        let project_id = parse_uuid(&input.project_id)?;
        let binding_id = parse_uuid(&input.binding_id)?;
        let role = repository::project_role(&self.pool, actor.id, actor.is_admin, project_id)
            .await
            .map_err(|e| e.to_status())?;
        if !role.can_write() {
            return Err(ApiError::PermissionDenied.to_status());
        }
        self.authorize_binding(&actor, project_id, binding_id, GitHubEffectiveAccess::Read)
            .await
            .map_err(|e| e.to_status())?;
        let scan_generation = repository::queue_reconcile(&self.pool, binding_id)
            .await
            .map_err(|e| e.to_status())?;
        Ok(Response::new(v1::TriggerGitHubReconcileResponse {
            binding_id: binding_id.to_string(),
            scan_generation,
            already_running: false,
        }))
    }

    type WatchGitHubChangesStream =
        Pin<Box<dyn Stream<Item = Result<v1::WatchGitHubChangesResponse, Status>> + Send>>;

    async fn watch_git_hub_changes(
        &self,
        request: Request<v1::WatchGitHubChangesRequest>,
    ) -> Result<Response<Self::WatchGitHubChangesStream>, Status> {
        let actor = self
            .authenticate(&request)
            .await
            .map_err(|e| e.to_status())?;
        let input = request.into_inner();
        let project_id = parse_uuid(&input.project_id)?;
        let binding_id = parse_uuid(&input.binding_id)?;
        self.authorize_binding(&actor, project_id, binding_id, GitHubEffectiveAccess::Read)
            .await
            .map_err(|e| e.to_status())?;
        let (tx, rx) = mpsc::channel(32);
        let pool = self.pool.clone();
        let shutdown = self.shutdown.clone();
        let mut revision = input.since_revision;
        tokio::spawn(async move {
            let mut interval = tokio::time::interval(Duration::from_secs(1));
            interval.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
            loop {
                tokio::select! {
                    _ = shutdown.cancelled() => return,
                    _ = tx.closed() => return,
                    _ = interval.tick() => {
                        match repository::load_projection_events(&pool, binding_id, revision, 128).await {
                            Ok(events) => {
                                for (event_revision, _, payload) in events {
                                    let event = match v1::GitHubProjectionEvent::decode(payload.as_slice()) {
                                        Ok(event) => event,
                                        Err(_) => {
                                            let _ = tx.send(Ok(v1::WatchGitHubChangesResponse {
                                                payload: Some(v1::watch_git_hub_changes_response::Payload::ResetRequired(v1::ResetRequired {
                                                    current_revision: event_revision,
                                                    reason: "corrupt_stream".to_owned(),
                                                    minimum_retained_revision: event_revision,
                                                })),
                                            })).await;
                                            return;
                                        }
                                    };
                                    revision = event_revision;
                                    if tx.send(Ok(v1::WatchGitHubChangesResponse {
                                        payload: Some(v1::watch_git_hub_changes_response::Payload::Event(event)),
                                    })).await.is_err() {
                                        return;
                                    }
                                }
                                match repository::projection_revision(&pool, binding_id).await {
                                    Ok(current) if current == revision => {
                                        let _ = tx.send(Ok(v1::WatchGitHubChangesResponse {
                                            payload: Some(v1::watch_git_hub_changes_response::Payload::Heartbeat(v1::Heartbeat {
                                                project_revision: current,
                                                sent_at: Some(timestamp(Utc::now())),
                                            })),
                                        })).await;
                                    }
                                    Ok(current) if current > revision + 1 && revision > 0 => {
                                        let _ = tx.send(Ok(v1::WatchGitHubChangesResponse {
                                            payload: Some(v1::watch_git_hub_changes_response::Payload::ResetRequired(v1::ResetRequired {
                                                current_revision: current,
                                                reason: "retention_gap".to_owned(),
                                                minimum_retained_revision: current,
                                            })),
                                        })).await;
                                        return;
                                    }
                                    Ok(_) => {}
                                    Err(_) => return,
                                }
                            }
                            Err(_) => return,
                        }
                    }
                }
            }
        });
        Ok(Response::new(Box::pin(ReceiverStream::new(rx))))
    }
}

impl GitHubApi {
    fn retention_days(&self) -> i32 {
        7
    }
}

fn remote_config(
    connection: &repository::ConnectionRecord,
    config: &GitHubIntegrationConfig,
) -> GitHubRemoteConfig {
    GitHubRemoteConfig {
        host: connection.host.clone(),
        web_base: connection.web_base.clone(),
        rest_base: connection.rest_base.clone(),
        graphql_url: connection.graphql_url.clone(),
        app_id: connection.app_id,
        client_id: connection.client_id.clone(),
        installation_id: connection.installation_id,
        app_private_key_ref: connection.app_private_key_ref.clone(),
        user_agent: config.user_agent.clone(),
        capability_profile: connection.capability_profile.clone(),
    }
}

#[allow(clippy::result_large_err)]
fn validate_https_base(value: &str, field: &str) -> Result<(), Status> {
    if !value.starts_with("https://")
        || value.contains('@')
        || value.contains(char::is_whitespace)
        || value.len() > 2048
    {
        return Err(
            ApiError::InvalidArgument(format!("{field} must be a bounded HTTPS base URL"))
                .to_status(),
        );
    }
    Ok(())
}

fn fetch_error_to_api(error: GitHubFetchError) -> ApiError {
    match error.class {
        domain::integration::GitHubSyncErrorClass::Unauthorized
        | domain::integration::GitHubSyncErrorClass::Forbidden => ApiError::PermissionDenied,
        domain::integration::GitHubSyncErrorClass::NotFound => ApiError::NotFound(error.message),
        domain::integration::GitHubSyncErrorClass::RateLimited
        | domain::integration::GitHubSyncErrorClass::Transient => {
            ApiError::Unavailable(error.message)
        }
        domain::integration::GitHubSyncErrorClass::InvalidResponse => {
            ApiError::FailedPrecondition(error.message)
        }
        domain::integration::GitHubSyncErrorClass::Unknown => ApiError::Internal,
    }
}

fn page_size(value: u32) -> u32 {
    if value == 0 {
        50
    } else {
        value.min(MAX_PAGE_SIZE)
    }
}

fn effective_freshness(
    binding: &BindingRecord,
    config: &GitHubIntegrationConfig,
) -> GitHubFreshness {
    GitHubFreshness::parse(&binding.freshness).map_or(GitHubFreshness::Error, |state| {
        compute_freshness(
            state,
            binding.last_success_at,
            Utc::now(),
            chrono::Duration::from_std(config.freshness_budget)
                .unwrap_or_else(|_| chrono::Duration::minutes(10)),
        )
    })
}

#[allow(clippy::result_large_err)]
fn parse_uuid(value: &str) -> Result<Uuid, Status> {
    Uuid::parse_str(value)
        .map_err(|_| ApiError::InvalidArgument("identifier must be a UUID".to_owned()).to_status())
}

#[allow(clippy::result_large_err)]
fn parse_timestamp(value: &prost_types::Timestamp) -> Result<DateTime<Utc>, Status> {
    DateTime::from_timestamp(value.seconds, u32::try_from(value.nanos).unwrap_or(0))
        .ok_or_else(|| ApiError::InvalidArgument("timestamp is invalid".to_owned()).to_status())
}

fn timestamp(value: DateTime<Utc>) -> prost_types::Timestamp {
    prost_types::Timestamp {
        seconds: value.timestamp(),
        nanos: value.timestamp_subsec_nanos() as i32,
    }
}

#[allow(clippy::result_large_err)]
fn object_kind_from_proto(value: i32) -> Result<GitHubObjectKind, Status> {
    match v1::GitHubObjectKind::try_from(value) {
        Ok(v1::GitHubObjectKind::Issue) => Ok(GitHubObjectKind::Issue),
        Ok(v1::GitHubObjectKind::Discussion) => Ok(GitHubObjectKind::Discussion),
        Ok(v1::GitHubObjectKind::PullRequest) => Ok(GitHubObjectKind::PullRequest),
        Ok(v1::GitHubObjectKind::Commit) => Ok(GitHubObjectKind::Commit),
        Ok(v1::GitHubObjectKind::Review) => Ok(GitHubObjectKind::Review),
        Ok(v1::GitHubObjectKind::CheckRun) => Ok(GitHubObjectKind::CheckRun),
        Ok(v1::GitHubObjectKind::Repository) | Ok(v1::GitHubObjectKind::Unspecified) | Err(_) => {
            Err(ApiError::InvalidArgument("GitHub object kind is invalid".to_owned()).to_status())
        }
    }
}

fn object_kind_to_proto(value: &str) -> v1::GitHubObjectKind {
    match value {
        "repository" => v1::GitHubObjectKind::Repository,
        "issue" => v1::GitHubObjectKind::Issue,
        "discussion" => v1::GitHubObjectKind::Discussion,
        "pull_request" => v1::GitHubObjectKind::PullRequest,
        "commit" => v1::GitHubObjectKind::Commit,
        "review" => v1::GitHubObjectKind::Review,
        "check_run" => v1::GitHubObjectKind::CheckRun,
        _ => v1::GitHubObjectKind::Unspecified,
    }
}

fn freshness_to_proto(value: &str) -> v1::GitHubFreshness {
    match value {
        "backfilling" => v1::GitHubFreshness::Backfilling,
        "fresh" => v1::GitHubFreshness::Fresh,
        "stale" => v1::GitHubFreshness::Stale,
        "unauthorized" => v1::GitHubFreshness::Unauthorized,
        "error" => v1::GitHubFreshness::Error,
        "disabled" => v1::GitHubFreshness::Disabled,
        _ => v1::GitHubFreshness::Unspecified,
    }
}

fn visibility_to_proto(value: &str) -> v1::GitHubObjectVisibility {
    match value {
        "visible" => v1::GitHubObjectVisibility::Visible,
        "inaccessible" => v1::GitHubObjectVisibility::Inaccessible,
        "deleted" => v1::GitHubObjectVisibility::Deleted,
        _ => v1::GitHubObjectVisibility::Unknown,
    }
}

fn connection_to_proto(
    connection: &repository::ConnectionRecord,
    state: &str,
) -> v1::GitHubConnection {
    v1::GitHubConnection {
        connection_id: connection.id.to_string(),
        host: connection.host.clone(),
        state: match state {
            "active" => v1::GitHubConnectionState::Active,
            "unauthorized" => v1::GitHubConnectionState::Unauthorized,
            "disabled" => v1::GitHubConnectionState::Disabled,
            "error" => v1::GitHubConnectionState::Error,
            _ => v1::GitHubConnectionState::Configuring,
        } as i32,
        app_id: connection.app_id,
        installation_id: connection.installation_id,
        provider_version: connection.provider_version.clone(),
        capability_profile: connection.capability_profile.clone(),
        client_id: connection.client_id.clone(),
    }
}

fn repository_to_proto(
    repository: &super::model::GitHubRepositoryData,
) -> v1::GitHubRepositorySummary {
    v1::GitHubRepositorySummary {
        repository_id: repository.repository_id,
        full_name: repository.full_name.clone(),
        visibility: repository.visibility.clone(),
        default_branch: repository.default_branch.clone(),
        archived: repository.archived,
        source_url: repository.source_url.clone(),
        external_updated_at: repository.external_updated_at.map(timestamp),
        last_synced_at: None,
    }
}

fn binding_to_proto(
    binding: &BindingRecord,
    config: &GitHubIntegrationConfig,
) -> v1::GitHubBinding {
    v1::GitHubBinding {
        binding_id: binding.id.to_string(),
        project_id: binding.project_id.to_string(),
        connection_id: binding.connection_id.to_string(),
        repository: Some(v1::GitHubRepositorySummary {
            repository_id: binding.repository_id,
            full_name: binding.full_name.clone(),
            visibility: binding.visibility.clone(),
            default_branch: binding.default_branch.clone(),
            archived: binding.archived,
            source_url: binding.source_url.clone(),
            external_updated_at: None,
            last_synced_at: binding.last_success_at.map(timestamp),
        }),
        role: "read".to_owned(),
        is_primary: true,
        freshness: freshness_to_proto(effective_freshness(binding, config).as_str()) as i32,
        projection_revision: binding.projection_revision,
        version: binding.version,
        last_success_at: binding.last_success_at.map(timestamp),
        last_attempt_at: binding.last_attempt_at.map(timestamp),
        next_poll_at: binding.next_poll_at.map(timestamp),
        error_class: binding.error_class.clone(),
        error_summary: binding.error_summary.clone(),
    }
}

fn object_to_proto(object: &ObjectRecord, freshness: GitHubFreshness) -> v1::GitHubObject {
    v1::GitHubObject {
        object_id: object.id.to_string(),
        binding_id: object.binding_id.to_string(),
        kind: object_kind_to_proto(&object.kind) as i32,
        external_object_id: object.external_object_id.clone(),
        parent_external_object_id: object.parent_external_object_id.clone(),
        source_version: object.source_version.clone(),
        title: object.title.clone(),
        workflow_state: object.workflow_state.clone(),
        author_login: object.author_login.clone(),
        source_url: object.source_url.clone(),
        external_updated_at: object.external_updated_at.map(timestamp),
        last_synced_at: Some(timestamp(object.last_synced_at)),
        freshness: freshness_to_proto(freshness.as_str()) as i32,
        metadata_json: object.metadata.to_string(),
        is_truncated: object.is_truncated,
        visibility: visibility_to_proto(&object.visibility) as i32,
        tombstoned_at: object.tombstoned_at.map(timestamp),
    }
}

fn comment_to_proto(comment: &repository::CommentRecord) -> v1::GitHubSourceComment {
    v1::GitHubSourceComment {
        comment_id: comment.id.to_string(),
        external_comment_id: comment.external_comment_id.clone(),
        parent_external_comment_id: comment.parent_external_comment_id.clone(),
        author_login: comment.author_login.clone(),
        body_markdown: comment.body_markdown.clone(),
        is_truncated: comment.is_truncated,
        source_created_at: comment.source_created_at.map(timestamp),
        source_updated_at: comment.source_updated_at.map(timestamp),
        provider_position: comment.provider_position,
    }
}

fn source_comment_to_proto(
    comment: &super::model::GitHubSourceCommentData,
) -> v1::GitHubSourceComment {
    v1::GitHubSourceComment {
        comment_id: Uuid::new_v5(&Uuid::NAMESPACE_OID, comment.external_comment_id.as_bytes())
            .to_string(),
        external_comment_id: comment.external_comment_id.clone(),
        parent_external_comment_id: comment.parent_external_comment_id.clone(),
        author_login: comment.author_login.clone(),
        body_markdown: comment.body_markdown.clone(),
        is_truncated: comment.is_truncated,
        source_created_at: comment.source_created_at.map(timestamp),
        source_updated_at: comment.source_updated_at.map(timestamp),
        provider_position: comment.provider_position,
    }
}

fn permission_to_proto(permission: &GitHubPermissionDecision) -> v1::GitHubPermissionInfo {
    v1::GitHubPermissionInfo {
        allowed: permission.allowed,
        effective_access: match permission.effective_access {
            GitHubEffectiveAccess::None => v1::GitHubEffectiveAccess::None,
            GitHubEffectiveAccess::Read => v1::GitHubEffectiveAccess::Read,
            GitHubEffectiveAccess::Write => v1::GitHubEffectiveAccess::Write,
            GitHubEffectiveAccess::Admin => v1::GitHubEffectiveAccess::Admin,
        } as i32,
        reason: match permission.reason {
            GitHubPermissionReason::Allowed => v1::GitHubPermissionReason::Allowed,
            GitHubPermissionReason::KshiftProjectDenied => {
                v1::GitHubPermissionReason::KshiftProjectDenied
            }
            GitHubPermissionReason::GithubRepoDenied => {
                v1::GitHubPermissionReason::GithubRepoDenied
            }
            GitHubPermissionReason::AppPermissionDenied => {
                v1::GitHubPermissionReason::AppPermissionDenied
            }
            GitHubPermissionReason::AuthorizationMissing => {
                v1::GitHubPermissionReason::AuthorizationMissing
            }
            GitHubPermissionReason::PermissionUnverified => {
                v1::GitHubPermissionReason::PermissionUnverified
            }
            GitHubPermissionReason::ConnectionUnauthorized => {
                v1::GitHubPermissionReason::ConnectionUnauthorized
            }
        } as i32,
        checked_at: Some(timestamp(permission.checked_at)),
        source_version: permission.source_version.clone(),
        github_user_id: permission.github_user_id,
    }
}
