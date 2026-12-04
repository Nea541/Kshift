//! Provider-neutral GitHub outbound operation types.
//!
//! These types model Kshift's durable write intent and public operation state.
//! They do not contain credentials or perform I/O.

use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::integration::GitHubObjectKind;

pub const MAX_GITHUB_TITLE_CHARS: usize = 256;
pub const MAX_GITHUB_BODY_BYTES: usize = 512 * 1024;
pub const MAX_GITHUB_COMMENT_BYTES: usize = 128 * 1024;
pub const MAX_GITHUB_LABELS: usize = 50;
pub const MAX_GITHUB_ASSIGNEES: usize = 20;

/// Provider boundary input for a committed workflow completion. The workflow
/// owner supplies the event ID and expected source version; polling cannot
/// manufacture a completion or authorize a GitHub write.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct DiscussionWritebackEvent {
    pub event_id: Uuid,
    pub project_id: Uuid,
    pub binding_id: Uuid,
    pub discussion_id: Uuid,
    pub expected_source_version: String,
    pub body_markdown: String,
}

/// A command candidate, not permission to submit. Keep this original payload for
/// replay rather than silently rebasing it onto a later provider version.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct DiscussionWritebackPlan {
    pub client_id: Uuid,
    pub command_id: Uuid,
    pub project_id: Uuid,
    pub binding_id: Uuid,
    pub mutation: GitHubMutation,
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub enum DiscussionWritebackBlocked {
    UnknownTarget,
    SourceConflict,
    InvalidEvent(String),
}

impl DiscussionWritebackEvent {
    pub fn plan(
        self,
        observation: Option<&crate::integration::GitHubObjectProjection>,
    ) -> Result<DiscussionWritebackPlan, DiscussionWritebackBlocked> {
        use crate::integration::{GitHubFreshness, GitHubObjectVisibility};

        if [
            self.event_id,
            self.project_id,
            self.binding_id,
            self.discussion_id,
        ]
        .iter()
        .any(Uuid::is_nil)
        {
            return Err(DiscussionWritebackBlocked::InvalidEvent(
                "stable event and target identities are required".to_owned(),
            ));
        }
        let target = observation
            .filter(|target| {
                target.id == self.discussion_id
                    && target.binding_id == self.binding_id
                    && target.kind == GitHubObjectKind::Discussion
                    && target.visibility == GitHubObjectVisibility::Visible
                    && target.freshness == GitHubFreshness::Fresh
            })
            .ok_or(DiscussionWritebackBlocked::UnknownTarget)?;
        if target.source_version != self.expected_source_version {
            return Err(DiscussionWritebackBlocked::SourceConflict);
        }
        let mutation = GitHubMutation::AddComment {
            target_object_id: self.discussion_id,
            expected_source_version: self.expected_source_version,
            body_markdown: self.body_markdown,
        };
        mutation
            .validate()
            .map_err(DiscussionWritebackBlocked::InvalidEvent)?;
        // Scope the event to the project/binding but not the mutable payload.
        // Reusing an event ID with edited content or a new target must conflict.
        let namespace = Uuid::new_v5(
            &Uuid::NAMESPACE_OID,
            b"kshift.github.discussion-writeback.v1",
        );
        let client_id = Uuid::new_v5(
            &Uuid::new_v5(&namespace, self.project_id.as_bytes()),
            self.binding_id.as_bytes(),
        );
        Ok(DiscussionWritebackPlan {
            client_id,
            command_id: self.event_id,
            project_id: self.project_id,
            binding_id: self.binding_id,
            mutation,
        })
    }
}

/// Public operation state. `Unknown` may have reached GitHub and must be
/// reconciled before another non-idempotent mutation is attempted.
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum GitHubOperationState {
    Pending,
    Confirmed,
    Failed,
    Unknown,
}

impl GitHubOperationState {
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Pending => "pending",
            Self::Confirmed => "confirmed",
            Self::Failed => "failed",
            Self::Unknown => "unknown",
        }
    }

    pub fn parse(value: &str) -> Option<Self> {
        Some(match value {
            "pending" => Self::Pending,
            "confirmed" => Self::Confirmed,
            "failed" => Self::Failed,
            "unknown" => Self::Unknown,
            _ => return None,
        })
    }

    pub const fn is_terminal(self) -> bool {
        matches!(self, Self::Confirmed | Self::Failed)
    }
}

/// Supported GitHub mutation family.
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum GitHubMutationKind {
    CreateIssue,
    CreateDiscussion,
    AddComment,
    SetLabels,
    SetAssignees,
    SetMilestone,
    SetState,
    CreatePullRequest,
}

impl GitHubMutationKind {
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::CreateIssue => "create_issue",
            Self::CreateDiscussion => "create_discussion",
            Self::AddComment => "add_comment",
            Self::SetLabels => "set_labels",
            Self::SetAssignees => "set_assignees",
            Self::SetMilestone => "set_milestone",
            Self::SetState => "set_state",
            Self::CreatePullRequest => "create_pull_request",
        }
    }

    pub fn parse(value: &str) -> Option<Self> {
        Some(match value {
            "create_issue" => Self::CreateIssue,
            "create_discussion" => Self::CreateDiscussion,
            "add_comment" => Self::AddComment,
            "set_labels" => Self::SetLabels,
            "set_assignees" => Self::SetAssignees,
            "set_milestone" => Self::SetMilestone,
            "set_state" => Self::SetState,
            "create_pull_request" => Self::CreatePullRequest,
            _ => return None,
        })
    }

    pub const fn non_idempotent_create(self) -> bool {
        matches!(
            self,
            Self::CreateIssue | Self::CreateDiscussion | Self::AddComment | Self::CreatePullRequest
        )
    }
}

/// Open/closed workflow state accepted by GitHub Issue mutations.
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum GitHubIssueState {
    Open,
    Closed,
}

impl GitHubIssueState {
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Open => "open",
            Self::Closed => "closed",
        }
    }
}

/// One typed write intent. Target IDs are Kshift projection IDs.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum GitHubMutation {
    CreateIssue {
        title: String,
        body_markdown: String,
        labels: Vec<String>,
        assignee_logins: Vec<String>,
        milestone_number: Option<i64>,
    },
    CreateDiscussion {
        category_id: String,
        title: String,
        body_markdown: String,
    },
    AddComment {
        target_object_id: Uuid,
        expected_source_version: String,
        body_markdown: String,
    },
    SetLabels {
        target_object_id: Uuid,
        expected_source_version: String,
        labels: Vec<String>,
    },
    SetAssignees {
        target_object_id: Uuid,
        expected_source_version: String,
        assignee_logins: Vec<String>,
    },
    SetMilestone {
        target_object_id: Uuid,
        expected_source_version: String,
        milestone_number: Option<i64>,
    },
    SetState {
        target_object_id: Uuid,
        expected_source_version: String,
        state: GitHubIssueState,
    },
    CreatePullRequest {
        title: String,
        body_markdown: String,
        head_ref: String,
        base_ref: String,
        draft: bool,
    },
}

impl GitHubMutation {
    pub const fn kind(&self) -> GitHubMutationKind {
        match self {
            Self::CreateIssue { .. } => GitHubMutationKind::CreateIssue,
            Self::CreateDiscussion { .. } => GitHubMutationKind::CreateDiscussion,
            Self::AddComment { .. } => GitHubMutationKind::AddComment,
            Self::SetLabels { .. } => GitHubMutationKind::SetLabels,
            Self::SetAssignees { .. } => GitHubMutationKind::SetAssignees,
            Self::SetMilestone { .. } => GitHubMutationKind::SetMilestone,
            Self::SetState { .. } => GitHubMutationKind::SetState,
            Self::CreatePullRequest { .. } => GitHubMutationKind::CreatePullRequest,
        }
    }

    /// Whether this mutation can use the projected target kind.
    pub const fn accepts_target_kind(&self, kind: GitHubObjectKind) -> bool {
        match self {
            Self::CreateIssue { .. }
            | Self::CreateDiscussion { .. }
            | Self::CreatePullRequest { .. } => false,
            Self::AddComment { .. } => matches!(
                kind,
                GitHubObjectKind::Issue
                    | GitHubObjectKind::Discussion
                    | GitHubObjectKind::PullRequest
            ),
            Self::SetLabels { .. } | Self::SetAssignees { .. } | Self::SetMilestone { .. } => {
                matches!(
                    kind,
                    GitHubObjectKind::Issue | GitHubObjectKind::PullRequest
                )
            }
            Self::SetState { .. } => matches!(kind, GitHubObjectKind::Issue),
        }
    }

    pub const fn target_object_id(&self) -> Option<Uuid> {
        match self {
            Self::CreateIssue { .. }
            | Self::CreateDiscussion { .. }
            | Self::CreatePullRequest { .. } => None,
            Self::AddComment {
                target_object_id, ..
            }
            | Self::SetLabels {
                target_object_id, ..
            }
            | Self::SetAssignees {
                target_object_id, ..
            }
            | Self::SetMilestone {
                target_object_id, ..
            }
            | Self::SetState {
                target_object_id, ..
            } => Some(*target_object_id),
        }
    }

    pub fn validate(&self) -> Result<(), String> {
        match self {
            Self::CreateIssue {
                title,
                body_markdown,
                labels,
                assignee_logins,
                milestone_number,
            } => {
                validate_title(title)?;
                validate_body(body_markdown, MAX_GITHUB_BODY_BYTES)?;
                validate_unique_nonempty(labels, MAX_GITHUB_LABELS, "labels")?;
                validate_unique_nonempty(assignee_logins, MAX_GITHUB_ASSIGNEES, "assignees")?;
                if milestone_number.is_some_and(|value| value <= 0) {
                    return Err("milestone_number must be positive".to_owned());
                }
            }
            Self::CreateDiscussion {
                category_id,
                title,
                body_markdown,
            } => {
                if category_id.trim().is_empty() {
                    return Err("category_id must not be empty".to_owned());
                }
                validate_title(title)?;
                validate_body(body_markdown, MAX_GITHUB_BODY_BYTES)?;
            }
            Self::AddComment {
                target_object_id,
                expected_source_version,
                body_markdown,
            } => {
                validate_target(*target_object_id, expected_source_version)?;
                validate_body(body_markdown, MAX_GITHUB_COMMENT_BYTES)?;
                if body_markdown.trim().is_empty() {
                    return Err("comment body must not be empty".to_owned());
                }
            }
            Self::SetLabels {
                target_object_id,
                expected_source_version,
                labels,
            } => {
                validate_target(*target_object_id, expected_source_version)?;
                validate_unique_nonempty(labels, MAX_GITHUB_LABELS, "labels")?;
            }
            Self::SetAssignees {
                target_object_id,
                expected_source_version,
                assignee_logins,
            } => {
                validate_target(*target_object_id, expected_source_version)?;
                validate_unique_nonempty(assignee_logins, MAX_GITHUB_ASSIGNEES, "assignees")?;
            }
            Self::SetMilestone {
                target_object_id,
                expected_source_version,
                milestone_number,
            } => {
                validate_target(*target_object_id, expected_source_version)?;
                if milestone_number.is_some_and(|value| value <= 0) {
                    return Err("milestone_number must be positive".to_owned());
                }
            }
            Self::SetState {
                target_object_id,
                expected_source_version,
                ..
            } => validate_target(*target_object_id, expected_source_version)?,
            Self::CreatePullRequest {
                title,
                body_markdown,
                head_ref,
                base_ref,
                ..
            } => {
                validate_title(title)?;
                validate_body(body_markdown, MAX_GITHUB_BODY_BYTES)?;
                validate_ref(head_ref, "head_ref")?;
                validate_ref(base_ref, "base_ref")?;
                if head_ref == base_ref {
                    return Err("head_ref and base_ref must differ".to_owned());
                }
            }
        }
        Ok(())
    }
}

/// Stable write error taxonomy.
#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum GitHubOperationErrorClass {
    PermissionDenied,
    AuthorizationRequired,
    RateLimited,
    Transient,
    Validation,
    Conflict,
    Ambiguous,
    InvalidResponse,
    Unknown,
    Abandoned,
}

impl GitHubOperationErrorClass {
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::PermissionDenied => "permission_denied",
            Self::AuthorizationRequired => "authorization_required",
            Self::RateLimited => "rate_limited",
            Self::Transient => "transient",
            Self::Validation => "validation",
            Self::Conflict => "conflict",
            Self::Ambiguous => "ambiguous",
            Self::InvalidResponse => "invalid_response",
            Self::Unknown => "unknown",
            Self::Abandoned => "abandoned",
        }
    }

    pub const fn retryable(self) -> bool {
        matches!(self, Self::RateLimited | Self::Transient)
    }
}

/// Confirmed provider result.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct GitHubOperationResult {
    pub external_object_id: String,
    pub external_number: Option<u64>,
    pub source_url: String,
    pub source_version: String,
    pub summary: serde_json::Value,
    pub response_sha256: [u8; 32],
}

/// Public operation record returned by Core API and client adapters.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct GitHubOperation {
    pub id: Uuid,
    pub client_id: Uuid,
    pub command_id: Uuid,
    pub project_id: Uuid,
    pub binding_id: Uuid,
    pub actor_id: Uuid,
    pub github_actor_id: Option<i64>,
    pub github_actor_login: Option<String>,
    pub kind: GitHubMutationKind,
    pub state: GitHubOperationState,
    pub target_object_id: Option<Uuid>,
    pub expected_projection_revision: Option<u64>,
    pub expected_source_version: Option<String>,
    pub request_summary: serde_json::Value,
    pub attempt_count: u32,
    pub retryable: bool,
    pub reconcile_requested: bool,
    pub error_class: Option<GitHubOperationErrorClass>,
    pub error_message: Option<String>,
    pub result: Option<GitHubOperationResult>,
    pub created_at: chrono::DateTime<chrono::Utc>,
    pub updated_at: chrono::DateTime<chrono::Utc>,
    pub completed_at: Option<chrono::DateTime<chrono::Utc>>,
}

impl GitHubOperation {
    pub const fn requires_reconciliation(&self) -> bool {
        matches!(self.state, GitHubOperationState::Unknown)
    }
}

/// Validate a public state transition.
pub fn can_transition_operation(current: GitHubOperationState, next: GitHubOperationState) -> bool {
    matches!(
        (current, next),
        (GitHubOperationState::Pending, GitHubOperationState::Pending)
            | (
                GitHubOperationState::Pending,
                GitHubOperationState::Confirmed
            )
            | (GitHubOperationState::Pending, GitHubOperationState::Failed)
            | (GitHubOperationState::Pending, GitHubOperationState::Unknown)
            | (
                GitHubOperationState::Unknown,
                GitHubOperationState::Confirmed
            )
            | (GitHubOperationState::Unknown, GitHubOperationState::Failed)
            | (GitHubOperationState::Unknown, GitHubOperationState::Unknown)
            | (GitHubOperationState::Failed, GitHubOperationState::Pending)
    )
}

fn validate_target(target: Uuid, expected_source_version: &str) -> Result<(), String> {
    if target.is_nil() {
        return Err("target_object_id must not be nil".to_owned());
    }
    if expected_source_version.trim().is_empty() {
        return Err("expected_source_version must not be empty".to_owned());
    }
    Ok(())
}

fn validate_title(value: &str) -> Result<(), String> {
    let len = value.trim().chars().count();
    if len == 0 || len > MAX_GITHUB_TITLE_CHARS {
        return Err(format!(
            "title must contain 1 to {MAX_GITHUB_TITLE_CHARS} characters"
        ));
    }
    Ok(())
}

fn validate_body(value: &str, limit: usize) -> Result<(), String> {
    if value.len() > limit {
        return Err(format!("body exceeds {limit} UTF-8 bytes"));
    }
    Ok(())
}

fn validate_unique_nonempty(values: &[String], max: usize, field: &str) -> Result<(), String> {
    if values.len() > max {
        return Err(format!("{field} must contain at most {max} values"));
    }
    let mut seen = std::collections::HashSet::with_capacity(values.len());
    for value in values {
        if value.trim().is_empty() || value.len() > 255 {
            return Err(format!("{field} values must contain 1 to 255 bytes"));
        }
        if !seen.insert(value.as_str()) {
            return Err(format!("{field} must not contain duplicates"));
        }
    }
    Ok(())
}

fn validate_ref(value: &str, field: &str) -> Result<(), String> {
    if value.trim().is_empty() || value.len() > 255 || value.starts_with('-') {
        return Err(format!("{field} is invalid"));
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn writeback_plans_are_stable_and_do_not_rebase_or_infer_completion() {
        use crate::integration::{GitHubFreshness, GitHubObjectProjection, GitHubObjectVisibility};
        let mut observed = GitHubObjectProjection {
            id: Uuid::new_v4(),
            binding_id: Uuid::new_v4(),
            kind: GitHubObjectKind::Discussion,
            external_object_id: "D_1".to_owned(),
            parent_external_object_id: None,
            source_version: "v1".to_owned(),
            payload_digest: [0; 32],
            title: None,
            workflow_state: None,
            author_login: None,
            source_url: "https://github.com/o/r/discussions/1".to_owned(),
            external_updated_at: None,
            last_synced_at: chrono::Utc::now(),
            freshness: GitHubFreshness::Fresh,
            metadata: serde_json::json!({}),
            is_truncated: false,
            visibility: GitHubObjectVisibility::Visible,
            tombstoned_at: None,
        };
        let event = DiscussionWritebackEvent {
            event_id: Uuid::new_v4(),
            project_id: Uuid::new_v4(),
            binding_id: observed.binding_id,
            discussion_id: observed.id,
            expected_source_version: "v1".to_owned(),
            body_markdown: "Node completed".to_owned(),
        };
        let first = event.clone().plan(Some(&observed)).unwrap();
        assert_eq!(first, event.clone().plan(Some(&observed)).unwrap());
        assert_eq!(first.command_id, event.event_id);
        observed.source_version = "v2".to_owned();
        assert_eq!(
            event.clone().plan(Some(&observed)),
            Err(DiscussionWritebackBlocked::SourceConflict)
        );
        observed.freshness = GitHubFreshness::Stale;
        assert_eq!(
            event.clone().plan(Some(&observed)),
            Err(DiscussionWritebackBlocked::UnknownTarget)
        );
        assert_eq!(
            event.plan(None),
            Err(DiscussionWritebackBlocked::UnknownTarget)
        );
    }

    #[test]
    fn pull_request_requires_distinct_existing_style_refs() {
        let mutation = GitHubMutation::CreatePullRequest {
            title: "PR".to_owned(),
            body_markdown: String::new(),
            head_ref: "feature/test".to_owned(),
            base_ref: "main".to_owned(),
            draft: true,
        };
        assert!(mutation.validate().is_ok());
        let same = GitHubMutation::CreatePullRequest {
            title: "PR".to_owned(),
            body_markdown: String::new(),
            head_ref: "main".to_owned(),
            base_ref: "main".to_owned(),
            draft: true,
        };
        assert!(same.validate().is_err());
    }

    #[test]
    fn target_kind_capabilities_are_narrow() {
        let target = Uuid::new_v4();
        let state = GitHubMutation::SetState {
            target_object_id: target,
            expected_source_version: "v1".to_owned(),
            state: GitHubIssueState::Closed,
        };
        assert!(state.accepts_target_kind(GitHubObjectKind::Issue));
        assert!(!state.accepts_target_kind(GitHubObjectKind::PullRequest));
        let comment = GitHubMutation::AddComment {
            target_object_id: target,
            expected_source_version: "v1".to_owned(),
            body_markdown: "comment".to_owned(),
        };
        assert!(comment.accepts_target_kind(GitHubObjectKind::Discussion));
        assert!(!comment.accepts_target_kind(GitHubObjectKind::Commit));
    }

    #[test]
    fn empty_comments_are_rejected() {
        let mutation = GitHubMutation::AddComment {
            target_object_id: Uuid::new_v4(),
            expected_source_version: "v1".to_owned(),
            body_markdown: "   ".to_owned(),
        };
        assert!(mutation.validate().is_err());
    }

    #[test]
    fn unknown_requires_reconciliation() {
        assert!(!GitHubOperationState::Unknown.is_terminal());
        assert!(!GitHubOperationErrorClass::Ambiguous.retryable());
    }
}
