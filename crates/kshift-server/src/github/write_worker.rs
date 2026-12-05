use std::sync::Arc;

use chrono::Utc;
use domain::{
    github_write::{
        GitHubMutation, GitHubOperation, GitHubOperationErrorClass, GitHubOperationState,
    },
    integration::{GitHubEffectiveAccess, GitHubObjectKind},
};
use tokio_util::sync::CancellationToken;
use uuid::Uuid;

use crate::{config::GitHubIntegrationConfig, github::repository};

use super::{
    client::refresh_user_access_token,
    model::{
        GitHubCredentials, GitHubFetchRequest, GitHubFetchResponse, GitHubRemoteConfig,
        GitHubSource, GitHubWriteFailure, GitHubWriteOutcome, GitHubWriteRequest,
        GitHubWriteSource, GitHubWriteTarget,
    },
    secret::SecretResolver,
    sync_worker::{AppInstallationTokenSource, InstallationTokenSource},
    write_repository::{self, OperationWork},
};

/// Outbound GitHub write dispatcher and reconciliation worker.
struct VerifiedWriteCredentials {
    credentials: GitHubCredentials,
    github_actor_id: i64,
    github_actor_login: String,
}

pub struct GitHubWriteWorker {
    pool: sqlx::PgPool,
    write_source: Arc<dyn GitHubWriteSource>,
    read_source: Arc<dyn GitHubSource>,
    secrets: Arc<dyn SecretResolver>,
    token_source: Arc<dyn InstallationTokenSource>,
    config: GitHubIntegrationConfig,
    shutdown: CancellationToken,
    lease_owner: Uuid,
}

/// Spawn the GitHub write and reconciliation worker.
pub fn spawn(
    pool: sqlx::PgPool,
    write_source: Arc<dyn GitHubWriteSource>,
    read_source: Arc<dyn GitHubSource>,
    secrets: Arc<dyn SecretResolver>,
    config: GitHubIntegrationConfig,
    shutdown: CancellationToken,
) -> tokio::task::JoinHandle<()> {
    let worker = GitHubWriteWorker::new(
        pool,
        write_source,
        read_source,
        secrets,
        Arc::new(AppInstallationTokenSource),
        config,
        shutdown,
    );
    tokio::spawn(worker.run_forever())
}

impl GitHubWriteWorker {
    pub fn new(
        pool: sqlx::PgPool,
        write_source: Arc<dyn GitHubWriteSource>,
        read_source: Arc<dyn GitHubSource>,
        secrets: Arc<dyn SecretResolver>,
        token_source: Arc<dyn InstallationTokenSource>,
        config: GitHubIntegrationConfig,
        shutdown: CancellationToken,
    ) -> Self {
        Self {
            pool,
            write_source,
            read_source,
            secrets,
            token_source,
            config,
            shutdown,
            lease_owner: Uuid::new_v4(),
        }
    }

    pub async fn run_forever(self) {
        while !self.shutdown.is_cancelled() {
            match self.run_once().await {
                Ok(true) => {}
                Ok(false) | Err(_) => {
                    tokio::select! {
                        _ = self.shutdown.cancelled() => return,
                        _ = tokio::time::sleep(std::time::Duration::from_secs(5)) => {}
                    }
                }
            }
        }
    }

    pub async fn run_once(&self) -> Result<bool, contract::ApiError> {
        let lease = chrono::Duration::from_std(
            self.config.request_timeout + std::time::Duration::from_secs(60),
        )
        .unwrap_or_else(|_| chrono::Duration::minutes(5));
        let Some(work) =
            write_repository::claim_due_operation(&self.pool, self.lease_owner, lease).await?
        else {
            return Ok(false);
        };
        self.process(work).await?;
        Ok(true)
    }

    async fn process(&self, work: OperationWork) -> Result<(), contract::ApiError> {
        if work.recovered_in_flight {
            write_repository::mark_operation_unknown(
                &self.pool,
                work.operation.id,
                work.operation.attempt_count,
                GitHubOperationErrorClass::Ambiguous,
                "worker lease expired after send was fenced",
                None,
                None,
                None,
                None,
                self.lease_owner,
                self.retention_days(),
            )
            .await?;
            return Ok(());
        }

        let mutation: GitHubMutation = match serde_json::from_slice(&work.payload) {
            Ok(mutation) => mutation,
            Err(_) => {
                return self
                    .fail(
                        &work,
                        GitHubOperationErrorClass::InvalidResponse,
                        "stored GitHub operation payload is invalid",
                        false,
                    )
                    .await;
            }
        };
        if let Err(message) = mutation.validate() {
            return self
                .fail(
                    &work,
                    GitHubOperationErrorClass::Validation,
                    &message,
                    false,
                )
                .await;
        }
        if work.binding.state != "enabled"
            || work.connection.state != "active"
            || work.binding.archived
        {
            return self
                .fail(
                    &work,
                    GitHubOperationErrorClass::Conflict,
                    "GitHub binding is no longer writable",
                    false,
                )
                .await;
        }
        if work.operation.target_object_id.is_some() && work.target.is_none() {
            return self
                .fail(
                    &work,
                    GitHubOperationErrorClass::Conflict,
                    "GitHub write target is no longer visible",
                    false,
                )
                .await;
        }
        // A successful send can itself advance these versions. They fence
        // writes, not marker-based, read-only reconciliation of an Unknown.
        if work.operation.state != GitHubOperationState::Unknown {
            if let Some(expected_revision) = work.operation.expected_projection_revision {
                if expected_revision != work.binding.projection_revision {
                    return self
                        .fail(
                            &work,
                            GitHubOperationErrorClass::Conflict,
                            "GitHub projection revision changed before submission",
                            false,
                        )
                        .await;
                }
            }
            if let Some(target) = work.target.as_ref() {
                if validate_target_version(&work.operation, target).is_err() {
                    return self
                        .fail(
                            &work,
                            GitHubOperationErrorClass::Conflict,
                            "GitHub target changed before submission",
                            false,
                        )
                        .await;
                }
            }
        }
        let credentials = match self.write_credentials(&work).await {
            Ok(credentials) => credentials,
            Err(class) => {
                return self
                    .fail(
                        &work,
                        class,
                        "GitHub write authorization could not be verified",
                        false,
                    )
                    .await;
            }
        };
        let remote = remote_config(&work.connection, &self.config);
        let repository_data = match self
            .read_source
            .fetch(
                &remote,
                &credentials.credentials,
                GitHubFetchRequest::Repository {
                    full_name: work.binding.full_name.clone(),
                },
            )
            .await
        {
            Ok(GitHubFetchResponse::Repository(repository)) => repository,
            Ok(_) => {
                return self
                    .fail(
                        &work,
                        GitHubOperationErrorClass::InvalidResponse,
                        "repository metadata response is invalid",
                        false,
                    )
                    .await
            }
            Err(error) => {
                return self
                    .fail(
                        &work,
                        classify_fetch_error(&error),
                        &error.message,
                        error.retryable(),
                    )
                    .await
            }
        };
        let target = match work.target.as_ref() {
            Some(target) => {
                let Some(kind) = GitHubObjectKind::parse(&target.kind) else {
                    return self
                        .fail(
                            &work,
                            GitHubOperationErrorClass::InvalidResponse,
                            "target object kind is invalid",
                            false,
                        )
                        .await;
                };
                if !mutation.accepts_target_kind(kind) {
                    return self
                        .fail(
                            &work,
                            GitHubOperationErrorClass::Validation,
                            "GitHub mutation does not support the target object kind",
                            false,
                        )
                        .await;
                }
                Some(GitHubWriteTarget {
                    object_id: target.id,
                    kind,
                    external_object_id: target.external_object_id.clone(),
                    number: target
                        .metadata
                        .get("number")
                        .and_then(serde_json::Value::as_u64),
                    source_version: target.source_version.clone(),
                    source_url: target.source_url.clone(),
                })
            }
            None => None,
        };
        let marker = format!("<!-- kshift-operation-id:{} -->", work.operation.id);
        let request = GitHubWriteRequest {
            operation_id: work.operation.id,
            full_name: work.binding.full_name.clone(),
            repository_id: work.binding.repository_id,
            repository_node_id: repository_data.source_version,
            target,
            mutation,
            operation_marker: marker,
        };
        let attempt_no = work.operation.attempt_count.saturating_add(1);
        write_repository::start_attempt(
            &self.pool,
            work.operation.id,
            attempt_no,
            credentials.github_actor_id,
            &credentials.github_actor_login,
            self.lease_owner,
        )
        .await?;
        let outcome = if work.operation.state == GitHubOperationState::Unknown {
            self.write_source
                .reconcile_write(&remote, &credentials.credentials, request)
                .await
        } else {
            self.write_source
                .execute_write(&remote, &credentials.credentials, request)
                .await
        };
        self.apply_outcome(&work.operation, attempt_no, outcome)
            .await
    }

    async fn write_credentials(
        &self,
        work: &OperationWork,
    ) -> Result<VerifiedWriteCredentials, GitHubOperationErrorClass> {
        let mut identity = repository::load_user_identity(
            &self.pool,
            work.operation.actor_id,
            &work.connection.host,
        )
        .await
        .map_err(|_| GitHubOperationErrorClass::AuthorizationRequired)?
        .ok_or(GitHubOperationErrorClass::AuthorizationRequired)?;
        if identity.state != "active" {
            return Err(GitHubOperationErrorClass::AuthorizationRequired);
        }
        if identity.access_expires_at <= Utc::now() + chrono::Duration::seconds(30) {
            let refresh_token = self
                .secrets
                .resolve(&identity.refresh_secret_ref)
                .await
                .map_err(|_| GitHubOperationErrorClass::AuthorizationRequired)?;
            let client_secret = self
                .secrets
                .resolve(&work.connection.client_secret_ref)
                .await
                .map_err(|_| GitHubOperationErrorClass::AuthorizationRequired)?;
            let refreshed = refresh_user_access_token(
                &work.connection.web_base,
                &work.connection.client_id,
                client_secret.as_str(),
                refresh_token.as_str(),
                self.config.request_timeout,
                &self.config.user_agent,
            )
            .await
            .map_err(|_| GitHubOperationErrorClass::AuthorizationRequired)?;
            self.secrets
                .replace(&identity.access_secret_ref, refreshed.access_token.as_str())
                .await
                .map_err(|_| GitHubOperationErrorClass::AuthorizationRequired)?;
            if let Some(refresh_token) = refreshed.refresh_token.as_ref() {
                self.secrets
                    .replace(&identity.refresh_secret_ref, refresh_token.as_str())
                    .await
                    .map_err(|_| GitHubOperationErrorClass::AuthorizationRequired)?;
            }
            let permissions = refreshed
                .scope
                .as_deref()
                .map(|scope| serde_json::json!({"scope": scope}))
                .unwrap_or_else(|| serde_json::json!({}));
            repository::update_user_token_metadata(
                &self.pool,
                identity.id,
                refreshed.access_expires_at,
                refreshed.refresh_expires_at,
                &permissions,
                identity.refresh_generation,
            )
            .await
            .map_err(|_| GitHubOperationErrorClass::AuthorizationRequired)?;
            identity = repository::load_user_identity(
                &self.pool,
                work.operation.actor_id,
                &work.connection.host,
            )
            .await
            .map_err(|_| GitHubOperationErrorClass::AuthorizationRequired)?
            .ok_or(GitHubOperationErrorClass::AuthorizationRequired)?;
        }
        let user_token = self
            .secrets
            .resolve(&identity.access_secret_ref)
            .await
            .map_err(|_| GitHubOperationErrorClass::AuthorizationRequired)?;
        let remote = remote_config(&work.connection, &self.config);
        let installation_token = self
            .token_source
            .installation_token(&remote, self.secrets.clone())
            .await
            .map_err(|_| GitHubOperationErrorClass::AuthorizationRequired)?;
        let credentials = GitHubCredentials {
            installation_token,
            user_token: Some(user_token),
            github_login: Some(identity.login.clone()),
        };
        match self
            .read_source
            .fetch(
                &remote,
                &credentials,
                GitHubFetchRequest::RepositoryPermission {
                    full_name: work.binding.full_name.clone(),
                    expected_repository_id: None,
                    github_user_id: identity.github_user_id,
                    github_login: identity.login.clone(),
                },
            )
            .await
        {
            Ok(GitHubFetchResponse::Permission(probe))
                if matches!(
                    probe.effective_access,
                    GitHubEffectiveAccess::Write | GitHubEffectiveAccess::Admin
                ) =>
            {
                Ok(VerifiedWriteCredentials {
                    credentials,
                    github_actor_id: identity.github_user_id,
                    github_actor_login: identity.login,
                })
            }
            Ok(GitHubFetchResponse::Permission(_)) => {
                Err(GitHubOperationErrorClass::PermissionDenied)
            }
            Err(error)
                if matches!(
                    error.class,
                    domain::integration::GitHubSyncErrorClass::Unauthorized
                        | domain::integration::GitHubSyncErrorClass::Forbidden
                ) =>
            {
                Err(GitHubOperationErrorClass::PermissionDenied)
            }
            Err(error) if error.retryable() => Err(GitHubOperationErrorClass::Transient),
            _ => Err(GitHubOperationErrorClass::AuthorizationRequired),
        }
    }

    async fn apply_outcome(
        &self,
        operation: &GitHubOperation,
        attempt_no: u32,
        outcome: GitHubWriteOutcome,
    ) -> Result<(), contract::ApiError> {
        match outcome {
            GitHubWriteOutcome::Confirmed(result) => {
                write_repository::confirm_operation(
                    &self.pool,
                    operation.id,
                    attempt_no,
                    &result,
                    None,
                    None,
                    self.lease_owner,
                    self.retention_days(),
                )
                .await?;
            }
            GitHubWriteOutcome::Rejected(failure) => {
                self.fail_from_provider(operation, attempt_no, failure)
                    .await?;
            }
            GitHubWriteOutcome::Unknown(failure) => {
                write_repository::mark_operation_unknown(
                    &self.pool,
                    operation.id,
                    attempt_no,
                    failure.class,
                    &failure.message,
                    failure.http_status,
                    failure.github_request_id.as_deref(),
                    failure.retry_after_seconds,
                    failure.rate_limit_reset_at,
                    self.lease_owner,
                    self.retention_days(),
                )
                .await?;
            }
        }
        Ok(())
    }

    async fn fail_from_provider(
        &self,
        operation: &GitHubOperation,
        attempt_no: u32,
        failure: GitHubWriteFailure,
    ) -> Result<(), contract::ApiError> {
        if operation.state == GitHubOperationState::Unknown {
            write_repository::mark_operation_unknown(
                &self.pool,
                operation.id,
                attempt_no,
                failure.class,
                &failure.message,
                failure.http_status,
                failure.github_request_id.as_deref(),
                failure.retry_after_seconds,
                failure.rate_limit_reset_at,
                self.lease_owner,
                self.retention_days(),
            )
            .await?;
        } else {
            write_repository::fail_operation(
                &self.pool,
                operation.id,
                attempt_no,
                failure.class,
                &failure.message,
                failure.retryable,
                failure.http_status,
                failure.github_request_id.as_deref(),
                failure.retry_after_seconds,
                failure.rate_limit_reset_at,
                self.lease_owner,
                self.retention_days(),
            )
            .await?;
        }
        Ok(())
    }

    async fn fail(
        &self,
        work: &OperationWork,
        class: GitHubOperationErrorClass,
        message: &str,
        retryable: bool,
    ) -> Result<(), contract::ApiError> {
        let attempt_no = work.operation.attempt_count.saturating_add(1);
        if work.operation.state == GitHubOperationState::Unknown {
            write_repository::mark_operation_unknown(
                &self.pool,
                work.operation.id,
                attempt_no,
                class,
                message,
                None,
                None,
                None,
                None,
                self.lease_owner,
                self.retention_days(),
            )
            .await?;
        } else {
            write_repository::fail_operation(
                &self.pool,
                work.operation.id,
                attempt_no,
                class,
                message,
                retryable,
                None,
                None,
                None,
                None,
                self.lease_owner,
                self.retention_days(),
            )
            .await?;
        }
        Ok(())
    }

    fn retention_days(&self) -> i32 {
        7
    }
}

fn validate_target_version(
    operation: &GitHubOperation,
    target: &repository::ObjectRecord,
) -> Result<(), contract::ApiError> {
    if operation.target_object_id != Some(target.id) {
        return Err(contract::ApiError::Conflict {
            current_revision: None,
            entity_id: Some(target.id),
            current_entity_version: None,
        });
    }
    if target.visibility != "visible"
        || operation
            .expected_source_version
            .as_deref()
            .is_some_and(|expected| expected != target.source_version)
    {
        return Err(contract::ApiError::Conflict {
            current_revision: None,
            entity_id: Some(target.id),
            current_entity_version: None,
        });
    }
    Ok(())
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

fn classify_fetch_error(error: &super::model::GitHubFetchError) -> GitHubOperationErrorClass {
    match error.class {
        domain::integration::GitHubSyncErrorClass::Unauthorized => {
            GitHubOperationErrorClass::AuthorizationRequired
        }
        domain::integration::GitHubSyncErrorClass::Forbidden => {
            GitHubOperationErrorClass::PermissionDenied
        }
        domain::integration::GitHubSyncErrorClass::RateLimited => {
            GitHubOperationErrorClass::RateLimited
        }
        domain::integration::GitHubSyncErrorClass::Transient => {
            GitHubOperationErrorClass::Transient
        }
        domain::integration::GitHubSyncErrorClass::NotFound => GitHubOperationErrorClass::Conflict,
        domain::integration::GitHubSyncErrorClass::InvalidResponse => {
            GitHubOperationErrorClass::InvalidResponse
        }
        domain::integration::GitHubSyncErrorClass::Unknown => GitHubOperationErrorClass::Unknown,
    }
}
