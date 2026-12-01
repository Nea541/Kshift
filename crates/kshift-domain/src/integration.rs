//! Provider-neutral types for the GitHub integration projection.
//!
//! GitHub remains authoritative for provider-owned content. These types only
//! describe Kshift's bounded projection, authorization decisions, sync state
//! and freshness. This module performs no I/O.

use chrono::{DateTime, Duration, Utc};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

/// Stable kind of a GitHub object stored in the Kshift projection.
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum GitHubObjectKind {
    Repository,
    Issue,
    Discussion,
    PullRequest,
    Commit,
    Review,
    CheckRun,
}

impl GitHubObjectKind {
    /// Database and wire representation.
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Repository => "repository",
            Self::Issue => "issue",
            Self::Discussion => "discussion",
            Self::PullRequest => "pull_request",
            Self::Commit => "commit",
            Self::Review => "review",
            Self::CheckRun => "check_run",
        }
    }

    /// Parse a persisted kind.
    pub fn parse(value: &str) -> Option<Self> {
        Some(match value {
            "repository" => Self::Repository,
            "issue" => Self::Issue,
            "discussion" => Self::Discussion,
            "pull_request" => Self::PullRequest,
            "commit" => Self::Commit,
            "review" => Self::Review,
            "check_run" => Self::CheckRun,
            _ => return None,
        })
    }
}

/// A repository binding's synchronization freshness.
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum GitHubFreshness {
    Backfilling,
    Fresh,
    Stale,
    Unauthorized,
    Error,
    Disabled,
}

impl GitHubFreshness {
    /// Database and wire representation.
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Backfilling => "backfilling",
            Self::Fresh => "fresh",
            Self::Stale => "stale",
            Self::Unauthorized => "unauthorized",
            Self::Error => "error",
            Self::Disabled => "disabled",
        }
    }

    /// Parse a persisted freshness value.
    pub fn parse(value: &str) -> Option<Self> {
        Some(match value {
            "backfilling" => Self::Backfilling,
            "fresh" => Self::Fresh,
            "stale" => Self::Stale,
            "unauthorized" => Self::Unauthorized,
            "error" => Self::Error,
            "disabled" => Self::Disabled,
            _ => return None,
        })
    }
}

/// Connection lifecycle state.
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum GitHubConnectionState {
    Configuring,
    Active,
    Unauthorized,
    Disabled,
    Error,
}

impl GitHubConnectionState {
    /// Database and wire representation.
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Configuring => "configuring",
            Self::Active => "active",
            Self::Unauthorized => "unauthorized",
            Self::Disabled => "disabled",
            Self::Error => "error",
        }
    }

    /// Whether the contract permits a state transition.
    pub fn can_transition_to(self, next: Self) -> bool {
        match self {
            Self::Configuring => matches!(next, Self::Active | Self::Error),
            Self::Active => matches!(next, Self::Unauthorized | Self::Error | Self::Disabled),
            Self::Unauthorized | Self::Error => matches!(next, Self::Active | Self::Disabled),
            Self::Disabled => matches!(next, Self::Active),
        }
    }
}

/// Visibility of a projected GitHub object.
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum GitHubObjectVisibility {
    Visible,
    Inaccessible,
    Deleted,
    Unknown,
}

impl GitHubObjectVisibility {
    /// Database representation.
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Visible => "visible",
            Self::Inaccessible => "inaccessible",
            Self::Deleted => "deleted",
            Self::Unknown => "unknown",
        }
    }
}

/// Stable sync error categories.
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum GitHubSyncErrorClass {
    Transient,
    RateLimited,
    Unauthorized,
    Forbidden,
    NotFound,
    InvalidResponse,
    Unknown,
}

impl GitHubSyncErrorClass {
    /// Database and wire representation.
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Transient => "transient",
            Self::RateLimited => "rate_limited",
            Self::Unauthorized => "unauthorized",
            Self::Forbidden => "forbidden",
            Self::NotFound => "not_found",
            Self::InvalidResponse => "invalid_response",
            Self::Unknown => "unknown",
        }
    }

    /// Whether retrying the same read request is allowed.
    pub const fn retryable(self) -> bool {
        matches!(self, Self::Transient | Self::RateLimited)
    }
}

/// Effective GitHub access derived from Kshift and GitHub permissions.
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum GitHubEffectiveAccess {
    None,
    Read,
    Write,
    Admin,
}

impl GitHubEffectiveAccess {
    /// Database representation.
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::None => "none",
            Self::Read => "read",
            Self::Write => "write",
            Self::Admin => "admin",
        }
    }

    /// Whether the access permits reading GitHub-derived content.
    pub const fn can_read(self) -> bool {
        !matches!(self, Self::None)
    }
}

/// Stable reason for an authorization decision.
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum GitHubPermissionReason {
    Allowed,
    KshiftProjectDenied,
    GithubRepoDenied,
    AppPermissionDenied,
    AuthorizationMissing,
    PermissionUnverified,
    ConnectionUnauthorized,
}

impl GitHubPermissionReason {
    /// Database and wire representation.
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Allowed => "allowed",
            Self::KshiftProjectDenied => "kshift_project_denied",
            Self::GithubRepoDenied => "github_repo_denied",
            Self::AppPermissionDenied => "app_permission_denied",
            Self::AuthorizationMissing => "authorization_missing",
            Self::PermissionUnverified => "permission_unverified",
            Self::ConnectionUnauthorized => "connection_unauthorized",
        }
    }
}

/// Server-authoritative GitHub permission decision.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct GitHubPermissionDecision {
    pub allowed: bool,
    pub effective_access: GitHubEffectiveAccess,
    pub reason: GitHubPermissionReason,
    pub checked_at: DateTime<Utc>,
    pub source_version: Option<String>,
    pub github_user_id: Option<i64>,
}

impl GitHubPermissionDecision {
    /// Build a denied decision.
    pub fn denied(reason: GitHubPermissionReason, checked_at: DateTime<Utc>) -> Self {
        Self {
            allowed: false,
            effective_access: GitHubEffectiveAccess::None,
            reason,
            checked_at,
            source_version: None,
            github_user_id: None,
        }
    }
}

/// A bounded external-object projection. Body text and comments are stored
/// separately so list reads remain bounded.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct GitHubObjectProjection {
    pub id: Uuid,
    pub binding_id: Uuid,
    pub kind: GitHubObjectKind,
    pub external_object_id: String,
    pub parent_external_object_id: Option<String>,
    pub source_version: String,
    pub payload_digest: [u8; 32],
    pub title: Option<String>,
    pub workflow_state: Option<String>,
    pub author_login: Option<String>,
    pub source_url: String,
    pub external_updated_at: Option<DateTime<Utc>>,
    pub last_synced_at: DateTime<Utc>,
    pub freshness: GitHubFreshness,
    pub metadata: serde_json::Value,
    pub is_truncated: bool,
    pub visibility: GitHubObjectVisibility,
    pub tombstoned_at: Option<DateTime<Utc>>,
}

/// A GitHub-native relation retained as provider authority.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct GitHubObjectRelationProjection {
    pub binding_id: Uuid,
    pub source_external_object_id: String,
    pub target_external_object_id: String,
    pub relation_kind: String,
}

/// Bounded source body persisted for the Source Reader.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct GitHubSourceDocumentProjection {
    pub object_id: Uuid,
    pub body_markdown: String,
    pub body_sha256: [u8; 32],
    pub is_truncated: bool,
    pub fetched_at: DateTime<Utc>,
}

/// One page of a source document's comments.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct GitHubSourceCommentProjection {
    pub id: Uuid,
    pub object_id: Uuid,
    pub external_comment_id: String,
    pub parent_external_comment_id: Option<String>,
    pub author_login: Option<String>,
    pub body_markdown: String,
    pub body_sha256: [u8; 32],
    pub is_truncated: bool,
    pub source_created_at: Option<DateTime<Utc>>,
    pub source_updated_at: Option<DateTime<Utc>>,
    pub provider_position: i64,
}

/// One batch returned by the provider adapter and applied atomically.
#[derive(Clone, Debug, Default, Eq, PartialEq, Serialize, Deserialize)]
pub struct GitHubProjectionBatch {
    pub repository: Option<GitHubRepositoryProjection>,
    pub objects: Vec<GitHubObjectProjection>,
    pub relations: Vec<GitHubObjectRelationProjection>,
    pub documents: Vec<GitHubSourceDocumentProjection>,
    pub comments: Vec<GitHubSourceCommentProjection>,
    pub tombstoned_external_object_ids: Vec<String>,
    pub next_cursor: Option<String>,
    pub exhausted: bool,
}

/// Repository metadata projection.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct GitHubRepositoryProjection {
    pub repository_id: i64,
    pub full_name: String,
    pub visibility: String,
    pub default_branch: String,
    pub archived: bool,
    pub source_url: String,
    pub external_updated_at: Option<DateTime<Utc>>,
    pub payload_digest: [u8; 32],
}

/// Compute binding freshness from a successful sync timestamp.
pub fn compute_freshness(
    state: GitHubFreshness,
    last_success_at: Option<DateTime<Utc>>,
    now: DateTime<Utc>,
    budget: Duration,
) -> GitHubFreshness {
    match state {
        GitHubFreshness::Backfilling
        | GitHubFreshness::Unauthorized
        | GitHubFreshness::Error
        | GitHubFreshness::Disabled => state,
        GitHubFreshness::Fresh => match last_success_at {
            Some(last_success_at) if now - last_success_at <= budget => GitHubFreshness::Fresh,
            _ => GitHubFreshness::Stale,
        },
        GitHubFreshness::Stale => match last_success_at {
            Some(last_success_at) if now - last_success_at <= budget => GitHubFreshness::Fresh,
            _ => GitHubFreshness::Stale,
        },
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn connection_transition_table_matches_contract() {
        assert!(GitHubConnectionState::Configuring.can_transition_to(GitHubConnectionState::Active));
        assert!(
            GitHubConnectionState::Active.can_transition_to(GitHubConnectionState::Unauthorized)
        );
        assert!(
            !GitHubConnectionState::Disabled.can_transition_to(GitHubConnectionState::Configuring)
        );
    }

    #[test]
    fn freshness_does_not_upgrade_terminal_states() {
        let now = Utc::now();
        for state in [
            GitHubFreshness::Backfilling,
            GitHubFreshness::Unauthorized,
            GitHubFreshness::Error,
            GitHubFreshness::Disabled,
        ] {
            assert_eq!(
                compute_freshness(state, Some(now), now, Duration::minutes(10)),
                state
            );
        }
    }

    #[test]
    fn old_successful_sync_is_stale() {
        let now = Utc::now();
        assert_eq!(
            compute_freshness(
                GitHubFreshness::Fresh,
                Some(now - Duration::minutes(11)),
                now,
                Duration::minutes(10),
            ),
            GitHubFreshness::Stale
        );
    }
}
