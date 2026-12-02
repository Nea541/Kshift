//! Shell-neutral GitHub Core Runtime boundary.
//!
//! The GitHub adapter owns HTTP, token resolution, and protobuf conversion.
//! This module owns the authority decisions and the provider-neutral stream
//! envelopes used by every GitHub capability. Keeping these types here makes
//! the adapter unable to silently invent a second authorization policy or a
//! protobuf-only event path.

use std::{pin::Pin, time::Duration};

use async_trait::async_trait;
use chrono::{DateTime, Utc};
use domain::{integration::GitHubEffectiveAccess, ProjectRole, ResetReason};
use futures_util::Stream;
use thiserror::Error;
use uuid::Uuid;

use crate::core_api::{CoreError, ExecutionContext};

/// Maximum number of GitHub projection events read in one stream page.
pub const MAX_GITHUB_WATCH_BATCH: usize = 128;
/// Maximum number of GitHub projection events buffered before backpressure.
pub const GITHUB_WATCH_CHANNEL_CAPACITY: usize = 32;
/// Default GitHub projection watch poll interval.
pub const GITHUB_WATCH_POLL_INTERVAL: Duration = Duration::from_secs(1);

/// Every GitHub capability that must be represented at the Core boundary.
///
/// The eight `SubmitGitHubMutation` variants are separate capabilities even
/// though they share one RPC. `WatchGitHubChanges` is intentionally included
/// here as a control-plane capability rather than being treated as an adapter
/// implementation detail.
#[derive(Clone, Copy, Debug, Eq, Hash, PartialEq)]
pub enum GitHubCapability {
    AuthorizationGet,
    BindingsList,
    CommentCreate,
    ConnectionsList,
    DiscussionCreate,
    IssueCreate,
    IssueSetAssignees,
    IssueSetLabels,
    IssueSetMilestone,
    IssueSetState,
    ObjectsList,
    OperationAbandon,
    OperationGet,
    OperationList,
    OperationReconcile,
    OperationRetry,
    PullRequestCreate,
    RepositoriesList,
    RepositoryImport,
    SourceGet,
    SyncReconcile,
    SyncStatusGet,
    ConnectionConfigure,
    AuthorizationRegister,
    RepositoryBind,
    Watch,
}

impl GitHubCapability {
    /// All current GitHub capabilities in stable order.
    pub const ALL: [Self; 26] = [
        Self::AuthorizationGet,
        Self::BindingsList,
        Self::CommentCreate,
        Self::ConnectionsList,
        Self::DiscussionCreate,
        Self::IssueCreate,
        Self::IssueSetAssignees,
        Self::IssueSetLabels,
        Self::IssueSetMilestone,
        Self::IssueSetState,
        Self::ObjectsList,
        Self::OperationAbandon,
        Self::OperationGet,
        Self::OperationList,
        Self::OperationReconcile,
        Self::OperationRetry,
        Self::PullRequestCreate,
        Self::RepositoriesList,
        Self::RepositoryImport,
        Self::SourceGet,
        Self::SyncReconcile,
        Self::SyncStatusGet,
        Self::ConnectionConfigure,
        Self::AuthorizationRegister,
        Self::RepositoryBind,
        Self::Watch,
    ];

    /// Stable capability id used by the eventual canonical catalog.
    pub const fn id(self) -> &'static str {
        match self {
            Self::AuthorizationGet => "github.authorization.get",
            Self::BindingsList => "github.bindings.list",
            Self::CommentCreate => "github.comment.create",
            Self::ConnectionsList => "github.connections.list",
            Self::DiscussionCreate => "github.discussion.create",
            Self::IssueCreate => "github.issue.create",
            Self::IssueSetAssignees => "github.issue.set_assignees",
            Self::IssueSetLabels => "github.issue.set_labels",
            Self::IssueSetMilestone => "github.issue.set_milestone",
            Self::IssueSetState => "github.issue.set_state",
            Self::ObjectsList => "github.objects.list",
            Self::OperationAbandon => "github.operation.abandon",
            Self::OperationGet => "github.operation.get",
            Self::OperationList => "github.operation.list",
            Self::OperationReconcile => "github.operation.reconcile",
            Self::OperationRetry => "github.operation.retry",
            Self::PullRequestCreate => "github.pull_request.create",
            Self::RepositoriesList => "github.repositories.list",
            Self::RepositoryImport => "github.repository.import",
            Self::SourceGet => "github.source.get",
            Self::SyncReconcile => "github.sync.reconcile",
            Self::SyncStatusGet => "github.sync.status.get",
            Self::ConnectionConfigure => "github.connection.configure",
            Self::AuthorizationRegister => "github.authorization.register",
            Self::RepositoryBind => "github.repository.bind",
            Self::Watch => "github.watch",
        }
    }

    /// The gRPC RPC that carries this capability.
    pub const fn rpc(self) -> &'static str {
        match self {
            Self::AuthorizationGet => "GetGitHubAuthorizationStatus",
            Self::BindingsList => "ListGitHubBindings",
            Self::CommentCreate
            | Self::DiscussionCreate
            | Self::IssueCreate
            | Self::IssueSetAssignees
            | Self::IssueSetLabels
            | Self::IssueSetMilestone
            | Self::IssueSetState
            | Self::PullRequestCreate => "SubmitGitHubMutation",
            Self::ConnectionsList => "ListGitHubConnections",
            Self::ObjectsList => "ListGitHubObjects",
            Self::OperationAbandon => "AbandonGitHubOperation",
            Self::OperationGet => "GetGitHubOperation",
            Self::OperationList => "ListGitHubOperations",
            Self::OperationReconcile => "ReconcileGitHubOperation",
            Self::OperationRetry => "RetryGitHubOperation",
            Self::RepositoriesList => "ListGitHubRepositories",
            Self::RepositoryImport => "ImportGitHubRepository",
            Self::SourceGet => "GetGitHubSourceDocument",
            Self::SyncReconcile => "TriggerGitHubReconcile",
            Self::SyncStatusGet => "GetGitHubSyncStatus",
            Self::ConnectionConfigure => "ConfigureGitHubConnection",
            Self::AuthorizationRegister => "RegisterGitHubUserAuthorization",
            Self::RepositoryBind => "BindGitHubRepository",
            Self::Watch => "WatchGitHubChanges",
        }
    }

    /// Whether the capability changes provider state.
    pub const fn is_write(self) -> bool {
        matches!(
            self,
            Self::CommentCreate
                | Self::DiscussionCreate
                | Self::IssueCreate
                | Self::IssueSetAssignees
                | Self::IssueSetLabels
                | Self::IssueSetMilestone
                | Self::IssueSetState
                | Self::OperationAbandon
                | Self::OperationReconcile
                | Self::OperationRetry
                | Self::PullRequestCreate
                | Self::RepositoryImport
                | Self::SyncReconcile
                | Self::ConnectionConfigure
                | Self::AuthorizationRegister
                | Self::RepositoryBind
        )
    }

    /// Capability families that require a connection or user identity but no
    /// project role.
    pub const fn requires_project_scope(self) -> bool {
        matches!(
            self,
            Self::BindingsList
                | Self::CommentCreate
                | Self::DiscussionCreate
                | Self::IssueCreate
                | Self::IssueSetAssignees
                | Self::IssueSetLabels
                | Self::IssueSetMilestone
                | Self::IssueSetState
                | Self::ObjectsList
                | Self::OperationAbandon
                | Self::OperationGet
                | Self::OperationList
                | Self::OperationReconcile
                | Self::OperationRetry
                | Self::PullRequestCreate
                | Self::RepositoryImport
                | Self::SourceGet
                | Self::SyncReconcile
                | Self::SyncStatusGet
                | Self::RepositoryBind
                | Self::Watch
        )
    }

    /// Whether this capability requires an administrator.
    pub const fn requires_admin(self) -> bool {
        matches!(
            self,
            Self::ConnectionsList
                | Self::ConnectionConfigure
                | Self::AuthorizationRegister
                | Self::RepositoryImport
        )
    }

    /// Whether this capability requires project write authority.
    pub const fn requires_project_write(self) -> bool {
        matches!(
            self,
            Self::RepositoryBind
                | Self::RepositoryImport
                | Self::OperationReconcile
                | Self::OperationRetry
                | Self::OperationAbandon
                | Self::SyncReconcile
                | Self::CommentCreate
                | Self::DiscussionCreate
                | Self::IssueCreate
                | Self::IssueSetAssignees
                | Self::IssueSetLabels
                | Self::IssueSetMilestone
                | Self::IssueSetState
                | Self::PullRequestCreate
        )
    }
}

/// Adapter-neutral target supplied to the GitHub Core authority.
#[derive(Clone, Debug, Default, Eq, PartialEq)]
pub struct GitHubCoreTarget {
    pub project_id: Option<Uuid>,
    pub binding_id: Option<Uuid>,
    pub connection_id: Option<Uuid>,
}

/// One capability authorization request.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct GitHubCoreAuthorization {
    pub capability: GitHubCapability,
    pub target: GitHubCoreTarget,
}

/// Result of a successful GitHub Core authorization.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct GitHubCoreGrant {
    pub actor_id: Uuid,
    pub is_admin: bool,
    pub project_role: Option<ProjectRole>,
    pub effective_access: GitHubEffectiveAccess,
}

/// Provider-neutral change carried by a GitHub projection event.
#[derive(Clone, Debug, Eq, PartialEq)]
pub enum GitHubProjectionChange {
    ObjectId(String),
    TombstonedExternalObjectId(String),
    RepositoryUpdated,
}

/// Provider-neutral GitHub projection event.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct GitHubProjectionEvent {
    pub binding_id: Uuid,
    pub revision: u64,
    pub changes: Vec<GitHubProjectionChange>,
    pub occurred_at: DateTime<Utc>,
}

/// Explicit reset instruction for a stale or unavailable projection cursor.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct GitHubWatchReset {
    pub current_revision: u64,
    pub minimum_retained_revision: u64,
    pub reason: ResetReason,
}

/// Backpressure-safe GitHub watch event.
#[derive(Clone, Debug, Eq, PartialEq)]
pub enum GitHubWatchEvent {
    Event(GitHubProjectionEvent),
    ResetRequired(GitHubWatchReset),
    Heartbeat {
        binding_id: Uuid,
        revision: u64,
        sent_at: DateTime<Utc>,
    },
}

/// Request for one GitHub projection stream.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct GitHubWatchRequest {
    pub project_id: Uuid,
    pub binding_id: Uuid,
    pub since_revision: u64,
}

/// A boxed, cancellation-aware GitHub event stream.
pub type GitHubWatchStream =
    Pin<Box<dyn Stream<Item = Result<GitHubWatchEvent, CoreError>> + Send>>;

/// GitHub errors that are specific to the Core boundary.
#[derive(Clone, Debug, Error, Eq, PartialEq)]
pub enum GitHubCoreError {
    /// The RPC exists but is not available for this capability.
    #[error("GitHub capability `{capability}` is not available: {reason}")]
    NotAvailable {
        capability: &'static str,
        reason: String,
    },
}

/// Shell-neutral GitHub Core Runtime.
///
/// Every GitHub service entry point must call `authorize` before doing
/// provider I/O. The stream entry point owns reset, heartbeats, backpressure,
/// and shutdown handling; the gRPC adapter only converts these events to
/// protobuf.
#[async_trait]
pub trait CoreGitHubApi: Send + Sync {
    /// Authorize one capability against the authenticated actor and target.
    async fn authorize(
        &self,
        context: &ExecutionContext,
        request: GitHubCoreAuthorization,
    ) -> Result<GitHubCoreGrant, CoreError>;

    /// Open a bounded GitHub projection stream.
    async fn watch(
        &self,
        context: &ExecutionContext,
        request: GitHubWatchRequest,
    ) -> Result<GitHubWatchStream, CoreError>;
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn all_github_capabilities_have_unique_stable_ids_and_rpcs() {
        let mut ids = std::collections::BTreeSet::new();
        for capability in GitHubCapability::ALL {
            assert!(
                ids.insert(capability.id()),
                "duplicate id {}",
                capability.id()
            );
            assert!(!capability.rpc().is_empty());
        }
        assert_eq!(ids.len(), 26);
    }

    #[test]
    fn mutation_capabilities_are_individually_modeled() {
        let mutations = [
            GitHubCapability::CommentCreate,
            GitHubCapability::DiscussionCreate,
            GitHubCapability::IssueCreate,
            GitHubCapability::IssueSetAssignees,
            GitHubCapability::IssueSetLabels,
            GitHubCapability::IssueSetMilestone,
            GitHubCapability::IssueSetState,
            GitHubCapability::PullRequestCreate,
        ];
        assert_eq!(mutations.len(), 8);
        assert!(mutations.iter().all(|capability| capability.is_write()));
        assert!(mutations
            .iter()
            .all(|capability| capability.rpc() == "SubmitGitHubMutation"));
    }

    #[test]
    fn unregistered_control_plane_capabilities_are_explicit() {
        for capability in [
            GitHubCapability::ConnectionConfigure,
            GitHubCapability::AuthorizationRegister,
            GitHubCapability::RepositoryBind,
            GitHubCapability::Watch,
        ] {
            assert!(GitHubCapability::ALL.contains(&capability));
            assert!(capability.id().starts_with("github."));
        }
    }
}
