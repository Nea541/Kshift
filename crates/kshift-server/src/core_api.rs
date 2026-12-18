//! Shell-neutral Core API boundary for Kshift server use cases.
//!
//! This module deliberately contains no gRPC, protobuf, SQLx, or UI types.
//! The first slice keeps the existing PostgreSQL implementation in the server
//! while making the use-case contract explicit and testable.

use std::future::Future;

use async_trait::async_trait;
use chrono::NaiveDate;
use domain::schedule::{LinkedChange, Prediction};
use domain::{
    ChangeEvent, CommandEnvelope, Project, ProjectAccess, ProjectSnapshot, ResetReason, Workspace,
    WorkspaceAccess, WorkspaceCommandEnvelope, WorkspaceCommandResult, WorkspaceSnapshot,
    WorkspaceUser,
};
use kshift_core::{
    PlanActorRole, PlanDepthSnapshot, ReportRange, TaskHistoryProjection, TaskStatus,
    TaskSummaryProjection, WorkReport,
};
use thiserror::Error;
use tokio_util::sync::CancellationToken;
use uuid::Uuid;

/// Request metadata supplied by a shell adapter.
#[derive(Clone, Debug)]
pub struct ExecutionContext {
    /// Authenticated actor ID. The server never trusts a shell-provided actor.
    pub actor_id: Uuid,
    /// Server-authoritative administrator flag.
    pub is_admin: bool,
    /// Unique request identifier used for tracing and action audit.
    pub request_id: Uuid,
    /// Optional distributed trace identifier propagated by the adapter.
    pub trace_id: Option<String>,
    /// Absolute deadline enforced by the Core API.
    pub deadline: Option<tokio::time::Instant>,
    /// Cancellation signal owned by the shell adapter.
    pub cancellation: CancellationToken,
}

impl ExecutionContext {
    /// Create a core execution context.
    pub fn new(actor_id: Uuid, is_admin: bool, request_id: Uuid) -> Self {
        Self {
            actor_id,
            is_admin,
            request_id,
            trace_id: None,
            deadline: None,
            cancellation: CancellationToken::new(),
        }
    }

    /// Attach an absolute deadline to this execution context.
    pub fn with_deadline(mut self, deadline: tokio::time::Instant) -> Self {
        self.deadline = Some(deadline);
        self
    }

    /// Attach a cancellation signal to this execution context.
    pub fn with_cancellation(mut self, cancellation: CancellationToken) -> Self {
        self.cancellation = cancellation;
        self
    }
}

/// Run one Core API future with the deadline and cancellation from `context`.
pub async fn run_with_context<F, T>(context: &ExecutionContext, future: F) -> Result<T, CoreError>
where
    F: Future<Output = Result<T, CoreError>>,
{
    if context.cancellation.is_cancelled() {
        return Err(CoreError::Cancelled);
    }
    if let Some(deadline) = context.deadline {
        if tokio::time::Instant::now() >= deadline {
            return Err(CoreError::DeadlineExceeded);
        }
        tokio::select! {
            _ = context.cancellation.cancelled() => Err(CoreError::Cancelled),
            result = tokio::time::timeout_at(deadline, future) => {
                result.map_err(|_| CoreError::DeadlineExceeded)?
            }
        }
    } else {
        tokio::select! {
            _ = context.cancellation.cancelled() => Err(CoreError::Cancelled),
            result = future => result,
        }
    }
}

/// A typed command plus the adapter's canonical request digest.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct CoreCommandRequest {
    /// Domain command envelope with actor-independent business input.
    pub envelope: CommandEnvelope,
    /// Digest used to reject mismatched idempotency replays.
    pub request_digest: Vec<u8>,
}

/// A typed Workspace command plus its canonical normalized request digest.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct CoreWorkspaceCommandRequest {
    /// Domain Workspace command envelope.
    pub envelope: WorkspaceCommandEnvelope,
    /// Canonical normalized digest used for idempotent replay validation.
    pub request_digest: Vec<u8>,
}

/// Workspace list plus one-to-one server-authoritative access rows.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct WorkspaceListOutcome {
    /// Workspaces visible to the actor.
    pub workspaces: Vec<Workspace>,
    /// Roles corresponding to `workspaces` in the same order.
    pub access: Vec<WorkspaceAccess>,
}

/// Workspace project metadata list plus one-to-one access rows.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct WorkspaceProjectsOutcome {
    /// Projects visible in the requested Workspace.
    pub projects: Vec<Project>,
    /// Project roles corresponding to `projects` in the same order.
    pub access: Vec<ProjectAccess>,
}

/// Domain-level outcome of one committed command.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct CommandOutcome {
    /// Stable command identifier.
    pub command_id: Uuid,
    /// Project revision produced by the command.
    pub project_revision: u64,
    /// Domain event representing the committed change.
    pub event: ChangeEvent,
}

/// Stable, shell-neutral error taxonomy for Core API calls.
#[derive(Debug, Error, Clone, Eq, PartialEq)]
pub enum CoreError {
    /// Input failed validation or has an invalid shape.
    #[error("{0}")]
    InvalidArgument(String),
    /// Authentication is required.
    #[error("authentication is required")]
    Unauthenticated,
    /// The actor cannot perform this operation.
    #[error("permission denied")]
    PermissionDenied,
    /// A requested entity does not exist.
    #[error("{0}")]
    NotFound(String),
    /// Revision or entity-version precondition failed.
    #[error("revision or entity version conflict")]
    Conflict {
        /// Current project revision, when known.
        current_revision: Option<u64>,
        /// Conflicting entity ID, when known.
        entity_id: Option<Uuid>,
        /// Current entity version, when known.
        current_entity_version: Option<u64>,
    },
    /// Workspace optimistic concurrency precondition failed.
    #[error("workspace version conflict")]
    WorkspaceConflict {
        /// Conflicting Workspace ID.
        workspace_id: Uuid,
        /// Current Workspace version.
        current_workspace_version: u64,
    },
    /// The caller must fetch a fresh snapshot.
    #[error("client must fetch a new snapshot")]
    ResetRequired {
        /// Current project revision.
        current_revision: u64,
        /// Minimum revision retained by the event stream.
        minimum_retained_revision: u64,
        /// Stable reset reason.
        reason: ResetReason,
    },
    /// The entity or key already exists.
    #[error("{0}")]
    AlreadyExists(String),
    /// The operation is not available under current conditions.
    #[error("{0}")]
    FailedPrecondition(String),
    /// A bounded resource or concurrency limit was reached.
    #[error("{0}")]
    ResourceExhausted(String),
    /// The core is temporarily unavailable.
    #[error("{0}")]
    Unavailable(String),
    /// The operation is unsupported.
    #[error("{0}")]
    Unsupported(String),
    /// A deadline elapsed before completion.
    #[error("request deadline exceeded")]
    DeadlineExceeded,
    /// The caller cancelled the operation.
    #[error("request cancelled")]
    Cancelled,
    /// An unexpected internal failure occurred.
    #[error("internal server error")]
    Internal,
}

impl From<domain::DomainError> for CoreError {
    fn from(value: domain::DomainError) -> Self {
        match value {
            domain::DomainError::Validation(message) => Self::InvalidArgument(message),
            domain::DomainError::NotFound(message) => Self::NotFound(message),
            domain::DomainError::PermissionDenied => Self::PermissionDenied,
            domain::DomainError::Conflict {
                current_revision,
                entity_id,
                current_entity_version,
            } => Self::Conflict {
                current_revision,
                entity_id,
                current_entity_version,
            },
            domain::DomainError::ResetRequired {
                current_revision,
                minimum_retained_revision,
                reason,
            } => Self::ResetRequired {
                current_revision,
                minimum_retained_revision,
                reason,
            },
            domain::DomainError::AlreadyExists(message) => Self::AlreadyExists(message),
            domain::DomainError::FailedPrecondition(message) => Self::FailedPrecondition(message),
            domain::DomainError::WorkspaceConflict {
                workspace_id,
                current_workspace_version,
            } => Self::WorkspaceConflict {
                workspace_id,
                current_workspace_version,
            },
            domain::DomainError::Unsupported(message) => Self::Unsupported(message),
        }
    }
}

/// Shell-neutral plan-depth snapshot result.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct PlanSnapshotOutcome {
    /// Current plan-depth projection.
    pub snapshot: PlanDepthSnapshot,
    /// Actor role used by the plan projection.
    pub actor_role: PlanActorRole,
}

/// Shell-neutral compact task read bound to one project revision.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct TaskSummaryRead {
    /// Project revision used by the read.
    pub revision: u64,
    /// Compact task fields exposed by `task.get`.
    pub task: TaskSummaryProjection,
}

/// Shell-neutral request for one bounded work report.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct PlanReportRequest {
    /// Project whose authoritative tasks are reported.
    pub project_id: Uuid,
    /// Inclusive natural-date range.
    pub range: ReportRange,
    /// Date used for overdue calculations.
    pub today: NaiveDate,
}

/// Shell-neutral request for task finish predictions.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct PlanPredictionsRequest {
    /// Project whose dependency graph is evaluated.
    pub project_id: Uuid,
    /// Revision the caller observed.
    pub expected_revision: u64,
    /// Unique task identities to predict.
    pub task_ids: Vec<Uuid>,
}

/// One task prediction in request order.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct PlanPredictionEntry {
    /// Predicted task identity.
    pub task_id: Uuid,
    /// Predicted outcome.
    pub prediction: Prediction,
}

/// Shell-neutral prediction result.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct PlanPredictionsOutcome {
    /// Authoritative source revision.
    pub source_revision: u64,
    /// Local project date used by the algorithm.
    pub as_of_date: NaiveDate,
    /// Versioned algorithm identity.
    pub algorithm_version: String,
    /// Predictions in request order.
    pub predictions: Vec<PlanPredictionEntry>,
}

/// Shell-neutral request to preview one linked reschedule.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct PlanLinkedPreviewRequest {
    /// Project identity.
    pub project_id: Uuid,
    /// Root task whose descendants are affected.
    pub root_task_id: Uuid,
    /// Revision the caller observed.
    pub expected_revision: u64,
    /// New authoritative start date for the root.
    pub starts_on: NaiveDate,
    /// New authoritative due date for the root.
    pub due_on: NaiveDate,
}

/// Opaque, short-lived linked-reschedule preview.
#[derive(Clone, Debug, Eq, PartialEq, serde::Serialize, serde::Deserialize)]
pub struct PlanLinkedPreview {
    /// Project identity.
    pub project_id: Uuid,
    /// Root task whose descendants are affected.
    pub root_task_id: Uuid,
    /// Revision the preview was computed from.
    pub source_revision: u64,
    /// Exact changes that must still be current at execution.
    pub changes: Vec<LinkedChange>,
    /// Unix timestamp after which the preview is invalid.
    pub expires_at_unix_seconds: i64,
    /// Server-issued integrity token.
    pub confirmation_token: String,
}

/// Shell-neutral request to execute one confirmed linked reschedule.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct PlanLinkedExecuteRequest {
    /// Installation idempotency namespace.
    pub client_id: Uuid,
    /// Stable command identity.
    pub command_id: Uuid,
    /// Confirmed preview returned by the Core API.
    pub preview: PlanLinkedPreview,
    /// Human-readable reason bounded by the domain.
    pub reason: String,
}

/// Shell-neutral linked-reschedule execution result.
#[derive(Clone, Debug, Eq, PartialEq, serde::Serialize, serde::Deserialize)]
pub struct PlanLinkedExecuteOutcome {
    /// Committed project revision.
    pub committed_revision: u64,
    /// Exact committed task date changes.
    pub changes: Vec<LinkedChange>,
}

/// Shell-neutral request to set one plan task status.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct PlanTaskStatusRequest {
    /// Installation idempotency namespace.
    pub client_id: Uuid,
    /// Stable command identity.
    pub request_id: Uuid,
    /// Project identity.
    pub project_id: Uuid,
    /// Revision the caller observed.
    pub expected_revision: u64,
    /// Target task identity.
    pub task_id: Uuid,
    /// Expected authoritative task version.
    pub expected_version: u64,
    /// New status.
    pub status: TaskStatus,
}

/// Shell-neutral request to reschedule one plan task.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct PlanTaskRescheduleRequest {
    /// Installation idempotency namespace.
    pub client_id: Uuid,
    /// Stable command identity.
    pub request_id: Uuid,
    /// Project identity.
    pub project_id: Uuid,
    /// Revision the caller observed.
    pub expected_revision: u64,
    /// Target task identity.
    pub task_id: Uuid,
    /// Expected authoritative task version.
    pub expected_version: u64,
    /// New authoritative start date.
    pub starts_on: NaiveDate,
    /// New authoritative due date.
    pub due_on: NaiveDate,
    /// Human-readable reason bounded by the domain.
    pub reason: String,
}

/// Shell-neutral request to roll back one project to a retained checkpoint.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct PlanRollbackRequest {
    /// Installation idempotency namespace.
    pub client_id: Uuid,
    /// Stable command identity.
    pub request_id: Uuid,
    /// Project identity.
    pub project_id: Uuid,
    /// Revision the caller observed.
    pub expected_revision: u64,
    /// Retained checkpoint revision.
    pub target_revision: u64,
    /// Human-readable rollback reason.
    pub reason: String,
}

/// Domain outcome of one committed plan command.
#[derive(Clone, Debug, Eq, PartialEq, serde::Serialize, serde::Deserialize)]
pub struct PlanCommandOutcome {
    /// Committed plan-depth projection.
    pub snapshot: PlanDepthSnapshot,
    /// Actor role used by the projection.
    pub actor_role: PlanActorRole,
    /// Tasks explicitly affected by the command.
    pub affected_task_ids: Vec<String>,
}

/// Shell-neutral use cases implemented by the single authoritative Core Runtime.
#[async_trait]
pub trait CoreApi: Send + Sync {
    /// List projects visible to the authenticated actor.
    async fn list_projects(&self, context: &ExecutionContext) -> Result<Vec<Project>, CoreError>;

    /// List all Workspaces where the actor is an active member.
    async fn list_workspaces(
        &self,
        context: &ExecutionContext,
    ) -> Result<WorkspaceListOutcome, CoreError>;

    /// List projects and authoritative roles within one explicit Workspace.
    async fn list_workspace_projects(
        &self,
        context: &ExecutionContext,
        workspace_id: Uuid,
    ) -> Result<WorkspaceProjectsOutcome, CoreError>;

    /// Read one Workspace snapshot visible to the authenticated actor.
    async fn workspace_snapshot(
        &self,
        context: &ExecutionContext,
        workspace_id: Uuid,
    ) -> Result<WorkspaceSnapshot, CoreError>;

    /// Search active users that are not yet members of one team Workspace.
    async fn search_workspace_member_candidates(
        &self,
        context: &ExecutionContext,
        workspace_id: Uuid,
        query: &str,
        limit: u32,
    ) -> Result<Vec<WorkspaceUser>, CoreError>;

    /// Execute one typed Workspace command with idempotency and versioning.
    async fn execute_workspace_command(
        &self,
        context: &ExecutionContext,
        request: CoreWorkspaceCommandRequest,
    ) -> Result<WorkspaceCommandResult, CoreError>;

    /// Read one project snapshot visible to the authenticated actor.
    async fn project_snapshot(
        &self,
        context: &ExecutionContext,
        project_id: Uuid,
    ) -> Result<ProjectSnapshot, CoreError>;

    /// Read one compact project overview visible to the authenticated actor.
    async fn project_overview(
        &self,
        context: &ExecutionContext,
        project_id: Uuid,
    ) -> Result<kshift_core::ProjectOverviewProjection, CoreError>;

    /// Read one compact task summary visible to the authenticated actor.
    async fn task_summary(
        &self,
        context: &ExecutionContext,
        project_id: Uuid,
        task_id: Uuid,
    ) -> Result<TaskSummaryRead, CoreError>;

    /// Read one bounded task history visible to the authenticated actor.
    async fn task_history(
        &self,
        context: &ExecutionContext,
        project_id: Uuid,
        task_id: Uuid,
    ) -> Result<TaskHistoryProjection, CoreError>;

    /// Execute one typed command with the shared transaction and idempotency semantics.
    async fn execute_command(
        &self,
        context: &ExecutionContext,
        request: CoreCommandRequest,
    ) -> Result<CommandOutcome, CoreError>;

    /// Read the shell-neutral Plan Depth snapshot.
    async fn plan_snapshot(
        &self,
        context: &ExecutionContext,
        project_id: Uuid,
    ) -> Result<PlanSnapshotOutcome, CoreError>;

    /// Build one bounded work report from authoritative task facts.
    async fn plan_report(
        &self,
        context: &ExecutionContext,
        request: PlanReportRequest,
    ) -> Result<WorkReport, CoreError>;

    /// Predict finish dates without writing.
    async fn plan_predictions(
        &self,
        context: &ExecutionContext,
        request: PlanPredictionsRequest,
    ) -> Result<PlanPredictionsOutcome, CoreError>;

    /// Set one plan task status through the authoritative command transaction.
    async fn plan_task_set_status(
        &self,
        context: &ExecutionContext,
        request: PlanTaskStatusRequest,
    ) -> Result<PlanCommandOutcome, CoreError>;

    /// Reschedule one plan task through the authoritative command transaction.
    async fn plan_task_reschedule(
        &self,
        context: &ExecutionContext,
        request: PlanTaskRescheduleRequest,
    ) -> Result<PlanCommandOutcome, CoreError>;

    /// Preview one linked reschedule without writing.
    async fn plan_preview_linked_reschedule(
        &self,
        context: &ExecutionContext,
        request: PlanLinkedPreviewRequest,
    ) -> Result<PlanLinkedPreview, CoreError>;

    /// Execute one confirmed linked reschedule.
    async fn plan_execute_linked_reschedule(
        &self,
        context: &ExecutionContext,
        request: PlanLinkedExecuteRequest,
    ) -> Result<PlanLinkedExecuteOutcome, CoreError>;

    /// Roll back to one retained checkpoint.
    async fn plan_rollback(
        &self,
        context: &ExecutionContext,
        request: PlanRollbackRequest,
    ) -> Result<PlanCommandOutcome, CoreError>;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[tokio::test]
    async fn expired_deadline_is_a_typed_core_error() {
        let context = ExecutionContext::new(Uuid::new_v4(), false, Uuid::new_v4())
            .with_deadline(tokio::time::Instant::now() - std::time::Duration::from_millis(1));
        let result = run_with_context(&context, async { Ok::<_, CoreError>(()) }).await;
        assert_eq!(result, Err(CoreError::DeadlineExceeded));
    }

    #[tokio::test]
    async fn cancelled_context_is_a_typed_core_error() {
        let cancellation = CancellationToken::new();
        cancellation.cancel();
        let context = ExecutionContext::new(Uuid::new_v4(), false, Uuid::new_v4())
            .with_cancellation(cancellation);
        let result = run_with_context(&context, async { Ok::<_, CoreError>(()) }).await;
        assert_eq!(result, Err(CoreError::Cancelled));
    }
}
