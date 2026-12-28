pub(crate) mod schedule;
use std::sync::Arc;
use std::time::{Duration, Instant};

use chrono::{DateTime, NaiveDate, Utc};
use contract::{
    plan_actor_role_from_proto, plan_depth_command_to_proto, plan_depth_snapshot_from_proto,
    plan_report_from_proto, v1, PlanDepthCommandInput, MAX_UNARY_REQUEST_BYTES,
};
use domain::{
    ChangeEvent, Command, CommandEnvelope, Maybe, Project, ProjectAuditEntry, ProjectMember,
    ProjectRole, ProjectSnapshot, ResetReason, Task, TaskMutation, TaskPatch, TaskPriority,
    TaskRepeatRule, TaskStatus, Workspace, WorkspaceCommandEnvelope, WorkspaceCommandResult,
    WorkspaceInviteAcceptRequest, WorkspaceInviteAcceptResult, WorkspaceInviteCreateRequest,
    WorkspaceInviteCreateResult, WorkspaceInviteLink, WorkspaceInviteRevokeRequest,
    WorkspaceInviteRevokeResult, WorkspaceKind, WorkspaceMember, WorkspaceRole,
    DEFAULT_WORKSPACE_MEMBER_SEARCH_LIMIT, MAX_WORKSPACE_MEMBER_SEARCH_LIMIT,
    MAX_WORKSPACE_MEMBER_SEARCH_QUERY_CHARS, WORKSPACE_SNAPSHOT_SCHEMA_VERSION,
};
use kshift_core::{
    PlanActorRole, PlanDepthSnapshot, ProjectOverviewProjection, TaskHistoryProjection,
    TaskSummaryProjection, WorkReport,
};
use prost_types::Timestamp;
use serde::{Deserialize, Serialize};
use tokio::sync::{mpsc, RwLock};
use tokio_util::sync::CancellationToken;
use tonic::transport::{Certificate, Channel, ClientTlsConfig, Endpoint};
use tonic::Request;
use uuid::Uuid;

use crate::cache::{estimated_retained_bytes, EventApplyResult, SnapshotCache};
use crate::error::ClientErrorView;
use crate::retry::{jittered_retry_delay, retry_with_deadline};
use crate::{AttachmentCache, AuthToken, ClientConfig, ClientError};

const WATCH_HEARTBEAT_TIMEOUT: Duration = Duration::from_secs(30);
const WATCH_MAX_BACKOFF_EXPONENT: u32 = 5;

/// Project row returned by `ListProjects`.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct ProjectSummary {
    /// Project identity.
    pub id: Uuid,
    /// Workspace that owns the project. Absent data from an old server is kept.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub workspace_id: Option<Uuid>,
    /// Project display name.
    pub name: String,
    /// IANA time zone.
    pub time_zone: String,
    /// Current project revision.
    pub current_revision: u64,
}

/// Workspace row returned by `ListWorkspaces`, flattened with the caller role.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct WorkspaceSummary {
    /// Workspace identity.
    pub id: Uuid,
    /// Workspace display name.
    pub name: String,
    /// Personal or team workspace kind.
    pub kind: WorkspaceKind,
    /// Canonical uppercase `#RRGGBB` color.
    pub color_hex: String,
    /// Server-authoritative Workspace version.
    pub version: u64,
    /// Caller's authoritative Workspace role.
    pub role: WorkspaceRole,
    /// Creation timestamp.
    pub created_at: DateTime<Utc>,
    /// Last update timestamp.
    pub updated_at: DateTime<Utc>,
}

/// FFI/client JSON projection returned by `list_workspaces`.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct WorkspaceList {
    /// Workspaces ordered with the personal workspace first.
    pub workspaces: Vec<WorkspaceSummary>,
}

/// User entry exposed by a Workspace snapshot or candidate search.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct WorkspaceUserSummary {
    /// User identity.
    pub id: Uuid,
    /// User display name.
    pub display_name: String,
}

/// Workspace snapshot JSON projection.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct WorkspaceSnapshotView {
    /// Workspace snapshot schema version (`1`).
    pub schema_version: String,
    /// Workspace configuration and version.
    pub workspace: Workspace,
    /// Caller's server-authoritative Workspace role.
    pub actor_role: WorkspaceRole,
    /// Full member directory for owners/admins; empty otherwise.
    pub users: Vec<WorkspaceUserSummary>,
    /// Full member list for owners/admins; empty otherwise.
    pub members: Vec<WorkspaceMember>,
    /// Snapshot generation timestamp.
    pub generated_at: DateTime<Utc>,
}

/// Candidate-search JSON projection.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct WorkspaceMemberCandidates {
    /// Active users not yet in the Workspace.
    pub candidates: Vec<WorkspaceUserSummary>,
}

/// One project row in the explicit Workspace project-list projection.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct WorkspaceProjectSummary {
    /// Project identity.
    pub id: Uuid,
    /// Project Workspace identity when supplied by the server.
    pub workspace_id: Option<Uuid>,
    /// Project display name.
    pub name: String,
    /// IANA time zone.
    pub time_zone: String,
    /// Current project revision.
    pub current_revision: u64,
    /// Caller's ProjectRole, or null for metadata-only Owner/Admin rows.
    pub role: Option<ProjectRole>,
}

/// Explicit Workspace project-list JSON projection.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct WorkspaceProjects {
    /// Requested Workspace identity.
    pub workspace_id: Uuid,
    /// Projects visible to the caller in the requested Workspace.
    pub projects: Vec<WorkspaceProjectSummary>,
}

/// Successful command outcome.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct CommandOutcome {
    /// Command identity.
    pub command_id: Uuid,
    /// New project revision.
    pub revision: u64,
    /// Single normalized change committed by the command.
    pub event: ChangeEvent,
}

/// R3 snapshot and the server-authoritative role for the caller.
#[derive(Clone, Debug, Eq, PartialEq, Serialize)]
pub struct PlanDepthSession {
    /// Immutable R3 snapshot.
    pub snapshot: PlanDepthSnapshot,
    /// Role used by the server for this request.
    pub actor_role: PlanActorRole,
}

/// Event delivered to a Swift subscription.
#[derive(Clone, Debug, Eq, PartialEq)]
pub enum ClientEvent {
    /// Fresh snapshot fetched at subscriptions start or after reset.
    Snapshot(ProjectSnapshot),
    /// Consecutive change event.
    Change(ChangeEvent),
    /// Cached state was discarded and a fresh snapshot is required.
    ResetRequired(ResetNotice),
    /// The watch worker will reconnect after a transient failure.
    Reconnecting(ReconnectNotice),
    /// A terminal client error.
    Error(ClientErrorView),
}

/// Reset notification for a project.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct ResetNotice {
    /// Project identity.
    pub project_id: Uuid,
    /// Revision known before reset.
    pub current_revision: u64,
    /// Oldest revision retained by the server.
    pub minimum_retained_revision: u64,
    /// Machine-readable reset reason.
    pub reason: String,
}

/// Reconnect notification.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct ReconnectNotice {
    /// One-based reconnect attempt.
    pub attempt: u32,
    /// Delay before the reconnect.
    pub retry_in_ms: u64,
}

/// Why a watch worker stopped.
#[derive(Debug)]
pub enum WatchExit {
    /// The caller cancelled the worker.
    Cancelled,
    /// The receiver dropped and no host remains.
    ReceiverClosed,
    /// A non-retryable error ended the worker.
    Terminal(ClientError),
}

/// Rust gRPC client with bounded cache and watch recovery.
pub struct KshiftClient {
    pub(crate) config: Arc<ClientConfig>,
    service: contract::KshiftServiceClient<Channel>,
    pub(crate) workflow_service: v1::workflow_service_client::WorkflowServiceClient<Channel>,
    pub(crate) pipeline_service:
        v1::delivery_pipeline_service_client::DeliveryPipelineServiceClient<Channel>,
    pub(crate) automation_service:
        v1::workflow_automation_service_client::WorkflowAutomationServiceClient<Channel>,
    pub(crate) github_service: contract::GitHubServiceClient<Channel>,
    sync_service: contract::KshiftSyncServiceClient<Channel>,
    pub(crate) token: RwLock<Option<AuthToken>>,
    snapshots: Arc<SnapshotCache>,
    attachments: Arc<AttachmentCache>,
}

impl KshiftClient {
    /// Build a lazy TLS channel. The first RPC establishes the connection.
    pub fn new(config: ClientConfig) -> Result<Self, ClientError> {
        let mut tls = ClientTlsConfig::new().ca_certificate(Certificate::from_pem(config.ca_pem()));
        if let Some(domain) = config.tls_domain() {
            tls = tls.domain_name(domain.to_owned());
        }
        let endpoint = Endpoint::from_shared(config.endpoint().to_owned())
            .map_err(|error| ClientError::InvalidConfig(format!("invalid endpoint: {error}")))?
            .tls_config(tls)
            .map_err(|error| ClientError::InvalidConfig(format!("invalid TLS config: {error}")))?
            .connect_timeout(Duration::from_secs(5))
            .http2_keep_alive_interval(Duration::from_secs(30))
            .keep_alive_timeout(Duration::from_secs(10))
            .tcp_nodelay(true);
        let channel = endpoint.connect_lazy();
        let service = contract::KshiftServiceClient::new(channel.clone())
            .max_decoding_message_size(config.max_response_bytes())
            .max_encoding_message_size(MAX_UNARY_REQUEST_BYTES);
        let github_service = contract::GitHubServiceClient::new(channel.clone())
            .max_decoding_message_size(config.max_response_bytes())
            .max_encoding_message_size(MAX_UNARY_REQUEST_BYTES);
        let workflow_service =
            v1::workflow_service_client::WorkflowServiceClient::new(channel.clone())
                .max_decoding_message_size(config.max_response_bytes())
                .max_encoding_message_size(MAX_UNARY_REQUEST_BYTES);
        let pipeline_service =
            v1::delivery_pipeline_service_client::DeliveryPipelineServiceClient::new(
                channel.clone(),
            )
            .max_decoding_message_size(config.max_response_bytes())
            .max_encoding_message_size(MAX_UNARY_REQUEST_BYTES);
        let automation_service =
            v1::workflow_automation_service_client::WorkflowAutomationServiceClient::new(
                channel.clone(),
            )
            .max_decoding_message_size(config.max_response_bytes())
            .max_encoding_message_size(MAX_UNARY_REQUEST_BYTES);
        let sync_service = contract::KshiftSyncServiceClient::new(channel)
            .max_decoding_message_size(config.max_response_bytes())
            .max_encoding_message_size(MAX_UNARY_REQUEST_BYTES);
        Ok(Self {
            workflow_service,
            pipeline_service,
            automation_service,
            config: Arc::new(config),
            service,
            github_service,
            sync_service,
            token: RwLock::new(None),
            snapshots: Arc::new(SnapshotCache::default()),
            attachments: Arc::new(AttachmentCache::default()),
        })
    }

    /// Replace the bearer token.
    pub async fn set_token(&self, token: AuthToken) {
        *self.token.write().await = Some(token);
    }

    /// Clear the bearer token and all business caches.
    pub async fn clear_token(&self) {
        *self.token.write().await = None;
        self.clear_caches();
    }

    /// Clear normalized snapshots and attachment bytes.
    pub fn clear_caches(&self) {
        self.snapshots.clear_all();
        self.attachments.clear();
    }

    /// Clear one project snapshot after authorization loss.
    pub fn clear_project(&self, project_id: Uuid) {
        self.snapshots.clear_project(project_id);
    }

    /// Clear every cached project snapshot belonging to one Workspace.
    ///
    /// Call this when switching away from a Workspace or when Workspace
    /// membership/role state changes. Legacy snapshots without a Workspace ID
    /// are discarded to prevent cross-Workspace reuse.
    pub fn clear_workspace(&self, workspace_id: Uuid) {
        self.snapshots.clear_workspace(workspace_id);
    }

    /// Read a project from the memory snapshot cache.
    pub fn cached_snapshot(&self, project_id: Uuid) -> Option<ProjectSnapshot> {
        self.snapshots.get(project_id)
    }

    /// Read the canonical JSON already validated and cached with the snapshot.
    pub fn cached_snapshot_json(&self, project_id: Uuid) -> Option<Arc<[u8]>> {
        self.snapshots.get_json(project_id)
    }

    /// Cache one attachment by SHA-256 key.
    pub fn cache_attachment(&self, sha256_hex: &str, bytes: &[u8]) -> Result<(), ClientError> {
        self.attachments.put(sha256_hex, bytes.to_vec())
    }

    /// Read one cached attachment by SHA-256 key.
    pub fn cached_attachment(&self, sha256_hex: &str) -> Option<Vec<u8>> {
        self.attachments.get(sha256_hex)
    }

    /// Clear the attachment cache.
    pub fn clear_attachment_cache(&self) {
        self.attachments.clear();
    }

    /// List the projects visible to the current identity.
    ///
    /// This compatibility entry omits `workspace_id` and therefore returns
    /// only projects where the caller has an active ProjectMember role.
    pub async fn list_projects(
        &self,
        deadline: Option<Duration>,
        cancel: &CancellationToken,
    ) -> Result<Vec<ProjectSummary>, ClientError> {
        let response = self.list_projects_response(None, deadline, cancel).await?;
        response
            .projects
            .into_iter()
            .map(project_summary_from_proto)
            .collect()
    }

    /// List projects restricted to one explicit Workspace, including roles.
    pub async fn list_workspace_projects(
        &self,
        workspace_id: Uuid,
        deadline: Option<Duration>,
        cancel: &CancellationToken,
    ) -> Result<WorkspaceProjects, ClientError> {
        if workspace_id.is_nil() {
            return Err(ClientError::InvalidArgument(
                "workspace_id must not be nil".to_owned(),
            ));
        }
        let response = self
            .list_projects_response(Some(workspace_id), deadline, cancel)
            .await?;
        let access = response.access;
        if !access.is_empty() && access.len() != response.projects.len() {
            return Err(ClientError::Protocol(
                "ListProjects access does not match projects".to_owned(),
            ));
        }
        let mut access_by_project = std::collections::HashMap::with_capacity(access.len());
        for item in access {
            let project_id = parse_uuid("project_access.project_id", &item.project_id)?;
            let role = project_role_from_proto_optional(item.role, "project_access.role")?;
            if access_by_project.insert(project_id, role).is_some() {
                return Err(ClientError::Protocol(
                    "ListProjects contains duplicate project access".to_owned(),
                ));
            }
        }

        let mut projects = Vec::with_capacity(response.projects.len());
        let use_roles = !access_by_project.is_empty();
        for project in response.projects {
            let summary = project_summary_from_proto(project)?;
            if summary
                .workspace_id
                .is_some_and(|project_workspace| project_workspace != workspace_id)
            {
                // Never expose a project that the server failed to partition
                // into the requested Workspace.
                continue;
            }
            let role = if use_roles {
                access_by_project.remove(&summary.id).ok_or_else(|| {
                    ClientError::Protocol(
                        "project is missing its authoritative access row".to_owned(),
                    )
                })?
            } else {
                None
            };
            projects.push(WorkspaceProjectSummary {
                id: summary.id,
                workspace_id: summary.workspace_id,
                name: summary.name,
                time_zone: summary.time_zone,
                current_revision: summary.current_revision,
                role,
            });
        }
        if use_roles && !access_by_project.is_empty() {
            return Err(ClientError::Protocol(
                "ListProjects access references an unknown project".to_owned(),
            ));
        }
        Ok(WorkspaceProjects {
            workspace_id,
            projects,
        })
    }

    async fn list_projects_response(
        &self,
        workspace_id: Option<Uuid>,
        deadline: Option<Duration>,
        cancel: &CancellationToken,
    ) -> Result<v1::ListProjectsResponse, ClientError> {
        let token = self.required_token().await?;
        let effective_deadline = self.config.effective_deadline(deadline);
        let deadline_at = Instant::now()
            .checked_add(effective_deadline)
            .ok_or(ClientError::DeadlineExceeded)?;
        let service = self.service.clone();
        let response = retry_with_deadline(
            self.config.retry_policy(),
            deadline_at,
            cancel,
            |remaining| {
                let mut service = service.clone();
                let token = token.clone();
                let request = self.request(
                    v1::ListProjectsRequest {
                        workspace_id: workspace_id.map(|value| value.to_string()),
                    },
                    remaining,
                    &token,
                );
                async move {
                    service
                        .list_projects(request?)
                        .await
                        .map(|response| response.into_inner())
                        .map_err(ClientError::from)
                }
            },
        )
        .await
        .map_err(|error| normalize_deadline_error(error, deadline_at));

        match response {
            Ok(response) => Ok(response),
            Err(error) => {
                self.update_cache_for_error(&error, None).await;
                if matches!(error, ClientError::PermissionDenied) && workspace_id.is_some() {
                    if let Some(workspace_id) = workspace_id {
                        self.snapshots.clear_workspace(workspace_id);
                    }
                }
                Err(error)
            }
        }
    }

    /// List every Workspace the authenticated identity can access.
    pub async fn list_workspaces(
        &self,
        deadline: Option<Duration>,
        cancel: &CancellationToken,
    ) -> Result<WorkspaceList, ClientError> {
        let token = self.required_token().await?;
        let effective_deadline = self.config.effective_deadline(deadline);
        let deadline_at = Instant::now()
            .checked_add(effective_deadline)
            .ok_or(ClientError::DeadlineExceeded)?;
        let service = self.service.clone();
        let response = retry_with_deadline(
            self.config.retry_policy(),
            deadline_at,
            cancel,
            |remaining| {
                let mut service = service.clone();
                let token = token.clone();
                let request = self.request(v1::ListWorkspacesRequest {}, remaining, &token);
                async move {
                    service
                        .list_workspaces(request?)
                        .await
                        .map(|response| response.into_inner())
                        .map_err(ClientError::from)
                }
            },
        )
        .await
        .map_err(|error| normalize_deadline_error(error, deadline_at));
        let response = match response {
            Ok(response) => response,
            Err(error) => {
                self.update_cache_for_error(&error, None).await;
                return Err(error);
            }
        };
        if response.workspaces.len() != response.access.len() {
            return Err(ClientError::Protocol(
                "ListWorkspaces access does not match workspaces".to_owned(),
            ));
        }
        let mut access_by_workspace =
            std::collections::HashMap::with_capacity(response.access.len());
        for item in response.access {
            let workspace_id = parse_uuid("workspace_access.workspace_id", &item.workspace_id)?;
            let role = workspace_role_from_proto(item.role, "workspace_access.role")?;
            if access_by_workspace.insert(workspace_id, role).is_some() {
                return Err(ClientError::Protocol(
                    "ListWorkspaces contains duplicate workspace access".to_owned(),
                ));
            }
        }
        let mut workspaces = Vec::with_capacity(response.workspaces.len());
        for workspace in response.workspaces {
            let workspace = contract::workspace_from_proto(workspace).map_err(map_api_error)?;
            let role = access_by_workspace.remove(&workspace.id).ok_or_else(|| {
                ClientError::Protocol("workspace is missing its authoritative role".to_owned())
            })?;
            workspaces.push(WorkspaceSummary {
                id: workspace.id,
                name: workspace.name,
                kind: workspace.kind,
                color_hex: workspace.color_hex,
                version: workspace.version,
                role,
                created_at: workspace.created_at,
                updated_at: workspace.updated_at,
            });
        }
        if !access_by_workspace.is_empty() {
            return Err(ClientError::Protocol(
                "ListWorkspaces access references an unknown workspace".to_owned(),
            ));
        }
        workspaces.sort_by(|left, right| {
            let rank = |kind: WorkspaceKind| match kind {
                WorkspaceKind::Personal => 0_u8,
                WorkspaceKind::Team => 1_u8,
            };
            rank(left.kind)
                .cmp(&rank(right.kind))
                .then_with(|| left.name.cmp(&right.name))
                .then_with(|| left.id.cmp(&right.id))
        });
        let accessible = workspaces
            .iter()
            .map(|workspace| workspace.id)
            .collect::<Vec<_>>();
        self.snapshots.retain_workspaces(&accessible);
        Ok(WorkspaceList { workspaces })
    }

    /// Fetch one Workspace snapshot with its authoritative actor role.
    pub async fn get_workspace_snapshot(
        &self,
        workspace_id: Uuid,
        deadline: Option<Duration>,
        cancel: &CancellationToken,
    ) -> Result<WorkspaceSnapshotView, ClientError> {
        if workspace_id.is_nil() {
            return Err(ClientError::InvalidArgument(
                "workspace_id must not be nil".to_owned(),
            ));
        }
        let token = self.required_token().await?;
        let effective_deadline = self.config.effective_deadline(deadline);
        let deadline_at = Instant::now()
            .checked_add(effective_deadline)
            .ok_or(ClientError::DeadlineExceeded)?;
        let service = self.service.clone();
        let response = retry_with_deadline(
            self.config.retry_policy(),
            deadline_at,
            cancel,
            |remaining| {
                let mut service = service.clone();
                let token = token.clone();
                let request = self.request(
                    v1::GetWorkspaceSnapshotRequest {
                        workspace_id: workspace_id.to_string(),
                    },
                    remaining,
                    &token,
                );
                async move {
                    service
                        .get_workspace_snapshot(request?)
                        .await
                        .map(|response| response.into_inner())
                        .map_err(ClientError::from)
                }
            },
        )
        .await
        .map_err(|error| normalize_deadline_error(error, deadline_at));
        let response = match response {
            Ok(response) => response,
            Err(error) => {
                if matches!(error, ClientError::PermissionDenied) {
                    self.snapshots.clear_workspace(workspace_id);
                }
                self.update_cache_for_error(&error, None).await;
                return Err(error);
            }
        };
        if response.schema_version != WORKSPACE_SNAPSHOT_SCHEMA_VERSION.to_string() {
            return Err(ClientError::Protocol(format!(
                "unsupported workspace snapshot schema version {}",
                response.schema_version
            )));
        }
        let workspace = response
            .workspace
            .ok_or_else(|| ClientError::Protocol("workspace snapshot is required".to_owned()))
            .and_then(|workspace| {
                contract::workspace_from_proto(workspace).map_err(map_api_error)
            })?;
        if workspace.id != workspace_id {
            return Err(ClientError::Protocol(
                "workspace snapshot identity does not match request".to_owned(),
            ));
        }
        let actor_role = workspace_role_from_proto(response.actor_role, "actor_role")?;
        let users = response
            .users
            .into_iter()
            .map(|user| {
                Ok(WorkspaceUserSummary {
                    id: parse_uuid("workspace_snapshot.user.id", &user.id)?,
                    display_name: user.display_name,
                })
            })
            .collect::<Result<Vec<_>, ClientError>>()?;
        let members = response
            .members
            .into_iter()
            .map(|member| {
                Ok(WorkspaceMember {
                    user_id: parse_uuid("workspace_snapshot.member.user_id", &member.user_id)?,
                    role: workspace_role_from_proto(member.role, "member.role")?,
                })
            })
            .collect::<Result<Vec<_>, ClientError>>()?;
        Ok(WorkspaceSnapshotView {
            schema_version: response.schema_version,
            workspace,
            actor_role,
            users,
            members,
            generated_at: timestamp_to_datetime(
                "workspace_snapshot.generated_at",
                response.generated_at.as_ref(),
            )?,
        })
    }

    /// Search active users that are not yet members of one team Workspace.
    pub async fn search_workspace_member_candidates(
        &self,
        workspace_id: Uuid,
        query: &str,
        limit: Option<u32>,
        deadline: Option<Duration>,
        cancel: &CancellationToken,
    ) -> Result<WorkspaceMemberCandidates, ClientError> {
        if workspace_id.is_nil() {
            return Err(ClientError::InvalidArgument(
                "workspace_id must not be nil".to_owned(),
            ));
        }
        if query.chars().count() > MAX_WORKSPACE_MEMBER_SEARCH_QUERY_CHARS {
            return Err(ClientError::InvalidArgument(format!(
                "query must contain at most {MAX_WORKSPACE_MEMBER_SEARCH_QUERY_CHARS} characters"
            )));
        }
        let limit = limit.unwrap_or(DEFAULT_WORKSPACE_MEMBER_SEARCH_LIMIT);
        if !(1..=MAX_WORKSPACE_MEMBER_SEARCH_LIMIT).contains(&limit) {
            return Err(ClientError::InvalidArgument(format!(
                "limit must be between 1 and {MAX_WORKSPACE_MEMBER_SEARCH_LIMIT}"
            )));
        }
        let token = self.required_token().await?;
        let effective_deadline = self.config.effective_deadline(deadline);
        let deadline_at = Instant::now()
            .checked_add(effective_deadline)
            .ok_or(ClientError::DeadlineExceeded)?;
        let service = self.service.clone();
        let response = retry_with_deadline(
            self.config.retry_policy(),
            deadline_at,
            cancel,
            |remaining| {
                let mut service = service.clone();
                let token = token.clone();
                let request = self.request(
                    v1::SearchWorkspaceMemberCandidatesRequest {
                        workspace_id: workspace_id.to_string(),
                        query: query.to_owned(),
                        limit,
                    },
                    remaining,
                    &token,
                );
                async move {
                    service
                        .search_workspace_member_candidates(request?)
                        .await
                        .map(|response| response.into_inner())
                        .map_err(ClientError::from)
                }
            },
        )
        .await
        .map_err(|error| normalize_deadline_error(error, deadline_at));
        let response = match response {
            Ok(response) => response,
            Err(error) => {
                self.update_cache_for_error(&error, None).await;
                return Err(error);
            }
        };
        let candidates = response
            .candidates
            .into_iter()
            .map(|user| {
                Ok(WorkspaceUserSummary {
                    id: parse_uuid("candidate.id", &user.id)?,
                    display_name: user.display_name,
                })
            })
            .collect::<Result<Vec<_>, ClientError>>()?;
        Ok(WorkspaceMemberCandidates { candidates })
    }

    /// Execute one typed, idempotent Workspace command.
    pub async fn execute_workspace_command(
        &self,
        command: &WorkspaceCommandEnvelope,
        deadline: Option<Duration>,
        cancel: &CancellationToken,
    ) -> Result<WorkspaceCommandResult, ClientError> {
        let command = command.normalized()?;
        let token = self.required_token().await?;
        let wire_command = workspace_command_envelope_to_proto(&command);
        let effective_deadline = self.config.effective_deadline(deadline);
        let deadline_at = Instant::now()
            .checked_add(effective_deadline)
            .ok_or(ClientError::DeadlineExceeded)?;
        let service = self.service.clone();
        let result = retry_with_deadline(
            self.config.retry_policy(),
            deadline_at,
            cancel,
            |remaining| {
                let mut service = service.clone();
                let token = token.clone();
                let command = wire_command.clone();
                let request = self.request(
                    v1::ExecuteWorkspaceCommandRequest {
                        command: Some(command),
                    },
                    remaining,
                    &token,
                );
                async move {
                    service
                        .execute_workspace_command(request?)
                        .await
                        .map(|response| response.into_inner())
                        .map_err(ClientError::from)
                }
            },
        )
        .await
        .map_err(|error| normalize_deadline_error(error, deadline_at));
        let response = match result {
            Ok(response) => response,
            Err(error) => {
                if matches!(error, ClientError::PermissionDenied) {
                    self.snapshots.clear_workspace(command.workspace_id);
                }
                self.update_cache_for_error(&error, None).await;
                return Err(error);
            }
        };
        let result = response.result.ok_or_else(|| {
            ClientError::Protocol("workspace command result is required".to_owned())
        })?;
        let result =
            contract::workspace_command_result_from_proto(result).map_err(map_api_error)?;
        if result.command_id != command.command_id {
            return Err(ClientError::Protocol(
                "workspace command result command_id does not match request".to_owned(),
            ));
        }
        if result.workspace.id != command.workspace_id
            || result.workspace_version != result.workspace.version
        {
            return Err(ClientError::Protocol(
                "workspace command result does not match requested workspace".to_owned(),
            ));
        }
        if matches!(
            command.command,
            domain::WorkspaceCommand::UpsertWorkspaceMember { .. }
                | domain::WorkspaceCommand::RemoveWorkspaceMember { .. }
        ) {
            self.snapshots.clear_workspace(command.workspace_id);
        }
        Ok(result)
    }

    /// Create one single-use Workspace invite link and return its raw URL once.
    pub async fn create_workspace_invite_link(
        &self,
        request: &WorkspaceInviteCreateRequest,
        deadline: Option<Duration>,
        cancel: &CancellationToken,
    ) -> Result<WorkspaceInviteCreateResult, ClientError> {
        request.validate()?;
        let token = self.required_token().await?;
        let wire_request =
            contract::workspace_invite_create_request_to_proto(request).map_err(map_api_error)?;
        let effective_deadline = self.config.effective_deadline(deadline);
        let deadline_at = Instant::now()
            .checked_add(effective_deadline)
            .ok_or(ClientError::DeadlineExceeded)?;
        let service = self.service.clone();
        let response = retry_with_deadline(
            self.config.retry_policy(),
            deadline_at,
            cancel,
            |remaining| {
                let mut service = service.clone();
                let token = token.clone();
                let request = self.request(wire_request.clone(), remaining, &token);
                async move {
                    service
                        .create_workspace_invite_link(request?)
                        .await
                        .map(|response| response.into_inner())
                        .map_err(ClientError::from)
                }
            },
        )
        .await
        .map_err(|error| normalize_deadline_error(error, deadline_at));
        let response = match response {
            Ok(response) => response,
            Err(error) => {
                if matches!(error, ClientError::PermissionDenied) {
                    self.snapshots.clear_workspace(request.workspace_id);
                }
                self.update_cache_for_error(&error, None).await;
                return Err(error);
            }
        };
        let result =
            contract::workspace_invite_create_result_from_proto(response).map_err(map_api_error)?;
        if result.invite.workspace_id != request.workspace_id {
            return Err(ClientError::Protocol(
                "created invite does not match requested workspace".to_owned(),
            ));
        }
        if result.invite.role != request.role {
            return Err(ClientError::Protocol(
                "created invite role does not match request".to_owned(),
            ));
        }
        Ok(result)
    }

    /// List invite metadata for one Workspace without any raw token or URL.
    pub async fn list_workspace_invite_links(
        &self,
        workspace_id: Uuid,
        deadline: Option<Duration>,
        cancel: &CancellationToken,
    ) -> Result<Vec<WorkspaceInviteLink>, ClientError> {
        if workspace_id.is_nil() {
            return Err(ClientError::InvalidArgument(
                "workspace_id must not be nil".to_owned(),
            ));
        }
        let token = self.required_token().await?;
        let effective_deadline = self.config.effective_deadline(deadline);
        let deadline_at = Instant::now()
            .checked_add(effective_deadline)
            .ok_or(ClientError::DeadlineExceeded)?;
        let service = self.service.clone();
        let response = retry_with_deadline(
            self.config.retry_policy(),
            deadline_at,
            cancel,
            |remaining| {
                let mut service = service.clone();
                let token = token.clone();
                let request = self.request(
                    v1::ListWorkspaceInviteLinksRequest {
                        workspace_id: workspace_id.to_string(),
                    },
                    remaining,
                    &token,
                );
                async move {
                    service
                        .list_workspace_invite_links(request?)
                        .await
                        .map(|response| response.into_inner())
                        .map_err(ClientError::from)
                }
            },
        )
        .await
        .map_err(|error| normalize_deadline_error(error, deadline_at));
        let response = match response {
            Ok(response) => response,
            Err(error) => {
                if matches!(error, ClientError::PermissionDenied) {
                    self.snapshots.clear_workspace(workspace_id);
                }
                self.update_cache_for_error(&error, None).await;
                return Err(error);
            }
        };
        let mut seen = std::collections::HashSet::with_capacity(response.invites.len());
        let mut invites = Vec::with_capacity(response.invites.len());
        for invite in response.invites {
            let invite =
                contract::workspace_invite_link_from_proto(invite).map_err(map_api_error)?;
            if invite.workspace_id != workspace_id {
                return Err(ClientError::Protocol(
                    "invite list contains an invite from another workspace".to_owned(),
                ));
            }
            if !seen.insert(invite.id.clone()) {
                return Err(ClientError::Protocol(
                    "invite list contains a duplicate invite id".to_owned(),
                ));
            }
            invites.push(invite);
        }
        Ok(invites)
    }

    /// Revoke one unaccepted Workspace invite using optimistic concurrency.
    pub async fn revoke_workspace_invite_link(
        &self,
        request: &WorkspaceInviteRevokeRequest,
        deadline: Option<Duration>,
        cancel: &CancellationToken,
    ) -> Result<WorkspaceInviteRevokeResult, ClientError> {
        request.validate()?;
        let token = self.required_token().await?;
        let wire_request =
            contract::workspace_invite_revoke_request_to_proto(request).map_err(map_api_error)?;
        let effective_deadline = self.config.effective_deadline(deadline);
        let deadline_at = Instant::now()
            .checked_add(effective_deadline)
            .ok_or(ClientError::DeadlineExceeded)?;
        let service = self.service.clone();
        let response = retry_with_deadline(
            self.config.retry_policy(),
            deadline_at,
            cancel,
            |remaining| {
                let mut service = service.clone();
                let token = token.clone();
                let request = self.request(wire_request.clone(), remaining, &token);
                async move {
                    service
                        .revoke_workspace_invite_link(request?)
                        .await
                        .map(|response| response.into_inner())
                        .map_err(ClientError::from)
                }
            },
        )
        .await
        .map_err(|error| normalize_deadline_error(error, deadline_at));
        let response = match response {
            Ok(response) => response,
            Err(error) => {
                if matches!(error, ClientError::PermissionDenied) {
                    self.snapshots.clear_workspace(request.workspace_id);
                }
                self.update_cache_for_error(&error, None).await;
                return Err(error);
            }
        };
        let result =
            contract::workspace_invite_revoke_result_from_proto(response).map_err(map_api_error)?;
        if result.invite.id != request.invite_link_id
            || result.invite.workspace_id != request.workspace_id
        {
            return Err(ClientError::Protocol(
                "revoked invite does not match requested invite".to_owned(),
            ));
        }
        Ok(result)
    }

    /// Accept one Workspace invite for the authenticated app_user.
    pub async fn accept_workspace_invite_link(
        &self,
        request: &WorkspaceInviteAcceptRequest,
        deadline: Option<Duration>,
        cancel: &CancellationToken,
    ) -> Result<WorkspaceInviteAcceptResult, ClientError> {
        request.validate()?;
        let token = self.required_token().await?;
        let wire_request =
            contract::workspace_invite_accept_request_to_proto(request).map_err(map_api_error)?;
        let effective_deadline = self.config.effective_deadline(deadline);
        let deadline_at = Instant::now()
            .checked_add(effective_deadline)
            .ok_or(ClientError::DeadlineExceeded)?;
        let service = self.service.clone();
        let response = retry_with_deadline(
            self.config.retry_policy(),
            deadline_at,
            cancel,
            |remaining| {
                let mut service = service.clone();
                let token = token.clone();
                let request = self.request(wire_request.clone(), remaining, &token);
                async move {
                    service
                        .accept_workspace_invite_link(request?)
                        .await
                        .map(|response| response.into_inner())
                        .map_err(ClientError::from)
                }
            },
        )
        .await
        .map_err(|error| normalize_deadline_error(error, deadline_at));
        let response = match response {
            Ok(response) => response,
            Err(error) => {
                self.update_cache_for_error(&error, None).await;
                return Err(error);
            }
        };
        contract::workspace_invite_accept_result_from_proto(response).map_err(map_api_error)
    }

    /// Sign in with an Apple assertion and return server-authoritative credentials.
    ///
    /// Apple authorization codes are single-use, so this operation is never
    /// retried automatically. When `link_to_authenticated_user` is true the
    /// current bearer is attached; otherwise no bearer is sent.
    pub async fn sign_in_with_apple(
        &self,
        request: &crate::AppleSignInRequest,
        deadline: Option<Duration>,
        cancel: &CancellationToken,
    ) -> Result<crate::AppleSignInResult, ClientError> {
        if cancel.is_cancelled() {
            return Err(ClientError::Cancelled);
        }
        request.validate()?;
        let wire_request = request.to_proto()?;
        let effective_deadline = self.config.effective_deadline(deadline);
        let deadline_at = Instant::now()
            .checked_add(effective_deadline)
            .ok_or(ClientError::DeadlineExceeded)?;
        let mut grpc_request = if request.link_to_authenticated_user {
            let token = self.required_token().await?;
            self.request_without_timeout(wire_request, &token)?
        } else {
            Request::new(wire_request)
        };
        grpc_request.set_timeout(effective_deadline);
        let mut service = self.sync_service.clone();
        let response = tokio::select! {
            _ = cancel.cancelled() => return Err(ClientError::Cancelled),
            response = service.sign_in_with_apple(grpc_request) => {
                response.map(|response| response.into_inner()).map_err(ClientError::from)
            }
        }
        .map_err(|error| normalize_deadline_error(error, deadline_at))?;
        let result = crate::AppleSignInResult::from_proto(response)?;
        if result.account_created && result.apple_identity_linked {
            return Err(ClientError::Protocol(
                "apple sign-in cannot both create an account and link an existing account"
                    .to_owned(),
            ));
        }
        if request.link_to_authenticated_user
            && (result.account_created || !result.apple_identity_linked)
        {
            return Err(ClientError::Protocol(
                "apple identity link was not confirmed by the server".to_owned(),
            ));
        }
        Ok(result)
    }

    /// Fetch a fresh snapshot and update the normalized cache.
    pub async fn get_snapshot(
        &self,
        project_id: Uuid,
        deadline: Option<Duration>,
        cancel: &CancellationToken,
    ) -> Result<ProjectSnapshot, ClientError> {
        let (snapshot, _) = self
            .fetch_and_cache_snapshot(project_id, deadline, cancel)
            .await?;
        Ok((*snapshot).clone())
    }

    /// Fetch a fresh snapshot and return its canonical cached JSON bytes.
    pub async fn get_snapshot_json(
        &self,
        project_id: Uuid,
        deadline: Option<Duration>,
        cancel: &CancellationToken,
    ) -> Result<Arc<[u8]>, ClientError> {
        let (_, json) = self
            .fetch_and_cache_snapshot(project_id, deadline, cancel)
            .await?;
        Ok(json)
    }

    async fn fetch_and_cache_snapshot(
        &self,
        project_id: Uuid,
        deadline: Option<Duration>,
        cancel: &CancellationToken,
    ) -> Result<(Arc<ProjectSnapshot>, Arc<[u8]>), ClientError> {
        if project_id.is_nil() {
            return Err(ClientError::InvalidArgument(
                "project_id must not be nil".to_owned(),
            ));
        }
        let token = self.required_token().await?;
        let effective_deadline = self.config.effective_deadline(deadline);
        let deadline_at = Instant::now()
            .checked_add(effective_deadline)
            .ok_or(ClientError::DeadlineExceeded)?;
        let service = self.service.clone();
        let response = retry_with_deadline(
            self.config.retry_policy(),
            deadline_at,
            cancel,
            |remaining| {
                let mut service = service.clone();
                let token = token.clone();
                let request = self.request(
                    v1::GetProjectSnapshotRequest {
                        project_id: project_id.to_string(),
                    },
                    remaining,
                    &token,
                );
                async move {
                    service
                        .get_project_snapshot(request?)
                        .await
                        .map(|response| response.into_inner())
                        .map_err(ClientError::from)
                }
            },
        )
        .await
        .map_err(|error| normalize_deadline_error(error, deadline_at));

        let response = match response {
            Ok(response) => response,
            Err(error) => {
                self.update_cache_for_error(&error, Some(project_id)).await;
                return Err(error);
            }
        };
        let snapshot = project_snapshot_from_proto(response)?;
        if snapshot.project.id != project_id {
            return Err(ClientError::Protocol(
                "snapshot project_id does not match request".to_owned(),
            ));
        }
        let json = serde_json::to_vec(&snapshot)
            .map(Arc::from)
            .map_err(|_| ClientError::Internal("failed to encode project snapshot".to_owned()))?;
        let snapshot = Arc::new(snapshot);
        if !self
            .snapshots
            .put_encoded(Arc::clone(&snapshot), Arc::clone(&json))
        {
            return Err(ClientError::ResponseTooLarge {
                field: "snapshot",
                actual: estimated_retained_bytes(json.len()),
                limit: 128 * 1024 * 1024,
            });
        }
        Ok((snapshot, json))
    }

    /// Fetch a compact project overview without downloading task payloads.
    pub async fn get_project_overview(
        &self,
        project_id: Uuid,
        deadline: Option<Duration>,
        cancel: &CancellationToken,
    ) -> Result<ProjectOverviewProjection, ClientError> {
        if project_id.is_nil() {
            return Err(ClientError::InvalidArgument(
                "project_id must not be nil".to_owned(),
            ));
        }
        let token = self.required_token().await?;
        let effective_deadline = self.config.effective_deadline(deadline);
        let deadline_at = Instant::now()
            .checked_add(effective_deadline)
            .ok_or(ClientError::DeadlineExceeded)?;
        let service = self.service.clone();
        let response = retry_with_deadline(
            self.config.retry_policy(),
            deadline_at,
            cancel,
            |remaining| {
                let mut service = service.clone();
                let token = token.clone();
                let request = self.request(
                    v1::GetProjectOverviewRequest {
                        project_id: project_id.to_string(),
                    },
                    remaining,
                    &token,
                );
                async move {
                    service
                        .get_project_overview(request?)
                        .await
                        .map(|response| response.into_inner())
                        .map_err(ClientError::from)
                }
            },
        )
        .await
        .map_err(|error| normalize_deadline_error(error, deadline_at));

        let response = match response {
            Ok(response) => response,
            Err(error) => {
                self.update_cache_for_error(&error, Some(project_id)).await;
                return Err(error);
            }
        };
        let overview = project_overview_from_proto(response)?;
        if overview.project.id != project_id {
            return Err(ClientError::Protocol(
                "overview project_id does not match request".to_owned(),
            ));
        }
        Ok(overview)
    }

    /// Fetch one compact task summary without downloading the project snapshot.
    pub async fn get_task(
        &self,
        project_id: Uuid,
        task_id: Uuid,
        deadline: Option<Duration>,
        cancel: &CancellationToken,
    ) -> Result<TaskSummaryProjection, ClientError> {
        if project_id.is_nil() {
            return Err(ClientError::InvalidArgument(
                "project_id must not be nil".to_owned(),
            ));
        }
        if task_id.is_nil() {
            return Err(ClientError::InvalidArgument(
                "task_id must not be nil".to_owned(),
            ));
        }
        let token = self.required_token().await?;
        let effective_deadline = self.config.effective_deadline(deadline);
        let deadline_at = Instant::now()
            .checked_add(effective_deadline)
            .ok_or(ClientError::DeadlineExceeded)?;
        let service = self.service.clone();
        let response = retry_with_deadline(
            self.config.retry_policy(),
            deadline_at,
            cancel,
            |remaining| {
                let mut service = service.clone();
                let token = token.clone();
                let request = self.request(
                    v1::GetTaskRequest {
                        project_id: project_id.to_string(),
                        task_id: task_id.to_string(),
                    },
                    remaining,
                    &token,
                );
                async move {
                    service
                        .get_task(request?)
                        .await
                        .map(|response| response.into_inner())
                        .map_err(ClientError::from)
                }
            },
        )
        .await
        .map_err(|error| normalize_deadline_error(error, deadline_at));

        let response = match response {
            Ok(response) => response,
            Err(error) => {
                self.update_cache_for_error(&error, Some(project_id)).await;
                return Err(error);
            }
        };
        let (revision, task) = task_summary_from_proto(response)?;
        if revision == 0 {
            return Err(ClientError::Protocol(
                "task response revision must be nonzero".to_owned(),
            ));
        }
        if task.id != task_id {
            return Err(ClientError::Protocol(
                "task response task_id does not match request".to_owned(),
            ));
        }
        Ok(task)
    }

    /// Fetch one bounded task history without downloading the project snapshot.
    pub async fn get_task_history(
        &self,
        project_id: Uuid,
        task_id: Uuid,
        deadline: Option<Duration>,
        cancel: &CancellationToken,
    ) -> Result<TaskHistoryProjection, ClientError> {
        if project_id.is_nil() {
            return Err(ClientError::InvalidArgument(
                "project_id must not be nil".to_owned(),
            ));
        }
        if task_id.is_nil() {
            return Err(ClientError::InvalidArgument(
                "task_id must not be nil".to_owned(),
            ));
        }
        let token = self.required_token().await?;
        let effective_deadline = self.config.effective_deadline(deadline);
        let deadline_at = Instant::now()
            .checked_add(effective_deadline)
            .ok_or(ClientError::DeadlineExceeded)?;
        let service = self.service.clone();
        let response = retry_with_deadline(
            self.config.retry_policy(),
            deadline_at,
            cancel,
            |remaining| {
                let mut service = service.clone();
                let token = token.clone();
                let request = self.request(
                    v1::GetTaskHistoryRequest {
                        project_id: project_id.to_string(),
                        task_id: task_id.to_string(),
                    },
                    remaining,
                    &token,
                );
                async move {
                    service
                        .get_task_history(request?)
                        .await
                        .map(|response| response.into_inner())
                        .map_err(ClientError::from)
                }
            },
        )
        .await
        .map_err(|error| normalize_deadline_error(error, deadline_at));

        let response = match response {
            Ok(response) => response,
            Err(error) => {
                self.update_cache_for_error(&error, Some(project_id)).await;
                return Err(error);
            }
        };
        let history = task_history_from_proto(response)?;
        if history.project_id != project_id || history.task_id != task_id {
            return Err(ClientError::Protocol(
                "task history identity does not match request".to_owned(),
            ));
        }
        Ok(history)
    }

    /// Execute one typed, idempotent command.
    pub async fn execute_command(
        &self,
        command: &CommandEnvelope,
        deadline: Option<Duration>,
        cancel: &CancellationToken,
    ) -> Result<CommandOutcome, ClientError> {
        command.validate()?;
        let token = self.required_token().await?;
        let wire_command = command_envelope_to_proto(command)?;
        let effective_deadline = self.config.effective_deadline(deadline);
        let deadline_at = Instant::now()
            .checked_add(effective_deadline)
            .ok_or(ClientError::DeadlineExceeded)?;
        let service = self.service.clone();
        let result = retry_with_deadline(
            self.config.retry_policy(),
            deadline_at,
            cancel,
            |remaining| {
                let mut service = service.clone();
                let token = token.clone();
                let command = wire_command.clone();
                let request = self.request(
                    v1::ExecuteCommandRequest {
                        command: Some(command),
                    },
                    remaining,
                    &token,
                );
                async move {
                    service
                        .execute_command(request?)
                        .await
                        .map(|response| response.into_inner())
                        .map_err(ClientError::from)
                }
            },
        )
        .await
        .map_err(|error| normalize_deadline_error(error, deadline_at));

        let response = match result {
            Ok(response) => response,
            Err(error) => {
                self.update_cache_for_error(&error, Some(command.project_id))
                    .await;
                return Err(error);
            }
        };
        let outcome = command_outcome_from_proto(response)?;
        match self.snapshots.apply_event(&outcome.event) {
            EventApplyResult::Gap { .. } | EventApplyResult::Invalid => {
                self.snapshots.clear_project(command.project_id);
            }
            EventApplyResult::Applied { .. }
            | EventApplyResult::AlreadyApplied
            | EventApplyResult::NotCached
            | EventApplyResult::BudgetExceeded => {}
        }
        Ok(outcome)
    }

    /// Fetch one R3 plan-depth snapshot and the caller role.
    pub async fn get_plan_depth_snapshot(
        &self,
        project_id: Uuid,
        deadline: Option<Duration>,
        cancel: &CancellationToken,
    ) -> Result<PlanDepthSession, ClientError> {
        if project_id.is_nil() {
            return Err(ClientError::InvalidArgument(
                "project_id must not be nil".to_owned(),
            ));
        }
        let token = self.required_token().await?;
        let effective_deadline = self.config.effective_deadline(deadline);
        let deadline_at = Instant::now()
            .checked_add(effective_deadline)
            .ok_or(ClientError::DeadlineExceeded)?;
        let service = self.service.clone();
        let response = retry_with_deadline(
            self.config.retry_policy(),
            deadline_at,
            cancel,
            |remaining| {
                let mut service = service.clone();
                let token = token.clone();
                let request = self.request(
                    v1::GetPlanDepthSnapshotRequest {
                        project_id: project_id.to_string(),
                    },
                    remaining,
                    &token,
                );
                async move {
                    service
                        .get_plan_depth_snapshot(request?)
                        .await
                        .map(|response| response.into_inner())
                        .map_err(ClientError::from)
                }
            },
        )
        .await
        .map_err(|error| normalize_deadline_error(error, deadline_at));
        let response = match response {
            Ok(response) => response,
            Err(error) => {
                self.update_cache_for_error(&error, Some(project_id)).await;
                return Err(error);
            }
        };
        let snapshot = plan_depth_snapshot_from_proto(response.snapshot.ok_or_else(|| {
            ClientError::Protocol("plan depth response has no snapshot".to_owned())
        })?)
        .map_err(|error| ClientError::Protocol(error.to_string()))?;
        if snapshot.project.id != project_id.to_string() {
            return Err(ClientError::Protocol(
                "plan depth snapshot project does not match request".to_owned(),
            ));
        }
        let actor_role = plan_actor_role_from_proto(response.actor_role)
            .map_err(|error| ClientError::Protocol(error.to_string()))?;
        Ok(PlanDepthSession {
            snapshot,
            actor_role,
        })
    }

    /// Execute one typed R3 plan-depth command.
    pub async fn execute_plan_depth_command(
        &self,
        command: &PlanDepthCommandInput,
        deadline: Option<Duration>,
        cancel: &CancellationToken,
    ) -> Result<PlanDepthSession, ClientError> {
        if command.request_id.is_nil() || command.project_id.is_nil() {
            return Err(ClientError::InvalidArgument(
                "R3 command identifiers must not be nil".to_owned(),
            ));
        }
        let token = self.required_token().await?;
        let wire_command = plan_depth_command_to_proto(command)
            .map_err(|error| ClientError::InvalidArgument(error.to_string()))?;
        let effective_deadline = self.config.effective_deadline(deadline);
        let deadline_at = Instant::now()
            .checked_add(effective_deadline)
            .ok_or(ClientError::DeadlineExceeded)?;
        let service = self.service.clone();
        let response = retry_with_deadline(
            self.config.retry_policy(),
            deadline_at,
            cancel,
            |remaining| {
                let mut service = service.clone();
                let token = token.clone();
                let command = wire_command.clone();
                let request = self.request(command, remaining, &token);
                async move {
                    service
                        .execute_plan_depth_command(request?)
                        .await
                        .map(|response| response.into_inner())
                        .map_err(ClientError::from)
                }
            },
        )
        .await
        .map_err(|error| normalize_deadline_error(error, deadline_at));
        let response = match response {
            Ok(response) => response,
            Err(error) => {
                self.update_cache_for_error(&error, Some(command.project_id))
                    .await;
                return Err(error);
            }
        };
        let snapshot = plan_depth_snapshot_from_proto(response.snapshot.ok_or_else(|| {
            ClientError::Protocol("plan depth command response has no snapshot".to_owned())
        })?)
        .map_err(|error| ClientError::Protocol(error.to_string()))?;
        if snapshot.project.id != command.project_id.to_string() {
            return Err(ClientError::Protocol(
                "plan depth command snapshot project does not match request".to_owned(),
            ));
        }
        let actor_role = plan_actor_role_from_proto(response.actor_role)
            .map_err(|error| ClientError::Protocol(error.to_string()))?;
        Ok(PlanDepthSession {
            snapshot,
            actor_role,
        })
    }

    /// Build one revision-pinned R3 work report.
    pub async fn get_plan_depth_report(
        &self,
        project_id: Uuid,
        range: &kshift_core::ReportRange,
        today: NaiveDate,
        deadline: Option<Duration>,
        cancel: &CancellationToken,
    ) -> Result<WorkReport, ClientError> {
        if project_id.is_nil() {
            return Err(ClientError::InvalidArgument(
                "project_id must not be nil".to_owned(),
            ));
        }
        let token = self.required_token().await?;
        let effective_deadline = self.config.effective_deadline(deadline);
        let deadline_at = Instant::now()
            .checked_add(effective_deadline)
            .ok_or(ClientError::DeadlineExceeded)?;
        let service = self.service.clone();
        let response = retry_with_deadline(
            self.config.retry_policy(),
            deadline_at,
            cancel,
            |remaining| {
                let mut service = service.clone();
                let token = token.clone();
                let request = self.request(
                    v1::GetPlanDepthReportRequest {
                        project_id: project_id.to_string(),
                        starts_on: range.starts_on.to_string(),
                        ends_on: range.ends_on.to_string(),
                        today: today.to_string(),
                    },
                    remaining,
                    &token,
                );
                async move {
                    service
                        .get_plan_depth_report(request?)
                        .await
                        .map(|response| response.into_inner())
                        .map_err(ClientError::from)
                }
            },
        )
        .await
        .map_err(|error| normalize_deadline_error(error, deadline_at));
        let response = match response {
            Ok(response) => response,
            Err(error) => {
                self.update_cache_for_error(&error, Some(project_id)).await;
                return Err(error);
            }
        };
        plan_report_from_proto(response.report.ok_or_else(|| {
            ClientError::Protocol("plan depth report response has no report".to_owned())
        })?)
        .map_err(|error| ClientError::Protocol(error.to_string()))
    }

    /// Keep a project snapshot synchronized until cancellation.
    pub async fn watch_project(
        &self,
        project_id: Uuid,
        initial_revision: Option<u64>,
        cancel: CancellationToken,
        tx: mpsc::Sender<ClientEvent>,
    ) -> WatchExit {
        if project_id.is_nil() {
            return WatchExit::Terminal(ClientError::InvalidArgument(
                "project_id must not be nil".to_owned(),
            ));
        }

        let mut revision = initial_revision;
        let mut reconnect_attempt = 0_u32;
        loop {
            if cancel.is_cancelled() {
                return WatchExit::Cancelled;
            }
            if revision.is_none() {
                match self.get_snapshot(project_id, None, &cancel).await {
                    Ok(snapshot) => {
                        revision = Some(snapshot.project.current_revision);
                        if tx.send(ClientEvent::Snapshot(snapshot)).await.is_err() {
                            return WatchExit::ReceiverClosed;
                        }
                        reconnect_attempt = 0;
                    }
                    Err(ClientError::Cancelled) => return WatchExit::Cancelled,
                    Err(error) if error.retryable() => {
                        reconnect_attempt = reconnect_attempt.saturating_add(1);
                        let delay = watch_delay(reconnect_attempt);
                        if send_reconnecting(&tx, reconnect_attempt, delay)
                            .await
                            .is_err()
                        {
                            return WatchExit::ReceiverClosed;
                        }
                        if !sleep_or_cancel(delay, &cancel).await {
                            return WatchExit::Cancelled;
                        }
                        continue;
                    }
                    Err(error) => {
                        let _ = tx.send(ClientEvent::Error(error.view())).await;
                        return WatchExit::Terminal(error);
                    }
                }
            }

            let since_revision = revision.unwrap_or(0);
            match self
                .watch_stream_once(project_id, since_revision, &cancel, &tx)
                .await
            {
                Ok(next_revision) => {
                    revision = Some(next_revision);
                    reconnect_attempt = 0;
                    let delay = watch_delay(1);
                    if send_reconnecting(&tx, 1, delay).await.is_err() {
                        return WatchExit::ReceiverClosed;
                    }
                    if !sleep_or_cancel(delay, &cancel).await {
                        return WatchExit::Cancelled;
                    }
                }
                Err(WatchFlowError::ReceiverClosed) => return WatchExit::ReceiverClosed,
                Err(WatchFlowError::Client(ClientError::Cancelled)) => {
                    return WatchExit::Cancelled;
                }
                Err(WatchFlowError::Client(ClientError::ResetRequired {
                    current_revision,
                    minimum_retained_revision,
                    reason,
                })) => {
                    self.snapshots.clear_project(project_id);
                    let notice = ResetNotice {
                        project_id,
                        current_revision,
                        minimum_retained_revision,
                        reason: reset_reason_name(reason).to_owned(),
                    };
                    if tx.send(ClientEvent::ResetRequired(notice)).await.is_err() {
                        return WatchExit::ReceiverClosed;
                    }
                    revision = None;
                    reconnect_attempt = 0;
                }
                Err(WatchFlowError::Client(error)) if error.retryable() => {
                    reconnect_attempt = reconnect_attempt.saturating_add(1);
                    let delay = watch_delay(reconnect_attempt);
                    if send_reconnecting(&tx, reconnect_attempt, delay)
                        .await
                        .is_err()
                    {
                        return WatchExit::ReceiverClosed;
                    }
                    if !sleep_or_cancel(delay, &cancel).await {
                        return WatchExit::Cancelled;
                    }
                }
                Err(WatchFlowError::Client(error)) => {
                    let _ = tx.send(ClientEvent::Error(error.view())).await;
                    return WatchExit::Terminal(error);
                }
            }
        }
    }

    async fn watch_stream_once(
        &self,
        project_id: Uuid,
        since_revision: u64,
        cancel: &CancellationToken,
        tx: &mpsc::Sender<ClientEvent>,
    ) -> Result<u64, WatchFlowError> {
        let token = self
            .required_token()
            .await
            .map_err(WatchFlowError::Client)?;
        let request = self
            .request_without_timeout(
                v1::WatchProjectChangesRequest {
                    project_id: project_id.to_string(),
                    since_revision,
                },
                &token,
            )
            .map_err(WatchFlowError::Client)?;
        let mut service = self.service.clone();
        let response = tokio::select! {
            _ = cancel.cancelled() => return Err(WatchFlowError::Client(ClientError::Cancelled)),
            response = tokio::time::timeout(WATCH_HEARTBEAT_TIMEOUT, service.watch_project_changes(request)) => {
                match response {
                    Ok(Ok(response)) => response,
                    Ok(Err(status)) => return Err(WatchFlowError::Client(watch_status(status))),
                    Err(_) => return Err(WatchFlowError::Client(ClientError::Unavailable("watch open timeout".to_owned()))),
                }
            }
        };
        let mut stream = response.into_inner();
        let mut current_revision = since_revision;
        loop {
            let message = tokio::select! {
                _ = cancel.cancelled() => return Err(WatchFlowError::Client(ClientError::Cancelled)),
                result = tokio::time::timeout(WATCH_HEARTBEAT_TIMEOUT, stream.message()) => {
                    match result {
                        Ok(Ok(Some(message))) => message,
                        Ok(Ok(None)) => return Err(WatchFlowError::Client(ClientError::Unavailable("watch stream closed".to_owned()))),
                        Ok(Err(status)) => return Err(WatchFlowError::Client(watch_status(status))),
                        Err(_) => return Err(WatchFlowError::Client(ClientError::Unavailable("watch heartbeat timeout".to_owned()))),
                    }
                }
            };
            let payload = message.payload.ok_or_else(|| {
                WatchFlowError::Client(ClientError::Protocol(
                    "watch response has no payload".to_owned(),
                ))
            })?;
            match payload {
                v1::watch_project_changes_response::Payload::Event(change) => {
                    let event = change_event_from_proto(change, project_id)
                        .map_err(WatchFlowError::Client)?;
                    if event.project_id != project_id {
                        return Err(WatchFlowError::Client(ClientError::Protocol(
                            "watch event project_id does not match request".to_owned(),
                        )));
                    }
                    if event.revision <= current_revision {
                        continue;
                    }
                    if event.revision != current_revision.saturating_add(1) {
                        self.snapshots.clear_project(project_id);
                        return Err(WatchFlowError::Client(ClientError::ResetRequired {
                            current_revision,
                            minimum_retained_revision: 0,
                            reason: ResetReason::RetentionGap,
                        }));
                    }
                    match self.snapshots.apply_event(&event) {
                        EventApplyResult::Applied { revision } => {
                            current_revision = revision;
                            tx.send(ClientEvent::Change(event))
                                .await
                                .map_err(|_| WatchFlowError::ReceiverClosed)?;
                        }
                        EventApplyResult::AlreadyApplied => {}
                        EventApplyResult::Gap { .. }
                        | EventApplyResult::NotCached
                        | EventApplyResult::Invalid
                        | EventApplyResult::BudgetExceeded => {
                            return Err(WatchFlowError::Client(ClientError::ResetRequired {
                                current_revision,
                                minimum_retained_revision: 0,
                                reason: ResetReason::RetentionGap,
                            }));
                        }
                    }
                }
                v1::watch_project_changes_response::Payload::Heartbeat(heartbeat) => {
                    if heartbeat.project_revision > current_revision {
                        self.snapshots.clear_project(project_id);
                        return Err(WatchFlowError::Client(ClientError::ResetRequired {
                            current_revision,
                            minimum_retained_revision: 0,
                            reason: ResetReason::AheadOfServer,
                        }));
                    }
                }
                v1::watch_project_changes_response::Payload::ResetRequired(reset) => {
                    self.snapshots.clear_project(project_id);
                    return Err(WatchFlowError::Client(ClientError::ResetRequired {
                        current_revision: reset.current_revision,
                        minimum_retained_revision: reset.minimum_retained_revision,
                        reason: reset_reason_from_text(&reset.reason),
                    }));
                }
            }
        }
    }

    pub(crate) fn request<T>(
        &self,
        message: T,
        deadline: Duration,
        token: &AuthToken,
    ) -> Result<Request<T>, ClientError> {
        let mut request = self.request_without_timeout(message, token)?;
        request.set_timeout(deadline);
        Ok(request)
    }

    fn request_without_timeout<T>(
        &self,
        message: T,
        token: &AuthToken,
    ) -> Result<Request<T>, ClientError> {
        let mut request = Request::new(message);
        request
            .metadata_mut()
            .insert("authorization", token.authorization_value()?);
        Ok(request)
    }

    pub(crate) async fn required_token(&self) -> Result<AuthToken, ClientError> {
        self.token
            .read()
            .await
            .clone()
            .ok_or(ClientError::AuthenticationRequired)
    }

    async fn update_cache_for_error(&self, error: &ClientError, project_id: Option<Uuid>) {
        match error {
            ClientError::Unauthenticated => {
                *self.token.write().await = None;
                self.clear_caches();
            }
            ClientError::PermissionDenied => {
                if let Some(project_id) = project_id {
                    self.snapshots.clear_project(project_id);
                }
            }
            _ => {}
        }
    }
}

enum WatchFlowError {
    Client(ClientError),
    ReceiverClosed,
}

async fn send_reconnecting(
    tx: &mpsc::Sender<ClientEvent>,
    attempt: u32,
    delay: Duration,
) -> Result<(), ()> {
    tx.send(ClientEvent::Reconnecting(ReconnectNotice {
        attempt,
        retry_in_ms: u64::try_from(delay.as_millis()).unwrap_or(u64::MAX),
    }))
    .await
    .map_err(|_| ())
}

async fn sleep_or_cancel(delay: Duration, cancel: &CancellationToken) -> bool {
    tokio::select! {
        _ = cancel.cancelled() => false,
        _ = tokio::time::sleep(delay) => true,
    }
}

fn normalize_deadline_error(error: ClientError, deadline_at: Instant) -> ClientError {
    if matches!(error, ClientError::Cancelled) && Instant::now() >= deadline_at {
        ClientError::DeadlineExceeded
    } else {
        error
    }
}

fn watch_delay(attempt: u32) -> Duration {
    let policy = crate::RetryPolicy {
        max_attempts: 10,
        initial_delay: Duration::from_millis(500),
        max_delay: Duration::from_secs(30),
    };
    jittered_retry_delay(policy, attempt.min(WATCH_MAX_BACKOFF_EXPONENT))
}

fn workspace_command_envelope_to_proto(
    value: &WorkspaceCommandEnvelope,
) -> v1::WorkspaceCommandEnvelope {
    let command = match &value.command {
        domain::WorkspaceCommand::CreateWorkspace { name, color_hex } => {
            v1::workspace_command_envelope::Command::CreateWorkspace(v1::CreateWorkspaceCommand {
                name: name.clone(),
                color_hex: color_hex.clone(),
            })
        }
        domain::WorkspaceCommand::UpdateWorkspace { name, color_hex } => {
            v1::workspace_command_envelope::Command::UpdateWorkspace(v1::UpdateWorkspaceCommand {
                name: name.clone(),
                color_hex: color_hex.clone(),
            })
        }
        domain::WorkspaceCommand::UpsertWorkspaceMember { user_id, role } => {
            v1::workspace_command_envelope::Command::UpsertWorkspaceMember(
                v1::UpsertWorkspaceMemberCommand {
                    user_id: user_id.to_string(),
                    role: contract::workspace_role_to_proto(*role) as i32,
                },
            )
        }
        domain::WorkspaceCommand::RemoveWorkspaceMember { user_id } => {
            v1::workspace_command_envelope::Command::RemoveWorkspaceMember(
                v1::RemoveWorkspaceMemberCommand {
                    user_id: user_id.to_string(),
                },
            )
        }
    };
    v1::WorkspaceCommandEnvelope {
        client_id: value.client_id.to_string(),
        command_id: value.command_id.to_string(),
        workspace_id: value.workspace_id.to_string(),
        expected_workspace_version: value.expected_workspace_version,
        command: Some(command),
    }
}

fn workspace_role_from_proto(value: i32, field: &str) -> Result<WorkspaceRole, ClientError> {
    match v1::WorkspaceRole::try_from(value) {
        Ok(v1::WorkspaceRole::Owner) => Ok(WorkspaceRole::Owner),
        Ok(v1::WorkspaceRole::Admin) => Ok(WorkspaceRole::Admin),
        Ok(v1::WorkspaceRole::Member) => Ok(WorkspaceRole::Member),
        Ok(v1::WorkspaceRole::Guest) => Ok(WorkspaceRole::Guest),
        Ok(v1::WorkspaceRole::Unspecified) => Err(ClientError::Protocol(format!(
            "{field} must not be unspecified"
        ))),
        Err(_) => Err(ClientError::Protocol(format!("{field} is invalid"))),
    }
}

fn project_role_from_proto_optional(
    value: i32,
    field: &str,
) -> Result<Option<ProjectRole>, ClientError> {
    match v1::ProjectRole::try_from(value) {
        Ok(v1::ProjectRole::Unspecified) => Ok(None),
        Ok(v1::ProjectRole::Viewer) => Ok(Some(ProjectRole::Viewer)),
        Ok(v1::ProjectRole::Editor) => Ok(Some(ProjectRole::Editor)),
        Ok(v1::ProjectRole::Admin) => Ok(Some(ProjectRole::Admin)),
        Err(_) => Err(ClientError::Protocol(format!("{field} is invalid"))),
    }
}

fn project_summary_from_proto(value: v1::Project) -> Result<ProjectSummary, ClientError> {
    let project = project_from_proto(value)?;
    Ok(ProjectSummary {
        id: project.id,
        workspace_id: project.workspace_id,
        name: project.name,
        time_zone: project.time_zone,
        current_revision: project.current_revision,
    })
}

fn project_snapshot_from_proto(
    value: v1::GetProjectSnapshotResponse,
) -> Result<ProjectSnapshot, ClientError> {
    let schema_version = value
        .schema_version
        .parse::<u32>()
        .map_err(|_| ClientError::Protocol("snapshot schema version is invalid".to_owned()))?;
    if schema_version != domain::SCHEMA_VERSION {
        return Err(ClientError::Protocol(format!(
            "unsupported snapshot schema version {schema_version}"
        )));
    }
    let project = value
        .project
        .ok_or_else(|| ClientError::Protocol("snapshot.project is required".to_owned()))?;
    let project = project_from_proto(project)?;
    if project.current_revision != value.revision {
        return Err(ClientError::Protocol(
            "snapshot revision does not match project.revision".to_owned(),
        ));
    }
    let user_names = value
        .users
        .into_iter()
        .map(|user| parse_uuid("user.id", &user.id).map(|id| (id, user.display_name)))
        .collect::<Result<std::collections::HashMap<_, _>, _>>()?;
    let members = value
        .members
        .into_iter()
        .map(|member| {
            let user_id = parse_uuid("member.user_id", &member.user_id)?;
            Ok(ProjectMember {
                user_id,
                display_name: user_names.get(&user_id).cloned().unwrap_or_default(),
                role: project_role_from_proto(member.role)?,
            })
        })
        .collect::<Result<Vec<_>, ClientError>>()?;
    let tasks = value
        .tasks
        .into_iter()
        .map(task_from_proto)
        .collect::<Result<Vec<_>, _>>()?;
    let audit = value
        .audit
        .into_iter()
        .map(project_audit_entry_from_proto)
        .collect::<Result<Vec<_>, _>>()?;
    Ok(ProjectSnapshot {
        project,
        members,
        tasks,
        audit,
        generated_at: timestamp_to_datetime("generated_at", value.generated_at.as_ref())?,
    })
}

fn project_overview_from_proto(
    value: v1::GetProjectOverviewResponse,
) -> Result<ProjectOverviewProjection, ClientError> {
    let project = value
        .project
        .ok_or_else(|| ClientError::Protocol("overview.project is required".to_owned()))?;
    let project = project_from_proto(project)?;
    if project.current_revision != value.revision {
        return Err(ClientError::Protocol(
            "overview revision does not match project.revision".to_owned(),
        ));
    }
    Ok(ProjectOverviewProjection {
        project,
        revision: value.revision,
        generated_at: timestamp_to_datetime("generated_at", value.generated_at.as_ref())?,
        member_count: usize::try_from(value.member_count)
            .map_err(|_| ClientError::Protocol("overview.member_count exceeds usize".to_owned()))?,
        task_count: usize::try_from(value.task_count)
            .map_err(|_| ClientError::Protocol("overview.task_count exceeds usize".to_owned()))?,
        status_counts: count_map_from_proto(value.status_counts, "status_counts")?,
        priority_counts: count_map_from_proto(value.priority_counts, "priority_counts")?,
    })
}

fn task_summary_from_proto(
    value: v1::GetTaskResponse,
) -> Result<(u64, TaskSummaryProjection), ClientError> {
    let schema_version = value
        .schema_version
        .parse::<u32>()
        .map_err(|_| ClientError::Protocol("task schema version is invalid".to_owned()))?;
    if schema_version != domain::SCHEMA_VERSION {
        return Err(ClientError::Protocol(format!(
            "unsupported task schema version {schema_version}"
        )));
    }
    let task = value
        .task
        .ok_or_else(|| ClientError::Protocol("task is required".to_owned()))?;
    if task.version == 0 {
        return Err(ClientError::Protocol(
            "task.version must be nonzero".to_owned(),
        ));
    }
    Ok((
        value.revision,
        TaskSummaryProjection {
            id: parse_uuid("task.id", &task.id)?,
            title: task.title,
            status: task_status_from_proto(task.status)?,
            priority: task_priority_from_proto(task.priority)?,
            assignee_ids: parse_uuid_list(&task.assignee_ids, "task.assignee_ids")?,
            planned_on: parse_required_date(&task.planned_on, "task.planned_on")?,
            starts_on: parse_optional_date(task.starts_on.as_deref(), "task.starts_on")?,
            due_on: parse_optional_date(task.due_on.as_deref(), "task.due_on")?,
            parent_task_id: parse_optional_uuid(
                task.parent_task_id.as_deref(),
                "task.parent_task_id",
            )?,
            dependency_task_ids: parse_uuid_list(
                &task.dependency_task_ids,
                "task.dependency_task_ids",
            )?,
            version: task.version,
            time_block: task
                .time_block
                .as_ref()
                .map(time_block_from_proto)
                .transpose()?,
            reminder_minutes_before: task
                .reminder_minutes_before
                .map(reminder_minutes_from_proto)
                .transpose()?,
            repeat_rule: task
                .repeat_rule
                .as_deref()
                .map(|value| repeat_rule_from_proto("task.repeat_rule", value))
                .transpose()?,
            travel_minutes_before: task
                .travel_minutes_before
                .map(travel_minutes_from_proto)
                .transpose()?,
        },
    ))
}

fn task_history_from_proto(
    value: v1::GetTaskHistoryResponse,
) -> Result<TaskHistoryProjection, ClientError> {
    let schema_version = value
        .schema_version
        .parse::<u32>()
        .map_err(|_| ClientError::Protocol("task history schema version is invalid".to_owned()))?;
    if schema_version != domain::SCHEMA_VERSION {
        return Err(ClientError::Protocol(format!(
            "unsupported task history schema version {schema_version}"
        )));
    }
    if value.revision == 0 {
        return Err(ClientError::Protocol(
            "task history revision must be nonzero".to_owned(),
        ));
    }
    Ok(TaskHistoryProjection {
        project_id: parse_uuid("task_history.project_id", &value.project_id)?,
        revision: value.revision,
        task_id: parse_uuid("task_history.task_id", &value.task_id)?,
        entries: value
            .entries
            .into_iter()
            .map(project_audit_entry_from_proto)
            .collect::<Result<Vec<_>, _>>()?,
    })
}

fn count_map_from_proto(
    values: std::collections::HashMap<String, u64>,
    field: &str,
) -> Result<std::collections::BTreeMap<String, usize>, ClientError> {
    values
        .into_iter()
        .map(|(name, count)| {
            usize::try_from(count)
                .map(|count| (name, count))
                .map_err(|_| ClientError::Protocol(format!("overview.{field} exceeds usize")))
        })
        .collect()
}

fn project_audit_entry_from_proto(
    value: v1::ProjectAuditEntry,
) -> Result<ProjectAuditEntry, ClientError> {
    Ok(ProjectAuditEntry {
        id: parse_uuid("audit.id", &value.id)?,
        revision: value.revision,
        action: value.action,
        summary: value.summary,
        task_id: value
            .task_id
            .as_deref()
            .map(|task_id| parse_uuid("audit.task_id", task_id))
            .transpose()?,
        actor_id: parse_uuid("audit.actor_id", &value.actor_id)?,
        occurred_at: timestamp_to_datetime("audit.occurred_at", value.occurred_at.as_ref())?,
    })
}

fn project_from_proto(value: v1::Project) -> Result<Project, ClientError> {
    Ok(Project {
        id: parse_uuid("project.id", &value.id)?,
        name: value.name,
        time_zone: value.time_zone,
        current_revision: value.revision,
        created_at: timestamp_to_datetime("project.created_at", value.created_at.as_ref())?,
        updated_at: timestamp_to_datetime("project.updated_at", value.updated_at.as_ref())?,
        workspace_id: if value.workspace_id.is_empty() {
            None
        } else {
            Some(parse_uuid("project.workspace_id", &value.workspace_id)?)
        },
    })
}

fn task_from_proto(value: v1::Task) -> Result<Task, ClientError> {
    if value.version == 0 {
        return Err(ClientError::Protocol(
            "task.version must be nonzero".to_owned(),
        ));
    }
    Ok(Task {
        id: parse_uuid("task.id", &value.id)?,
        project_id: parse_uuid("task.project_id", &value.project_id)?,
        title: value.title,
        description_markdown: value.description_markdown,
        status: task_status_from_proto(value.status)?,
        priority: task_priority_from_proto(value.priority)?,
        assignee_ids: parse_uuid_list(&value.assignee_ids, "task.assignee_ids")?,
        planned_on: parse_required_date(&value.planned_on, "task.planned_on")?,
        starts_on: parse_optional_date(value.starts_on.as_deref(), "task.starts_on")?,
        due_on: parse_optional_date(value.due_on.as_deref(), "task.due_on")?,
        tags: value.tags,
        parent_task_id: parse_optional_uuid(
            value.parent_task_id.as_deref(),
            "task.parent_task_id",
        )?,
        dependency_task_ids: parse_uuid_list(
            &value.dependency_task_ids,
            "task.dependency_task_ids",
        )?,
        version: value.version,
        created_by: parse_uuid("task.created_by", &value.created_by)?,
        updated_by: parse_uuid("task.updated_by", &value.updated_by)?,
        created_at: timestamp_to_datetime("task.created_at", value.created_at.as_ref())?,
        updated_at: timestamp_to_datetime("task.updated_at", value.updated_at.as_ref())?,
        time_block: value
            .time_block
            .as_ref()
            .map(time_block_from_proto)
            .transpose()?,
        reminder_minutes_before: value
            .reminder_minutes_before
            .map(reminder_minutes_from_proto)
            .transpose()?,
        repeat_rule: value
            .repeat_rule
            .as_deref()
            .map(|value| repeat_rule_from_proto("task.repeat_rule", value))
            .transpose()?,
        travel_minutes_before: value
            .travel_minutes_before
            .map(travel_minutes_from_proto)
            .transpose()?,
    })
}

fn change_event_from_proto(
    value: v1::ProjectChangeEvent,
    expected_project_id: Uuid,
) -> Result<ChangeEvent, ClientError> {
    contract::collapse_change_event(value, expected_project_id).map_err(map_api_error)
}

fn command_outcome_from_proto(
    value: v1::ExecuteCommandResponse,
) -> Result<CommandOutcome, ClientError> {
    let result = value
        .result
        .ok_or_else(|| ClientError::Protocol("command result is required".to_owned()))?;
    let command_id = parse_uuid("result.command_id", &result.command_id)?;
    if result.project_revision == 0 {
        return Err(ClientError::Protocol(
            "command project revision must be nonzero".to_owned(),
        ));
    }
    let event = result
        .event
        .ok_or_else(|| ClientError::Protocol("command event is required".to_owned()))?;
    if event.revision != result.project_revision {
        return Err(ClientError::Protocol(
            "command event revision does not match project revision".to_owned(),
        ));
    }
    let project_id = parse_uuid("command.event.project_id", &event.project_id)?;
    let event = change_event_from_proto(event, project_id)?;
    if event.command_id != command_id {
        return Err(ClientError::Protocol(
            "command event command_id does not match result".to_owned(),
        ));
    }
    Ok(CommandOutcome {
        command_id,
        revision: result.project_revision,
        event,
    })
}

fn command_envelope_to_proto(value: &CommandEnvelope) -> Result<v1::CommandEnvelope, ClientError> {
    let command = match &value.command {
        Command::CreateProject {
            name,
            time_zone,
            workspace_id,
        } => v1::command_envelope::Command::CreateProject(v1::CreateProjectCommand {
            name: name.clone(),
            time_zone: time_zone.clone(),
            workspace_id: workspace_id.map(|value| value.to_string()),
        }),
        Command::AddProjectMember { user_id, role } => {
            v1::command_envelope::Command::AddProjectMember(v1::AddProjectMemberCommand {
                user_id: user_id.to_string(),
                role: contract::project_role_to_proto(*role) as i32,
            })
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
        } => v1::command_envelope::Command::CreateTask(v1::CreateTaskCommand {
            task_id: Some(task_id.to_string()),
            draft: Some(v1::TaskDraft {
                title: title.clone(),
                description_markdown: description_markdown.clone(),
                status: task_status_to_proto(*status) as i32,
                priority: task_priority_to_proto(*priority) as i32,
                assignee_ids: assignee_ids.iter().map(ToString::to_string).collect(),
                planned_on: planned_on.format("%Y-%m-%d").to_string(),
                starts_on: starts_on.map(|value| value.format("%Y-%m-%d").to_string()),
                due_on: due_on.map(|value| value.format("%Y-%m-%d").to_string()),
                tags: tags.clone(),
                parent_task_id: parent_task_id.map(|value| value.to_string()),
                dependency_task_ids: dependency_task_ids
                    .iter()
                    .map(ToString::to_string)
                    .collect(),
                time_block: time_block.as_ref().map(task_time_block_to_proto),
                reminder_minutes_before: reminder_minutes_before.map(u32::from),
                repeat_rule: repeat_rule.map(|value| value.wire_value()),
                travel_minutes_before: travel_minutes_before.map(u32::from),
            }),
        }),
        Command::UpdateTask {
            task_id,
            expected_entity_version,
            patch,
        } => v1::command_envelope::Command::UpdateTask(v1::UpdateTaskCommand {
            task_id: task_id.to_string(),
            expected_entity_version: *expected_entity_version,
            patch: Some(task_patch_to_proto(patch)?),
        }),
        Command::DeleteTask {
            task_id,
            expected_entity_version,
        } => v1::command_envelope::Command::DeleteTask(v1::DeleteTaskCommand {
            task_id: task_id.to_string(),
            expected_entity_version: *expected_entity_version,
        }),
        Command::BatchUpdateTasks { mutations } => {
            v1::command_envelope::Command::BatchUpdateTasks(v1::BatchUpdateTasksCommand {
                mutations: mutations
                    .iter()
                    .map(task_mutation_to_proto)
                    .collect::<Result<Vec<_>, _>>()?,
            })
        }
    };
    Ok(v1::CommandEnvelope {
        client_id: value.client_id.to_string(),
        command_id: value.command_id.to_string(),
        project_id: value.project_id.to_string(),
        expected_project_revision: value.expected_revision,
        command: Some(command),
    })
}

fn task_mutation_to_proto(value: &TaskMutation) -> Result<v1::TaskMutation, ClientError> {
    let mutation = match value {
        TaskMutation::CreateTask {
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
        } => v1::task_mutation::Mutation::CreateTask(v1::CreateTaskCommand {
            task_id: Some(task_id.to_string()),
            draft: Some(v1::TaskDraft {
                title: title.clone(),
                description_markdown: description_markdown.clone(),
                status: task_status_to_proto(*status) as i32,
                priority: task_priority_to_proto(*priority) as i32,
                assignee_ids: assignee_ids.iter().map(ToString::to_string).collect(),
                planned_on: planned_on.format("%Y-%m-%d").to_string(),
                starts_on: starts_on.map(|value| value.format("%Y-%m-%d").to_string()),
                due_on: due_on.map(|value| value.format("%Y-%m-%d").to_string()),
                tags: tags.clone(),
                parent_task_id: parent_task_id.map(|value| value.to_string()),
                dependency_task_ids: dependency_task_ids
                    .iter()
                    .map(ToString::to_string)
                    .collect(),
                time_block: time_block.as_ref().map(task_time_block_to_proto),
                reminder_minutes_before: reminder_minutes_before.map(u32::from),
                repeat_rule: repeat_rule.map(|value| value.wire_value()),
                travel_minutes_before: travel_minutes_before.map(u32::from),
            }),
        }),
        TaskMutation::UpdateTask {
            task_id,
            expected_entity_version,
            patch,
        } => v1::task_mutation::Mutation::UpdateTask(v1::UpdateTaskCommand {
            task_id: task_id.to_string(),
            expected_entity_version: *expected_entity_version,
            patch: Some(task_patch_to_proto(patch)?),
        }),
        TaskMutation::DeleteTask {
            task_id,
            expected_entity_version,
        } => v1::task_mutation::Mutation::DeleteTask(v1::DeleteTaskCommand {
            task_id: task_id.to_string(),
            expected_entity_version: *expected_entity_version,
        }),
    };
    Ok(v1::TaskMutation {
        mutation: Some(mutation),
    })
}

fn task_patch_to_proto(patch: &TaskPatch) -> Result<v1::TaskPatch, ClientError> {
    Ok(v1::TaskPatch {
        title: maybe_value(&patch.title, "title")?,
        description_markdown: maybe_value(&patch.description_markdown, "description_markdown")?,
        status: maybe_mapped(&patch.status, "status", |value| {
            task_status_to_proto(*value) as i32
        })?,
        priority: maybe_mapped(&patch.priority, "priority", |value| {
            task_priority_to_proto(*value) as i32
        })?,
        assignee_ids: uuid_list_patch(&patch.assignee_ids)?,
        planned_on: required_date_patch(&patch.planned_on, "planned_on")?,
        starts_on: optional_date_patch(&patch.starts_on)?,
        due_on: optional_date_patch(&patch.due_on)?,
        tags: string_list_patch(&patch.tags)?,
        parent_task_id: optional_uuid_patch(&patch.parent_task_id)?,
        dependency_task_ids: uuid_list_patch(&patch.dependency_task_ids)?,
        time_block: task_time_block_patch(&patch.time_block),
        reminder: task_reminder_patch(&patch.reminder_minutes_before)?,
        repeat: task_repeat_patch(&patch.repeat_rule)?,
        travel_time: task_travel_time_patch(&patch.travel_minutes_before)?,
    })
}

fn reminder_minutes_from_proto(value: u32) -> Result<u16, ClientError> {
    let minutes = u16::try_from(value).map_err(|_| {
        ClientError::Protocol("task.reminder_minutes_before is out of range".to_owned())
    })?;
    if minutes > 10_080 || minutes % 5 != 0 {
        return Err(ClientError::Protocol(
            "task.reminder_minutes_before must be a 5-minute step in 0..10080".to_owned(),
        ));
    }
    Ok(minutes)
}

fn task_reminder_patch(
    value: &Maybe<Option<u16>>,
) -> Result<Option<v1::TaskReminderPatch>, ClientError> {
    match value {
        Maybe::Unset => Ok(None),
        Maybe::Null | Maybe::Value(None) => Ok(Some(v1::TaskReminderPatch {
            action: Some(v1::task_reminder_patch::Action::Clear(true)),
        })),
        Maybe::Value(Some(minutes)) => {
            if *minutes > 10_080 || *minutes % 5 != 0 {
                return Err(ClientError::InvalidArgument(
                    "reminder_minutes_before must be a 5-minute step in 0..10080".to_owned(),
                ));
            }
            Ok(Some(v1::TaskReminderPatch {
                action: Some(v1::task_reminder_patch::Action::MinutesBefore(u32::from(
                    *minutes,
                ))),
            }))
        }
    }
}

fn repeat_rule_from_proto(field: &str, value: &str) -> Result<TaskRepeatRule, ClientError> {
    TaskRepeatRule::parse(value).ok_or_else(|| {
        ClientError::Protocol(format!(
            "{field} must be daily, weekly, monthly, yearly, or every:N:(day|week|month|year)"
        ))
    })
}

fn travel_minutes_from_proto(value: u32) -> Result<u16, ClientError> {
    let minutes = u16::try_from(value).map_err(|_| {
        ClientError::Protocol("task.travel_minutes_before is out of range".to_owned())
    })?;
    if !(5..=1_440).contains(&minutes) || minutes % 5 != 0 {
        return Err(ClientError::Protocol(
            "task.travel_minutes_before must be a 5-minute step in 5..1440".to_owned(),
        ));
    }
    Ok(minutes)
}

fn task_repeat_patch(
    value: &Maybe<Option<TaskRepeatRule>>,
) -> Result<Option<v1::TaskRepeatRulePatch>, ClientError> {
    match value {
        Maybe::Unset => Ok(None),
        Maybe::Null | Maybe::Value(None) => Ok(Some(v1::TaskRepeatRulePatch {
            action: Some(v1::task_repeat_rule_patch::Action::Clear(true)),
        })),
        Maybe::Value(Some(rule)) => Ok(Some(v1::TaskRepeatRulePatch {
            action: Some(v1::task_repeat_rule_patch::Action::Rule(rule.wire_value())),
        })),
    }
}

fn task_travel_time_patch(
    value: &Maybe<Option<u16>>,
) -> Result<Option<v1::TaskTravelTimePatch>, ClientError> {
    match value {
        Maybe::Unset => Ok(None),
        Maybe::Null | Maybe::Value(None) => Ok(Some(v1::TaskTravelTimePatch {
            action: Some(v1::task_travel_time_patch::Action::Clear(true)),
        })),
        Maybe::Value(Some(minutes)) => {
            if !(5..=1_440).contains(minutes) || *minutes % 5 != 0 {
                return Err(ClientError::InvalidArgument(
                    "travel_minutes_before must be a 5-minute step in 5..1440".to_owned(),
                ));
            }
            Ok(Some(v1::TaskTravelTimePatch {
                action: Some(v1::task_travel_time_patch::Action::MinutesBefore(
                    u32::from(*minutes),
                )),
            }))
        }
    }
}

fn time_block_from_proto(value: &v1::TaskTimeBlock) -> Result<domain::TaskTimeBlock, ClientError> {
    let start_minute = u16::try_from(value.start_minute).map_err(|_| {
        ClientError::Protocol("task.time_block.start_minute is out of range".to_owned())
    })?;
    let duration_minutes = u16::try_from(value.duration_minutes).map_err(|_| {
        ClientError::Protocol("task.time_block.duration_minutes is out of range".to_owned())
    })?;
    Ok(domain::TaskTimeBlock {
        start_minute,
        duration_minutes,
    })
}

fn task_time_block_to_proto(value: &domain::TaskTimeBlock) -> v1::TaskTimeBlock {
    v1::TaskTimeBlock {
        start_minute: u32::from(value.start_minute),
        duration_minutes: u32::from(value.duration_minutes),
    }
}

fn task_time_block_patch(
    value: &Maybe<Option<domain::TaskTimeBlock>>,
) -> Option<v1::TaskTimeBlockPatch> {
    match value {
        Maybe::Unset => None,
        Maybe::Null | Maybe::Value(None) => Some(v1::TaskTimeBlockPatch {
            action: Some(v1::task_time_block_patch::Action::Clear(true)),
        }),
        Maybe::Value(Some(value)) => Some(v1::TaskTimeBlockPatch {
            action: Some(v1::task_time_block_patch::Action::Value(
                task_time_block_to_proto(value),
            )),
        }),
    }
}

fn maybe_value<T: Clone>(value: &Maybe<T>, field: &'static str) -> Result<Option<T>, ClientError> {
    match value {
        Maybe::Unset => Ok(None),
        Maybe::Value(value) => Ok(Some(value.clone())),
        Maybe::Null => Err(ClientError::InvalidArgument(format!(
            "{field} cannot be null"
        ))),
    }
}

fn maybe_mapped<T, U, F>(
    value: &Maybe<T>,
    field: &'static str,
    map: F,
) -> Result<Option<U>, ClientError>
where
    F: FnOnce(&T) -> U,
{
    match value {
        Maybe::Unset => Ok(None),
        Maybe::Value(value) => Ok(Some(map(value))),
        Maybe::Null => Err(ClientError::InvalidArgument(format!(
            "{field} cannot be null"
        ))),
    }
}

fn uuid_list_patch(value: &Maybe<Vec<Uuid>>) -> Result<Option<v1::StringList>, ClientError> {
    match value {
        Maybe::Unset => Ok(None),
        Maybe::Null => Err(ClientError::InvalidArgument(
            "UUID list patch cannot be null".to_owned(),
        )),
        Maybe::Value(values) => Ok(Some(v1::StringList {
            values: values.iter().map(ToString::to_string).collect(),
        })),
    }
}

fn string_list_patch(value: &Maybe<Vec<String>>) -> Result<Option<v1::StringList>, ClientError> {
    match value {
        Maybe::Unset => Ok(None),
        Maybe::Null => Err(ClientError::InvalidArgument(
            "string list patch cannot be null".to_owned(),
        )),
        Maybe::Value(values) => Ok(Some(v1::StringList {
            values: values.clone(),
        })),
    }
}

fn required_date_patch(
    value: &Maybe<NaiveDate>,
    field: &'static str,
) -> Result<Option<String>, ClientError> {
    match value {
        Maybe::Unset => Ok(None),
        Maybe::Value(value) => Ok(Some(value.format("%Y-%m-%d").to_string())),
        Maybe::Null => Err(ClientError::InvalidArgument(format!(
            "{field} cannot be null"
        ))),
    }
}

fn optional_uuid_patch(value: &Maybe<Option<Uuid>>) -> Result<Option<String>, ClientError> {
    match value {
        Maybe::Unset => Ok(None),
        Maybe::Null => Ok(Some(String::new())),
        Maybe::Value(Some(value)) => Ok(Some(value.to_string())),
        Maybe::Value(None) => Ok(Some(String::new())),
    }
}

fn optional_date_patch(value: &Maybe<Option<NaiveDate>>) -> Result<Option<String>, ClientError> {
    match value {
        Maybe::Unset => Ok(None),
        Maybe::Null => Ok(Some(String::new())),
        Maybe::Value(Some(value)) => Ok(Some(value.format("%Y-%m-%d").to_string())),
        Maybe::Value(None) => Ok(Some(String::new())),
    }
}

fn parse_uuid(field: &'static str, value: &str) -> Result<Uuid, ClientError> {
    Uuid::parse_str(value)
        .map_err(|_| ClientError::Protocol(format!("{field} is not a valid UUID")))
}

fn parse_uuid_list(values: &[String], field: &'static str) -> Result<Vec<Uuid>, ClientError> {
    values
        .iter()
        .map(|value| parse_uuid(field, value))
        .collect()
}

fn parse_optional_uuid(
    value: Option<&str>,
    field: &'static str,
) -> Result<Option<Uuid>, ClientError> {
    value
        .filter(|value| !value.is_empty())
        .map(|value| parse_uuid(field, value))
        .transpose()
}

fn parse_required_date(value: &str, field: &'static str) -> Result<NaiveDate, ClientError> {
    NaiveDate::parse_from_str(value, "%Y-%m-%d")
        .map_err(|_| ClientError::Protocol(format!("{field} is not a YYYY-MM-DD date")))
}

fn parse_optional_date(
    value: Option<&str>,
    field: &'static str,
) -> Result<Option<NaiveDate>, ClientError> {
    value
        .filter(|value| !value.is_empty())
        .map(|value| parse_required_date(value, field))
        .transpose()
}

fn timestamp_to_datetime(
    field: &'static str,
    value: Option<&Timestamp>,
) -> Result<DateTime<Utc>, ClientError> {
    let value = value.ok_or_else(|| ClientError::Protocol(format!("{field} is required")))?;
    let nanos = u32::try_from(value.nanos)
        .ok()
        .filter(|nanos| *nanos < 1_000_000_000)
        .ok_or_else(|| ClientError::Protocol(format!("{field} has invalid nanoseconds")))?;
    DateTime::from_timestamp(value.seconds, nanos)
        .ok_or_else(|| ClientError::Protocol(format!("{field} is not a valid timestamp")))
}

fn project_role_from_proto(value: i32) -> Result<domain::ProjectRole, ClientError> {
    contract::project_role_from_proto(value)
        .map_err(|error| ClientError::Protocol(error.to_string()))
}

fn task_status_from_proto(value: i32) -> Result<TaskStatus, ClientError> {
    match v1::TaskStatus::try_from(value) {
        Ok(v1::TaskStatus::Todo) => Ok(TaskStatus::Todo),
        Ok(v1::TaskStatus::InProgress) => Ok(TaskStatus::InProgress),
        Ok(v1::TaskStatus::Blocked) => Ok(TaskStatus::Blocked),
        Ok(v1::TaskStatus::Done) => Ok(TaskStatus::Done),
        _ => Err(ClientError::Protocol(format!(
            "unknown task status {value}"
        ))),
    }
}

fn task_status_to_proto(value: TaskStatus) -> v1::TaskStatus {
    match value {
        TaskStatus::Todo => v1::TaskStatus::Todo,
        TaskStatus::InProgress => v1::TaskStatus::InProgress,
        TaskStatus::Blocked => v1::TaskStatus::Blocked,
        TaskStatus::Done => v1::TaskStatus::Done,
    }
}

fn task_priority_from_proto(value: i32) -> Result<TaskPriority, ClientError> {
    match v1::TaskPriority::try_from(value) {
        Ok(v1::TaskPriority::None) => Ok(TaskPriority::None),
        Ok(v1::TaskPriority::Low) => Ok(TaskPriority::Low),
        Ok(v1::TaskPriority::Medium) => Ok(TaskPriority::Medium),
        Ok(v1::TaskPriority::High) => Ok(TaskPriority::High),
        Ok(v1::TaskPriority::Urgent) => Ok(TaskPriority::Urgent),
        _ => Err(ClientError::Protocol(format!(
            "unknown task priority {value}"
        ))),
    }
}

fn task_priority_to_proto(value: TaskPriority) -> v1::TaskPriority {
    match value {
        TaskPriority::None => v1::TaskPriority::None,
        TaskPriority::Low => v1::TaskPriority::Low,
        TaskPriority::Medium => v1::TaskPriority::Medium,
        TaskPriority::High => v1::TaskPriority::High,
        TaskPriority::Urgent => v1::TaskPriority::Urgent,
    }
}

fn map_api_error(error: contract::ApiError) -> ClientError {
    match error {
        contract::ApiError::InvalidArgument(message) => ClientError::InvalidArgument(message),
        contract::ApiError::Unauthenticated => ClientError::Unauthenticated,
        contract::ApiError::PermissionDenied => ClientError::PermissionDenied,
        contract::ApiError::NotFound(message) => ClientError::NotFound(message),
        contract::ApiError::Conflict {
            current_revision,
            entity_id,
            current_entity_version,
        } => ClientError::Conflict(crate::ConflictDetails {
            current_revision,
            entity_id,
            current_entity_version,
            workspace_id: None,
            current_workspace_version: None,
        }),
        contract::ApiError::WorkspaceConflict {
            workspace_id,
            current_workspace_version,
        } => ClientError::Conflict(crate::ConflictDetails {
            current_revision: None,
            entity_id: None,
            current_entity_version: None,
            workspace_id: Some(workspace_id),
            current_workspace_version: Some(current_workspace_version),
        }),
        contract::ApiError::WorkspaceInvite { code, message, .. } => {
            ClientError::WorkspaceInvite { code, message }
        }
        contract::ApiError::ResetRequired {
            current_revision,
            minimum_retained_revision,
            reason,
        } => ClientError::ResetRequired {
            current_revision,
            minimum_retained_revision,
            reason,
        },
        contract::ApiError::AlreadyExists(message) => ClientError::AlreadyExists(message),
        contract::ApiError::ResourceExhausted(message) => ClientError::ResourceExhausted(message),
        contract::ApiError::FailedPrecondition(message)
        | contract::ApiError::Unsupported(message) => ClientError::FailedPrecondition(message),
        contract::ApiError::Unavailable(message) => ClientError::Unavailable(message),
        contract::ApiError::DeadlineExceeded => ClientError::DeadlineExceeded,
        contract::ApiError::Cancelled => ClientError::Cancelled,
        contract::ApiError::Internal => {
            ClientError::Internal("contract conversion failed".to_owned())
        }
    }
}

// A dropped TLS connection can reach tonic as Unknown with an h2 I/O cause.
// Retry transport interruptions on the watch only; wire statuses (even if the
// server sends identical text) and real HTTP/2 protocol violations stay terminal.
fn watch_status(status: tonic::Status) -> ClientError {
    let mut cause = std::error::Error::source(&status);
    while let Some(error) = cause {
        if error
            .downcast_ref::<h2::Error>()
            .is_some_and(h2::Error::is_io)
        {
            return ClientError::Unavailable("watch connection interrupted".to_owned());
        }
        cause = error.source();
    }
    ClientError::from(status)
}

fn reset_reason_from_text(value: &str) -> ResetReason {
    match value {
        "ahead_of_server" => ResetReason::AheadOfServer,
        "schema_mismatch" => ResetReason::SchemaMismatch,
        "corrupt_stream" => ResetReason::CorruptStream,
        "backpressure" => ResetReason::Backpressure,
        _ => ResetReason::RetentionGap,
    }
}

fn reset_reason_name(value: ResetReason) -> &'static str {
    match value {
        ResetReason::RetentionGap => "retention_gap",
        ResetReason::AheadOfServer => "ahead_of_server",
        ResetReason::SchemaMismatch => "schema_mismatch",
        ResetReason::CorruptStream => "corrupt_stream",
        ResetReason::Backpressure => "backpressure",
    }
}

impl std::fmt::Debug for KshiftClient {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        formatter
            .debug_struct("KshiftClient")
            .field("endpoint", &self.config.endpoint())
            .field("cache", &self.snapshots.stats())
            .finish_non_exhaustive()
    }
}

#[cfg(test)]
mod watch_tests {
    use super::*;

    #[tokio::test]
    async fn watch_retries_local_h2_io_error() {
        // The client cannot write the HTTP/2 preface after its peer closes.
        // Use an actual h2 error, not a remote status that merely copies its text.
        let (connection, peer) = tokio::io::duplex(128);
        drop(peer);
        let error = match h2::client::handshake(connection).await {
            Ok(_) => panic!("closed peer unexpectedly accepted the handshake"),
            Err(error) => error,
        };
        assert!(error.is_io(), "expected a transport I/O error: {error}");
        let status = tonic::Status::from_error(Box::new(error));
        let retry = watch_status(status);
        assert!(matches!(retry, ClientError::Unavailable(_)));
        assert!(retry.retryable());
    }

    #[test]
    fn watch_does_not_retry_remote_or_protocol_errors() {
        let remote =
            tonic::Status::unknown("h2 protocol error: error reading a body from connection");
        assert!(!watch_status(remote).retryable());

        let violation =
            tonic::Status::from_error(Box::new(h2::Error::from(h2::Reason::PROTOCOL_ERROR)));
        assert!(!watch_status(violation).retryable());
    }
}

#[cfg(test)]
mod repeat_travel_mapping_tests {
    use super::*;

    fn timestamp() -> Option<Timestamp> {
        Some(Timestamp {
            seconds: 1_795_000_000,
            nanos: 0,
        })
    }

    #[test]
    fn task_patch_converts_repeat_and_travel_keep_clear_and_set() {
        let unset = task_patch_to_proto(&TaskPatch::default()).unwrap();
        assert!(unset.repeat.is_none());
        assert!(unset.travel_time.is_none());

        let set = task_patch_to_proto(&TaskPatch {
            repeat_rule: Maybe::Value(Some(TaskRepeatRule::Every {
                interval: 2,
                unit: domain::TaskRepeatUnit::Week,
            })),
            travel_minutes_before: Maybe::Value(Some(45)),
            ..TaskPatch::default()
        })
        .unwrap();
        assert!(matches!(
            set.repeat.and_then(|patch| patch.action),
            Some(v1::task_repeat_rule_patch::Action::Rule(rule)) if rule == "every:2:week"
        ));
        assert!(matches!(
            set.travel_time.and_then(|patch| patch.action),
            Some(v1::task_travel_time_patch::Action::MinutesBefore(45))
        ));

        let clear = task_patch_to_proto(&TaskPatch {
            repeat_rule: Maybe::Null,
            travel_minutes_before: Maybe::Null,
            ..TaskPatch::default()
        })
        .unwrap();
        assert!(matches!(
            clear.repeat.and_then(|patch| patch.action),
            Some(v1::task_repeat_rule_patch::Action::Clear(true))
        ));
        assert!(matches!(
            clear.travel_time.and_then(|patch| patch.action),
            Some(v1::task_travel_time_patch::Action::Clear(true))
        ));
    }

    #[test]
    fn task_from_proto_round_trips_repeat_and_travel_and_rejects_invalid_values() {
        let task_id = Uuid::new_v4();
        let project_id = Uuid::new_v4();
        let actor_id = Uuid::new_v4();
        let wire = v1::Task {
            id: task_id.to_string(),
            project_id: project_id.to_string(),
            title: "Recurring commute".to_owned(),
            description_markdown: String::new(),
            status: v1::TaskStatus::Todo as i32,
            priority: v1::TaskPriority::Medium as i32,
            assignee_ids: Vec::new(),
            planned_on: "2026-12-24".to_owned(),
            starts_on: None,
            due_on: None,
            tags: Vec::new(),
            parent_task_id: None,
            dependency_task_ids: Vec::new(),
            version: 1,
            created_by: actor_id.to_string(),
            updated_by: actor_id.to_string(),
            created_at: timestamp(),
            updated_at: timestamp(),
            time_block: None,
            reminder_minutes_before: Some(15),
            repeat_rule: Some("every:3:month".to_owned()),
            travel_minutes_before: Some(30),
        };
        let task = task_from_proto(wire.clone()).unwrap();
        assert_eq!(
            task.repeat_rule,
            Some(TaskRepeatRule::Every {
                interval: 3,
                unit: domain::TaskRepeatUnit::Month,
            })
        );
        assert_eq!(task.travel_minutes_before, Some(30));

        let mut invalid_repeat = wire.clone();
        invalid_repeat.repeat_rule = Some("hourly".to_owned());
        assert!(task_from_proto(invalid_repeat).is_err());

        let mut invalid_travel = wire;
        invalid_travel.travel_minutes_before = Some(6);
        assert!(task_from_proto(invalid_travel).is_err());
    }
}
