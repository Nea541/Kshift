use std::time::Duration;

use sqlx::PgPool;
use tokio_util::sync::CancellationToken;

pub fn spawn(pool: PgPool, shutdown: CancellationToken) -> tokio::task::JoinHandle<()> {
    tokio::spawn(async move {
        let mut interval = tokio::time::interval(Duration::from_secs(60 * 60));
        interval.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
        loop {
            tokio::select! {
                _ = shutdown.cancelled() => return,
                _ = interval.tick() => {
                    match cleanup_counts(&pool).await {
                        Ok(counts) if counts.total() > 0 => {
                            tracing::info!(
                                audit_revisions_backfilled = counts.audit_revisions,
                                expired_events = counts.events,
                                expired_commands = counts.commands,
                                expired_github_events = counts.github_events,
                                expired_github_deliveries = counts.github_deliveries,
                                expired_github_runs = counts.github_runs,
                                expired_github_sources = counts.github_sources,
                                expired_github_operation_events = counts.github_operation_events,
                                purged_github_operation_payloads = counts.github_operation_payloads,
                                expired_github_operation_attempts = counts.github_operation_attempts,
                                "expired synchronization history removed"
                            );
                        }
                        Ok(_) => {}
                        Err(error) => {
                            tracing::warn!(error = %error, "retention cleanup failed");
                        }
                    }
                }
            }
        }
    })
}

struct CleanupCounts {
    audit_revisions: u64,
    events: u64,
    commands: u64,
    github_events: u64,
    github_deliveries: u64,
    github_runs: u64,
    github_sources: u64,
    github_operation_events: u64,
    github_operation_payloads: u64,
    github_operation_attempts: u64,
}

impl CleanupCounts {
    fn total(&self) -> u64 {
        self.audit_revisions
            + self.events
            + self.commands
            + self.github_events
            + self.github_deliveries
            + self.github_runs
            + self.github_sources
            + self.github_operation_events
            + self.github_operation_payloads
            + self.github_operation_attempts
    }
}

/// Run all retention cleanup and persist recoverable audit revisions before
/// deleting their outbox rows. Returns after the transaction commits.
pub async fn cleanup(pool: &PgPool) -> anyhow::Result<()> {
    cleanup_counts(pool).await.map(|_| ())
}

async fn cleanup_counts(pool: &PgPool) -> anyhow::Result<CleanupCounts> {
    let mut tx = pool.begin().await?;
    let audit_revisions = sqlx::query(
        r#"
        UPDATE kshift.audit_log a
        SET project_revision = e.revision
        FROM kshift.change_event e
        WHERE a.project_revision IS NULL
          AND e.project_id = a.project_id
          AND e.command_id = a.command_id
          AND e.expires_at <= now()
        "#,
    )
    .execute(&mut *tx)
    .await?
    .rows_affected();
    let events = sqlx::query("DELETE FROM kshift.change_event WHERE expires_at <= now()")
        .execute(&mut *tx)
        .await?
        .rows_affected();
    let commands = sqlx::query("DELETE FROM kshift.command_result WHERE expires_at <= now()")
        .execute(&mut *tx)
        .await?
        .rows_affected();
    let github_events =
        sqlx::query("DELETE FROM kshift.github_projection_event WHERE expires_at <= now()")
            .execute(&mut *tx)
            .await?
            .rows_affected();
    let mut github_deliveries = sqlx::query(
        "DELETE FROM kshift.github_delivery WHERE processed_at < now() - interval '365 days' OR (processed_at IS NULL AND received_at < now() - interval '365 days')",
    )
    .execute(&mut *tx)
    .await?
    .rows_affected();
    github_deliveries += sqlx::query(
        "DELETE FROM kshift.github_fact_invalidation WHERE invalidated_at < now() - interval '365 days'",
    )
    .execute(&mut *tx)
    .await?
    .rows_affected();
    let github_runs = sqlx::query(
        "DELETE FROM kshift.github_sync_run WHERE finished_at < now() - interval '30 days'",
    )
    .execute(&mut *tx)
    .await?
    .rows_affected();
    let github_sources = sqlx::query(
        "DELETE FROM kshift.github_source_document d USING kshift.github_external_object o, kshift.github_project_binding b WHERE d.object_id = o.id AND o.binding_id = b.id AND b.state = 'disabled' AND d.fetched_at < now() - interval '30 days'",
    )
    .execute(&mut *tx)
    .await?
    .rows_affected()
        + sqlx::query(
            "DELETE FROM kshift.github_source_comment c USING kshift.github_project_binding b WHERE c.binding_id = b.id AND b.state = 'disabled' AND c.fetched_at < now() - interval '30 days'",
        )
        .execute(&mut *tx)
        .await?
        .rows_affected();
    let github_operation_events =
        sqlx::query("DELETE FROM kshift.github_operation_event WHERE expires_at <= now()")
            .execute(&mut *tx)
            .await?
            .rows_affected();
    let github_operation_payloads = sqlx::query(
        "UPDATE kshift.github_outbound_operation SET request_payload = ''::bytea WHERE payload_expires_at <= now() AND state IN ('confirmed', 'failed') AND octet_length(request_payload) > 0",
    )
    .execute(&mut *tx)
    .await?
    .rows_affected();
    let github_operation_attempts = sqlx::query(
        "DELETE FROM kshift.github_outbound_attempt a USING kshift.github_outbound_operation o WHERE a.operation_id = o.id AND o.state IN ('confirmed', 'failed') AND a.finished_at < now() - interval '30 days'",
    )
    .execute(&mut *tx)
    .await?
    .rows_affected();
    tx.commit().await?;
    Ok(CleanupCounts {
        audit_revisions,
        events,
        commands,
        github_events,
        github_deliveries,
        github_runs,
        github_sources,
        github_operation_events,
        github_operation_payloads,
        github_operation_attempts,
    })
}
