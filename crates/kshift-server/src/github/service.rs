use std::{
    collections::{HashMap, HashSet},
    pin::Pin,
    sync::Arc,
    time::Duration,
};

use async_trait::async_trait;
use chrono::{DateTime, Utc};
use contract::{
    operation_to_proto, parse_github_mutation, project_to_proto, reset_reason_to_string, v1,
    ApiError, GitHubService,
};
use domain::github_write::{GitHubMutation, GitHubOperation};
use domain::integration::{
    compute_freshness, GitHubConnectionState, GitHubEffectiveAccess, GitHubFreshness,
    GitHubObjectKind, GitHubPermissionDecision, GitHubPermissionReason,
};
use futures_util::{Stream, StreamExt};
use prost::Message;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};
use sqlx::PgPool;
use tokio::sync::mpsc;
use tokio_stream::wrappers::ReceiverStream;
use tokio_util::sync::CancellationToken;
use tonic::{Request, Response, Status};
use uuid::Uuid;

use crate::{
    auth::{load_user, AuthenticatedUser, TokenAuthenticator},
    config::GitHubIntegrationConfig,
    core_api::{CoreError, ExecutionContext},
    core_github_api::{
        CoreGitHubApi, GitHubCapability, GitHubCoreAuthorization, GitHubCoreGrant,
        GitHubCoreTarget, GitHubProjectionChange, GitHubProjectionEvent, GitHubWatchEvent,
        GitHubWatchRequest, GitHubWatchReset, GitHubWatchStream, GITHUB_WATCH_CHANNEL_CAPACITY,
        GITHUB_WATCH_POLL_INTERVAL, MAX_GITHUB_WATCH_BATCH,
    },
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
    write_repository::{self, SubmitOperation},
};

const PERMISSION_CACHE_TTL: Duration = Duration::from_secs(5 * 60);
const MAX_PAGE_SIZE: u32 = 100;
const MAX_SOURCE_COMMENT_PAGES: usize = 100;
type RefreshLockMap = HashMap<(Uuid, String), Arc<tokio::sync::Mutex<()>>>;

#[derive(Debug, Deserialize, Serialize)]
struct SourceCommentPageToken {
    sync_id: Uuid,
    provider_cursor: String,
    source_version: String,
    page_size: u32,
}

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
    retention_days: i32,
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
            retention_days: 7,
        }
    }

    /// Apply the server event-retention window to projects created through
    /// the GitHub import transaction.
    pub fn with_retention_days(mut self, retention_days: i32) -> Self {
        self.retention_days = retention_days.max(1);
        self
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
        let role = repository::project_role(&self.pool, actor.id, project_id).await?;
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
        let probe = self
            .probe_repository_access(&identity, binding, connection, false)
            .await?;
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

    async fn probe_repository_access(
        &self,
        identity: &repository::UserIdentityRecord,
        binding: &BindingRecord,
        connection: &repository::ConnectionRecord,
        check_repository_id: bool,
    ) -> Result<super::model::GitHubPermissionProbe, ApiError> {
        let user_token =
            repository::resolve_secret(self.secrets.as_ref(), &identity.access_secret_ref).await?;
        // RepositoryPermission uses the OAuth user token exclusively; do not
        // mint an installation token for this read-only provider check.
        let credentials = GitHubCredentials {
            installation_token: super::secret::SecretValue::new(String::new()),
            user_token: Some(user_token),
            github_login: Some(identity.login.clone()),
        };
        let remote = remote_config(connection, &self.config);
        match self
            .source
            .fetch(
                &remote,
                &credentials,
                GitHubFetchRequest::RepositoryPermission {
                    full_name: binding.full_name.clone(),
                    expected_repository_id: check_repository_id.then_some(binding.repository_id),
                    github_user_id: identity.github_user_id,
                    github_login: identity.login.clone(),
                },
            )
            .await
        {
            Ok(GitHubFetchResponse::Permission(probe))
                if probe.github_user_id == identity.github_user_id =>
            {
                Ok(probe)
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
            Err(error) if error.retryable() => {
                Err(ApiError::FailedPrecondition("permission_unverified".into()))
            }
            Err(error) => Err(fetch_error_to_api(error)),
        }
    }

    /// Reuse the provider authorization probe without permission cache writes
    /// or OAuth refresh. The workflow transaction holds the source and grant rows.
    pub(crate) async fn authorize_workflow_binding_source(
        &self,
        tx: &mut sqlx::Transaction<'_, sqlx::Postgres>,
        actor: Uuid,
        binding: &BindingRecord,
    ) -> Result<v1::GitHubEffectiveAccess, ApiError> {
        if !self.config.enabled {
            return Err(ApiError::FailedPrecondition(
                "GitHub integration is disabled".into(),
            ));
        }
        let connection = repository::load_connection(&mut **tx, binding.connection_id).await?;
        let identity_id: Uuid = sqlx::query_scalar("SELECT id FROM kshift.github_user_identity WHERE user_id=$1 AND host=$2 AND state='active' AND access_expires_at>clock_timestamp() FOR SHARE")
            .bind(actor).bind(&connection.host).fetch_optional(&mut **tx).await.map_err(|e| {
                tracing::error!(%e, "lock GitHub workflow identity"); ApiError::Internal
            })?.ok_or(ApiError::PermissionDenied)?;
        let identity = repository::load_user_identity(&mut **tx, actor, &connection.host)
            .await?
            .filter(|identity| identity.id == identity_id)
            .ok_or(ApiError::PermissionDenied)?;
        let probe = self
            .probe_repository_access(&identity, binding, &connection, true)
            .await?;
        if !probe.effective_access.can_read() || identity.access_expires_at <= Utc::now() {
            return Err(ApiError::PermissionDenied);
        }
        Ok(match probe.effective_access {
            GitHubEffectiveAccess::None => v1::GitHubEffectiveAccess::None,
            GitHubEffectiveAccess::Read => v1::GitHubEffectiveAccess::Read,
            GitHubEffectiveAccess::Write => v1::GitHubEffectiveAccess::Write,
            GitHubEffectiveAccess::Admin => v1::GitHubEffectiveAccess::Admin,
        })
    }

    pub(crate) fn workflow_binding_projection(
        &self,
        binding: &BindingRecord,
        object: &ObjectRecord,
    ) -> v1::GitHubObject {
        let now = Utc::now();
        let budget = chrono::Duration::from_std(self.config.freshness_budget)
            .unwrap_or(chrono::Duration::MAX);
        let fresh = binding.freshness == "fresh"
            && binding
                .last_success_at
                .is_some_and(|t| t <= now && now - t <= budget)
            && object.visibility == "visible"
            && object.freshness == "fresh"
            && object.last_synced_at <= now
            && now - object.last_synced_at <= budget;
        object_to_proto(
            object,
            if fresh {
                GitHubFreshness::Fresh
            } else {
                GitHubFreshness::Stale
            },
        )
    }

    async fn fetch_installation_repository(
        &self,
        connection: &repository::ConnectionRecord,
        repository_id: i64,
    ) -> Result<super::model::GitHubRepositoryData, ApiError> {
        let token = self.installation_token(connection).await?;
        let credentials = GitHubCredentials {
            installation_token: token,
            user_token: None,
            github_login: None,
        };
        let remote = remote_config(connection, &self.config);
        let mut cursor = None;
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
                .map_err(fetch_error_to_api)?;
            let GitHubFetchResponse::Repositories(page) = response else {
                return Err(ApiError::Internal);
            };
            if let Some(repository) = page
                .repositories
                .into_iter()
                .find(|repository| repository.repository_id == repository_id)
            {
                return Ok(repository);
            }
            if page.exhausted || page.next_cursor.is_none() {
                break;
            }
            cursor = page.next_cursor;
        }
        Err(ApiError::NotFound(
            "GitHub repository is not available to this installation".to_owned(),
        ))
    }

    async fn require_repository_user_access(
        &self,
        actor: &AuthenticatedUser,
        connection: &repository::ConnectionRecord,
        repository: &super::model::GitHubRepositoryData,
    ) -> Result<(), ApiError> {
        let identity = repository::load_user_identity(&self.pool, actor.id, &connection.host)
            .await?
            .ok_or(ApiError::PermissionDenied)?;
        if identity.state != "active" {
            return Err(ApiError::PermissionDenied);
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
        match self
            .source
            .fetch(
                &remote,
                &credentials,
                GitHubFetchRequest::RepositoryPermission {
                    full_name: repository.full_name.clone(),
                    expected_repository_id: None,
                    github_user_id: identity.github_user_id,
                    github_login: identity.login,
                },
            )
            .await
            .map_err(fetch_error_to_api)?
        {
            GitHubFetchResponse::Permission(permission)
                if permission.effective_access.can_read() =>
            {
                Ok(())
            }
            GitHubFetchResponse::Permission(_) => Err(ApiError::PermissionDenied),
            _ => Err(ApiError::Internal),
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

impl GitHubApi {
    async fn authorize_github_capability(
        &self,
        actor: &AuthenticatedUser,
        capability: GitHubCapability,
        target: &GitHubCoreTarget,
    ) -> Result<GitHubCoreGrant, ApiError> {
        if capability.requires_admin()
            && capability != GitHubCapability::RepositoryImport
            && !actor.is_admin
        {
            return Err(ApiError::PermissionDenied);
        }

        let mut project_role = None;
        let mut effective_access = GitHubEffectiveAccess::Read;
        if let Some(project_id) = target.project_id {
            // Import may create the target project in the same Core operation.
            if capability != GitHubCapability::RepositoryImport {
                let role = repository::project_role(&self.pool, actor.id, project_id).await?;
                if !role.can_read() {
                    return Err(ApiError::PermissionDenied);
                }
                if capability == GitHubCapability::RepositoryBind && !role.can_manage_members() {
                    return Err(ApiError::PermissionDenied);
                }
                if capability.requires_project_write() && !role.can_write() {
                    return Err(ApiError::PermissionDenied);
                }
                project_role = Some(role);
            }
        }

        if let Some(binding_id) = target.binding_id {
            let project_id = target.project_id.ok_or_else(|| {
                ApiError::InvalidArgument("project_id is required with binding_id".to_owned())
            })?;
            let required = if capability.requires_project_write() {
                GitHubEffectiveAccess::Write
            } else {
                GitHubEffectiveAccess::Read
            };
            let (_, _, permission) = self
                .authorize_binding(actor, project_id, binding_id, required)
                .await?;
            effective_access = permission.effective_access;
        } else if capability.requires_project_scope() && target.project_id.is_none() {
            return Err(ApiError::InvalidArgument(
                "project_id is required for this GitHub capability".to_owned(),
            ));
        }

        Ok(GitHubCoreGrant {
            actor_id: actor.id,
            is_admin: actor.is_admin,
            project_role,
            effective_access,
        })
    }

    #[allow(clippy::result_large_err)]
    async fn delegate_github_capability(
        &self,
        actor: &AuthenticatedUser,
        capability: GitHubCapability,
        target: GitHubCoreTarget,
    ) -> Result<(), Status> {
        let context = ExecutionContext::new(actor.id, actor.is_admin, Uuid::new_v4());
        <Self as CoreGitHubApi>::authorize(
            self,
            &context,
            GitHubCoreAuthorization { capability, target },
        )
        .await
        .map(|_| ())
        .map_err(github_core_error_to_status)
    }

    #[allow(clippy::result_large_err)]
    async fn authorize_github_request<T>(
        &self,
        request: &Request<T>,
        capability: GitHubCapability,
        target: GitHubCoreTarget,
    ) -> Result<(AuthenticatedUser, GitHubCoreGrant), Status> {
        let actor = self
            .authenticate(request)
            .await
            .map_err(|error| error.to_status())?;
        let context = ExecutionContext::new(actor.id, actor.is_admin, Uuid::new_v4());
        let grant = <Self as CoreGitHubApi>::authorize(
            self,
            &context,
            GitHubCoreAuthorization { capability, target },
        )
        .await
        .map_err(github_core_error_to_status)?;
        Ok((actor, grant))
    }

    async fn watch_projection_core(
        &self,
        context: &ExecutionContext,
        request: GitHubWatchRequest,
    ) -> Result<GitHubWatchStream, CoreError> {
        let actor = AuthenticatedUser {
            id: context.actor_id,
            display_name: String::new(),
            is_admin: context.is_admin,
        };
        self.authorize_github_capability(
            &actor,
            GitHubCapability::Watch,
            &GitHubCoreTarget {
                project_id: Some(request.project_id),
                binding_id: Some(request.binding_id),
                connection_id: None,
            },
        )
        .await
        .map_err(github_api_error_to_core)?;

        let (tx, rx) = mpsc::channel(GITHUB_WATCH_CHANNEL_CAPACITY);
        let pool = self.pool.clone();
        let shutdown = context.cancellation.clone();
        let actor_id = actor.id;
        let project_id = request.project_id;
        let mut revision = request.since_revision;
        let binding_id = request.binding_id;
        tokio::spawn(async move {
            let mut interval = tokio::time::interval(GITHUB_WATCH_POLL_INTERVAL);
            interval.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
            loop {
                tokio::select! {
                    _ = shutdown.cancelled() => return,
                    _ = tx.closed() => return,
                    _ = interval.tick() => {
                        match repository::project_role(&pool, actor_id, project_id).await {
                            Ok(role) if role.can_read() => {}
                            _ => {
                                let _ = tx
                                    .send(Err(CoreError::PermissionDenied))
                                    .await;
                                return;
                            }
                        }
                        let events = match repository::load_projection_events(
                            &pool,
                            binding_id,
                            revision,
                            MAX_GITHUB_WATCH_BATCH as i64,
                        )
                        .await
                        {
                            Ok(events) => events,
                            Err(_) => {
                                let _ = tx.send(Err(CoreError::Unavailable(
                                    "GitHub projection stream unavailable".to_owned(),
                                ))).await;
                                return;
                            }
                        };
                        for (event_revision, _, payload) in events {
                            let event = match v1::GitHubProjectionEvent::decode(payload.as_slice()) {
                                Ok(event) => match github_projection_event_from_proto(event) {
                                    Ok(event) => event,
                                    Err(_) => {
                                        let _ = tx.send(Ok(GitHubWatchEvent::ResetRequired(
                                            GitHubWatchReset {
                                                current_revision: event_revision,
                                                minimum_retained_revision: event_revision,
                                                reason: domain::ResetReason::CorruptStream,
                                            },
                                        ))).await;
                                        return;
                                    }
                                },
                                Err(_) => {
                                    let _ = tx.send(Ok(GitHubWatchEvent::ResetRequired(
                                        GitHubWatchReset {
                                            current_revision: event_revision,
                                            minimum_retained_revision: event_revision,
                                            reason: domain::ResetReason::CorruptStream,
                                        },
                                    ))).await;
                                    return;
                                }
                            };
                            revision = event_revision;
                            if tx.send(Ok(GitHubWatchEvent::Event(event))).await.is_err() {
                                return;
                            }
                        }
                        match repository::projection_revision(&pool, binding_id).await {
                            Ok(current) if current == revision => {
                                let _ = tx.send(Ok(GitHubWatchEvent::Heartbeat {
                                    binding_id,
                                    revision: current,
                                    sent_at: Utc::now(),
                                })).await;
                            }
                            Ok(current) if current > revision + 1 && revision > 0 => {
                                let _ = tx.send(Ok(GitHubWatchEvent::ResetRequired(
                                    GitHubWatchReset {
                                        current_revision: current,
                                        minimum_retained_revision: current,
                                        reason: domain::ResetReason::RetentionGap,
                                    },
                                ))).await;
                                return;
                            }
                            Ok(_) => {}
                            Err(_) => return,
                        }
                    }
                }
            }
        });
        Ok(Box::pin(ReceiverStream::new(rx)))
    }
}

#[async_trait]
impl CoreGitHubApi for GitHubApi {
    async fn authorize(
        &self,
        context: &ExecutionContext,
        request: GitHubCoreAuthorization,
    ) -> Result<GitHubCoreGrant, CoreError> {
        let actor = AuthenticatedUser {
            id: context.actor_id,
            display_name: String::new(),
            is_admin: context.is_admin,
        };
        self.authorize_github_capability(&actor, request.capability, &request.target)
            .await
            .map_err(github_api_error_to_core)
    }

    async fn watch(
        &self,
        context: &ExecutionContext,
        request: GitHubWatchRequest,
    ) -> Result<GitHubWatchStream, CoreError> {
        if context.cancellation.is_cancelled() {
            return Err(CoreError::Cancelled);
        }
        self.watch_projection_core(context, request).await
    }
}

#[allow(clippy::too_many_arguments)]
async fn verify_source_comment_snapshot(
    source: &dyn GitHubSource,
    shutdown: &CancellationToken,
    remote: &GitHubRemoteConfig,
    credentials: &GitHubCredentials,
    full_name: &str,
    kind: GitHubObjectKind,
    external_object_id: &str,
    object_number: Option<u64>,
    page_size: u32,
    expected_source_version: &str,
    expected_source_body: &str,
    expected_source_body_truncated: bool,
    expected_comments: &[repository::CommentRecord],
) -> Result<super::model::GitHubSourceDocumentData, ApiError> {
    let mut cursor = None;
    let mut seen_ids = HashSet::new();
    let mut comments = Vec::new();
    let mut expected_object = None;
    let mut expected_body = None;
    let mut body_is_truncated = false;
    let mut provider_comment_count = None;
    let deadline = tokio::time::Instant::now() + Duration::from_secs(15);
    for _ in 0..MAX_SOURCE_COMMENT_PAGES {
        if shutdown.is_cancelled() {
            return Err(ApiError::Cancelled);
        }
        let remaining = deadline.saturating_duration_since(tokio::time::Instant::now());
        if remaining.is_zero() {
            return Err(ApiError::FailedPrecondition(
                "GitHub comment snapshot verification deadline exceeded".to_owned(),
            ));
        }
        let response = tokio::select! {
            _ = shutdown.cancelled() => return Err(ApiError::Cancelled),
            _ = tokio::time::sleep(remaining) => {
                return Err(ApiError::FailedPrecondition(
                    "GitHub comment snapshot verification deadline exceeded".to_owned(),
                ));
            }
            response = source.fetch(
                remote,
                credentials,
                GitHubFetchRequest::SourceDocument {
                    full_name: full_name.to_owned(),
                    kind,
                    external_object_id: external_object_id.to_owned(),
                    object_number,
                    cursor,
                    limit: page_size,
                },
            ) => response.map_err(fetch_error_to_api)?,
        };
        let GitHubFetchResponse::SourceDocument(document) = response else {
            return Err(ApiError::Internal);
        };
        if document.object.kind != kind
            || document.object.external_object_id != external_object_id
            || document.object.source_version != expected_source_version
            || document.comments_are_truncated
            || document.body_markdown != expected_source_body
            || document.body_is_truncated != expected_source_body_truncated
            || document.provider_comment_count.is_none()
            || provider_comment_count
                .is_some_and(|count| document.provider_comment_count != Some(count))
        {
            return Err(ApiError::FailedPrecondition(
                "GitHub comment snapshot changed during final verification".to_owned(),
            ));
        }
        if expected_body
            .as_ref()
            .is_some_and(|body| body != &document.body_markdown)
        {
            return Err(ApiError::FailedPrecondition(
                "GitHub source body changed during final verification".to_owned(),
            ));
        }
        expected_body.get_or_insert_with(|| document.body_markdown.clone());
        body_is_truncated |= document.body_is_truncated;
        provider_comment_count = document.provider_comment_count;
        expected_object.get_or_insert_with(|| document.object.clone());
        for comment in document.comments {
            if !seen_ids.insert(comment.external_comment_id.clone()) {
                return Err(ApiError::FailedPrecondition(
                    "GitHub comment pagination returned a duplicate identity".to_owned(),
                ));
            }
            comments.push(comment);
        }
        if document.exhausted {
            let provider_count = provider_comment_count.expect("provider count checked above");
            let observed_provider_count = if kind == GitHubObjectKind::Discussion {
                comments
                    .iter()
                    .filter(|comment| comment.parent_external_comment_id.is_none())
                    .count() as u64
            } else {
                comments.len() as u64
            };
            if observed_provider_count != provider_count {
                return Err(ApiError::FailedPrecondition(
                    "GitHub provider comment count does not match the observed snapshot".to_owned(),
                ));
            }
            let mut observed = comments.clone();
            observed.sort_by(|left, right| {
                (left.provider_position, left.external_comment_id.as_str())
                    .cmp(&(right.provider_position, right.external_comment_id.as_str()))
            });
            let mut expected = expected_comments.to_vec();
            expected.sort_by(|left, right| {
                (left.provider_position, left.external_comment_id.as_str())
                    .cmp(&(right.provider_position, right.external_comment_id.as_str()))
            });
            if observed.len() != expected.len()
                || observed
                    .iter()
                    .zip(&expected)
                    .any(|(observed, expected)| !source_comment_matches(expected, observed))
            {
                return Err(ApiError::FailedPrecondition(
                    "GitHub comment content changed during final verification".to_owned(),
                ));
            }
            return Ok(super::model::GitHubSourceDocumentData {
                object: expected_object.expect("first verified source page exists"),
                body_markdown: expected_body.expect("first verified source body exists"),
                body_is_truncated,
                comments_are_truncated: comments.iter().any(|comment| comment.is_truncated),
                provider_comment_count: Some(provider_count),
                comments,
                next_cursor: None,
                exhausted: true,
            });
        }
        cursor = document.next_cursor;
        if cursor.is_none() {
            return Err(ApiError::FailedPrecondition(
                "GitHub comment pagination ended without an exhaustion signal".to_owned(),
            ));
        }
    }
    Err(ApiError::FailedPrecondition(
        "GitHub comment pagination exceeded verification limit".to_owned(),
    ))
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
        self.delegate_github_capability(
            &actor,
            GitHubCapability::ConnectionConfigure,
            GitHubCoreTarget::default(),
        )
        .await?;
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
        self.delegate_github_capability(
            &actor,
            GitHubCapability::AuthorizationRegister,
            GitHubCoreTarget {
                connection_id: Some(parse_uuid(&request.get_ref().connection_id)?),
                ..GitHubCoreTarget::default()
            },
        )
        .await?;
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

    async fn list_git_hub_connections(
        &self,
        request: Request<v1::ListGitHubConnectionsRequest>,
    ) -> Result<Response<v1::ListGitHubConnectionsResponse>, Status> {
        let actor = self
            .authenticate(&request)
            .await
            .map_err(|e| e.to_status())?;
        self.delegate_github_capability(
            &actor,
            GitHubCapability::ConnectionsList,
            GitHubCoreTarget::default(),
        )
        .await?;
        if !actor.is_admin {
            return Err(ApiError::PermissionDenied.to_status());
        }
        let connections = repository::list_connections(&self.pool)
            .await
            .map_err(|e| e.to_status())?;
        Ok(Response::new(v1::ListGitHubConnectionsResponse {
            connections: connections
                .iter()
                .map(|connection| connection_to_proto(connection, &connection.state))
                .collect(),
        }))
    }

    async fn get_git_hub_authorization_status(
        &self,
        request: Request<v1::GetGitHubAuthorizationStatusRequest>,
    ) -> Result<Response<v1::GetGitHubAuthorizationStatusResponse>, Status> {
        let actor = self
            .authenticate(&request)
            .await
            .map_err(|e| e.to_status())?;
        self.delegate_github_capability(
            &actor,
            GitHubCapability::AuthorizationGet,
            GitHubCoreTarget {
                connection_id: Some(parse_uuid(&request.get_ref().connection_id)?),
                ..GitHubCoreTarget::default()
            },
        )
        .await?;
        if !actor.is_admin {
            return Err(ApiError::PermissionDenied.to_status());
        }
        let connection_id = parse_uuid(&request.get_ref().connection_id)?;
        let connection = repository::load_connection(&self.pool, connection_id)
            .await
            .map_err(|e| e.to_status())?;
        let identity = repository::load_user_identity(&self.pool, actor.id, &connection.host)
            .await
            .map_err(|e| e.to_status())?;
        let (state, message) = match identity.as_ref() {
            None => (
                v1::GitHubUserAuthorizationState::Missing,
                "GitHub user authorization is required".to_owned(),
            ),
            Some(identity) if identity.state == "active" => (
                v1::GitHubUserAuthorizationState::Active,
                "GitHub user authorization is active".to_owned(),
            ),
            Some(identity) if identity.state == "revoked" => (
                v1::GitHubUserAuthorizationState::Revoked,
                "GitHub user authorization was revoked".to_owned(),
            ),
            Some(_) => (
                v1::GitHubUserAuthorizationState::ReauthRequired,
                "GitHub user authorization must be renewed".to_owned(),
            ),
        };
        let action_url = Some(format!(
            "{}/settings/connections/applications/{}",
            connection.web_base.trim_end_matches('/'),
            connection.client_id
        ));
        Ok(Response::new(v1::GetGitHubAuthorizationStatusResponse {
            status: Some(v1::GitHubAuthorizationStatus {
                connection_id: connection.id.to_string(),
                state: state as i32,
                github_user_id: identity.as_ref().map(|value| value.github_user_id),
                login: identity.as_ref().map(|value| value.login.clone()),
                checked_at: Some(timestamp(Utc::now())),
                action_url,
                message,
            }),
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
        self.delegate_github_capability(
            &actor,
            GitHubCapability::RepositoriesList,
            GitHubCoreTarget {
                connection_id: Some(parse_uuid(&request.get_ref().connection_id)?),
                ..GitHubCoreTarget::default()
            },
        )
        .await?;
        let input = request.into_inner();
        let connection_id = parse_uuid(&input.connection_id)?;
        let connection = repository::load_connection(&self.pool, connection_id)
            .await
            .map_err(|e| e.to_status())?;
        let identity = repository::load_user_identity(&self.pool, actor.id, &connection.host)
            .await
            .map_err(|e| e.to_status())?
            .ok_or_else(|| ApiError::PermissionDenied.to_status())?;
        if identity.state != "active" {
            return Err(ApiError::PermissionDenied.to_status());
        }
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
        let mut repositories = Vec::new();
        for repository in page.repositories {
            match self
                .require_repository_user_access(&actor, &connection, &repository)
                .await
            {
                Ok(()) => repositories.push(repository_to_proto(&repository)),
                Err(ApiError::PermissionDenied) => continue,
                Err(error) => return Err(error.to_status()),
            }
        }
        Ok(Response::new(v1::ListGitHubRepositoriesResponse {
            repositories,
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
        self.delegate_github_capability(
            &actor,
            GitHubCapability::BindingsList,
            GitHubCoreTarget {
                project_id: Some(parse_uuid(&request.get_ref().project_id)?),
                ..GitHubCoreTarget::default()
            },
        )
        .await?;
        let project_id = parse_uuid(&request.get_ref().project_id)?;
        repository::project_role(&self.pool, actor.id, project_id)
            .await
            .map_err(|e| e.to_status())?;
        let bindings = repository::list_bindings(&self.pool, project_id)
            .await
            .map_err(|e| e.to_status())?;
        let permission = if let Some(binding) = bindings.first() {
            let connection = repository::load_connection(&self.pool, binding.connection_id)
                .await
                .map_err(|e| e.to_status())?;
            match self
                .verify_user_permission(&actor, binding, &connection)
                .await
            {
                Ok(permission) => permission,
                Err(ApiError::PermissionDenied) => GitHubPermissionDecision {
                    allowed: false,
                    effective_access: GitHubEffectiveAccess::None,
                    reason: GitHubPermissionReason::AuthorizationMissing,
                    checked_at: Utc::now(),
                    source_version: None,
                    github_user_id: None,
                },
                Err(error) => return Err(error.to_status()),
            }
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
        let permission_allowed = permission.allowed;
        Ok(Response::new(v1::ListGitHubBindingsResponse {
            bindings: bindings
                .iter()
                .map(|binding| {
                    let mut projection = binding_to_proto(binding, &self.config);
                    if !permission_allowed {
                        projection.repository = None;
                        projection.error_summary =
                            Some("GitHub authorization is required".to_owned());
                    }
                    projection
                })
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
        self.delegate_github_capability(
            &actor,
            GitHubCapability::RepositoryBind,
            GitHubCoreTarget {
                project_id: Some(parse_uuid(&request.get_ref().project_id)?),
                ..GitHubCoreTarget::default()
            },
        )
        .await?;
        let input = request.into_inner();
        let project_id = parse_uuid(&input.project_id)?;
        let role = repository::project_role(&self.pool, actor.id, project_id)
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

    async fn import_git_hub_repository(
        &self,
        request: Request<v1::ImportGitHubRepositoryRequest>,
    ) -> Result<Response<v1::ImportGitHubRepositoryResponse>, Status> {
        let actor = self
            .authenticate(&request)
            .await
            .map_err(|e| e.to_status())?;
        self.delegate_github_capability(
            &actor,
            GitHubCapability::RepositoryImport,
            GitHubCoreTarget {
                project_id: Some(parse_uuid(&request.get_ref().project_id)?),
                ..GitHubCoreTarget::default()
            },
        )
        .await?;
        let input = request.into_inner();
        let connection_id = parse_uuid(&input.connection_id)?;
        let project_id = parse_uuid(&input.project_id)?;
        let client_id = parse_uuid(&input.client_id)?;
        let command_id = parse_uuid(&input.command_id)?;
        if input.repository_id <= 0 {
            return Err(
                ApiError::InvalidArgument("repository_id must be positive".to_owned()).to_status(),
            );
        }
        let connection = repository::load_connection(&self.pool, connection_id)
            .await
            .map_err(|e| e.to_status())?;
        let identity = repository::load_user_identity(&self.pool, actor.id, &connection.host)
            .await
            .map_err(|e| e.to_status())?
            .ok_or_else(|| ApiError::PermissionDenied.to_status())?;
        if identity.state != "active" {
            return Err(ApiError::PermissionDenied.to_status());
        }
        let repository_data = self
            .fetch_installation_repository(&connection, input.repository_id)
            .await
            .map_err(|e| e.to_status())?;
        self.require_repository_user_access(&actor, &connection, &repository_data)
            .await
            .map_err(|e| e.to_status())?;
        let metadata =
            serde_json::to_value(&repository_data).map_err(|_| ApiError::Internal.to_status())?;
        let imported = repository::import_repository(
            &self.pool,
            &actor,
            connection_id,
            &repository::GitHubRepositoryPageData {
                repository_id: repository_data.repository_id,
                full_name: repository_data.full_name,
                visibility: repository_data.visibility,
                default_branch: repository_data.default_branch,
                archived: repository_data.archived,
                source_url: repository_data.source_url,
                external_updated_at: repository_data.external_updated_at,
                metadata,
            },
            project_id,
            &input.project_name,
            &input.time_zone,
            client_id,
            command_id,
            self.retention_days,
        )
        .await
        .map_err(|e| e.to_status())?;
        Ok(Response::new(v1::ImportGitHubRepositoryResponse {
            project: Some(project_to_proto(&imported.project)),
            binding: Some(binding_to_proto(&imported.binding, &self.config)),
            reused_existing: imported.reused_existing,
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
        self.delegate_github_capability(
            &actor,
            GitHubCapability::ObjectsList,
            GitHubCoreTarget {
                project_id: Some(parse_uuid(&request.get_ref().project_id)?),
                ..GitHubCoreTarget::default()
            },
        )
        .await?;
        let input = request.into_inner();
        let project_id = parse_uuid(&input.project_id)?;
        let binding_id = input.binding_id.as_deref().map(parse_uuid).transpose()?;
        let binding = repository::load_binding(&self.pool, project_id, binding_id)
            .await
            .map_err(|e| e.to_status())?;
        let (binding, _connection, permission) = self
            .authorize_binding(&actor, project_id, binding.id, GitHubEffectiveAccess::Read)
            .await
            .map_err(|e| e.to_status())?;
        let limit = page_size(input.page_size);
        let offset = input
            .page_token
            .as_deref()
            .unwrap_or("0")
            .parse::<i64>()
            .ok()
            .filter(|offset| *offset >= 0)
            .ok_or_else(|| {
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
                .map(|object| {
                    object_to_proto(
                        object,
                        projected_object_freshness(object, &binding, &self.config),
                    )
                })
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
        self.delegate_github_capability(
            &actor,
            GitHubCapability::SourceGet,
            GitHubCoreTarget {
                project_id: Some(parse_uuid(&request.get_ref().project_id)?),
                ..GitHubCoreTarget::default()
            },
        )
        .await?;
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
        if object.visibility == "deleted" {
            return Ok(Response::new(v1::GetGitHubSourceDocumentResponse {
                object: Some(object_to_proto(&object, GitHubFreshness::Stale)),
                permission: Some(permission_to_proto(&permission)),
                ..Default::default()
            }));
        }
        if object.visibility != "visible" {
            return Err(ApiError::PermissionDenied.to_status());
        }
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
        let expected_source_generation =
            repository::begin_source_document_read(&self.pool, object.id)
                .await
                .map_err(|e| e.to_status())?;
        let requested_page = input
            .comment_page_token
            .as_deref()
            .map(serde_json::from_str::<SourceCommentPageToken>)
            .transpose()
            .map_err(|_| {
                ApiError::InvalidArgument("invalid Source Reader comment page token".to_owned())
                    .to_status()
            })?;
        let comment_sync_id = requested_page
            .as_ref()
            .map_or_else(Uuid::new_v4, |page| page.sync_id);
        let previous_document = if requested_page.is_some() {
            repository::load_source_document(&self.pool, object.id)
                .await
                .map_err(|e| e.to_status())?
        } else {
            None
        };
        let previous_comments = if requested_page.is_some() {
            repository::load_comment_sync_snapshot(&self.pool, object.id, comment_sync_id)
                .await
                .map_err(|e| e.to_status())?
        } else {
            Vec::new()
        };
        let previous_by_id = previous_comments
            .iter()
            .map(|comment| (comment.external_comment_id.as_str(), comment))
            .collect::<HashMap<_, _>>();
        let previous_comment_ids = previous_by_id
            .keys()
            .map(|identifier| (*identifier).to_owned())
            .collect::<HashSet<_>>();
        let requested_page_size = page_size(input.comment_page_size);
        let effective_page_size = requested_page
            .as_ref()
            .map_or(requested_page_size, |page| page.page_size);
        if effective_page_size == 0
            || requested_page.as_ref().is_some_and(|page| {
                input.comment_page_size != 0 && page.page_size != requested_page_size
            })
        {
            return Err(ApiError::FailedPrecondition(
                "Source Reader continuation must use the original comment page size".to_owned(),
            )
            .to_status());
        }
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
                    cursor: requested_page
                        .as_ref()
                        .map(|page| page.provider_cursor.clone()),
                    limit: effective_page_size,
                },
            )
            .await;
        let mut object = object;
        let (document, response_comments, source_fresh) = match fetch {
            Ok(GitHubFetchResponse::SourceDocument(document)) => {
                for comment in &document.comments {
                    if let Some(previous) = previous_by_id.get(comment.external_comment_id.as_str())
                    {
                        if !source_comment_matches(previous, comment) {
                            repository::mark_source_document_stale(
                                &self.pool,
                                object.id,
                                expected_source_generation,
                            )
                            .await
                            .map_err(|e| e.to_status())?;
                            return Err(ApiError::FailedPrecondition(
                                "GitHub comment identity changed during pagination".to_owned(),
                            )
                            .to_status());
                        }
                    }
                }
                let page_is_exact_retry = requested_page.as_ref().is_some_and(|page| {
                    previous_document.as_ref().is_some_and(|previous| {
                        previous.comments_sync_id == Some(page.sync_id)
                            && previous.comments_snapshot_version.as_deref()
                                == Some(document.object.source_version.as_str())
                            && previous.comments_page_size
                                == i32::try_from(effective_page_size).unwrap_or(i32::MAX)
                            && previous.comments_last_cursor.as_deref()
                                == Some(page.provider_cursor.as_str())
                    })
                });
                let response_comments = if page_is_exact_retry {
                    let previous = previous_document
                        .as_ref()
                        .expect("exact retry requires previous document state");
                    let Some(previous_page_ids) = previous.comments_last_page_ids.as_ref() else {
                        repository::mark_source_document_stale(
                            &self.pool,
                            object.id,
                            expected_source_generation,
                        )
                        .await
                        .map_err(|e| e.to_status())?;
                        return Err(ApiError::FailedPrecondition(
                            "GitHub exact page retry lacks a persisted page response; restart reading comments"
                                .to_owned(),
                        )
                        .to_status());
                    };
                    let response_ids = previous_page_ids.iter().cloned().collect::<HashSet<_>>();
                    let page_ids = document
                        .comments
                        .iter()
                        .map(|comment| comment.external_comment_id.as_str())
                        .collect::<HashSet<_>>();
                    if response_ids
                        .iter()
                        .any(|identifier| !page_ids.contains(identifier.as_str()))
                    {
                        repository::mark_source_document_stale(
                            &self.pool,
                            object.id,
                            expected_source_generation,
                        )
                        .await
                        .map_err(|e| e.to_status())?;
                        return Err(ApiError::FailedPrecondition(
                            "GitHub exact page retry returned a different comment page".to_owned(),
                        )
                        .to_status());
                    }
                    document
                        .comments
                        .iter()
                        .filter(|comment| response_ids.contains(&comment.external_comment_id))
                        .cloned()
                        .collect::<Vec<_>>()
                } else {
                    unseen_page_comments(&previous_comment_ids, &document.comments)
                };
                if document.object.kind != kind
                    || document.object.external_object_id != object.external_object_id
                {
                    repository::mark_source_document_stale(
                        &self.pool,
                        object.id,
                        expected_source_generation,
                    )
                    .await
                    .map_err(|e| e.to_status())?;
                    return Err(ApiError::FailedPrecondition(
                        "GitHub source identity changed".to_owned(),
                    )
                    .to_status());
                }
                if requested_page
                    .as_ref()
                    .is_some_and(|page| page.source_version != document.object.source_version)
                {
                    repository::mark_source_document_stale(
                        &self.pool,
                        object.id,
                        expected_source_generation,
                    )
                    .await
                    .map_err(|e| e.to_status())?;
                    return Err(ApiError::FailedPrecondition(
                        "GitHub source changed during comment pagination; restart reading comments"
                            .to_owned(),
                    )
                    .to_status());
                }
                // A final page is not complete merely because provider timestamps
                // look stable. Re-read the full first-to-last chain and require the
                // exact same identity set before completing or tombstoning anything.
                let source_comments_are_truncated = document.comments_are_truncated
                    || document.comments.iter().any(|comment| comment.is_truncated);
                let source_page_final = document.exhausted
                    && !source_comments_are_truncated
                    && !document.body_is_truncated;
                let provider_next_cursor = document.next_cursor.clone();
                let stored_document = if source_page_final {
                    let mut expected_comments = repository::load_comment_sync_snapshot(
                        &self.pool,
                        object.id,
                        comment_sync_id,
                    )
                    .await
                    .map_err(|e| e.to_status())?;
                    for comment in &document.comments {
                        if let Some(existing) = expected_comments.iter().find(|existing| {
                            existing.external_comment_id == comment.external_comment_id
                        }) {
                            if !source_comment_matches(existing, comment) {
                                return Err(ApiError::FailedPrecondition(
                                    "GitHub comment changed within the current page chain"
                                        .to_owned(),
                                )
                                .to_status());
                            }
                        } else {
                            expected_comments.push(source_comment_record(object.id, comment));
                        }
                    }
                    match verify_source_comment_snapshot(
                        self.source.as_ref(),
                        &self.shutdown,
                        &remote,
                        &credentials,
                        &binding.full_name,
                        kind,
                        &object.external_object_id,
                        object_number,
                        effective_page_size,
                        &document.object.source_version,
                        &document.body_markdown,
                        document.body_is_truncated,
                        &expected_comments,
                    )
                    .await
                    {
                        Ok(verified) => verified,
                        Err(error) => {
                            repository::mark_source_document_stale(
                                &self.pool,
                                object.id,
                                expected_source_generation,
                            )
                            .await
                            .map_err(|e| e.to_status())?;
                            return Err(error.to_status());
                        }
                    }
                } else {
                    document
                };
                let comments_final = source_page_final;
                let response_comment_ids = response_comments
                    .iter()
                    .map(|comment| comment.external_comment_id.clone())
                    .collect::<Vec<_>>();
                let stored_comments = if source_page_final {
                    stored_document.comments.as_slice()
                } else {
                    response_comments.as_slice()
                };
                let stored_comments_are_truncated = stored_document.comments_are_truncated
                    || stored_comments.iter().any(|comment| comment.is_truncated);
                let source_fresh = match repository::store_source_document(
                    &self.pool,
                    project_id,
                    &object,
                    &stored_document.body_markdown,
                    stored_document.body_is_truncated,
                    stored_comments_are_truncated,
                    comments_final,
                    comment_sync_id,
                    &stored_document.object.source_version,
                    effective_page_size,
                    stored_document.provider_comment_count,
                    requested_page
                        .as_ref()
                        .map(|page| page.provider_cursor.as_str()),
                    provider_next_cursor.as_deref(),
                    &response_comment_ids,
                    expected_source_generation,
                    stored_comments,
                    self.retention_days(),
                )
                .await
                {
                    Ok(source_fresh) => source_fresh,
                    Err(error) => {
                        repository::mark_source_document_stale(
                            &self.pool,
                            object.id,
                            expected_source_generation,
                        )
                        .await
                        .map_err(|e| e.to_status())?;
                        return Err(error.to_status());
                    }
                };
                if object.source_version != stored_document.object.source_version {
                    repository::queue_reconcile(&self.pool, object.binding_id)
                        .await
                        .map_err(|e| e.to_status())?;
                }
                (stored_document, response_comments, source_fresh)
            }
            Ok(_) => {
                repository::mark_source_document_stale(
                    &self.pool,
                    object.id,
                    expected_source_generation,
                )
                .await
                .map_err(|e| e.to_status())?;
                return Err(ApiError::Internal.to_status());
            }
            Err(error)
                if matches!(
                    error.class,
                    domain::integration::GitHubSyncErrorClass::Unauthorized
                        | domain::integration::GitHubSyncErrorClass::Forbidden
                ) =>
            {
                repository::cache_repository_access(
                    &self.pool,
                    identity.id,
                    binding.repository_uuid,
                    GitHubEffectiveAccess::None,
                    None,
                    Utc::now(),
                )
                .await
                .map_err(|e| e.to_status())?;
                return Err(ApiError::PermissionDenied.to_status());
            }
            Err(error) if error.retryable() && input.comment_page_token.is_some() => {
                repository::mark_source_document_stale(
                    &self.pool,
                    object.id,
                    expected_source_generation,
                )
                .await
                .map_err(|e| e.to_status())?;
                // Do not consume the continuation token on transient failure.
                return Err(fetch_error_to_api(error).to_status());
            }
            Err(error) => {
                // A failed on-demand read cannot prove cached comments are current.
                // Keep them for audit/display, but force pipeline adjudication to
                // treat them as stale until a successful refresh clears the marker.
                repository::mark_source_document_stale(
                    &self.pool,
                    object.id,
                    expected_source_generation,
                )
                .await
                .map_err(|e| e.to_status())?;
                // An ambiguous 404 (including private or gone installations) is not a
                // tombstone. Only reconciliation can confirm disappearance here.
                let stored = if error.retryable() {
                    repository::load_source_document(&self.pool, object.id)
                        .await
                        .map_err(|e| e.to_status())?
                } else {
                    None
                };
                let (body_markdown, body_is_truncated, freshness) = match stored {
                    Some(stored) => {
                        object.last_synced_at = stored.fetched_at;
                        (
                            stored.body_markdown,
                            stored.is_truncated,
                            GitHubFreshness::Stale,
                        )
                    }
                    None => (String::new(), false, GitHubFreshness::Error),
                };
                return Ok(Response::new(v1::GetGitHubSourceDocumentResponse {
                    object: Some(object_to_proto(&object, freshness)),
                    body_markdown,
                    body_is_truncated,
                    comments_are_truncated: true,
                    permission: Some(permission_to_proto(&permission)),
                    ..Default::default()
                }));
            }
        };
        object.source_version = document.object.source_version.clone();
        object.title = document.object.title;
        object.workflow_state = document.object.workflow_state;
        object.author_login = document.object.author_login;
        object.source_url = document.object.source_url;
        object.external_updated_at = document.object.external_updated_at;
        object.last_synced_at = Utc::now();
        object.is_truncated = document.object.is_truncated;
        object.metadata = document.object.metadata;
        Ok(Response::new(v1::GetGitHubSourceDocumentResponse {
            object: Some(object_to_proto(
                &object,
                if source_fresh {
                    GitHubFreshness::Fresh
                } else {
                    GitHubFreshness::Stale
                },
            )),
            body_markdown: document.body_markdown,
            body_is_truncated: document.body_is_truncated,
            comments_are_truncated: document.comments_are_truncated,
            comments: response_comments
                .iter()
                .map(|comment| source_comment_to_proto(object.id, comment))
                .collect(),
            next_comment_page_token: if document.exhausted || document.comments_are_truncated {
                None
            } else {
                document.next_cursor.as_ref().map(|provider_cursor| {
                    serde_json::to_string(&SourceCommentPageToken {
                        sync_id: comment_sync_id,
                        provider_cursor: provider_cursor.clone(),
                        source_version: document.object.source_version.clone(),
                        page_size: effective_page_size,
                    })
                    .expect("Source Reader page token serialization cannot fail")
                })
            },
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
        self.delegate_github_capability(
            &actor,
            GitHubCapability::SyncStatusGet,
            GitHubCoreTarget {
                project_id: Some(parse_uuid(&request.get_ref().project_id)?),
                binding_id: Some(parse_uuid(&request.get_ref().binding_id)?),
                ..GitHubCoreTarget::default()
            },
        )
        .await?;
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
        let progress = repository::load_sync_progress(&self.pool, binding.id)
            .await
            .map_err(|e| e.to_status())?;
        let scan_generation = sqlx::query_scalar::<_, i64>(
            "SELECT scan_generation FROM kshift.github_sync_state WHERE binding_id = $1",
        )
        .bind(binding.id)
        .fetch_one(&self.pool)
        .await
        .map_err(|_| ApiError::Internal.to_status())?;
        let scan_generation =
            u64::try_from(scan_generation).map_err(|_| ApiError::Internal.to_status())?;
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
            backfill_complete: progress.backfill_complete,
            completed_streams: progress.completed_streams,
            total_streams: progress.total_streams,
            pending_streams: progress.pending_streams,
            run_state: progress.run_state,
            pages_seen: progress.pages_seen,
            objects_seen: progress.objects_seen,
            objects_changed: progress.objects_changed,
            run_started_at: progress.run_started_at.map(timestamp),
            last_error_class: binding.error_class,
            last_error_summary: binding.error_summary,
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
        self.delegate_github_capability(
            &actor,
            GitHubCapability::SyncReconcile,
            GitHubCoreTarget {
                project_id: Some(parse_uuid(&request.get_ref().project_id)?),
                binding_id: Some(parse_uuid(&request.get_ref().binding_id)?),
                ..GitHubCoreTarget::default()
            },
        )
        .await?;
        let input = request.into_inner();
        let project_id = parse_uuid(&input.project_id)?;
        let binding_id = parse_uuid(&input.binding_id)?;
        let role = repository::project_role(&self.pool, actor.id, project_id)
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

    #[allow(clippy::result_large_err)]
    async fn watch_git_hub_changes(
        &self,
        request: Request<v1::WatchGitHubChangesRequest>,
    ) -> Result<Response<Self::WatchGitHubChangesStream>, Status> {
        let input = request.get_ref().clone();
        let project_id = parse_uuid(&input.project_id)?;
        let binding_id = parse_uuid(&input.binding_id)?;
        let (_actor, _grant) = self
            .authorize_github_request(
                &request,
                GitHubCapability::Watch,
                GitHubCoreTarget {
                    project_id: Some(project_id),
                    binding_id: Some(binding_id),
                    connection_id: None,
                },
            )
            .await?;
        let context = ExecutionContext::new(_actor.id, _actor.is_admin, Uuid::new_v4())
            .with_cancellation(self.shutdown.clone());
        let stream = <Self as CoreGitHubApi>::watch(
            self,
            &context,
            GitHubWatchRequest {
                project_id,
                binding_id,
                since_revision: input.since_revision,
            },
        )
        .await
        .map_err(github_core_error_to_status)?;
        Ok(Response::new(Box::pin(stream.map(|item| {
            item.map(github_watch_event_to_proto)
                .map_err(github_core_error_to_status)
        }))))
    }

    async fn submit_git_hub_mutation(
        &self,
        request: Request<v1::SubmitGitHubMutationRequest>,
    ) -> Result<Response<v1::SubmitGitHubMutationResponse>, Status> {
        self.require_writes_enabled()?;
        let actor = self
            .authenticate(&request)
            .await
            .map_err(|e| e.to_status())?;
        let input = request.into_inner();
        self.queue_mutation(&actor, input).await
    }

    async fn get_git_hub_operation(
        &self,
        request: Request<v1::GetGitHubOperationRequest>,
    ) -> Result<Response<v1::GetGitHubOperationResponse>, Status> {
        let actor = self
            .authenticate(&request)
            .await
            .map_err(|e| e.to_status())?;
        self.delegate_github_capability(
            &actor,
            GitHubCapability::OperationGet,
            GitHubCoreTarget {
                project_id: Some(parse_uuid(&request.get_ref().project_id)?),
                ..GitHubCoreTarget::default()
            },
        )
        .await?;
        let input = request.into_inner();
        let project_id = parse_uuid(&input.project_id)?;
        let operation_id = parse_uuid(&input.operation_id)?;
        repository::project_role(&self.pool, actor.id, project_id)
            .await
            .map_err(|e| e.to_status())?;
        let operation = write_repository::load_operation(&self.pool, project_id, operation_id)
            .await
            .map_err(|e| e.to_status())?;
        Ok(Response::new(v1::GetGitHubOperationResponse {
            operation: Some(operation_to_proto(&operation)),
        }))
    }

    async fn list_git_hub_operations(
        &self,
        request: Request<v1::ListGitHubOperationsRequest>,
    ) -> Result<Response<v1::ListGitHubOperationsResponse>, Status> {
        let actor = self
            .authenticate(&request)
            .await
            .map_err(|e| e.to_status())?;
        self.delegate_github_capability(
            &actor,
            GitHubCapability::OperationList,
            GitHubCoreTarget {
                project_id: Some(parse_uuid(&request.get_ref().project_id)?),
                ..GitHubCoreTarget::default()
            },
        )
        .await?;
        let input = request.into_inner();
        let project_id = parse_uuid(&input.project_id)?;
        let binding_id = input.binding_id.as_deref().map(parse_uuid).transpose()?;
        repository::project_role(&self.pool, actor.id, project_id)
            .await
            .map_err(|e| e.to_status())?;
        let limit = page_size(input.page_size);
        let offset = input
            .page_token
            .as_deref()
            .unwrap_or("0")
            .parse::<i64>()
            .ok()
            .filter(|offset| *offset >= 0)
            .ok_or_else(|| {
                ApiError::InvalidArgument("page_token is invalid".to_owned()).to_status()
            })?;
        let operations = write_repository::list_operations(
            &self.pool,
            project_id,
            binding_id,
            i64::from(limit),
            offset,
        )
        .await
        .map_err(|e| e.to_status())?;
        Ok(Response::new(v1::ListGitHubOperationsResponse {
            operations: operations.iter().map(operation_to_proto).collect(),
            next_page_token: (operations.len() == limit as usize)
                .then(|| (offset + i64::from(limit)).to_string()),
        }))
    }

    async fn reconcile_git_hub_operation(
        &self,
        request: Request<v1::ReconcileGitHubOperationRequest>,
    ) -> Result<Response<v1::ReconcileGitHubOperationResponse>, Status> {
        self.require_writes_enabled()?;
        let (project_id, operation) = self
            .authorize_operation_action(request, false, GitHubCapability::OperationReconcile)
            .await?;
        let operation = write_repository::request_reconcile(
            &self.pool,
            project_id,
            operation.id,
            self.retention_days(),
        )
        .await
        .map_err(|e| e.to_status())?;
        Ok(Response::new(v1::ReconcileGitHubOperationResponse {
            operation: Some(operation_to_proto(&operation)),
        }))
    }

    async fn retry_git_hub_operation(
        &self,
        request: Request<v1::RetryGitHubOperationRequest>,
    ) -> Result<Response<v1::RetryGitHubOperationResponse>, Status> {
        self.require_writes_enabled()?;
        let (project_id, operation) = self
            .authorize_operation_action(request, false, GitHubCapability::OperationRetry)
            .await?;
        let operation = write_repository::retry_operation(
            &self.pool,
            project_id,
            operation.id,
            self.retention_days(),
        )
        .await
        .map_err(|e| e.to_status())?;
        Ok(Response::new(v1::RetryGitHubOperationResponse {
            operation: Some(operation_to_proto(&operation)),
        }))
    }

    async fn abandon_git_hub_operation(
        &self,
        request: Request<v1::AbandonGitHubOperationRequest>,
    ) -> Result<Response<v1::AbandonGitHubOperationResponse>, Status> {
        let input = request.get_ref();
        let reason = input.reason.clone();
        let (project_id, operation) = self
            .authorize_operation_action(request, true, GitHubCapability::OperationAbandon)
            .await?;
        let operation = write_repository::abandon_operation(
            &self.pool,
            project_id,
            operation.id,
            &reason,
            self.retention_days(),
        )
        .await
        .map_err(|e| e.to_status())?;
        Ok(Response::new(v1::AbandonGitHubOperationResponse {
            operation: Some(operation_to_proto(&operation)),
        }))
    }
}

impl GitHubApi {
    #[allow(clippy::result_large_err)]
    pub(crate) async fn queue_mutation(
        &self,
        actor: &AuthenticatedUser,
        input: v1::SubmitGitHubMutationRequest,
    ) -> Result<Response<v1::SubmitGitHubMutationResponse>, Status> {
        self.require_writes_enabled()?;
        let project_id = parse_uuid(&input.project_id)?;
        let binding_id = parse_uuid(&input.binding_id)?;
        let client_id = parse_uuid(&input.client_id)?;
        let command_id = parse_uuid(&input.command_id)?;
        let mutation = parse_github_mutation(
            input
                .mutation
                .ok_or_else(|| ApiError::InvalidArgument("mutation is required".to_owned()))
                .map_err(|error| error.to_status())?,
        )
        .map_err(|e| e.to_status())?;
        self.delegate_github_capability(
            actor,
            github_capability_for_mutation(&mutation),
            GitHubCoreTarget {
                project_id: Some(project_id),
                binding_id: Some(binding_id),
                ..GitHubCoreTarget::default()
            },
        )
        .await?;
        self.authorize_binding(actor, project_id, binding_id, GitHubEffectiveAccess::Write)
            .await
            .map_err(|e| e.to_status())?;
        // Resolve exact replays before testing version preconditions for new work.
        // The operation itself may have advanced the provider source version.
        let expected_source_version = expected_source_version(&mutation);
        let payload = serde_json::to_vec(&mutation).map_err(|_| ApiError::Internal.to_status())?;
        let operation = write_repository::submit_operation(
            &self.pool,
            SubmitOperation {
                client_id,
                command_id,
                project_id,
                binding_id,
                actor_id: actor.id,
                mutation: &mutation,
                request_payload: &payload,
                request_summary: mutation_summary(&mutation),
                expected_projection_revision: input.expected_projection_revision,
                expected_source_version,
                target_object_id: mutation.target_object_id(),
                retention_days: self.retention_days(),
                automation: None,
            },
        )
        .await
        .map_err(|e| e.to_status())?;
        Ok(Response::new(v1::SubmitGitHubMutationResponse {
            operation: Some(operation_to_proto(&operation)),
        }))
    }

    fn retention_days(&self) -> i32 {
        self.retention_days
    }

    #[allow(clippy::result_large_err)]
    fn require_writes_enabled(&self) -> Result<(), Status> {
        if self.config.writes_enabled {
            Ok(())
        } else {
            Err(ApiError::Unsupported(
                "GitHub write actions are disabled by server configuration".to_owned(),
            )
            .to_status())
        }
    }

    #[allow(clippy::result_large_err)]
    async fn authorize_operation_action<T>(
        &self,
        request: Request<T>,
        abandon: bool,
        capability: GitHubCapability,
    ) -> Result<(Uuid, GitHubOperation), Status>
    where
        T: OperationRequest,
    {
        let actor = self
            .authenticate(&request)
            .await
            .map_err(|e| e.to_status())?;
        let (project_id, operation_id) = request.into_inner().operation_ids()?;
        let operation = write_repository::load_operation(&self.pool, project_id, operation_id)
            .await
            .map_err(|e| e.to_status())?;
        let role = repository::project_role(&self.pool, actor.id, project_id)
            .await
            .map_err(|e| e.to_status())?;
        if !role.can_write() {
            return Err(ApiError::PermissionDenied.to_status());
        }
        if !abandon {
            self.authorize_binding(
                &actor,
                project_id,
                operation.binding_id,
                GitHubEffectiveAccess::Write,
            )
            .await
            .map_err(|e| e.to_status())?;
        }
        self.delegate_github_capability(
            &actor,
            capability,
            GitHubCoreTarget {
                project_id: Some(project_id),
                binding_id: (!abandon).then_some(operation.binding_id),
                ..GitHubCoreTarget::default()
            },
        )
        .await?;
        Ok((project_id, operation))
    }
}

#[allow(clippy::result_large_err)]
trait OperationRequest {
    fn operation_ids(self) -> Result<(Uuid, Uuid), Status>;
}

impl OperationRequest for v1::ReconcileGitHubOperationRequest {
    fn operation_ids(self) -> Result<(Uuid, Uuid), Status> {
        Ok((
            parse_uuid(&self.project_id)?,
            parse_uuid(&self.operation_id)?,
        ))
    }
}

impl OperationRequest for v1::RetryGitHubOperationRequest {
    fn operation_ids(self) -> Result<(Uuid, Uuid), Status> {
        Ok((
            parse_uuid(&self.project_id)?,
            parse_uuid(&self.operation_id)?,
        ))
    }
}

impl OperationRequest for v1::AbandonGitHubOperationRequest {
    fn operation_ids(self) -> Result<(Uuid, Uuid), Status> {
        Ok((
            parse_uuid(&self.project_id)?,
            parse_uuid(&self.operation_id)?,
        ))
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

fn github_watch_event_to_proto(event: GitHubWatchEvent) -> v1::WatchGitHubChangesResponse {
    let payload = match event {
        GitHubWatchEvent::Event(event) => {
            let changes = event
                .changes
                .into_iter()
                .map(|change| v1::GitHubProjectionChange {
                    change: Some(match change {
                        GitHubProjectionChange::ObjectId(value) => {
                            v1::git_hub_projection_change::Change::ObjectId(value)
                        }
                        GitHubProjectionChange::TombstonedExternalObjectId(value) => {
                            v1::git_hub_projection_change::Change::TombstonedExternalObjectId(value)
                        }
                        GitHubProjectionChange::RepositoryUpdated => {
                            v1::git_hub_projection_change::Change::RepositoryUpdated(true)
                        }
                    }),
                })
                .collect();
            v1::watch_git_hub_changes_response::Payload::Event(v1::GitHubProjectionEvent {
                binding_id: event.binding_id.to_string(),
                revision: event.revision,
                changes,
                occurred_at: Some(timestamp(event.occurred_at)),
            })
        }
        GitHubWatchEvent::ResetRequired(reset) => {
            v1::watch_git_hub_changes_response::Payload::ResetRequired(v1::ResetRequired {
                current_revision: reset.current_revision,
                minimum_retained_revision: reset.minimum_retained_revision,
                reason: reset_reason_to_string(reset.reason).to_owned(),
            })
        }
        GitHubWatchEvent::Heartbeat {
            revision, sent_at, ..
        } => v1::watch_git_hub_changes_response::Payload::Heartbeat(v1::Heartbeat {
            project_revision: revision,
            sent_at: Some(timestamp(sent_at)),
        }),
    };
    v1::WatchGitHubChangesResponse {
        payload: Some(payload),
    }
}

fn github_projection_event_from_proto(
    event: v1::GitHubProjectionEvent,
) -> Result<GitHubProjectionEvent, CoreError> {
    let binding_id = Uuid::parse_str(&event.binding_id).map_err(|_| CoreError::Internal)?;
    let occurred_at = event
        .occurred_at
        .and_then(|value| DateTime::from_timestamp(value.seconds, u32::try_from(value.nanos).ok()?))
        .ok_or(CoreError::Internal)?;
    let changes = event
        .changes
        .into_iter()
        .filter_map(|change| match change.change {
            Some(v1::git_hub_projection_change::Change::ObjectId(value)) => {
                Some(GitHubProjectionChange::ObjectId(value))
            }
            Some(v1::git_hub_projection_change::Change::TombstonedExternalObjectId(value)) => {
                Some(GitHubProjectionChange::TombstonedExternalObjectId(value))
            }
            Some(v1::git_hub_projection_change::Change::RepositoryUpdated(true)) => {
                Some(GitHubProjectionChange::RepositoryUpdated)
            }
            Some(v1::git_hub_projection_change::Change::RepositoryUpdated(false)) | None => None,
        })
        .collect();
    Ok(GitHubProjectionEvent {
        binding_id,
        revision: event.revision,
        changes,
        occurred_at,
    })
}

fn github_core_error_to_api(error: CoreError) -> ApiError {
    match error {
        CoreError::InvalidArgument(message) => ApiError::InvalidArgument(message),
        CoreError::Unauthenticated => ApiError::Unauthenticated,
        CoreError::PermissionDenied => ApiError::PermissionDenied,
        CoreError::NotFound(message) => ApiError::NotFound(message),
        CoreError::Conflict {
            current_revision,
            entity_id,
            current_entity_version,
        } => ApiError::Conflict {
            current_revision,
            entity_id,
            current_entity_version,
        },
        CoreError::WorkspaceConflict {
            workspace_id,
            current_workspace_version,
        } => ApiError::WorkspaceConflict {
            workspace_id,
            current_workspace_version,
        },
        CoreError::ResetRequired {
            current_revision,
            minimum_retained_revision,
            reason,
        } => ApiError::ResetRequired {
            current_revision,
            minimum_retained_revision,
            reason,
        },
        CoreError::AlreadyExists(message) => ApiError::AlreadyExists(message),
        CoreError::FailedPrecondition(message) => ApiError::FailedPrecondition(message),
        CoreError::ResourceExhausted(message) => ApiError::ResourceExhausted(message),
        CoreError::Unavailable(message) => ApiError::Unavailable(message),
        CoreError::Unsupported(message) => ApiError::Unsupported(message),
        CoreError::DeadlineExceeded => ApiError::DeadlineExceeded,
        CoreError::Cancelled => ApiError::Cancelled,
        CoreError::Internal => ApiError::Internal,
    }
}

fn github_core_error_to_status(error: CoreError) -> Status {
    github_core_error_to_api(error).to_status()
}

fn github_api_error_to_core(error: ApiError) -> CoreError {
    match error {
        ApiError::InvalidArgument(message) => CoreError::InvalidArgument(message),
        ApiError::Unauthenticated => CoreError::Unauthenticated,
        ApiError::PermissionDenied => CoreError::PermissionDenied,
        ApiError::NotFound(message) => CoreError::NotFound(message),
        ApiError::Conflict {
            current_revision,
            entity_id,
            current_entity_version,
        } => CoreError::Conflict {
            current_revision,
            entity_id,
            current_entity_version,
        },
        ApiError::WorkspaceConflict {
            workspace_id,
            current_workspace_version,
        } => CoreError::WorkspaceConflict {
            workspace_id,
            current_workspace_version,
        },
        ApiError::WorkspaceInvite {
            code,
            message,
            workspace_id: _,
        } => match code {
            domain::WorkspaceInviteErrorCode::NotFound
            | domain::WorkspaceInviteErrorCode::WorkspaceNotFound => CoreError::NotFound(message),
            domain::WorkspaceInviteErrorCode::RoleForbidden => CoreError::PermissionDenied,
            domain::WorkspaceInviteErrorCode::AlreadyAccepted => CoreError::AlreadyExists(message),
            domain::WorkspaceInviteErrorCode::Expired
            | domain::WorkspaceInviteErrorCode::Revoked => CoreError::FailedPrecondition(message),
        },
        ApiError::ResetRequired {
            current_revision,
            minimum_retained_revision,
            reason,
        } => CoreError::ResetRequired {
            current_revision,
            minimum_retained_revision,
            reason,
        },
        ApiError::AlreadyExists(message) => CoreError::AlreadyExists(message),
        ApiError::ResourceExhausted(message) => CoreError::ResourceExhausted(message),
        ApiError::FailedPrecondition(message) => CoreError::FailedPrecondition(message),
        ApiError::Unavailable(message) => CoreError::Unavailable(message),
        ApiError::Unsupported(message) => CoreError::Unsupported(message),
        ApiError::DeadlineExceeded => CoreError::DeadlineExceeded,
        ApiError::Cancelled => CoreError::Cancelled,
        ApiError::Internal => CoreError::Internal,
    }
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

fn github_capability_for_mutation(mutation: &GitHubMutation) -> GitHubCapability {
    match mutation {
        GitHubMutation::CreateIssue { .. } => GitHubCapability::IssueCreate,
        GitHubMutation::CreateDiscussion { .. } => GitHubCapability::DiscussionCreate,
        GitHubMutation::AddComment { .. } => GitHubCapability::CommentCreate,
        GitHubMutation::SetLabels { .. } => GitHubCapability::IssueSetLabels,
        GitHubMutation::SetAssignees { .. } => GitHubCapability::IssueSetAssignees,
        GitHubMutation::SetMilestone { .. } => GitHubCapability::IssueSetMilestone,
        GitHubMutation::SetState { .. } => GitHubCapability::IssueSetState,
        GitHubMutation::CreatePullRequest { .. } => GitHubCapability::PullRequestCreate,
    }
}

fn expected_source_version(mutation: &GitHubMutation) -> Option<String> {
    match mutation {
        GitHubMutation::AddComment {
            expected_source_version,
            ..
        }
        | GitHubMutation::SetLabels {
            expected_source_version,
            ..
        }
        | GitHubMutation::SetAssignees {
            expected_source_version,
            ..
        }
        | GitHubMutation::SetMilestone {
            expected_source_version,
            ..
        }
        | GitHubMutation::SetState {
            expected_source_version,
            ..
        } => Some(expected_source_version.clone()),
        _ => None,
    }
}

fn mutation_summary(mutation: &GitHubMutation) -> serde_json::Value {
    let mut summary = serde_json::json!({
        "kind": mutation.kind().as_str(),
        "target_object_id": mutation.target_object_id(),
    });
    let object = summary.as_object_mut().expect("summary must be object");
    match mutation {
        GitHubMutation::CreateIssue {
            title,
            body_markdown,
            labels,
            assignee_logins,
            milestone_number,
        } => {
            object.insert("title".to_owned(), serde_json::json!(title));
            object.insert(
                "body_sha256".to_owned(),
                serde_json::json!(hex::encode(Sha256::digest(body_markdown.as_bytes()))),
            );
            object.insert("labels".to_owned(), serde_json::json!(labels));
            object.insert("assignees".to_owned(), serde_json::json!(assignee_logins));
            object.insert(
                "milestone_number".to_owned(),
                serde_json::json!(milestone_number),
            );
        }
        GitHubMutation::CreateDiscussion {
            category_id,
            title,
            body_markdown,
        } => {
            object.insert("category_id".to_owned(), serde_json::json!(category_id));
            object.insert("title".to_owned(), serde_json::json!(title));
            object.insert(
                "body_sha256".to_owned(),
                serde_json::json!(hex::encode(Sha256::digest(body_markdown.as_bytes()))),
            );
        }
        GitHubMutation::AddComment { body_markdown, .. } => {
            object.insert(
                "body_sha256".to_owned(),
                serde_json::json!(hex::encode(Sha256::digest(body_markdown.as_bytes()))),
            );
        }
        GitHubMutation::SetLabels { labels, .. } => {
            object.insert("labels".to_owned(), serde_json::json!(labels));
        }
        GitHubMutation::SetAssignees {
            assignee_logins, ..
        } => {
            object.insert("assignees".to_owned(), serde_json::json!(assignee_logins));
        }
        GitHubMutation::SetMilestone {
            milestone_number, ..
        } => {
            object.insert(
                "milestone_number".to_owned(),
                serde_json::json!(milestone_number),
            );
        }
        GitHubMutation::SetState { state, .. } => {
            object.insert("state".to_owned(), serde_json::json!(state.as_str()));
        }
        GitHubMutation::CreatePullRequest {
            title,
            body_markdown,
            head_ref,
            base_ref,
            draft,
        } => {
            object.insert("title".to_owned(), serde_json::json!(title));
            object.insert(
                "body_sha256".to_owned(),
                serde_json::json!(hex::encode(Sha256::digest(body_markdown.as_bytes()))),
            );
            object.insert("head_ref".to_owned(), serde_json::json!(head_ref));
            object.insert("base_ref".to_owned(), serde_json::json!(base_ref));
            object.insert("draft".to_owned(), serde_json::json!(draft));
        }
    }
    summary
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

fn projected_object_freshness(
    object: &ObjectRecord,
    binding: &BindingRecord,
    config: &GitHubIntegrationConfig,
) -> GitHubFreshness {
    let freshness = effective_freshness(binding, config);
    // Historical check runs and reviews may no longer be visited by the current scan.
    // A fresh binding does not imply that those individual observations are fresh.
    if freshness == GitHubFreshness::Fresh
        && matches!(object.kind.as_str(), "review" | "check_run" | "commit")
    {
        compute_freshness(
            freshness,
            Some(object.last_synced_at),
            Utc::now(),
            chrono::Duration::from_std(config.freshness_budget)
                .unwrap_or_else(|_| chrono::Duration::minutes(10)),
        )
    } else {
        freshness
    }
}

fn object_to_proto(object: &ObjectRecord, freshness: GitHubFreshness) -> v1::GitHubObject {
    let visible = object.visibility == "visible";
    let mut metadata = if visible {
        object.metadata.clone()
    } else {
        serde_json::json!({})
    };
    if let Some(map) = metadata.as_object_mut() {
        map.remove("body");
    }
    v1::GitHubObject {
        object_id: object.id.to_string(),
        binding_id: object.binding_id.to_string(),
        kind: object_kind_to_proto(&object.kind) as i32,
        external_object_id: object.external_object_id.clone(),
        parent_external_object_id: object.parent_external_object_id.clone(),
        source_version: object.source_version.clone(),
        title: visible.then(|| object.title.clone()).flatten(),
        workflow_state: visible.then(|| object.workflow_state.clone()).flatten(),
        author_login: visible.then(|| object.author_login.clone()).flatten(),
        source_url: object.source_url.clone(),
        external_updated_at: object.external_updated_at.map(timestamp),
        last_synced_at: Some(timestamp(object.last_synced_at)),
        freshness: freshness_to_proto(freshness.as_str()) as i32,
        metadata_json: metadata.to_string(),
        is_truncated: object.is_truncated,
        visibility: visibility_to_proto(&object.visibility) as i32,
        tombstoned_at: object.tombstoned_at.map(timestamp),
    }
}

fn source_comment_to_proto(
    object_id: Uuid,
    comment: &super::model::GitHubSourceCommentData,
) -> v1::GitHubSourceComment {
    v1::GitHubSourceComment {
        comment_id: Uuid::new_v5(&object_id, comment.external_comment_id.as_bytes()).to_string(),
        external_comment_id: comment.external_comment_id.clone(),
        parent_external_comment_id: comment.parent_external_comment_id.clone(),
        author_login: comment.author_login.clone(),
        body_markdown: comment.body_markdown.clone(),
        is_truncated: comment.is_truncated,
        source_created_at: comment.source_created_at.map(timestamp),
        source_updated_at: comment.source_updated_at.map(timestamp),
        provider_position: comment.provider_position,
        source_url: comment.source_url.clone(),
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

fn unseen_page_comments(
    previous_comment_ids: &HashSet<String>,
    comments: &[super::model::GitHubSourceCommentData],
) -> Vec<super::model::GitHubSourceCommentData> {
    comments
        .iter()
        .filter(|comment| !previous_comment_ids.contains(&comment.external_comment_id))
        .cloned()
        .collect()
}

fn source_comment_record(
    object_id: Uuid,
    comment: &super::model::GitHubSourceCommentData,
) -> repository::CommentRecord {
    repository::CommentRecord {
        id: Uuid::new_v5(&object_id, comment.external_comment_id.as_bytes()),
        external_comment_id: comment.external_comment_id.clone(),
        parent_external_comment_id: comment.parent_external_comment_id.clone(),
        author_login: comment.author_login.clone(),
        body_markdown: comment.body_markdown.clone(),
        is_truncated: comment.is_truncated,
        source_created_at: comment.source_created_at,
        source_updated_at: comment.source_updated_at,
        provider_position: comment.provider_position,
        source_url: comment.source_url.clone(),
    }
}

fn source_comment_matches(
    expected: &repository::CommentRecord,
    observed: &super::model::GitHubSourceCommentData,
) -> bool {
    expected.external_comment_id == observed.external_comment_id
        && expected.parent_external_comment_id == observed.parent_external_comment_id
        && expected.author_login == observed.author_login
        && expected.body_markdown == observed.body_markdown
        && expected.is_truncated == observed.is_truncated
        && expected
            .source_created_at
            .map(|value| value.timestamp_micros())
            == observed
                .source_created_at
                .map(|value| value.timestamp_micros())
        && expected
            .source_updated_at
            .map(|value| value.timestamp_micros())
            == observed
                .source_updated_at
                .map(|value| value.timestamp_micros())
        && expected.provider_position == observed.provider_position
        && expected.source_url == observed.source_url
}

#[cfg(test)]
mod source_comment_verification_tests {
    use super::*;
    use crate::github::model::{
        GitHubCredentials, GitHubFetchRequest, GitHubFetchResponse, GitHubObjectData,
        GitHubSourceCommentData, GitHubSourceDocumentData,
    };
    use chrono::TimeZone;

    struct SnapshotSource {
        kind: GitHubObjectKind,
        second_version: &'static str,
        second_document_body: &'static str,
        second_body_truncated: bool,
        second_body: &'static str,
        provider_count: u64,
    }

    #[async_trait::async_trait]
    impl GitHubSource for SnapshotSource {
        async fn fetch(
            &self,
            _config: &GitHubRemoteConfig,
            _credentials: &GitHubCredentials,
            request: GitHubFetchRequest,
        ) -> Result<GitHubFetchResponse, GitHubFetchError> {
            let GitHubFetchRequest::SourceDocument { cursor, .. } = request else {
                panic!("only source document requests are expected")
            };
            let (version, id, exhausted) = match cursor.as_deref() {
                None => ("v1", "10", false),
                Some("2") => (self.second_version, "11", true),
                _ => panic!("unexpected cursor"),
            };
            Ok(GitHubFetchResponse::SourceDocument(
                GitHubSourceDocumentData {
                    object: GitHubObjectData {
                        kind: self.kind,
                        external_object_id: "1".into(),
                        parent_external_object_id: None,
                        source_version: version.into(),
                        title: Some("Issue".into()),
                        workflow_state: Some("open".into()),
                        author_login: Some("octocat".into()),
                        source_url: "https://github.com/o/r/issues/1".into(),
                        external_updated_at: None,
                        metadata: serde_json::json!({"number": 1}),
                        is_truncated: false,
                    },
                    body_markdown: if exhausted {
                        self.second_document_body.into()
                    } else {
                        "body".into()
                    },
                    body_is_truncated: exhausted && self.second_body_truncated,
                    comments_are_truncated: false,
                    provider_comment_count: Some(self.provider_count),
                    comments: vec![GitHubSourceCommentData {
                        external_comment_id: id.into(),
                        parent_external_comment_id: None,
                        author_login: Some("octocat".into()),
                        body_markdown: if id == "11" {
                            self.second_body.into()
                        } else {
                            id.into()
                        },
                        is_truncated: false,
                        source_created_at: Some(Utc.timestamp_opt(1, 0).unwrap()),
                        source_updated_at: None,
                        provider_position: i64::from(exhausted),
                        source_url: None,
                    }],
                    next_cursor: (!exhausted).then(|| "2".into()),
                    exhausted,
                },
            ))
        }
    }

    fn config() -> GitHubRemoteConfig {
        GitHubRemoteConfig {
            host: "github.com".into(),
            web_base: "https://github.com".into(),
            rest_base: "https://api.github.com".into(),
            graphql_url: "https://api.github.com/graphql".into(),
            app_id: 1,
            client_id: "client".into(),
            installation_id: 2,
            app_private_key_ref: "unused".into(),
            user_agent: "test".into(),
            capability_profile: "github.com-v1".into(),
        }
    }

    fn credentials() -> GitHubCredentials {
        GitHubCredentials {
            installation_token: zeroize::Zeroizing::new("token".into()),
            user_token: None,
            github_login: Some("octocat".into()),
        }
    }

    fn expected_comment(id: &str, body: &str, position: i64) -> repository::CommentRecord {
        repository::CommentRecord {
            id: Uuid::new_v4(),
            external_comment_id: id.into(),
            parent_external_comment_id: None,
            author_login: Some("octocat".into()),
            body_markdown: body.into(),
            is_truncated: false,
            source_created_at: Some(Utc.timestamp_opt(1, 0).unwrap()),
            source_updated_at: None,
            provider_position: position,
            source_url: None,
        }
    }

    async fn verify(
        source: SnapshotSource,
        expected_comments: Vec<repository::CommentRecord>,
    ) -> Result<super::super::model::GitHubSourceDocumentData, ApiError> {
        verify_source_comment_snapshot(
            &source,
            &CancellationToken::new(),
            &config(),
            &credentials(),
            "o/r",
            source.kind,
            "1",
            Some(1),
            1,
            "v1",
            "body",
            false,
            &expected_comments,
        )
        .await
    }

    fn source(kind: GitHubObjectKind) -> SnapshotSource {
        SnapshotSource {
            kind,
            second_version: "v1",
            second_document_body: "body",
            second_body_truncated: false,
            second_body: "11",
            provider_count: 2,
        }
    }

    #[test]
    fn continuation_response_filters_identity_already_returned() {
        let comment_10 = GitHubSourceCommentData {
            external_comment_id: "10".into(),
            parent_external_comment_id: None,
            author_login: Some("octocat".into()),
            body_markdown: "10".into(),
            is_truncated: false,
            source_created_at: Some(Utc.timestamp_opt(1, 0).unwrap()),
            source_updated_at: None,
            provider_position: 0,
            source_url: None,
        };
        let comment_11 = GitHubSourceCommentData {
            external_comment_id: "11".into(),
            parent_external_comment_id: None,
            author_login: Some("octocat".into()),
            body_markdown: "11".into(),
            is_truncated: false,
            source_created_at: Some(Utc.timestamp_opt(1, 0).unwrap()),
            source_updated_at: None,
            provider_position: 1,
            source_url: None,
        };
        let previous = HashSet::from(["10".to_owned()]);
        let filtered = unseen_page_comments(&previous, &[comment_10, comment_11]);
        assert_eq!(
            filtered
                .iter()
                .map(|comment| comment.external_comment_id.as_str())
                .collect::<Vec<_>>(),
            vec!["11"]
        );
    }

    #[tokio::test]
    async fn final_verification_rejects_source_body_and_truncation_changes_for_all_kinds() {
        let expected = vec![
            expected_comment("10", "10", 0),
            expected_comment("11", "11", 1),
        ];
        for kind in [
            GitHubObjectKind::Issue,
            GitHubObjectKind::PullRequest,
            GitHubObjectKind::Discussion,
        ] {
            let mut changed = source(kind);
            changed.second_document_body = "same-version changed body";
            let error = verify(changed, expected.clone())
                .await
                .expect_err("same-version source body change must fail verification");
            assert!(error.to_string().contains("snapshot changed"), "{kind:?}");

            let mut truncated = source(kind);
            truncated.second_body_truncated = true;
            let error = verify(truncated, expected.clone())
                .await
                .expect_err("same-version body truncation change must fail verification");
            assert!(error.to_string().contains("snapshot changed"), "{kind:?}");
        }
    }

    #[tokio::test]
    async fn final_verification_rejects_same_version_comment_count_content_and_size_changes() {
        let expected = vec![
            expected_comment("10", "10", 0),
            expected_comment("11", "11", 1),
        ];
        let mut changed = source(GitHubObjectKind::Issue);
        changed.second_body = "changed";
        let error = verify(changed, expected.clone())
            .await
            .expect_err("same-version comment body change must fail verification");
        assert!(error.to_string().contains("content changed"));

        let mut count_mismatch = source(GitHubObjectKind::Issue);
        count_mismatch.provider_count = 3;
        let error = verify(count_mismatch, expected.clone())
            .await
            .expect_err("provider count mismatch must fail verification");
        assert!(error.to_string().contains("provider comment count"));

        let error = verify(
            source(GitHubObjectKind::Issue),
            vec![
                expected_comment("10", "10", 0),
                expected_comment("12", "12", 1),
            ],
        )
        .await
        .expect_err("skipped identity must fail verification");
        assert!(error.to_string().contains("content changed"));

        let mut version_changed = source(GitHubObjectKind::Issue);
        version_changed.second_version = "v2";
        let error = verify(version_changed, expected)
            .await
            .expect_err("changed page version must fail verification");
        assert!(error.to_string().contains("snapshot changed"));
    }
}
