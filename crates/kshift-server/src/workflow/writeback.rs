//! Durable handoff into the #292 queue. This worker never calls GitHub's
//! mutation transport and never retries an operation on the provider itself.
use std::time::Duration;

use chrono::{DateTime, Utc};
use domain::{
    github_write::DiscussionWritebackEvent,
    integration::{
        GitHubFreshness, GitHubObjectKind, GitHubObjectProjection, GitHubObjectVisibility,
    },
};
use sqlx::FromRow;
use tokio_util::sync::CancellationToken;

use super::*;
use crate::github::GitHubApi;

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
