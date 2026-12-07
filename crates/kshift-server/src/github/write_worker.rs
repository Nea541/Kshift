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
#[derive(sqlx::FromRow)]
struct BotCredentialRow {
    principal_active: bool,
    principal_revoked: Option<chrono::DateTime<Utc>>,
    mode: String,
    epoch: i64,
    binding_id: Uuid,
    github_identity_id: Uuid,
    expires_at: Option<chrono::DateTime<Utc>>,
    bot_active: bool,
    bot_revoked: Option<chrono::DateTime<Utc>>,
    github_identity: String,
    app_installation_ref: String,
    grant_revoked: Option<chrono::DateTime<Utc>>,
    binding_state: String,
    binding_freshness: String,
    last_success_at: Option<chrono::DateTime<Utc>>,
    allowlisted: bool,
    archived: bool,
    connection_state: String,
    app_id: i64,
    installation_id: i64,
    source_version: String,
    visibility: String,
    source_freshness: String,
    is_truncated: bool,
    last_synced_at: chrono::DateTime<Utc>,
}

struct VerifiedWriteCredentials {
    credentials: GitHubCredentials,
    github_actor_id: i64,
    github_actor_login: String,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
enum WorkerKind {
    Human,
    Automation,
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
    kind: WorkerKind,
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

/// Spawn the bot-only operation worker. It consumes only requester_kind
/// `automation_principal`; the human worker cannot claim those operations.
pub fn spawn_automation(
    pool: sqlx::PgPool,
    write_source: Arc<dyn GitHubWriteSource>,
    read_source: Arc<dyn GitHubSource>,
    secrets: Arc<dyn SecretResolver>,
    config: GitHubIntegrationConfig,
    shutdown: CancellationToken,
) -> tokio::task::JoinHandle<()> {
    let worker = GitHubWriteWorker::new_automation(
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
        Self::new_with_kind(
            pool,
            write_source,
            read_source,
            secrets,
            token_source,
            config,
            shutdown,
            WorkerKind::Human,
        )
    }

    pub fn new_automation(
        pool: sqlx::PgPool,
        write_source: Arc<dyn GitHubWriteSource>,
        read_source: Arc<dyn GitHubSource>,
        secrets: Arc<dyn SecretResolver>,
        token_source: Arc<dyn InstallationTokenSource>,
        config: GitHubIntegrationConfig,
        shutdown: CancellationToken,
    ) -> Self {
        Self::new_with_kind(
            pool,
            write_source,
            read_source,
            secrets,
            token_source,
            config,
            shutdown,
            WorkerKind::Automation,
        )
    }

    #[allow(clippy::too_many_arguments)]
    fn new_with_kind(
        pool: sqlx::PgPool,
        write_source: Arc<dyn GitHubWriteSource>,
        read_source: Arc<dyn GitHubSource>,
        secrets: Arc<dyn SecretResolver>,
        token_source: Arc<dyn InstallationTokenSource>,
        config: GitHubIntegrationConfig,
        shutdown: CancellationToken,
        kind: WorkerKind,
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
            kind,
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
        let requester_kind = match self.kind {
            WorkerKind::Human => "human",
            WorkerKind::Automation => "automation_principal",
        };
        let Some(work) = write_repository::claim_due_operation_for_kind(
            &self.pool,
            self.lease_owner,
            lease,
            requester_kind,
        )
        .await?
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
            self.audit_automation_operation(
                &work,
                "bot_operation_unknown",
                Some(GitHubOperationErrorClass::Ambiguous.as_str()),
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
        if self.kind == WorkerKind::Human && work.automation.is_some() {
            return self
                .fail(
                    &work,
                    GitHubOperationErrorClass::AuthorizationRequired,
                    "human worker cannot dispatch an automation operation",
                    false,
                )
                .await;
        }
        if self.kind == WorkerKind::Automation && work.automation.is_none() {
            return self
                .fail(
                    &work,
                    GitHubOperationErrorClass::AuthorizationRequired,
                    "automation worker requires automation attribution",
                    false,
                )
                .await;
        }
        if self.kind == WorkerKind::Automation
            && (!matches!(mutation, GitHubMutation::AddComment { .. })
                || work
                    .target
                    .as_ref()
                    .is_none_or(|target| target.kind != "discussion"))
        {
            return self
                .fail(
                    &work,
                    GitHubOperationErrorClass::Validation,
                    "automation worker only permits Discussion comments",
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
        let credentials = match self.credentials(&work).await {
            Ok(credentials) => credentials,
            Err(class) => {
                return self
                    .fail(
                        &work,
                        class,
                        "GitHub write authorization could not be verified",
                        class.retryable(),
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
        self.apply_outcome(&work, attempt_no, outcome).await
    }

    async fn credentials(
        &self,
        work: &OperationWork,
    ) -> Result<VerifiedWriteCredentials, GitHubOperationErrorClass> {
        match self.kind {
            WorkerKind::Human => self.human_credentials(work).await,
            WorkerKind::Automation => self.automation_credentials(work).await,
        }
    }

    async fn human_credentials(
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

    async fn automation_credentials(
        &self,
        work: &OperationWork,
    ) -> Result<VerifiedWriteCredentials, GitHubOperationErrorClass> {
        let attribution = work
            .automation
            .as_ref()
            .ok_or(GitHubOperationErrorClass::AuthorizationRequired)?;
        let row = sqlx::query_as::<_, BotCredentialRow>(
            r#"
            SELECT p.active AS principal_active, p.revoked_at AS principal_revoked,
                   pol.mode, pol.epoch, pol.binding_id, pol.github_identity_id, pol.expires_at,
                   g.active AS bot_active, g.revoked_at AS bot_revoked,
                   g.github_identity, g.app_installation_ref,
                   grant_row.revoked_at AS grant_revoked,
                   b.state AS binding_state, b.freshness AS binding_freshness,
                   b.last_success_at, r.allowlisted, r.archived,
                   c.state AS connection_state, c.app_id, c.installation_id,
                   o.source_version, o.visibility, o.freshness AS source_freshness,
                   o.is_truncated, o.last_synced_at
            FROM kshift.workflow_writeback w
            JOIN kshift.workflow_event e ON e.event_id=w.event_id
            JOIN kshift.workflow_automation_policy pol ON pol.id=w.automation_policy_id
            JOIN kshift.workflow_automation_principal p ON p.id=w.automation_principal_id
            JOIN kshift.workflow_automation_github_identity g ON g.id=w.github_bot_identity_id
            JOIN kshift.workflow_automation_binding_grant grant_row
              ON grant_row.principal_id=p.id AND grant_row.binding_id=pol.binding_id
            JOIN kshift.github_project_binding b ON b.id=pol.binding_id
            JOIN kshift.github_repository r ON r.id=b.repository_uuid
            JOIN kshift.github_connection c ON c.id=b.connection_id
            JOIN kshift.github_external_object o
              ON o.binding_id=b.id AND o.kind='discussion'
             AND o.external_object_id=$5 AND o.id=$6
            WHERE w.event_id=$1 AND w.operation_id=$2
              AND w.automation_principal_id=$3 AND w.automation_policy_id=$4
              AND pol.id=w.automation_policy_id
              AND p.id=w.automation_principal_id
              AND g.id=w.github_bot_identity_id
              AND w.automation_policy_epoch=$7 AND w.github_bot_identity_id=$8
              AND pol.principal_id=$3 AND pol.github_identity_id=$8
              AND pol.binding_id=$9 AND g.principal_id=$3
              AND grant_row.project_id=b.project_id
              AND b.project_id=$10
        "#,
        )
        .bind(attribution.outbox_event_id)
        .bind(work.operation.id)
        .bind(attribution.principal_id)
        .bind(attribution.policy_id)
        .bind(
            &work
                .target
                .as_ref()
                .ok_or(GitHubOperationErrorClass::AuthorizationRequired)?
                .external_object_id,
        )
        .bind(
            work.target
                .as_ref()
                .ok_or(GitHubOperationErrorClass::AuthorizationRequired)?
                .id,
        )
        .bind(attribution.policy_epoch)
        .bind(attribution.bot_identity_id)
        .bind(work.operation.binding_id)
        .bind(work.operation.project_id)
        .fetch_optional(&self.pool)
        .await
        .map_err(|_| GitHubOperationErrorClass::Transient)?
        .ok_or(GitHubOperationErrorClass::AuthorizationRequired)?;
        let now = Utc::now();
        let reconciling = work.operation.state == GitHubOperationState::Unknown;
        if !row.principal_active
            || row.principal_revoked.is_some()
            || !row.bot_active
            || row.bot_revoked.is_some()
            || row.grant_revoked.is_some()
            || row.mode != "enforce"
            || row.epoch != attribution.policy_epoch
            || row.binding_id != work.operation.binding_id
            || row.github_identity_id != attribution.bot_identity_id
            || row.binding_state != "enabled"
            || !row.allowlisted
            || row.archived
            || row.connection_state != "active"
            || row.installation_id != work.connection.installation_id
            || row.expires_at.is_some_and(|expires| expires <= now)
            || (!reconciling
                && (row.binding_freshness != "fresh"
                    || row.source_version
                        != work
                            .operation
                            .expected_source_version
                            .clone()
                            .unwrap_or_default()
                    || row.source_freshness != "fresh"))
            // Unknown reconciliation is marker-based and intentionally ignores
            // current source freshness/version. It still requires a visible target.
            || row.visibility != "visible"
            || row.is_truncated
            || (!reconciling
                && (row.last_success_at.is_none_or(|last| {
                    last < now
                        - chrono::Duration::seconds(self.config.freshness_budget.as_secs() as i64)
                }) || row.last_synced_at
                    < now
                        - chrono::Duration::seconds(self.config.freshness_budget.as_secs() as i64)))
        {
            return Err(GitHubOperationErrorClass::PermissionDenied);
        }
        let expected_installation = parse_installation_ref(&row.app_installation_ref)
            .ok_or(GitHubOperationErrorClass::AuthorizationRequired)?;
        if expected_installation != row.installation_id {
            return Err(GitHubOperationErrorClass::PermissionDenied);
        }
        let remote = remote_config(&work.connection, &self.config);
        let credentials = GitHubCredentials {
            installation_token: self
                .token_source
                .installation_token(&remote, self.secrets.clone())
                .await
                .map_err(|error| {
                    if error.retryable() {
                        GitHubOperationErrorClass::Transient
                    } else {
                        GitHubOperationErrorClass::AuthorizationRequired
                    }
                })?,
            user_token: None,
            github_login: Some(row.github_identity.clone()),
        };
        match self
            .read_source
            .fetch(
                &remote,
                &credentials,
                GitHubFetchRequest::Repository {
                    full_name: work.binding.full_name.clone(),
                },
            )
            .await
        {
            Ok(GitHubFetchResponse::Repository(repository))
                if repository.repository_id == work.binding.repository_id
                    && !repository.archived => {}
            Ok(_) => return Err(GitHubOperationErrorClass::PermissionDenied),
            Err(error) if error.retryable() => return Err(GitHubOperationErrorClass::Transient),
            Err(_) => return Err(GitHubOperationErrorClass::PermissionDenied),
        }
        Ok(VerifiedWriteCredentials {
            credentials,
            github_actor_id: row.app_id,
            github_actor_login: row.github_identity,
        })
    }

    async fn audit_automation_operation(
        &self,
        work: &OperationWork,
        outcome: &str,
        error_code: Option<&str>,
    ) -> Result<(), contract::ApiError> {
        let Some(attribution) = work.automation.as_ref() else {
            return Ok(());
        };
        sqlx::query(
            r#"
            INSERT INTO kshift.workflow_automation_audit (
                id,project_id,workflow_id,principal_id,policy_id,policy_epoch,
                client_id,command_id,command_sha256,intent_id,binding_id,
                github_bot_identity,event_id,outbox_event_id,operation,outcome,
                error_code,operation_id
            )
            SELECT $1,i.project_id,e.workflow_id,$2,$3,$4,e.client_id,e.command_id,
                   ai.command_sha256,ai.intent_id,$5,g.github_identity,$6,$6,
                   'bot_delivery',$7,$8,$9
            FROM kshift.workflow_event e
            JOIN kshift.workflow_instance i ON i.id=e.workflow_id
            JOIN kshift.workflow_automation_intent ai ON ai.event_id=e.event_id
            JOIN kshift.workflow_automation_github_identity g ON g.id=$10
            WHERE e.event_id=$6
            "#,
        )
        .bind(Uuid::new_v4())
        .bind(attribution.principal_id)
        .bind(attribution.policy_id)
        .bind(attribution.policy_epoch)
        .bind(work.operation.binding_id)
        .bind(attribution.outbox_event_id)
        .bind(outcome)
        .bind(error_code)
        .bind(work.operation.id)
        .bind(attribution.bot_identity_id)
        .execute(&self.pool)
        .await
        .map_err(|error| {
            tracing::error!(%error, operation = %work.operation.id, "failed to audit bot operation");
            contract::ApiError::Internal
        })?;
        Ok(())
    }

    async fn apply_outcome(
        &self,
        work: &OperationWork,
        attempt_no: u32,
        outcome: GitHubWriteOutcome,
    ) -> Result<(), contract::ApiError> {
        let operation = &work.operation;
        if self.kind == WorkerKind::Automation {
            if let GitHubWriteOutcome::Confirmed(result) = &outcome {
                let bot_identity_id = work
                    .automation
                    .as_ref()
                    .map(|value| value.bot_identity_id)
                    .ok_or(contract::ApiError::Internal)?;
                let expected: Option<String> = sqlx::query_scalar(
                    "SELECT github_identity FROM kshift.workflow_automation_github_identity WHERE id=$1 AND active AND revoked_at IS NULL",
                )
                .bind(bot_identity_id)
                .fetch_optional(&self.pool)
                .await
                .map_err(|_| contract::ApiError::Internal)?;
                let actual = result
                    .summary
                    .get("author_login")
                    .and_then(serde_json::Value::as_str);
                if expected.as_deref() != actual {
                    return self
                        .fail(
                            work,
                            GitHubOperationErrorClass::AuthorizationRequired,
                            "provider bot author does not match the bound bot identity",
                            false,
                        )
                        .await;
                }
            }
        }
        let (audit_outcome, error_code) = match &outcome {
            GitHubWriteOutcome::Confirmed(_) => ("bot_operation_confirmed", None),
            GitHubWriteOutcome::Rejected(failure) => {
                ("bot_operation_failed", Some(failure.class.as_str()))
            }
            GitHubWriteOutcome::Unknown(failure) => {
                ("bot_operation_unknown", Some(failure.class.as_str()))
            }
        };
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
        self.audit_automation_operation(work, audit_outcome, error_code)
            .await?;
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
        self.audit_automation_operation(work, "bot_operation_failed", Some(class.as_str()))
            .await?;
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

fn parse_installation_ref(value: &str) -> Option<i64> {
    value
        .strip_prefix("installation:")
        .and_then(|id| id.parse::<i64>().ok())
        .filter(|id| *id > 0)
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
