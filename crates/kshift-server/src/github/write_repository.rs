use chrono::{DateTime, Duration, Utc};
use contract::ApiError;
use domain::github_write::{
    can_transition_operation, GitHubMutation, GitHubMutationKind, GitHubOperation,
    GitHubOperationErrorClass, GitHubOperationResult, GitHubOperationState,
};
use sha2::{Digest, Sha256};
use sqlx::{PgPool, Postgres, Transaction};
use uuid::Uuid;

use super::repository::{BindingRecord, ConnectionRecord, ObjectRecord};

const MAX_WRITE_ATTEMPTS: u32 = 6;

/// Bot-attributed provenance attached to one automation operation.
#[derive(Clone, Debug)]
pub struct AutomationOperationAttribution {
    pub principal_id: Uuid,
    pub policy_id: Uuid,
    pub policy_epoch: i64,
    pub bot_identity_id: Uuid,
    pub outbox_event_id: Uuid,
}

/// Submission data accepted into the durable operation queue.
pub struct SubmitOperation<'a> {
    pub client_id: Uuid,
    pub command_id: Uuid,
    pub project_id: Uuid,
    pub binding_id: Uuid,
    pub actor_id: Uuid,
    pub mutation: &'a GitHubMutation,
    pub request_payload: &'a [u8],
    pub request_summary: serde_json::Value,
    pub expected_projection_revision: Option<u64>,
    pub expected_source_version: Option<String>,
    pub target_object_id: Option<Uuid>,
    pub retention_days: i32,
    pub automation: Option<&'a AutomationOperationAttribution>,
}

/// Operation plus runtime context claimed by the write worker.
#[derive(Clone, Debug)]
pub struct OperationWork {
    pub operation: GitHubOperation,
    pub payload: Vec<u8>,
    pub binding: BindingRecord,
    pub connection: ConnectionRecord,
    pub target: Option<ObjectRecord>,
    pub recovered_in_flight: bool,
    pub automation: Option<AutomationOperationAttribution>,
}

/// Submit or replay one idempotent operation.
pub async fn submit_operation(
    pool: &PgPool,
    input: SubmitOperation<'_>,
) -> Result<GitHubOperation, ApiError> {
    if input.request_payload.len() > 1_048_576 {
        return Err(ApiError::ResourceExhausted(
            "GitHub mutation payload exceeds 1 MiB".to_owned(),
        ));
    }
    let mut tx = pool
        .begin()
        .await
        .map_err(|error| database_error(error, "begin GitHub operation submit"))?;
    let lock_key = format!("{}:{}", input.client_id, input.command_id);
    sqlx::query("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))")
        .bind(&lock_key)
        .execute(&mut *tx)
        .await
        .map_err(|error| database_error(error, "lock GitHub operation command"))?;
    if let Some(existing) =
        load_existing_by_command(&mut tx, input.client_id, input.command_id).await?
    {
        let expected_digest = operation_request_digest(&input);
        if existing.actor_id != input.actor_id
            || existing.project_id != input.project_id
            || existing.binding_id != input.binding_id
            || existing.request_digest.as_slice() != expected_digest.as_slice()
            || existing.requester_kind
                != if input.automation.is_some() {
                    "automation_principal"
                } else {
                    "human"
                }
            || existing.automation_principal_id != input.automation.map(|a| a.principal_id)
            || existing.automation_policy_id != input.automation.map(|a| a.policy_id)
            || existing.automation_policy_epoch != input.automation.map(|a| a.policy_epoch)
            || existing.github_bot_identity_id != input.automation.map(|a| a.bot_identity_id)
            || existing.outbox_event_id != input.automation.map(|a| a.outbox_event_id)
        {
            return Err(ApiError::AlreadyExists(
                "GitHub command_id was already used with a different request".to_owned(),
            ));
        }
        let operation = existing.try_into()?;
        tx.rollback()
            .await
            .map_err(|error| database_error(error, "finish GitHub operation replay"))?;
        return Ok(operation);
    }
    let (binding_project, revision, version) = sqlx::query_as::<_, (Uuid, i64, i64)>(
        "SELECT project_id, projection_revision, version FROM kshift.github_project_binding WHERE id = $1 AND state = 'enabled' FOR SHARE",
    )
    .bind(input.binding_id)
    .fetch_optional(&mut *tx)
    .await
    .map_err(|error| database_error(error, "load GitHub write binding"))?
    .ok_or_else(|| ApiError::NotFound("GitHub binding not found".to_owned()))?;
    if binding_project != input.project_id {
        return Err(ApiError::PermissionDenied);
    }
    let revision = u64::try_from(revision).map_err(|_| ApiError::Internal)?;
    if input
        .expected_projection_revision
        .is_some_and(|expected| expected != revision)
    {
        return Err(ApiError::Conflict {
            current_revision: Some(revision),
            entity_id: Some(input.binding_id),
            current_entity_version: u64::try_from(version).ok(),
        });
    }
    if let Some(target_id) = input.target_object_id {
        let target = load_target(&mut tx, target_id).await?;
        let Some(target) = target else {
            return Err(ApiError::Conflict {
                current_revision: Some(revision),
                entity_id: Some(target_id),
                current_entity_version: None,
            });
        };
        if target.binding_id != input.binding_id {
            return Err(ApiError::PermissionDenied);
        }
        let kind =
            domain::integration::GitHubObjectKind::parse(&target.kind).ok_or(ApiError::Internal)?;
        if !input.mutation.accepts_target_kind(kind) {
            return Err(ApiError::InvalidArgument(
                "GitHub mutation does not support the target object kind".to_owned(),
            ));
        }
        if input
            .expected_source_version
            .as_deref()
            .is_some_and(|expected| target.source_version != expected)
        {
            return Err(ApiError::Conflict {
                current_revision: Some(revision),
                entity_id: Some(target_id),
                current_entity_version: None,
            });
        }
    }
    let operation_id = Uuid::new_v4();
    let request_digest = operation_request_digest(&input);
    let now = Utc::now();
    sqlx::query(
        r#"
        INSERT INTO kshift.github_outbound_operation (
            id, client_id, command_id, project_id, binding_id, actor_id,
            requester_kind, automation_principal_id, automation_policy_id,
            automation_policy_epoch, github_bot_identity_id, outbox_event_id,
            mutation_kind, target_object_id, expected_projection_revision,
            expected_source_version, request_digest, request_payload,
            request_summary, payload_expires_at, state, attempt_count,
            next_attempt_at, version, created_at, updated_at
        )
        VALUES ($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18,$19,$20,'pending',0,$21,1,$21,$21)
        "#,
    )
    .bind(operation_id)
    .bind(input.client_id)
    .bind(input.command_id)
    .bind(input.project_id)
    .bind(input.binding_id)
    .bind(input.actor_id)
    .bind(if input.automation.is_some() { "automation_principal" } else { "human" })
    .bind(input.automation.map(|value| value.principal_id))
    .bind(input.automation.map(|value| value.policy_id))
    .bind(input.automation.map(|value| value.policy_epoch))
    .bind(input.automation.map(|value| value.bot_identity_id))
    .bind(input.automation.map(|value| value.outbox_event_id))
    .bind(input.mutation.kind().as_str())
    .bind(input.target_object_id)
    .bind(input.expected_projection_revision.map(to_i64).transpose()?)
    .bind(&input.expected_source_version)
    .bind(request_digest.to_vec())
    .bind(input.request_payload)
    .bind(&input.request_summary)
    .bind(now + Duration::days(i64::from(input.retention_days)))
    .bind(now)
    .bind(now)
    .execute(&mut *tx)
    .await
    .map_err(|error| command_database_error(error, "insert GitHub outbound operation"))?;
    insert_operation_audit(
        &mut tx,
        &input,
        operation_id,
        "submit_github_mutation",
        serde_json::json!({
            "operation_id": operation_id,
            "state": "pending",
            "mutation_kind": input.mutation.kind().as_str(),
            "target_object_id": input.target_object_id,
            "request_digest": hex::encode(request_digest),
        }),
    )
    .await?;
    let operation = load_operation_tx(&mut tx, input.project_id, operation_id).await?;
    insert_operation_event(&mut tx, &operation, input.retention_days).await?;
    tx.commit()
        .await
        .map_err(|error| database_error(error, "commit GitHub operation submit"))?;
    Ok(operation)
}

/// Read one operation visible through project authorization.
pub async fn load_operation(
    pool: &PgPool,
    project_id: Uuid,
    operation_id: Uuid,
) -> Result<GitHubOperation, ApiError> {
    let row = sqlx::query_as::<_, OperationDbRow>(&format!(
        "{} WHERE id = $2 AND project_id = $1",
        OPERATION_SELECT
    ))
    .bind(project_id)
    .bind(operation_id)
    .fetch_optional(pool)
    .await
    .map_err(|error| database_error(error, "load GitHub operation"))?
    .ok_or_else(|| ApiError::NotFound("GitHub operation not found".to_owned()))?;
    row.try_into()
}

/// List a bounded page of operations for one project.
pub async fn list_operations(
    pool: &PgPool,
    project_id: Uuid,
    binding_id: Option<Uuid>,
    limit: i64,
    offset: i64,
) -> Result<Vec<GitHubOperation>, ApiError> {
    let rows = sqlx::query_as::<_, OperationDbRow>(
        &format!(
            "{} WHERE project_id = $1 AND ($2::uuid IS NULL OR binding_id = $2) ORDER BY created_at DESC, id LIMIT $3 OFFSET $4",
            OPERATION_SELECT
        ),
    )
    .bind(project_id)
    .bind(binding_id)
    .bind(limit)
    .bind(offset)
    .fetch_all(pool)
    .await
    .map_err(|error| database_error(error, "list GitHub operations"))?;
    rows.into_iter().map(TryInto::try_into).collect()
}

/// Claim one pending operation or an unknown operation explicitly requesting
/// reconciliation. Only one worker can hold the operation lease.
pub async fn claim_due_operation(
    pool: &PgPool,
    lease_owner: Uuid,
    lease_duration: Duration,
) -> Result<Option<OperationWork>, ApiError> {
    claim_due_operation_for_kind(pool, lease_owner, lease_duration, "human").await
}

/// Claim one operation for the requested requester class. Human and bot
/// workers cannot steal each other's queued work.
pub async fn claim_due_operation_for_kind(
    pool: &PgPool,
    lease_owner: Uuid,
    lease_duration: Duration,
    requester_kind: &str,
) -> Result<Option<OperationWork>, ApiError> {
    let mut tx = pool
        .begin()
        .await
        .map_err(|error| database_error(error, "begin GitHub operation claim"))?;
    let row = sqlx::query_as::<_, OperationDbRow>(
        &format!(
            "{} WHERE requester_kind = $1 AND ((state = 'pending' AND COALESCE(next_attempt_at, created_at) <= now()) OR (state = 'unknown' AND reconcile_requested = true)) AND (lease_expires_at IS NULL OR lease_expires_at < now()) ORDER BY COALESCE(next_attempt_at, created_at), created_at FOR UPDATE SKIP LOCKED LIMIT 1",
            OPERATION_SELECT
        ),
    )
    .bind(requester_kind)
    .fetch_optional(&mut *tx)
    .await
    .map_err(|error| database_error(error, "select due GitHub operation"))?;
    let Some(row) = row else {
        tx.commit()
            .await
            .map_err(|error| database_error(error, "finish empty GitHub operation claim"))?;
        return Ok(None);
    };
    let now = Utc::now();
    sqlx::query(
        "UPDATE kshift.github_outbound_operation SET lease_owner = $2, lease_expires_at = $3, updated_at = $4 WHERE id = $1",
    )
    .bind(row.id)
    .bind(lease_owner)
    .bind(now + lease_duration)
    .bind(now)
    .execute(&mut *tx)
    .await
    .map_err(|error| database_error(error, "claim GitHub operation lease"))?;
    // Human reconciliation is explicitly operator-requested and keeps its
    // historical one-shot claim semantics. Automation reconciliation remains
    // requested until it reaches a terminal result so a crash or another
    // Unknown result can be reclaimed by a later worker lease.
    if row.state == "unknown" && row.requester_kind != "automation_principal" {
        sqlx::query(
            "UPDATE kshift.github_outbound_operation SET reconcile_requested = false WHERE id = $1",
        )
        .bind(row.id)
        .execute(&mut *tx)
        .await
        .map_err(|error| database_error(error, "consume human GitHub reconcile request"))?;
    }
    let (binding, connection) =
        load_operation_context(&mut tx, row.project_id, row.binding_id).await?;
    let target = match row.target_object_id {
        Some(target) => load_target(&mut tx, target).await?,
        None => None,
    };
    // The previous owner committed the send fence but not its result. Its
    // request may already exist remotely, so reclaiming is not a fresh send.
    let recovered_in_flight = row.state == "pending" && sqlx::query_scalar::<_, bool>(
        "SELECT EXISTS(SELECT FROM kshift.github_outbound_attempt WHERE operation_id=$1 AND attempt_no=$2 AND outcome='in_flight')",
    ).bind(row.id).bind(row.attempt_count).fetch_one(&mut *tx).await
        .map_err(|error| database_error(error, "inspect expired GitHub operation attempt"))?;
    let automation = if row.requester_kind == "automation_principal" {
        Some(AutomationOperationAttribution {
            principal_id: row.automation_principal_id.ok_or(ApiError::Internal)?,
            policy_id: row.automation_policy_id.ok_or(ApiError::Internal)?,
            policy_epoch: row.automation_policy_epoch.ok_or(ApiError::Internal)?,
            bot_identity_id: row.github_bot_identity_id.ok_or(ApiError::Internal)?,
            outbox_event_id: row.outbox_event_id.ok_or(ApiError::Internal)?,
        })
    } else {
        None
    };
    let operation: GitHubOperation = row.clone().try_into()?;
    tx.commit()
        .await
        .map_err(|error| database_error(error, "commit GitHub operation claim"))?;
    Ok(Some(OperationWork {
        operation,
        payload: row.request_payload,
        binding,
        connection,
        target,
        recovered_in_flight,
        automation,
    }))
}

/// Start one in-flight attempt and increment the durable attempt counter.
pub async fn start_attempt(
    pool: &PgPool,
    operation_id: Uuid,
    attempt_no: u32,
    github_actor_id: i64,
    github_actor_login: &str,
    lease_owner: Uuid,
) -> Result<(), ApiError> {
    let now = Utc::now();
    let mut tx = pool
        .begin()
        .await
        .map_err(|error| database_error(error, "begin GitHub operation attempt"))?;
    let updated = sqlx::query(
        "UPDATE kshift.github_outbound_operation SET attempt_count = $2, github_actor_id = $5, github_actor_login = $6, updated_at = $3, version = version + 1 WHERE id = $1 AND lease_owner = $4 AND state IN ('pending', 'unknown')",
    )
    .bind(operation_id)
    .bind(i32::try_from(attempt_no).map_err(|_| ApiError::Internal)?)
    .bind(now)
    .bind(lease_owner)
    .bind(github_actor_id)
    .bind(github_actor_login)
    .execute(&mut *tx)
    .await
    .map_err(|error| database_error(error, "start GitHub operation attempt"))?
    .rows_affected();
    if updated == 0 {
        return Err(ApiError::Conflict {
            current_revision: None,
            entity_id: Some(operation_id),
            current_entity_version: Some(u64::from(attempt_no)),
        });
    }
    sqlx::query(
        r#"
        INSERT INTO kshift.github_outbound_attempt (
            id, operation_id, attempt_no, started_at, outcome
        )
        VALUES ($1,$2,$3,$4,'in_flight')
        ON CONFLICT (operation_id, attempt_no) DO NOTHING
        "#,
    )
    .bind(Uuid::new_v4())
    .bind(operation_id)
    .bind(i32::try_from(attempt_no).map_err(|_| ApiError::Internal)?)
    .bind(now)
    .execute(&mut *tx)
    .await
    .map_err(|error| database_error(error, "insert GitHub operation attempt"))?;
    tx.commit()
        .await
        .map_err(|error| database_error(error, "commit GitHub operation attempt"))
}

/// Record a confirmed provider result.
#[allow(clippy::too_many_arguments)]
pub async fn confirm_operation(
    pool: &PgPool,
    operation_id: Uuid,
    attempt_no: u32,
    result: &GitHubOperationResult,
    http_status: Option<u16>,
    github_request_id: Option<&str>,
    lease_owner: Uuid,
    retention_days: i32,
) -> Result<GitHubOperation, ApiError> {
    transition_operation(
        pool,
        operation_id,
        attempt_no,
        lease_owner,
        GitHubOperationState::Confirmed,
        Some(result),
        None,
        None,
        http_status,
        github_request_id,
        None,
        None,
        retention_days,
    )
    .await
}

/// Record a definite failure.
#[allow(clippy::too_many_arguments)]
pub async fn fail_operation(
    pool: &PgPool,
    operation_id: Uuid,
    attempt_no: u32,
    class: GitHubOperationErrorClass,
    message: &str,
    retryable: bool,
    http_status: Option<u16>,
    github_request_id: Option<&str>,
    retry_after_seconds: Option<u32>,
    rate_limit_reset_at: Option<DateTime<Utc>>,
    lease_owner: Uuid,
    retention_days: i32,
) -> Result<GitHubOperation, ApiError> {
    let state = if retryable && attempt_no < MAX_WRITE_ATTEMPTS {
        GitHubOperationState::Pending
    } else {
        GitHubOperationState::Failed
    };
    transition_operation(
        pool,
        operation_id,
        attempt_no,
        lease_owner,
        state,
        None,
        Some(class),
        Some(message.to_owned()),
        http_status,
        github_request_id,
        retry_after_seconds,
        rate_limit_reset_at,
        retention_days,
    )
    .await
}

/// Record an ambiguous result that requires reconciliation.
#[allow(clippy::too_many_arguments)]
pub async fn mark_operation_unknown(
    pool: &PgPool,
    operation_id: Uuid,
    attempt_no: u32,
    class: GitHubOperationErrorClass,
    message: &str,
    http_status: Option<u16>,
    github_request_id: Option<&str>,
    retry_after_seconds: Option<u32>,
    rate_limit_reset_at: Option<DateTime<Utc>>,
    lease_owner: Uuid,
    retention_days: i32,
) -> Result<GitHubOperation, ApiError> {
    transition_operation(
        pool,
        operation_id,
        attempt_no,
        lease_owner,
        GitHubOperationState::Unknown,
        None,
        Some(class),
        Some(message.to_owned()),
        http_status,
        github_request_id,
        retry_after_seconds,
        rate_limit_reset_at,
        retention_days,
    )
    .await
}

/// Request read-only reconciliation for one unknown operation.
pub async fn request_reconcile(
    pool: &PgPool,
    project_id: Uuid,
    operation_id: Uuid,
    retention_days: i32,
) -> Result<GitHubOperation, ApiError> {
    let mut tx = pool
        .begin()
        .await
        .map_err(|error| database_error(error, "begin GitHub operation reconcile request"))?;
    let operation = load_operation_tx(&mut tx, project_id, operation_id).await?;
    if operation.state != GitHubOperationState::Unknown {
        return Err(ApiError::FailedPrecondition(
            "only unknown GitHub operations can be reconciled".to_owned(),
        ));
    }
    let now = Utc::now();
    let updated = sqlx::query(
        "UPDATE kshift.github_outbound_operation SET reconcile_requested = true, next_attempt_at = $2, updated_at = $2, version = version + 1 WHERE id = $1 AND state = 'unknown'",
    )
    .bind(operation_id)
    .bind(now)
    .execute(&mut *tx)
    .await
    .map_err(|error| database_error(error, "request GitHub operation reconciliation"))?
    .rows_affected();
    if updated == 0 {
        return Err(ApiError::Conflict {
            current_revision: None,
            entity_id: Some(operation_id),
            current_entity_version: None,
        });
    }
    let operation = load_operation_tx(&mut tx, project_id, operation_id).await?;
    insert_operation_audit_transition(&mut tx, &operation, "request_github_reconciliation").await?;
    insert_operation_event(&mut tx, &operation, retention_days).await?;
    tx.commit()
        .await
        .map_err(|error| database_error(error, "commit GitHub operation reconcile request"))?;
    Ok(operation)
}

/// Retry a safe failed operation with the same command identity.
pub async fn retry_operation(
    pool: &PgPool,
    project_id: Uuid,
    operation_id: Uuid,
    retention_days: i32,
) -> Result<GitHubOperation, ApiError> {
    let mut tx = pool
        .begin()
        .await
        .map_err(|error| database_error(error, "begin GitHub operation retry"))?;
    let operation = load_operation_tx(&mut tx, project_id, operation_id).await?;
    if operation.state != GitHubOperationState::Failed || !operation.retryable {
        return Err(ApiError::FailedPrecondition(
            "GitHub operation is not retryable".to_owned(),
        ));
    }
    let now = Utc::now();
    let updated = sqlx::query(
        "UPDATE kshift.github_outbound_operation SET state = 'pending', retryable = false, error_class = NULL, error_message = NULL, next_attempt_at = $2, completed_at = NULL, lease_owner = NULL, lease_expires_at = NULL, updated_at = $2, version = version + 1 WHERE id = $1 AND state = 'failed'",
    )
    .bind(operation_id)
    .bind(now)
    .execute(&mut *tx)
    .await
    .map_err(|error| database_error(error, "retry GitHub operation"))?
    .rows_affected();
    if updated == 0 {
        return Err(ApiError::Conflict {
            current_revision: None,
            entity_id: Some(operation_id),
            current_entity_version: None,
        });
    }
    let operation = load_operation_tx(&mut tx, project_id, operation_id).await?;
    insert_operation_audit_transition(&mut tx, &operation, "retry_github_mutation").await?;
    insert_operation_event(&mut tx, &operation, retention_days).await?;
    tx.commit()
        .await
        .map_err(|error| database_error(error, "commit GitHub operation retry"))?;
    Ok(operation)
}

/// Explicitly abandon an unknown or failed operation without repeating it.
pub async fn abandon_operation(
    pool: &PgPool,
    project_id: Uuid,
    operation_id: Uuid,
    reason: &str,
    retention_days: i32,
) -> Result<GitHubOperation, ApiError> {
    if reason.len() > 4096 {
        return Err(ApiError::InvalidArgument(
            "GitHub abandon reason exceeds 4096 bytes".to_owned(),
        ));
    }
    let mut tx = pool
        .begin()
        .await
        .map_err(|error| database_error(error, "begin GitHub operation abandon"))?;
    let operation = load_operation_tx(&mut tx, project_id, operation_id).await?;
    if !matches!(
        operation.state,
        GitHubOperationState::Unknown | GitHubOperationState::Failed
    ) {
        return Err(ApiError::FailedPrecondition(
            "only unknown or failed GitHub operations can be abandoned".to_owned(),
        ));
    }
    let reason_digest = hex::encode(Sha256::digest(reason.as_bytes()));
    let now = Utc::now();
    let updated = sqlx::query(
        "UPDATE kshift.github_outbound_operation SET state = 'failed', reconcile_requested = false, retryable = false, error_class = 'abandoned', error_message = 'abandoned by operator', next_attempt_at = NULL, lease_owner = NULL, lease_expires_at = NULL, completed_at = $2, updated_at = $2, version = version + 1 WHERE id = $1 AND state IN ('unknown', 'failed')",
    )
    .bind(operation_id)
    .bind(now)
    .execute(&mut *tx)
    .await
    .map_err(|error| database_error(error, "abandon GitHub operation"))?
    .rows_affected();
    if updated == 0 {
        return Err(ApiError::Conflict {
            current_revision: None,
            entity_id: Some(operation_id),
            current_entity_version: None,
        });
    }
    let operation = load_operation_tx(&mut tx, project_id, operation_id).await?;
    insert_audit_row(
        &mut tx,
        operation.actor_id,
        operation.project_id,
        operation.client_id,
        operation.command_id,
        "abandon_github_mutation",
        operation.id,
        serde_json::json!({
            "operation_id": operation.id,
            "state": operation.state.as_str(),
            "mutation_kind": operation.kind.as_str(),
            "github_actor_id": operation.github_actor_id,
            "github_actor_login": operation.github_actor_login,
            "reason_sha256": reason_digest,
            "reason_bytes": reason.len(),
        }),
    )
    .await?;
    insert_operation_event(&mut tx, &operation, retention_days).await?;
    tx.commit()
        .await
        .map_err(|error| database_error(error, "commit GitHub operation abandon"))?;
    Ok(operation)
}

#[allow(clippy::too_many_arguments)]
async fn transition_operation(
    pool: &PgPool,
    operation_id: Uuid,
    attempt_no: u32,
    lease_owner: Uuid,
    next_state: GitHubOperationState,
    result: Option<&GitHubOperationResult>,
    error_class: Option<GitHubOperationErrorClass>,
    error_message: Option<String>,
    http_status: Option<u16>,
    github_request_id: Option<&str>,
    retry_after_seconds: Option<u32>,
    rate_limit_reset_at: Option<DateTime<Utc>>,
    retention_days: i32,
) -> Result<GitHubOperation, ApiError> {
    let mut tx = pool
        .begin()
        .await
        .map_err(|error| database_error(error, "begin GitHub operation transition"))?;
    let row = sqlx::query_as::<_, OperationDbRow>(&format!(
        "{} WHERE id = $1 FOR UPDATE",
        OPERATION_SELECT
    ))
    .bind(operation_id)
    .fetch_optional(&mut *tx)
    .await
    .map_err(|error| database_error(error, "load GitHub operation transition"))?
    .ok_or_else(|| ApiError::NotFound("GitHub operation not found".to_owned()))?;
    let current = parse_state(&row.state)?;
    if !can_transition_operation(current, next_state) {
        return Err(ApiError::FailedPrecondition(
            "invalid GitHub operation state transition".to_owned(),
        ));
    }
    let now = Utc::now();
    let retryable = error_class.is_some_and(GitHubOperationErrorClass::retryable)
        && next_state == GitHubOperationState::Pending;
    let next_attempt_at = if next_state == GitHubOperationState::Pending && retryable {
        let retry_after_delay = retry_after_seconds
            .map(i64::from)
            .map(Duration::seconds)
            .unwrap_or_else(Duration::zero);
        let reset_delay = rate_limit_reset_at
            .map(|reset| reset.signed_duration_since(now))
            .filter(|delay| *delay > Duration::zero())
            .unwrap_or_else(Duration::zero);
        let delay = Duration::seconds(backoff_seconds(attempt_no))
            .max(retry_after_delay)
            .max(reset_delay);
        Some(now + delay)
    } else {
        None
    };
    let completed_at = (next_state == GitHubOperationState::Failed
        || next_state == GitHubOperationState::Confirmed)
        .then_some(now);
    let response_digest = result.map(|value| value.response_sha256.to_vec());
    let updated = sqlx::query(
        r#"
        UPDATE kshift.github_outbound_operation SET
            state = $2,
            retryable = $3,
            error_class = $4,
            error_message = $5,
            result_external_object_id = $6,
            result_external_number = $7,
            result_source_url = $8,
            result_source_version = $9,
            result_summary = $10,
            response_sha256 = $11,
            next_attempt_at = $12,
            lease_owner = NULL,
            lease_expires_at = NULL,
            completed_at = $13,
            updated_at = $14,
            version = version + 1,
            reconcile_requested = $17
        WHERE id = $1 AND lease_owner = $15 AND state = $16
        "#,
    )
    .bind(operation_id)
    .bind(next_state.as_str())
    .bind(retryable)
    .bind(error_class.map(|value| value.as_str()))
    .bind(error_message.as_deref().map(|value| truncate(value, 512)))
    .bind(result.map(|value| value.external_object_id.as_str()))
    .bind(
        result
            .and_then(|value| value.external_number)
            .map(to_i64)
            .transpose()?,
    )
    .bind(result.map(|value| value.source_url.as_str()))
    .bind(result.map(|value| value.source_version.as_str()))
    .bind(result.map(|value| &value.summary))
    .bind(response_digest)
    .bind(next_attempt_at)
    .bind(completed_at)
    .bind(now)
    .bind(lease_owner)
    .bind(current.as_str())
    .bind(
        next_state == GitHubOperationState::Unknown && row.requester_kind == "automation_principal",
    )
    .execute(&mut *tx)
    .await
    .map_err(|error| command_database_error(error, "transition GitHub operation"))?
    .rows_affected();
    if updated == 0 {
        return Err(ApiError::Conflict {
            current_revision: None,
            entity_id: Some(operation_id),
            current_entity_version: None,
        });
    }
    sqlx::query(
        r#"
        UPDATE kshift.github_outbound_attempt SET
            finished_at = $3,
            outcome = $4,
            http_status = $5,
            github_request_id = $6,
            error_class = $7,
            error_message = $8,
            response_sha256 = $9,
            retry_after_seconds = $10,
            rate_limit_reset_at = $11
        WHERE operation_id = $1 AND attempt_no = $2
        "#,
    )
    .bind(operation_id)
    .bind(i32::try_from(attempt_no).map_err(|_| ApiError::Internal)?)
    .bind(now)
    .bind(attempt_outcome(next_state, error_class))
    .bind(http_status.map(i32::from))
    .bind(github_request_id)
    .bind(error_class.map(|value| value.as_str()))
    .bind(error_message.as_deref().map(|value| truncate(value, 512)))
    .bind(result.map(|value| value.response_sha256.to_vec()))
    .bind(
        retry_after_seconds
            .map(i32::try_from)
            .transpose()
            .map_err(|_| ApiError::Internal)?,
    )
    .bind(rate_limit_reset_at)
    .execute(&mut *tx)
    .await
    .map_err(|error| database_error(error, "finish GitHub operation attempt"))?;
    let operation = load_operation_tx(&mut tx, row.project_id, operation_id).await?;
    insert_operation_audit_transition(
        &mut tx,
        &operation,
        if next_state == GitHubOperationState::Pending {
            "retry_github_mutation"
        } else {
            "transition_github_mutation"
        },
    )
    .await?;
    insert_operation_event(&mut tx, &operation, retention_days).await?;
    tx.commit()
        .await
        .map_err(|error| database_error(error, "commit GitHub operation transition"))?;
    Ok(operation)
}

async fn load_operation_context(
    tx: &mut Transaction<'_, Postgres>,
    project_id: Uuid,
    binding_id: Uuid,
) -> Result<(BindingRecord, ConnectionRecord), ApiError> {
    let binding = sqlx::query_as::<_, BindingDbRow>(
        r#"
        SELECT b.id, b.project_id, b.connection_id, b.repository_uuid,
               r.repository_id, r.full_name, r.visibility, r.default_branch, r.archived,
               b.state, b.freshness, b.projection_revision, b.version,
               s.last_success_at, s.last_attempt_at, s.next_poll_at,
               s.error_class, s.error_summary, r.source_url
        FROM kshift.github_project_binding b
        JOIN kshift.github_repository r ON r.id = b.repository_uuid
        JOIN kshift.github_sync_state s ON s.binding_id = b.id
        WHERE b.id = $1 AND b.project_id = $2
        "#,
    )
    .bind(binding_id)
    .bind(project_id)
    .fetch_one(&mut **tx)
    .await
    .map_err(|error| database_error(error, "load GitHub write binding"))?;
    let connection = sqlx::query_as::<_, ConnectionDbRow>(
        "SELECT id, host, web_base, rest_base, graphql_url, provider_version, capability_profile, app_id, client_id, installation_id, app_private_key_ref, client_secret_ref, webhook_secret_ref, state FROM kshift.github_connection WHERE id = $1",
    )
    .bind(binding.connection_id)
    .fetch_one(&mut **tx)
    .await
    .map_err(|error| database_error(error, "load GitHub write connection"))?;
    Ok((binding.into(), connection.into()))
}

async fn load_target(
    tx: &mut Transaction<'_, Postgres>,
    target_id: Uuid,
) -> Result<Option<ObjectRecord>, ApiError> {
    Ok(sqlx::query_as::<_, ObjectDbRow>(
        r#"
        SELECT id, binding_id, kind, external_object_id, parent_external_object_id,
               source_version, title, workflow_state, author_login, source_url,
               external_updated_at, last_synced_at, freshness, metadata,
               is_truncated, visibility, tombstoned_at
        FROM kshift.github_external_object WHERE id = $1 AND visibility = 'visible'
        "#,
    )
    .bind(target_id)
    .fetch_optional(&mut **tx)
    .await
    .map_err(|error| database_error(error, "load GitHub write target"))?
    .map(Into::into))
}

async fn load_existing_by_command(
    tx: &mut Transaction<'_, Postgres>,
    client_id: Uuid,
    command_id: Uuid,
) -> Result<Option<OperationDbRow>, ApiError> {
    sqlx::query_as::<_, OperationDbRow>(&format!(
        "{} WHERE client_id = $1 AND command_id = $2",
        OPERATION_SELECT
    ))
    .bind(client_id)
    .bind(command_id)
    .fetch_optional(&mut **tx)
    .await
    .map_err(|error| database_error(error, "load existing GitHub operation"))
}

async fn load_operation_tx(
    tx: &mut Transaction<'_, Postgres>,
    project_id: Uuid,
    operation_id: Uuid,
) -> Result<GitHubOperation, ApiError> {
    let row = sqlx::query_as::<_, OperationDbRow>(&format!(
        "{} WHERE id = $2 AND project_id = $1",
        OPERATION_SELECT
    ))
    .bind(project_id)
    .bind(operation_id)
    .fetch_one(&mut **tx)
    .await
    .map_err(|error| database_error(error, "reload GitHub operation"))?;
    row.try_into()
}

fn parse_state(value: &str) -> Result<GitHubOperationState, ApiError> {
    GitHubOperationState::parse(value).ok_or_else(|| {
        ApiError::FailedPrecondition("stored GitHub operation state is invalid".to_owned())
    })
}

fn parse_kind(value: &str) -> Result<GitHubMutationKind, ApiError> {
    GitHubMutationKind::parse(value).ok_or_else(|| {
        ApiError::FailedPrecondition("stored GitHub mutation kind is invalid".to_owned())
    })
}

fn parse_error_class(value: Option<&str>) -> Option<GitHubOperationErrorClass> {
    value.and_then(|value| match value {
        "permission_denied" => Some(GitHubOperationErrorClass::PermissionDenied),
        "authorization_required" => Some(GitHubOperationErrorClass::AuthorizationRequired),
        "rate_limited" => Some(GitHubOperationErrorClass::RateLimited),
        "transient" => Some(GitHubOperationErrorClass::Transient),
        "validation" => Some(GitHubOperationErrorClass::Validation),
        "conflict" => Some(GitHubOperationErrorClass::Conflict),
        "ambiguous" => Some(GitHubOperationErrorClass::Ambiguous),
        "invalid_response" => Some(GitHubOperationErrorClass::InvalidResponse),
        "unknown" => Some(GitHubOperationErrorClass::Unknown),
        "abandoned" => Some(GitHubOperationErrorClass::Abandoned),
        _ => None,
    })
}

fn attempt_outcome(
    state: GitHubOperationState,
    error_class: Option<GitHubOperationErrorClass>,
) -> &'static str {
    match (state, error_class) {
        (GitHubOperationState::Confirmed, _) => "confirmed",
        (GitHubOperationState::Unknown, _) => "unknown",
        (GitHubOperationState::Pending, Some(GitHubOperationErrorClass::RateLimited)) => {
            "rate_limited"
        }
        (GitHubOperationState::Pending, _) => "failed",
        (GitHubOperationState::Failed, Some(GitHubOperationErrorClass::PermissionDenied))
        | (GitHubOperationState::Failed, Some(GitHubOperationErrorClass::AuthorizationRequired)) => {
            "permission_denied"
        }
        (GitHubOperationState::Failed, _) => "failed",
    }
}

fn backoff_seconds(attempt_no: u32) -> i64 {
    let exponent = attempt_no.saturating_sub(1).min(5);
    (1_i64 << exponent).min(300)
}

async fn insert_operation_event(
    tx: &mut Transaction<'_, Postgres>,
    operation: &GitHubOperation,
    retention_days: i32,
) -> Result<(), ApiError> {
    let payload = serde_json::to_vec(operation).map_err(|_| ApiError::Internal)?;
    let now = Utc::now();
    sqlx::query(
        r#"
        INSERT INTO kshift.github_operation_event (
            operation_id, version, state, payload, created_at, expires_at
        )
        VALUES ($1,$2,$3,$4,$5,$5 + make_interval(days => $6))
        ON CONFLICT (operation_id, version) DO NOTHING
        "#,
    )
    .bind(operation.id)
    .bind(to_i64(operation_version(tx, operation.id).await?)?)
    .bind(operation.state.as_str())
    .bind(payload)
    .bind(now)
    .bind(retention_days)
    .execute(&mut **tx)
    .await
    .map_err(|error| database_error(error, "insert GitHub operation event"))?;
    Ok(())
}

async fn operation_version(
    tx: &mut Transaction<'_, Postgres>,
    operation_id: Uuid,
) -> Result<u64, ApiError> {
    let version = sqlx::query_scalar::<_, i64>(
        "SELECT version FROM kshift.github_outbound_operation WHERE id = $1",
    )
    .bind(operation_id)
    .fetch_one(&mut **tx)
    .await
    .map_err(|error| database_error(error, "load GitHub operation version"))?;
    to_u64(version)
}

async fn insert_operation_audit(
    tx: &mut Transaction<'_, Postgres>,
    input: &SubmitOperation<'_>,
    operation_id: Uuid,
    action: &str,
    after: serde_json::Value,
) -> Result<(), ApiError> {
    insert_audit_row(
        tx,
        input.actor_id,
        input.project_id,
        input.client_id,
        input.command_id,
        action,
        operation_id,
        after,
    )
    .await
}

async fn insert_operation_audit_transition(
    tx: &mut Transaction<'_, Postgres>,
    operation: &GitHubOperation,
    action: &str,
) -> Result<(), ApiError> {
    insert_audit_row(
        tx,
        operation.actor_id,
        operation.project_id,
        operation.client_id,
        operation.command_id,
        action,
        operation.id,
        serde_json::json!({
            "operation_id": operation.id,
            "state": operation.state.as_str(),
            "mutation_kind": operation.kind.as_str(),
            "github_actor_id": operation.github_actor_id,
            "github_actor_login": operation.github_actor_login,
            "attempt_count": operation.attempt_count,
            "error_class": operation.error_class.map(|value| value.as_str()),
            "error_message": operation.error_message,
            "result_external_object_id": operation.result.as_ref().map(|value| &value.external_object_id),
        }),
    )
    .await
}

#[allow(clippy::too_many_arguments)]
async fn insert_audit_row(
    tx: &mut Transaction<'_, Postgres>,
    actor_id: Uuid,
    project_id: Uuid,
    client_id: Uuid,
    command_id: Uuid,
    action: &str,
    operation_id: Uuid,
    after: serde_json::Value,
) -> Result<(), ApiError> {
    sqlx::query(
        r#"
        INSERT INTO kshift.audit_log (
            id, project_id, actor_id, client_id, command_id, command_name,
            entity_type, entity_id, before_data, after_data, occurred_at
        )
        VALUES ($1,$2,$3,$4,$5,$6,'github_operation',$7,NULL,$8,now())
        "#,
    )
    .bind(Uuid::new_v4())
    .bind(project_id)
    .bind(actor_id)
    .bind(client_id)
    .bind(command_id)
    .bind(action)
    .bind(operation_id)
    .bind(after)
    .execute(&mut **tx)
    .await
    .map_err(|error| database_error(error, "insert GitHub operation audit"))?;
    Ok(())
}

fn operation_request_digest(input: &SubmitOperation<'_>) -> [u8; 32] {
    let mut digest = Sha256::new();
    digest.update(b"kshift.github.operation.v1\0");
    digest.update(input.binding_id.as_bytes());
    match input.expected_projection_revision {
        Some(revision) => {
            digest.update([1]);
            digest.update(revision.to_be_bytes());
        }
        None => digest.update([0]),
    }
    match input.expected_source_version.as_deref() {
        Some(version) => {
            digest.update([1]);
            digest.update((version.len() as u64).to_be_bytes());
            digest.update(version.as_bytes());
        }
        None => digest.update([0]),
    }
    digest.update(input.request_payload);
    digest.finalize().into()
}

fn truncate(value: &str, max: usize) -> String {
    value.chars().take(max).collect()
}

fn to_i64(value: u64) -> Result<i64, ApiError> {
    i64::try_from(value).map_err(|_| ApiError::Internal)
}

fn to_u64(value: i64) -> Result<u64, ApiError> {
    u64::try_from(value).map_err(|_| ApiError::Internal)
}

fn database_error(error: sqlx::Error, operation: &'static str) -> ApiError {
    tracing::error!(error = %error, operation, "GitHub write database operation failed");
    ApiError::Internal
}

fn command_database_error(error: sqlx::Error, operation: &'static str) -> ApiError {
    if let sqlx::Error::Database(database) = &error {
        if database.is_unique_violation() {
            return ApiError::AlreadyExists(
                "GitHub operation command identity already exists".to_owned(),
            );
        }
    }
    database_error(error, operation)
}

const OPERATION_SELECT: &str = r#"
SELECT id, client_id, command_id, project_id, binding_id, actor_id,
       requester_kind, automation_principal_id, automation_policy_id,
       automation_policy_epoch, github_bot_identity_id, outbox_event_id,
       github_actor_id, github_actor_login,
       mutation_kind, target_object_id, expected_projection_revision,
       expected_source_version, request_digest, request_payload,
       request_summary, state, attempt_count, retryable,
       reconcile_requested, error_class, error_message,
       result_external_object_id, result_external_number, result_source_url,
       result_source_version, result_summary, response_sha256,
       created_at, updated_at, completed_at
FROM kshift.github_outbound_operation
"#;

#[derive(Clone, sqlx::FromRow)]
struct OperationDbRow {
    id: Uuid,
    client_id: Uuid,
    command_id: Uuid,
    project_id: Uuid,
    binding_id: Uuid,
    actor_id: Uuid,
    requester_kind: String,
    automation_principal_id: Option<Uuid>,
    automation_policy_id: Option<Uuid>,
    automation_policy_epoch: Option<i64>,
    github_bot_identity_id: Option<Uuid>,
    outbox_event_id: Option<Uuid>,
    github_actor_id: Option<i64>,
    github_actor_login: Option<String>,
    mutation_kind: String,
    target_object_id: Option<Uuid>,
    expected_projection_revision: Option<i64>,
    expected_source_version: Option<String>,
    request_digest: Vec<u8>,
    request_payload: Vec<u8>,
    request_summary: serde_json::Value,
    state: String,
    attempt_count: i32,
    retryable: bool,
    reconcile_requested: bool,
    error_class: Option<String>,
    error_message: Option<String>,
    result_external_object_id: Option<String>,
    result_external_number: Option<i64>,
    result_source_url: Option<String>,
    result_source_version: Option<String>,
    result_summary: Option<serde_json::Value>,
    response_sha256: Option<Vec<u8>>,
    created_at: DateTime<Utc>,
    updated_at: DateTime<Utc>,
    completed_at: Option<DateTime<Utc>>,
}

impl TryFrom<OperationDbRow> for GitHubOperation {
    type Error = ApiError;

    fn try_from(row: OperationDbRow) -> Result<Self, Self::Error> {
        let result = match (
            row.result_external_object_id,
            row.result_source_url,
            row.result_source_version,
            row.response_sha256,
        ) {
            (Some(id), Some(url), Some(version), Some(response_sha256)) => {
                Some(GitHubOperationResult {
                    external_object_id: id,
                    external_number: row.result_external_number.map(to_u64).transpose()?,
                    source_url: url,
                    source_version: version,
                    summary: row.result_summary.unwrap_or(serde_json::Value::Null),
                    response_sha256: response_sha256.try_into().map_err(|_| ApiError::Internal)?,
                })
            }
            _ => None,
        };
        Ok(Self {
            id: row.id,
            client_id: row.client_id,
            command_id: row.command_id,
            project_id: row.project_id,
            binding_id: row.binding_id,
            actor_id: row.actor_id,
            github_actor_id: row.github_actor_id,
            github_actor_login: row.github_actor_login,
            kind: parse_kind(&row.mutation_kind)?,
            state: parse_state(&row.state)?,
            target_object_id: row.target_object_id,
            expected_projection_revision: row
                .expected_projection_revision
                .map(to_u64)
                .transpose()?,
            expected_source_version: row.expected_source_version,
            request_summary: row.request_summary,
            attempt_count: u32::try_from(row.attempt_count).unwrap_or_default(),
            retryable: row.retryable,
            reconcile_requested: row.reconcile_requested,
            error_class: parse_error_class(row.error_class.as_deref()),
            error_message: row.error_message,
            result,
            created_at: row.created_at,
            updated_at: row.updated_at,
            completed_at: row.completed_at,
        })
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
