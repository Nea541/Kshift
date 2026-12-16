use std::collections::{HashMap, HashSet};

use chrono::{DateTime, Duration, Utc};
use contract::{v1, ApiError};
use domain::integration::{
    GitHubEffectiveAccess, GitHubFreshness, GitHubObjectKind, GitHubSyncErrorClass,
};
use domain::ProjectRole;
use prost::Message;
use sha2::{Digest, Sha256};
use sqlx::{PgPool, Postgres, Transaction};
use uuid::Uuid;

use super::{
    model::{object_id, GitHubObjectData, GitHubObjectPage},
    secret::SecretValue,
};
use crate::auth::AuthenticatedUser;

/// Connection row needed by the outbound worker. Secret fields are references.
#[derive(Clone, Debug)]
pub struct ConnectionRecord {
    pub id: Uuid,
    pub host: String,
    pub web_base: String,
    pub rest_base: String,
    pub graphql_url: String,
    pub provider_version: String,
    pub capability_profile: String,
    pub app_id: i64,
    pub client_id: String,
    pub installation_id: i64,
    pub app_private_key_ref: String,
    pub client_secret_ref: String,
    pub webhook_secret_ref: Option<String>,
    pub state: String,
}

/// Stable repository projection row.
#[derive(Clone, Debug)]
pub struct RepositoryRecord {
    pub id: Uuid,
    pub connection_id: Uuid,
    pub repository_id: i64,
    pub full_name: String,
    pub visibility: String,
    pub default_branch: String,
    pub archived: bool,
    pub allowlisted: bool,
    pub source_url: String,
    pub external_updated_at: Option<DateTime<Utc>>,
    pub last_synced_at: Option<DateTime<Utc>>,
}

/// Project binding row.
#[derive(Clone, Debug)]
pub struct BindingRecord {
    pub id: Uuid,
    pub project_id: Uuid,
    pub connection_id: Uuid,
    pub repository_uuid: Uuid,
    pub repository_id: i64,
    pub full_name: String,
    pub visibility: String,
    pub default_branch: String,
    pub archived: bool,
    pub state: String,
    pub freshness: String,
    pub projection_revision: u64,
    pub version: u64,
    pub last_success_at: Option<DateTime<Utc>>,
    pub last_attempt_at: Option<DateTime<Utc>>,
    pub next_poll_at: Option<DateTime<Utc>>,
    pub error_class: Option<String>,
    pub error_summary: Option<String>,
    pub source_url: String,
}

/// Result of an idempotent repository import.
#[derive(Clone, Debug)]
pub struct ImportRepositoryResult {
    pub project: domain::Project,
    pub binding: BindingRecord,
    pub reused_existing: bool,
}

/// Observable backfill progress for one binding.
#[derive(Clone, Debug, Default)]
pub struct SyncProgressRecord {
    pub backfill_complete: bool,
    pub completed_streams: u32,
    pub total_streams: u32,
    pub pending_streams: u32,
    pub run_state: Option<String>,
    pub pages_seen: u32,
    pub objects_seen: u64,
    pub objects_changed: u64,
    pub run_started_at: Option<DateTime<Utc>>,
}

/// Work item claimed by one worker invocation.
#[derive(Clone, Debug)]
pub struct SyncWork {
    pub binding: BindingRecord,
    pub connection: ConnectionRecord,
    pub backfill_complete: bool,
    pub last_full_scan_at: Option<DateTime<Utc>>,
    pub scan_generation: u64,
    pub reconcile_requested: bool,
    pub reconcile_reason: Option<String>,
    pub reconcile_requested_at: Option<DateTime<Utc>>,
    pub lease_owner: Uuid,
}

/// User GitHub identity and token references.
#[derive(Clone, Debug)]
pub struct UserIdentityRecord {
    pub id: Uuid,
    pub user_id: Uuid,
    pub connection_id: Uuid,
    pub host: String,
    pub github_user_id: i64,
    pub login: String,
    pub state: String,
    pub access_secret_ref: String,
    pub refresh_secret_ref: String,
    pub access_expires_at: DateTime<Utc>,
    pub refresh_generation: u64,
}

/// Cached user access for one repository.
#[derive(Clone, Debug)]
pub struct RepositoryAccessRecord {
    pub effective_access: GitHubEffectiveAccess,
    pub source_version: Option<String>,
    pub checked_at: DateTime<Utc>,
}

/// Projection object row returned by list and source-reader queries.
#[derive(Clone, Debug)]
pub struct ObjectRecord {
    pub id: Uuid,
    pub binding_id: Uuid,
    pub kind: String,
    pub external_object_id: String,
    pub parent_external_object_id: Option<String>,
    pub source_version: String,
    pub title: Option<String>,
    pub workflow_state: Option<String>,
    pub author_login: Option<String>,
    pub source_url: String,
    pub external_updated_at: Option<DateTime<Utc>>,
    pub last_synced_at: DateTime<Utc>,
    pub freshness: String,
    pub metadata: serde_json::Value,
    pub is_truncated: bool,
    pub visibility: String,
    pub tombstoned_at: Option<DateTime<Utc>>,
}

/// Raw source body stored for Source Reader.
#[derive(Clone, Debug)]
pub struct SourceDocumentRecord {
    pub body_markdown: String,
    pub is_truncated: bool,
    pub comments_are_truncated: bool,
    pub comments_complete: bool,
    pub fetched_at: DateTime<Utc>,
    pub comments_sync_id: Option<Uuid>,
    pub comments_snapshot_version: Option<String>,
    pub comments_last_cursor: Option<String>,
    pub comments_page_size: i32,
    pub comments_last_page_ids: Option<Vec<String>>,
}

/// Comment row returned in provider order.
#[derive(Clone, Debug)]
pub struct CommentRecord {
    pub id: Uuid,
    pub external_comment_id: String,
    pub parent_external_comment_id: Option<String>,
    pub author_login: Option<String>,
    pub body_markdown: String,
    pub is_truncated: bool,
    pub source_created_at: Option<DateTime<Utc>>,
    pub source_updated_at: Option<DateTime<Utc>>,
    pub provider_position: i64,
    pub source_url: Option<String>,
}

/// One stream page application request.
pub struct ApplyPage<'a> {
    pub binding_id: Uuid,
    pub run_id: Uuid,
    pub stream_kind: GitHubObjectKind,
    pub scope_key: &'a str,
    pub query_fingerprint: &'a str,
    pub scan_generation: u64,
    pub page: &'a GitHubObjectPage,
    pub freshness: GitHubFreshness,
    pub retention_days: i32,
}

/// Result of applying one stream page.
#[derive(Clone, Debug, Default)]
pub struct ApplyPageOutcome {
    pub projection_revision: u64,
    pub objects_changed: usize,
    pub objects_seen: usize,
    pub project_updated: bool,
}

/// Configure or update one App connection.
#[allow(clippy::too_many_arguments)]
pub async fn configure_connection(
    pool: &PgPool,
    actor_id: Uuid,
    connection_id: Option<Uuid>,
    host: &str,
    web_base: &str,
    rest_base: &str,
    graphql_url: &str,
    app_id: i64,
    client_id: &str,
    installation_id: i64,
    app_private_key_ref: &str,
    client_secret_ref: &str,
    webhook_secret_ref: Option<&str>,
    provider_version: &str,
    capability_profile: &str,
) -> Result<ConnectionRecord, ApiError> {
    let id = connection_id.unwrap_or_else(Uuid::new_v4);
    let now = Utc::now();
    let row = sqlx::query_as::<_, ConnectionDbRow>(
        r#"
        INSERT INTO kshift.github_connection (
            id, host, web_base, rest_base, graphql_url, provider_version,
            capability_profile, app_id, client_id, installation_id, app_private_key_ref,
            client_secret_ref, webhook_secret_ref, state, created_by, created_at, updated_at
        )
        VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,'configuring',$14,$15,$15)
        ON CONFLICT (id) DO UPDATE SET
            host = EXCLUDED.host,
            web_base = EXCLUDED.web_base,
            rest_base = EXCLUDED.rest_base,
            graphql_url = EXCLUDED.graphql_url,
            provider_version = EXCLUDED.provider_version,
            capability_profile = EXCLUDED.capability_profile,
            app_id = EXCLUDED.app_id,
            client_id = EXCLUDED.client_id,
            installation_id = EXCLUDED.installation_id,
            app_private_key_ref = EXCLUDED.app_private_key_ref,
            client_secret_ref = EXCLUDED.client_secret_ref,
            webhook_secret_ref = EXCLUDED.webhook_secret_ref,
            state = CASE WHEN kshift.github_connection.state = 'disabled'
                         THEN 'disabled' ELSE 'configuring' END,
            updated_at = EXCLUDED.updated_at
        RETURNING id, host, web_base, rest_base, graphql_url, provider_version, capability_profile,
                  app_id, client_id, installation_id, app_private_key_ref, client_secret_ref,
                  webhook_secret_ref, state
        "#,
    )
    .bind(id)
    .bind(host)
    .bind(web_base)
    .bind(rest_base)
    .bind(graphql_url)
    .bind(provider_version)
    .bind(capability_profile)
    .bind(app_id)
    .bind(client_id)
    .bind(installation_id)
    .bind(app_private_key_ref)
    .bind(client_secret_ref)
    .bind(webhook_secret_ref)
    .bind(actor_id)
    .bind(now)
    .fetch_one(pool)
    .await
    .map_err(|error| database_error(error, "configure GitHub connection"))?;
    Ok(row.into())
}

/// Mark a connection active after installation and allowlist validation.
pub async fn activate_connection(pool: &PgPool, connection_id: Uuid) -> Result<(), ApiError> {
    let updated = sqlx::query(
        "UPDATE kshift.github_connection SET state = 'active', updated_at = now() WHERE id = $1 AND state IN ('configuring','unauthorized','error')",
    )
    .bind(connection_id)
    .execute(pool)
    .await
    .map_err(|error| database_error(error, "activate GitHub connection"))?
    .rows_affected();
    if updated == 0 {
        return Err(ApiError::FailedPrecondition(
            "GitHub connection cannot be activated in its current state".to_owned(),
        ));
    }
    Ok(())
}

/// Store a user's GitHub authorization token references.
#[allow(clippy::too_many_arguments)]
pub async fn register_user_identity(
    pool: &PgPool,
    user_id: Uuid,
    connection_id: Uuid,
    github_user_id: i64,
    login: &str,
    access_secret_ref: &str,
    refresh_secret_ref: &str,
    access_expires_at: DateTime<Utc>,
    refresh_expires_at: Option<DateTime<Utc>>,
    granted_permissions: &serde_json::Value,
) -> Result<UserIdentityRecord, ApiError> {
    let host =
        sqlx::query_scalar::<_, String>("SELECT host FROM kshift.github_connection WHERE id = $1")
            .bind(connection_id)
            .fetch_optional(pool)
            .await
            .map_err(|error| database_error(error, "load GitHub connection host"))?
            .ok_or_else(|| ApiError::NotFound("GitHub connection not found".to_owned()))?;
    let id = Uuid::new_v4();
    let now = Utc::now();
    let row = sqlx::query_as::<_, UserIdentityDbRow>(
        r#"
        INSERT INTO kshift.github_user_identity (
            id, user_id, connection_id, host, github_user_id, login, state,
            access_secret_ref, refresh_secret_ref, access_expires_at,
            refresh_expires_at, granted_permissions, refresh_generation,
            last_verified_at, created_at, updated_at
        )
        VALUES ($1,$2,$3,$4,$5,$6,'active',$7,$8,$9,$10,$11,0,NULL,$12,$12)
        ON CONFLICT (user_id, host) DO UPDATE SET
            connection_id = EXCLUDED.connection_id,
            github_user_id = EXCLUDED.github_user_id,
            login = EXCLUDED.login,
            state = 'active',
            access_secret_ref = EXCLUDED.access_secret_ref,
            refresh_secret_ref = EXCLUDED.refresh_secret_ref,
            access_expires_at = EXCLUDED.access_expires_at,
            refresh_expires_at = EXCLUDED.refresh_expires_at,
            granted_permissions = EXCLUDED.granted_permissions,
            refresh_generation = kshift.github_user_identity.refresh_generation + 1,
            last_verified_at = NULL,
            updated_at = EXCLUDED.updated_at
        RETURNING id, user_id, connection_id, host, github_user_id, login, state,
                  access_secret_ref, refresh_secret_ref, access_expires_at, refresh_generation
        "#,
    )
    .bind(id)
    .bind(user_id)
    .bind(connection_id)
    .bind(&host)
    .bind(github_user_id)
    .bind(login)
    .bind(access_secret_ref)
    .bind(refresh_secret_ref)
    .bind(access_expires_at)
    .bind(refresh_expires_at)
    .bind(granted_permissions)
    .bind(now)
    .fetch_one(pool)
    .await
    .map_err(|error| database_error(error, "register GitHub user authorization"))?;
    Ok(row.into())
}

/// Load the actor's GitHub identity for a host.
pub async fn load_user_identity<'e>(
    pool: impl sqlx::PgExecutor<'e>,
    user_id: Uuid,
    host: &str,
) -> Result<Option<UserIdentityRecord>, ApiError> {
    sqlx::query_as::<_, UserIdentityDbRow>(
        r#"
        SELECT id, user_id, connection_id, host, github_user_id, login, state,
               access_secret_ref, refresh_secret_ref, access_expires_at, refresh_generation
        FROM kshift.github_user_identity
        WHERE user_id = $1 AND host = $2
        "#,
    )
    .bind(user_id)
    .bind(host)
    .fetch_optional(pool)
    .await
    .map_err(|error| database_error(error, "load GitHub user identity"))
    .map(|row| row.map(Into::into))
}

/// Load cached GitHub repository permission.
pub async fn load_repository_access(
    pool: &PgPool,
    user_identity_id: Uuid,
    repository_uuid: Uuid,
) -> Result<Option<RepositoryAccessRecord>, ApiError> {
    let row = sqlx::query_as::<_, RepositoryAccessDbRow>(
        r#"
        SELECT effective_access, permission_sha256, checked_at
        FROM kshift.github_repository_access
        WHERE user_identity_id = $1 AND repository_uuid = $2
        "#,
    )
    .bind(user_identity_id)
    .bind(repository_uuid)
    .fetch_optional(pool)
    .await
    .map_err(|error| database_error(error, "load GitHub repository access"))?;
    Ok(row.map(|row| RepositoryAccessRecord {
        effective_access: parse_effective_access(&row.effective_access),
        source_version: row.permission_sha256.map(hex::encode),
        checked_at: row.checked_at,
    }))
}

/// Persist a verified repository permission result.
pub async fn cache_repository_access(
    pool: &PgPool,
    user_identity_id: Uuid,
    repository_uuid: Uuid,
    access: GitHubEffectiveAccess,
    source_version: Option<&str>,
    checked_at: DateTime<Utc>,
) -> Result<(), ApiError> {
    let digest = source_version.map(|value| Sha256::digest(value.as_bytes()).to_vec());
    sqlx::query(
        r#"
        INSERT INTO kshift.github_repository_access (
            user_identity_id, repository_uuid, effective_access, permission_sha256, checked_at
        )
        VALUES ($1,$2,$3,$4,$5)
        ON CONFLICT (user_identity_id, repository_uuid) DO UPDATE SET
            effective_access = EXCLUDED.effective_access,
            permission_sha256 = EXCLUDED.permission_sha256,
            checked_at = EXCLUDED.checked_at
        "#,
    )
    .bind(user_identity_id)
    .bind(repository_uuid)
    .bind(access.as_str())
    .bind(digest)
    .bind(checked_at)
    .execute(pool)
    .await
    .map_err(|error| database_error(error, "cache GitHub repository access"))?;
    Ok(())
}

/// Mark a user's authorization as requiring reauthorization.
pub async fn mark_user_reauth_required(pool: &PgPool, identity_id: Uuid) -> Result<(), ApiError> {
    sqlx::query(
        "UPDATE kshift.github_user_identity SET state = 'reauth_required', updated_at = now() WHERE id = $1",
    )
    .bind(identity_id)
    .execute(pool)
    .await
    .map_err(|error| database_error(error, "mark GitHub user reauthorization required"))?;
    Ok(())
}

/// Atomically persist rotated user-token expiry and permission metadata.
pub async fn update_user_token_metadata(
    pool: &PgPool,
    identity_id: Uuid,
    access_expires_at: DateTime<Utc>,
    refresh_expires_at: Option<DateTime<Utc>>,
    granted_permissions: &serde_json::Value,
    expected_refresh_generation: u64,
) -> Result<u64, ApiError> {
    let generation = sqlx::query_scalar::<_, i64>(
        r#"
        UPDATE kshift.github_user_identity
        SET access_expires_at = $2,
            refresh_expires_at = $3,
            granted_permissions = $4,
            refresh_generation = refresh_generation + 1,
            state = 'active',
            updated_at = now()
        WHERE id = $1 AND refresh_generation = $5 AND state = 'active'
        RETURNING refresh_generation
        "#,
    )
    .bind(identity_id)
    .bind(access_expires_at)
    .bind(refresh_expires_at)
    .bind(granted_permissions)
    .bind(to_i64(expected_refresh_generation)?)
    .fetch_optional(pool)
    .await
    .map_err(|error| database_error(error, "update GitHub user token metadata"))?
    .ok_or(ApiError::Conflict {
        current_revision: None,
        entity_id: Some(identity_id),
        current_entity_version: None,
    })?;
    to_u64(generation)
}

/// Resolve the Kshift project role for an authenticated user.
pub async fn project_role(
    pool: &PgPool,
    user_id: Uuid,
    is_admin: bool,
    project_id: Uuid,
) -> Result<ProjectRole, ApiError> {
    if is_admin {
        let exists = sqlx::query_scalar::<_, bool>(
            "SELECT EXISTS(SELECT 1 FROM kshift.project WHERE id = $1)",
        )
        .bind(project_id)
        .fetch_one(pool)
        .await
        .map_err(|error| database_error(error, "check project existence"))?;
        return if exists {
            Ok(ProjectRole::Admin)
        } else {
            Err(ApiError::NotFound("project not found".to_owned()))
        };
    }
    let role = sqlx::query_scalar::<_, String>(
        "SELECT role FROM kshift.project_member WHERE project_id = $1 AND user_id = $2",
    )
    .bind(project_id)
    .bind(user_id)
    .fetch_optional(pool)
    .await
    .map_err(|error| database_error(error, "authorize project"))?
    .ok_or(ApiError::PermissionDenied)?;
    parse_project_role(&role)
}

/// List repositories already known to a connection.
pub async fn list_repositories(
    pool: &PgPool,
    connection_id: Uuid,
    limit: i64,
    offset: i64,
) -> Result<Vec<RepositoryRecord>, ApiError> {
    let rows = sqlx::query_as::<_, RepositoryDbRow>(
        r#"
        SELECT id, connection_id, repository_id, full_name, visibility, default_branch,
               archived, allowlisted, source_url, external_updated_at, last_synced_at
        FROM kshift.github_repository
        WHERE connection_id = $1 AND allowlisted = true
        ORDER BY full_name, repository_id
        LIMIT $2 OFFSET $3
        "#,
    )
    .bind(connection_id)
    .bind(limit)
    .bind(offset)
    .fetch_all(pool)
    .await
    .map_err(|error| database_error(error, "list GitHub repositories"))?;
    Ok(rows.into_iter().map(Into::into).collect())
}

/// List configured GitHub connections newest first.
pub async fn list_connections(pool: &PgPool) -> Result<Vec<ConnectionRecord>, ApiError> {
    let rows = sqlx::query_as::<_, ConnectionDbRow>(
        r#"
        SELECT id, host, web_base, rest_base, graphql_url, provider_version,
               capability_profile, app_id, client_id, installation_id,
               app_private_key_ref, client_secret_ref, webhook_secret_ref, state
        FROM kshift.github_connection
        ORDER BY host, created_at
        "#,
    )
    .fetch_all(pool)
    .await
    .map_err(|error| database_error(error, "list GitHub connections"))?;
    Ok(rows.into_iter().map(Into::into).collect())
}

/// Import a repository into a project, reusing an existing binding when the
/// repository stable identity was already imported.
#[allow(clippy::too_many_arguments)]
pub async fn import_repository(
    pool: &PgPool,
    actor: &AuthenticatedUser,
    connection_id: Uuid,
    repository: &GitHubRepositoryPageData,
    project_id: Uuid,
    project_name: &str,
    time_zone: &str,
    client_id: Uuid,
    command_id: Uuid,
    retention_days: i32,
) -> Result<ImportRepositoryResult, ApiError> {
    if !actor.is_admin {
        return Err(ApiError::PermissionDenied);
    }
    let mut tx = pool
        .begin()
        .await
        .map_err(|error| database_error(error, "begin GitHub import transaction"))?;
    let lock_key = format!(
        "github-repository-import:{connection_id}:{}",
        repository.repository_id
    );
    sqlx::query("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))")
        .bind(lock_key)
        .execute(&mut *tx)
        .await
        .map_err(|error| database_error(error, "lock GitHub repository import"))?;
    let connection_state = sqlx::query_scalar::<_, String>(
        "SELECT state FROM kshift.github_connection WHERE id = $1 FOR UPDATE",
    )
    .bind(connection_id)
    .fetch_optional(&mut *tx)
    .await
    .map_err(|error| database_error(error, "load GitHub connection for import"))?
    .ok_or_else(|| ApiError::NotFound("GitHub connection not found".to_owned()))?;
    if connection_state != "active" {
        return Err(ApiError::FailedPrecondition(
            "GitHub connection is not active".to_owned(),
        ));
    }
    let repository_row = upsert_import_repository_tx(&mut tx, connection_id, repository).await?;
    let existing_binding = sqlx::query_as::<_, BindingDbRow>(
        r#"
        SELECT b.id, b.project_id, b.connection_id, b.repository_uuid,
               r.repository_id, r.full_name, r.visibility, r.default_branch, r.archived,
               b.state, b.freshness, b.projection_revision, b.version,
               s.last_success_at, s.last_attempt_at, s.next_poll_at,
               s.error_class, s.error_summary, r.source_url
        FROM kshift.github_project_binding b
        JOIN kshift.github_repository r ON r.id = b.repository_uuid
        JOIN kshift.github_sync_state s ON s.binding_id = b.id
        WHERE b.repository_uuid = $1 AND b.state = 'enabled'
        FOR UPDATE OF b
        "#,
    )
    .bind(repository_row.id)
    .fetch_optional(&mut *tx)
    .await
    .map_err(|error| database_error(error, "load imported GitHub binding"))?;
    if let Some(binding) = existing_binding {
        if binding.project_id == project_id
            && !is_imported_binding(&mut tx, binding.project_id, binding.id).await?
        {
            audit_repository_import(
                &mut tx,
                (binding.project_id, binding.id, connection_id),
                actor.id,
                (client_id, command_id),
                repository,
            )
            .await?;
        }
        let project = load_project_tx(&mut tx, binding.project_id).await?;
        tx.commit()
            .await
            .map_err(|error| database_error(error, "commit reused GitHub import"))?;
        return Ok(ImportRepositoryResult {
            project,
            binding: binding.into(),
            reused_existing: true,
        });
    }

    let project_exists =
        sqlx::query_scalar::<_, bool>("SELECT EXISTS(SELECT 1 FROM kshift.project WHERE id = $1)")
            .bind(project_id)
            .fetch_one(&mut *tx)
            .await
            .map_err(|error| database_error(error, "check import project"))?;
    if !project_exists {
        let name = project_name.trim();
        let time_zone = time_zone.trim();
        if name.is_empty() || time_zone.is_empty() {
            return Err(ApiError::InvalidArgument(
                "project_name and time_zone are required for a new project".to_owned(),
            ));
        }
        if time_zone.parse::<chrono_tz::Tz>().is_err() {
            return Err(ApiError::InvalidArgument(
                "time_zone must be a valid IANA time zone".to_owned(),
            ));
        }
        crate::service::create_project_with_event(
            &mut tx,
            actor,
            project_id,
            command_id,
            name,
            time_zone,
            retention_days,
        )
        .await?;
    } else {
        let occupied = sqlx::query_scalar::<_, bool>(
            "SELECT EXISTS(SELECT 1 FROM kshift.github_project_binding WHERE project_id = $1 AND state <> 'disabled')",
        )
        .bind(project_id)
        .fetch_one(&mut *tx)
        .await
        .map_err(|error| database_error(error, "check project GitHub binding"))?;
        if occupied {
            return Err(ApiError::FailedPrecondition(
                "project already has an active GitHub binding".to_owned(),
            ));
        }
    }

    let binding_id = Uuid::new_v4();
    let now = Utc::now();
    sqlx::query(
        r#"
        INSERT INTO kshift.github_project_binding (
            id, project_id, connection_id, repository_uuid, role, is_primary,
            state, freshness, projection_revision, version, created_by, created_at, updated_at
        )
        VALUES ($1,$2,$3,$4,'read',true,'enabled','backfilling',0,1,$5,$6,$6)
        "#,
    )
    .bind(binding_id)
    .bind(project_id)
    .bind(connection_id)
    .bind(repository_row.id)
    .bind(actor.id)
    .bind(now)
    .execute(&mut *tx)
    .await
    .map_err(|error| command_database_error(error, "create imported GitHub binding"))?;
    sqlx::query(
        r#"
        INSERT INTO kshift.github_sync_state (
            binding_id, scan_generation, backfill_complete, next_poll_at, updated_at
        )
        VALUES ($1, 1, false, $2, $2)
        "#,
    )
    .bind(binding_id)
    .bind(now)
    .execute(&mut *tx)
    .await
    .map_err(|error| command_database_error(error, "initialize imported GitHub sync state"))?;
    audit_repository_import(
        &mut tx,
        (project_id, binding_id, connection_id),
        actor.id,
        (client_id, command_id),
        repository,
    )
    .await?;
    let binding = load_binding_tx(&mut tx, project_id, binding_id).await?;
    let project = load_project_tx(&mut tx, project_id).await?;
    tx.commit()
        .await
        .map_err(|error| database_error(error, "commit imported GitHub binding"))?;
    Ok(ImportRepositoryResult {
        project,
        binding: binding.into(),
        reused_existing: false,
    })
}

async fn audit_repository_import(
    tx: &mut Transaction<'_, Postgres>,
    (project_id, binding_id, connection_id): (Uuid, Uuid, Uuid),
    actor_id: Uuid,
    (client_id, command_id): (Uuid, Uuid),
    repository: &GitHubRepositoryPageData,
) -> Result<(), ApiError> {
    sqlx::query(
        r#"
        INSERT INTO kshift.audit_log (
            id, project_id, actor_id, client_id, command_id, command_name,
            entity_type, entity_id, before_data, after_data, occurred_at
        )
        VALUES ($1,$2,$3,$4,$5,'import_github_repository','github_binding',$6,NULL,$7,$8)
        "#,
    )
    .bind(Uuid::new_v4())
    .bind(project_id)
    .bind(actor_id)
    .bind(client_id)
    .bind(command_id)
    .bind(binding_id)
    .bind(serde_json::json!({
        "connection_id": connection_id,
        "repository_id": repository.repository_id,
        "full_name": repository.full_name,
    }))
    .bind(Utc::now())
    .execute(&mut **tx)
    .await
    .map_err(|error| command_database_error(error, "audit imported GitHub binding"))?;
    Ok(())
}

/// Create or reuse a binding and initialize its sync state.
pub async fn bind_repository(
    pool: &PgPool,
    actor_id: Uuid,
    project_id: Uuid,
    connection_id: Uuid,
    repository: &GitHubRepositoryPageData,
) -> Result<BindingRecord, ApiError> {
    let mut tx = pool
        .begin()
        .await
        .map_err(|error| database_error(error, "begin GitHub binding transaction"))?;
    let connection_state = sqlx::query_scalar::<_, String>(
        "SELECT state FROM kshift.github_connection WHERE id = $1 FOR UPDATE",
    )
    .bind(connection_id)
    .fetch_optional(&mut *tx)
    .await
    .map_err(|error| database_error(error, "load GitHub connection for binding"))?
    .ok_or_else(|| ApiError::NotFound("GitHub connection not found".to_owned()))?;
    if !matches!(connection_state.as_str(), "active" | "configuring") {
        return Err(ApiError::FailedPrecondition(
            "GitHub connection is not available for binding".to_owned(),
        ));
    }
    let digest =
        Sha256::digest(serde_json::to_vec(&repository.metadata).map_err(|_| ApiError::Internal)?)
            .to_vec();
    let now = Utc::now();
    let repository_row = sqlx::query_as::<_, RepositoryDbRow>(
        r#"
        INSERT INTO kshift.github_repository (
            id, connection_id, repository_id, full_name, visibility, default_branch,
            archived, allowlisted, source_url, external_updated_at, last_synced_at,
            metadata_sha256, created_at, updated_at
        )
        VALUES ($1,$2,$3,$4,$5,$6,$7,true,$8,$9,$10,$11,$12,$12)
        ON CONFLICT (connection_id, repository_id) DO UPDATE SET
            full_name = EXCLUDED.full_name,
            visibility = EXCLUDED.visibility,
            default_branch = EXCLUDED.default_branch,
            archived = EXCLUDED.archived,
            allowlisted = true,
            source_url = EXCLUDED.source_url,
            external_updated_at = EXCLUDED.external_updated_at,
            last_synced_at = EXCLUDED.last_synced_at,
            metadata_sha256 = EXCLUDED.metadata_sha256,
            updated_at = EXCLUDED.updated_at
        RETURNING id, connection_id, repository_id, full_name, visibility, default_branch,
                  archived, allowlisted, source_url, external_updated_at, last_synced_at
        "#,
    )
    .bind(Uuid::new_v4())
    .bind(connection_id)
    .bind(repository.repository_id)
    .bind(&repository.full_name)
    .bind(&repository.visibility)
    .bind(&repository.default_branch)
    .bind(repository.archived)
    .bind(&repository.source_url)
    .bind(repository.external_updated_at)
    .bind(now)
    .bind(digest)
    .bind(now)
    .fetch_one(&mut *tx)
    .await
    .map_err(|error| command_database_error(error, "upsert GitHub repository"))?;

    let existing_binding = sqlx::query_as::<_, BindingDbRow>(
        r#"
        SELECT b.id, b.project_id, b.connection_id, b.repository_uuid,
               r.repository_id, r.full_name, r.visibility, r.default_branch, r.archived,
               b.state, b.freshness, b.projection_revision, b.version,
               s.last_success_at, s.last_attempt_at, s.next_poll_at,
               s.error_class, s.error_summary, r.source_url
        FROM kshift.github_project_binding b
        JOIN kshift.github_repository r ON r.id = b.repository_uuid
        JOIN kshift.github_sync_state s ON s.binding_id = b.id
        WHERE b.project_id = $1 AND b.repository_uuid = $2
        FOR UPDATE OF b
        "#,
    )
    .bind(project_id)
    .bind(repository_row.id)
    .fetch_optional(&mut *tx)
    .await
    .map_err(|error| database_error(error, "load existing GitHub binding"))?;
    if let Some(binding) = existing_binding {
        tx.commit()
            .await
            .map_err(|error| database_error(error, "commit existing GitHub binding"))?;
        return Ok(binding.into());
    }

    let binding_id = Uuid::new_v4();
    sqlx::query(
        r#"
        INSERT INTO kshift.github_project_binding (
            id, project_id, connection_id, repository_uuid, role, is_primary,
            state, freshness, projection_revision, version, created_by, created_at, updated_at
        )
        VALUES ($1,$2,$3,$4,'read',true,'enabled','backfilling',0,1,$5,$6,$6)
        "#,
    )
    .bind(binding_id)
    .bind(project_id)
    .bind(connection_id)
    .bind(repository_row.id)
    .bind(actor_id)
    .bind(now)
    .execute(&mut *tx)
    .await
    .map_err(|error| command_database_error(error, "create GitHub project binding"))?;
    sqlx::query(
        r#"
        INSERT INTO kshift.github_sync_state (
            binding_id, scan_generation, backfill_complete, next_poll_at, updated_at
        )
        VALUES ($1, 1, false, $2, $2)
        "#,
    )
    .bind(binding_id)
    .bind(now)
    .execute(&mut *tx)
    .await
    .map_err(|error| command_database_error(error, "initialize GitHub sync state"))?;
    insert_audit_tx(
        &mut tx,
        actor_id,
        project_id,
        "bind_github_repository",
        binding_id,
        serde_json::json!({
            "connection_id": connection_id,
            "repository_id": repository.repository_id,
            "full_name": repository.full_name,
        }),
    )
    .await?;
    let binding = load_binding_tx(&mut tx, project_id, binding_id).await?;
    tx.commit()
        .await
        .map_err(|error| database_error(error, "commit GitHub binding transaction"))?;
    Ok(binding.into())
}

/// Repository metadata supplied to the binding transaction.
#[derive(Clone, Debug)]
pub struct GitHubRepositoryPageData {
    pub repository_id: i64,
    pub full_name: String,
    pub visibility: String,
    pub default_branch: String,
    pub archived: bool,
    pub source_url: String,
    pub external_updated_at: Option<DateTime<Utc>>,
    pub metadata: serde_json::Value,
}

/// Load one project binding visible to a project member.
pub async fn load_binding(
    pool: &PgPool,
    project_id: Uuid,
    binding_id: Option<Uuid>,
) -> Result<BindingRecord, ApiError> {
    let binding = if let Some(binding_id) = binding_id {
        sqlx::query_as::<_, BindingDbRow>(
            r#"
            SELECT b.id, b.project_id, b.connection_id, b.repository_uuid,
                   r.repository_id, r.full_name, r.visibility, r.default_branch, r.archived,
                   b.state, b.freshness, b.projection_revision, b.version,
                   s.last_success_at, s.last_attempt_at, s.next_poll_at,
                   s.error_class, s.error_summary, r.source_url
            FROM kshift.github_project_binding b
            JOIN kshift.github_repository r ON r.id = b.repository_uuid
            JOIN kshift.github_sync_state s ON s.binding_id = b.id
            WHERE b.project_id = $1 AND b.id = $2
            "#,
        )
        .bind(project_id)
        .bind(binding_id)
        .fetch_optional(pool)
        .await
        .map_err(|error| database_error(error, "load GitHub binding"))?
    } else {
        sqlx::query_as::<_, BindingDbRow>(
            r#"
            SELECT b.id, b.project_id, b.connection_id, b.repository_uuid,
                   r.repository_id, r.full_name, r.visibility, r.default_branch, r.archived,
                   b.state, b.freshness, b.projection_revision, b.version,
                   s.last_success_at, s.last_attempt_at, s.next_poll_at,
                   s.error_class, s.error_summary, r.source_url
            FROM kshift.github_project_binding b
            JOIN kshift.github_repository r ON r.id = b.repository_uuid
            JOIN kshift.github_sync_state s ON s.binding_id = b.id
            WHERE b.project_id = $1 AND b.state = 'enabled'
            ORDER BY b.is_primary DESC, b.created_at
            LIMIT 1
            "#,
        )
        .bind(project_id)
        .fetch_optional(pool)
        .await
        .map_err(|error| database_error(error, "load primary GitHub binding"))?
    };
    binding
        .map(Into::into)
        .ok_or_else(|| ApiError::NotFound("GitHub binding not found".to_owned()))
}

/// Resolve an active project binding from a provider repository identity.
pub async fn binding_for_provider_repository(
    pool: &PgPool,
    connection_id: Uuid,
    repository_id: i64,
) -> Result<Option<Uuid>, ApiError> {
    sqlx::query_scalar::<_, Uuid>(
        r#"
        SELECT b.id
        FROM kshift.github_project_binding b
        JOIN kshift.github_repository r ON r.id = b.repository_uuid
        WHERE b.connection_id = $1
          AND r.repository_id = $2
          AND b.state = 'enabled'
        LIMIT 1
        "#,
    )
    .bind(connection_id)
    .bind(repository_id)
    .fetch_optional(pool)
    .await
    .map_err(|error| database_error(error, "resolve GitHub binding by repository"))
}

/// List all bindings for one project.
pub async fn list_bindings(
    pool: &PgPool,
    project_id: Uuid,
) -> Result<Vec<BindingRecord>, ApiError> {
    let rows = sqlx::query_as::<_, BindingDbRow>(
        r#"
        SELECT b.id, b.project_id, b.connection_id, b.repository_uuid,
               r.repository_id, r.full_name, r.visibility, r.default_branch, r.archived,
               b.state, b.freshness, b.projection_revision, b.version,
               s.last_success_at, s.last_attempt_at, s.next_poll_at,
               s.error_class, s.error_summary, r.source_url
        FROM kshift.github_project_binding b
        JOIN kshift.github_repository r ON r.id = b.repository_uuid
        JOIN kshift.github_sync_state s ON s.binding_id = b.id
        WHERE b.project_id = $1
        ORDER BY b.is_primary DESC, b.created_at
        "#,
    )
    .bind(project_id)
    .fetch_all(pool)
    .await
    .map_err(|error| database_error(error, "list GitHub bindings"))?;
    Ok(rows.into_iter().map(Into::into).collect())
}

/// Load a binding's connection for service-side permission verification.
pub async fn load_binding_connection(
    pool: &PgPool,
    project_id: Uuid,
    binding_id: Uuid,
) -> Result<(BindingRecord, ConnectionRecord), ApiError> {
    let binding = load_binding(pool, project_id, Some(binding_id)).await?;
    let connection = load_connection(pool, binding.connection_id).await?;
    Ok((binding, connection))
}

/// Claim one due binding for a single writer.
pub async fn claim_due_work(
    pool: &PgPool,
    lease_owner: Uuid,
    lease_duration: Duration,
) -> Result<Option<SyncWork>, ApiError> {
    let mut tx = pool
        .begin()
        .await
        .map_err(|error| database_error(error, "begin GitHub work claim"))?;
    let row = sqlx::query_as::<_, WorkDbRow>(
        r#"
        SELECT b.id AS binding_id, b.project_id, b.connection_id, b.repository_uuid,
               r.repository_id, r.full_name, r.visibility, r.default_branch, r.archived,
               b.state, b.freshness, b.projection_revision, b.version,
               s.last_success_at, s.last_attempt_at, s.next_poll_at,
               s.error_class, s.error_summary, r.source_url,
               c.host, c.web_base, c.rest_base, c.graphql_url, c.provider_version,
               c.capability_profile, c.app_id, c.client_id, c.installation_id,
               c.app_private_key_ref, c.client_secret_ref, c.webhook_secret_ref,
               c.state AS connection_state,
               s.backfill_complete, s.last_full_scan_at, s.scan_generation,
               s.reconcile_requested, s.reconcile_reason, s.reconcile_requested_at
        FROM kshift.github_project_binding b
        JOIN kshift.github_repository r ON r.id = b.repository_uuid
        JOIN kshift.github_connection c ON c.id = b.connection_id
        JOIN kshift.github_sync_state s ON s.binding_id = b.id
        WHERE b.state = 'enabled'
          AND c.state = 'active'
          AND COALESCE(s.next_poll_at, '-infinity') <= now()
          AND (s.lease_expires_at IS NULL OR s.lease_expires_at < now())
        ORDER BY COALESCE(s.next_poll_at, '-infinity'), b.id
        LIMIT 1
        FOR UPDATE OF s SKIP LOCKED
        "#,
    )
    .fetch_optional(&mut *tx)
    .await
    .map_err(|error| database_error(error, "select due GitHub binding"))?;
    let Some(row) = row else {
        tx.commit()
            .await
            .map_err(|error| database_error(error, "finish empty GitHub work claim"))?;
        return Ok(None);
    };
    let lease_expires_at = Utc::now() + lease_duration;
    sqlx::query(
        r#"
        UPDATE kshift.github_sync_state
        SET lease_owner = $2, lease_expires_at = $3, last_attempt_at = now(), updated_at = now()
        WHERE binding_id = $1
        "#,
    )
    .bind(row.binding_id)
    .bind(lease_owner)
    .bind(lease_expires_at)
    .execute(&mut *tx)
    .await
    .map_err(|error| database_error(error, "claim GitHub binding lease"))?;
    tx.commit()
        .await
        .map_err(|error| database_error(error, "commit GitHub work claim"))?;
    Ok(Some(SyncWork {
        binding: BindingRecord {
            id: row.binding_id,
            project_id: row.project_id,
            connection_id: row.connection_id,
            repository_uuid: row.repository_uuid,
            repository_id: row.repository_id,
            full_name: row.full_name,
            visibility: row.visibility,
            default_branch: row.default_branch,
            archived: row.archived,
            state: row.state,
            freshness: row.freshness,
            projection_revision: to_u64(row.projection_revision)?,
            version: to_u64(row.version)?,
            last_success_at: row.last_success_at,
            last_attempt_at: row.last_attempt_at,
            next_poll_at: row.next_poll_at,
            error_class: row.error_class,
            error_summary: row.error_summary,
            source_url: row.source_url,
        },
        connection: ConnectionRecord {
            id: row.connection_id,
            host: row.host,
            web_base: row.web_base,
            rest_base: row.rest_base,
            graphql_url: row.graphql_url,
            provider_version: row.provider_version,
            capability_profile: row.capability_profile,
            app_id: row.app_id,
            client_id: row.client_id,
            installation_id: row.installation_id,
            app_private_key_ref: row.app_private_key_ref,
            client_secret_ref: row.client_secret_ref,
            webhook_secret_ref: row.webhook_secret_ref,
            state: row.connection_state,
        },
        backfill_complete: row.backfill_complete,
        last_full_scan_at: row.last_full_scan_at,
        scan_generation: to_u64(row.scan_generation)?,
        reconcile_requested: row.reconcile_requested,
        reconcile_reason: row.reconcile_reason,
        reconcile_requested_at: row.reconcile_requested_at,
        lease_owner,
    }))
}

/// Create one sync run.
pub async fn begin_sync_run(
    pool: &PgPool,
    binding_id: Uuid,
    mode: &str,
    scan_generation: u64,
    trigger: &str,
) -> Result<Uuid, ApiError> {
    let id = Uuid::new_v4();
    sqlx::query(
        r#"
        INSERT INTO kshift.github_sync_run (
            id, binding_id, trigger, mode, state, scan_generation, started_at
        )
        VALUES ($1,$2,$3,$4,'running',$5,now())
        "#,
    )
    .bind(id)
    .bind(binding_id)
    .bind(trigger)
    .bind(mode)
    .bind(to_i64(scan_generation)?)
    .execute(pool)
    .await
    .map_err(|error| database_error(error, "start GitHub sync run"))?;
    Ok(id)
}

/// Select the generation used by a run and reset cursors for a new full scan.
pub async fn prepare_scan_generation(
    pool: &PgPool,
    binding_id: Uuid,
    mode: &str,
) -> Result<u64, ApiError> {
    let mut tx = pool
        .begin()
        .await
        .map_err(|error| database_error(error, "begin scan generation transaction"))?;
    let (generation, backfill_complete, last_full_scan_at, reconcile_requested) = sqlx::query_as::<
        _,
        (i64, bool, Option<DateTime<Utc>>, bool),
    >(
        "SELECT scan_generation, backfill_complete, last_full_scan_at, reconcile_requested FROM kshift.github_sync_state WHERE binding_id = $1 FOR UPDATE",
    )
    .bind(binding_id)
    .fetch_optional(&mut *tx)
    .await
    .map_err(|error| database_error(error, "load scan generation"))?
    .ok_or_else(|| ApiError::NotFound("GitHub sync state not found".to_owned()))?;
    let mut current = to_u64(generation)?;
    let start_new = match mode {
        "reconcile" => last_full_scan_at.is_some() || reconcile_requested,
        "backfill" => backfill_complete,
        _ => false,
    };
    if start_new {
        current = current.checked_add(1).ok_or(ApiError::Internal)?;
        sqlx::query(
            "UPDATE kshift.github_sync_state SET scan_generation = $2, backfill_complete = false, updated_at = now() WHERE binding_id = $1",
        )
        .bind(binding_id)
        .bind(to_i64(current)?)
        .execute(&mut *tx)
        .await
        .map_err(|error| database_error(error, "advance scan generation"))?;
    }
    if mode == "backfill" || mode == "reconcile" {
        sqlx::query(
            "UPDATE kshift.github_sync_cursor SET stream_completed = false, page_cursor = NULL, scan_generation = $2, updated_at = now() WHERE binding_id = $1 AND scan_generation <> $2",
        )
        .bind(binding_id)
        .bind(to_i64(current)?)
        .execute(&mut *tx)
        .await
        .map_err(|error| database_error(error, "reset stale GitHub cursors"))?;
    }
    tx.commit()
        .await
        .map_err(|error| database_error(error, "commit scan generation transaction"))?;
    Ok(current)
}

/// Load the persisted cursor for one stream.
pub async fn load_cursor(
    pool: &PgPool,
    binding_id: Uuid,
    stream_kind: GitHubObjectKind,
    scope_key: &str,
) -> Result<Option<(Option<String>, String, bool, u64)>, ApiError> {
    let row = sqlx::query_as::<_, CursorDbRow>(
        "SELECT page_cursor, query_fingerprint, stream_completed, scan_generation FROM kshift.github_sync_cursor WHERE binding_id = $1 AND stream_kind = $2 AND scope_key = $3",
    )
    .bind(binding_id)
    .bind(stream_kind.as_str())
    .bind(scope_key)
    .fetch_optional(pool)
    .await
    .map_err(|error| database_error(error, "load GitHub sync cursor"))?;
    row.map(|row| {
        Ok((
            row.page_cursor,
            row.query_fingerprint,
            row.stream_completed,
            to_u64(row.scan_generation)?,
        ))
    })
    .transpose()
}

// Shared ordering barrier for source readers that hold transactional locks
// (workflow binding) and sync writers. Acquire it before touching the projection
// or binding rows, not as part of a JOIN whose row-lock order can vary.
async fn lock_projection_state(
    tx: &mut Transaction<'_, Postgres>,
    binding: Uuid,
    writer: bool,
) -> Result<(), ApiError> {
    let sql = if writer {
        "SELECT binding_id FROM kshift.github_sync_state WHERE binding_id=$1 FOR UPDATE"
    } else {
        "SELECT binding_id FROM kshift.github_sync_state WHERE binding_id=$1 FOR SHARE"
    };
    sqlx::query_scalar::<_, Uuid>(sql)
        .bind(binding)
        .fetch_optional(&mut **tx)
        .await
        .map_err(|e| database_error(e, "lock GitHub projection state"))?
        .ok_or_else(|| ApiError::FailedPrecondition("imported_repository_not_available".into()))?;
    Ok(())
}

async fn lock_binding_for_projection_update(
    tx: &mut Transaction<'_, Postgres>,
    binding: Uuid,
) -> Result<(), ApiError> {
    sqlx::query_scalar::<_, Uuid>(
        "SELECT id FROM kshift.github_project_binding WHERE id=$1 FOR NO KEY UPDATE",
    )
    .bind(binding)
    .fetch_one(&mut **tx)
    .await
    .map_err(|e| database_error(e, "lock GitHub projection revision"))?;
    Ok(())
}

#[derive(Debug, sqlx::FromRow)]
struct ExistingObjectObservation {
    source_version: String,
    payload_digest: Vec<u8>,
    title: Option<String>,
    workflow_state: Option<String>,
    author_login: Option<String>,
    source_url: String,
    external_updated_at: Option<DateTime<Utc>>,
    metadata: serde_json::Value,
}

fn managed_nested_metadata_keys(kind: GitHubObjectKind) -> &'static [&'static str] {
    match kind {
        GitHubObjectKind::Issue => &["native_relations", "native_relations_truncated"],
        GitHubObjectKind::PullRequest => &["reviews_complete", "check_run_ids", "checks_complete"],
        _ => &[],
    }
}

fn metadata_without_managed_keys(
    metadata: &serde_json::Value,
    kind: GitHubObjectKind,
) -> serde_json::Value {
    let mut metadata = metadata.clone();
    let Some(metadata) = metadata.as_object_mut() else {
        return serde_json::json!({});
    };
    for key in managed_nested_metadata_keys(kind) {
        metadata.remove(*key);
    }
    serde_json::Value::Object(metadata.clone())
}

fn same_object_content(existing: &ExistingObjectObservation, incoming: &GitHubObjectData) -> bool {
    let timestamp_key = |value: Option<&DateTime<Utc>>| {
        value.map(|timestamp| (timestamp.timestamp(), timestamp.timestamp_subsec_micros()))
    };
    existing.title == incoming.title
        && existing.workflow_state == incoming.workflow_state
        && existing.author_login == incoming.author_login
        && existing.source_url == incoming.source_url
        && timestamp_key(existing.external_updated_at.as_ref())
            == timestamp_key(incoming.external_updated_at.as_ref())
        && metadata_without_managed_keys(&existing.metadata, incoming.kind)
            == metadata_without_managed_keys(&incoming.metadata, incoming.kind)
}

// The batch path preserves the legacy per-row conflict/freshness matrix while
// collapsing bounded page writes into set-based statements. Malformed pages with
// duplicate object identities use the legacy sequential path below.
#[derive(Clone, Copy)]
struct ObjectBatchInput<'a> {
    object: &'a GitHubObjectData,
    id: Uuid,
    digest: &'a [u8],
    pending_invalidation: bool,
}

#[derive(Debug, sqlx::FromRow)]
struct ExistingBatchObjectObservation {
    kind: String,
    external_object_id: String,
    source_version: String,
    payload_digest: Vec<u8>,
    title: Option<String>,
    workflow_state: Option<String>,
    author_login: Option<String>,
    source_url: String,
    external_updated_at: Option<DateTime<Utc>>,
    metadata: serde_json::Value,
}

fn object_batch_key(kind: &str, external_object_id: &str) -> (String, String) {
    (kind.to_owned(), external_object_id.to_owned())
}

fn object_batch_input_json(input: &ObjectBatchInput<'_>) -> serde_json::Value {
    serde_json::json!({
        "id": input.id,
        "kind": input.object.kind.as_str(),
        "external_object_id": input.object.external_object_id,
        "parent_external_object_id": input.object.parent_external_object_id,
        "source_version": input.object.source_version,
        "payload_digest_hex": hex::encode(input.digest),
        "title": input.object.title,
        "workflow_state": input.object.workflow_state,
        "author_login": input.object.author_login,
        "source_url": input.object.source_url,
        "external_updated_at": input.object.external_updated_at,
        "metadata": input.object.metadata,
        "is_truncated": input.object.is_truncated,
        "pending_invalidation": input.pending_invalidation,
    })
}

async fn apply_page_objects_individually(
    tx: &mut Transaction<'_, Postgres>,
    binding_id: Uuid,
    objects: &[GitHubObjectData],
    freshness: GitHubFreshness,
    scan_generation: u64,
    now: DateTime<Utc>,
) -> Result<(usize, Vec<String>), ApiError> {
    let mut changed = 0_usize;
    let mut changed_ids = Vec::new();
    for object in objects {
        let object_id = object_id(binding_id, object.kind, &object.external_object_id);
        let payload = serde_json::to_vec(object).map_err(|_| ApiError::Internal)?;
        let digest = Sha256::digest(&payload).to_vec();
        let pending_invalidation = sqlx::query_scalar::<_, bool>(
            "DELETE FROM kshift.github_fact_invalidation WHERE binding_id=$1 AND kind=$2 AND external_object_id=$3 RETURNING true",
        )
        .bind(binding_id)
        .bind(object.kind.as_str())
        .bind(&object.external_object_id)
        .fetch_optional(&mut **tx)
        .await
        .map_err(|error| database_error(error, "take pending GitHub fact invalidation"))?
        .unwrap_or(false);
        let result = sqlx::query_scalar::<_, Uuid>(
            r#"
            INSERT INTO kshift.github_external_object (
                id, binding_id, kind, external_object_id, parent_external_object_id,
                source_version, payload_digest, title, workflow_state, author_login,
                source_url, external_updated_at, last_synced_at, freshness, metadata,
                is_truncated, visibility, tombstoned_at, last_seen_generation,
                created_at, updated_at, source_document_dirty,
                source_document_generation
            )
            VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,
                CASE WHEN $18 OR $16 THEN 'stale' ELSE $14 END,$15,$16,'visible',NULL,$17,$13,$13,$18,$19)
            ON CONFLICT (binding_id, kind, external_object_id) DO UPDATE SET
                parent_external_object_id = EXCLUDED.parent_external_object_id,
                source_version = EXCLUDED.source_version,
                payload_digest = EXCLUDED.payload_digest,
                title = EXCLUDED.title,
                workflow_state = EXCLUDED.workflow_state,
                author_login = EXCLUDED.author_login,
                source_url = EXCLUDED.source_url,
                external_updated_at = EXCLUDED.external_updated_at,
                last_synced_at = EXCLUDED.last_synced_at,
                freshness = CASE WHEN kshift.github_external_object.source_document_dirty
                                      OR EXCLUDED.source_document_dirty
                                      OR EXCLUDED.is_truncated
                                 THEN 'stale' ELSE EXCLUDED.freshness END,
                source_document_dirty = kshift.github_external_object.source_document_dirty
                                      OR EXCLUDED.source_document_dirty,
                source_document_generation = kshift.github_external_object.source_document_generation
                    + 1 + CASE WHEN EXCLUDED.source_document_generation > 0 THEN 1 ELSE 0 END,
                source_conflict_pending = false,
                fact_source = 'poll',
                metadata = EXCLUDED.metadata,
                is_truncated = EXCLUDED.is_truncated,
                visibility = 'visible',
                tombstoned_at = NULL,
                last_seen_generation = EXCLUDED.last_seen_generation,
                updated_at = EXCLUDED.updated_at
            WHERE (
                    COALESCE(EXCLUDED.external_updated_at, 'epoch'::timestamptz),
                    EXCLUDED.source_version
                ) > (
                    COALESCE(kshift.github_external_object.external_updated_at, 'epoch'::timestamptz),
                    kshift.github_external_object.source_version
                )
                OR (
                    COALESCE(EXCLUDED.external_updated_at, 'epoch'::timestamptz),
                    EXCLUDED.source_version
                ) = (
                    COALESCE(kshift.github_external_object.external_updated_at, 'epoch'::timestamptz),
                    kshift.github_external_object.source_version
                ) AND kshift.github_external_object.source_conflict_pending
            RETURNING id
            "#,
        )
        .bind(object_id)
        .bind(binding_id)
        .bind(object.kind.as_str())
        .bind(&object.external_object_id)
        .bind(&object.parent_external_object_id)
        .bind(&object.source_version)
        .bind(&digest)
        .bind(&object.title)
        .bind(&object.workflow_state)
        .bind(&object.author_login)
        .bind(&object.source_url)
        .bind(object.external_updated_at)
        .bind(now)
        .bind(freshness.as_str())
        .bind(&object.metadata)
        .bind(object.is_truncated)
        .bind(to_i64(scan_generation)?)
        .bind(pending_invalidation)
        .bind(i64::from(pending_invalidation))
        .fetch_optional(&mut **tx)
        .await
        .map_err(|error| command_database_error(error, "upsert GitHub projection object"))?;
        if let Some(inserted_id) = result {
            changed += 1;
            changed_ids.push(object_id_string(inserted_id));
        } else {
            let existing = sqlx::query_as::<_, ExistingObjectObservation>(
                r#"
                SELECT source_version, payload_digest, title, workflow_state,
                       author_login, source_url, external_updated_at, metadata
                FROM kshift.github_external_object
                WHERE binding_id = $1 AND kind = $2 AND external_object_id = $3
                FOR UPDATE
                "#,
            )
            .bind(binding_id)
            .bind(object.kind.as_str())
            .bind(&object.external_object_id)
            .fetch_one(&mut **tx)
            .await
            .map_err(|error| database_error(error, "load GitHub object observation"))?;
            let incoming_is_current = (
                object.external_updated_at.as_ref(),
                object.source_version.as_str(),
            ) >= (
                existing.external_updated_at.as_ref(),
                existing.source_version.as_str(),
            );
            let authoritative = incoming_is_current && same_object_content(&existing, object);
            let digest_changed = authoritative && existing.payload_digest != digest;
            if digest_changed {
                changed += 1;
                changed_ids.push(object_id_string(object_id));
            }
            let metadata_update = authoritative.then_some(&object.metadata);
            let digest_update = authoritative.then_some(digest.as_slice());
            sqlx::query(
                r#"
                UPDATE kshift.github_external_object
                SET last_seen_generation = CASE WHEN $11 THEN $3 ELSE last_seen_generation END,
                    last_synced_at = CASE WHEN $11 THEN $4 ELSE last_synced_at END,
                    updated_at = $4,
                    is_truncated = CASE
                        WHEN $11 THEN $10 ELSE is_truncated
                    END,
                    metadata = CASE WHEN $11 THEN $12 ELSE metadata END,
                    payload_digest = CASE WHEN $11 THEN $13 ELSE payload_digest END,
                    freshness = CASE
                        WHEN source_document_dirty OR $7
                          OR ($14 AND NOT $11)
                          OR ((
                                COALESCE($8::timestamptz,'epoch'::timestamptz), $9
                              ) >= (
                                COALESCE(external_updated_at,'epoch'::timestamptz), source_version
                              ) AND $10)
                        THEN 'stale'
                        WHEN (COALESCE($8::timestamptz,'epoch'::timestamptz), $9) >=
                             (COALESCE(external_updated_at,'epoch'::timestamptz), source_version)
                        THEN $5 ELSE freshness
                    END,
                    source_conflict_pending = source_conflict_pending OR ($14 AND NOT $11),
                    source_document_dirty = source_document_dirty OR $7,
                    source_document_generation = source_document_generation
                        + CASE WHEN $7 THEN 1 ELSE 0 END
                WHERE binding_id = $1 AND kind = $2 AND external_object_id = $6
                "#,
            )
            .bind(binding_id)
            .bind(object.kind.as_str())
            .bind(to_i64(scan_generation)?)
            .bind(now)
            .bind(freshness.as_str())
            .bind(&object.external_object_id)
            .bind(pending_invalidation)
            .bind(object.external_updated_at)
            .bind(&object.source_version)
            .bind(object.is_truncated)
            .bind(authoritative)
            .bind(metadata_update)
            .bind(digest_update)
            .bind(incoming_is_current)
            .execute(&mut **tx)
            .await
            .map_err(|error| command_database_error(error, "refresh GitHub object observation"))?;
        }
    }
    Ok((changed, changed_ids))
}

async fn apply_page_objects_batch(
    tx: &mut Transaction<'_, Postgres>,
    binding_id: Uuid,
    objects: &[GitHubObjectData],
    freshness: GitHubFreshness,
    scan_generation: u64,
    now: DateTime<Utc>,
) -> Result<(usize, Vec<String>), ApiError> {
    if objects.is_empty() {
        return Ok((0, Vec::new()));
    }
    let mut keys = HashSet::with_capacity(objects.len());
    if objects.iter().any(|object| {
        !keys.insert(object_batch_key(
            object.kind.as_str(),
            &object.external_object_id,
        ))
    }) {
        return apply_page_objects_individually(
            tx,
            binding_id,
            objects,
            freshness,
            scan_generation,
            now,
        )
        .await;
    }

    let prepared = objects
        .iter()
        .map(|object| {
            let payload = serde_json::to_vec(object).map_err(|_| ApiError::Internal)?;
            Ok((
                object,
                object_id(binding_id, object.kind, &object.external_object_id),
                Sha256::digest(&payload).to_vec(),
            ))
        })
        .collect::<Result<Vec<_>, ApiError>>()?;
    let input_json = serde_json::Value::Array(
        prepared
            .iter()
            .map(|(object, id, digest)| {
                object_batch_input_json(&ObjectBatchInput {
                    object,
                    id: *id,
                    digest,
                    pending_invalidation: false,
                })
            })
            .collect(),
    );
    let deleted_invalidations = sqlx::query_as::<_, (String, String)>(
        r#"
        WITH input AS (
            SELECT *
            FROM jsonb_to_recordset($2::jsonb) AS row(
                kind text,
                external_object_id text
            )
        )
        DELETE FROM kshift.github_fact_invalidation AS invalidation
        USING input
        WHERE invalidation.binding_id = $1
          AND invalidation.kind = input.kind
          AND invalidation.external_object_id = input.external_object_id
        RETURNING invalidation.kind, invalidation.external_object_id
        "#,
    )
    .bind(binding_id)
    .bind(&input_json)
    .fetch_all(&mut **tx)
    .await
    .map_err(|error| database_error(error, "take pending GitHub fact invalidations"))?;
    let pending_invalidations = deleted_invalidations.into_iter().collect::<HashSet<_>>();
    let upsert_input_json = serde_json::Value::Array(
        prepared
            .iter()
            .map(|(object, id, digest)| {
                object_batch_input_json(&ObjectBatchInput {
                    object,
                    id: *id,
                    digest,
                    pending_invalidation: pending_invalidations.contains(&object_batch_key(
                        object.kind.as_str(),
                        &object.external_object_id,
                    )),
                })
            })
            .collect(),
    );
    let upserted = sqlx::query_as::<_, (String, String)>(
        r#"
        WITH input AS (
            SELECT *
            FROM jsonb_to_recordset($5::jsonb) AS row(
                id uuid,
                kind text,
                external_object_id text,
                parent_external_object_id text,
                source_version text,
                payload_digest_hex text,
                title text,
                workflow_state text,
                author_login text,
                source_url text,
                external_updated_at timestamptz,
                metadata jsonb,
                is_truncated boolean,
                pending_invalidation boolean
            )
        )
        INSERT INTO kshift.github_external_object (
            id, binding_id, kind, external_object_id, parent_external_object_id,
            source_version, payload_digest, title, workflow_state, author_login,
            source_url, external_updated_at, last_synced_at, freshness, metadata,
            is_truncated, visibility, tombstoned_at, last_seen_generation,
            created_at, updated_at, source_document_dirty,
            source_document_generation
        )
        SELECT input.id,$1,input.kind,input.external_object_id,input.parent_external_object_id,
               input.source_version,decode(input.payload_digest_hex,'hex'),input.title,
               input.workflow_state,input.author_login,input.source_url,
               input.external_updated_at,$4,
               CASE WHEN input.pending_invalidation OR input.is_truncated
                    THEN 'stale' ELSE $2 END,
               input.metadata,input.is_truncated,'visible',NULL,$3,$4,$4,
               input.pending_invalidation,
               CASE WHEN input.pending_invalidation THEN 1 ELSE 0 END
        FROM input
        ON CONFLICT (binding_id, kind, external_object_id) DO UPDATE SET
            parent_external_object_id = EXCLUDED.parent_external_object_id,
            source_version = EXCLUDED.source_version,
            payload_digest = EXCLUDED.payload_digest,
            title = EXCLUDED.title,
            workflow_state = EXCLUDED.workflow_state,
            author_login = EXCLUDED.author_login,
            source_url = EXCLUDED.source_url,
            external_updated_at = EXCLUDED.external_updated_at,
            last_synced_at = EXCLUDED.last_synced_at,
            freshness = CASE WHEN kshift.github_external_object.source_document_dirty
                                  OR EXCLUDED.source_document_dirty
                                  OR EXCLUDED.is_truncated
                             THEN 'stale' ELSE EXCLUDED.freshness END,
            source_document_dirty = kshift.github_external_object.source_document_dirty
                                  OR EXCLUDED.source_document_dirty,
            source_document_generation = kshift.github_external_object.source_document_generation
                + 1 + CASE WHEN EXCLUDED.source_document_generation > 0 THEN 1 ELSE 0 END,
            source_conflict_pending = false,
            fact_source = 'poll',
            metadata = EXCLUDED.metadata,
            is_truncated = EXCLUDED.is_truncated,
            visibility = 'visible',
            tombstoned_at = NULL,
            last_seen_generation = EXCLUDED.last_seen_generation,
            updated_at = EXCLUDED.updated_at
        WHERE (
                COALESCE(EXCLUDED.external_updated_at, 'epoch'::timestamptz),
                EXCLUDED.source_version
            ) > (
                COALESCE(kshift.github_external_object.external_updated_at, 'epoch'::timestamptz),
                kshift.github_external_object.source_version
            )
            OR (
                COALESCE(EXCLUDED.external_updated_at, 'epoch'::timestamptz),
                EXCLUDED.source_version
            ) = (
                COALESCE(kshift.github_external_object.external_updated_at, 'epoch'::timestamptz),
                kshift.github_external_object.source_version
            ) AND kshift.github_external_object.source_conflict_pending
        RETURNING kind, external_object_id
        "#,
    )
    .bind(binding_id)
    .bind(freshness.as_str())
    .bind(to_i64(scan_generation)?)
    .bind(now)
    .bind(&upsert_input_json)
    .fetch_all(&mut **tx)
    .await
    .map_err(|error| command_database_error(error, "batch upsert GitHub projection objects"))?;
    let mut changed = upserted.len();
    let upserted_keys = upserted.into_iter().collect::<HashSet<_>>();
    let mut changed_ids = prepared
        .iter()
        .filter(|(object, _, _)| {
            upserted_keys.contains(&object_batch_key(
                object.kind.as_str(),
                &object.external_object_id,
            ))
        })
        .map(|(_, id, _)| object_id_string(*id))
        .collect::<Vec<_>>();

    let fallback_json = serde_json::Value::Array(
        prepared
            .iter()
            .filter(|(object, _, _)| {
                !upserted_keys.contains(&object_batch_key(
                    object.kind.as_str(),
                    &object.external_object_id,
                ))
            })
            .map(|(object, id, digest)| {
                object_batch_input_json(&ObjectBatchInput {
                    object,
                    id: *id,
                    digest,
                    pending_invalidation: pending_invalidations.contains(&object_batch_key(
                        object.kind.as_str(),
                        &object.external_object_id,
                    )),
                })
            })
            .collect(),
    );
    let fallback_count = fallback_json.as_array().map_or(0, Vec::len);
    if fallback_count == 0 {
        return Ok((changed, changed_ids));
    }

    let existing = sqlx::query_as::<_, ExistingBatchObjectObservation>(
        r#"
        WITH input AS (
            SELECT *
            FROM jsonb_to_recordset($2::jsonb) AS row(
                kind text,
                external_object_id text
            )
        )
        SELECT object.kind, object.external_object_id, object.source_version,
               object.payload_digest, object.title, object.workflow_state,
               object.author_login, object.source_url, object.external_updated_at,
               object.metadata
        FROM kshift.github_external_object AS object
        JOIN input
          ON input.kind = object.kind
         AND input.external_object_id = object.external_object_id
        WHERE object.binding_id = $1
        ORDER BY object.id
        FOR UPDATE OF object
        "#,
    )
    .bind(binding_id)
    .bind(&fallback_json)
    .fetch_all(&mut **tx)
    .await
    .map_err(|error| database_error(error, "load GitHub object observations for batch refresh"))?;
    let existing = existing
        .into_iter()
        .map(|row| (object_batch_key(&row.kind, &row.external_object_id), row))
        .collect::<HashMap<_, _>>();

    let mut fallback_updates = Vec::with_capacity(fallback_count);
    for (object, _, digest) in prepared.iter().filter(|(object, _, _)| {
        !upserted_keys.contains(&object_batch_key(
            object.kind.as_str(),
            &object.external_object_id,
        ))
    }) {
        let key = object_batch_key(object.kind.as_str(), &object.external_object_id);
        let existing = existing.get(&key).ok_or(ApiError::Internal)?;
        let existing_observation = ExistingObjectObservation {
            source_version: existing.source_version.clone(),
            payload_digest: existing.payload_digest.clone(),
            title: existing.title.clone(),
            workflow_state: existing.workflow_state.clone(),
            author_login: existing.author_login.clone(),
            source_url: existing.source_url.clone(),
            external_updated_at: existing.external_updated_at,
            metadata: existing.metadata.clone(),
        };
        let incoming_is_current = (
            object.external_updated_at.as_ref(),
            object.source_version.as_str(),
        ) >= (
            existing.external_updated_at.as_ref(),
            existing.source_version.as_str(),
        );
        let authoritative =
            incoming_is_current && same_object_content(&existing_observation, object);
        if authoritative && existing.payload_digest != *digest {
            changed += 1;
            changed_ids.push(object_id_string(object_id(
                binding_id,
                object.kind,
                &object.external_object_id,
            )));
        }
        fallback_updates.push(serde_json::json!({
            "kind": object.kind.as_str(),
            "external_object_id": object.external_object_id,
            "external_updated_at": object.external_updated_at,
            "source_version": object.source_version,
            "is_truncated": object.is_truncated,
            "authoritative": authoritative,
            "incoming_is_current": incoming_is_current,
            "pending_invalidation": pending_invalidations.contains(&key),
            "metadata": authoritative.then_some(&object.metadata),
            "payload_digest_hex": authoritative.then(|| hex::encode(digest)),
        }));
    }

    sqlx::query(
        r#"
        WITH input AS (
            SELECT *
            FROM jsonb_to_recordset($5::jsonb) AS row(
                kind text,
                external_object_id text,
                external_updated_at timestamptz,
                source_version text,
                is_truncated boolean,
                authoritative boolean,
                incoming_is_current boolean,
                pending_invalidation boolean,
                metadata jsonb,
                payload_digest_hex text
            )
        )
        UPDATE kshift.github_external_object AS object
        SET last_seen_generation = CASE
                WHEN input.authoritative THEN $2 ELSE object.last_seen_generation END,
            last_synced_at = CASE
                WHEN input.authoritative THEN $3 ELSE object.last_synced_at END,
            updated_at = $3,
            is_truncated = CASE
                WHEN input.authoritative THEN input.is_truncated ELSE object.is_truncated END,
            metadata = CASE
                WHEN input.authoritative THEN input.metadata ELSE object.metadata END,
            payload_digest = CASE
                WHEN input.authoritative THEN decode(input.payload_digest_hex,'hex')
                ELSE object.payload_digest END,
            freshness = CASE
                WHEN object.source_document_dirty OR input.pending_invalidation
                  OR (input.incoming_is_current AND NOT input.authoritative)
                  OR ((
                        COALESCE(input.external_updated_at,'epoch'::timestamptz),
                        input.source_version
                      ) >= (
                        COALESCE(object.external_updated_at,'epoch'::timestamptz),
                        object.source_version
                      ) AND input.is_truncated)
                THEN 'stale'
                WHEN (COALESCE(input.external_updated_at,'epoch'::timestamptz), input.source_version) >=
                     (COALESCE(object.external_updated_at,'epoch'::timestamptz), object.source_version)
                THEN $4 ELSE object.freshness
            END,
            source_conflict_pending = object.source_conflict_pending
                OR (input.incoming_is_current AND NOT input.authoritative),
            source_document_dirty = object.source_document_dirty
                OR input.pending_invalidation,
            source_document_generation = object.source_document_generation
                + CASE WHEN input.pending_invalidation THEN 1 ELSE 0 END
        FROM input
        WHERE object.binding_id = $1
          AND object.kind = input.kind
          AND object.external_object_id = input.external_object_id
        "#,
    )
    .bind(binding_id)
    .bind(to_i64(scan_generation)?)
    .bind(now)
    .bind(freshness.as_str())
    .bind(serde_json::Value::Array(fallback_updates))
    .execute(&mut **tx)
    .await
    .map_err(|error| command_database_error(error, "batch refresh GitHub object observations"))?;
    Ok((changed, changed_ids))
}

fn relation_batch_input_json(
    binding_id: Uuid,
    stream_kind: GitHubObjectKind,
    relations: &[super::model::GitHubRelationData],
) -> serde_json::Value {
    let mut identities = HashSet::with_capacity(relations.len());
    serde_json::Value::Array(
        relations
            .iter()
            .filter_map(|relation| {
                let source_id =
                    object_id(binding_id, stream_kind, &relation.source_external_object_id);
                let identity = (
                    source_id,
                    relation.relation_kind.clone(),
                    relation.target_external_object_id.clone(),
                );
                identities.insert(identity).then(|| {
                    serde_json::json!({
                        "id": Uuid::new_v4(),
                        "source_object_id": source_id,
                        "target_external_object_id": relation.target_external_object_id,
                        "relation_kind": relation.relation_kind,
                    })
                })
            })
            .collect(),
    )
}

async fn apply_page_relation_replacements_batch(
    tx: &mut Transaction<'_, Postgres>,
    binding_id: Uuid,
    replace_source_ids: &[Uuid],
    relation_rows: &serde_json::Value,
) -> Result<(), ApiError> {
    if replace_source_ids.is_empty() {
        return Ok(());
    }
    sqlx::query(
        r#"
        WITH input AS (
            SELECT *
            FROM jsonb_to_recordset($3::jsonb) AS row(
                source_object_id uuid,
                target_external_object_id text,
                relation_kind text
            )
        )
        DELETE FROM kshift.github_object_relation AS relation
        WHERE relation.binding_id = $1
          AND relation.source_object_id = ANY($2)
          AND relation.authority = 'github_native'
          AND relation.relation_kind IN ('parent_of', 'blocked_by')
          AND NOT EXISTS (
                SELECT 1
                FROM input
                WHERE input.source_object_id = relation.source_object_id
                  AND input.relation_kind = relation.relation_kind
                  AND input.target_external_object_id = relation.target_external_object_id
              )
        "#,
    )
    .bind(binding_id)
    .bind(replace_source_ids)
    .bind(relation_rows)
    .execute(&mut **tx)
    .await
    .map_err(|error| database_error(error, "replace GitHub issue relations"))?;
    Ok(())
}

async fn apply_page_relations_batch(
    tx: &mut Transaction<'_, Postgres>,
    binding_id: Uuid,
    relation_rows: &serde_json::Value,
    now: DateTime<Utc>,
) -> Result<(), ApiError> {
    if relation_rows.as_array().is_some_and(Vec::is_empty) {
        return Ok(());
    }
    sqlx::query(
        r#"
        WITH input AS (
            SELECT *
            FROM jsonb_to_recordset($2::jsonb) AS row(
                id uuid,
                source_object_id uuid,
                target_external_object_id text,
                relation_kind text
            )
        )
        INSERT INTO kshift.github_object_relation (
            id, binding_id, source_object_id, target_external_object_id,
            target_object_id, relation_kind, authority, created_at
        )
        SELECT input.id,$1,input.source_object_id,input.target_external_object_id,
               target.id,input.relation_kind,'github_native',$3
        FROM input
        JOIN kshift.github_external_object AS source
          ON source.id = input.source_object_id
         AND source.binding_id = $1
        LEFT JOIN kshift.github_external_object AS target
          ON target.binding_id = $1
         AND target.external_object_id = input.target_external_object_id
         AND target.kind = 'issue'
        ON CONFLICT (binding_id, source_object_id, relation_kind, target_external_object_id)
        DO UPDATE SET target_object_id = EXCLUDED.target_object_id
        WHERE kshift.github_object_relation.authority = 'github_native'
          AND kshift.github_object_relation.target_object_id IS DISTINCT FROM EXCLUDED.target_object_id
        "#,
    )
    .bind(binding_id)
    .bind(relation_rows)
    .bind(now)
    .execute(&mut **tx)
    .await
    .map_err(|error| command_database_error(error, "batch upsert GitHub relations"))?;
    Ok(())
}

async fn apply_page_tombstones_batch(
    tx: &mut Transaction<'_, Postgres>,
    binding_id: Uuid,
    object_kind: GitHubObjectKind,
    tombstones: &[String],
    now: DateTime<Utc>,
) -> Result<(usize, Vec<String>), ApiError> {
    if tombstones.is_empty() {
        return Ok((0, Vec::new()));
    }
    let tombstoned = sqlx::query_scalar::<_, String>(
        r#"
        UPDATE kshift.github_external_object
        SET visibility = 'deleted',
            tombstoned_at = COALESCE(tombstoned_at, $3),
            freshness = $4,
            source_conflict_pending = false,
            source_document_dirty = false,
            updated_at = $3
        WHERE binding_id = $1 AND kind = $2 AND external_object_id = ANY($5)
          AND (
                visibility = 'visible'
                OR (visibility = 'deleted' AND source_conflict_pending)
              )
        RETURNING external_object_id
        "#,
    )
    .bind(binding_id)
    .bind(object_kind.as_str())
    .bind(now)
    .bind(GitHubFreshness::Fresh.as_str())
    .bind(tombstones)
    .fetch_all(&mut **tx)
    .await
    .map_err(|error| command_database_error(error, "batch tombstone GitHub objects"))?;
    Ok((
        tombstoned.len(),
        tombstoned
            .into_iter()
            .map(|external_object_id| format!("tombstone:{external_object_id}"))
            .collect(),
    ))
}

/// Apply one normalized stream page atomically.
pub async fn apply_page(
    pool: &PgPool,
    request: ApplyPage<'_>,
) -> Result<ApplyPageOutcome, ApiError> {
    let mut tx = pool
        .begin()
        .await
        .map_err(|error| database_error(error, "begin GitHub projection apply"))?;
    lock_projection_state(&mut tx, request.binding_id, true).await?;
    let now = Utc::now();
    let connection_id = sqlx::query_scalar::<_, Uuid>(
        "SELECT connection_id FROM kshift.github_project_binding WHERE id = $1",
    )
    .bind(request.binding_id)
    .fetch_one(&mut *tx)
    .await
    .map_err(|error| database_error(error, "load binding connection"))?;
    let mut changed_ids = Vec::new();
    let mut changed = 0_usize;
    let mut repository_changed = false;
    if let Some(repository) = request.page.repository.as_ref() {
        let digest =
            Sha256::digest(serde_json::to_vec(repository).map_err(|_| ApiError::Internal)?)
                .to_vec();
        let rows = sqlx::query(
            r#"
            UPDATE kshift.github_repository
            SET full_name = $2, visibility = $3, default_branch = $4, archived = $5,
                source_url = $6, external_updated_at = $7, last_synced_at = $8,
                metadata_sha256 = $9, updated_at = $8
            WHERE connection_id = $10 AND repository_id = $1
              AND (metadata_sha256 IS DISTINCT FROM $9 OR full_name <> $2)
            "#,
        )
        .bind(repository.repository_id)
        .bind(&repository.full_name)
        .bind(&repository.visibility)
        .bind(&repository.default_branch)
        .bind(repository.archived)
        .bind(&repository.source_url)
        .bind(repository.external_updated_at)
        .bind(now)
        .bind(digest)
        .bind(connection_id)
        .execute(&mut *tx)
        .await
        .map_err(|error| command_database_error(error, "update GitHub repository projection"))?
        .rows_affected();
        if rows > 0 {
            repository_changed = true;
            changed += usize::try_from(rows).unwrap_or(usize::MAX);
        }
    }

    lock_binding_for_projection_update(&mut tx, request.binding_id).await?;
    let (objects_changed, object_changed_ids) = apply_page_objects_batch(
        &mut tx,
        request.binding_id,
        &request.page.objects,
        request.freshness,
        request.scan_generation,
        now,
    )
    .await?;
    changed += objects_changed;
    changed_ids.extend(object_changed_ids);

    let relation_rows = relation_batch_input_json(
        request.binding_id,
        request.stream_kind,
        &request.page.relations,
    );
    // Replace only native edges for observed issue sources; local edges are independent.
    if request.stream_kind == GitHubObjectKind::Issue {
        let sources: Vec<Uuid> = request
            .page
            .objects
            .iter()
            .filter(|object| {
                object.kind == GitHubObjectKind::Issue
                    && object.metadata.get("native_relations").is_some()
            })
            .map(|object| object_id(request.binding_id, object.kind, &object.external_object_id))
            .collect();
        apply_page_relation_replacements_batch(
            &mut tx,
            request.binding_id,
            &sources,
            &relation_rows,
        )
        .await?;
        // A native relation may be observed before its target's top-level page.
        sqlx::query(
            r#"
            UPDATE kshift.github_object_relation r SET target_object_id = o.id
            FROM kshift.github_external_object o
            WHERE r.binding_id = $1 AND o.id = ANY($2) AND o.binding_id = r.binding_id
              AND r.target_external_object_id = o.external_object_id
              AND r.authority = 'github_native' AND r.relation_kind IN ('parent_of', 'blocked_by')
              AND r.target_object_id IS DISTINCT FROM o.id
        "#,
        )
        .bind(request.binding_id)
        .bind(&sources)
        .execute(&mut *tx)
        .await
        .map_err(|error| database_error(error, "resolve deferred GitHub issue relations"))?;
    }
    apply_page_relations_batch(&mut tx, request.binding_id, &relation_rows, now).await?;

    let (tombstones_changed, tombstone_changed_ids) = apply_page_tombstones_batch(
        &mut tx,
        request.binding_id,
        request.stream_kind,
        &request.page.tombstone_external_object_ids,
        now,
    )
    .await?;
    changed += tombstones_changed;
    changed_ids.extend(tombstone_changed_ids);

    let revision = if changed > 0 {
        let revision = sqlx::query_scalar::<_, i64>(
            r#"
            UPDATE kshift.github_project_binding
            SET projection_revision = projection_revision + 1, updated_at = now()
            WHERE id = $1
            RETURNING projection_revision
            "#,
        )
        .bind(request.binding_id)
        .fetch_one(&mut *tx)
        .await
        .map_err(|error| command_database_error(error, "advance GitHub projection revision"))?;
        let revision = to_u64(revision)?;
        let mut changes = Vec::with_capacity(changed_ids.len());
        if repository_changed {
            changes.push(v1::GitHubProjectionChange {
                change: Some(v1::git_hub_projection_change::Change::RepositoryUpdated(
                    true,
                )),
            });
        }
        for id in changed_ids {
            if let Some(tombstone) = id.strip_prefix("tombstone:") {
                changes.push(v1::GitHubProjectionChange {
                    change: Some(
                        v1::git_hub_projection_change::Change::TombstonedExternalObjectId(
                            tombstone.to_owned(),
                        ),
                    ),
                });
            } else {
                changes.push(v1::GitHubProjectionChange {
                    change: Some(v1::git_hub_projection_change::Change::ObjectId(id)),
                });
            }
        }
        let event = v1::GitHubProjectionEvent {
            binding_id: request.binding_id.to_string(),
            revision,
            changes,
            occurred_at: Some(prost_types::Timestamp {
                seconds: now.timestamp(),
                nanos: now.timestamp_subsec_nanos() as i32,
            }),
        };
        let payload = event.encode_to_vec();
        sqlx::query(
            r#"
            INSERT INTO kshift.github_projection_event (
                binding_id, revision, event_kind, payload, created_at, expires_at
            )
            VALUES ($1,$2,'projection_changed',$3,$4,$4 + make_interval(days => $5))
            "#,
        )
        .bind(request.binding_id)
        .bind(to_i64(revision)?)
        .bind(payload)
        .bind(now)
        .bind(request.retention_days)
        .execute(&mut *tx)
        .await
        .map_err(|error| command_database_error(error, "insert GitHub projection event"))?;
        revision
    } else {
        let value = sqlx::query_scalar::<_, i64>(
            "SELECT projection_revision FROM kshift.github_project_binding WHERE id = $1",
        )
        .bind(request.binding_id)
        .fetch_one(&mut *tx)
        .await
        .map_err(|error| database_error(error, "load projection revision"))?;
        to_u64(value)?
    };

    let completed = request.page.exhausted;
    sqlx::query(
        r#"
        INSERT INTO kshift.github_sync_cursor (
            binding_id, stream_kind, scope_key, query_fingerprint, scan_generation,
            page_cursor, etag, stream_completed, pages_processed, last_run_id, updated_at
        )
        VALUES ($1,$2,$3,$4,$5,$6,NULL,$7,1,$8,now())
        ON CONFLICT (binding_id, stream_kind, scope_key) DO UPDATE SET
            query_fingerprint = EXCLUDED.query_fingerprint,
            scan_generation = EXCLUDED.scan_generation,
            page_cursor = EXCLUDED.page_cursor,
            stream_completed = EXCLUDED.stream_completed,
            pages_processed = kshift.github_sync_cursor.pages_processed + 1,
            last_run_id = EXCLUDED.last_run_id,
            updated_at = EXCLUDED.updated_at
        "#,
    )
    .bind(request.binding_id)
    .bind(request.stream_kind.as_str())
    .bind(request.scope_key)
    .bind(request.query_fingerprint)
    .bind(to_i64(request.scan_generation)?)
    .bind(&request.page.next_cursor)
    .bind(completed)
    .bind(request.run_id)
    .execute(&mut *tx)
    .await
    .map_err(|error| command_database_error(error, "advance GitHub sync cursor"))?;

    sqlx::query(
        r#"
        UPDATE kshift.github_sync_run
        SET pages_seen = pages_seen + 1,
            objects_seen = objects_seen + $2,
            objects_changed = objects_changed + $3,
            objects_tombstoned = objects_tombstoned + $4
        WHERE id = $1
        "#,
    )
    .bind(request.run_id)
    .bind(to_i64(request.page.objects.len() as u64)?)
    .bind(to_i64(changed as u64)?)
    .bind(to_i64(
        request.page.tombstone_external_object_ids.len() as u64
    )?)
    .execute(&mut *tx)
    .await
    .map_err(|error| database_error(error, "update GitHub sync run counters"))?;

    sqlx::query(
        r#"
        UPDATE kshift.github_sync_state
        SET rate_limit_remaining = NULL,
            error_class = NULL,
            error_summary = NULL,
            updated_at = now()
        WHERE binding_id = $1
        "#,
    )
    .bind(request.binding_id)
    .execute(&mut *tx)
    .await
    .map_err(|error| database_error(error, "clear GitHub sync error"))?;

    tx.commit()
        .await
        .map_err(|error| database_error(error, "commit GitHub projection apply"))?;
    Ok(ApplyPageOutcome {
        projection_revision: revision,
        objects_changed: changed,
        objects_seen: request.page.objects.len(),
        project_updated: changed > 0,
    })
}

/// Mark all requested streams complete and finalize freshness/tombstones.
#[allow(clippy::too_many_arguments)]
pub async fn finalize_stream_run(
    pool: &PgPool,
    binding_id: Uuid,
    run_id: Uuid,
    scan_generation: u64,
    mode: &str,
    expected_streams: &[(&str, &str)],
    retention_days: i32,
    observed_reconcile_requested_at: Option<DateTime<Utc>>,
    poll_interval_seconds: i64,
) -> Result<(), ApiError> {
    let mut tx = pool
        .begin()
        .await
        .map_err(|error| database_error(error, "begin GitHub finalize"))?;
    lock_projection_state(&mut tx, binding_id, true).await?;
    lock_binding_for_projection_update(&mut tx, binding_id).await?;
    let run_started_at = sqlx::query_scalar::<_, DateTime<Utc>>(
        "SELECT started_at FROM kshift.github_sync_run WHERE id = $1",
    )
    .bind(run_id)
    .fetch_one(&mut *tx)
    .await
    .map_err(|error| database_error(error, "load GitHub sync run start time"))?;
    let now = Utc::now();
    for (kind, scope) in expected_streams {
        let completed = sqlx::query_scalar::<_, bool>(
            r#"
            SELECT stream_completed
            FROM kshift.github_sync_cursor
            WHERE binding_id = $1 AND stream_kind = $2 AND scope_key = $3 AND scan_generation = $4
            "#,
        )
        .bind(binding_id)
        .bind(kind)
        .bind(scope)
        .bind(to_i64(scan_generation)?)
        .fetch_optional(&mut *tx)
        .await
        .map_err(|error| database_error(error, "check GitHub stream completion"))?;
        if completed != Some(true) {
            sqlx::query(
                r#"
                UPDATE kshift.github_sync_run
                SET state = 'partial', finished_at = now()
                WHERE id = $1
                "#,
            )
            .bind(run_id)
            .execute(&mut *tx)
            .await
            .map_err(|error| database_error(error, "mark partial GitHub sync run"))?;
            sqlx::query(
                r#"
                UPDATE kshift.github_project_binding
                SET freshness = CASE WHEN freshness = 'backfilling' THEN 'backfilling' ELSE 'stale' END,
                    last_attempt_at = $2, updated_at = $2
                WHERE id = $1
                "#,
            )
            .bind(binding_id)
            .bind(now)
            .execute(&mut *tx)
            .await
            .map_err(|error| database_error(error, "mark GitHub binding partial"))?;
            let next_poll = now + Duration::minutes(5);
            sqlx::query(
                "UPDATE kshift.github_sync_state SET next_poll_at = $2, lease_owner = NULL, lease_expires_at = NULL, last_attempt_at = $3, updated_at = $3 WHERE binding_id = $1",
            )
            .bind(binding_id)
            .bind(next_poll)
            .bind(now)
            .execute(&mut *tx)
            .await
            .map_err(|error| database_error(error, "reschedule partial GitHub sync"))?;
            tx.commit()
                .await
                .map_err(|error| database_error(error, "commit partial GitHub sync"))?;
            return Ok(());
        }
    }

    if mode == "reconcile" || mode == "backfill" {
        sqlx::query(
            r#"
            UPDATE kshift.github_external_object
            SET freshness = 'fresh', updated_at = $3
            WHERE binding_id = $1
              AND last_seen_generation = $2
              AND visibility = 'visible'
              AND freshness IN ('backfilling', 'stale')
              AND NOT source_document_dirty
              AND NOT source_conflict_pending
              AND NOT is_truncated
            "#,
        )
        .bind(binding_id)
        .bind(to_i64(scan_generation)?)
        .bind(now)
        .execute(&mut *tx)
        .await
        .map_err(|error| command_database_error(error, "promote observed GitHub objects"))?;

        let tombstoned_rows = sqlx::query_scalar::<_, Uuid>(
            r#"
            UPDATE kshift.github_external_object
            SET visibility = 'deleted',
                tombstoned_at = COALESCE(tombstoned_at, $3),
                freshness = 'fresh',
                source_conflict_pending = false,
                source_document_dirty = false,
                updated_at = $3
            WHERE binding_id = $1 AND last_seen_generation < $2
              AND updated_at < $4
              AND (
                    visibility = 'visible'
                    OR (visibility = 'deleted' AND source_conflict_pending)
                  )
              -- Checks are observed only for current PR heads; an old head is not deletion.
              -- Review scans can be bounded; absence from this scan is not proof of deletion.
              AND kind NOT IN ('check_run', 'review', 'commit')
            RETURNING id
            "#,
        )
        .bind(binding_id)
        .bind(to_i64(scan_generation)?)
        .bind(now)
        .bind(run_started_at)
        .fetch_all(&mut *tx)
        .await
        .map_err(|error| command_database_error(error, "tombstone unreconciled GitHub objects"))?;
        if !tombstoned_rows.is_empty() {
            sqlx::query(
                "UPDATE kshift.github_sync_run SET objects_tombstoned = objects_tombstoned + $2 WHERE id = $1",
            )
            .bind(run_id)
            .bind(to_i64(tombstoned_rows.len() as u64)?)
            .execute(&mut *tx)
            .await
            .map_err(|error| database_error(error, "record GitHub tombstones"))?;
            let revision = sqlx::query_scalar::<_, i64>(
                "UPDATE kshift.github_project_binding SET projection_revision = projection_revision + 1, updated_at = $2 WHERE id = $1 RETURNING projection_revision",
            )
            .bind(binding_id)
            .bind(now)
            .fetch_one(&mut *tx)
            .await
            .map_err(|error| command_database_error(error, "advance tombstone revision"))?;
            let event = v1::GitHubProjectionEvent {
                binding_id: binding_id.to_string(),
                revision: to_u64(revision)?,
                changes: tombstoned_rows
                    .into_iter()
                    .map(|id| v1::GitHubProjectionChange {
                        change: Some(
                            v1::git_hub_projection_change::Change::TombstonedExternalObjectId(
                                id.to_string(),
                            ),
                        ),
                    })
                    .collect(),
                occurred_at: Some(prost_types::Timestamp {
                    seconds: now.timestamp(),
                    nanos: now.timestamp_subsec_nanos() as i32,
                }),
            };
            sqlx::query(
                r#"
                INSERT INTO kshift.github_projection_event (
                    binding_id, revision, event_kind, payload, created_at, expires_at
                )
                VALUES ($1,$2,'sync_tombstones',$3,$4,$4 + make_interval(days => $5))
                "#,
            )
            .bind(binding_id)
            .bind(revision)
            .bind(event.encode_to_vec())
            .bind(now)
            .bind(retention_days)
            .execute(&mut *tx)
            .await
            .map_err(|error| database_error(error, "insert GitHub tombstone event"))?;
        }
    }

    sqlx::query(
        r#"
        UPDATE kshift.github_sync_run
        SET state = 'complete', finished_at = $2
        WHERE id = $1
        "#,
    )
    .bind(run_id)
    .bind(now)
    .execute(&mut *tx)
    .await
    .map_err(|error| database_error(error, "complete GitHub sync run"))?;
    // A webhook or API request can arrive while this run is in flight. Preserve
    // requests observed after the run started instead of clearing them during
    // finalization; otherwise the new fact could wait for the next poll tick.
    let pending_reconcile = sqlx::query_scalar::<_, bool>(
        r#"
        UPDATE kshift.github_sync_state s
        SET backfill_complete = true,
            last_full_scan_at = CASE WHEN $3 = 'reconcile' OR $3 = 'backfill' THEN $2 ELSE last_full_scan_at END,
            last_success_at = $2,
            next_poll_at = CASE
                WHEN s.reconcile_requested
                 AND ($5::timestamptz IS NULL OR s.reconcile_requested_at > $5)
                THEN now()
                ELSE $2 + make_interval(secs => $4)
            END,
            lease_owner = NULL,
            lease_expires_at = NULL,
            consecutive_failures = 0,
            reconcile_requested = CASE
                WHEN s.reconcile_requested
                 AND ($5::timestamptz IS NULL OR s.reconcile_requested_at > $5)
                THEN true ELSE false
            END,
            reconcile_reason = CASE
                WHEN s.reconcile_requested
                 AND ($5::timestamptz IS NULL OR s.reconcile_requested_at > $5)
                THEN s.reconcile_reason ELSE NULL
            END,
            reconcile_requested_at = CASE
                WHEN s.reconcile_requested
                 AND ($5::timestamptz IS NULL OR s.reconcile_requested_at > $5)
                THEN s.reconcile_requested_at ELSE NULL
            END,
            error_class = NULL,
            error_summary = NULL,
            updated_at = $2
        WHERE s.binding_id = $1
        RETURNING s.reconcile_requested
        "#,
    )
    .bind(binding_id)
    .bind(now)
    .bind(mode)
    .bind(poll_interval_seconds)
    .bind(observed_reconcile_requested_at)
    .fetch_one(&mut *tx)
    .await
    .map_err(|error| database_error(error, "finalize GitHub sync state"))?;
    sqlx::query(
        "UPDATE kshift.github_project_binding SET freshness = CASE WHEN $3 THEN 'stale' ELSE 'fresh' END, last_success_at = $2, last_attempt_at = $2, last_error_class = NULL, last_error_summary = NULL, updated_at = $2 WHERE id = $1",
    )
    .bind(binding_id)
    .bind(now)
    .bind(pending_reconcile)
    .execute(&mut *tx)
    .await
    .map_err(|error| database_error(error, "finalize GitHub binding freshness"))?;

    tx.commit()
        .await
        .map_err(|error| database_error(error, "commit GitHub finalize"))?;
    Ok(())
}

/// Persist a sync failure and reschedule or disable the binding.
pub async fn record_sync_failure(
    pool: &PgPool,
    binding_id: Uuid,
    run_id: Option<Uuid>,
    class: GitHubSyncErrorClass,
    message: &str,
) -> Result<(), ApiError> {
    let now = Utc::now();
    let freshness = match class {
        GitHubSyncErrorClass::Unauthorized | GitHubSyncErrorClass::Forbidden => {
            GitHubFreshness::Unauthorized
        }
        GitHubSyncErrorClass::Transient | GitHubSyncErrorClass::RateLimited => {
            GitHubFreshness::Stale
        }
        _ => GitHubFreshness::Error,
    };
    let next_poll = now + Duration::seconds(backoff_seconds(class));
    let mut tx = pool
        .begin()
        .await
        .map_err(|error| database_error(error, "begin GitHub failure transaction"))?;
    lock_projection_state(&mut tx, binding_id, true).await?;
    if matches!(
        class,
        GitHubSyncErrorClass::Unauthorized | GitHubSyncErrorClass::Forbidden
    ) {
        let connection_id = sqlx::query_scalar::<_, Uuid>(
            "SELECT connection_id FROM kshift.github_project_binding WHERE id = $1",
        )
        .bind(binding_id)
        .fetch_one(&mut *tx)
        .await
        .map_err(|error| database_error(error, "load connection for authorization failure"))?;
        sqlx::query(
            "UPDATE kshift.github_connection SET state = 'unauthorized', updated_at = now() WHERE id = $1",
        )
        .bind(connection_id)
        .execute(&mut *tx)
        .await
        .map_err(|error| database_error(error, "mark GitHub connection unauthorized"))?;
    }
    sqlx::query(
        r#"
        UPDATE kshift.github_sync_state
        SET consecutive_failures = consecutive_failures + 1,
            error_class = $2,
            error_summary = $3,
            next_poll_at = $4,
            lease_owner = NULL,
            lease_expires_at = NULL,
            updated_at = $5
        WHERE binding_id = $1
        "#,
    )
    .bind(binding_id)
    .bind(class.as_str())
    .bind(truncate(message, 512))
    .bind(next_poll)
    .bind(now)
    .execute(&mut *tx)
    .await
    .map_err(|error| database_error(error, "record GitHub sync failure"))?;
    sqlx::query(
        "UPDATE kshift.github_project_binding SET freshness = $2, last_attempt_at = $3, last_error_class = $4, last_error_summary = $5, updated_at = $3 WHERE id = $1",
    )
    .bind(binding_id)
    .bind(freshness.as_str())
    .bind(now)
    .bind(class.as_str())
    .bind(truncate(message, 512))
    .execute(&mut *tx)
    .await
    .map_err(|error| database_error(error, "record GitHub binding failure"))?;
    if let Some(run_id) = run_id {
        sqlx::query(
            "UPDATE kshift.github_sync_run SET state = $2, finished_at = $3, error_class = $4, error_summary = $5 WHERE id = $1",
        )
        .bind(run_id)
        .bind(if matches!(class, GitHubSyncErrorClass::Unauthorized | GitHubSyncErrorClass::Forbidden) {
            "unauthorized"
        } else {
            "failed"
        })
        .bind(now)
        .bind(class.as_str())
        .bind(truncate(message, 512))
        .execute(&mut *tx)
        .await
        .map_err(|error| database_error(error, "record GitHub sync run failure"))?;
    }
    tx.commit()
        .await
        .map_err(|error| database_error(error, "commit GitHub failure transaction"))?;
    Ok(())
}

/// List bounded provider projections for one project.
pub async fn list_objects<'e>(
    pool: impl sqlx::PgExecutor<'e>,
    project_id: Uuid,
    binding_id: Option<Uuid>,
    kinds: &[GitHubObjectKind],
    include_tombstoned: bool,
    limit: i64,
    offset: i64,
) -> Result<Vec<ObjectRecord>, ApiError> {
    let kind_filter: Vec<String> = kinds.iter().map(|kind| kind.as_str().to_owned()).collect();
    let rows = sqlx::query_as::<_, ObjectDbRow>(
        r#"
        SELECT o.id, o.binding_id, o.kind, o.external_object_id,
               COALESCE(o.parent_external_object_id, (
                   SELECT min(parent.external_object_id)
                   FROM kshift.github_object_relation r
                   JOIN kshift.github_external_object parent ON parent.id = r.source_object_id
                   WHERE o.kind = 'issue' AND o.visibility = 'visible'
                     AND r.binding_id = o.binding_id AND r.target_object_id = o.id
                     AND r.authority = 'github_native' AND r.relation_kind = 'parent_of'
                     AND parent.kind = 'issue' AND parent.visibility = 'visible'
                   HAVING count(*) = 1
               )) AS parent_external_object_id, o.source_version, o.title,
               o.workflow_state, o.author_login, o.source_url,
               o.external_updated_at, o.last_synced_at, o.freshness,
               o.metadata, o.is_truncated, o.visibility, o.tombstoned_at
        FROM kshift.github_external_object o
        JOIN kshift.github_project_binding b ON b.id = o.binding_id
        WHERE b.project_id = $1
          AND ($2::uuid IS NULL OR o.binding_id = $2)
          AND (cardinality($3::text[]) = 0 OR o.kind = ANY($3))
          AND ($4 OR o.visibility = 'visible')
        ORDER BY o.external_updated_at DESC NULLS LAST, o.id
        LIMIT $5 OFFSET $6
        "#,
    )
    .bind(project_id)
    .bind(binding_id)
    .bind(&kind_filter)
    .bind(include_tombstoned)
    .bind(limit)
    .bind(offset)
    .fetch_all(pool)
    .await
    .map_err(|error| database_error(error, "list GitHub objects"))?;
    Ok(rows.into_iter().map(Into::into).collect())
}

/// Load one projection object visible through a project binding.
pub async fn load_object<'e>(
    pool: impl sqlx::PgExecutor<'e>,
    project_id: Uuid,
    object_id: Uuid,
) -> Result<ObjectRecord, ApiError> {
    sqlx::query_as::<_, ObjectDbRow>(
        r#"
        SELECT o.id, o.binding_id, o.kind, o.external_object_id,
               COALESCE(o.parent_external_object_id, (
                   SELECT min(parent.external_object_id)
                   FROM kshift.github_object_relation r
                   JOIN kshift.github_external_object parent ON parent.id = r.source_object_id
                   WHERE o.kind = 'issue' AND o.visibility = 'visible'
                     AND r.binding_id = o.binding_id AND r.target_object_id = o.id
                     AND r.authority = 'github_native' AND r.relation_kind = 'parent_of'
                     AND parent.kind = 'issue' AND parent.visibility = 'visible'
                   HAVING count(*) = 1
               )) AS parent_external_object_id, o.source_version, o.title,
               o.workflow_state, o.author_login, o.source_url,
               o.external_updated_at, o.last_synced_at, o.freshness,
               o.metadata, o.is_truncated, o.visibility, o.tombstoned_at
        FROM kshift.github_external_object o
        JOIN kshift.github_project_binding b ON b.id = o.binding_id
        WHERE b.project_id = $1 AND o.id = $2
        "#,
    )
    .bind(project_id)
    .bind(object_id)
    .fetch_optional(pool)
    .await
    .map_err(|error| database_error(error, "load GitHub object"))?
    .map(Into::into)
    .ok_or_else(|| ApiError::NotFound("GitHub object not found".to_owned()))
}

/// Load the stored raw source body.
pub async fn load_source_document(
    pool: &PgPool,
    object_id: Uuid,
) -> Result<Option<SourceDocumentRecord>, ApiError> {
    sqlx::query_as::<_, SourceDocumentDbRow>(
        "SELECT body_markdown, is_truncated, comments_are_truncated, comments_complete, fetched_at, comments_sync_id, comments_snapshot_version, comments_last_cursor, comments_page_size, comments_last_page_ids FROM kshift.github_source_document WHERE object_id = $1",
    )
    .bind(object_id)
    .fetch_optional(pool)
    .await
    .map_err(|error| database_error(error, "load GitHub source document"))
    .map(|row| {
        row.map(|row| SourceDocumentRecord {
            body_markdown: row.body_markdown,
            is_truncated: row.is_truncated,
            comments_are_truncated: row.comments_are_truncated,
            comments_complete: row.comments_complete,
            fetched_at: row.fetched_at,
            comments_sync_id: row.comments_sync_id,
            comments_snapshot_version: row.comments_snapshot_version,
            comments_last_cursor: row.comments_last_cursor,
            comments_page_size: row.comments_page_size,
            comments_last_page_ids: row.comments_last_page_ids,
        })
    })
}

/// Load one page of source comments in provider order.
pub async fn load_comments(
    pool: &PgPool,
    object_id: Uuid,
    limit: i64,
    offset: i64,
) -> Result<Vec<CommentRecord>, ApiError> {
    let rows = sqlx::query_as::<_, CommentDbRow>(
        r#"
        SELECT id, external_comment_id, parent_external_comment_id, author_login,
               body_markdown, is_truncated, source_created_at, source_updated_at,
               provider_position, source_url
        FROM kshift.github_source_comment
        WHERE object_id = $1 AND deleted_at IS NULL
        ORDER BY provider_position, external_comment_id
        LIMIT $2 OFFSET $3
        "#,
    )
    .bind(object_id)
    .bind(limit)
    .bind(offset)
    .fetch_all(pool)
    .await
    .map_err(|error| database_error(error, "load GitHub source comments"))?;
    Ok(rows.into_iter().map(Into::into).collect())
}

/// Load the active comment snapshot observed by one synchronization chain.
pub async fn load_comment_sync_snapshot(
    pool: &PgPool,
    object_id: Uuid,
    sync_id: Uuid,
) -> Result<Vec<CommentRecord>, ApiError> {
    let rows = sqlx::query_as::<_, CommentDbRow>(
        r#"
        SELECT id, external_comment_id, parent_external_comment_id, author_login,
               body_markdown, is_truncated, source_created_at, source_updated_at,
               provider_position, source_url
        FROM kshift.github_source_comment
        WHERE object_id=$1 AND comments_sync_id=$2 AND deleted_at IS NULL
        ORDER BY provider_position, external_comment_id
        "#,
    )
    .bind(object_id)
    .bind(sync_id)
    .fetch_all(pool)
    .await
    .map_err(|error| database_error(error, "load GitHub source comment sync snapshot"))?;
    Ok(rows.into_iter().map(Into::into).collect())
}

/// Read the generation used to reject a Source Reader response that raced with invalidation.
pub async fn source_document_generation(pool: &PgPool, object_id: Uuid) -> Result<u64, ApiError> {
    let generation = sqlx::query_scalar::<_, i64>(
        "SELECT source_document_generation FROM kshift.github_external_object WHERE id = $1",
    )
    .bind(object_id)
    .fetch_optional(pool)
    .await
    .map_err(|error| database_error(error, "load GitHub source document generation"))?
    .ok_or_else(|| ApiError::NotFound("GitHub object not found".to_owned()))?;
    to_u64(generation)
}

/// Allocate a monotonic observation token before a Source Reader fetch starts.
///
/// The generation also rejects responses invalidated by a webhook. Advancing it
/// when a read starts makes two concurrent fetches distinguishable even when no
/// webhook arrives between them, so a later observation cannot be overwritten by
/// an older in-flight response.
pub async fn begin_source_document_read(pool: &PgPool, object_id: Uuid) -> Result<u64, ApiError> {
    let generation = sqlx::query_scalar::<_, i64>(
        r#"
        UPDATE kshift.github_external_object
        SET source_document_generation = source_document_generation + 1,
            updated_at = now()
        WHERE id = $1
        RETURNING source_document_generation
        "#,
    )
    .bind(object_id)
    .fetch_optional(pool)
    .await
    .map_err(|error| database_error(error, "begin GitHub source document read"))?
    .ok_or_else(|| ApiError::NotFound("GitHub object not found".to_owned()))?;
    to_u64(generation)
}

/// Replace a Source Reader page with freshly fetched provider data.
#[allow(clippy::too_many_arguments)]
pub async fn store_source_document(
    pool: &PgPool,
    project_id: Uuid,
    object: &ObjectRecord,
    body_markdown: &str,
    body_is_truncated: bool,
    comments_are_truncated: bool,
    comments_final: bool,
    comment_sync_id: Uuid,
    source_version: &str,
    comment_page_size: u32,
    provider_comment_count: Option<u64>,
    incoming_cursor: Option<&str>,
    next_cursor: Option<&str>,
    page_comment_ids: &[String],
    expected_source_generation: u64,
    comments: &[super::model::GitHubSourceCommentData],
    retention_days: i32,
) -> Result<bool, ApiError> {
    let mut seen_comment_ids = HashSet::new();
    if comments
        .iter()
        .any(|comment| !seen_comment_ids.insert(comment.external_comment_id.as_str()))
    {
        return Err(ApiError::FailedPrecondition(
            "GitHub source page contains duplicate comment identities".to_owned(),
        ));
    }

    let mut tx = pool
        .begin()
        .await
        .map_err(|error| database_error(error, "begin source document transaction"))?;
    lock_projection_state(&mut tx, object.binding_id, true).await?;
    lock_binding_for_projection_update(&mut tx, object.binding_id).await?;
    let now = Utc::now();
    let authorized = sqlx::query_scalar::<_, bool>(
        r#"
        SELECT EXISTS(
            SELECT 1
            FROM kshift.github_external_object o
            JOIN kshift.github_project_binding b ON b.id = o.binding_id
            WHERE o.id = $1 AND b.project_id = $2
        )
        "#,
    )
    .bind(object.id)
    .bind(project_id)
    .fetch_one(&mut *tx)
    .await
    .map_err(|error| database_error(error, "authorize source document storage"))?;
    if !authorized {
        return Err(ApiError::PermissionDenied);
    }
    let source_fresh = sqlx::query(
        "UPDATE kshift.github_external_object SET source_document_dirty = false, freshness = 'fresh', updated_at = $2 WHERE id = $1 AND source_document_generation = $3 AND source_conflict_pending = false",
    )
    .bind(object.id)
    .bind(now)
    .bind(to_i64(expected_source_generation)?)
    .execute(&mut *tx)
    .await
    .map_err(|error| database_error(error, "clear GitHub source document invalidation"))?
    .rows_affected()
        == 1;
    if !source_fresh {
        tx.rollback()
            .await
            .map_err(|error| database_error(error, "discard stale source document transaction"))?;
        return Ok(false);
    }

    let body_sha256 = Sha256::digest(body_markdown.as_bytes()).to_vec();
    let existing_document = sqlx::query_as::<_, StoredSourceDocumentState>(
        r#"
        SELECT body_sha256, is_truncated, comments_are_truncated, comments_complete,
               comments_sync_id, comments_snapshot_version, comments_next_cursor,
               comments_last_cursor, comments_pages_fetched, comments_page_size
        FROM kshift.github_source_document
        WHERE object_id = $1
        "#,
    )
    .bind(object.id)
    .fetch_optional(&mut *tx)
    .await
    .map_err(|error| database_error(error, "load GitHub source document state"))?;
    let existing_comments = sqlx::query_as::<_, StoredSourceCommentState>(
        r#"
        SELECT external_comment_id, parent_external_comment_id, author_login,
               body_markdown, is_truncated, source_created_at, source_updated_at,
               provider_position, source_url, deleted_at
        FROM kshift.github_source_comment
        WHERE binding_id = $1 AND object_id = $2
        "#,
    )
    .bind(object.binding_id)
    .bind(object.id)
    .fetch_all(&mut *tx)
    .await
    .map_err(|error| database_error(error, "load GitHub source comment state"))?;
    let existing_by_id = existing_comments
        .iter()
        .map(|comment| (comment.external_comment_id.as_str(), comment))
        .collect::<HashMap<_, _>>();

    let page_is_retry = incoming_cursor.is_some_and(|cursor| {
        existing_document.as_ref().is_some_and(|document| {
            document.comments_sync_id == Some(comment_sync_id)
                && document.comments_snapshot_version.as_deref() == Some(source_version)
                && document.comments_page_size
                    == i32::try_from(comment_page_size).unwrap_or(i32::MAX)
                && (document.comments_next_cursor.as_deref() == Some(cursor)
                    || document.comments_last_cursor.as_deref() == Some(cursor))
        })
    });
    if incoming_cursor.is_some() && !page_is_retry {
        return Err(ApiError::FailedPrecondition(
            "GitHub comment page token is no longer contiguous".to_owned(),
        ));
    }
    let comments_complete = comments_final && !comments_are_truncated;
    let comments_pages_fetched = if incoming_cursor.is_none() {
        1
    } else if page_is_retry {
        existing_document
            .as_ref()
            .map_or(1, |document| document.comments_pages_fetched)
    } else {
        existing_document.as_ref().map_or(1, |document| {
            document.comments_pages_fetched.saturating_add(1)
        })
    };
    let stored_next_cursor = (!comments_complete)
        .then_some(next_cursor)
        .flatten()
        .map(str::to_owned);
    let mut changed = existing_document.as_ref().is_none_or(|document| {
        document.body_sha256 != body_sha256
            || document.is_truncated != body_is_truncated
            || document.comments_are_truncated != comments_are_truncated
            || document.comments_complete != comments_complete
    });
    let mut stored_comment_ids = HashSet::new();
    for comment in comments {
        stored_comment_ids.insert(comment.external_comment_id.as_str());
        let source_created_at = normalize_provider_timestamp(comment.source_created_at);
        let source_updated_at = normalize_provider_timestamp(comment.source_updated_at);
        changed |= existing_by_id
            .get(comment.external_comment_id.as_str())
            .is_none_or(|stored| {
                stored.deleted_at.is_some()
                    || stored.parent_external_comment_id != comment.parent_external_comment_id
                    || stored.author_login != comment.author_login
                    || stored.body_markdown != comment.body_markdown
                    || stored.is_truncated != comment.is_truncated
                    || stored.source_created_at != source_created_at
                    || stored.source_updated_at != source_updated_at
                    || stored.provider_position != comment.provider_position
                    || stored.source_url != comment.source_url
            });
    }
    if comments_complete {
        changed |= existing_comments.iter().any(|comment| {
            comment.deleted_at.is_none()
                && !stored_comment_ids.contains(comment.external_comment_id.as_str())
        });
    }

    sqlx::query(
        r#"
        INSERT INTO kshift.github_source_document (
            object_id, body_markdown, body_sha256, is_truncated, fetched_at,
            comments_are_truncated, comments_complete, comments_sync_id,
            comments_snapshot_version, comments_next_cursor, comments_last_cursor,
            comments_pages_fetched, comments_page_size, comments_provider_count,
            comments_last_page_ids
        )
        VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15)
        ON CONFLICT (object_id) DO UPDATE SET
            body_markdown = EXCLUDED.body_markdown,
            body_sha256 = EXCLUDED.body_sha256,
            is_truncated = EXCLUDED.is_truncated,
            fetched_at = EXCLUDED.fetched_at,
            comments_are_truncated = EXCLUDED.comments_are_truncated,
            comments_complete = EXCLUDED.comments_complete,
            comments_sync_id = EXCLUDED.comments_sync_id,
            comments_snapshot_version = EXCLUDED.comments_snapshot_version,
            comments_next_cursor = EXCLUDED.comments_next_cursor,
            comments_last_cursor = EXCLUDED.comments_last_cursor,
            comments_pages_fetched = EXCLUDED.comments_pages_fetched,
            comments_page_size = EXCLUDED.comments_page_size,
            comments_provider_count = EXCLUDED.comments_provider_count,
            comments_last_page_ids = EXCLUDED.comments_last_page_ids
        "#,
    )
    .bind(object.id)
    .bind(body_markdown)
    .bind(body_sha256)
    .bind(body_is_truncated)
    .bind(now)
    .bind(comments_are_truncated)
    .bind(comments_complete)
    .bind(comment_sync_id)
    .bind(source_version)
    .bind(&stored_next_cursor)
    .bind(incoming_cursor)
    .bind(comments_pages_fetched)
    .bind(i32::try_from(comment_page_size).unwrap_or(i32::MAX))
    .bind(provider_comment_count.and_then(|count| i64::try_from(count).ok()))
    .bind(page_comment_ids)
    .execute(&mut *tx)
    .await
    .map_err(|error| command_database_error(error, "store GitHub source document"))?;

    for comment in comments {
        let source_created_at = normalize_provider_timestamp(comment.source_created_at);
        let source_updated_at = normalize_provider_timestamp(comment.source_updated_at);
        sqlx::query(
            r#"
            INSERT INTO kshift.github_source_comment (
                id, binding_id, object_id, external_comment_id, parent_external_comment_id,
                author_login, body_markdown, body_sha256, is_truncated,
                source_created_at, source_updated_at, provider_position, source_url,
                fetched_at, deleted_at, comments_sync_id
            )
            VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,NULL,$15)
            ON CONFLICT (binding_id, object_id, external_comment_id) DO UPDATE SET
                parent_external_comment_id = EXCLUDED.parent_external_comment_id,
                author_login = EXCLUDED.author_login,
                body_markdown = EXCLUDED.body_markdown,
                body_sha256 = EXCLUDED.body_sha256,
                is_truncated = EXCLUDED.is_truncated,
                source_created_at = EXCLUDED.source_created_at,
                source_updated_at = EXCLUDED.source_updated_at,
                provider_position = EXCLUDED.provider_position,
                source_url = EXCLUDED.source_url,
                fetched_at = EXCLUDED.fetched_at,
                deleted_at = NULL,
                comments_sync_id = EXCLUDED.comments_sync_id
            "#,
        )
        .bind(uuid::Uuid::new_v5(
            &object.id,
            comment.external_comment_id.as_bytes(),
        ))
        .bind(object.binding_id)
        .bind(object.id)
        .bind(&comment.external_comment_id)
        .bind(&comment.parent_external_comment_id)
        .bind(&comment.author_login)
        .bind(&comment.body_markdown)
        .bind(Sha256::digest(comment.body_markdown.as_bytes()).to_vec())
        .bind(comment.is_truncated)
        .bind(source_created_at)
        .bind(source_updated_at)
        .bind(comment.provider_position)
        .bind(&comment.source_url)
        .bind(now)
        .bind(comment_sync_id)
        .execute(&mut *tx)
        .await
        .map_err(|error| command_database_error(error, "store GitHub source comment"))?;
    }

    if comments_complete {
        let retired = sqlx::query(
            r#"
            UPDATE kshift.github_source_comment
            SET deleted_at = $3, fetched_at = $3
            WHERE binding_id = $1 AND object_id = $2
              AND deleted_at IS NULL
              AND comments_sync_id IS DISTINCT FROM $4
            "#,
        )
        .bind(object.binding_id)
        .bind(object.id)
        .bind(now)
        .bind(comment_sync_id)
        .execute(&mut *tx)
        .await
        .map_err(|error| command_database_error(error, "retire missing GitHub source comments"))?
        .rows_affected();
        changed |= retired > 0;
    }

    if changed {
        // A committed content change also advances the observation generation.
        // Direct callers that do not allocate a read token still get the same
        // ordering guarantee, while exact idempotent retries leave it unchanged.
        sqlx::query(
            "UPDATE kshift.github_external_object SET source_document_generation = source_document_generation + 1, updated_at = $2 WHERE id = $1",
        )
        .bind(object.id)
        .bind(now)
        .execute(&mut *tx)
        .await
        .map_err(|error| command_database_error(error, "advance Source Reader observation generation"))?;
        let revision = sqlx::query_scalar::<_, i64>(
            "UPDATE kshift.github_project_binding SET projection_revision = projection_revision + 1, updated_at = $2 WHERE id = $1 RETURNING projection_revision",
        )
        .bind(object.binding_id)
        .bind(now)
        .fetch_one(&mut *tx)
        .await
        .map_err(|error| command_database_error(error, "advance Source Reader revision"))?;
        let event = v1::GitHubProjectionEvent {
            binding_id: object.binding_id.to_string(),
            revision: to_u64(revision)?,
            changes: vec![v1::GitHubProjectionChange {
                change: Some(v1::git_hub_projection_change::Change::ObjectId(
                    object.id.to_string(),
                )),
            }],
            occurred_at: Some(prost_types::Timestamp {
                seconds: now.timestamp(),
                nanos: now.timestamp_subsec_nanos() as i32,
            }),
        };
        sqlx::query(
            r#"
            INSERT INTO kshift.github_projection_event (
                binding_id, revision, event_kind, payload, created_at, expires_at
            )
            VALUES ($1,$2,'source_document_refreshed',$3,$4,$4 + make_interval(days => $5))
            "#,
        )
        .bind(object.binding_id)
        .bind(revision)
        .bind(event.encode_to_vec())
        .bind(now)
        .bind(retention_days)
        .execute(&mut *tx)
        .await
        .map_err(|error| command_database_error(error, "insert Source Reader event"))?;
    }
    tx.commit()
        .await
        .map_err(|error| database_error(error, "commit source document transaction"))?;
    Ok(source_fresh)
}

fn normalize_provider_timestamp(value: Option<DateTime<Utc>>) -> Option<DateTime<Utc>> {
    value.map(|timestamp| {
        timestamp - Duration::nanoseconds(i64::from(timestamp.timestamp_subsec_nanos() % 1_000))
    })
}

/// Mark an on-demand source read as stale without discarding cached facts.
pub async fn mark_source_document_stale(
    pool: &PgPool,
    object_id: Uuid,
    expected_source_generation: u64,
) -> Result<bool, ApiError> {
    let updated = sqlx::query(
        r#"
        UPDATE kshift.github_external_object
        SET source_document_dirty = true, freshness = 'stale', updated_at = now()
        WHERE id = $1
          AND source_document_generation = $2
          AND source_conflict_pending = false
        "#,
    )
    .bind(object_id)
    .bind(to_i64(expected_source_generation)?)
    .execute(pool)
    .await
    .map_err(|error| database_error(error, "mark GitHub source document stale"))?
    .rows_affected()
        == 1;
    Ok(updated)
}

/// Queue or reuse a full reconciliation request.
pub async fn queue_reconcile(pool: &PgPool, binding_id: Uuid) -> Result<u64, ApiError> {
    let mut tx = pool
        .begin()
        .await
        .map_err(|error| database_error(error, "begin reconcile queue transaction"))?;
    let state = sqlx::query_as::<_, (i64, Option<Uuid>, Option<DateTime<Utc>>)>(
        "SELECT scan_generation, lease_owner, lease_expires_at FROM kshift.github_sync_state WHERE binding_id = $1 FOR UPDATE",
    )
    .bind(binding_id)
    .fetch_optional(&mut *tx)
    .await
    .map_err(|error| database_error(error, "load reconcile state"))?
    .ok_or_else(|| ApiError::NotFound("GitHub sync state not found".to_owned()))?;
    let generation = to_u64(state.0)?;
    sqlx::query(
        "UPDATE kshift.github_sync_state SET next_poll_at = now(), reconcile_requested = true, reconcile_reason = 'api_reconcile', reconcile_requested_at = now(), updated_at = now() WHERE binding_id = $1",
    )
    .bind(binding_id)
    .execute(&mut *tx)
    .await
    .map_err(|error| database_error(error, "queue GitHub reconcile"))?;
    tx.commit()
        .await
        .map_err(|error| database_error(error, "commit reconcile queue transaction"))?;
    Ok(generation)
}

/// Load recent projection events after a binding-local revision.
pub async fn load_projection_events(
    pool: &PgPool,
    binding_id: Uuid,
    since_revision: u64,
    limit: i64,
) -> Result<Vec<(u64, DateTime<Utc>, Vec<u8>)>, ApiError> {
    let rows = sqlx::query_as::<_, ProjectionEventDbRow>(
        "SELECT revision, created_at, payload FROM kshift.github_projection_event WHERE binding_id = $1 AND revision > $2 ORDER BY revision LIMIT $3",
    )
    .bind(binding_id)
    .bind(to_i64(since_revision)?)
    .bind(limit)
    .fetch_all(pool)
    .await
    .map_err(|error| database_error(error, "load GitHub projection events"))?;
    rows.into_iter()
        .map(|row| Ok((to_u64(row.revision)?, row.created_at, row.payload)))
        .collect()
}

/// Return the current projection revision for a binding.
pub async fn projection_revision(pool: &PgPool, binding_id: Uuid) -> Result<u64, ApiError> {
    let value = sqlx::query_scalar::<_, i64>(
        "SELECT projection_revision FROM kshift.github_project_binding WHERE id = $1",
    )
    .bind(binding_id)
    .fetch_optional(pool)
    .await
    .map_err(|error| database_error(error, "load GitHub projection revision"))?
    .ok_or_else(|| ApiError::NotFound("GitHub binding not found".to_owned()))?;
    to_u64(value)
}

/// Load the latest rate-limit observation for a connection.
pub async fn load_rate_limit(
    pool: &PgPool,
    connection_id: Uuid,
) -> Result<Option<(Option<i32>, Option<DateTime<Utc>>, Option<u32>)>, ApiError> {
    let host =
        sqlx::query_scalar::<_, String>("SELECT host FROM kshift.github_connection WHERE id = $1")
            .bind(connection_id)
            .fetch_optional(pool)
            .await
            .map_err(|error| database_error(error, "load connection host"))?
            .ok_or_else(|| ApiError::NotFound("GitHub connection not found".to_owned()))?;
    let row = sqlx::query_as::<_, RateLimitDbRow>(
        "SELECT remaining, reset_at, retry_after_seconds FROM kshift.github_rate_limit WHERE host = $1 ORDER BY updated_at DESC LIMIT 1",
    )
    .bind(host)
    .fetch_optional(pool)
    .await
    .map_err(|error| database_error(error, "load GitHub rate limit"))?;
    Ok(row.map(|row| {
        (
            row.remaining,
            row.reset_at,
            row.retry_after_seconds
                .and_then(|value| u32::try_from(value).ok()),
        )
    }))
}

/// Update a rate-limit budget after a provider response.
#[allow(clippy::too_many_arguments)]
pub async fn record_rate_limit(
    pool: &PgPool,
    host: &str,
    credential_kind: &str,
    credential_identity: &str,
    resource: &str,
    remaining: Option<i32>,
    reset_at: Option<DateTime<Utc>>,
    retry_after_seconds: Option<u32>,
) -> Result<(), ApiError> {
    sqlx::query(
        r#"
        INSERT INTO kshift.github_rate_limit (
            host, credential_kind, credential_identity, resource,
            remaining, reset_at, retry_after_seconds, updated_at
        )
        VALUES ($1,$2,$3,$4,$5,$6,$7,now())
        ON CONFLICT (host, credential_kind, credential_identity, resource) DO UPDATE SET
            remaining = EXCLUDED.remaining,
            reset_at = EXCLUDED.reset_at,
            retry_after_seconds = EXCLUDED.retry_after_seconds,
            updated_at = EXCLUDED.updated_at
        "#,
    )
    .bind(host)
    .bind(credential_kind)
    .bind(credential_identity)
    .bind(resource)
    .bind(remaining)
    .bind(reset_at)
    .bind(retry_after_seconds.and_then(|value| i32::try_from(value).ok()))
    .execute(pool)
    .await
    .map_err(|error| database_error(error, "record GitHub rate limit"))?;
    Ok(())
}

/// Return a required wait when the shared credential budget is exhausted.
pub async fn rate_limit_wait(
    pool: &PgPool,
    host: &str,
    credential_identity: &str,
) -> Result<Option<chrono::Duration>, ApiError> {
    let row = sqlx::query_as::<_, RateLimitDbRow>(
        r#"
        SELECT remaining, reset_at, retry_after_seconds
        FROM kshift.github_rate_limit
        WHERE host = $1 AND credential_kind = 'installation' AND credential_identity = $2
          AND resource = 'core'
        "#,
    )
    .bind(host)
    .bind(credential_identity)
    .fetch_optional(pool)
    .await
    .map_err(|error| database_error(error, "load GitHub rate-limit wait"))?;
    let Some(row) = row else {
        return Ok(None);
    };
    let now = Utc::now();
    if let Some(seconds) = row.retry_after_seconds {
        let wait = chrono::Duration::seconds(i64::from(seconds));
        if wait > chrono::Duration::zero() {
            return Ok(Some(wait));
        }
    }
    if row.remaining.unwrap_or(1) <= 0 {
        if let Some(reset_at) = row.reset_at {
            if reset_at > now {
                return Ok(Some(reset_at - now));
            }
        }
    }
    Ok(None)
}

/// Record a webhook delivery hint without persisting its raw body.
pub async fn record_delivery_hint(
    pool: &PgPool,
    connection_id: Uuid,
    delivery_id: &str,
    event_name: &str,
    object_kind: Option<&str>,
    object_external_id: Option<&str>,
    payload_sha256: [u8; 32],
) -> Result<bool, ApiError> {
    let inserted = sqlx::query(
        r#"
        INSERT INTO kshift.github_delivery (
            connection_id, delivery_id, event_name, object_kind, object_external_id,
            payload_sha256, state, received_at, provider_event_key
        )
        VALUES ($1,$2,$3,$4,$5,$6,'received',now(),$7)
        ON CONFLICT (connection_id, delivery_id) DO NOTHING
        "#,
    )
    .bind(connection_id)
    .bind(delivery_id)
    .bind(event_name)
    .bind(object_kind)
    .bind(object_external_id)
    .bind(payload_sha256.to_vec())
    .bind(format!("delivery:{delivery_id}"))
    .execute(pool)
    .await
    .map_err(|error| database_error(error, "record GitHub delivery hint"))?
    .rows_affected()
        > 0;
    if !inserted {
        sqlx::query(
            "UPDATE kshift.github_delivery SET state = 'duplicate' WHERE connection_id = $1 AND delivery_id = $2",
        )
        .bind(connection_id)
        .bind(delivery_id)
        .execute(pool)
        .await
        .map_err(|error| database_error(error, "mark duplicate GitHub delivery"))?;
    }
    Ok(inserted)
}

/// Load a connection by ID.
pub async fn load_connection<'e>(
    pool: impl sqlx::PgExecutor<'e>,
    connection_id: Uuid,
) -> Result<ConnectionRecord, ApiError> {
    sqlx::query_as::<_, ConnectionDbRow>(
        "SELECT id, host, web_base, rest_base, graphql_url, provider_version, capability_profile, app_id, client_id, installation_id, app_private_key_ref, client_secret_ref, webhook_secret_ref, state FROM kshift.github_connection WHERE id = $1",
    )
    .bind(connection_id)
    .fetch_optional(pool)
    .await
    .map_err(|error| database_error(error, "load GitHub connection"))?
    .map(Into::into)
    .ok_or_else(|| ApiError::NotFound("GitHub connection not found".to_owned()))
}

/// Resolve a GitHub access token secret reference.
pub async fn resolve_secret(
    resolver: &dyn super::secret::SecretResolver,
    secret_ref: &str,
) -> Result<SecretValue, ApiError> {
    resolver.resolve(secret_ref).await.map_err(|error| {
        tracing::warn!(error = %error, secret_ref, "failed to resolve GitHub secret reference");
        ApiError::FailedPrecondition("GitHub secret reference is unavailable".to_owned())
    })
}

async fn upsert_import_repository_tx(
    tx: &mut Transaction<'_, Postgres>,
    connection_id: Uuid,
    repository: &GitHubRepositoryPageData,
) -> Result<RepositoryDbRow, ApiError> {
    let digest =
        Sha256::digest(serde_json::to_vec(&repository.metadata).map_err(|_| ApiError::Internal)?)
            .to_vec();
    let now = Utc::now();
    sqlx::query_as::<_, RepositoryDbRow>(
        r#"
        INSERT INTO kshift.github_repository (
            id, connection_id, repository_id, full_name, visibility, default_branch,
            archived, allowlisted, source_url, external_updated_at, last_synced_at,
            metadata_sha256, created_at, updated_at
        )
        VALUES ($1,$2,$3,$4,$5,$6,$7,true,$8,$9,$10,$11,$12,$12)
        ON CONFLICT (connection_id, repository_id) DO UPDATE SET
            full_name = EXCLUDED.full_name,
            visibility = EXCLUDED.visibility,
            default_branch = EXCLUDED.default_branch,
            archived = EXCLUDED.archived,
            allowlisted = true,
            source_url = EXCLUDED.source_url,
            external_updated_at = EXCLUDED.external_updated_at,
            last_synced_at = EXCLUDED.last_synced_at,
            metadata_sha256 = EXCLUDED.metadata_sha256,
            updated_at = EXCLUDED.updated_at
        RETURNING id, connection_id, repository_id, full_name, visibility, default_branch,
                  archived, allowlisted, source_url, external_updated_at, last_synced_at
        "#,
    )
    .bind(Uuid::new_v4())
    .bind(connection_id)
    .bind(repository.repository_id)
    .bind(&repository.full_name)
    .bind(&repository.visibility)
    .bind(&repository.default_branch)
    .bind(repository.archived)
    .bind(&repository.source_url)
    .bind(repository.external_updated_at)
    .bind(now)
    .bind(digest)
    .bind(now)
    .fetch_one(&mut **tx)
    .await
    .map_err(|error| command_database_error(error, "upsert imported GitHub repository"))
}

async fn load_project_tx(
    tx: &mut Transaction<'_, Postgres>,
    project_id: Uuid,
) -> Result<domain::Project, ApiError> {
    let row = sqlx::query_as::<_, (Uuid, String, String, i64, DateTime<Utc>, DateTime<Utc>)>(
        "SELECT id, name, time_zone, current_revision, created_at, updated_at FROM kshift.project WHERE id = $1",
    )
    .bind(project_id)
    .fetch_optional(&mut **tx)
    .await
    .map_err(|error| database_error(error, "load imported project"))?
    .ok_or_else(|| ApiError::NotFound("project not found".to_owned()))?;
    Ok(domain::Project {
        id: row.0,
        name: row.1,
        time_zone: row.2,
        current_revision: to_u64(row.3)?,
        created_at: row.4,
        updated_at: row.5,
    })
}

/// Read stream checkpoints and the latest sync run for progress display.
pub async fn load_sync_progress(
    pool: &PgPool,
    binding_id: Uuid,
) -> Result<SyncProgressRecord, ApiError> {
    let state = sqlx::query_as::<_, (bool, i64)>(
        "SELECT backfill_complete, scan_generation FROM kshift.github_sync_state WHERE binding_id = $1",
    )
    .bind(binding_id)
    .fetch_optional(pool)
    .await
    .map_err(|error| database_error(error, "load GitHub sync progress"))?
    .ok_or_else(|| ApiError::NotFound("GitHub sync state not found".to_owned()))?;
    let completed = sqlx::query_scalar::<_, i64>(
        "SELECT count(*) FROM kshift.github_sync_cursor WHERE binding_id = $1 AND scan_generation = $2 AND stream_completed = true",
    )
    .bind(binding_id)
    .bind(state.1)
    .fetch_one(pool)
    .await
    .map_err(|error| database_error(error, "count completed GitHub streams"))?;
    let latest = sqlx::query_as::<_, (String, i32, i32, i32, DateTime<Utc>)>(
        r#"
        SELECT state, pages_seen, objects_seen, objects_changed, started_at
        FROM kshift.github_sync_run
        WHERE binding_id = $1
        ORDER BY started_at DESC
        LIMIT 1
        "#,
    )
    .bind(binding_id)
    .fetch_optional(pool)
    .await
    .map_err(|error| database_error(error, "load latest GitHub sync run"))?;
    let total_streams = 5_u32;
    let completed_streams = u32::try_from(completed.max(0))
        .unwrap_or(total_streams)
        .min(total_streams);
    Ok(SyncProgressRecord {
        backfill_complete: state.0,
        completed_streams,
        total_streams,
        pending_streams: total_streams.saturating_sub(completed_streams),
        run_state: latest.as_ref().map(|row| row.0.clone()),
        pages_seen: latest.as_ref().map(|row| row.1.max(0) as u32).unwrap_or(0),
        objects_seen: latest
            .as_ref()
            .map(|row| u64::try_from(row.2.max(0)).unwrap_or_default())
            .unwrap_or(0),
        objects_changed: latest
            .as_ref()
            .map(|row| u64::try_from(row.3.max(0)).unwrap_or_default())
            .unwrap_or(0),
        run_started_at: latest.map(|row| row.4),
    })
}

async fn load_binding_tx(
    tx: &mut Transaction<'_, Postgres>,
    project_id: Uuid,
    binding_id: Uuid,
) -> Result<BindingDbRow, ApiError> {
    sqlx::query_as::<_, BindingDbRow>(
        r#"
        SELECT b.id, b.project_id, b.connection_id, b.repository_uuid,
               r.repository_id, r.full_name, r.visibility, r.default_branch, r.archived,
               b.state, b.freshness, b.projection_revision, b.version,
               s.last_success_at, s.last_attempt_at, s.next_poll_at,
               s.error_class, s.error_summary, r.source_url
        FROM kshift.github_project_binding b
        JOIN kshift.github_repository r ON r.id = b.repository_uuid
        JOIN kshift.github_sync_state s ON s.binding_id = b.id
        WHERE b.project_id = $1 AND b.id = $2
        "#,
    )
    .bind(project_id)
    .bind(binding_id)
    .fetch_one(&mut **tx)
    .await
    .map_err(|error| database_error(error, "load created GitHub binding"))
}

async fn insert_audit_tx(
    tx: &mut Transaction<'_, Postgres>,
    actor_id: Uuid,
    project_id: Uuid,
    command_name: &str,
    entity_id: Uuid,
    after_data: serde_json::Value,
) -> Result<(), ApiError> {
    sqlx::query(
        r#"
        INSERT INTO kshift.audit_log (
            id, project_id, actor_id, client_id, command_id, command_name,
            entity_type, entity_id, before_data, after_data, occurred_at
        )
        VALUES ($1,$2,$3,$4,$5,$6,'github_integration',$7,NULL,$8,now())
        "#,
    )
    .bind(Uuid::new_v4())
    .bind(project_id)
    .bind(actor_id)
    .bind(Uuid::new_v4())
    .bind(Uuid::new_v4())
    .bind(command_name)
    .bind(entity_id)
    .bind(after_data)
    .execute(&mut **tx)
    .await
    .map_err(|error| database_error(error, "insert GitHub audit"))?;
    Ok(())
}

fn object_id_string(value: Uuid) -> String {
    value.to_string()
}

fn parse_project_role(value: &str) -> Result<ProjectRole, ApiError> {
    match value {
        "viewer" => Ok(ProjectRole::Viewer),
        "editor" => Ok(ProjectRole::Editor),
        "admin" => Ok(ProjectRole::Admin),
        _ => Err(ApiError::Internal),
    }
}

fn parse_effective_access(value: &str) -> GitHubEffectiveAccess {
    match value {
        "admin" => GitHubEffectiveAccess::Admin,
        "write" => GitHubEffectiveAccess::Write,
        "read" => GitHubEffectiveAccess::Read,
        _ => GitHubEffectiveAccess::None,
    }
}

fn truncate(value: &str, max: usize) -> String {
    value.chars().take(max).collect()
}

fn backoff_seconds(class: GitHubSyncErrorClass) -> i64 {
    match class {
        GitHubSyncErrorClass::RateLimited => 300,
        GitHubSyncErrorClass::Transient => 60,
        GitHubSyncErrorClass::InvalidResponse | GitHubSyncErrorClass::Unknown => 60,
        GitHubSyncErrorClass::Unauthorized
        | GitHubSyncErrorClass::Forbidden
        | GitHubSyncErrorClass::NotFound => 3600,
    }
}

fn to_i64(value: u64) -> Result<i64, ApiError> {
    i64::try_from(value).map_err(|_| ApiError::Internal)
}

fn to_u64(value: i64) -> Result<u64, ApiError> {
    u64::try_from(value).map_err(|_| ApiError::Internal)
}

fn database_error(error: sqlx::Error, operation: &'static str) -> ApiError {
    tracing::error!(error = %error, operation, "GitHub database operation failed");
    ApiError::Internal
}

fn command_database_error(error: sqlx::Error, operation: &'static str) -> ApiError {
    if let sqlx::Error::Database(database) = &error {
        if database.is_unique_violation() {
            return ApiError::AlreadyExists("GitHub integration entity already exists".to_owned());
        }
        if database.is_foreign_key_violation() {
            return ApiError::InvalidArgument(
                "GitHub integration reference does not exist".to_owned(),
            );
        }
    }
    database_error(error, operation)
}

#[derive(sqlx::FromRow)]
struct ConnectionDbRow {
    id: Uuid,
    host: String,
    web_base: String,
    rest_base: String,
    graphql_url: String,
    provider_version: String,
    capability_profile: String,
    app_id: i64,
    client_id: String,
    installation_id: i64,
    app_private_key_ref: String,
    client_secret_ref: String,
    webhook_secret_ref: Option<String>,
    state: String,
}

impl From<ConnectionDbRow> for ConnectionRecord {
    fn from(row: ConnectionDbRow) -> Self {
        Self {
            id: row.id,
            host: row.host,
            web_base: row.web_base,
            rest_base: row.rest_base,
            graphql_url: row.graphql_url,
            provider_version: row.provider_version,
            capability_profile: row.capability_profile,
            app_id: row.app_id,
            client_id: row.client_id,
            installation_id: row.installation_id,
            app_private_key_ref: row.app_private_key_ref,
            client_secret_ref: row.client_secret_ref,
            webhook_secret_ref: row.webhook_secret_ref,
            state: row.state,
        }
    }
}

#[derive(sqlx::FromRow)]
struct RepositoryDbRow {
    id: Uuid,
    connection_id: Uuid,
    repository_id: i64,
    full_name: String,
    visibility: String,
    default_branch: String,
    archived: bool,
    allowlisted: bool,
    source_url: String,
    external_updated_at: Option<DateTime<Utc>>,
    last_synced_at: Option<DateTime<Utc>>,
}

impl From<RepositoryDbRow> for RepositoryRecord {
    fn from(row: RepositoryDbRow) -> Self {
        Self {
            id: row.id,
            connection_id: row.connection_id,
            repository_id: row.repository_id,
            full_name: row.full_name,
            visibility: row.visibility,
            default_branch: row.default_branch,
            archived: row.archived,
            allowlisted: row.allowlisted,
            source_url: row.source_url,
            external_updated_at: row.external_updated_at,
            last_synced_at: row.last_synced_at,
        }
    }
}

#[derive(sqlx::FromRow)]
struct BindingDbRow {
    id: Uuid,
    project_id: Uuid,
    connection_id: Uuid,
    repository_uuid: Uuid,
    repository_id: i64,
    full_name: String,
    visibility: String,
    default_branch: String,
    archived: bool,
    state: String,
    freshness: String,
    projection_revision: i64,
    version: i64,
    last_success_at: Option<DateTime<Utc>>,
    last_attempt_at: Option<DateTime<Utc>>,
    next_poll_at: Option<DateTime<Utc>>,
    error_class: Option<String>,
    error_summary: Option<String>,
    source_url: String,
}

impl From<BindingDbRow> for BindingRecord {
    fn from(row: BindingDbRow) -> Self {
        Self {
            id: row.id,
            project_id: row.project_id,
            connection_id: row.connection_id,
            repository_uuid: row.repository_uuid,
            repository_id: row.repository_id,
            full_name: row.full_name,
            visibility: row.visibility,
            default_branch: row.default_branch,
            archived: row.archived,
            state: row.state,
            freshness: row.freshness,
            projection_revision: u64::try_from(row.projection_revision).unwrap_or_default(),
            version: u64::try_from(row.version).unwrap_or_default(),
            last_success_at: row.last_success_at,
            last_attempt_at: row.last_attempt_at,
            next_poll_at: row.next_poll_at,
            error_class: row.error_class,
            error_summary: row.error_summary,
            source_url: row.source_url,
        }
    }
}

#[derive(sqlx::FromRow)]
struct UserIdentityDbRow {
    id: Uuid,
    user_id: Uuid,
    connection_id: Uuid,
    host: String,
    github_user_id: i64,
    login: String,
    state: String,
    access_secret_ref: String,
    refresh_secret_ref: String,
    access_expires_at: DateTime<Utc>,
    refresh_generation: i64,
}

impl From<UserIdentityDbRow> for UserIdentityRecord {
    fn from(row: UserIdentityDbRow) -> Self {
        Self {
            id: row.id,
            user_id: row.user_id,
            connection_id: row.connection_id,
            host: row.host,
            github_user_id: row.github_user_id,
            login: row.login,
            state: row.state,
            access_secret_ref: row.access_secret_ref,
            refresh_secret_ref: row.refresh_secret_ref,
            access_expires_at: row.access_expires_at,
            refresh_generation: u64::try_from(row.refresh_generation).unwrap_or_default(),
        }
    }
}

#[derive(sqlx::FromRow)]
struct RepositoryAccessDbRow {
    effective_access: String,
    permission_sha256: Option<Vec<u8>>,
    checked_at: DateTime<Utc>,
}

#[derive(sqlx::FromRow)]
struct WorkDbRow {
    binding_id: Uuid,
    project_id: Uuid,
    connection_id: Uuid,
    repository_uuid: Uuid,
    repository_id: i64,
    full_name: String,
    visibility: String,
    default_branch: String,
    archived: bool,
    state: String,
    freshness: String,
    projection_revision: i64,
    version: i64,
    last_success_at: Option<DateTime<Utc>>,
    last_attempt_at: Option<DateTime<Utc>>,
    next_poll_at: Option<DateTime<Utc>>,
    error_class: Option<String>,
    error_summary: Option<String>,
    source_url: String,
    host: String,
    web_base: String,
    rest_base: String,
    graphql_url: String,
    provider_version: String,
    capability_profile: String,
    app_id: i64,
    client_id: String,
    installation_id: i64,
    app_private_key_ref: String,
    client_secret_ref: String,
    webhook_secret_ref: Option<String>,
    connection_state: String,
    backfill_complete: bool,
    last_full_scan_at: Option<DateTime<Utc>>,
    scan_generation: i64,
    reconcile_requested: bool,
    reconcile_reason: Option<String>,
    reconcile_requested_at: Option<DateTime<Utc>>,
}

#[derive(sqlx::FromRow)]
struct ObjectDbRow {
    id: Uuid,
    binding_id: Uuid,
    kind: String,
    external_object_id: String,
    parent_external_object_id: Option<String>,
    source_version: String,
    title: Option<String>,
    workflow_state: Option<String>,
    author_login: Option<String>,
    source_url: String,
    external_updated_at: Option<DateTime<Utc>>,
    last_synced_at: DateTime<Utc>,
    freshness: String,
    metadata: serde_json::Value,
    is_truncated: bool,
    visibility: String,
    tombstoned_at: Option<DateTime<Utc>>,
}

impl From<ObjectDbRow> for ObjectRecord {
    fn from(row: ObjectDbRow) -> Self {
        Self {
            id: row.id,
            binding_id: row.binding_id,
            kind: row.kind,
            external_object_id: row.external_object_id,
            parent_external_object_id: row.parent_external_object_id,
            source_version: row.source_version,
            title: row.title,
            workflow_state: row.workflow_state,
            author_login: row.author_login,
            source_url: row.source_url,
            external_updated_at: row.external_updated_at,
            last_synced_at: row.last_synced_at,
            freshness: row.freshness,
            metadata: row.metadata,
            is_truncated: row.is_truncated,
            visibility: row.visibility,
            tombstoned_at: row.tombstoned_at,
        }
    }
}

#[derive(sqlx::FromRow)]
struct StoredSourceDocumentState {
    body_sha256: Vec<u8>,
    is_truncated: bool,
    comments_are_truncated: bool,
    comments_complete: bool,
    comments_sync_id: Option<Uuid>,
    comments_snapshot_version: Option<String>,
    comments_next_cursor: Option<String>,
    comments_last_cursor: Option<String>,
    comments_pages_fetched: i32,
    comments_page_size: i32,
}

#[derive(sqlx::FromRow)]
struct StoredSourceCommentState {
    external_comment_id: String,
    parent_external_comment_id: Option<String>,
    author_login: Option<String>,
    body_markdown: String,
    is_truncated: bool,
    source_created_at: Option<DateTime<Utc>>,
    source_updated_at: Option<DateTime<Utc>>,
    provider_position: i64,
    source_url: Option<String>,
    deleted_at: Option<DateTime<Utc>>,
}

#[derive(sqlx::FromRow)]
struct SourceDocumentDbRow {
    body_markdown: String,
    is_truncated: bool,
    comments_are_truncated: bool,
    comments_complete: bool,
    fetched_at: DateTime<Utc>,
    comments_sync_id: Option<Uuid>,
    comments_snapshot_version: Option<String>,
    comments_last_cursor: Option<String>,
    comments_page_size: i32,
    comments_last_page_ids: Option<Vec<String>>,
}

#[derive(sqlx::FromRow)]
struct CommentDbRow {
    id: Uuid,
    external_comment_id: String,
    parent_external_comment_id: Option<String>,
    author_login: Option<String>,
    body_markdown: String,
    is_truncated: bool,
    source_created_at: Option<DateTime<Utc>>,
    source_updated_at: Option<DateTime<Utc>>,
    provider_position: i64,
    source_url: Option<String>,
}

impl From<CommentDbRow> for CommentRecord {
    fn from(row: CommentDbRow) -> Self {
        Self {
            id: row.id,
            external_comment_id: row.external_comment_id,
            parent_external_comment_id: row.parent_external_comment_id,
            author_login: row.author_login,
            body_markdown: row.body_markdown,
            is_truncated: row.is_truncated,
            source_created_at: row.source_created_at,
            source_updated_at: row.source_updated_at,
            provider_position: row.provider_position,
            source_url: row.source_url,
        }
    }
}

#[derive(sqlx::FromRow)]
struct ProjectionEventDbRow {
    revision: i64,
    created_at: DateTime<Utc>,
    payload: Vec<u8>,
}

#[derive(sqlx::FromRow)]
struct CursorDbRow {
    page_cursor: Option<String>,
    query_fingerprint: String,
    stream_completed: bool,
    scan_generation: i64,
}

#[derive(sqlx::FromRow)]
struct RateLimitDbRow {
    remaining: Option<i32>,
    reset_at: Option<DateTime<Utc>>,
    retry_after_seconds: Option<i32>,
}

/// Import provenance comes from the existing Core import audit, not a repository name.
pub(crate) async fn is_imported_binding(
    tx: &mut Transaction<'_, Postgres>,
    project: Uuid,
    binding: Uuid,
) -> Result<bool, ApiError> {
    sqlx::query_scalar("SELECT EXISTS (SELECT FROM kshift.audit_log WHERE project_id=$1 AND entity_id=$2 AND command_name='import_github_repository' AND entity_type='github_binding')")
        .bind(project).bind(binding).fetch_one(&mut **tx).await
        .map_err(|e| database_error(e, "read GitHub import provenance"))
}

pub(crate) async fn locked_imported_binding(
    tx: &mut Transaction<'_, Postgres>,
    project: Uuid,
    binding: Option<Uuid>,
) -> Result<BindingRecord, ApiError> {
    let unavailable = || ApiError::FailedPrecondition("imported_repository_not_available".into());
    // Resolve without row locks so the first acquired lock is always the sync
    // state row. A joined FOR SHARE does not enforce its lock-list order.
    let (id, connection_id, repo_id): (Uuid, Uuid, Uuid) = sqlx::query_as(
        "SELECT id,connection_id,repository_uuid FROM kshift.github_project_binding WHERE project_id=$1 AND ($2::uuid IS NULL OR id=$2) AND state='enabled'",
    ).bind(project).bind(binding).fetch_optional(&mut **tx).await
        .map_err(|e| database_error(e, "select imported GitHub binding"))?.ok_or_else(unavailable)?;
    if !is_imported_binding(tx, project, id).await? {
        return Err(unavailable());
    }
    lock_projection_state(tx, id, false).await?;
    // Import writes connection → repository → binding. Follow that order,
    // then lock any Discussion in the caller. Revalidate the resolved tuple.
    let active: Option<Uuid> = sqlx::query_scalar(
        "SELECT id FROM kshift.github_connection WHERE id=$1 AND state='active' FOR SHARE",
    )
    .bind(connection_id)
    .fetch_optional(&mut **tx)
    .await
    .map_err(|e| database_error(e, "lock GitHub connection"))?;
    let repo: Option<Uuid> = sqlx::query_scalar("SELECT id FROM kshift.github_repository WHERE id=$1 AND connection_id=$2 AND NOT archived FOR SHARE")
        .bind(repo_id).bind(connection_id).fetch_optional(&mut **tx).await.map_err(|e| database_error(e, "lock GitHub repository"))?;
    let selected: Option<Uuid> = sqlx::query_scalar("SELECT id FROM kshift.github_project_binding WHERE id=$1 AND project_id=$2 AND connection_id=$3 AND repository_uuid=$4 AND state='enabled' FOR SHARE")
        .bind(id).bind(project).bind(connection_id).bind(repo_id).fetch_optional(&mut **tx).await.map_err(|e| database_error(e, "lock GitHub project binding"))?;
    if active.is_none() || repo.is_none() || selected.is_none() {
        return Err(unavailable());
    }
    Ok(load_binding_tx(tx, project, id).await?.into())
}
