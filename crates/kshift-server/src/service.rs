mod schedule;
mod workspace;

pub use workspace::ensure_personal_workspace;

use std::{
    collections::{BTreeMap, HashMap},
    pin::Pin,
    sync::{Arc, Mutex},
    time::Duration,
};

use chrono::{DateTime, NaiveDate, Utc};
use contract::{
    change_event_to_proto, collapse_change_event, parse_execute_command,
    parse_execute_plan_depth_command, parse_execute_workspace_command, plan_actor_role_to_proto,
    plan_command_response_to_proto, plan_depth_snapshot_to_proto, plan_error_to_api,
    plan_report_to_proto, project_snapshot_to_proto, project_to_proto, reset_reason_to_string, v1,
    workspace_command_result_to_proto, workspace_role_to_proto, workspace_snapshot_to_proto,
    workspace_to_proto, ApiError, ParsedCommand, MAX_EVENT_BYTES,
};
use domain::{
    Change, ChangeEvent, Command, ProjectAccess, ProjectAuditEntry, ProjectMember, ProjectRole,
    ProjectSnapshot, ResetReason, Task, TaskPatch, TaskPriority, TaskStatus, WorkspaceAccess,
    WorkspaceRole, SCHEMA_VERSION,
};
use futures_util::{Stream, StreamExt};
use kshift_core::{
    PlanActorRole, PlanCommandEnvelope, PlanDepthSnapshot, PlanDepthStore, PlanHistoryEntry,
    PlanProject, PlanTask, PlanTaskReschedule, ProjectOverviewProjection, ReportRange,
    TaskDependency, TaskHistoryProjection, TaskSummaryProjection, PLAN_SCHEMA_VERSION,
};
use prost::Message;
use sha2::{Digest, Sha256};
use sqlx::{PgPool, Postgres, Transaction};
use tokio::sync::{broadcast, mpsc, Semaphore};
use tokio_stream::wrappers::ReceiverStream;
use tokio_util::sync::CancellationToken;
use tonic::{Request, Response, Status};
use tracing::Instrument;
use uuid::Uuid;

use crate::{
    access,
    auth::{load_user, AuthenticatedUser, TokenAuthenticator},
    config::{ApiLimits, ApiTimeouts},
    core_api::{
        run_with_context, CommandOutcome, CoreApi, CoreCommandRequest, CoreError,
        CoreWorkspaceCommandRequest, ExecutionContext, PlanCommandOutcome,
        PlanLinkedExecuteOutcome, PlanLinkedExecuteRequest, PlanLinkedPreview,
        PlanLinkedPreviewRequest, PlanPredictionsOutcome, PlanPredictionsRequest,
        PlanReportRequest, PlanRollbackRequest, PlanSnapshotOutcome, PlanTaskRescheduleRequest,
        PlanTaskStatusRequest, TaskSummaryRead, WorkspaceListOutcome, WorkspaceProjectsOutcome,
    },
    core_watch_api::{
        CoreWatchApi, CoreWatchEvent, CoreWatchRequest, CoreWatchReset, CoreWatchStream,
    },
    notifications::{NotificationHub, NOTIFICATION_CHANNEL},
};

const IDEMPOTENCY_RETENTION_DAYS: i32 = 7;
const MAX_AUDIT_ENTRIES: i64 = 100;
const TASK_SUMMARY_CACHE_ENTRIES: usize = 4_096;
const TASK_HISTORY_CACHE_ENTRIES: usize = 4_096;
const TASK_SUMMARY_CACHE_BYTES: usize = 16 * 1024 * 1024;
const TASK_HISTORY_CACHE_BYTES: usize = 32 * 1024 * 1024;

#[derive(Clone, Debug)]
pub struct ApiSettings {
    pub limits: ApiLimits,
    pub timeouts: ApiTimeouts,
    pub heartbeat_interval: Duration,
    pub event_batch_size: i64,
    pub event_channel_capacity: usize,
    pub retention_days: i32,
}

#[derive(Clone)]
pub struct KshiftApi {
    inner: Arc<ApiInner>,
}

struct ApiInner {
    pool: PgPool,
    preview_key: [u8; 32],
    auth: TokenAuthenticator,
    notifications: NotificationHub,
    settings: ApiSettings,
    shutdown: CancellationToken,
    rpc_slots: Arc<Semaphore>,
    write_slots: Arc<Semaphore>,
    stream_slots: Arc<Semaphore>,
    user_streams: tokio::sync::Mutex<HashMap<Uuid, Arc<Semaphore>>>,
    read_cache: Mutex<RuntimeReadCache>,
}

#[derive(Clone)]
struct CachedTaskSummary {
    revision: u64,
    task: TaskSummaryProjection,
    generation: u64,
    weight_bytes: usize,
}

#[derive(Clone)]
struct CachedTaskHistory {
    revision: u64,
    entries: Arc<Vec<ProjectAuditEntry>>,
    generation: u64,
    weight_bytes: usize,
}

#[derive(Clone, Copy)]
struct CachePolicy {
    max_entries: usize,
    max_bytes: usize,
}

struct RuntimeReadCache {
    task_summaries: HashMap<(Uuid, Uuid), CachedTaskSummary>,
    task_history: HashMap<(Uuid, Uuid), CachedTaskHistory>,
    task_summary_policy: CachePolicy,
    task_history_policy: CachePolicy,
    task_summary_bytes: usize,
    task_history_bytes: usize,
    generation: u64,
}

impl Default for RuntimeReadCache {
    fn default() -> Self {
        Self {
            task_summaries: HashMap::new(),
            task_history: HashMap::new(),
            task_summary_policy: CachePolicy {
                max_entries: TASK_SUMMARY_CACHE_ENTRIES,
                max_bytes: TASK_SUMMARY_CACHE_BYTES,
            },
            task_history_policy: CachePolicy {
                max_entries: TASK_HISTORY_CACHE_ENTRIES,
                max_bytes: TASK_HISTORY_CACHE_BYTES,
            },
            task_summary_bytes: 0,
            task_history_bytes: 0,
            generation: 0,
        }
    }
}

impl RuntimeReadCache {
    fn next_generation(&mut self) -> u64 {
        self.generation = self.generation.wrapping_add(1);
        self.generation
    }

    fn get_task_summary(
        &mut self,
        project_id: Uuid,
        task_id: Uuid,
        revision: u64,
    ) -> Option<TaskSummaryProjection> {
        let generation = self.next_generation();
        let entry = self.task_summaries.get_mut(&(project_id, task_id))?;
        if entry.revision != revision {
            return None;
        }
        entry.generation = generation;
        Some(entry.task.clone())
    }

    fn insert_task_summary(
        &mut self,
        project_id: Uuid,
        task_id: Uuid,
        revision: u64,
        task: &TaskSummaryProjection,
    ) {
        let key = (project_id, task_id);
        if let Some(previous) = self.task_summaries.remove(&key) {
            self.task_summary_bytes = self
                .task_summary_bytes
                .saturating_sub(previous.weight_bytes);
        }
        let weight_bytes = task_summary_cache_weight(task);
        if self.task_summary_policy.max_entries == 0
            || self.task_summary_policy.max_bytes == 0
            || weight_bytes > self.task_summary_policy.max_bytes
        {
            return;
        }
        while !self.task_summaries.is_empty()
            && (self.task_summaries.len() >= self.task_summary_policy.max_entries
                || self.task_summary_bytes.saturating_add(weight_bytes)
                    > self.task_summary_policy.max_bytes)
        {
            let Some(oldest) = self
                .task_summaries
                .iter()
                .min_by_key(|(_, value)| value.generation)
                .map(|(key, _)| *key)
            else {
                break;
            };
            if let Some(removed) = self.task_summaries.remove(&oldest) {
                self.task_summary_bytes =
                    self.task_summary_bytes.saturating_sub(removed.weight_bytes);
            }
        }
        let generation = self.next_generation();
        self.task_summary_bytes = self.task_summary_bytes.saturating_add(weight_bytes);
        self.task_summaries.insert(
            key,
            CachedTaskSummary {
                revision,
                task: task.clone(),
                generation,
                weight_bytes,
            },
        );
    }

    fn get_task_history(
        &mut self,
        project_id: Uuid,
        task_id: Uuid,
        revision: u64,
    ) -> Option<Arc<Vec<ProjectAuditEntry>>> {
        let generation = self.next_generation();
        let entry = self.task_history.get_mut(&(project_id, task_id))?;
        if entry.revision != revision {
            return None;
        }
        entry.generation = generation;
        Some(entry.entries.clone())
    }

    fn insert_task_history(
        &mut self,
        project_id: Uuid,
        task_id: Uuid,
        revision: u64,
        entries: Vec<ProjectAuditEntry>,
    ) -> Arc<Vec<ProjectAuditEntry>> {
        let key = (project_id, task_id);
        if let Some(previous) = self.task_history.remove(&key) {
            self.task_history_bytes = self
                .task_history_bytes
                .saturating_sub(previous.weight_bytes);
        }
        let weight_bytes = task_history_cache_weight(&entries, entries.capacity());
        let entries = Arc::new(entries);
        if self.task_history_policy.max_entries == 0
            || self.task_history_policy.max_bytes == 0
            || weight_bytes > self.task_history_policy.max_bytes
        {
            return entries;
        }
        while !self.task_history.is_empty()
            && (self.task_history.len() >= self.task_history_policy.max_entries
                || self.task_history_bytes.saturating_add(weight_bytes)
                    > self.task_history_policy.max_bytes)
        {
            let Some(oldest) = self
                .task_history
                .iter()
                .min_by_key(|(_, value)| value.generation)
                .map(|(key, _)| *key)
            else {
                break;
            };
            if let Some(removed) = self.task_history.remove(&oldest) {
                self.task_history_bytes =
                    self.task_history_bytes.saturating_sub(removed.weight_bytes);
            }
        }
        let generation = self.next_generation();
        self.task_history_bytes = self.task_history_bytes.saturating_add(weight_bytes);
        self.task_history.insert(
            key,
            CachedTaskHistory {
                revision,
                entries: entries.clone(),
                generation,
                weight_bytes,
            },
        );
        entries
    }
}

impl KshiftApi {
    pub fn new(
        pool: PgPool,
        auth: TokenAuthenticator,
        notifications: NotificationHub,
        settings: ApiSettings,
        shutdown: CancellationToken,
    ) -> Self {
        Self {
            inner: Arc::new(ApiInner {
                preview_key: Sha256::digest(
                    [
                        Uuid::new_v4().as_bytes().as_slice(),
                        Uuid::new_v4().as_bytes().as_slice(),
                    ]
                    .concat(),
                )
                .into(),
                pool,
                auth,
                notifications,
                rpc_slots: Arc::new(Semaphore::new(settings.limits.unary_rpc)),
                write_slots: Arc::new(Semaphore::new(settings.limits.write_transactions)),
                stream_slots: Arc::new(Semaphore::new(settings.limits.event_streams)),
                user_streams: tokio::sync::Mutex::new(HashMap::new()),
                read_cache: Mutex::new(RuntimeReadCache::default()),
                settings,
                shutdown,
            }),
        }
    }

    pub fn pool(&self) -> &PgPool {
        &self.inner.pool
    }

    async fn authenticate<T>(&self, request: &Request<T>) -> Result<AuthenticatedUser, ApiError> {
        let user_id = self.inner.auth.authenticate_metadata(request.metadata())?;
        load_user(&self.inner.pool, user_id).await
    }

    async fn acquire_rpc_slot(&self) -> Result<tokio::sync::OwnedSemaphorePermit, ApiError> {
        self.inner
            .rpc_slots
            .clone()
            .try_acquire_owned()
            .map_err(|_| ApiError::ResourceExhausted("RPC concurrency limit reached".to_owned()))
    }

    async fn acquire_stream_slot(&self) -> Result<tokio::sync::OwnedSemaphorePermit, ApiError> {
        self.inner
            .stream_slots
            .clone()
            .try_acquire_owned()
            .map_err(|_| {
                ApiError::ResourceExhausted("event stream concurrency limit reached".to_owned())
            })
    }

    async fn acquire_user_stream_slot(
        &self,
        user_id: Uuid,
    ) -> Result<tokio::sync::OwnedSemaphorePermit, ApiError> {
        let semaphore = {
            let mut streams = self.inner.user_streams.lock().await;
            streams
                .entry(user_id)
                .or_insert_with(|| {
                    Arc::new(Semaphore::new(self.inner.settings.limits.streams_per_user))
                })
                .clone()
        };
        semaphore.try_acquire_owned().map_err(|_| {
            ApiError::ResourceExhausted("client event stream limit reached".to_owned())
        })
    }

    async fn snapshot(
        &self,
        actor: &AuthenticatedUser,
        project_id: Uuid,
    ) -> Result<ProjectSnapshot, ApiError> {
        let mut tx = self
            .inner
            .pool
            .begin()
            .await
            .map_err(|error| database_error(error, "begin snapshot transaction"))?;
        sqlx::query("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")
            .execute(&mut *tx)
            .await
            .map_err(|error| database_error(error, "configure snapshot transaction"))?;

        let access = load_authorized_project(&mut tx, actor, project_id, false).await?;
        let members = load_project_members(&mut tx, project_id).await?;
        let tasks = load_project_tasks(&mut tx, project_id).await?;
        let audit = load_project_audit(&mut tx, project_id).await?;
        tx.commit()
            .await
            .map_err(|error| database_error(error, "commit snapshot transaction"))?;

        Ok(ProjectSnapshot {
            project: access.project.try_into_domain()?,
            members,
            tasks,
            audit,
            generated_at: Utc::now(),
        })
    }

    async fn compact_project_overview(
        &self,
        actor: &AuthenticatedUser,
        project_id: Uuid,
    ) -> Result<ProjectOverviewProjection, ApiError> {
        // One read-only statement gives authorization, project metadata, and counts
        // the same PostgreSQL snapshot without transaction-control round trips.
        let row = sqlx::query_as::<_, ProjectOverviewDbRow>(
            r#"
            SELECT p.id, p.workspace_id, p.name, p.time_zone, p.current_revision,
                   p.created_at, p.updated_at, pm.role,
                   c.member_count, c.task_count, c.todo_count, c.in_progress_count,
                   c.blocked_count, c.done_count, c.none_priority_count,
                   c.low_priority_count, c.medium_priority_count, c.high_priority_count,
                   c.urgent_priority_count
            FROM kshift.project p
            JOIN kshift.project_member pm ON pm.project_id = p.id
            JOIN kshift.workspace_member wm
              ON wm.workspace_id = p.workspace_id
             AND wm.user_id = pm.user_id
            JOIN kshift.app_user u ON u.id = pm.user_id AND u.is_active = true
            CROSS JOIN LATERAL (
                SELECT
                    (SELECT COUNT(*) FROM kshift.project_member WHERE project_id = p.id) AS member_count,
                    COUNT(*) AS task_count,
                    COUNT(*) FILTER (WHERE status = 'todo') AS todo_count,
                    COUNT(*) FILTER (WHERE status = 'in_progress') AS in_progress_count,
                    COUNT(*) FILTER (WHERE status = 'blocked') AS blocked_count,
                    COUNT(*) FILTER (WHERE status = 'done') AS done_count,
                    COUNT(*) FILTER (WHERE priority = 1) AS none_priority_count,
                    COUNT(*) FILTER (WHERE priority = 2) AS low_priority_count,
                    COUNT(*) FILTER (WHERE priority = 3) AS medium_priority_count,
                    COUNT(*) FILTER (WHERE priority = 4) AS high_priority_count,
                    COUNT(*) FILTER (WHERE priority = 5) AS urgent_priority_count
                FROM kshift.task
                WHERE project_id = p.id AND deleted_at IS NULL
            ) c
            WHERE p.id = $1 AND pm.user_id = $2
            "#,
        )
        .bind(project_id)
        .bind(actor.id)
        .fetch_optional(&self.inner.pool)
        .await
        .map_err(|error| database_error(error, "load project overview"))?
        .ok_or(ApiError::PermissionDenied)?;

        role_from_db(row.role.as_deref().ok_or(ApiError::Internal)?)?;
        row.into_projection(Utc::now())
    }

    async fn project_read_revision(
        &self,
        actor: &AuthenticatedUser,
        project_id: Uuid,
    ) -> Result<u64, ApiError> {
        let current_revision = sqlx::query_scalar::<_, i64>(
            r#"
            SELECT p.current_revision
            FROM kshift.project p
            JOIN kshift.project_member pm ON pm.project_id = p.id
            JOIN kshift.workspace_member wm
              ON wm.workspace_id = p.workspace_id
             AND wm.user_id = pm.user_id
            JOIN kshift.app_user u ON u.id = pm.user_id AND u.is_active = true
            WHERE p.id = $1 AND pm.user_id = $2
            "#,
        )
        .bind(project_id)
        .bind(actor.id)
        .fetch_optional(&self.inner.pool)
        .await
        .map_err(|error| database_error(error, "load project read revision"))?
        .ok_or(ApiError::PermissionDenied)?;
        u64::try_from(current_revision).map_err(|_| ApiError::Internal)
    }

    fn cached_task_summary(
        &self,
        project_id: Uuid,
        task_id: Uuid,
        revision: u64,
    ) -> Option<TaskSummaryProjection> {
        self.inner
            .read_cache
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
            .get_task_summary(project_id, task_id, revision)
    }

    fn cache_task_summary(
        &self,
        project_id: Uuid,
        task_id: Uuid,
        revision: u64,
        task: &TaskSummaryProjection,
    ) {
        self.inner
            .read_cache
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
            .insert_task_summary(project_id, task_id, revision, task);
    }

    fn cached_task_history(
        &self,
        project_id: Uuid,
        task_id: Uuid,
        revision: u64,
    ) -> Option<Arc<Vec<ProjectAuditEntry>>> {
        self.inner
            .read_cache
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
            .get_task_history(project_id, task_id, revision)
    }

    fn cache_task_history(
        &self,
        project_id: Uuid,
        task_id: Uuid,
        revision: u64,
        entries: Vec<ProjectAuditEntry>,
    ) -> Arc<Vec<ProjectAuditEntry>> {
        self.inner
            .read_cache
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
            .insert_task_history(project_id, task_id, revision, entries)
    }

    async fn compact_task_summary(
        &self,
        actor: &AuthenticatedUser,
        project_id: Uuid,
        task_id: Uuid,
    ) -> Result<TaskSummaryRead, ApiError> {
        // Keep authorization, project revision, selected task fields, and both
        // relation arrays in one PostgreSQL snapshot. This deliberately avoids
        // loading the project's task set and audit stream for a point read.
        let revision = self.project_read_revision(actor, project_id).await?;
        if let Some(task) = self.cached_task_summary(project_id, task_id, revision) {
            return Ok(TaskSummaryRead { revision, task });
        }

        let member_query = r#"
            SELECT p.current_revision,
                   t.id, t.title, t.status, t.priority,
                   COALESCE(a.assignee_ids, ARRAY[]::uuid[]) AS assignee_ids,
                   t.planned_on, t.starts_on, t.due_on, t.parent_task_id,
                   COALESCE(d.dependency_task_ids, ARRAY[]::uuid[]) AS dependency_task_ids,
                   t.version, t.time_block_start_minute, t.time_block_duration_minutes,
                   t.reminder_minutes_before, t.repeat_rule, t.travel_minutes_before
            FROM kshift.project p
            JOIN kshift.project_member pm ON pm.project_id = p.id
            JOIN kshift.workspace_member wm
              ON wm.workspace_id = p.workspace_id
             AND wm.user_id = pm.user_id
            JOIN kshift.app_user u ON u.id = pm.user_id AND u.is_active = true
            LEFT JOIN LATERAL (
                SELECT id, title, status, priority, planned_on, starts_on, due_on,
                       parent_task_id, version, time_block_start_minute,
                       time_block_duration_minutes, reminder_minutes_before,
                       repeat_rule, travel_minutes_before
                FROM kshift.task
                WHERE project_id = p.id AND id = $2 AND deleted_at IS NULL
            ) t ON TRUE
            LEFT JOIN LATERAL (
                SELECT ARRAY_AGG(user_id ORDER BY user_id) AS assignee_ids
                FROM kshift.task_assignee
                WHERE task_id = t.id
            ) a ON TRUE
            LEFT JOIN LATERAL (
                SELECT ARRAY_AGG(depends_on_task_id ORDER BY depends_on_task_id)
                           AS dependency_task_ids
                FROM kshift.task_dependency
                WHERE task_id = t.id
            ) d ON TRUE
            WHERE p.id = $1 AND pm.user_id = $3
        "#;
        let row = sqlx::query_as::<_, TaskSummaryDbRow>(member_query)
            .bind(project_id)
            .bind(task_id)
            .bind(actor.id)
            .fetch_optional(&self.inner.pool)
            .await
            .map_err(|error| database_error(error, "load compact task summary"))?
            .ok_or(ApiError::PermissionDenied)?;
        let read = row.into_read(task_id)?;
        self.cache_task_summary(project_id, task_id, read.revision, &read.task);
        Ok(read)
    }

    async fn compact_task_history(
        &self,
        actor: &AuthenticatedUser,
        project_id: Uuid,
        task_id: Uuid,
    ) -> Result<TaskHistoryProjection, ApiError> {
        // The project revision is the cache generation. Every supported write
        // that changes task readability advances it, so an exact-revision entry
        // remains immutable and fresh.
        let revision = self.project_read_revision(actor, project_id).await?;
        if let Some(entries) = self.cached_task_history(project_id, task_id, revision) {
            return Ok(TaskHistoryProjection {
                project_id,
                revision,
                task_id,
                entries: entries.as_ref().clone(),
            });
        }

        // A cold read obtains revision, task existence, and the latest 100
        // project audit rows from one PostgreSQL statement snapshot. This keeps
        // the upper audit bound and task visibility atomic under concurrent
        // writes.
        let (snapshot_revision, task_exists, entries) = self
            .load_task_history_snapshot(actor, project_id, task_id)
            .await?;
        if !task_exists {
            return Err(task_not_found(task_id));
        }
        let entries = self.cache_task_history(project_id, task_id, snapshot_revision, entries);
        Ok(TaskHistoryProjection {
            project_id,
            revision: snapshot_revision,
            task_id,
            entries: entries.as_ref().clone(),
        })
    }

    async fn load_task_history_snapshot(
        &self,
        actor: &AuthenticatedUser,
        project_id: Uuid,
        task_id: Uuid,
    ) -> Result<(u64, bool, Vec<ProjectAuditEntry>), ApiError> {
        let rows = sqlx::query_as::<_, TaskHistorySnapshotDbRow>(
            r#"
            WITH current_project AS (
                SELECT p.id, p.current_revision
                FROM kshift.project p
                WHERE p.id = $1
                  AND (
                      EXISTS (
                          SELECT 1
                          FROM kshift.project_member pm
                          JOIN kshift.workspace_member wm
                            ON wm.workspace_id = p.workspace_id
                           AND wm.user_id = pm.user_id
                          JOIN kshift.app_user u ON u.id = pm.user_id
                          WHERE pm.project_id = p.id
                            AND pm.user_id = $4
                            AND u.is_active = true
                      )
                  )
            ),
            recent_audit AS MATERIALIZED (
                SELECT a.id, COALESCE(a.project_revision, e.revision) AS revision,
                       a.actor_id, a.command_name, a.entity_type, a.entity_id,
                       a.summary_label AS label, a.occurred_at
                FROM kshift.audit_log a
                LEFT JOIN kshift.change_event e
                  ON a.project_revision IS NULL
                 AND e.project_id = a.project_id
                 AND e.command_id = a.command_id
                WHERE a.project_id = $1
                ORDER BY a.occurred_at DESC, a.id DESC
                LIMIT $3
            )
            SELECT p.current_revision,
                   EXISTS (
                       SELECT 1 FROM kshift.task t
                       WHERE t.project_id = p.id AND t.id = $2 AND t.deleted_at IS NULL
                   ) AS task_exists,
                   a.id AS audit_id, a.revision AS audit_revision,
                   a.actor_id AS audit_actor_id, a.command_name AS audit_command_name,
                   a.entity_type AS audit_entity_type, a.entity_id AS audit_entity_id,
                   a.label AS audit_label, a.occurred_at AS audit_occurred_at
            FROM current_project p
            LEFT JOIN recent_audit a
              ON a.entity_type = 'task' AND a.entity_id = $2
            ORDER BY a.occurred_at, a.id
            "#,
        )
        .bind(project_id)
        .bind(task_id)
        .bind(MAX_AUDIT_ENTRIES)
        .bind(actor.id)
        .fetch_all(&self.inner.pool)
        .await
        .map_err(|error| database_error(error, "load task history snapshot"))?;
        if rows.is_empty() {
            return Err(ApiError::PermissionDenied);
        }
        let revision = u64::try_from(rows[0].current_revision).map_err(|_| ApiError::Internal)?;
        let task_exists = rows[0].task_exists;
        let mut entries = Vec::new();
        for row in rows {
            if let Some(entry) = row.into_audit_entry(task_id)? {
                entries.push(entry);
            }
        }
        Ok((revision, task_exists, entries))
    }

    async fn execute_transaction(
        &self,
        actor: &AuthenticatedUser,
        parsed: &ParsedCommand,
        request_id: Uuid,
    ) -> Result<v1::ExecuteCommandResponse, ApiError> {
        let mut tx = self
            .inner
            .pool
            .begin()
            .await
            .map_err(|error| database_error(error, "begin command transaction"))?;
        lock_command_key(
            &mut tx,
            parsed.envelope.client_id,
            parsed.envelope.command_id,
        )
        .await?;

        if let Some(existing) = load_existing_result(
            &mut tx,
            parsed.envelope.client_id,
            parsed.envelope.command_id,
        )
        .await?
        {
            validate_replay(actor, parsed, &existing)?;
            authorize_for_replay(
                &mut tx,
                actor,
                parsed.envelope.project_id,
                &parsed.envelope.command,
            )
            .await?;
            let response = v1::ExecuteCommandResponse::decode(existing.response_payload.as_slice())
                .map_err(|error| {
                    tracing::error!(
                        request_id = %request_id,
                        error = %error,
                        "stored command response is invalid"
                    );
                    ApiError::Internal
                })?;
            tx.rollback()
                .await
                .map_err(|error| database_error(error, "finish idempotent replay"))?;
            return Ok(response);
        }

        let retention_days = self.inner.settings.retention_days;
        let event = match &parsed.envelope.command {
            Command::CreateProject {
                name,
                time_zone,
                workspace_id,
            } => {
                create_project(
                    &mut tx,
                    actor,
                    parsed,
                    name,
                    time_zone,
                    *workspace_id,
                    retention_days,
                )
                .await?
            }
            Command::AddProjectMember { user_id, role } => {
                add_project_member(
                    &mut tx,
                    actor,
                    parsed,
                    *user_id,
                    *role,
                    request_id,
                    retention_days,
                )
                .await?
            }
            Command::CreateTask {
                task_id,
                title,
                description_markdown,
                status,
                priority,
                assignee_ids,
                planned_on,
                starts_on,
                due_on,
                tags,
                parent_task_id,
                dependency_task_ids,
                time_block,
                reminder_minutes_before,
                repeat_rule,
                travel_minutes_before,
            } => {
                create_task(
                    &mut tx,
                    actor,
                    parsed,
                    TaskDraft {
                        task_id: *task_id,
                        title,
                        description_markdown,
                        status: *status,
                        priority: *priority,
                        assignee_ids,
                        planned_on: *planned_on,
                        starts_on: *starts_on,
                        due_on: *due_on,
                        tags,
                        parent_task_id: *parent_task_id,
                        dependency_task_ids,
                        time_block: *time_block,
                        reminder_minutes_before: *reminder_minutes_before,
                        repeat_rule: *repeat_rule,
                        travel_minutes_before: *travel_minutes_before,
                    },
                    request_id,
                    retention_days,
                )
                .await?
            }
            Command::UpdateTask {
                task_id,
                expected_entity_version,
                patch,
            } => {
                update_task(
                    &mut tx,
                    actor,
                    parsed,
                    *task_id,
                    *expected_entity_version,
                    patch,
                    request_id,
                    retention_days,
                )
                .await?
            }
            Command::DeleteTask {
                task_id,
                expected_entity_version,
            } => {
                delete_task(
                    &mut tx,
                    actor,
                    parsed,
                    *task_id,
                    *expected_entity_version,
                    request_id,
                    retention_days,
                )
                .await?
            }
            Command::BatchUpdateTasks { mutations } => {
                batch_update_tasks(
                    &mut tx,
                    actor,
                    parsed,
                    mutations,
                    request_id,
                    retention_days,
                )
                .await?
            }
        };

        sqlx::query("UPDATE kshift.audit_log SET project_revision = $4 WHERE project_id = $1 AND client_id = $2 AND command_id = $3 AND project_revision IS NULL")
            .bind(event.project_id).bind(parsed.envelope.client_id).bind(event.command_id).bind(to_i64(event.revision, "audit revision")?)
            .execute(&mut *tx).await.map_err(|error| database_error(error, "pin ordinary audit revision"))?;
        self.retain_ordinary_plan_state(&mut tx, actor, &event, parsed.envelope.command.name())
            .await?;
        let response = command_response(&event);
        let response_payload = response.encode_to_vec();
        store_command_result(
            &mut tx,
            parsed.envelope.client_id,
            parsed.envelope.command_id,
            parsed.envelope.project_id,
            actor.id,
            &parsed.request_digest,
            response_payload,
        )
        .await?;

        tx.commit()
            .await
            .map_err(|error| database_error(error, "commit command transaction"))?;
        Ok(response)
    }

    async fn watch(
        &self,
        actor: AuthenticatedUser,
        project_id: Uuid,
        since_revision: u64,
        request_id: Uuid,
        cancellation: CancellationToken,
    ) -> Result<CoreWatchStream, ApiError> {
        let stream_permit = self.acquire_stream_slot().await?;
        let user_permit = self.acquire_user_stream_slot(actor.id).await?;
        let notification_receiver = self.inner.notifications.subscribe();
        let (sender, receiver) = mpsc::channel(self.inner.settings.event_channel_capacity);
        let pool = self.inner.pool.clone();
        let shutdown = cancellation;
        let stream_shutdown = shutdown.clone();
        let heartbeat_interval = self.inner.settings.heartbeat_interval;
        let batch_size = self.inner.settings.event_batch_size;

        tokio::spawn(async move {
            let _stream_permit = stream_permit;
            let _user_permit = user_permit;
            let mut notification_receiver = notification_receiver;
            let mut cursor = since_revision;
            let mut heartbeat_due = false;
            let mut ticker = tokio::time::interval(heartbeat_interval);
            ticker.set_missed_tick_behavior(tokio::time::MissedTickBehavior::Skip);
            ticker.tick().await;

            loop {
                let result = tokio::select! {
                    biased;
                    _ = shutdown.cancelled() => return,
                    _ = sender.closed() => return,
                    result = fetch_event_page(
                        &pool, &actor, project_id, cursor, batch_size,
                    ) => result,
                };
                let page = match result {
                    Ok(page) => page,
                    Err(error) => {
                        tracing::warn!(
                            request_id = %request_id,
                            project_id = %project_id,
                            error = %error,
                            "closing event stream after authorization or database failure"
                        );
                        let _ = sender.try_send(Err(api_error_to_core(error)));
                        return;
                    }
                };
                let current_revision = page.current_revision;

                if let Some(reset) = page.reset {
                    let _ = sender.try_send(Ok(CoreWatchEvent::ResetRequired(reset)));
                    return;
                }

                for event in page.events {
                    let revision = event.revision;
                    let response = CoreWatchEvent::Change(event);
                    if sender.try_send(Ok(response)).is_err() {
                        tracing::warn!(
                            request_id = %request_id,
                            project_id = %project_id,
                            "closing slow event stream for backpressure"
                        );
                        return;
                    }
                    cursor = revision;
                }

                if cursor < current_revision {
                    // A full page may be followed by another page or by a missing
                    // tail revision. Check before sending a heartbeat or waiting.
                    continue;
                }

                if heartbeat_due {
                    heartbeat_due = false;
                    let response = CoreWatchEvent::Heartbeat {
                        project_revision: current_revision,
                        sent_at: Utc::now(),
                    };
                    if sender.try_send(Ok(response)).is_err() {
                        return;
                    }
                }

                tokio::select! {
                    _ = sender.closed() => return,
                    _ = shutdown.cancelled() => return,
                    _ = ticker.tick() => heartbeat_due = true,
                    result = notification_receiver.recv() => {
                        match result {
                            Ok(notified_project) if notified_project == project_id => {}
                            Ok(_) => {}
                            Err(broadcast::error::RecvError::Lagged(skipped)) => {
                                tracing::warn!(
                                    request_id = %request_id,
                                    project_id = %project_id,
                                    skipped,
                                    "notification receiver lagged; outbox will be replayed"
                                );
                            }
                            Err(broadcast::error::RecvError::Closed) => return,
                        }
                    }
                }
            }
        });

        // Stop the response even if events remain queued when the service is stopped.
        Ok(Box::pin(
            ReceiverStream::new(receiver).take_until(stream_shutdown.cancelled_owned()),
        ))
    }
}

#[async_trait::async_trait]
impl CoreApi for KshiftApi {
    async fn list_projects(
        &self,
        context: &ExecutionContext,
    ) -> Result<Vec<domain::Project>, CoreError> {
        let actor = actor_from_context(context);
        run_with_context(context, async {
            self.list_legacy_projects_internal(&actor)
                .await
                .map(|(projects, _)| projects)
                .map_err(api_error_to_core)
        })
        .await
    }

    async fn list_workspaces(
        &self,
        context: &ExecutionContext,
    ) -> Result<WorkspaceListOutcome, CoreError> {
        let actor = actor_from_context(context);
        run_with_context(context, async {
            let (workspaces, access) = self
                .list_workspaces_internal(&actor)
                .await
                .map_err(api_error_to_core)?;
            Ok(WorkspaceListOutcome { workspaces, access })
        })
        .await
    }

    async fn list_workspace_projects(
        &self,
        context: &ExecutionContext,
        workspace_id: Uuid,
    ) -> Result<WorkspaceProjectsOutcome, CoreError> {
        let actor = actor_from_context(context);
        run_with_context(context, async {
            let (projects, access) = self
                .list_workspace_projects_internal(&actor, workspace_id)
                .await
                .map_err(api_error_to_core)?;
            Ok(WorkspaceProjectsOutcome { projects, access })
        })
        .await
    }

    async fn workspace_snapshot(
        &self,
        context: &ExecutionContext,
        workspace_id: Uuid,
    ) -> Result<domain::WorkspaceSnapshot, CoreError> {
        let actor = actor_from_context(context);
        run_with_context(context, async {
            self.workspace_snapshot_internal(&actor, workspace_id)
                .await
                .map_err(api_error_to_core)
        })
        .await
    }

    async fn search_workspace_member_candidates(
        &self,
        context: &ExecutionContext,
        workspace_id: Uuid,
        query: &str,
        limit: u32,
    ) -> Result<Vec<domain::WorkspaceUser>, CoreError> {
        let actor = actor_from_context(context);
        run_with_context(context, async {
            self.search_workspace_member_candidates_internal(&actor, workspace_id, query, limit)
                .await
                .map_err(api_error_to_core)
        })
        .await
    }

    async fn execute_workspace_command(
        &self,
        context: &ExecutionContext,
        request: CoreWorkspaceCommandRequest,
    ) -> Result<domain::WorkspaceCommandResult, CoreError> {
        let actor = actor_from_context(context);
        run_with_context(context, async {
            self.execute_workspace_command_internal(
                &actor,
                &request.envelope,
                &request.request_digest,
            )
            .await
            .map_err(api_error_to_core)
        })
        .await
    }

    async fn project_snapshot(
        &self,
        context: &ExecutionContext,
        project_id: Uuid,
    ) -> Result<ProjectSnapshot, CoreError> {
        let actor = actor_from_context(context);
        run_with_context(context, async {
            self.snapshot(&actor, project_id)
                .await
                .map_err(api_error_to_core)
        })
        .await
    }

    async fn project_overview(
        &self,
        context: &ExecutionContext,
        project_id: Uuid,
    ) -> Result<ProjectOverviewProjection, CoreError> {
        let actor = actor_from_context(context);
        run_with_context(context, async {
            self.compact_project_overview(&actor, project_id)
                .await
                .map_err(api_error_to_core)
        })
        .await
    }

    async fn task_summary(
        &self,
        context: &ExecutionContext,
        project_id: Uuid,
        task_id: Uuid,
    ) -> Result<TaskSummaryRead, CoreError> {
        let actor = actor_from_context(context);
        run_with_context(context, async {
            self.compact_task_summary(&actor, project_id, task_id)
                .await
                .map_err(api_error_to_core)
        })
        .await
    }

    async fn task_history(
        &self,
        context: &ExecutionContext,
        project_id: Uuid,
        task_id: Uuid,
    ) -> Result<TaskHistoryProjection, CoreError> {
        let actor = actor_from_context(context);
        run_with_context(context, async {
            self.compact_task_history(&actor, project_id, task_id)
                .await
                .map_err(api_error_to_core)
        })
        .await
    }

    async fn execute_command(
        &self,
        context: &ExecutionContext,
        request: CoreCommandRequest,
    ) -> Result<CommandOutcome, CoreError> {
        let parsed = ParsedCommand {
            envelope: request.envelope,
            request_digest: request.request_digest,
        };
        let actor = actor_from_context(context);
        let request_id = context.request_id;
        run_with_context(context, async move {
            let response = self
                .execute_transaction(&actor, &parsed, request_id)
                .await
                .map_err(api_error_to_core)?;
            let result = response.result.ok_or(CoreError::Internal)?;
            let event = result.event.ok_or(CoreError::Internal)?;
            let event = collapse_change_event(event, parsed.envelope.project_id)
                .map_err(api_error_to_core)?;
            Ok(CommandOutcome {
                command_id: event.command_id,
                project_revision: event.revision,
                event,
            })
        })
        .await
    }

    async fn plan_snapshot(
        &self,
        context: &ExecutionContext,
        project_id: Uuid,
    ) -> Result<PlanSnapshotOutcome, CoreError> {
        run_with_context(context, async {
            let actor = load_user(&self.inner.pool, context.actor_id)
                .await
                .map_err(api_error_to_core)?;
            self.plan_snapshot_authoritative(&actor, project_id)
                .await
                .map_err(api_error_to_core)
        })
        .await
    }

    async fn plan_report(
        &self,
        context: &ExecutionContext,
        request: PlanReportRequest,
    ) -> Result<kshift_core::WorkReport, CoreError> {
        run_with_context(context, async {
            let actor = load_user(&self.inner.pool, context.actor_id)
                .await
                .map_err(api_error_to_core)?;
            self.plan_report_authoritative(&actor, request)
                .await
                .map_err(api_error_to_core)
        })
        .await
    }

    async fn plan_predictions(
        &self,
        context: &ExecutionContext,
        request: PlanPredictionsRequest,
    ) -> Result<PlanPredictionsOutcome, CoreError> {
        run_with_context(context, async {
            let actor = load_user(&self.inner.pool, context.actor_id)
                .await
                .map_err(api_error_to_core)?;
            self.plan_predictions_authoritative(&actor, request)
                .await
                .map_err(api_error_to_core)
        })
        .await
    }

    async fn plan_task_set_status(
        &self,
        context: &ExecutionContext,
        request: PlanTaskStatusRequest,
    ) -> Result<PlanCommandOutcome, CoreError> {
        run_with_context(context, async {
            let actor = load_user(&self.inner.pool, context.actor_id)
                .await
                .map_err(api_error_to_core)?;
            self.plan_task_set_status_authoritative(&actor, request)
                .await
                .map_err(api_error_to_core)
        })
        .await
    }

    async fn plan_task_reschedule(
        &self,
        context: &ExecutionContext,
        request: PlanTaskRescheduleRequest,
    ) -> Result<PlanCommandOutcome, CoreError> {
        run_with_context(context, async {
            let actor = load_user(&self.inner.pool, context.actor_id)
                .await
                .map_err(api_error_to_core)?;
            self.plan_task_reschedule_authoritative(&actor, request)
                .await
                .map_err(api_error_to_core)
        })
        .await
    }

    async fn plan_preview_linked_reschedule(
        &self,
        context: &ExecutionContext,
        request: PlanLinkedPreviewRequest,
    ) -> Result<PlanLinkedPreview, CoreError> {
        run_with_context(context, async {
            let actor = load_user(&self.inner.pool, context.actor_id)
                .await
                .map_err(api_error_to_core)?;
            self.plan_preview_linked_authoritative(&actor, request)
                .await
                .map_err(api_error_to_core)
        })
        .await
    }

    async fn plan_execute_linked_reschedule(
        &self,
        context: &ExecutionContext,
        request: PlanLinkedExecuteRequest,
    ) -> Result<PlanLinkedExecuteOutcome, CoreError> {
        run_with_context(context, async {
            let actor = load_user(&self.inner.pool, context.actor_id)
                .await
                .map_err(api_error_to_core)?;
            self.plan_execute_linked_authoritative(&actor, request)
                .await
                .map_err(api_error_to_core)
        })
        .await
    }

    async fn plan_rollback(
        &self,
        context: &ExecutionContext,
        request: PlanRollbackRequest,
    ) -> Result<PlanCommandOutcome, CoreError> {
        run_with_context(context, async {
            let actor = load_user(&self.inner.pool, context.actor_id)
                .await
                .map_err(api_error_to_core)?;
            self.plan_rollback_authoritative(&actor, request)
                .await
                .map_err(api_error_to_core)
        })
        .await
    }
}

#[async_trait::async_trait]
impl CoreWatchApi for KshiftApi {
    async fn watch(
        &self,
        context: &ExecutionContext,
        request: CoreWatchRequest,
    ) -> Result<CoreWatchStream, CoreError> {
        if context.cancellation.is_cancelled() {
            return Err(CoreError::Cancelled);
        }
        let actor = actor_from_context(context);
        self.watch(
            actor,
            request.project_id,
            request.since_revision,
            context.request_id,
            context.cancellation.clone(),
        )
        .await
        .map_err(api_error_to_core)
    }
}

fn actor_from_context(context: &ExecutionContext) -> AuthenticatedUser {
    AuthenticatedUser {
        id: context.actor_id,
        display_name: String::new(),
        is_admin: context.is_admin,
    }
}

fn api_error_to_core(error: ApiError) -> CoreError {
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

fn core_error_to_api(error: CoreError) -> ApiError {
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

#[tonic::async_trait]
impl contract::KshiftService for KshiftApi {
    async fn list_projects(
        &self,
        request: Request<v1::ListProjectsRequest>,
    ) -> Result<Response<v1::ListProjectsResponse>, Status> {
        let request_id = Uuid::new_v4();
        let span = tracing::info_span!("grpc.list_projects", request_id = %request_id);
        self.list_projects_inner(request, request_id)
            .instrument(span)
            .await
            .map(Response::new)
            .map_err(|error| error.to_status())
    }

    async fn list_workspaces(
        &self,
        request: Request<v1::ListWorkspacesRequest>,
    ) -> Result<Response<v1::ListWorkspacesResponse>, Status> {
        let request_id = Uuid::new_v4();
        let span = tracing::info_span!("grpc.list_workspaces", request_id = %request_id);
        self.list_workspaces_inner(request, request_id)
            .instrument(span)
            .await
            .map(Response::new)
            .map_err(|error| error.to_status())
    }

    async fn get_workspace_snapshot(
        &self,
        request: Request<v1::GetWorkspaceSnapshotRequest>,
    ) -> Result<Response<v1::GetWorkspaceSnapshotResponse>, Status> {
        let request_id = Uuid::new_v4();
        let span = tracing::info_span!("grpc.get_workspace_snapshot", request_id = %request_id);
        self.get_workspace_snapshot_inner(request, request_id)
            .instrument(span)
            .await
            .map(Response::new)
            .map_err(|error| error.to_status())
    }

    async fn search_workspace_member_candidates(
        &self,
        request: Request<v1::SearchWorkspaceMemberCandidatesRequest>,
    ) -> Result<Response<v1::SearchWorkspaceMemberCandidatesResponse>, Status> {
        let request_id = Uuid::new_v4();
        let span = tracing::info_span!(
            "grpc.search_workspace_member_candidates",
            request_id = %request_id
        );
        self.search_workspace_member_candidates_inner(request, request_id)
            .instrument(span)
            .await
            .map(Response::new)
            .map_err(|error| error.to_status())
    }

    async fn execute_workspace_command(
        &self,
        request: Request<v1::ExecuteWorkspaceCommandRequest>,
    ) -> Result<Response<v1::ExecuteWorkspaceCommandResponse>, Status> {
        let request_id = Uuid::new_v4();
        let span = tracing::info_span!(
            "grpc.execute_workspace_command",
            request_id = %request_id
        );
        self.execute_workspace_command_inner(request, request_id)
            .instrument(span)
            .await
            .map(Response::new)
            .map_err(|error| error.to_status())
    }

    async fn create_workspace_invite_link(
        &self,
        _request: Request<v1::CreateWorkspaceInviteLinkRequest>,
    ) -> Result<Response<v1::CreateWorkspaceInviteLinkResponse>, Status> {
        Err(Status::unimplemented(
            "workspace invite link service is not enabled",
        ))
    }

    async fn list_workspace_invite_links(
        &self,
        _request: Request<v1::ListWorkspaceInviteLinksRequest>,
    ) -> Result<Response<v1::ListWorkspaceInviteLinksResponse>, Status> {
        Err(Status::unimplemented(
            "workspace invite link service is not enabled",
        ))
    }

    async fn revoke_workspace_invite_link(
        &self,
        _request: Request<v1::RevokeWorkspaceInviteLinkRequest>,
    ) -> Result<Response<v1::RevokeWorkspaceInviteLinkResponse>, Status> {
        Err(Status::unimplemented(
            "workspace invite link service is not enabled",
        ))
    }

    async fn accept_workspace_invite_link(
        &self,
        _request: Request<v1::AcceptWorkspaceInviteLinkRequest>,
    ) -> Result<Response<v1::AcceptWorkspaceInviteLinkResponse>, Status> {
        Err(Status::unimplemented(
            "workspace invite link service is not enabled",
        ))
    }

    async fn get_project_snapshot(
        &self,
        request: Request<v1::GetProjectSnapshotRequest>,
    ) -> Result<Response<v1::GetProjectSnapshotResponse>, Status> {
        let request_id = Uuid::new_v4();
        let span = tracing::info_span!("grpc.get_project_snapshot", request_id = %request_id);
        self.get_snapshot_inner(request, request_id)
            .instrument(span)
            .await
            .map(Response::new)
            .map_err(|error| error.to_status())
    }

    async fn get_project_overview(
        &self,
        request: Request<v1::GetProjectOverviewRequest>,
    ) -> Result<Response<v1::GetProjectOverviewResponse>, Status> {
        let request_id = Uuid::new_v4();
        let span = tracing::info_span!("grpc.get_project_overview", request_id = %request_id);
        self.get_project_overview_inner(request, request_id)
            .instrument(span)
            .await
            .map(Response::new)
            .map_err(|error| error.to_status())
    }

    async fn get_task(
        &self,
        request: Request<v1::GetTaskRequest>,
    ) -> Result<Response<v1::GetTaskResponse>, Status> {
        let request_id = Uuid::new_v4();
        let span = tracing::info_span!("grpc.get_task", request_id = %request_id);
        self.get_task_inner(request, request_id)
            .instrument(span)
            .await
            .map(Response::new)
            .map_err(|error| error.to_status())
    }

    async fn get_task_history(
        &self,
        request: Request<v1::GetTaskHistoryRequest>,
    ) -> Result<Response<v1::GetTaskHistoryResponse>, Status> {
        let request_id = Uuid::new_v4();
        let span = tracing::info_span!("grpc.get_task_history", request_id = %request_id);
        self.get_task_history_inner(request, request_id)
            .instrument(span)
            .await
            .map(Response::new)
            .map_err(|error| error.to_status())
    }

    async fn execute_command(
        &self,
        request: Request<v1::ExecuteCommandRequest>,
    ) -> Result<Response<v1::ExecuteCommandResponse>, Status> {
        let request_id = Uuid::new_v4();
        let span = tracing::info_span!("grpc.execute_command", request_id = %request_id);
        self.execute_command_inner(request, request_id)
            .instrument(span)
            .await
            .map(Response::new)
            .map_err(|error| error.to_status())
    }

    type WatchProjectChangesStream =
        Pin<Box<dyn Stream<Item = Result<v1::WatchProjectChangesResponse, Status>> + Send>>;

    #[allow(clippy::result_large_err)]
    async fn watch_project_changes(
        &self,
        request: Request<v1::WatchProjectChangesRequest>,
    ) -> Result<Response<Self::WatchProjectChangesStream>, Status> {
        let request_id = Uuid::new_v4();
        let span = tracing::info_span!("grpc.watch_project_changes", request_id = %request_id);
        self.watch_inner(request, request_id)
            .instrument(span)
            .await
            .map(Response::new)
            .map_err(|error| error.to_status())
    }

    async fn get_plan_depth_snapshot(
        &self,
        request: Request<v1::GetPlanDepthSnapshotRequest>,
    ) -> Result<Response<v1::GetPlanDepthSnapshotResponse>, Status> {
        let request_id = Uuid::new_v4();
        let span = tracing::info_span!("grpc.get_plan_depth_snapshot", request_id = %request_id);
        self.get_plan_depth_snapshot_inner(request, request_id)
            .instrument(span)
            .await
            .map(Response::new)
            .map_err(|error| error.to_status())
    }

    async fn execute_plan_depth_command(
        &self,
        request: Request<v1::ExecutePlanDepthCommandRequest>,
    ) -> Result<Response<v1::ExecutePlanDepthCommandResponse>, Status> {
        let request_id = Uuid::new_v4();
        let span = tracing::info_span!("grpc.execute_plan_depth_command", request_id = %request_id);
        self.execute_plan_depth_command_inner(request, request_id)
            .instrument(span)
            .await
            .map(Response::new)
            .map_err(|error| error.to_status())
    }

    async fn preview_linked_reschedule(
        &self,
        request: Request<v1::PreviewLinkedRescheduleRequest>,
    ) -> Result<Response<v1::PreviewLinkedRescheduleResponse>, Status> {
        self.preview_linked(request)
            .await
            .map(|preview| {
                Response::new(v1::PreviewLinkedRescheduleResponse {
                    preview: Some(preview),
                })
            })
            .map_err(|error| error.to_status())
    }

    async fn execute_linked_reschedule(
        &self,
        request: Request<v1::ExecuteLinkedRescheduleRequest>,
    ) -> Result<Response<v1::ExecuteLinkedRescheduleResponse>, Status> {
        self.execute_linked(request)
            .await
            .map(Response::new)
            .map_err(|error| error.to_status())
    }

    async fn get_plan_predictions(
        &self,
        request: Request<v1::GetPlanPredictionsRequest>,
    ) -> Result<Response<v1::GetPlanPredictionsResponse>, Status> {
        self.get_predictions(request)
            .await
            .map(Response::new)
            .map_err(|error| error.to_status())
    }

    async fn get_plan_depth_report(
        &self,
        request: Request<v1::GetPlanDepthReportRequest>,
    ) -> Result<Response<v1::GetPlanDepthReportResponse>, Status> {
        let request_id = Uuid::new_v4();
        let span = tracing::info_span!("grpc.get_plan_depth_report", request_id = %request_id);
        self.get_plan_depth_report_inner(request, request_id)
            .instrument(span)
            .await
            .map(Response::new)
            .map_err(|error| error.to_status())
    }
}

impl KshiftApi {
    async fn list_projects_inner(
        &self,
        request: Request<v1::ListProjectsRequest>,
        request_id: Uuid,
    ) -> Result<v1::ListProjectsResponse, ApiError> {
        let _rpc_permit = self.acquire_rpc_slot().await?;
        let actor = self.authenticate(&request).await?;
        let request = request.into_inner();
        let context = ExecutionContext::new(actor.id, actor.is_admin, request_id).with_deadline(
            tokio::time::Instant::now() + self.inner.settings.timeouts.unary_request,
        );
        let (projects, access) = run_with_context(&context, async {
            if let Some(workspace_id) = request.workspace_id.clone() {
                let workspace_id =
                    parse_uuid(&workspace_id, "workspace_id").map_err(api_error_to_core)?;
                self.list_workspace_projects_internal(&actor, workspace_id)
                    .await
                    .map_err(api_error_to_core)
            } else {
                self.list_legacy_projects_internal(&actor)
                    .await
                    .map_err(api_error_to_core)
            }
        })
        .await
        .map_err(core_error_to_api)?;
        tracing::info!(
            request_id = %request_id,
            user_id = %actor.id,
            project_count = projects.len(),
            workspace_id = %request.workspace_id.as_deref().unwrap_or(""),
            "project list completed"
        );
        Ok(v1::ListProjectsResponse {
            projects: projects.iter().map(project_to_proto).collect(),
            access: access.iter().map(project_access_to_proto).collect(),
        })
    }

    async fn list_workspaces_inner(
        &self,
        request: Request<v1::ListWorkspacesRequest>,
        request_id: Uuid,
    ) -> Result<v1::ListWorkspacesResponse, ApiError> {
        let _rpc_permit = self.acquire_rpc_slot().await?;
        let actor = self.authenticate(&request).await?;
        let context = ExecutionContext::new(actor.id, actor.is_admin, request_id).with_deadline(
            tokio::time::Instant::now() + self.inner.settings.timeouts.unary_request,
        );
        let (workspaces, access) = run_with_context(&context, async {
            self.list_workspaces_internal(&actor)
                .await
                .map_err(api_error_to_core)
        })
        .await
        .map_err(core_error_to_api)?;
        tracing::info!(
            request_id = %request_id,
            user_id = %actor.id,
            workspace_count = workspaces.len(),
            "workspace list completed"
        );
        Ok(v1::ListWorkspacesResponse {
            workspaces: workspaces.iter().map(workspace_to_proto).collect(),
            access: access.iter().map(workspace_access_to_proto).collect(),
        })
    }

    async fn get_workspace_snapshot_inner(
        &self,
        request: Request<v1::GetWorkspaceSnapshotRequest>,
        request_id: Uuid,
    ) -> Result<v1::GetWorkspaceSnapshotResponse, ApiError> {
        let _rpc_permit = self.acquire_rpc_slot().await?;
        let actor = self.authenticate(&request).await?;
        let workspace_id = parse_uuid(&request.into_inner().workspace_id, "workspace_id")?;
        let context = ExecutionContext::new(actor.id, actor.is_admin, request_id).with_deadline(
            tokio::time::Instant::now() + self.inner.settings.timeouts.unary_request,
        );
        let snapshot = run_with_context(&context, async {
            self.workspace_snapshot_internal(&actor, workspace_id)
                .await
                .map_err(api_error_to_core)
        })
        .await
        .map_err(core_error_to_api)?;
        tracing::info!(
            request_id = %request_id,
            user_id = %actor.id,
            workspace_id = %workspace_id,
            "workspace snapshot completed"
        );
        Ok(workspace_snapshot_to_proto(&snapshot))
    }

    async fn search_workspace_member_candidates_inner(
        &self,
        request: Request<v1::SearchWorkspaceMemberCandidatesRequest>,
        request_id: Uuid,
    ) -> Result<v1::SearchWorkspaceMemberCandidatesResponse, ApiError> {
        let _rpc_permit = self.acquire_rpc_slot().await?;
        let actor = self.authenticate(&request).await?;
        let request = request.into_inner();
        let workspace_id = parse_uuid(&request.workspace_id, "workspace_id")?;
        let context = ExecutionContext::new(actor.id, actor.is_admin, request_id).with_deadline(
            tokio::time::Instant::now() + self.inner.settings.timeouts.unary_request,
        );
        let candidates = run_with_context(&context, async {
            self.search_workspace_member_candidates_internal(
                &actor,
                workspace_id,
                &request.query,
                request.limit,
            )
            .await
            .map_err(api_error_to_core)
        })
        .await
        .map_err(core_error_to_api)?;
        Ok(v1::SearchWorkspaceMemberCandidatesResponse {
            candidates: candidates
                .into_iter()
                .map(|user| v1::User {
                    id: user.id.to_string(),
                    display_name: user.display_name,
                    email: None,
                })
                .collect(),
        })
    }

    async fn execute_workspace_command_inner(
        &self,
        request: Request<v1::ExecuteWorkspaceCommandRequest>,
        request_id: Uuid,
    ) -> Result<v1::ExecuteWorkspaceCommandResponse, ApiError> {
        let _rpc_permit = self.acquire_rpc_slot().await?;
        let actor = self.authenticate(&request).await?;
        let parsed = parse_execute_workspace_command(request.get_ref())?;
        let workspace_id = parsed.envelope.workspace_id;
        let command_id = parsed.envelope.command_id;
        let command_name = parsed.envelope.command.name();
        let _write_permit = self
            .inner
            .write_slots
            .clone()
            .try_acquire_owned()
            .map_err(|_| {
                ApiError::ResourceExhausted("write transaction limit reached".to_owned())
            })?;
        let context = ExecutionContext::new(actor.id, actor.is_admin, request_id).with_deadline(
            tokio::time::Instant::now() + self.inner.settings.timeouts.write_transaction,
        );
        let result = run_with_context(&context, async {
            self.execute_workspace_command_internal(
                &actor,
                &parsed.envelope,
                &parsed.request_digest,
            )
            .await
            .map_err(api_error_to_core)
        })
        .await
        .map_err(core_error_to_api)?;
        tracing::info!(
            request_id = %request_id,
            user_id = %actor.id,
            workspace_id = %workspace_id,
            command_id = %command_id,
            command = command_name,
            workspace_version = result.workspace_version,
            "workspace command completed"
        );
        Ok(v1::ExecuteWorkspaceCommandResponse {
            result: Some(workspace_command_result_to_proto(&result)),
        })
    }

    async fn get_snapshot_inner(
        &self,
        request: Request<v1::GetProjectSnapshotRequest>,
        request_id: Uuid,
    ) -> Result<v1::GetProjectSnapshotResponse, ApiError> {
        let _rpc_permit = self.acquire_rpc_slot().await?;
        let actor = self.authenticate(&request).await?;
        tracing::info!(request_id = %request_id, user_id = %actor.id, "snapshot started");
        let project_id = parse_uuid(&request.into_inner().project_id, "project_id")?;
        let context = ExecutionContext::new(actor.id, actor.is_admin, request_id).with_deadline(
            tokio::time::Instant::now() + self.inner.settings.timeouts.unary_request,
        );
        let result = <Self as CoreApi>::project_snapshot(self, &context, project_id)
            .await
            .map_err(core_error_to_api)?;
        tracing::info!(
            request_id = %request_id,
            user_id = %actor.id,
            project_id = %project_id,
            revision = result.project.current_revision,
            "snapshot completed"
        );
        Ok(project_snapshot_to_proto(&result))
    }

    async fn get_project_overview_inner(
        &self,
        request: Request<v1::GetProjectOverviewRequest>,
        request_id: Uuid,
    ) -> Result<v1::GetProjectOverviewResponse, ApiError> {
        let _rpc_permit = self.acquire_rpc_slot().await?;
        let actor = self.authenticate(&request).await?;
        tracing::info!(
            request_id = %request_id,
            user_id = %actor.id,
            "project overview started"
        );
        let project_id = parse_uuid(&request.into_inner().project_id, "project_id")?;
        let context = ExecutionContext::new(actor.id, actor.is_admin, request_id).with_deadline(
            tokio::time::Instant::now() + self.inner.settings.timeouts.unary_request,
        );
        let result = <Self as CoreApi>::project_overview(self, &context, project_id)
            .await
            .map_err(core_error_to_api)?;
        tracing::info!(
            request_id = %request_id,
            user_id = %actor.id,
            project_id = %project_id,
            revision = result.revision,
            task_count = result.task_count,
            "project overview completed"
        );
        project_overview_to_proto(&result)
    }

    async fn get_task_inner(
        &self,
        request: Request<v1::GetTaskRequest>,
        request_id: Uuid,
    ) -> Result<v1::GetTaskResponse, ApiError> {
        let _rpc_permit = self.acquire_rpc_slot().await?;
        let actor = self.authenticate(&request).await?;
        let request = request.into_inner();
        let project_id = parse_uuid(&request.project_id, "project_id")?;
        let task_id = parse_uuid(&request.task_id, "task_id")?;
        let context = ExecutionContext::new(actor.id, actor.is_admin, request_id).with_deadline(
            tokio::time::Instant::now() + self.inner.settings.timeouts.unary_request,
        );
        let result = <Self as CoreApi>::task_summary(self, &context, project_id, task_id)
            .await
            .map_err(core_error_to_api)?;
        tracing::info!(
            request_id = %request_id,
            user_id = %actor.id,
            project_id = %project_id,
            task_id = %task_id,
            revision = result.revision,
            "task summary completed"
        );
        Ok(contract::task_summary_response_to_proto(
            result.revision,
            &result.task,
        ))
    }

    async fn get_task_history_inner(
        &self,
        request: Request<v1::GetTaskHistoryRequest>,
        request_id: Uuid,
    ) -> Result<v1::GetTaskHistoryResponse, ApiError> {
        let _rpc_permit = self.acquire_rpc_slot().await?;
        let actor = self.authenticate(&request).await?;
        let request = request.into_inner();
        let project_id = parse_uuid(&request.project_id, "project_id")?;
        let task_id = parse_uuid(&request.task_id, "task_id")?;
        let context = ExecutionContext::new(actor.id, actor.is_admin, request_id).with_deadline(
            tokio::time::Instant::now() + self.inner.settings.timeouts.unary_request,
        );
        let result = <Self as CoreApi>::task_history(self, &context, project_id, task_id)
            .await
            .map_err(core_error_to_api)?;
        tracing::info!(
            request_id = %request_id,
            user_id = %actor.id,
            project_id = %project_id,
            task_id = %task_id,
            revision = result.revision,
            entry_count = result.entries.len(),
            "task history completed"
        );
        Ok(contract::task_history_response_to_proto(&result))
    }

    async fn execute_command_inner(
        &self,
        request: Request<v1::ExecuteCommandRequest>,
        request_id: Uuid,
    ) -> Result<v1::ExecuteCommandResponse, ApiError> {
        let _rpc_permit = self.acquire_rpc_slot().await?;
        let actor = self.authenticate(&request).await?;
        let parsed = parse_execute_command(request.get_ref())?;
        let command_name = parsed.envelope.command.name();
        let project_id = parsed.envelope.project_id;
        let client_id = parsed.envelope.client_id;
        let command_id = parsed.envelope.command_id;
        tracing::info!(
            request_id = %request_id,
            user_id = %actor.id,
            project_id = %project_id,
            client_id = %client_id,
            command_id = %command_id,
            command = command_name,
            "command started"
        );

        let _write_permit = self
            .inner
            .write_slots
            .clone()
            .try_acquire_owned()
            .map_err(|_| {
                ApiError::ResourceExhausted("write transaction limit reached".to_owned())
            })?;
        let context = ExecutionContext::new(actor.id, actor.is_admin, request_id).with_deadline(
            tokio::time::Instant::now() + self.inner.settings.timeouts.write_transaction,
        );
        let outcome = <Self as CoreApi>::execute_command(
            self,
            &context,
            CoreCommandRequest {
                envelope: parsed.envelope,
                request_digest: parsed.request_digest,
            },
        )
        .await
        .map_err(core_error_to_api)?;
        let response = command_response(&outcome.event);

        tracing::info!(
            request_id = %request_id,
            user_id = %actor.id,
            project_id = %project_id,
            client_id = %client_id,
            command_id = %command_id,
            command = command_name,
            "command completed"
        );
        Ok(response)
    }

    #[allow(clippy::result_large_err)]
    async fn watch_inner(
        &self,
        request: Request<v1::WatchProjectChangesRequest>,
        request_id: Uuid,
    ) -> Result<
        Pin<Box<dyn Stream<Item = Result<v1::WatchProjectChangesResponse, Status>> + Send>>,
        ApiError,
    > {
        let actor = self.authenticate(&request).await?;
        let request = request.into_inner();
        let project_id = parse_uuid(&request.project_id, "project_id")?;
        let role = self.project_role(&actor, project_id).await?;
        if !role.can_read() {
            return Err(ApiError::PermissionDenied);
        }
        tracing::info!(
            request_id = %request_id,
            user_id = %actor.id,
            project_id = %project_id,
            since_revision = request.since_revision,
            "event stream opened"
        );
        let context = ExecutionContext::new(actor.id, actor.is_admin, request_id)
            .with_cancellation(self.inner.shutdown.clone());
        let stream = <Self as CoreWatchApi>::watch(
            self,
            &context,
            CoreWatchRequest {
                project_id,
                since_revision: request.since_revision,
            },
        )
        .await
        .map_err(core_error_to_api)?;
        Ok(Box::pin(stream.map(|item| {
            item.map(core_watch_event_to_proto)
                .map_err(|error| core_error_to_api(error).to_status())
        })))
    }

    async fn project_role(
        &self,
        actor: &AuthenticatedUser,
        project_id: Uuid,
    ) -> Result<ProjectRole, ApiError> {
        let mut tx = self
            .inner
            .pool
            .begin()
            .await
            .map_err(|error| database_error(error, "begin authorization transaction"))?;
        let access = load_authorized_project(&mut tx, actor, project_id, false).await?;
        let role = access.role;
        tx.rollback()
            .await
            .map_err(|error| database_error(error, "finish authorization transaction"))?;
        Ok(role)
    }
}

struct TaskDraft<'a> {
    task_id: Uuid,
    title: &'a str,
    description_markdown: &'a str,
    status: TaskStatus,
    priority: TaskPriority,
    assignee_ids: &'a [Uuid],
    planned_on: NaiveDate,
    starts_on: Option<NaiveDate>,
    due_on: Option<NaiveDate>,
    tags: &'a [String],
    parent_task_id: Option<Uuid>,
    dependency_task_ids: &'a [Uuid],
    time_block: Option<domain::TaskTimeBlock>,
    reminder_minutes_before: Option<u16>,
    repeat_rule: Option<domain::TaskRepeatRule>,
    travel_minutes_before: Option<u16>,
}

async fn create_project(
    tx: &mut Transaction<'_, Postgres>,
    actor: &AuthenticatedUser,
    parsed: &ParsedCommand,
    name: &str,
    time_zone: &str,
    workspace_id: Option<Uuid>,
    retention_days: i32,
) -> Result<ChangeEvent, ApiError> {
    let event = create_project_with_event(
        tx,
        actor,
        parsed.envelope.project_id,
        parsed.envelope.command_id,
        name,
        time_zone,
        workspace_id,
        retention_days,
    )
    .await?;
    if let Change::ProjectUpserted { project } = &event.changes[0] {
        insert_audit(
            tx,
            actor,
            parsed,
            "project",
            project.id,
            None,
            Some(serde_json::to_value(project).map_err(|_| ApiError::Internal)?),
            event.occurred_at,
        )
        .await?;
    }
    Ok(event)
}

/// Create a project and its initial outbox event for trusted server-side
/// import workflows that share the normal project transaction.
#[allow(clippy::too_many_arguments)]
pub(crate) async fn create_project_with_event(
    tx: &mut Transaction<'_, Postgres>,
    actor: &AuthenticatedUser,
    project_id: Uuid,
    command_id: Uuid,
    name: &str,
    time_zone: &str,
    workspace_id: Option<Uuid>,
    retention_days: i32,
) -> Result<ChangeEvent, ApiError> {
    let now = durable_timestamp(Utc::now());
    let target_workspace_id = match workspace_id {
        Some(workspace_id) => {
            let role = access::active_workspace_role_locked(&mut **tx, actor.id, workspace_id)
                .await?
                .ok_or(ApiError::PermissionDenied)?;
            if !role.can_manage_workspace() {
                return Err(ApiError::PermissionDenied);
            }
            workspace_id
        }
        None => ensure_personal_workspace(tx, actor.id, now).await?,
    };
    sqlx::query(
        r#"
        INSERT INTO kshift.project (
            id, name, time_zone, current_revision, workspace_id, created_by, created_at, updated_at
        )
        VALUES ($1, $2, $3, 1, $4, $5, $6, $6)
        "#,
    )
    .bind(project_id)
    .bind(name)
    .bind(time_zone)
    .bind(target_workspace_id)
    .bind(actor.id)
    .bind(now)
    .execute(&mut **tx)
    .await
    .map_err(|error| command_database_error(error, "create project"))?;

    sqlx::query(
        r#"
        INSERT INTO kshift.project_member (project_id, user_id, role, created_at, updated_at)
        VALUES ($1, $2, 'admin', $3, $3)
        "#,
    )
    .bind(project_id)
    .bind(actor.id)
    .bind(now)
    .execute(&mut **tx)
    .await
    .map_err(|error| command_database_error(error, "create project owner"))?;

    let project = domain::Project {
        id: project_id,
        name: name.to_owned(),
        time_zone: time_zone.to_owned(),
        current_revision: 1,
        created_at: now,
        updated_at: now,
        workspace_id: Some(target_workspace_id),
    };
    let event = ChangeEvent {
        project_id,
        revision: 1,
        schema_version: SCHEMA_VERSION,
        command_id,
        occurred_at: now,
        changes: vec![Change::ProjectUpserted {
            project: project.clone(),
        }],
    };
    insert_event(tx, &event, retention_days).await?;
    Ok(event)
}

async fn add_project_member(
    tx: &mut Transaction<'_, Postgres>,
    actor: &AuthenticatedUser,
    parsed: &ParsedCommand,
    user_id: Uuid,
    role: ProjectRole,
    request_id: Uuid,
    retention_days: i32,
) -> Result<ChangeEvent, ApiError> {
    let project_id = parsed.envelope.project_id;
    let access = load_project_management_access(tx, actor.id, project_id, true).await?;
    if !access.workspace_role.can_manage_workspace()
        && !(access.project_role == Some(ProjectRole::Admin)
            && access.workspace_role != WorkspaceRole::Guest)
    {
        return Err(ApiError::PermissionDenied);
    }
    let current_revision = access.project.current_revision_u64()?;
    if let Some(expected_revision) = parsed.envelope.expected_revision {
        check_expected_revision(current_revision, expected_revision)?;
    }

    let target = sqlx::query_as::<_, (String, String)>(
        r#"
        SELECT u.display_name, wm.role
        FROM kshift.app_user u
        JOIN kshift.workspace_member wm
          ON wm.user_id = u.id
         AND wm.workspace_id = $2
        WHERE u.id = $1 AND u.is_active = true
        "#,
    )
    .bind(user_id)
    .bind(access.project.workspace_id)
    .fetch_optional(&mut **tx)
    .await
    .map_err(|error| database_error(error, "load workspace member target"))?
    .ok_or_else(|| {
        ApiError::FailedPrecondition(
            "target user is not an active member of the project workspace".to_owned(),
        )
    })?;
    let target_workspace_role = workspace_role_from_db(&target.1)?;
    if target_workspace_role == WorkspaceRole::Guest && role == ProjectRole::Admin {
        return Err(ApiError::PermissionDenied);
    }

    let previous_role = sqlx::query_scalar::<_, String>(
        "SELECT role FROM kshift.project_member WHERE project_id = $1 AND user_id = $2 FOR UPDATE",
    )
    .bind(project_id)
    .bind(user_id)
    .fetch_optional(&mut **tx)
    .await
    .map_err(|error| database_error(error, "load previous member role"))?;
    let now = durable_timestamp(Utc::now());
    sqlx::query(
        r#"
        INSERT INTO kshift.project_member (project_id, user_id, role, created_at, updated_at)
        VALUES ($1, $2, $3, $4, $4)
        ON CONFLICT (project_id, user_id) DO UPDATE SET
            role = EXCLUDED.role,
            updated_at = EXCLUDED.updated_at
        "#,
    )
    .bind(project_id)
    .bind(user_id)
    .bind(role_to_db(role))
    .bind(now)
    .execute(&mut **tx)
    .await
    .map_err(|error| command_database_error(error, "upsert project member"))?;

    let revision = bump_revision(tx, project_id, current_revision, now).await?;
    let member = ProjectMember {
        user_id,
        display_name: target.0,
        role,
    };
    let event = ChangeEvent {
        project_id,
        revision,
        schema_version: SCHEMA_VERSION,
        command_id: parsed.envelope.command_id,
        occurred_at: now,
        changes: vec![Change::ProjectMemberUpserted {
            member: member.clone(),
        }],
    };
    insert_event(tx, &event, retention_days).await?;
    insert_audit(
        tx,
        actor,
        parsed,
        "project_member",
        user_id,
        previous_role.map(|role| serde_json::json!({ "role": role })),
        Some(serde_json::to_value(&member).map_err(|_| ApiError::Internal)?),
        now,
    )
    .await?;
    workspace::invalidate_workspace_github_permissions(tx, access.project.workspace_id, user_id)
        .await?;
    tracing::info!(
        request_id = %request_id,
        project_id = %project_id,
        revision,
        member_id = %user_id,
        "project member upserted"
    );
    Ok(event)
}

async fn create_task(
    tx: &mut Transaction<'_, Postgres>,
    actor: &AuthenticatedUser,
    parsed: &ParsedCommand,
    draft: TaskDraft<'_>,
    request_id: Uuid,
    retention_days: i32,
) -> Result<ChangeEvent, ApiError> {
    let project_id = parsed.envelope.project_id;
    let project =
        lock_project_for_write(tx, actor, project_id, parsed.envelope.expected_revision).await?;
    let current_revision = project.current_revision_u64()?;
    require_write_role(tx, actor, project_id).await?;
    let now = durable_timestamp(Utc::now());
    let task = apply_create_task(tx, actor, project_id, draft, now).await?;
    let revision = bump_revision(tx, project_id, current_revision, now).await?;
    let event = ChangeEvent {
        project_id,
        revision,
        schema_version: SCHEMA_VERSION,
        command_id: parsed.envelope.command_id,
        occurred_at: now,
        changes: vec![Change::TaskCreated { task: task.clone() }],
    };
    insert_event(tx, &event, retention_days).await?;
    insert_audit(
        tx,
        actor,
        parsed,
        "task",
        task.id,
        None,
        Some(serde_json::to_value(&task).map_err(|_| ApiError::Internal)?),
        now,
    )
    .await?;
    tracing::info!(
        request_id = %request_id,
        project_id = %project_id,
        revision,
        entity_id = %task.id,
        "task created"
    );
    Ok(event)
}

async fn apply_create_task(
    tx: &mut Transaction<'_, Postgres>,
    actor: &AuthenticatedUser,
    project_id: Uuid,
    draft: TaskDraft<'_>,
    now: DateTime<Utc>,
) -> Result<Task, ApiError> {
    let (time_block_start, time_block_duration) = task_time_block_columns(draft.time_block)?;
    let mut assignee_ids = draft.assignee_ids.to_vec();
    assignee_ids.sort_by_key(ToString::to_string);
    validate_task_links(
        tx,
        project_id,
        draft.task_id,
        draft.parent_task_id,
        draft.dependency_task_ids,
    )
    .await?;
    validate_assignees(tx, project_id, &assignee_ids).await?;

    sqlx::query(
        r#"
        INSERT INTO kshift.task (
            id, project_id, title, description_markdown, status, priority,
            planned_on, starts_on, due_on, tags, parent_task_id, version,
            created_by, updated_by, created_at, updated_at, completed_at,
            time_block_start_minute, time_block_duration_minutes,
            reminder_minutes_before, repeat_rule, travel_minutes_before
        )
        VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, 1, $12, $12, $13, $13, CASE WHEN $5 = 'done' THEN $13 END, $14, $15, $16, $17, $18)
        "#,
    )
    .bind(draft.task_id)
    .bind(project_id)
    .bind(draft.title)
    .bind(draft.description_markdown)
    .bind(status_to_db(draft.status))
    .bind(priority_to_db(draft.priority))
    .bind(draft.planned_on)
    .bind(draft.starts_on)
    .bind(draft.due_on)
    .bind(draft.tags)
    .bind(draft.parent_task_id)
    .bind(actor.id)
    .bind(now)
    .bind(time_block_start)
    .bind(time_block_duration)
    .bind(
        draft
            .reminder_minutes_before
            .map(i16::try_from)
            .transpose()
            .map_err(|_| ApiError::Internal)?,
    )
    .bind(draft.repeat_rule.map(|rule| rule.wire_value()))
    .bind(
        draft
            .travel_minutes_before
            .map(i16::try_from)
            .transpose()
            .map_err(|_| ApiError::Internal)?,
    )
    .execute(&mut **tx)
    .await
    .map_err(|error| command_database_error(error, "create task"))?;
    replace_task_relations(tx, draft.task_id, &assignee_ids, draft.dependency_task_ids).await?;

    Ok(Task {
        id: draft.task_id,
        project_id,
        title: draft.title.to_owned(),
        description_markdown: draft.description_markdown.to_owned(),
        status: draft.status,
        priority: draft.priority,
        assignee_ids,
        planned_on: draft.planned_on,
        starts_on: draft.starts_on,
        due_on: draft.due_on,
        tags: draft.tags.to_vec(),
        parent_task_id: draft.parent_task_id,
        dependency_task_ids: draft.dependency_task_ids.to_vec(),
        version: 1,
        created_by: actor.id,
        updated_by: actor.id,
        created_at: now,
        updated_at: now,
        time_block: draft.time_block,
        reminder_minutes_before: draft.reminder_minutes_before,
        repeat_rule: draft.repeat_rule,
        travel_minutes_before: draft.travel_minutes_before,
    })
}

#[allow(clippy::too_many_arguments)]
async fn update_task(
    tx: &mut Transaction<'_, Postgres>,
    actor: &AuthenticatedUser,
    parsed: &ParsedCommand,
    task_id: Uuid,
    expected_entity_version: u64,
    patch: &TaskPatch,
    request_id: Uuid,
    retention_days: i32,
) -> Result<ChangeEvent, ApiError> {
    let project_id = parsed.envelope.project_id;
    let project =
        lock_project_for_write(tx, actor, project_id, parsed.envelope.expected_revision).await?;
    let current_revision = project.current_revision_u64()?;
    require_write_role(tx, actor, project_id).await?;
    let (existing, updated, next_occurrence) = apply_update_task(
        tx,
        actor,
        project_id,
        current_revision,
        task_id,
        expected_entity_version,
        patch,
    )
    .await?;
    let revision = bump_revision(tx, project_id, current_revision, updated.updated_at).await?;
    let mut changes = vec![Change::TaskUpdated {
        task: updated.clone(),
    }];
    if let Some(next_task) = &next_occurrence {
        changes.push(Change::TaskCreated {
            task: next_task.clone(),
        });
    }
    let event = ChangeEvent {
        project_id,
        revision,
        schema_version: SCHEMA_VERSION,
        command_id: parsed.envelope.command_id,
        occurred_at: updated.updated_at,
        changes,
    };
    insert_event(tx, &event, retention_days).await?;
    insert_audit(
        tx,
        actor,
        parsed,
        "task",
        task_id,
        Some(serde_json::to_value(&existing).map_err(|_| ApiError::Internal)?),
        Some(serde_json::to_value(&updated).map_err(|_| ApiError::Internal)?),
        updated.updated_at,
    )
    .await?;
    if let Some(next_task) = &next_occurrence {
        insert_audit(
            tx,
            actor,
            parsed,
            "task",
            next_task.id,
            None,
            Some(serde_json::to_value(next_task).map_err(|_| ApiError::Internal)?),
            updated.updated_at,
        )
        .await?;
    }
    tracing::info!(
        request_id = %request_id,
        client_id = %parsed.envelope.client_id,
        command_id = %parsed.envelope.command_id,
        project_id = %project_id,
        revision,
        entity_id = %task_id,
        entity_version = updated.version,
        "task updated"
    );
    Ok(event)
}

async fn apply_update_task(
    tx: &mut Transaction<'_, Postgres>,
    actor: &AuthenticatedUser,
    project_id: Uuid,
    current_revision: u64,
    task_id: Uuid,
    expected_entity_version: u64,
    patch: &TaskPatch,
) -> Result<(Task, Task, Option<Task>), ApiError> {
    let existing = lock_task(tx, project_id, task_id, current_revision).await?;
    if existing.version != expected_entity_version {
        return Err(ApiError::Conflict {
            current_revision: Some(current_revision),
            entity_id: Some(task_id),
            current_entity_version: Some(existing.version),
        });
    }
    let mut updated = domain::update_task(&existing, patch, actor.id).map_err(ApiError::from)?;
    updated.updated_at = durable_timestamp(updated.updated_at);
    updated.assignee_ids.sort_by_key(ToString::to_string);
    validate_task_links(
        tx,
        project_id,
        task_id,
        updated.parent_task_id,
        &updated.dependency_task_ids,
    )
    .await?;
    // Completed tasks may retain a historical assignee after Workspace
    // member removal. Only validate the replacement set when the caller
    // changes assignees, or when a completed task becomes active again and
    // therefore needs current active project members as assignees.
    let assignees_must_be_active = matches!(patch.assignee_ids, domain::Maybe::Value(_))
        || (existing.status == TaskStatus::Done && updated.status != TaskStatus::Done);
    if assignees_must_be_active {
        validate_assignees(tx, project_id, &updated.assignee_ids).await?;
    }
    let (time_block_start, time_block_duration) = task_time_block_columns(updated.time_block)?;

    sqlx::query(
        r#"
        UPDATE kshift.task SET
            title = $3,
            description_markdown = $4,
            completed_at = CASE WHEN $5 <> 'done' THEN NULL WHEN status <> 'done' THEN $14 ELSE completed_at END,
            status = $5,
            priority = $6,
            planned_on = $7,
            starts_on = $8,
            due_on = $9,
            tags = $10,
            parent_task_id = $11,
            version = $12,
            updated_by = $13,
            updated_at = $14,
            time_block_start_minute = $15,
            time_block_duration_minutes = $16,
            reminder_minutes_before = $17,
            repeat_rule = $18,
            travel_minutes_before = $19
        WHERE id = $1 AND project_id = $2 AND deleted_at IS NULL
        "#,
    )
    .bind(task_id)
    .bind(project_id)
    .bind(&updated.title)
    .bind(&updated.description_markdown)
    .bind(status_to_db(updated.status))
    .bind(priority_to_db(updated.priority))
    .bind(updated.planned_on)
    .bind(updated.starts_on)
    .bind(updated.due_on)
    .bind(&updated.tags)
    .bind(updated.parent_task_id)
    .bind(to_i64(updated.version, "task version")?)
    .bind(actor.id)
    .bind(updated.updated_at)
    .bind(time_block_start)
    .bind(time_block_duration)
    .bind(
        updated
            .reminder_minutes_before
            .map(i16::try_from)
            .transpose()
            .map_err(|_| ApiError::Internal)?,
    )
    .bind(updated.repeat_rule.map(|rule| rule.wire_value()))
    .bind(
        updated
            .travel_minutes_before
            .map(i16::try_from)
            .transpose()
            .map_err(|_| ApiError::Internal)?,
    )
    .execute(&mut **tx)
    .await
    .map_err(|error| command_database_error(error, "update task"))?;
    replace_task_relations(
        tx,
        task_id,
        &updated.assignee_ids,
        &updated.dependency_task_ids,
    )
    .await?;
    let next_occurrence =
        if existing.status != TaskStatus::Done && updated.status == TaskStatus::Done {
            create_next_recurring_occurrence(tx, actor, project_id, &updated, updated.updated_at)
                .await?
        } else {
            None
        };
    Ok((existing, updated, next_occurrence))
}

async fn create_next_recurring_occurrence(
    tx: &mut Transaction<'_, Postgres>,
    actor: &AuthenticatedUser,
    project_id: Uuid,
    completed: &Task,
    now: DateTime<Utc>,
) -> Result<Option<Task>, ApiError> {
    let Some(next) = domain::next_recurring_task(completed, actor.id, now) else {
        return Ok(None);
    };
    let already_exists =
        sqlx::query_scalar::<_, bool>("SELECT EXISTS(SELECT 1 FROM kshift.task WHERE id = $1)")
            .bind(next.id)
            .fetch_one(&mut **tx)
            .await
            .map_err(|error| database_error(error, "check recurring task identity"))?;
    if already_exists {
        return Ok(None);
    }
    let created = apply_create_task(
        tx,
        actor,
        project_id,
        TaskDraft {
            task_id: next.id,
            title: &next.title,
            description_markdown: &next.description_markdown,
            status: next.status,
            priority: next.priority,
            assignee_ids: &next.assignee_ids,
            planned_on: next.planned_on,
            starts_on: next.starts_on,
            due_on: next.due_on,
            tags: &next.tags,
            parent_task_id: next.parent_task_id,
            dependency_task_ids: &next.dependency_task_ids,
            time_block: next.time_block,
            reminder_minutes_before: next.reminder_minutes_before,
            repeat_rule: next.repeat_rule,
            travel_minutes_before: next.travel_minutes_before,
        },
        now,
    )
    .await?;
    Ok(Some(created))
}

async fn delete_task(
    tx: &mut Transaction<'_, Postgres>,
    actor: &AuthenticatedUser,
    parsed: &ParsedCommand,
    task_id: Uuid,
    expected_entity_version: u64,
    request_id: Uuid,
    retention_days: i32,
) -> Result<ChangeEvent, ApiError> {
    let project_id = parsed.envelope.project_id;
    let project =
        lock_project_for_write(tx, actor, project_id, parsed.envelope.expected_revision).await?;
    let current_revision = project.current_revision_u64()?;
    require_write_role(tx, actor, project_id).await?;
    let now = durable_timestamp(Utc::now());
    let (existing, deleted_version) = apply_delete_task(
        tx,
        actor,
        project_id,
        current_revision,
        task_id,
        expected_entity_version,
        now,
    )
    .await?;
    let revision = bump_revision(tx, project_id, current_revision, now).await?;
    let event = ChangeEvent {
        project_id,
        revision,
        schema_version: SCHEMA_VERSION,
        command_id: parsed.envelope.command_id,
        occurred_at: now,
        changes: vec![Change::TaskDeleted { task_id }],
    };
    insert_event(tx, &event, retention_days).await?;
    insert_audit(
        tx,
        actor,
        parsed,
        "task",
        task_id,
        Some(serde_json::to_value(&existing).map_err(|_| ApiError::Internal)?),
        Some(serde_json::json!({
            "id": task_id,
            "version": deleted_version,
            "deleted_at": now
        })),
        now,
    )
    .await?;
    tracing::info!(
        request_id = %request_id,
        project_id = %project_id,
        revision,
        entity_id = %task_id,
        entity_version = deleted_version,
        "task deleted"
    );
    Ok(event)
}

async fn batch_update_tasks(
    tx: &mut Transaction<'_, Postgres>,
    actor: &AuthenticatedUser,
    parsed: &ParsedCommand,
    mutations: &[domain::TaskMutation],
    request_id: Uuid,
    retention_days: i32,
) -> Result<ChangeEvent, ApiError> {
    let project_id = parsed.envelope.project_id;
    let project =
        lock_project_for_write(tx, actor, project_id, parsed.envelope.expected_revision).await?;
    let current_revision = project.current_revision_u64()?;
    require_write_role(tx, actor, project_id).await?;
    let now = durable_timestamp(Utc::now());
    let mut changes = Vec::with_capacity(mutations.len());

    for mutation in mutations {
        match mutation {
            domain::TaskMutation::CreateTask {
                task_id,
                title,
                description_markdown,
                status,
                priority,
                assignee_ids,
                planned_on,
                starts_on,
                due_on,
                tags,
                parent_task_id,
                dependency_task_ids,
                time_block,
                reminder_minutes_before,
                repeat_rule,
                travel_minutes_before,
            } => {
                let task = apply_create_task(
                    tx,
                    actor,
                    project_id,
                    TaskDraft {
                        task_id: *task_id,
                        title,
                        description_markdown,
                        status: *status,
                        priority: *priority,
                        assignee_ids,
                        planned_on: *planned_on,
                        starts_on: *starts_on,
                        due_on: *due_on,
                        tags,
                        parent_task_id: *parent_task_id,
                        dependency_task_ids,
                        time_block: *time_block,
                        reminder_minutes_before: *reminder_minutes_before,
                        repeat_rule: *repeat_rule,
                        travel_minutes_before: *travel_minutes_before,
                    },
                    now,
                )
                .await?;
                insert_audit(
                    tx,
                    actor,
                    parsed,
                    "task",
                    task.id,
                    None,
                    Some(serde_json::to_value(&task).map_err(|_| ApiError::Internal)?),
                    now,
                )
                .await?;
                changes.push(Change::TaskCreated { task });
            }
            domain::TaskMutation::UpdateTask {
                task_id,
                expected_entity_version,
                patch,
            } => {
                let (existing, updated, next_occurrence) = apply_update_task(
                    tx,
                    actor,
                    project_id,
                    current_revision,
                    *task_id,
                    *expected_entity_version,
                    patch,
                )
                .await?;
                insert_audit(
                    tx,
                    actor,
                    parsed,
                    "task",
                    *task_id,
                    Some(serde_json::to_value(&existing).map_err(|_| ApiError::Internal)?),
                    Some(serde_json::to_value(&updated).map_err(|_| ApiError::Internal)?),
                    updated.updated_at,
                )
                .await?;
                if let Some(next_task) = &next_occurrence {
                    insert_audit(
                        tx,
                        actor,
                        parsed,
                        "task",
                        next_task.id,
                        None,
                        Some(serde_json::to_value(next_task).map_err(|_| ApiError::Internal)?),
                        updated.updated_at,
                    )
                    .await?;
                }
                changes.push(Change::TaskUpdated { task: updated });
                if let Some(next_task) = next_occurrence {
                    changes.push(Change::TaskCreated { task: next_task });
                }
            }
            domain::TaskMutation::DeleteTask {
                task_id,
                expected_entity_version,
            } => {
                let (existing, deleted_version) = apply_delete_task(
                    tx,
                    actor,
                    project_id,
                    current_revision,
                    *task_id,
                    *expected_entity_version,
                    now,
                )
                .await?;
                insert_audit(
                    tx,
                    actor,
                    parsed,
                    "task",
                    *task_id,
                    Some(serde_json::to_value(&existing).map_err(|_| ApiError::Internal)?),
                    Some(serde_json::json!({
                        "id": task_id,
                        "version": deleted_version,
                        "deleted_at": now
                    })),
                    now,
                )
                .await?;
                changes.push(Change::TaskDeleted { task_id: *task_id });
            }
        }
    }

    let revision = bump_revision(tx, project_id, current_revision, now).await?;
    let event = ChangeEvent {
        project_id,
        revision,
        schema_version: SCHEMA_VERSION,
        command_id: parsed.envelope.command_id,
        occurred_at: now,
        changes,
    };
    insert_event(tx, &event, retention_days).await?;
    tracing::info!(
        request_id = %request_id,
        project_id = %project_id,
        revision,
        mutation_count = mutations.len(),
        "task batch updated"
    );
    Ok(event)
}

async fn apply_delete_task(
    tx: &mut Transaction<'_, Postgres>,
    actor: &AuthenticatedUser,
    project_id: Uuid,
    current_revision: u64,
    task_id: Uuid,
    expected_entity_version: u64,
    now: DateTime<Utc>,
) -> Result<(Task, u64), ApiError> {
    let existing = lock_task(tx, project_id, task_id, current_revision).await?;
    if existing.version != expected_entity_version {
        return Err(ApiError::Conflict {
            current_revision: Some(current_revision),
            entity_id: Some(task_id),
            current_entity_version: Some(existing.version),
        });
    }
    let deleted_version = existing.version.checked_add(1).ok_or(ApiError::Internal)?;
    sqlx::query(
        r#"
        UPDATE kshift.task SET
            version = $3,
            deleted_at = $4,
            deleted_by = $5,
            updated_by = $5,
            updated_at = $4
        WHERE id = $1 AND project_id = $2 AND deleted_at IS NULL
        "#,
    )
    .bind(task_id)
    .bind(project_id)
    .bind(to_i64(deleted_version, "task version")?)
    .bind(now)
    .bind(actor.id)
    .execute(&mut **tx)
    .await
    .map_err(|error| command_database_error(error, "delete task"))?;
    Ok((existing, deleted_version))
}

fn command_response(event: &ChangeEvent) -> v1::ExecuteCommandResponse {
    v1::ExecuteCommandResponse {
        result: Some(v1::CommandResult {
            command_id: event.command_id.to_string(),
            project_revision: event.revision,
            event: Some(change_event_to_proto(event)),
        }),
    }
}

async fn lock_command_key(
    tx: &mut Transaction<'_, Postgres>,
    client: Uuid,
    command: Uuid,
) -> Result<(), ApiError> {
    sqlx::query("SELECT pg_advisory_xact_lock(hashtextextended($1, 0))")
        .bind(format!("{client}:{command}"))
        .execute(&mut **tx)
        .await
        .map_err(|error| database_error(error, "lock idempotency key"))?;
    Ok(())
}

async fn load_existing_result(
    tx: &mut Transaction<'_, Postgres>,
    client: Uuid,
    command: Uuid,
) -> Result<Option<CommandResultRow>, ApiError> {
    sqlx::query_as::<_, CommandResultRow>("SELECT project_id, actor_id, request_digest, response_payload FROM kshift.command_result WHERE client_id = $1 AND command_id = $2")
        .bind(client).bind(command).fetch_optional(&mut **tx).await
        .map_err(|error| database_error(error, "load idempotency record"))
}

async fn store_command_result(
    tx: &mut Transaction<'_, Postgres>,
    client: Uuid,
    command: Uuid,
    project: Uuid,
    actor: Uuid,
    digest: &[u8],
    payload: Vec<u8>,
) -> Result<(), ApiError> {
    sqlx::query("INSERT INTO kshift.command_result (client_id, command_id, project_id, actor_id, request_digest, response_payload, created_at, expires_at) VALUES ($1, $2, $3, $4, $5, $6, now(), now() + make_interval(days => $7))")
        .bind(client).bind(command).bind(project).bind(actor).bind(digest).bind(payload).bind(IDEMPOTENCY_RETENTION_DAYS)
        .execute(&mut **tx).await.map_err(|error| database_error(error, "store idempotent command result"))?;
    Ok(())
}

fn validate_replay(
    actor: &AuthenticatedUser,
    parsed: &ParsedCommand,
    existing: &CommandResultRow,
) -> Result<(), ApiError> {
    if existing.actor_id != actor.id
        || existing.project_id != parsed.envelope.project_id
        || existing.request_digest != parsed.request_digest
    {
        return Err(ApiError::AlreadyExists(
            "command_id was already used with a different request".to_owned(),
        ));
    }
    Ok(())
}

async fn authorize_for_replay(
    tx: &mut Transaction<'_, Postgres>,
    actor: &AuthenticatedUser,
    project_id: Uuid,
    command: &Command,
) -> Result<(), ApiError> {
    match command {
        Command::CreateProject { workspace_id, .. } => {
            if let Some(workspace_id) = workspace_id {
                let role = access::active_workspace_role(&mut **tx, actor.id, *workspace_id)
                    .await?
                    .ok_or(ApiError::PermissionDenied)?;
                if !role.can_manage_workspace() {
                    return Err(ApiError::PermissionDenied);
                }
            }
            Ok(())
        }
        Command::AddProjectMember { .. } => {
            let access = load_project_management_access(tx, actor.id, project_id, false).await?;
            if access.workspace_role.can_manage_workspace()
                || (access.project_role == Some(ProjectRole::Admin)
                    && access.workspace_role != WorkspaceRole::Guest)
            {
                Ok(())
            } else {
                Err(ApiError::PermissionDenied)
            }
        }
        _ => {
            let role = project_role_for_actor(tx, actor, project_id).await?;
            if role.can_write() {
                Ok(())
            } else {
                Err(ApiError::PermissionDenied)
            }
        }
    }
}

async fn insert_event(
    tx: &mut Transaction<'_, Postgres>,
    event: &ChangeEvent,
    retention_days: i32,
) -> Result<(), ApiError> {
    let payload = change_event_to_proto(event).encode_to_vec();
    if payload.len() > MAX_EVENT_BYTES {
        return Err(ApiError::FailedPrecondition(
            "event exceeds the configured size limit".to_owned(),
        ));
    }
    sqlx::query(
        r#"
        INSERT INTO kshift.change_event (
            project_id, revision, schema_version, command_id, payload, created_at, expires_at
        )
        VALUES ($1, $2, $3, $4, $5, $6, $6 + make_interval(days => $7))
        "#,
    )
    .bind(event.project_id)
    .bind(to_i64(event.revision, "event revision")?)
    .bind(event.schema_version as i32)
    .bind(event.command_id)
    .bind(payload)
    .bind(event.occurred_at)
    .bind(retention_days)
    .execute(&mut **tx)
    .await
    .map_err(|error| command_database_error(error, "insert outbox event"))?;

    sqlx::query("SELECT pg_notify($1, $2)")
        .bind(NOTIFICATION_CHANNEL)
        .bind(event.project_id.to_string())
        .execute(&mut **tx)
        .await
        .map_err(|error| database_error(error, "notify outbox event"))?;
    Ok(())
}

#[allow(clippy::too_many_arguments)]
async fn insert_audit(
    tx: &mut Transaction<'_, Postgres>,
    actor: &AuthenticatedUser,
    parsed: &ParsedCommand,
    entity_type: &str,
    entity_id: Uuid,
    before_data: Option<serde_json::Value>,
    after_data: Option<serde_json::Value>,
    now: DateTime<Utc>,
) -> Result<(), ApiError> {
    sqlx::query(
        r#"
        INSERT INTO kshift.audit_log (
            id, project_id, actor_id, client_id, command_id, command_name,
            entity_type, entity_id, before_data, after_data, occurred_at
        )
        VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11)
        "#,
    )
    .bind(Uuid::new_v4())
    .bind(parsed.envelope.project_id)
    .bind(actor.id)
    .bind(parsed.envelope.client_id)
    .bind(parsed.envelope.command_id)
    .bind(parsed.envelope.command.name())
    .bind(entity_type)
    .bind(entity_id)
    .bind(before_data)
    .bind(after_data)
    .bind(now)
    .execute(&mut **tx)
    .await
    .map_err(|error| database_error(error, "insert audit record"))?;
    Ok(())
}

async fn bump_revision(
    tx: &mut Transaction<'_, Postgres>,
    project_id: Uuid,
    previous_revision: u64,
    now: DateTime<Utc>,
) -> Result<u64, ApiError> {
    let revision = sqlx::query_scalar::<_, i64>(
        r#"
        UPDATE kshift.project
        SET current_revision = current_revision + 1, updated_at = $2
        WHERE id = $1 AND current_revision = $3
        RETURNING current_revision
        "#,
    )
    .bind(project_id)
    .bind(now)
    .bind(to_i64(previous_revision, "project revision")?)
    .fetch_optional(&mut **tx)
    .await
    .map_err(|error| database_error(error, "increment project revision"))?
    .ok_or(ApiError::Conflict {
        current_revision: Some(previous_revision),
        entity_id: None,
        current_entity_version: None,
    })?;
    u64::try_from(revision).map_err(|_| ApiError::Internal)
}

async fn load_project_members(
    tx: &mut Transaction<'_, Postgres>,
    project_id: Uuid,
) -> Result<Vec<ProjectMember>, ApiError> {
    let rows = sqlx::query_as::<_, MemberRow>(
        r#"
        SELECT pm.user_id, u.display_name, pm.role
        FROM kshift.project_member pm
        JOIN kshift.project p ON p.id = pm.project_id
        JOIN kshift.workspace_member wm
          ON wm.workspace_id = p.workspace_id
         AND wm.user_id = pm.user_id
        JOIN kshift.app_user u ON u.id = pm.user_id AND u.is_active = true
        WHERE pm.project_id = $1
        ORDER BY u.display_name, pm.user_id
        "#,
    )
    .bind(project_id)
    .fetch_all(&mut **tx)
    .await
    .map_err(|error| database_error(error, "load project members"))?;
    rows.into_iter().map(TryInto::try_into).collect()
}

async fn load_project_tasks(
    tx: &mut Transaction<'_, Postgres>,
    project_id: Uuid,
) -> Result<Vec<Task>, ApiError> {
    let rows = sqlx::query_as::<_, TaskRow>(
        r#"
        SELECT id, project_id, title, description_markdown, status, priority,
               planned_on, starts_on, due_on, tags, parent_task_id, version,
               created_by, updated_by, created_at, updated_at,
               time_block_start_minute, time_block_duration_minutes,
               reminder_minutes_before, repeat_rule, travel_minutes_before
        FROM kshift.task
        WHERE project_id = $1 AND deleted_at IS NULL
        ORDER BY planned_on, created_at, id
        "#,
    )
    .bind(project_id)
    .fetch_all(&mut **tx)
    .await
    .map_err(|error| database_error(error, "load project tasks"))?;
    let (assignees, dependencies) = load_project_relations(tx, project_id).await?;
    rows.into_iter()
        .map(|row| {
            let task_id = row.id;
            row.into_domain(
                assignees.get(&task_id).cloned().unwrap_or_default(),
                dependencies.get(&task_id).cloned().unwrap_or_default(),
            )
        })
        .collect()
}

async fn load_project_audit(
    tx: &mut Transaction<'_, Postgres>,
    project_id: Uuid,
) -> Result<Vec<ProjectAuditEntry>, ApiError> {
    let mut rows = sqlx::query_as::<_, AuditRow>(
        r#"
        SELECT a.id, COALESCE(a.project_revision, e.revision) AS revision,
               a.actor_id, a.command_name, a.entity_type, a.entity_id,
               a.summary_label AS label,
               a.occurred_at
        FROM kshift.audit_log a
        LEFT JOIN kshift.change_event e
          ON a.project_revision IS NULL AND e.project_id = a.project_id AND e.command_id = a.command_id
        WHERE a.project_id = $1
        ORDER BY a.occurred_at DESC, a.id DESC
        LIMIT $2
        "#,
    )
    .bind(project_id)
    .bind(MAX_AUDIT_ENTRIES)
    .fetch_all(&mut **tx)
    .await
    .map_err(|error| database_error(error, "load project audit entries"))?;
    rows.reverse();
    rows.into_iter().map(AuditRow::into_domain).collect()
}

async fn load_project_relations(
    tx: &mut Transaction<'_, Postgres>,
    project_id: Uuid,
) -> Result<(HashMap<Uuid, Vec<Uuid>>, HashMap<Uuid, Vec<Uuid>>), ApiError> {
    let assignee_rows = sqlx::query_as::<_, TaskAssigneeRow>(
        r#"
        SELECT ta.task_id, ta.user_id
        FROM kshift.task_assignee ta
        JOIN kshift.task t ON t.id = ta.task_id
        WHERE t.project_id = $1 AND t.deleted_at IS NULL
        ORDER BY ta.task_id, ta.user_id
        "#,
    )
    .bind(project_id)
    .fetch_all(&mut **tx)
    .await
    .map_err(|error| database_error(error, "load task assignees"))?;
    let dependency_rows = sqlx::query_as::<_, TaskDependencyRow>(
        r#"
        SELECT td.task_id, td.depends_on_task_id
        FROM kshift.task_dependency td
        JOIN kshift.task t ON t.id = td.task_id
        WHERE t.project_id = $1 AND t.deleted_at IS NULL
        ORDER BY td.task_id, td.depends_on_task_id
        "#,
    )
    .bind(project_id)
    .fetch_all(&mut **tx)
    .await
    .map_err(|error| database_error(error, "load task dependencies"))?;

    let mut assignees = HashMap::<Uuid, Vec<Uuid>>::new();
    for row in assignee_rows {
        assignees.entry(row.task_id).or_default().push(row.user_id);
    }
    let mut dependencies = HashMap::<Uuid, Vec<Uuid>>::new();
    for row in dependency_rows {
        dependencies
            .entry(row.task_id)
            .or_default()
            .push(row.depends_on_task_id);
    }
    Ok((assignees, dependencies))
}

async fn lock_task(
    tx: &mut Transaction<'_, Postgres>,
    project_id: Uuid,
    task_id: Uuid,
    current_revision: u64,
) -> Result<Task, ApiError> {
    let row = sqlx::query_as::<_, TaskRow>(
        r#"
        SELECT id, project_id, title, description_markdown, status, priority,
               planned_on, starts_on, due_on, tags, parent_task_id, version,
               created_by, updated_by, created_at, updated_at,
               time_block_start_minute, time_block_duration_minutes,
               reminder_minutes_before, repeat_rule, travel_minutes_before
        FROM kshift.task
        WHERE id = $1 AND project_id = $2 AND deleted_at IS NULL
        FOR UPDATE
        "#,
    )
    .bind(task_id)
    .bind(project_id)
    .fetch_optional(&mut **tx)
    .await
    .map_err(|error| database_error(error, "lock task"))?
    .ok_or(ApiError::Conflict {
        current_revision: Some(current_revision),
        entity_id: Some(task_id),
        current_entity_version: None,
    })?;

    let assignee_ids = sqlx::query_scalar::<_, Uuid>(
        "SELECT user_id FROM kshift.task_assignee WHERE task_id = $1 ORDER BY user_id",
    )
    .bind(task_id)
    .fetch_all(&mut **tx)
    .await
    .map_err(|error| database_error(error, "load task assignees"))?;
    let dependency_task_ids = sqlx::query_scalar::<_, Uuid>(
        "SELECT depends_on_task_id FROM kshift.task_dependency WHERE task_id = $1 ORDER BY depends_on_task_id",
    )
    .bind(task_id)
    .fetch_all(&mut **tx)
    .await
    .map_err(|error| database_error(error, "load task dependencies"))?;
    row.into_domain(assignee_ids, dependency_task_ids)
}

async fn replace_task_relations(
    tx: &mut Transaction<'_, Postgres>,
    task_id: Uuid,
    assignee_ids: &[Uuid],
    dependency_task_ids: &[Uuid],
) -> Result<(), ApiError> {
    sqlx::query("DELETE FROM kshift.task_assignee WHERE task_id = $1")
        .bind(task_id)
        .execute(&mut **tx)
        .await
        .map_err(|error| database_error(error, "clear task assignees"))?;
    sqlx::query("DELETE FROM kshift.task_dependency WHERE task_id = $1")
        .bind(task_id)
        .execute(&mut **tx)
        .await
        .map_err(|error| database_error(error, "clear task dependencies"))?;

    for user_id in assignee_ids {
        sqlx::query("INSERT INTO kshift.task_assignee (task_id, user_id) VALUES ($1, $2)")
            .bind(task_id)
            .bind(user_id)
            .execute(&mut **tx)
            .await
            .map_err(|error| command_database_error(error, "insert task assignee"))?;
    }
    for dependency_id in dependency_task_ids {
        sqlx::query(
            "INSERT INTO kshift.task_dependency (task_id, depends_on_task_id) VALUES ($1, $2)",
        )
        .bind(task_id)
        .bind(dependency_id)
        .execute(&mut **tx)
        .await
        .map_err(|error| command_database_error(error, "insert task dependency"))?;
    }
    Ok(())
}

async fn validate_assignees(
    tx: &mut Transaction<'_, Postgres>,
    project_id: Uuid,
    assignee_ids: &[Uuid],
) -> Result<(), ApiError> {
    if assignee_ids.is_empty() {
        return Ok(());
    }
    let rows = sqlx::query_scalar::<_, Uuid>(
        r#"
        SELECT u.id
        FROM kshift.app_user u
        JOIN kshift.project_member pm ON pm.user_id = u.id
        JOIN kshift.project p ON p.id = pm.project_id
        JOIN kshift.workspace_member wm
          ON wm.workspace_id = p.workspace_id
         AND wm.user_id = u.id
        WHERE pm.project_id = $1 AND u.id = ANY($2) AND u.is_active = true
        FOR SHARE OF u, pm, wm
        "#,
    )
    .bind(project_id)
    .bind(assignee_ids)
    .fetch_all(&mut **tx)
    .await
    .map_err(|error| database_error(error, "validate assignees"))?;
    if rows.len() != assignee_ids.len() {
        return Err(ApiError::InvalidArgument(
            "assignee_ids contains an inactive user or a non-project member".to_owned(),
        ));
    }
    Ok(())
}

async fn validate_task_links(
    tx: &mut Transaction<'_, Postgres>,
    project_id: Uuid,
    task_id: Uuid,
    parent_task_id: Option<Uuid>,
    dependency_task_ids: &[Uuid],
) -> Result<(), ApiError> {
    if let Some(parent_task_id) = parent_task_id {
        let parent = sqlx::query_scalar::<_, Uuid>(
            r#"
            SELECT id FROM kshift.task
            WHERE id = $1 AND project_id = $2 AND deleted_at IS NULL
            FOR SHARE
            "#,
        )
        .bind(parent_task_id)
        .bind(project_id)
        .fetch_optional(&mut **tx)
        .await
        .map_err(|error| database_error(error, "validate parent task"))?;
        if parent.is_none() {
            return Err(ApiError::InvalidArgument(
                "parent_task_id is not an active task in this project".to_owned(),
            ));
        }
    }

    if !dependency_task_ids.is_empty() {
        if dependency_task_ids.contains(&task_id) {
            return Err(ApiError::InvalidArgument(
                "dependency_task_ids must not reference the task itself".to_owned(),
            ));
        }
        let rows = sqlx::query_scalar::<_, Uuid>(
            r#"
            SELECT id FROM kshift.task
            WHERE project_id = $1 AND deleted_at IS NULL AND id = ANY($2)
            FOR SHARE
            "#,
        )
        .bind(project_id)
        .bind(dependency_task_ids)
        .fetch_all(&mut **tx)
        .await
        .map_err(|error| database_error(error, "validate dependency tasks"))?;
        if rows.len() != dependency_task_ids.len() {
            return Err(ApiError::InvalidArgument(
                "dependency_task_ids contains a missing or unauthorized task".to_owned(),
            ));
        }
    }
    Ok(())
}

struct ProjectAccessRow {
    project: ProjectRow,
    role: ProjectRole,
}

struct ProjectManagementAccess {
    project: ProjectRow,
    workspace_role: WorkspaceRole,
    project_role: Option<ProjectRole>,
}

async fn load_authorized_project(
    tx: &mut Transaction<'_, Postgres>,
    actor: &AuthenticatedUser,
    project_id: Uuid,
    for_update: bool,
) -> Result<ProjectAccessRow, ApiError> {
    let sql = if for_update {
        r#"
        SELECT p.id, p.workspace_id, p.name, p.time_zone, p.current_revision,
               p.created_at, p.updated_at, pm.role
        FROM kshift.project p
        JOIN kshift.project_member pm ON pm.project_id = p.id
        JOIN kshift.workspace_member wm
          ON wm.workspace_id = p.workspace_id
         AND wm.user_id = pm.user_id
        JOIN kshift.app_user u ON u.id = pm.user_id AND u.is_active = true
        WHERE p.id = $1 AND pm.user_id = $2
        FOR UPDATE OF p FOR SHARE OF wm
        "#
    } else {
        r#"
        SELECT p.id, p.workspace_id, p.name, p.time_zone, p.current_revision,
               p.created_at, p.updated_at, pm.role
        FROM kshift.project p
        JOIN kshift.project_member pm ON pm.project_id = p.id
        JOIN kshift.workspace_member wm
          ON wm.workspace_id = p.workspace_id
         AND wm.user_id = pm.user_id
        JOIN kshift.app_user u ON u.id = pm.user_id AND u.is_active = true
        WHERE p.id = $1 AND pm.user_id = $2
        "#
    };
    let row = sqlx::query_as::<_, ProjectAccessDbRow>(sql)
        .bind(project_id)
        .bind(actor.id)
        .fetch_optional(&mut **tx)
        .await
        .map_err(|error| database_error(error, "authorize project"))?
        .ok_or(ApiError::PermissionDenied)?;
    Ok(ProjectAccessRow {
        project: row.project,
        role: role_from_db(&row.role)?,
    })
}

async fn load_project_management_access(
    tx: &mut Transaction<'_, Postgres>,
    actor_id: Uuid,
    project_id: Uuid,
    for_update: bool,
) -> Result<ProjectManagementAccess, ApiError> {
    #[derive(sqlx::FromRow)]
    struct ManagementDbRow {
        #[sqlx(flatten)]
        project: ProjectRow,
        workspace_role: String,
        project_role: Option<String>,
    }

    let sql = if for_update {
        r#"
        SELECT p.id, p.workspace_id, p.name, p.time_zone, p.current_revision,
               p.created_at, p.updated_at, wm.role AS workspace_role, pm.role AS project_role
        FROM kshift.project p
        JOIN kshift.workspace_member wm
          ON wm.workspace_id = p.workspace_id
         AND wm.user_id = $2
        JOIN kshift.app_user u ON u.id = wm.user_id AND u.is_active = true
        LEFT JOIN kshift.project_member pm
          ON pm.project_id = p.id
         AND pm.user_id = $2
        WHERE p.id = $1
        FOR UPDATE OF p FOR SHARE OF wm
        "#
    } else {
        r#"
        SELECT p.id, p.workspace_id, p.name, p.time_zone, p.current_revision,
               p.created_at, p.updated_at, wm.role AS workspace_role, pm.role AS project_role
        FROM kshift.project p
        JOIN kshift.workspace_member wm
          ON wm.workspace_id = p.workspace_id
         AND wm.user_id = $2
        JOIN kshift.app_user u ON u.id = wm.user_id AND u.is_active = true
        LEFT JOIN kshift.project_member pm
          ON pm.project_id = p.id
         AND pm.user_id = $2
        WHERE p.id = $1
        "#
    };
    let row = sqlx::query_as::<_, ManagementDbRow>(sql)
        .bind(project_id)
        .bind(actor_id)
        .fetch_optional(&mut **tx)
        .await
        .map_err(|error| database_error(error, "load project management access"))?
        .ok_or(ApiError::PermissionDenied)?;
    Ok(ProjectManagementAccess {
        project: row.project,
        workspace_role: workspace_role_from_db(&row.workspace_role)?,
        project_role: row.project_role.as_deref().map(role_from_db).transpose()?,
    })
}

async fn lock_project_for_write(
    tx: &mut Transaction<'_, Postgres>,
    actor: &AuthenticatedUser,
    project_id: Uuid,
    expected_revision: Option<u64>,
) -> Result<ProjectRow, ApiError> {
    let access = load_authorized_project(tx, actor, project_id, true).await?;
    let current_revision = access.project.current_revision_u64()?;
    if let Some(expected_revision) = expected_revision {
        check_expected_revision(current_revision, expected_revision)?;
    }
    Ok(access.project)
}

async fn project_role_for_actor(
    tx: &mut Transaction<'_, Postgres>,
    actor: &AuthenticatedUser,
    project_id: Uuid,
) -> Result<ProjectRole, ApiError> {
    Ok(load_authorized_project(tx, actor, project_id, false)
        .await?
        .role)
}

async fn require_write_role(
    tx: &mut Transaction<'_, Postgres>,
    actor: &AuthenticatedUser,
    project_id: Uuid,
) -> Result<(), ApiError> {
    if project_role_for_actor(tx, actor, project_id)
        .await?
        .can_write()
    {
        Ok(())
    } else {
        Err(ApiError::PermissionDenied)
    }
}

fn check_expected_revision(current: u64, expected: u64) -> Result<(), ApiError> {
    if current == expected {
        Ok(())
    } else {
        Err(ApiError::Conflict {
            current_revision: Some(current),
            entity_id: None,
            current_entity_version: None,
        })
    }
}

async fn fetch_event_page(
    pool: &PgPool,
    actor: &AuthenticatedUser,
    project_id: Uuid,
    since_revision: u64,
    batch_size: i64,
) -> Result<EventPage, ApiError> {
    let mut tx = pool
        .begin()
        .await
        .map_err(|error| database_error(error, "begin event stream query"))?;
    sqlx::query("SET TRANSACTION ISOLATION LEVEL REPEATABLE READ, READ ONLY")
        .execute(&mut *tx)
        .await
        .map_err(|error| database_error(error, "configure event stream query"))?;
    let access = load_authorized_project(&mut tx, actor, project_id, false).await?;
    let current_revision = access.project.current_revision_u64()?;
    if since_revision > current_revision {
        tx.rollback()
            .await
            .map_err(|error| database_error(error, "finish event stream query"))?;
        return Ok(EventPage {
            current_revision,
            events: Vec::new(),
            reset: Some(reset_required(
                current_revision,
                current_revision,
                ResetReason::AheadOfServer,
            )),
        });
    }

    let watch_floor = sqlx::query_scalar::<_, Option<i64>>(
        "SELECT legacy_watch_floor FROM kshift.project WHERE id = $1",
    )
    .bind(project_id)
    .fetch_one(&mut *tx)
    .await
    .map_err(|error| database_error(error, "read legacy watch boundary"))?
    .and_then(|revision| u64::try_from(revision).ok());
    if let Some(floor) = watch_floor.filter(|floor| since_revision < *floor) {
        return Ok(EventPage {
            current_revision,
            events: Vec::new(),
            reset: Some(reset_required(
                current_revision,
                floor,
                ResetReason::CorruptStream,
            )),
        });
    }

    let minimum_revision = sqlx::query_scalar::<_, Option<i64>>(
        "SELECT min(revision) FROM kshift.change_event WHERE project_id = $1 AND expires_at > now()",
    )
    .bind(project_id)
    .fetch_one(&mut *tx)
    .await
    .map_err(|error| database_error(error, "read outbox retention boundary"))?
    .and_then(|value| u64::try_from(value).ok());

    if since_revision < current_revision {
        let Some(minimum_revision) = minimum_revision else {
            tx.rollback()
                .await
                .map_err(|error| database_error(error, "finish empty event stream query"))?;
            return Ok(EventPage {
                current_revision,
                events: Vec::new(),
                reset: Some(reset_required(
                    current_revision,
                    current_revision,
                    ResetReason::CorruptStream,
                )),
            });
        };
        if since_revision < minimum_revision.saturating_sub(1) {
            tx.rollback()
                .await
                .map_err(|error| database_error(error, "finish retained event stream query"))?;
            return Ok(EventPage {
                current_revision,
                events: Vec::new(),
                reset: Some(reset_required(
                    current_revision,
                    minimum_revision,
                    ResetReason::RetentionGap,
                )),
            });
        }
    }

    let rows = sqlx::query_as::<_, EventRow>(
        r#"
        SELECT revision, schema_version, payload
        FROM kshift.change_event
        WHERE project_id = $1 AND revision > $2 AND expires_at > now()
        ORDER BY revision
        LIMIT $3
        "#,
    )
    .bind(project_id)
    .bind(to_i64(since_revision, "since revision")?)
    .bind(batch_size)
    .fetch_all(&mut *tx)
    .await
    .map_err(|error| database_error(error, "read outbox events"))?;

    tx.commit()
        .await
        .map_err(|error| database_error(error, "commit event stream query"))?;

    // The revision and this page came from the same snapshot. A short page
    // that falls short of its head proves a hole, independent of prior polls.
    if (rows.len() as i64) < batch_size
        && rows
            .last()
            .and_then(|row| u64::try_from(row.revision).ok())
            .unwrap_or(since_revision)
            < current_revision
    {
        return Ok(EventPage {
            current_revision,
            events: Vec::new(),
            reset: Some(reset_required(
                current_revision,
                minimum_revision.unwrap_or(current_revision),
                ResetReason::CorruptStream,
            )),
        });
    }

    let mut expected_revision = since_revision.checked_add(1).ok_or(ApiError::Internal)?;
    let mut events = Vec::with_capacity(rows.len());
    for row in rows {
        let revision = u64::try_from(row.revision).map_err(|_| ApiError::Internal)?;
        if revision != expected_revision {
            return Ok(EventPage {
                current_revision,
                events: Vec::new(),
                reset: Some(reset_required(
                    current_revision,
                    revision,
                    ResetReason::CorruptStream,
                )),
            });
        }
        if row.schema_version != SCHEMA_VERSION as i32 {
            return Ok(EventPage {
                current_revision,
                events: Vec::new(),
                reset: Some(reset_required(
                    current_revision,
                    minimum_revision.unwrap_or(revision),
                    ResetReason::SchemaMismatch,
                )),
            });
        }
        let protobuf = v1::ProjectChangeEvent::decode(row.payload.as_slice())
            .map_err(|_| ApiError::FailedPrecondition("stored event is invalid".to_owned()))?;
        let event = collapse_change_event(protobuf, project_id)?;
        if event.revision != revision || event.schema_version != SCHEMA_VERSION {
            return Ok(EventPage {
                current_revision,
                events: Vec::new(),
                reset: Some(reset_required(
                    current_revision,
                    minimum_revision.unwrap_or(revision),
                    ResetReason::CorruptStream,
                )),
            });
        }
        events.push(event);
        expected_revision = expected_revision.checked_add(1).ok_or(ApiError::Internal)?;
    }

    Ok(EventPage {
        current_revision,
        events,
        reset: None,
    })
}

fn reset_required(
    current_revision: u64,
    minimum_retained_revision: u64,
    reason: ResetReason,
) -> CoreWatchReset {
    CoreWatchReset {
        current_revision,
        minimum_retained_revision,
        reason,
    }
}

fn core_watch_event_to_proto(event: CoreWatchEvent) -> v1::WatchProjectChangesResponse {
    let payload = match event {
        CoreWatchEvent::Change(event) => {
            v1::watch_project_changes_response::Payload::Event(change_event_to_proto(&event))
        }
        CoreWatchEvent::ResetRequired(reset) => {
            v1::watch_project_changes_response::Payload::ResetRequired(v1::ResetRequired {
                current_revision: reset.current_revision,
                minimum_retained_revision: reset.minimum_retained_revision,
                reason: reset_reason_to_string(reset.reason).to_owned(),
            })
        }
        CoreWatchEvent::Heartbeat {
            project_revision,
            sent_at,
        } => v1::watch_project_changes_response::Payload::Heartbeat(v1::Heartbeat {
            project_revision,
            sent_at: Some(prost_types_timestamp(sent_at)),
        }),
    };
    v1::WatchProjectChangesResponse {
        payload: Some(payload),
    }
}

fn plan_actor_role_from_project(role: ProjectRole) -> PlanActorRole {
    match role {
        ProjectRole::Viewer => PlanActorRole::Viewer,
        ProjectRole::Editor => PlanActorRole::Editor,
        ProjectRole::Admin => PlanActorRole::Admin,
    }
}

fn plan_snapshot_from_project(project: &ProjectSnapshot) -> Result<PlanDepthSnapshot, ApiError> {
    let colors = ["#2F7CF6", "#2F9E6B", "#D26A3B", "#8A63D2", "#0891B2"];
    let people = project
        .members
        .iter()
        .enumerate()
        .map(|(index, member)| kshift_core::Person {
            id: member.user_id.to_string(),
            name: member.display_name.clone(),
            initials: initials(&member.display_name),
            color_hex: colors[index % colors.len()].to_owned(),
        })
        .collect::<Vec<_>>();
    let tasks = project
        .tasks
        .iter()
        .enumerate()
        .map(|(index, task)| -> Result<PlanTask, ApiError> {
            Ok(PlanTask {
                id: task.id.to_string(),
                project_id: task.project_id.to_string(),
                parent_id: task.parent_task_id.map(|value| value.to_string()),
                title: task.title.clone(),
                description_markdown: task.description_markdown.clone(),
                status: plan_status(task.status),
                priority: plan_priority(task.priority),
                assignee_id: task.assignee_ids.first().map(ToString::to_string),
                assignee_ids: task.assignee_ids.iter().map(ToString::to_string).collect(),
                starts_on: task.starts_on.unwrap_or(task.planned_on),
                due_on: task.due_on.unwrap_or(task.planned_on),
                estimate_minutes: 0,
                position: i64::try_from(index).map_err(|_| ApiError::Internal)?,
                version: task.version,
                completed_at: None,
                starts_on_is_fallback: task.starts_on.is_none(),
                due_on_is_fallback: task.due_on.is_none(),
            })
        })
        .collect::<Result<Vec<_>, _>>()?;
    let dependencies = project
        .tasks
        .iter()
        .flat_map(|task| {
            task.dependency_task_ids
                .iter()
                .map(move |dependency| TaskDependency {
                    task_id: task.id.to_string(),
                    depends_on_task_id: dependency.to_string(),
                })
        })
        .collect();
    let history = project
        .audit
        .iter()
        .take(usize::try_from(MAX_AUDIT_ENTRIES).unwrap_or(100))
        .map(|entry| PlanHistoryEntry {
            id: entry.id.to_string(),
            revision: entry.revision.unwrap_or(project.project.current_revision),
            actor_id: entry.actor_id.to_string(),
            action: entry.action.clone(),
            summary: entry.summary.clone(),
            occurred_at: entry.occurred_at.to_rfc3339(),
            restored_from_revision: None,
            content_sha256: hex::encode(Sha256::digest(
                format!("{}:{}:{}", entry.id, entry.action, entry.summary).as_bytes(),
            )),
        })
        .collect();
    Ok(PlanDepthSnapshot {
        project: PlanProject {
            id: project.project.id.to_string(),
            name: project.project.name.clone(),
            revision: project.project.current_revision,
            schema_version: PLAN_SCHEMA_VERSION,
            time_zone: project.project.time_zone.clone(),
        },
        people,
        tasks,
        dependencies,
        reschedules: Vec::new(),
        attachments: Vec::new(),
        attachment_links: Vec::new(),
        history,
    })
}

fn plan_priority(value: TaskPriority) -> kshift_core::TaskPriority {
    match value {
        TaskPriority::None => kshift_core::TaskPriority::None,
        TaskPriority::Low => kshift_core::TaskPriority::Low,
        TaskPriority::Medium => kshift_core::TaskPriority::Medium,
        TaskPriority::High => kshift_core::TaskPriority::High,
        TaskPriority::Urgent => kshift_core::TaskPriority::Urgent,
    }
}

fn plan_status(value: TaskStatus) -> kshift_core::TaskStatus {
    match value {
        TaskStatus::Todo => kshift_core::TaskStatus::Todo,
        TaskStatus::InProgress => kshift_core::TaskStatus::InProgress,
        TaskStatus::Blocked => kshift_core::TaskStatus::Blocked,
        TaskStatus::Done => kshift_core::TaskStatus::Done,
    }
}

fn initials(value: &str) -> String {
    value
        .split_whitespace()
        .filter_map(|part| part.chars().next())
        .take(2)
        .collect::<String>()
        .to_uppercase()
}

fn parse_date(value: &str, field: &str) -> Result<NaiveDate, ApiError> {
    NaiveDate::parse_from_str(value, "%Y-%m-%d")
        .map_err(|_| ApiError::InvalidArgument(format!("{field} must use YYYY-MM-DD")))
}

fn parse_uuid(value: &str, field: &str) -> Result<Uuid, ApiError> {
    Uuid::parse_str(value).map_err(|_| ApiError::InvalidArgument(format!("{field} must be a UUID")))
}

fn role_to_db(role: ProjectRole) -> &'static str {
    match role {
        ProjectRole::Viewer => "viewer",
        ProjectRole::Editor => "editor",
        ProjectRole::Admin => "admin",
    }
}

fn role_from_db(value: &str) -> Result<ProjectRole, ApiError> {
    match value {
        "viewer" => Ok(ProjectRole::Viewer),
        "editor" => Ok(ProjectRole::Editor),
        "admin" => Ok(ProjectRole::Admin),
        _ => Err(ApiError::Internal),
    }
}

fn workspace_role_from_db(value: &str) -> Result<WorkspaceRole, ApiError> {
    match value {
        "owner" => Ok(WorkspaceRole::Owner),
        "admin" => Ok(WorkspaceRole::Admin),
        "member" => Ok(WorkspaceRole::Member),
        "guest" => Ok(WorkspaceRole::Guest),
        _ => Err(ApiError::Internal),
    }
}

fn status_to_db(status: TaskStatus) -> &'static str {
    match status {
        TaskStatus::Todo => "todo",
        TaskStatus::InProgress => "in_progress",
        TaskStatus::Blocked => "blocked",
        TaskStatus::Done => "done",
    }
}

fn status_from_db(value: &str) -> Result<TaskStatus, ApiError> {
    match value {
        "todo" => Ok(TaskStatus::Todo),
        "in_progress" => Ok(TaskStatus::InProgress),
        "blocked" => Ok(TaskStatus::Blocked),
        "done" => Ok(TaskStatus::Done),
        _ => Err(ApiError::Internal),
    }
}

fn priority_to_db(priority: TaskPriority) -> i16 {
    match priority {
        TaskPriority::None => 1,
        TaskPriority::Low => 2,
        TaskPriority::Medium => 3,
        TaskPriority::High => 4,
        TaskPriority::Urgent => 5,
    }
}

fn priority_from_db(value: i16) -> Result<TaskPriority, ApiError> {
    match value {
        1 => Ok(TaskPriority::None),
        2 => Ok(TaskPriority::Low),
        3 => Ok(TaskPriority::Medium),
        4 => Ok(TaskPriority::High),
        5 => Ok(TaskPriority::Urgent),
        _ => Err(ApiError::Internal),
    }
}

fn to_i64(value: u64, field: &str) -> Result<i64, ApiError> {
    i64::try_from(value).map_err(|_| {
        tracing::error!(
            field = field,
            value,
            "integer value exceeds PostgreSQL bigint"
        );
        ApiError::Internal
    })
}

fn database_error(error: sqlx::Error, operation: &'static str) -> ApiError {
    tracing::error!(operation = operation, error = %error, "database operation failed");
    ApiError::Internal
}

fn command_database_error(error: sqlx::Error, operation: &'static str) -> ApiError {
    if let sqlx::Error::Database(database) = &error {
        match database.code().as_deref() {
            Some("23505") => {
                return ApiError::AlreadyExists("entity already exists".to_owned());
            }
            Some("23503") | Some("23514") | Some("22001") | Some("22P02") => {
                return ApiError::InvalidArgument("command violates a data constraint".to_owned());
            }
            _ => {}
        }
    }
    database_error(error, operation)
}

// PostgreSQL stores microseconds. Publish the exact same instant in the
// outbox and idempotent response that a later snapshot reads from the row.
fn durable_timestamp(value: DateTime<Utc>) -> DateTime<Utc> {
    DateTime::from_timestamp_micros(value.timestamp_micros()).expect("valid UTC timestamp")
}

fn prost_types_timestamp(value: DateTime<Utc>) -> prost_types::Timestamp {
    prost_types::Timestamp {
        seconds: value.timestamp(),
        nanos: value.timestamp_subsec_nanos() as i32,
    }
}

fn audit_summary(action: &str, label: Option<&str>) -> String {
    let label = label.unwrap_or("未知对象");
    let verb = match action {
        "create_project" => "创建项目",
        "add_project_member" => "更新成员",
        "create_task" => "创建任务",
        "update_task" => "更新任务",
        "delete_task" => "删除任务",
        "batch_update_tasks" => "批量更新任务",
        "linked_reschedule" => "联动改期",
        "task_rescheduled" => "改期",
        "status_changed" => "更新任务状态",
        "rollback" => "回退项目",
        _ => "更新项目",
    };
    format!("{verb} {label}")
}

#[derive(sqlx::FromRow)]
struct CommandResultRow {
    project_id: Uuid,
    actor_id: Uuid,
    request_digest: Vec<u8>,
    response_payload: Vec<u8>,
}

#[derive(Clone, sqlx::FromRow)]
struct ProjectRow {
    id: Uuid,
    workspace_id: Uuid,
    name: String,
    time_zone: String,
    current_revision: i64,
    created_at: DateTime<Utc>,
    updated_at: DateTime<Utc>,
}

#[derive(sqlx::FromRow)]
struct ProjectOverviewStatsRow {
    member_count: i64,
    task_count: i64,
    todo_count: i64,
    in_progress_count: i64,
    blocked_count: i64,
    done_count: i64,
    none_priority_count: i64,
    low_priority_count: i64,
    medium_priority_count: i64,
    high_priority_count: i64,
    urgent_priority_count: i64,
}

#[derive(sqlx::FromRow)]
struct ProjectOverviewDbRow {
    #[sqlx(flatten)]
    project: ProjectRow,
    role: Option<String>,
    #[sqlx(flatten)]
    stats: ProjectOverviewStatsRow,
}

impl ProjectOverviewDbRow {
    fn into_projection(
        self,
        generated_at: DateTime<Utc>,
    ) -> Result<ProjectOverviewProjection, ApiError> {
        self.stats
            .into_projection(self.project.try_into_domain()?, generated_at)
    }
}

impl ProjectOverviewStatsRow {
    fn into_projection(
        self,
        project: domain::Project,
        generated_at: DateTime<Utc>,
    ) -> Result<ProjectOverviewProjection, ApiError> {
        let revision = project.current_revision;
        let member_count = count_to_usize(self.member_count, "overview member count")?;
        let task_count = count_to_usize(self.task_count, "overview task count")?;
        let mut status_counts = BTreeMap::new();
        for (status, count) in [
            ("todo", self.todo_count),
            ("in_progress", self.in_progress_count),
            ("blocked", self.blocked_count),
            ("done", self.done_count),
        ] {
            if count > 0 {
                status_counts.insert(
                    status.to_owned(),
                    count_to_usize(count, "overview status count")?,
                );
            }
        }
        let mut priority_counts = BTreeMap::new();
        for (priority, count) in [
            ("none", self.none_priority_count),
            ("low", self.low_priority_count),
            ("medium", self.medium_priority_count),
            ("high", self.high_priority_count),
            ("urgent", self.urgent_priority_count),
        ] {
            if count > 0 {
                priority_counts.insert(
                    priority.to_owned(),
                    count_to_usize(count, "overview priority count")?,
                );
            }
        }
        Ok(ProjectOverviewProjection {
            project,
            revision,
            generated_at,
            member_count,
            task_count,
            status_counts,
            priority_counts,
        })
    }
}

fn count_to_usize(value: i64, field: &str) -> Result<usize, ApiError> {
    usize::try_from(value).map_err(|_| {
        tracing::error!(field, value, "database count does not fit in usize");
        ApiError::Internal
    })
}

fn workspace_access_to_proto(value: &WorkspaceAccess) -> v1::WorkspaceAccess {
    v1::WorkspaceAccess {
        workspace_id: value.workspace_id.to_string(),
        role: workspace_role_to_proto(value.role) as i32,
    }
}

fn project_access_to_proto(value: &ProjectAccess) -> v1::ProjectAccess {
    v1::ProjectAccess {
        project_id: value.project_id.to_string(),
        role: value
            .role
            .map(|role| contract::project_role_to_proto(role) as i32)
            .unwrap_or(v1::ProjectRole::Unspecified as i32),
    }
}

fn project_overview_to_proto(
    value: &ProjectOverviewProjection,
) -> Result<v1::GetProjectOverviewResponse, ApiError> {
    Ok(v1::GetProjectOverviewResponse {
        schema_version: SCHEMA_VERSION.to_string(),
        revision: value.revision,
        project: Some(project_to_proto(&value.project)),
        generated_at: Some(prost_types::Timestamp {
            seconds: value.generated_at.timestamp(),
            nanos: value.generated_at.timestamp_subsec_nanos() as i32,
        }),
        member_count: u64::try_from(value.member_count).map_err(|_| ApiError::Internal)?,
        task_count: u64::try_from(value.task_count).map_err(|_| ApiError::Internal)?,
        status_counts: count_map_to_proto(&value.status_counts)?,
        priority_counts: count_map_to_proto(&value.priority_counts)?,
    })
}

fn count_map_to_proto(values: &BTreeMap<String, usize>) -> Result<HashMap<String, u64>, ApiError> {
    values
        .iter()
        .map(|(name, count)| {
            u64::try_from(*count)
                .map(|count| (name.clone(), count))
                .map_err(|_| ApiError::Internal)
        })
        .collect()
}

fn task_not_found(task_id: Uuid) -> ApiError {
    ApiError::NotFound(format!("task {task_id} was not found in project"))
}

fn task_summary_cache_weight(task: &TaskSummaryProjection) -> usize {
    std::mem::size_of::<CachedTaskSummary>()
        + task.title.capacity()
        + task.assignee_ids.capacity() * std::mem::size_of::<Uuid>()
        + task.dependency_task_ids.capacity() * std::mem::size_of::<Uuid>()
}

fn task_history_cache_weight(entries: &[ProjectAuditEntry], capacity: usize) -> usize {
    std::mem::size_of::<CachedTaskHistory>()
        + std::mem::size_of::<Vec<ProjectAuditEntry>>()
        + capacity * std::mem::size_of::<ProjectAuditEntry>()
        + entries
            .iter()
            .map(|entry| entry.action.capacity() + entry.summary.capacity())
            .sum::<usize>()
}

#[derive(sqlx::FromRow)]
struct TaskSummaryDbRow {
    current_revision: i64,
    id: Option<Uuid>,
    title: Option<String>,
    status: Option<String>,
    priority: Option<i16>,
    assignee_ids: Vec<Uuid>,
    planned_on: Option<NaiveDate>,
    starts_on: Option<NaiveDate>,
    due_on: Option<NaiveDate>,
    parent_task_id: Option<Uuid>,
    dependency_task_ids: Vec<Uuid>,
    version: Option<i64>,
    time_block_start_minute: Option<i16>,
    time_block_duration_minutes: Option<i16>,
    reminder_minutes_before: Option<i16>,
    repeat_rule: Option<String>,
    travel_minutes_before: Option<i16>,
}

impl TaskSummaryDbRow {
    fn into_read(self, task_id: Uuid) -> Result<TaskSummaryRead, ApiError> {
        let revision = u64::try_from(self.current_revision).map_err(|_| ApiError::Internal)?;
        let id = self.id.ok_or_else(|| task_not_found(task_id))?;
        let version = self
            .version
            .ok_or_else(|| task_not_found(task_id))
            .and_then(|version| u64::try_from(version).map_err(|_| ApiError::Internal))?;
        Ok(TaskSummaryRead {
            revision,
            task: TaskSummaryProjection {
                id,
                title: self.title.ok_or(ApiError::Internal)?,
                status: status_from_db(self.status.as_deref().ok_or(ApiError::Internal)?)?,
                priority: priority_from_db(self.priority.ok_or(ApiError::Internal)?)?,
                assignee_ids: self.assignee_ids,
                planned_on: self.planned_on.ok_or(ApiError::Internal)?,
                starts_on: self.starts_on,
                due_on: self.due_on,
                parent_task_id: self.parent_task_id,
                dependency_task_ids: self.dependency_task_ids,
                version,
                time_block: task_time_block_from_columns(
                    self.time_block_start_minute,
                    self.time_block_duration_minutes,
                )?,
                reminder_minutes_before: task_reminder_from_column(self.reminder_minutes_before)?,
                repeat_rule: task_repeat_rule_from_column(self.repeat_rule.as_deref())?,
                travel_minutes_before: task_travel_minutes_from_column(self.travel_minutes_before)?,
            },
        })
    }
}

#[derive(sqlx::FromRow)]
struct TaskHistorySnapshotDbRow {
    current_revision: i64,
    task_exists: bool,
    audit_id: Option<Uuid>,
    audit_revision: Option<i64>,
    audit_actor_id: Option<Uuid>,
    audit_command_name: Option<String>,
    audit_entity_type: Option<String>,
    audit_entity_id: Option<Uuid>,
    audit_label: Option<String>,
    audit_occurred_at: Option<DateTime<Utc>>,
}

impl TaskHistorySnapshotDbRow {
    fn into_audit_entry(self, task_id: Uuid) -> Result<Option<ProjectAuditEntry>, ApiError> {
        let Some(id) = self.audit_id else {
            return Ok(None);
        };
        let command_name = self.audit_command_name.ok_or(ApiError::Internal)?;
        let entity_type = self.audit_entity_type.ok_or(ApiError::Internal)?;
        let entity_id = self.audit_entity_id.ok_or(ApiError::Internal)?;
        Ok(Some(ProjectAuditEntry {
            id,
            revision: self
                .audit_revision
                .map(|revision| u64::try_from(revision).map_err(|_| ApiError::Internal))
                .transpose()?,
            summary: audit_summary(&command_name, self.audit_label.as_deref()),
            action: command_name,
            task_id: (entity_type == "task" && entity_id == task_id).then_some(entity_id),
            actor_id: self.audit_actor_id.ok_or(ApiError::Internal)?,
            occurred_at: self.audit_occurred_at.ok_or(ApiError::Internal)?,
        }))
    }
}

#[derive(sqlx::FromRow)]
struct ProjectAccessDbRow {
    #[sqlx(flatten)]
    project: ProjectRow,
    role: String,
}

#[derive(sqlx::FromRow)]
struct MemberRow {
    user_id: Uuid,
    display_name: String,
    role: String,
}

#[derive(sqlx::FromRow)]
struct AuditRow {
    id: Uuid,
    revision: Option<i64>,
    actor_id: Uuid,
    command_name: String,
    entity_type: String,
    entity_id: Uuid,
    label: Option<String>,
    occurred_at: DateTime<Utc>,
}

impl AuditRow {
    fn into_domain(self) -> Result<ProjectAuditEntry, ApiError> {
        let summary = audit_summary(&self.command_name, self.label.as_deref());
        Ok(ProjectAuditEntry {
            id: self.id,
            revision: self
                .revision
                .map(|revision| u64::try_from(revision).map_err(|_| ApiError::Internal))
                .transpose()?,
            action: self.command_name,
            summary,
            task_id: (self.entity_type == "task").then_some(self.entity_id),
            actor_id: self.actor_id,
            occurred_at: self.occurred_at,
        })
    }
}

impl TryFrom<MemberRow> for ProjectMember {
    type Error = ApiError;

    fn try_from(value: MemberRow) -> Result<Self, Self::Error> {
        Ok(Self {
            user_id: value.user_id,
            display_name: value.display_name,
            role: role_from_db(&value.role)?,
        })
    }
}

fn task_time_block_columns(
    value: Option<domain::TaskTimeBlock>,
) -> Result<(Option<i16>, Option<i16>), ApiError> {
    match value {
        None => Ok((None, None)),
        Some(block) => {
            domain::validate_task_time_block(&block).map_err(ApiError::from)?;
            Ok((
                Some(i16::try_from(block.start_minute).map_err(|_| ApiError::Internal)?),
                Some(i16::try_from(block.duration_minutes).map_err(|_| ApiError::Internal)?),
            ))
        }
    }
}

fn task_time_block_from_columns(
    start_minute: Option<i16>,
    duration_minutes: Option<i16>,
) -> Result<Option<domain::TaskTimeBlock>, ApiError> {
    match (start_minute, duration_minutes) {
        (None, None) => Ok(None),
        (Some(start), Some(duration)) => {
            let block = domain::TaskTimeBlock {
                start_minute: u16::try_from(start).map_err(|_| ApiError::Internal)?,
                duration_minutes: u16::try_from(duration).map_err(|_| ApiError::Internal)?,
            };
            domain::validate_task_time_block(&block).map_err(|_| ApiError::Internal)?;
            Ok(Some(block))
        }
        _ => Err(ApiError::Internal),
    }
}

fn task_repeat_rule_from_column(
    value: Option<&str>,
) -> Result<Option<domain::TaskRepeatRule>, ApiError> {
    value
        .map(|value| domain::TaskRepeatRule::parse(value).ok_or(ApiError::Internal))
        .transpose()
}

fn task_travel_minutes_from_column(value: Option<i16>) -> Result<Option<u16>, ApiError> {
    let Some(value) = value else {
        return Ok(None);
    };
    let minutes = u16::try_from(value).map_err(|_| ApiError::Internal)?;
    domain::validate_task_travel_minutes(minutes).map_err(|_| ApiError::Internal)?;
    Ok(Some(minutes))
}

fn task_reminder_from_column(value: Option<i16>) -> Result<Option<u16>, ApiError> {
    let Some(value) = value else {
        return Ok(None);
    };
    let minutes = u16::try_from(value).map_err(|_| ApiError::Internal)?;
    domain::validate_task_reminder_minutes(minutes).map_err(|_| ApiError::Internal)?;
    Ok(Some(minutes))
}

#[derive(Clone, sqlx::FromRow)]
struct TaskRow {
    id: Uuid,
    project_id: Uuid,
    title: String,
    description_markdown: String,
    status: String,
    priority: i16,
    planned_on: NaiveDate,
    starts_on: Option<NaiveDate>,
    due_on: Option<NaiveDate>,
    tags: Vec<String>,
    parent_task_id: Option<Uuid>,
    version: i64,
    created_by: Uuid,
    updated_by: Uuid,
    created_at: DateTime<Utc>,
    updated_at: DateTime<Utc>,
    time_block_start_minute: Option<i16>,
    time_block_duration_minutes: Option<i16>,
    reminder_minutes_before: Option<i16>,
    repeat_rule: Option<String>,
    travel_minutes_before: Option<i16>,
}

impl TaskRow {
    fn into_domain(
        self,
        assignee_ids: Vec<Uuid>,
        dependency_task_ids: Vec<Uuid>,
    ) -> Result<Task, ApiError> {
        Ok(Task {
            id: self.id,
            project_id: self.project_id,
            title: self.title,
            description_markdown: self.description_markdown,
            status: status_from_db(&self.status)?,
            priority: priority_from_db(self.priority)?,
            assignee_ids,
            planned_on: self.planned_on,
            starts_on: self.starts_on,
            due_on: self.due_on,
            tags: self.tags,
            parent_task_id: self.parent_task_id,
            dependency_task_ids,
            version: u64::try_from(self.version).map_err(|_| ApiError::Internal)?,
            created_by: self.created_by,
            updated_by: self.updated_by,
            created_at: self.created_at,
            updated_at: self.updated_at,
            time_block: task_time_block_from_columns(
                self.time_block_start_minute,
                self.time_block_duration_minutes,
            )?,
            reminder_minutes_before: task_reminder_from_column(self.reminder_minutes_before)?,
            repeat_rule: task_repeat_rule_from_column(self.repeat_rule.as_deref())?,
            travel_minutes_before: task_travel_minutes_from_column(self.travel_minutes_before)?,
        })
    }
}

impl ProjectRow {
    fn current_revision_u64(&self) -> Result<u64, ApiError> {
        u64::try_from(self.current_revision).map_err(|_| ApiError::Internal)
    }

    fn try_into_domain(self) -> Result<domain::Project, ApiError> {
        Ok(domain::Project {
            id: self.id,
            name: self.name,
            time_zone: self.time_zone,
            current_revision: u64::try_from(self.current_revision)
                .map_err(|_| ApiError::Internal)?,
            created_at: self.created_at,
            updated_at: self.updated_at,
            workspace_id: Some(self.workspace_id),
        })
    }
}

#[derive(sqlx::FromRow)]
struct TaskAssigneeRow {
    task_id: Uuid,
    user_id: Uuid,
}

#[derive(sqlx::FromRow)]
struct TaskDependencyRow {
    task_id: Uuid,
    depends_on_task_id: Uuid,
}

#[derive(sqlx::FromRow)]
struct EventRow {
    revision: i64,
    schema_version: i32,
    payload: Vec<u8>,
}

struct EventPage {
    current_revision: u64,
    events: Vec<ChangeEvent>,
    reset: Option<CoreWatchReset>,
}

#[cfg(test)]
mod runtime_read_cache_tests {
    use super::*;

    fn task_summary(id: Uuid, title_capacity: usize) -> TaskSummaryProjection {
        let mut title = String::with_capacity(title_capacity);
        title.push_str("task");
        TaskSummaryProjection {
            id,
            title,
            status: TaskStatus::Todo,
            priority: TaskPriority::Medium,
            assignee_ids: Vec::with_capacity(2),
            planned_on: NaiveDate::from_ymd_opt(2026, 12, 14).unwrap(),
            starts_on: None,
            due_on: None,
            parent_task_id: None,
            dependency_task_ids: Vec::with_capacity(2),
            version: 1,
            time_block: None,
            reminder_minutes_before: None,
            repeat_rule: None,
            travel_minutes_before: None,
        }
    }

    fn audit_entry(id: Uuid, action_capacity: usize, summary_capacity: usize) -> ProjectAuditEntry {
        let mut action = String::with_capacity(action_capacity);
        action.push_str("update_task");
        let mut summary = String::with_capacity(summary_capacity);
        summary.push_str("updated");
        ProjectAuditEntry {
            id,
            revision: Some(2),
            action,
            summary,
            task_id: Some(Uuid::from_u128(99)),
            actor_id: Uuid::from_u128(100),
            occurred_at: DateTime::from_timestamp(1_800_000_000, 0).unwrap(),
        }
    }

    fn cache(summary_bytes: usize, history_bytes: usize) -> RuntimeReadCache {
        RuntimeReadCache {
            task_summary_policy: CachePolicy {
                max_entries: 8,
                max_bytes: summary_bytes,
            },
            task_history_policy: CachePolicy {
                max_entries: 8,
                max_bytes: history_bytes,
            },
            ..RuntimeReadCache::default()
        }
    }

    #[test]
    fn task_summary_byte_budget_evicts_lru_and_tracks_bytes() {
        let project_id = Uuid::from_u128(1);
        let first_id = Uuid::from_u128(2);
        let second_id = Uuid::from_u128(3);
        let third_id = Uuid::from_u128(4);
        let first = task_summary(first_id, 64);
        let second = task_summary(second_id, 64);
        let third = task_summary(third_id, 64);
        let weight = task_summary_cache_weight(&first);
        let mut cache = cache(weight * 2 + weight / 2, 1);

        cache.insert_task_summary(project_id, first_id, 1, &first);
        cache.insert_task_summary(project_id, second_id, 1, &second);
        assert!(cache.get_task_summary(project_id, first_id, 1).is_some());
        cache.insert_task_summary(project_id, third_id, 1, &third);

        assert!(cache.get_task_summary(project_id, first_id, 1).is_some());
        assert!(cache.get_task_summary(project_id, second_id, 1).is_none());
        assert!(cache.get_task_summary(project_id, third_id, 1).is_some());
        assert_eq!(cache.task_summaries.len(), 2);
        assert_eq!(cache.task_summary_bytes, weight * 2);
        assert!(cache.task_summary_bytes <= cache.task_summary_policy.max_bytes);
    }

    #[test]
    fn oversized_task_summary_is_not_cached_or_counted() {
        let task = task_summary(Uuid::from_u128(10), 64);
        let weight = task_summary_cache_weight(&task);
        let mut cache = cache(weight - 1, 1);

        cache.insert_task_summary(Uuid::from_u128(1), task.id, 1, &task);

        assert!(cache.task_summaries.is_empty());
        assert_eq!(cache.task_summary_bytes, 0);
    }

    #[test]
    fn task_history_byte_budget_evicts_lru_and_tracks_bytes() {
        let project_id = Uuid::from_u128(20);
        let first_task = Uuid::from_u128(21);
        let second_task = Uuid::from_u128(22);
        let third_task = Uuid::from_u128(23);
        let first = vec![audit_entry(Uuid::from_u128(30), 64, 128)];
        let second = vec![audit_entry(Uuid::from_u128(31), 64, 128)];
        let third = vec![audit_entry(Uuid::from_u128(32), 64, 128)];
        let weight = task_history_cache_weight(&first, first.capacity());
        let mut cache = cache(1, weight * 2 + weight / 2);

        cache.insert_task_history(project_id, first_task, 1, first);
        cache.insert_task_history(project_id, second_task, 1, second);
        assert!(cache.get_task_history(project_id, first_task, 1).is_some());
        cache.insert_task_history(project_id, third_task, 1, third);

        assert!(cache.get_task_history(project_id, first_task, 1).is_some());
        assert!(cache.get_task_history(project_id, second_task, 1).is_none());
        assert!(cache.get_task_history(project_id, third_task, 1).is_some());
        assert_eq!(cache.task_history.len(), 2);
        assert_eq!(cache.task_history_bytes, weight * 2);
        assert!(cache.task_history_bytes <= cache.task_history_policy.max_bytes);
    }
}
