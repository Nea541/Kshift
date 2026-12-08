use chrono::{DateTime, Utc};
use domain::{
    github_write::{GitHubMutation, GitHubOperationErrorClass, GitHubOperationResult},
    integration::{GitHubEffectiveAccess, GitHubObjectKind, GitHubSyncErrorClass},
};
use serde::{Deserialize, Serialize};

use super::secret::SecretValue;

/// Server-side GitHub connection configuration loaded from PostgreSQL.
#[derive(Clone, Debug)]
pub struct GitHubRemoteConfig {
    pub host: String,
    pub web_base: String,
    pub rest_base: String,
    pub graphql_url: String,
    pub app_id: i64,
    pub client_id: String,
    pub installation_id: i64,
    pub app_private_key_ref: String,
    pub user_agent: String,
    pub capability_profile: String,
}

/// Credentials resolved in memory for one provider operation.
#[derive(Debug)]
pub struct GitHubCredentials {
    pub installation_token: SecretValue,
    pub user_token: Option<SecretValue>,
    pub github_login: Option<String>,
}

/// One provider request understood by the mockable source adapter.
#[derive(Clone, Debug, Eq, PartialEq)]
pub enum GitHubFetchRequest {
    InstallationRepositories {
        cursor: Option<String>,
        limit: u32,
    },
    Repository {
        full_name: String,
    },
    Issues {
        full_name: String,
        cursor: Option<String>,
        since: Option<DateTime<Utc>>,
        limit: u32,
    },
    Discussions {
        full_name: String,
        cursor: Option<String>,
        limit: u32,
    },
    PullRequests {
        full_name: String,
        cursor: Option<String>,
        limit: u32,
    },
    PullRequestReviews {
        full_name: String,
        number: u64,
        cursor: Option<String>,
        limit: u32,
    },
    PullRequestDetails {
        full_name: String,
        numbers: Vec<u64>,
        limit: u32,
    },
    CheckRuns {
        full_name: String,
        git_ref: String,
        cursor: Option<String>,
        limit: u32,
    },
    Commits {
        full_name: String,
        branch: String,
        since: Option<DateTime<Utc>>,
        cursor: Option<String>,
        limit: u32,
    },
    SubIssues {
        full_name: String,
        issue_number: u64,
        cursor: Option<String>,
        limit: u32,
    },
    BlockedBy {
        full_name: String,
        issue_number: u64,
        cursor: Option<String>,
        limit: u32,
    },
    SourceDocument {
        full_name: String,
        kind: GitHubObjectKind,
        external_object_id: String,
        object_number: Option<u64>,
        cursor: Option<String>,
        limit: u32,
    },
    RepositoryPermission {
        full_name: String,
        expected_repository_id: Option<i64>,
        github_user_id: i64,
        github_login: String,
    },
}

/// One normalized provider response.
#[derive(Clone, Debug, Eq, PartialEq)]
pub enum GitHubFetchResponse {
    Repositories(GitHubRepositoryPage),
    Repository(GitHubRepositoryData),
    Objects(GitHubObjectPage),
    PullRequestDetails(Vec<GitHubPullRequestDetail>),
    SourceDocument(GitHubSourceDocumentData),
    Permission(GitHubPermissionProbe),
}

/// One bounded PR detail batch used to avoid per-PR review/check requests.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct GitHubPullRequestDetail {
    pub number: u64,
    pub reviews_complete: bool,
    pub checks_complete: bool,
    pub check_run_ids: Vec<String>,
    pub objects: Vec<GitHubObjectData>,
}

/// A page of repositories visible to one App installation.
#[derive(Clone, Debug, Default, Eq, PartialEq)]
pub struct GitHubRepositoryPage {
    pub repositories: Vec<GitHubRepositoryData>,
    pub next_cursor: Option<String>,
    pub exhausted: bool,
}

/// Repository metadata returned by GitHub.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct GitHubRepositoryData {
    pub repository_id: i64,
    pub full_name: String,
    pub visibility: String,
    pub default_branch: String,
    pub archived: bool,
    pub source_url: String,
    pub external_updated_at: Option<DateTime<Utc>>,
    pub source_version: String,
}

/// Bounded object metadata returned for one page.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct GitHubObjectData {
    pub kind: GitHubObjectKind,
    pub external_object_id: String,
    pub parent_external_object_id: Option<String>,
    pub source_version: String,
    pub title: Option<String>,
    pub workflow_state: Option<String>,
    pub author_login: Option<String>,
    pub source_url: String,
    pub external_updated_at: Option<DateTime<Utc>>,
    pub metadata: serde_json::Value,
    pub is_truncated: bool,
}

/// GitHub-native relation discovered while fetching a page.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct GitHubRelationData {
    pub source_external_object_id: String,
    pub target_external_object_id: String,
    pub relation_kind: String,
}

/// A bounded object page with a resumable provider cursor.
#[derive(Clone, Debug, Default, Eq, PartialEq)]
pub struct GitHubObjectPage {
    pub repository: Option<GitHubRepositoryData>,
    pub objects: Vec<GitHubObjectData>,
    pub relations: Vec<GitHubRelationData>,
    pub relations_truncated: bool,
    pub tombstone_external_object_ids: Vec<String>,
    pub next_cursor: Option<String>,
    pub exhausted: bool,
}

/// Raw source data returned only to the Source Reader path.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct GitHubSourceDocumentData {
    pub object: GitHubObjectData,
    pub body_markdown: String,
    pub body_is_truncated: bool,
    pub comments_are_truncated: bool,
    pub comments: Vec<GitHubSourceCommentData>,
    pub next_cursor: Option<String>,
    pub exhausted: bool,
}

/// One source comment in provider order.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct GitHubSourceCommentData {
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

/// Result of a user-specific repository permission probe.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct GitHubPermissionProbe {
    pub effective_access: GitHubEffectiveAccess,
    pub source_version: Option<String>,
    pub github_user_id: i64,
}

/// Redacted provider failure.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct GitHubFetchError {
    pub class: GitHubSyncErrorClass,
    pub status: Option<u16>,
    pub retry_after_seconds: Option<u32>,
    pub rate_limit_reset_at: Option<DateTime<Utc>>,
    pub rate_limit_remaining: Option<i32>,
    pub request_id: Option<String>,
    pub message: String,
}

/// Target projection metadata resolved before a write or reconciliation.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct GitHubWriteTarget {
    pub object_id: uuid::Uuid,
    pub kind: GitHubObjectKind,
    pub external_object_id: String,
    pub number: Option<u64>,
    pub source_version: String,
    pub source_url: String,
}

/// One outbound mutation request passed to the provider adapter.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct GitHubWriteRequest {
    pub operation_id: uuid::Uuid,
    pub full_name: String,
    pub repository_id: i64,
    pub repository_node_id: String,
    pub target: Option<GitHubWriteTarget>,
    pub mutation: GitHubMutation,
    pub operation_marker: String,
}

/// Provider result for a write attempt or reconciliation.
#[derive(Clone, Debug, Eq, PartialEq)]
pub enum GitHubWriteOutcome {
    Confirmed(GitHubOperationResult),
    Rejected(GitHubWriteFailure),
    Unknown(GitHubWriteFailure),
}

/// Sanitized provider failure or ambiguity details.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct GitHubWriteFailure {
    pub class: GitHubOperationErrorClass,
    pub http_status: Option<u16>,
    pub github_request_id: Option<String>,
    pub retry_after_seconds: Option<u32>,
    pub rate_limit_reset_at: Option<DateTime<Utc>>,
    pub message: String,
    pub retryable: bool,
    pub response_sha256: Option<[u8; 32]>,
}

/// Mockable GitHub mutation adapter.
#[async_trait::async_trait]
pub trait GitHubWriteSource: Send + Sync {
    async fn execute_write(
        &self,
        config: &GitHubRemoteConfig,
        credentials: &GitHubCredentials,
        request: GitHubWriteRequest,
    ) -> GitHubWriteOutcome;

    async fn reconcile_write(
        &self,
        config: &GitHubRemoteConfig,
        credentials: &GitHubCredentials,
        request: GitHubWriteRequest,
    ) -> GitHubWriteOutcome;
}

impl GitHubFetchError {
    /// Whether a bounded automatic retry is allowed.
    pub const fn retryable(&self) -> bool {
        self.class.retryable()
    }
}

/// Mockable GitHub source adapter. Implementations perform HTTP I/O but must
/// return normalized data without leaking credentials into errors.
#[async_trait::async_trait]
pub trait GitHubSource: Send + Sync {
    async fn fetch(
        &self,
        config: &GitHubRemoteConfig,
        credentials: &GitHubCredentials,
        request: GitHubFetchRequest,
    ) -> Result<GitHubFetchResponse, GitHubFetchError>;
}

/// Deterministic identity for an external object inside one binding.
pub fn object_id(
    binding_id: uuid::Uuid,
    kind: GitHubObjectKind,
    external_object_id: &str,
) -> uuid::Uuid {
    uuid::Uuid::new_v5(
        &binding_id,
        format!("{}:{external_object_id}", kind.as_str()).as_bytes(),
    )
}
