//! Durable handoff into the #292 queue. This worker never calls GitHub's
//! mutation transport and never retries an operation on the provider itself.
use std::time::Duration;

use chrono::{DateTime, Utc};
use contract::v1::SubmitGitHubMutationRequest;
use domain::{
    github_write::DiscussionWritebackEvent,
    integration::{
        GitHubFreshness, GitHubObjectKind, GitHubObjectProjection, GitHubObjectVisibility,
    },
};
use sqlx::FromRow;
use tokio_util::sync::CancellationToken;

use super::*;
use crate::github::{
    write_repository::{self, AutomationOperationAttribution, SubmitOperation},
    GitHubApi,
};

#[derive(FromRow)]
struct Intent {
    event_id: Uuid,
    body: String,
    frozen_request: Option<Vec<u8>>,
    project_id: Uuid,
    binding_id: Uuid,
    discussion_external_id: String,
    actor_id: Uuid,
}

#[derive(FromRow)]
struct Discussion {
    id: Uuid,
    source_version: String,
    payload_digest: Vec<u8>,
    source_url: String,
    last_synced_at: DateTime<Utc>,
}

pub fn spawn(
    pool: PgPool,
    github: GitHubApi,
    freshness: Duration,
    shutdown: CancellationToken,
) -> tokio::task::JoinHandle<()> {
    tokio::spawn(async move {
        let mut interval = tokio::time::interval(Duration::from_secs(1));
        interval.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
        loop {
            tokio::select! {
                _ = shutdown.cancelled() => return,
                _ = interval.tick() => {},
            }
            tokio::select! {
                _ = shutdown.cancelled() => return,
                result = dispatch_once(&pool, &github, freshness) => if let Err(error) = result {
                    tracing::warn!(%error, "workflow Discussion handoff failed");
                },
            }
        }
    })
}

/// Dispatch one durable intent. The lease is only a throttle; if a process
/// dies or times out, the frozen request and GitHub command key fence retries.
pub async fn dispatch_once(
    pool: &PgPool,
    github: &GitHubApi,
    freshness: Duration,
) -> std::result::Result<bool, ApiError> {
    let intent = sqlx::query_as::<_, Intent>(r#"
        WITH due AS (
            SELECT event_id FROM kshift.workflow_writeback
            WHERE operation_id IS NULL AND github_bot_identity_id IS NULL AND next_attempt_at <= now()
            ORDER BY next_attempt_at,event_id FOR UPDATE SKIP LOCKED LIMIT 1
        )
        UPDATE kshift.workflow_writeback w SET next_attempt_at=now()+interval '60 seconds'
        FROM due,kshift.workflow_event e,kshift.workflow_instance i
        WHERE w.event_id=due.event_id AND e.event_id=w.event_id AND i.id=e.workflow_id
        RETURNING w.event_id,w.body,w.frozen_request,i.project_id,i.binding_id,i.discussion_external_id,e.actor_id
    "#).fetch_optional(pool).await.map_err(db)?;
    let Some(intent) = intent else {
        return Ok(false);
    };
    let Some(input) = prepare(pool, &intent, freshness).await? else {
        mark_error(pool, intent.event_id, "target_unavailable").await?;
        return Ok(true);
    };
    let actor = match load_user(pool, intent.actor_id).await {
        Ok(actor) => actor,
        Err(ApiError::Unauthenticated) => {
            mark_error(pool, intent.event_id, "actor_unavailable").await?;
            return Ok(true);
        }
        Err(error) => return Err(error),
    };
    match github.queue_mutation(&actor, input).await {
        Ok(response) => {
            let operation = response.into_inner().operation.ok_or(ApiError::Internal)?;
            sqlx::query("UPDATE kshift.workflow_writeback SET operation_id=$2,last_error_code=NULL WHERE event_id=$1 AND operation_id IS NULL")
                .bind(intent.event_id).bind(id(&operation.operation_id)?).execute(pool).await.map_err(db)?;
        }
        Err(status) => mark_error(pool, intent.event_id, status.code().description()).await?,
    }
    Ok(true)
}

async fn prepare(
    pool: &PgPool,
    intent: &Intent,
    freshness: Duration,
) -> Result<Option<SubmitGitHubMutationRequest>> {
    if let Some(frozen) = &intent.frozen_request {
        return decode(frozen.clone()).map(Some);
    }
    let observed = sqlx::query_as::<_, Discussion>(r#"
        SELECT o.id,o.source_version,o.payload_digest,o.source_url,o.last_synced_at
        FROM kshift.github_external_object o JOIN kshift.github_project_binding b ON o.binding_id=b.id
        JOIN kshift.github_connection c ON b.connection_id=c.id
        WHERE b.project_id=$1 AND b.id=$2 AND b.state='enabled' AND c.state='active'
          AND b.freshness IN ('fresh','stale') AND b.last_success_at >= now()-make_interval(secs => $4::double precision)
          AND o.kind='discussion' AND o.external_object_id=$3 AND o.visibility='visible'
          AND o.freshness IN ('fresh','stale') AND o.last_synced_at >= now()-make_interval(secs => $4::double precision)
    "#).bind(intent.project_id).bind(intent.binding_id).bind(&intent.discussion_external_id).bind(freshness.as_secs_f64()).fetch_optional(pool).await.map_err(db)?;
    let Some(row) = observed else {
        return Ok(None);
    };
    let projection = GitHubObjectProjection {
        id: row.id,
        binding_id: intent.binding_id,
        kind: GitHubObjectKind::Discussion,
        external_object_id: intent.discussion_external_id.clone(),
        parent_external_object_id: None,
        source_version: row.source_version.clone(),
        payload_digest: row
            .payload_digest
            .try_into()
            .map_err(|_| ApiError::Internal)?,
        title: None,
        workflow_state: None,
        author_login: None,
        source_url: row.source_url,
        external_updated_at: None,
        last_synced_at: row.last_synced_at,
        freshness: GitHubFreshness::Fresh,
        metadata: serde_json::Value::Null,
        is_truncated: false,
        visibility: GitHubObjectVisibility::Visible,
        tombstoned_at: None,
    };
    let event = DiscussionWritebackEvent {
        event_id: intent.event_id,
        project_id: intent.project_id,
        binding_id: intent.binding_id,
        discussion_id: row.id,
        expected_source_version: row.source_version,
        body_markdown: intent.body.clone(),
    };
    let plan = event
        .plan(Some(&projection))
        .map_err(|_| ApiError::Internal)?;
    let request = SubmitGitHubMutationRequest::from(plan);
    let frozen: Vec<u8> = sqlx::query_scalar("UPDATE kshift.workflow_writeback SET frozen_request=COALESCE(frozen_request,$2) WHERE event_id=$1 RETURNING frozen_request")
        .bind(intent.event_id).bind(request.encode_to_vec()).fetch_one(pool).await.map_err(db)?;
    decode(frozen).map(Some)
}

async fn mark_error(pool: &PgPool, id: Uuid, code: &str) -> Result<()> {
    sqlx::query("UPDATE kshift.workflow_writeback SET last_error_code=$2 WHERE event_id=$1 AND operation_id IS NULL")
        .bind(id).bind(code).execute(pool).await.map_err(db)?;
    Ok(())
}

#[derive(FromRow)]
struct BotIntent {
    event_id: Uuid,
    body: String,
    frozen_request: Option<Vec<u8>>,
    project_id: Uuid,
    workflow_id: Uuid,
    binding_id: Uuid,
    discussion_external_id: String,
    client_id: Uuid,
    command_id: Uuid,
    command_sha256: Vec<u8>,
    intent_id: Uuid,
    automation_principal_id: Uuid,
    policy_id: Uuid,
    policy_epoch: i64,
    github_bot_identity_id: Uuid,
    service_actor_id: Uuid,
    github_identity: String,
    expected_source_version: String,
}

#[derive(FromRow)]
struct BotDiscussion {
    id: Uuid,
    source_version: String,
    payload_digest: Vec<u8>,
    source_url: String,
    last_synced_at: DateTime<Utc>,
}

/// Spawn the bot-only outbox handoff. It never sends provider traffic; the
/// bot-only GitHubWriteWorker consumes the resulting automation operation.
pub fn spawn_bot(
    pool: PgPool,
    freshness: Duration,
    shutdown: CancellationToken,
) -> tokio::task::JoinHandle<()> {
    tokio::spawn(async move {
        let mut interval = tokio::time::interval(Duration::from_secs(1));
        interval.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
        loop {
            tokio::select! {
                _ = shutdown.cancelled() => return,
                _ = interval.tick() => {}
            }
            tokio::select! {
                _ = shutdown.cancelled() => return,
                result = dispatch_bot_once(&pool, freshness) => if let Err(error) = result {
                    tracing::warn!(%error, "automation bot Discussion handoff failed");
                },
            }
        }
    })
}

/// Claim, revalidate and queue one bot-attributed outbox row.
pub async fn dispatch_bot_once(
    pool: &PgPool,
    freshness: Duration,
) -> std::result::Result<bool, ApiError> {
    let lease_owner = Uuid::new_v4();
    let intent = sqlx::query_as::<_, BotIntent>(
        r#"
        WITH due AS (
            SELECT event_id FROM kshift.workflow_writeback
            WHERE operation_id IS NULL AND github_bot_identity_id IS NOT NULL
              AND next_attempt_at <= now()
              AND (lease_expires_at IS NULL OR lease_expires_at < now())
            ORDER BY next_attempt_at,event_id FOR UPDATE SKIP LOCKED LIMIT 1
        )
        UPDATE kshift.workflow_writeback w
        SET lease_owner=$1, lease_expires_at=now()+interval '60 seconds'
        FROM due,kshift.workflow_event e,kshift.workflow_instance i,
             kshift.workflow_automation_intent ai,kshift.workflow_automation_principal p,
             kshift.workflow_automation_github_identity g
        WHERE w.event_id=due.event_id AND e.event_id=w.event_id AND i.id=e.workflow_id
          AND ai.event_id=e.event_id
          AND ai.principal_id=w.automation_principal_id
          AND ai.policy_id=w.automation_policy_id
          AND ai.policy_epoch=w.automation_policy_epoch
          AND p.id=w.automation_principal_id AND g.id=w.github_bot_identity_id
        RETURNING w.event_id,w.body,w.frozen_request,i.project_id,i.id AS workflow_id,
          i.binding_id,i.discussion_external_id,e.client_id,e.command_id,ai.command_sha256,
          ai.intent_id,w.automation_principal_id,
          w.automation_policy_id AS policy_id,w.automation_policy_epoch AS policy_epoch,
          w.github_bot_identity_id,
          p.service_actor_id,g.github_identity,ai.expected_source_version
    "#,
    )
    .bind(lease_owner)
    .fetch_optional(pool)
    .await
    .map_err(db)?;
    let Some(intent) = intent else {
        return Ok(false);
    };
    match prepare_bot(pool, &intent, freshness).await {
        Ok(request) => {
            let mutation = match request
                .mutation
                .as_ref()
                .ok_or(ApiError::Internal)
                .and_then(|mutation| contract::parse_github_mutation(mutation.clone()))
            {
                Ok(mutation) => mutation,
                Err(error) => return Err(error),
            };
            let client_id = id(&request.client_id)?;
            let command_id = id(&request.command_id)?;
            let payload = serde_json::to_vec(&mutation).map_err(|_| ApiError::Internal)?;
            let attribution = AutomationOperationAttribution {
                principal_id: intent.automation_principal_id,
                policy_id: intent.policy_id,
                policy_epoch: intent.policy_epoch,
                bot_identity_id: intent.github_bot_identity_id,
                outbox_event_id: intent.event_id,
            };
            let operation = match write_repository::submit_operation(
                pool,
                SubmitOperation {
                    client_id,
                    command_id,
                    project_id: intent.project_id,
                    binding_id: intent.binding_id,
                    actor_id: intent.service_actor_id,
                    mutation: &mutation,
                    request_payload: &payload,
                    request_summary: serde_json::json!({
                        "kind": "add_comment",
                        "automation_principal_id": intent.automation_principal_id,
                        "policy_id": intent.policy_id,
                        "policy_epoch": intent.policy_epoch,
                        "github_bot_identity": intent.github_identity,
                        "outbox_event_id": intent.event_id,
                    }),
                    expected_projection_revision: None,
                    expected_source_version: Some(intent.expected_source_version.clone()),
                    target_object_id: mutation.target_object_id(),
                    retention_days: 7,
                    automation: Some(&attribution),
                },
            )
            .await
            {
                Ok(operation) => operation,
                Err(error) => return Err(error),
            };
            sqlx::query("UPDATE kshift.workflow_writeback SET frozen_request=COALESCE(frozen_request,$2),operation_id=$3,last_error_code=NULL,lease_owner=NULL,lease_expires_at=NULL WHERE event_id=$1 AND operation_id IS NULL")
                .bind(intent.event_id)
                .bind(request.encode_to_vec())
                .bind(operation.id)
                .execute(pool)
                .await
                .map_err(db)?;
            audit_bot(
                pool,
                &intent,
                "bot_operation_queued",
                None,
                Some(operation.id),
            )
            .await?;
        }
        Err(error) => {
            let code = match &error {
                ApiError::PermissionDenied => "bot_authorization_denied",
                ApiError::NotFound(_) => "bot_target_unavailable",
                ApiError::FailedPrecondition(_) => "bot_precondition_failed",
                ApiError::Unavailable(_) => "bot_provider_unavailable",
                _ => "bot_handoff_failed",
            };
            mark_bot_error(pool, intent.event_id, code).await?;
            audit_bot(pool, &intent, "bot_handoff_rejected", Some(code), None).await?;
        }
    }
    Ok(true)
}

async fn prepare_bot(
    pool: &PgPool,
    intent: &BotIntent,
    freshness: Duration,
) -> Result<SubmitGitHubMutationRequest> {
    let observed = sqlx::query_as::<_, BotDiscussion>(
        r#"
        SELECT o.id,o.source_version,o.payload_digest,o.source_url,o.last_synced_at
        FROM kshift.github_external_object o
        JOIN kshift.github_project_binding b ON b.id=o.binding_id
        JOIN kshift.github_repository r ON r.id=b.repository_uuid
        JOIN kshift.github_connection c ON c.id=b.connection_id
        JOIN kshift.workflow_automation_policy pol ON pol.id=$3
        JOIN kshift.workflow_automation_principal p ON p.id=pol.principal_id
        JOIN kshift.workflow_automation_github_identity g ON g.id=pol.github_identity_id
        JOIN kshift.workflow_automation_binding_grant grant_row
          ON grant_row.principal_id=p.id AND grant_row.binding_id=pol.binding_id
        WHERE b.project_id=$1 AND b.id=$2 AND pol.binding_id=b.id
          AND pol.mode='enforce' AND pol.epoch=$4
          AND pol.principal_id=$5 AND pol.github_identity_id=$6
          AND pol.id=$3 AND pol.binding_id=b.id
          AND p.active AND p.revoked_at IS NULL
          AND g.active AND g.revoked_at IS NULL AND g.principal_id=p.id
          AND grant_row.revoked_at IS NULL AND grant_row.project_id=b.project_id
          AND b.state='enabled' AND b.freshness='fresh'
          AND b.last_success_at >= now()-make_interval(secs => $7::double precision)
          AND r.allowlisted AND NOT r.archived AND c.state='active'
          AND o.kind='discussion' AND o.external_object_id=$8
          AND o.source_version=$9 AND o.freshness='fresh'
          AND o.visibility='visible' AND NOT o.is_truncated
          AND o.last_synced_at >= now()-make_interval(secs => $7::double precision)
          AND (pol.expires_at IS NULL OR pol.expires_at > now())
    "#,
    )
    .bind(intent.project_id)
    .bind(intent.binding_id)
    .bind(intent.policy_id)
    .bind(intent.policy_epoch)
    .bind(intent.automation_principal_id)
    .bind(intent.github_bot_identity_id)
    .bind(freshness.as_secs_f64())
    .bind(&intent.discussion_external_id)
    .bind(&intent.expected_source_version)
    .fetch_optional(pool)
    .await
    .map_err(db)?
    .ok_or(ApiError::PermissionDenied)?;
    let projection = GitHubObjectProjection {
        id: observed.id,
        binding_id: intent.binding_id,
        kind: GitHubObjectKind::Discussion,
        external_object_id: intent.discussion_external_id.clone(),
        parent_external_object_id: None,
        source_version: observed.source_version.clone(),
        payload_digest: observed
            .payload_digest
            .try_into()
            .map_err(|_| ApiError::Internal)?,
        title: None,
        workflow_state: None,
        author_login: None,
        source_url: observed.source_url,
        external_updated_at: None,
        last_synced_at: observed.last_synced_at,
        freshness: GitHubFreshness::Fresh,
        metadata: serde_json::Value::Null,
        is_truncated: false,
        visibility: GitHubObjectVisibility::Visible,
        tombstoned_at: None,
    };
    let event = DiscussionWritebackEvent {
        event_id: intent.event_id,
        project_id: intent.project_id,
        binding_id: intent.binding_id,
        discussion_id: observed.id,
        expected_source_version: intent.expected_source_version.clone(),
        body_markdown: intent.body.clone(),
    };
    let required = SubmitGitHubMutationRequest::from(
        event
            .plan(Some(&projection))
            .map_err(|_| ApiError::FailedPrecondition("bot_writeback_plan_denied".into()))?,
    );
    if let Some(frozen) = &intent.frozen_request {
        let existing = decode::<SubmitGitHubMutationRequest>(frozen.clone())?;
        if existing.encode_to_vec() != required.encode_to_vec() {
            return Err(ApiError::AlreadyExists(
                "automation_bot_frozen_request_collision".into(),
            ));
        }
    }
    Ok(required)
}

async fn audit_bot(
    pool: &PgPool,
    intent: &BotIntent,
    outcome: &str,
    error_code: Option<&str>,
    operation_id: Option<Uuid>,
) -> Result<()> {
    sqlx::query("INSERT INTO kshift.workflow_automation_audit(id,project_id,workflow_id,principal_id,policy_id,policy_epoch,client_id,command_id,command_sha256,intent_id,binding_id,github_bot_identity,event_id,outbox_event_id,operation,outcome,error_code,operation_id) VALUES($1,$2,$3,$4,$5,$6,$7,$8,$9,$10,$11,$12,$13,$14,$15,$16,$17,$18)")
        .bind(Uuid::new_v4())
        .bind(intent.project_id)
        .bind(intent.workflow_id)
        .bind(intent.automation_principal_id)
        .bind(intent.policy_id)
        .bind(intent.policy_epoch)
        .bind(intent.client_id)
        .bind(intent.command_id)
        .bind(intent.command_sha256.as_slice())
        .bind(intent.intent_id)
        .bind(intent.binding_id)
        .bind(&intent.github_identity)
        .bind(intent.event_id)
        .bind(intent.event_id)
        .bind("bot_delivery")
        .bind(outcome)
        .bind(error_code)
        .bind(operation_id)
        .execute(pool)
        .await
        .map_err(db)?;
    Ok(())
}

async fn mark_bot_error(pool: &PgPool, event_id: Uuid, code: &str) -> Result<()> {
    sqlx::query("UPDATE kshift.workflow_writeback SET last_error_code=$2,next_attempt_at=now()+interval '60 seconds',lease_owner=NULL,lease_expires_at=NULL WHERE event_id=$1 AND operation_id IS NULL")
        .bind(event_id)
        .bind(code)
        .execute(pool)
        .await
        .map_err(db)?;
    Ok(())
}
