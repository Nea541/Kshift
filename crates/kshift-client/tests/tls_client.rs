use std::collections::HashMap;
use std::sync::atomic::{AtomicBool, AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use chrono::{NaiveDate, TimeZone, Utc};
use contract::v1;
use domain::{
    Change, ChangeEvent, Command, Project, ProjectMember, ProjectRole, ProjectSnapshot, Task,
    TaskPriority, TaskStatus,
};
use kshift_client::{
    AppleSignInRequest, AuthToken, ClientConfig, ClientError, ClientEvent, DevicePlatform,
    KshiftClient,
};
use kshift_core::{PlanActorRole, PlanCommand, PlanCommandEnvelope};
use tokio::sync::{mpsc, oneshot};
use tokio_stream::wrappers::{ReceiverStream, TcpListenerStream};
use tonic::transport::{Identity, Server, ServerTlsConfig};
use tonic::{Request, Response, Status};
use uuid::Uuid;

const TOKEN: &str = "smoke-token";

fn project_id() -> Uuid {
    Uuid::from_u128(0x11111111_2222_4333_8444_555555555555)
}

fn user_id() -> Uuid {
    Uuid::from_u128(0xaaaaaaaa_bbbb_4ccc_8ddd_eeeeeeeeeeee)
}

fn workspace_id() -> Uuid {
    Uuid::from_u128(0x44444444_4444_4444_8444_444444444444)
}

fn personal_workspace_id() -> Uuid {
    Uuid::from_u128(0x44444444_4444_4444_8444_444444444441)
}

fn workspace_timestamp() -> prost_types::Timestamp {
    prost_types::Timestamp {
        seconds: 1_767_225_600,
        nanos: 0,
    }
}

fn now() -> chrono::DateTime<Utc> {
    Utc.with_ymd_and_hms(2026, 11, 13, 0, 0, 0)
        .single()
        .expect("valid timestamp")
}

fn task(version: u64) -> Task {
    Task {
        id: Uuid::from_u128(0x99999999_8888_4777_8666_555555555555),
        project_id: project_id(),
        title: "Ship client".to_owned(),
        description_markdown: "TLS integration".to_owned(),
        status: TaskStatus::InProgress,
        priority: TaskPriority::High,
        assignee_ids: vec![user_id()],
        planned_on: NaiveDate::from_ymd_opt(2026, 11, 13).unwrap(),
        starts_on: None,
        due_on: Some(NaiveDate::from_ymd_opt(2026, 11, 20).unwrap()),
        tags: vec!["tls".to_owned()],
        parent_task_id: None,
        dependency_task_ids: Vec::new(),
        version,
        created_by: user_id(),
        updated_by: user_id(),
        created_at: now(),
        updated_at: now(),
        time_block: None,
        reminder_minutes_before: None,
        repeat_rule: None,
        travel_minutes_before: None,
    }
}

fn snapshot(revision: u64) -> ProjectSnapshot {
    ProjectSnapshot {
        project: Project {
            id: project_id(),
            name: "Kshift".to_owned(),
            time_zone: "Asia/Shanghai".to_owned(),
            current_revision: revision,
            workspace_id: Some(workspace_id()),
            created_at: now(),
            updated_at: now(),
        },
        members: vec![ProjectMember {
            user_id: user_id(),
            display_name: "Test User".to_owned(),
            role: ProjectRole::Admin,
        }],
        tasks: vec![task(1)],
        audit: Vec::new(),
        generated_at: now(),
    }
}

fn plan_snapshot() -> kshift_core::PlanDepthSnapshot {
    let mut snapshot = kshift_core::demo_snapshot(NaiveDate::from_ymd_opt(2026, 11, 13).unwrap());
    snapshot.project.id = project_id().to_string();
    let task_ids = snapshot
        .tasks
        .iter()
        .enumerate()
        .map(|(index, task)| {
            (
                task.id.clone(),
                Uuid::from_u128(0xe0000000_0000_4000_8000_000000000000_u128 + index as u128)
                    .to_string(),
            )
        })
        .collect::<HashMap<_, _>>();
    for task in &mut snapshot.tasks {
        task.project_id = project_id().to_string();
        if let Some(id) = task_ids.get(&task.id) {
            task.id = id.clone();
        }
        task.parent_id = task
            .parent_id
            .as_ref()
            .and_then(|id| task_ids.get(id).cloned());
    }
    for dependency in &mut snapshot.dependencies {
        if let Some(id) = task_ids.get(&dependency.task_id) {
            dependency.task_id = id.clone();
        }
        if let Some(id) = task_ids.get(&dependency.depends_on_task_id) {
            dependency.depends_on_task_id = id.clone();
        }
    }
    let attachment_ids = snapshot
        .attachments
        .iter()
        .enumerate()
        .map(|(index, attachment)| {
            (
                attachment.id.clone(),
                Uuid::from_u128(0xf0000000_0000_4000_8000_000000000000_u128 + index as u128)
                    .to_string(),
            )
        })
        .collect::<HashMap<_, _>>();
    for attachment in &mut snapshot.attachments {
        if let Some(id) = attachment_ids.get(&attachment.id) {
            attachment.id = id.clone();
        }
    }
    for link in &mut snapshot.attachment_links {
        if let Some(id) = attachment_ids.get(&link.attachment_id) {
            link.attachment_id = id.clone();
        }
        if let Some(id) = task_ids.get(&link.task_id) {
            link.task_id = id.clone();
        }
    }
    for (index, entry) in snapshot.history.iter_mut().enumerate() {
        entry.id = Uuid::from_u128(0xa0000000_0000_4000_8000_000000000000_u128 + index as u128)
            .to_string();
    }
    snapshot
}

struct MockState {
    snapshot_revision: u64,
    execute_calls: AtomicUsize,
    fail_first_execute: AtomicBool,
    execute_delay: Mutex<Duration>,
    watch_calls: AtomicUsize,
    invite_create_calls: AtomicUsize,
    invite_accept_calls: AtomicUsize,
    apple_sign_in_calls: AtomicUsize,
}

impl Default for MockState {
    fn default() -> Self {
        Self {
            snapshot_revision: 5,
            execute_calls: AtomicUsize::new(0),
            fail_first_execute: AtomicBool::new(false),
            execute_delay: Mutex::new(Duration::ZERO),
            watch_calls: AtomicUsize::new(0),
            invite_create_calls: AtomicUsize::new(0),
            invite_accept_calls: AtomicUsize::new(0),
            apple_sign_in_calls: AtomicUsize::new(0),
        }
    }
}

#[derive(Clone)]
struct MockService {
    state: Arc<MockState>,
}

#[tonic::async_trait]
impl contract::KshiftService for MockService {
    async fn list_projects(
        &self,
        request: Request<v1::ListProjectsRequest>,
    ) -> Result<Response<v1::ListProjectsResponse>, Status> {
        authorize(&request)?;
        let request = request.into_inner();
        let project = contract::project_to_proto(&snapshot(self.state.snapshot_revision).project);
        if request.workspace_id.is_some() {
            let mut second = project.clone();
            second.id = Uuid::from_u128(0x22222222_2222_4222_8222_222222222222).to_string();
            second.name = "Metadata Only".to_owned();
            return Ok(Response::new(v1::ListProjectsResponse {
                projects: vec![project.clone(), second.clone()],
                access: vec![
                    v1::ProjectAccess {
                        project_id: project.id,
                        role: v1::ProjectRole::Admin as i32,
                    },
                    v1::ProjectAccess {
                        project_id: second.id,
                        role: v1::ProjectRole::Unspecified as i32,
                    },
                ],
            }));
        }
        Ok(Response::new(v1::ListProjectsResponse {
            projects: vec![project.clone()],
            access: vec![v1::ProjectAccess {
                project_id: project.id,
                role: v1::ProjectRole::Admin as i32,
            }],
        }))
    }

    async fn list_workspaces(
        &self,
        request: Request<v1::ListWorkspacesRequest>,
    ) -> Result<Response<v1::ListWorkspacesResponse>, Status> {
        authorize(&request)?;
        let workspace =
            |id: Uuid, name: &str, kind: v1::WorkspaceKind, color: &str, version| v1::Workspace {
                id: id.to_string(),
                name: name.to_owned(),
                kind: kind as i32,
                color_hex: color.to_owned(),
                version,
                created_at: Some(workspace_timestamp()),
                updated_at: Some(workspace_timestamp()),
            };
        Ok(Response::new(v1::ListWorkspacesResponse {
            workspaces: vec![
                workspace(
                    personal_workspace_id(),
                    "个人空间",
                    v1::WorkspaceKind::Personal,
                    "#0A84FF",
                    1,
                ),
                workspace(
                    workspace_id(),
                    "Team",
                    v1::WorkspaceKind::Team,
                    "#5E5CE6",
                    3,
                ),
            ],
            access: vec![
                v1::WorkspaceAccess {
                    workspace_id: personal_workspace_id().to_string(),
                    role: v1::WorkspaceRole::Owner as i32,
                },
                v1::WorkspaceAccess {
                    workspace_id: workspace_id().to_string(),
                    role: v1::WorkspaceRole::Admin as i32,
                },
            ],
        }))
    }

    async fn get_workspace_snapshot(
        &self,
        request: Request<v1::GetWorkspaceSnapshotRequest>,
    ) -> Result<Response<v1::GetWorkspaceSnapshotResponse>, Status> {
        authorize(&request)?;
        let requested = request.into_inner().workspace_id;
        Ok(Response::new(v1::GetWorkspaceSnapshotResponse {
            schema_version: domain::WORKSPACE_SNAPSHOT_SCHEMA_VERSION.to_string(),
            workspace: Some(v1::Workspace {
                id: requested,
                name: "Team".to_owned(),
                kind: v1::WorkspaceKind::Team as i32,
                color_hex: "#5E5CE6".to_owned(),
                version: 3,
                created_at: Some(workspace_timestamp()),
                updated_at: Some(workspace_timestamp()),
            }),
            actor_role: v1::WorkspaceRole::Admin as i32,
            users: vec![v1::User {
                id: user_id().to_string(),
                display_name: "Test User".to_owned(),
                email: None,
            }],
            members: vec![v1::WorkspaceMember {
                user_id: user_id().to_string(),
                role: v1::WorkspaceRole::Admin as i32,
            }],
            generated_at: Some(workspace_timestamp()),
        }))
    }

    async fn search_workspace_member_candidates(
        &self,
        request: Request<v1::SearchWorkspaceMemberCandidatesRequest>,
    ) -> Result<Response<v1::SearchWorkspaceMemberCandidatesResponse>, Status> {
        authorize(&request)?;
        Ok(Response::new(v1::SearchWorkspaceMemberCandidatesResponse {
            candidates: vec![v1::User {
                id: Uuid::from_u128(0xbbbbbbbb_bbbb_4bbb_8bbb_bbbbbbbbbbbb).to_string(),
                display_name: "Candidate".to_owned(),
                email: None,
            }],
        }))
    }

    async fn execute_workspace_command(
        &self,
        request: Request<v1::ExecuteWorkspaceCommandRequest>,
    ) -> Result<Response<v1::ExecuteWorkspaceCommandResponse>, Status> {
        authorize(&request)?;
        let command = request
            .into_inner()
            .command
            .ok_or_else(|| Status::invalid_argument("command is required"))?;
        Ok(Response::new(v1::ExecuteWorkspaceCommandResponse {
            result: Some(v1::WorkspaceCommandResult {
                command_id: command.command_id,
                workspace_version: 2,
                workspace: Some(v1::Workspace {
                    id: command.workspace_id,
                    name: "Updated Team".to_owned(),
                    kind: v1::WorkspaceKind::Team as i32,
                    color_hex: "#00AAFF".to_owned(),
                    version: 2,
                    created_at: Some(workspace_timestamp()),
                    updated_at: Some(workspace_timestamp()),
                }),
                member: None,
                removed_user_id: None,
            }),
        }))
    }

    async fn create_workspace_invite_link(
        &self,
        request: Request<v1::CreateWorkspaceInviteLinkRequest>,
    ) -> Result<Response<v1::CreateWorkspaceInviteLinkResponse>, Status> {
        authorize(&request)?;
        let parsed = contract::workspace_invite_create_request_from_proto(request.into_inner())
            .map_err(|error| error.to_status())?;
        self.state
            .invite_create_calls
            .fetch_add(1, Ordering::SeqCst);
        let created_at = workspace_timestamp();
        let expires_at = prost_types::Timestamp {
            seconds: created_at.seconds + 7 * 24 * 60 * 60,
            nanos: 0,
        };
        let invite = v1::WorkspaceInviteLink {
            id: format!("invite-{}", parsed.command_id),
            workspace_id: parsed.workspace_id.to_string(),
            role: contract::workspace_role_to_proto(parsed.role) as i32,
            status: v1::WorkspaceInviteStatus::Pending as i32,
            created_by: user_id().to_string(),
            created_at: Some(created_at),
            expires_at: Some(expires_at),
            revoked_at: None,
            accepted_at: None,
            accepted_by: None,
        };
        Ok(Response::new(v1::CreateWorkspaceInviteLinkResponse {
            invite: Some(invite),
            invite_url: format!(
                "https://kshift.invalid/workspace-invite/valid-invite-token-{}",
                parsed.command_id
            ),
            workspace_version: parsed.expected_workspace_version + 1,
        }))
    }

    async fn list_workspace_invite_links(
        &self,
        request: Request<v1::ListWorkspaceInviteLinksRequest>,
    ) -> Result<Response<v1::ListWorkspaceInviteLinksResponse>, Status> {
        authorize(&request)?;
        let requested_workspace_id = Uuid::parse_str(&request.into_inner().workspace_id)
            .map_err(|_| Status::invalid_argument("workspace_id must be a UUID"))?;
        if requested_workspace_id != workspace_id() {
            return Err(Status::permission_denied("workspace access denied"));
        }
        let created_at = workspace_timestamp();
        Ok(Response::new(v1::ListWorkspaceInviteLinksResponse {
            invites: vec![v1::WorkspaceInviteLink {
                id: "invite-list-001".to_owned(),
                workspace_id: requested_workspace_id.to_string(),
                role: v1::WorkspaceRole::Member as i32,
                status: v1::WorkspaceInviteStatus::Pending as i32,
                created_by: user_id().to_string(),
                created_at: Some(created_at),
                expires_at: Some(prost_types::Timestamp {
                    seconds: created_at.seconds + 7 * 24 * 60 * 60,
                    nanos: 0,
                }),
                revoked_at: None,
                accepted_at: None,
                accepted_by: None,
            }],
        }))
    }

    async fn revoke_workspace_invite_link(
        &self,
        request: Request<v1::RevokeWorkspaceInviteLinkRequest>,
    ) -> Result<Response<v1::RevokeWorkspaceInviteLinkResponse>, Status> {
        authorize(&request)?;
        let parsed = contract::workspace_invite_revoke_request_from_proto(request.into_inner())
            .map_err(|error| error.to_status())?;
        let created_at = workspace_timestamp();
        Ok(Response::new(v1::RevokeWorkspaceInviteLinkResponse {
            invite: Some(v1::WorkspaceInviteLink {
                id: parsed.invite_link_id,
                workspace_id: parsed.workspace_id.to_string(),
                role: v1::WorkspaceRole::Guest as i32,
                status: v1::WorkspaceInviteStatus::Revoked as i32,
                created_by: user_id().to_string(),
                created_at: Some(created_at),
                expires_at: Some(prost_types::Timestamp {
                    seconds: created_at.seconds + 7 * 24 * 60 * 60,
                    nanos: 0,
                }),
                revoked_at: Some(created_at),
                accepted_at: None,
                accepted_by: None,
            }),
            workspace_version: parsed.expected_workspace_version + 1,
        }))
    }

    async fn accept_workspace_invite_link(
        &self,
        request: Request<v1::AcceptWorkspaceInviteLinkRequest>,
    ) -> Result<Response<v1::AcceptWorkspaceInviteLinkResponse>, Status> {
        authorize(&request)?;
        let parsed = contract::workspace_invite_accept_request_from_proto(request.into_inner())
            .map_err(|error| error.to_status())?;
        self.state
            .invite_accept_calls
            .fetch_add(1, Ordering::SeqCst);
        let error = if parsed.invite_token == "expired-invite-token" {
            Some(domain::WorkspaceInviteErrorCode::Expired)
        } else if parsed.invite_token == "revoked-invite-token" {
            Some(domain::WorkspaceInviteErrorCode::Revoked)
        } else if parsed.invite_token == "accepted-invite-token" {
            Some(domain::WorkspaceInviteErrorCode::AlreadyAccepted)
        } else if parsed.invite_token != "valid-invite-token" {
            Some(domain::WorkspaceInviteErrorCode::NotFound)
        } else {
            None
        };
        if let Some(code) = error {
            return Err(contract::ApiError::WorkspaceInvite {
                code,
                message: format!("invite error {}", code.as_str()),
                workspace_id: None,
            }
            .to_status());
        }
        Ok(Response::new(v1::AcceptWorkspaceInviteLinkResponse {
            workspace_id: workspace_id().to_string(),
            workspace: Some(v1::Workspace {
                id: workspace_id().to_string(),
                name: "Team".to_owned(),
                kind: v1::WorkspaceKind::Team as i32,
                color_hex: "#5E5CE6".to_owned(),
                version: 4,
                created_at: Some(workspace_timestamp()),
                updated_at: Some(workspace_timestamp()),
            }),
            member: Some(v1::WorkspaceMember {
                user_id: user_id().to_string(),
                role: v1::WorkspaceRole::Member as i32,
            }),
            invite_link_id: "invite-accepted-001".to_owned(),
            workspace_version: 4,
        }))
    }

    async fn get_project_snapshot(
        &self,
        request: Request<v1::GetProjectSnapshotRequest>,
    ) -> Result<Response<v1::GetProjectSnapshotResponse>, Status> {
        authorize(&request)?;
        let requested = Uuid::parse_str(&request.into_inner().project_id)
            .map_err(|_| Status::invalid_argument("project_id must be a UUID"))?;
        if requested != project_id() {
            return Err(Status::not_found("project not found"));
        }
        Ok(Response::new(contract::project_snapshot_to_proto(
            &snapshot(self.state.snapshot_revision),
        )))
    }

    async fn get_project_overview(
        &self,
        request: Request<v1::GetProjectOverviewRequest>,
    ) -> Result<Response<v1::GetProjectOverviewResponse>, Status> {
        authorize(&request)?;
        let requested = Uuid::parse_str(&request.into_inner().project_id)
            .map_err(|_| Status::invalid_argument("project_id must be a UUID"))?;
        if requested != project_id() {
            return Err(Status::not_found("project not found"));
        }
        let snapshot = snapshot(self.state.snapshot_revision);
        let overview = kshift_core::project_overview(&snapshot);
        Ok(Response::new(v1::GetProjectOverviewResponse {
            schema_version: domain::SCHEMA_VERSION.to_string(),
            revision: overview.revision,
            project: Some(contract::project_to_proto(&overview.project)),
            generated_at: Some(prost_types::Timestamp {
                seconds: overview.generated_at.timestamp(),
                nanos: overview.generated_at.timestamp_subsec_nanos() as i32,
            }),
            member_count: overview.member_count as u64,
            task_count: overview.task_count as u64,
            status_counts: overview
                .status_counts
                .into_iter()
                .map(|(key, value)| (key, value as u64))
                .collect(),
            priority_counts: overview
                .priority_counts
                .into_iter()
                .map(|(key, value)| (key, value as u64))
                .collect(),
        }))
    }

    async fn get_task(
        &self,
        request: Request<v1::GetTaskRequest>,
    ) -> Result<Response<v1::GetTaskResponse>, Status> {
        authorize(&request)?;
        let request = request.into_inner();
        let requested = Uuid::parse_str(&request.project_id)
            .map_err(|_| Status::invalid_argument("project_id must be a UUID"))?;
        let task_id = Uuid::parse_str(&request.task_id)
            .map_err(|_| Status::invalid_argument("task_id must be a UUID"))?;
        if requested != project_id() {
            return Err(Status::not_found("project not found"));
        }
        let snapshot = snapshot(self.state.snapshot_revision);
        let task = snapshot
            .tasks
            .iter()
            .find(|task| task.id == task_id)
            .ok_or_else(|| Status::not_found(format!("task {task_id} was not found in project")))?;
        Ok(Response::new(contract::task_summary_response_to_proto(
            snapshot.project.current_revision,
            &kshift_core::task_summary(task),
        )))
    }

    async fn get_task_history(
        &self,
        request: Request<v1::GetTaskHistoryRequest>,
    ) -> Result<Response<v1::GetTaskHistoryResponse>, Status> {
        authorize(&request)?;
        let request = request.into_inner();
        let requested = Uuid::parse_str(&request.project_id)
            .map_err(|_| Status::invalid_argument("project_id must be a UUID"))?;
        let task_id = Uuid::parse_str(&request.task_id)
            .map_err(|_| Status::invalid_argument("task_id must be a UUID"))?;
        if requested != project_id() {
            return Err(Status::not_found("project not found"));
        }
        let history = kshift_core::task_history(&snapshot(self.state.snapshot_revision), task_id)
            .map_err(|error| Status::not_found(error.to_string()))?;
        Ok(Response::new(contract::task_history_response_to_proto(
            &history,
        )))
    }

    async fn execute_command(
        &self,
        request: Request<v1::ExecuteCommandRequest>,
    ) -> Result<Response<v1::ExecuteCommandResponse>, Status> {
        authorize(&request)?;
        let call = self.state.execute_calls.fetch_add(1, Ordering::SeqCst);
        let delay = *self
            .state
            .execute_delay
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner());
        if !delay.is_zero() {
            tokio::time::sleep(delay).await;
        }
        if self.state.fail_first_execute.load(Ordering::SeqCst) && call == 0 {
            return Err(Status::unavailable("retry once"));
        }
        let request = request.into_inner();
        let parsed =
            contract::parse_execute_command(&request).map_err(|error| error.to_status())?;
        let revision = self.state.snapshot_revision + 1;
        let event = match parsed.envelope.command {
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
            } => ChangeEvent {
                project_id: project_id(),
                revision,
                schema_version: domain::SCHEMA_VERSION,
                command_id: parsed.envelope.command_id,
                occurred_at: now(),
                changes: vec![Change::TaskCreated {
                    task: Task {
                        id: task_id,
                        project_id: project_id(),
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
                        version: 1,
                        created_by: user_id(),
                        updated_by: user_id(),
                        created_at: now(),
                        updated_at: now(),
                        time_block,
                        reminder_minutes_before,
                        repeat_rule,
                        travel_minutes_before,
                    },
                }],
            },
            Command::UpdateTask { task_id, .. } => ChangeEvent {
                project_id: project_id(),
                revision,
                schema_version: domain::SCHEMA_VERSION,
                command_id: parsed.envelope.command_id,
                occurred_at: now(),
                changes: vec![Change::TaskUpdated {
                    task: Task {
                        id: task_id,
                        version: 2,
                        ..task(1)
                    },
                }],
            },
            Command::DeleteTask { task_id, .. } => ChangeEvent {
                project_id: project_id(),
                revision,
                schema_version: domain::SCHEMA_VERSION,
                command_id: parsed.envelope.command_id,
                occurred_at: now(),
                changes: vec![Change::TaskDeleted { task_id }],
            },
            Command::CreateProject { .. }
            | Command::AddProjectMember { .. }
            | Command::BatchUpdateTasks { .. } => {
                return Err(Status::invalid_argument("unexpected command in test"));
            }
        };
        Ok(Response::new(v1::ExecuteCommandResponse {
            result: Some(v1::CommandResult {
                command_id: parsed.envelope.command_id.to_string(),
                project_revision: revision,
                event: Some(contract::change_event_to_proto(&event)),
            }),
        }))
    }

    async fn get_plan_depth_snapshot(
        &self,
        request: Request<v1::GetPlanDepthSnapshotRequest>,
    ) -> Result<Response<v1::GetPlanDepthSnapshotResponse>, Status> {
        authorize(&request)?;
        let requested = Uuid::parse_str(&request.into_inner().project_id)
            .map_err(|_| Status::invalid_argument("project_id must be a UUID"))?;
        if requested != project_id() {
            return Err(Status::not_found("project not found"));
        }
        Ok(Response::new(v1::GetPlanDepthSnapshotResponse {
            snapshot: Some(contract::plan_depth_snapshot_to_proto(&plan_snapshot())),
            actor_role: v1::PlanActorRole::Admin as i32,
        }))
    }

    async fn execute_plan_depth_command(
        &self,
        request: Request<v1::ExecutePlanDepthCommandRequest>,
    ) -> Result<Response<v1::ExecutePlanDepthCommandResponse>, Status> {
        authorize(&request)?;
        let input = contract::parse_execute_plan_depth_command(request.get_ref())
            .map_err(|error| error.to_status())?;
        let mut store = kshift_core::PlanDepthStore::new(plan_snapshot())
            .map_err(|error| Status::failed_precondition(error.to_string()))?;
        let envelope = PlanCommandEnvelope {
            request_id: input.request_id.to_string(),
            project_id: input.project_id,
            expected_revision: input.expected_revision,
            actor_id: "d0000000-0000-4000-8000-000000000002".to_owned(),
            actor_role: PlanActorRole::Admin,
            command: input.command,
        };
        let response = store.execute(&envelope);
        if let Some(error) = response.error {
            return Err(contract::plan_error_to_api(error).to_status());
        }
        Ok(Response::new(contract::plan_command_response_to_proto(
            &response,
            PlanActorRole::Admin,
        )))
    }

    #[allow(clippy::result_large_err)]
    async fn preview_linked_reschedule(
        &self,
        _: Request<v1::PreviewLinkedRescheduleRequest>,
    ) -> Result<Response<v1::PreviewLinkedRescheduleResponse>, Status> {
        Err(Status::unimplemented("not provided by fixture"))
    }

    async fn execute_linked_reschedule(
        &self,
        _: Request<v1::ExecuteLinkedRescheduleRequest>,
    ) -> Result<Response<v1::ExecuteLinkedRescheduleResponse>, Status> {
        Err(Status::unimplemented("not provided by fixture"))
    }

    async fn get_plan_predictions(
        &self,
        _: Request<v1::GetPlanPredictionsRequest>,
    ) -> Result<Response<v1::GetPlanPredictionsResponse>, Status> {
        Err(Status::unimplemented("not provided by fixture"))
    }

    async fn get_plan_depth_report(
        &self,
        request: Request<v1::GetPlanDepthReportRequest>,
    ) -> Result<Response<v1::GetPlanDepthReportResponse>, Status> {
        authorize(&request)?;
        let request = request.into_inner();
        let project = Uuid::parse_str(&request.project_id)
            .map_err(|_| Status::invalid_argument("project_id must be a UUID"))?;
        if project != project_id() {
            return Err(Status::not_found("project not found"));
        }
        let parse = |value: &str, field: &str| {
            NaiveDate::parse_from_str(value, "%Y-%m-%d")
                .map_err(|_| format!("{field} must use YYYY-MM-DD"))
        };
        let range = kshift_core::ReportRange {
            starts_on: parse(&request.starts_on, "starts_on").map_err(Status::invalid_argument)?,
            ends_on: parse(&request.ends_on, "ends_on").map_err(Status::invalid_argument)?,
        };
        let today = parse(&request.today, "today").map_err(Status::invalid_argument)?;
        let store = kshift_core::PlanDepthStore::new(plan_snapshot())
            .map_err(|error| Status::failed_precondition(error.to_string()))?;
        let report = store
            .report(&range, today)
            .map_err(|error| Status::failed_precondition(error.to_string()))?;
        Ok(Response::new(v1::GetPlanDepthReportResponse {
            report: Some(contract::plan_report_to_proto(&report)),
        }))
    }

    type WatchProjectChangesStream = std::pin::Pin<
        Box<
            dyn futures_util::Stream<Item = Result<v1::WatchProjectChangesResponse, Status>> + Send,
        >,
    >;

    async fn watch_project_changes(
        &self,
        request: Request<v1::WatchProjectChangesRequest>,
    ) -> Result<Response<Self::WatchProjectChangesStream>, Status> {
        authorize(&request)?;
        let request = request.into_inner();
        let call = self.state.watch_calls.fetch_add(1, Ordering::SeqCst);
        let (tx, rx) = mpsc::channel(4);
        let project = Uuid::parse_str(&request.project_id)
            .map_err(|_| Status::invalid_argument("project_id must be a UUID"))?;
        if project != project_id() {
            return Err(Status::not_found("project not found"));
        }
        let event = if call == 0 {
            change_event(7, Change::TaskUpdated { task: task(2) })
        } else {
            change_event(6, Change::TaskUpdated { task: task(2) })
        };
        tx.send(Ok(v1::WatchProjectChangesResponse {
            payload: Some(v1::watch_project_changes_response::Payload::Event(
                contract::change_event_to_proto(&event),
            )),
        }))
        .await
        .map_err(|_| Status::internal("watch send failed"))?;
        if call > 0 {
            let _ = tx
                .send(Ok(v1::WatchProjectChangesResponse {
                    payload: Some(v1::watch_project_changes_response::Payload::Heartbeat(
                        v1::Heartbeat {
                            project_revision: self.state.snapshot_revision,
                            sent_at: Some(timestamp(now())),
                        },
                    )),
                }))
                .await;
        }
        Ok(Response::new(Box::pin(ReceiverStream::new(rx))))
    }
}

#[tonic::async_trait]
impl contract::KshiftSyncService for MockService {
    async fn sign_in_with_apple(
        &self,
        request: Request<contract::sync::v1::SignInWithAppleRequest>,
    ) -> Result<Response<contract::sync::v1::SignInWithAppleResponse>, Status> {
        let link = request.get_ref().link_to_authenticated_user;
        if link {
            authorize(&request)?;
        }
        let value = request.into_inner();
        self.state
            .apple_sign_in_calls
            .fetch_add(1, Ordering::SeqCst);
        if value.identity_token.contains("invalid") {
            return Err(Status::unauthenticated("apple assertion is invalid"));
        }
        let issued_at_ms = workspace_timestamp().seconds * 1_000;
        Ok(Response::new(contract::sync::v1::SignInWithAppleResponse {
            session: Some(contract::sync::v1::SessionCredentials {
                access_token: "fixture-access-token".to_owned(),
                refresh_token: "fixture-refresh-token".to_owned(),
                access_expires_at_unix_ms: issued_at_ms + 15 * 60 * 1_000,
                refresh_expires_at_unix_ms: issued_at_ms + 30 * 24 * 60 * 60 * 1_000,
                session_id: "session-fixture-001".to_owned(),
                device_id: "device-fixture-001".to_owned(),
            }),
            identity: Some(contract::sync::v1::Identity {
                user_id: user_id().to_string(),
                display_name: "Test User".to_owned(),
            }),
            account_created: !link,
            apple_identity_linked: link,
        }))
    }
}

fn change_event(revision: u64, change: Change) -> ChangeEvent {
    ChangeEvent {
        project_id: project_id(),
        revision,
        schema_version: domain::SCHEMA_VERSION,
        command_id: Uuid::new_v4(),
        occurred_at: now(),
        changes: vec![change],
    }
}

fn timestamp(value: chrono::DateTime<Utc>) -> prost_types::Timestamp {
    prost_types::Timestamp {
        seconds: value.timestamp(),
        nanos: value.timestamp_subsec_nanos() as i32,
    }
}

#[allow(clippy::result_large_err)]
fn authorize<T>(request: &Request<T>) -> Result<(), Status> {
    let expected = format!("Bearer {TOKEN}");
    if request
        .metadata()
        .get("authorization")
        .and_then(|value| value.to_str().ok())
        == Some(expected.as_str())
    {
        Ok(())
    } else {
        Err(Status::unauthenticated("missing test token"))
    }
}

async fn start_server(
    state: Arc<MockState>,
) -> (String, oneshot::Sender<()>, tokio::task::JoinHandle<()>) {
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0")
        .await
        .expect("bind test server");
    let address = listener.local_addr().expect("local address");
    let identity = Identity::from_pem(
        include_bytes!(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/../../fixtures/tls/server.pem"
        )),
        include_bytes!(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/../../fixtures/tls/server-key.pem"
        )),
    );
    let (shutdown_tx, shutdown_rx) = oneshot::channel();
    let service = MockService { state };
    let handle = tokio::spawn(async move {
        Server::builder()
            .tls_config(ServerTlsConfig::new().identity(identity))
            .expect("server TLS")
            .add_service(contract::KshiftServiceServer::new(service.clone()))
            .add_service(contract::KshiftSyncServiceServer::new(service))
            .serve_with_incoming_shutdown(TcpListenerStream::new(listener), async {
                let _ = shutdown_rx.await;
            })
            .await
            .expect("server task");
    });
    tokio::time::sleep(Duration::from_millis(50)).await;
    (
        format!("https://localhost:{}", address.port()),
        shutdown_tx,
        handle,
    )
}

fn client(endpoint: &str) -> KshiftClient {
    let config = ClientConfig::new(
        endpoint,
        include_bytes!(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/../../fixtures/tls/ca.pem"
        ))
        .to_vec(),
        Some("localhost".to_owned()),
        Duration::from_secs(2),
        16 * 1024 * 1024,
    )
    .expect("client config");
    KshiftClient::new(config).expect("client")
}

fn create_task_command(title: &str) -> domain::CommandEnvelope {
    domain::CommandEnvelope {
        client_id: Uuid::new_v4(),
        command_id: Uuid::new_v4(),
        project_id: project_id(),
        expected_revision: Some(5),
        command: Command::CreateTask {
            task_id: Uuid::new_v4(),
            title: title.to_owned(),
            description_markdown: String::new(),
            status: TaskStatus::Todo,
            priority: TaskPriority::Medium,
            assignee_ids: Vec::new(),
            planned_on: NaiveDate::from_ymd_opt(2026, 11, 13).unwrap(),
            starts_on: None,
            due_on: None,
            tags: Vec::new(),
            parent_task_id: None,
            dependency_task_ids: Vec::new(),
            time_block: None,
            reminder_minutes_before: None,
            repeat_rule: None,
            travel_minutes_before: None,
        },
    }
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn tls_snapshot_and_retry_work() {
    let state = Arc::new(MockState::default());
    state.fail_first_execute.store(true, Ordering::SeqCst);
    let (endpoint, shutdown, server) = start_server(state.clone()).await;
    let client = client(&endpoint);
    client.set_token(AuthToken::new(TOKEN).unwrap()).await;
    let cancel = tokio_util::sync::CancellationToken::new();

    let projects = client
        .list_projects(None, &cancel)
        .await
        .expect("list projects");
    assert_eq!(projects.len(), 1);
    assert_eq!(projects[0].id, project_id());

    let snapshot = client
        .get_snapshot(project_id(), None, &cancel)
        .await
        .expect("snapshot");
    assert_eq!(snapshot.project.current_revision, 5);
    let overview = client
        .get_project_overview(project_id(), None, &cancel)
        .await
        .expect("project overview");
    assert_eq!(overview.revision, snapshot.project.current_revision);
    assert_eq!(overview.member_count, snapshot.members.len());
    assert_eq!(overview.task_count, snapshot.tasks.len());
    let expected_snapshot_json = serde_json::to_vec(&snapshot).unwrap();
    assert_eq!(
        client
            .cached_snapshot_json(project_id())
            .expect("cached snapshot JSON")
            .as_ref(),
        expected_snapshot_json
    );
    assert_eq!(
        client
            .get_snapshot_json(project_id(), None, &cancel)
            .await
            .expect("snapshot JSON")
            .as_ref(),
        expected_snapshot_json
    );

    let task_id = snapshot.tasks[0].id;
    let task = client
        .get_task(project_id(), task_id, None, &cancel)
        .await
        .expect("compact task");
    assert_eq!(task, kshift_core::task_summary(&snapshot.tasks[0]));
    let history = client
        .get_task_history(project_id(), task_id, None, &cancel)
        .await
        .expect("compact task history");
    assert_eq!(
        history,
        kshift_core::task_history(&snapshot, task_id).expect("snapshot task history")
    );

    let command = create_task_command("New task");
    let outcome = client
        .execute_command(&command, None, &cancel)
        .await
        .expect("command outcome");
    assert_eq!(outcome.revision, 6);
    assert_eq!(outcome.command_id, command.command_id);
    assert_eq!(state.execute_calls.load(Ordering::SeqCst), 2);
    assert!(outcome
        .event
        .changes
        .iter()
        .any(|change| matches!(change, Change::TaskUpdated { .. })));

    let _ = shutdown.send(());
    server.await.expect("server shutdown");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn workspace_protocol_projections_and_cache_partitions_work() {
    let state = Arc::new(MockState::default());
    let (endpoint, shutdown, server) = start_server(state).await;
    let client = client(&endpoint);
    client.set_token(AuthToken::new(TOKEN).unwrap()).await;
    let cancel = tokio_util::sync::CancellationToken::new();

    let workspaces = client
        .list_workspaces(None, &cancel)
        .await
        .expect("workspace list");
    assert_eq!(workspaces.workspaces.len(), 2);
    assert_eq!(
        workspaces.workspaces[0].kind,
        domain::WorkspaceKind::Personal
    );
    assert_eq!(workspaces.workspaces[0].role, domain::WorkspaceRole::Owner);
    assert_eq!(workspaces.workspaces[1].id, workspace_id());
    assert_eq!(workspaces.workspaces[1].role, domain::WorkspaceRole::Admin);

    let projects = client
        .list_workspace_projects(workspace_id(), None, &cancel)
        .await
        .expect("workspace project list");
    assert_eq!(projects.workspace_id, workspace_id());
    assert_eq!(projects.projects.len(), 2);
    assert_eq!(projects.projects[0].role, Some(domain::ProjectRole::Admin));
    assert_eq!(projects.projects[1].role, None);

    let snapshot = client
        .get_workspace_snapshot(workspace_id(), None, &cancel)
        .await
        .expect("workspace snapshot");
    assert_eq!(snapshot.schema_version, "1");
    assert_eq!(snapshot.actor_role, domain::WorkspaceRole::Admin);
    assert_eq!(snapshot.users.len(), 1);
    assert_eq!(snapshot.members.len(), 1);

    let candidates = client
        .search_workspace_member_candidates(workspace_id(), "Can", Some(10), None, &cancel)
        .await
        .expect("member candidates");
    assert_eq!(candidates.candidates.len(), 1);
    assert_eq!(candidates.candidates[0].display_name, "Candidate");

    let command = domain::WorkspaceCommandEnvelope {
        client_id: Uuid::new_v4(),
        command_id: Uuid::new_v4(),
        workspace_id: workspace_id(),
        expected_workspace_version: Some(1),
        command: domain::WorkspaceCommand::UpdateWorkspace {
            name: Some("Updated Team".to_owned()),
            color_hex: Some("#00AAFF".to_owned()),
        },
    };
    let result = client
        .execute_workspace_command(&command, None, &cancel)
        .await
        .expect("workspace update result");
    assert_eq!(result.workspace_version, 2);
    assert_eq!(result.workspace.name, "Updated Team");

    let project = client
        .get_snapshot(project_id(), None, &cancel)
        .await
        .expect("project snapshot");
    assert_eq!(project.project.workspace_id, Some(workspace_id()));
    client.clear_workspace(Uuid::new_v4());
    assert!(client.cached_snapshot(project_id()).is_some());
    client.clear_workspace(workspace_id());
    assert!(client.cached_snapshot(project_id()).is_none());

    let _ = shutdown.send(());
    server.await.expect("server shutdown");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn workspace_invite_link_contract_is_single_attempt_metadata_safe_and_idempotent() {
    let state = Arc::new(MockState::default());
    let (endpoint, shutdown, server) = start_server(state.clone()).await;
    let client = client(&endpoint);
    client.set_token(AuthToken::new(TOKEN).unwrap()).await;
    let cancel = tokio_util::sync::CancellationToken::new();

    let create_request = domain::WorkspaceInviteCreateRequest {
        client_id: Uuid::new_v4(),
        command_id: Uuid::new_v4(),
        workspace_id: workspace_id(),
        expected_workspace_version: 3,
        role: domain::WorkspaceRole::Member,
    };
    let cancelled = tokio_util::sync::CancellationToken::new();
    cancelled.cancel();
    assert!(matches!(
        client
            .create_workspace_invite_link(&create_request, None, &cancelled)
            .await,
        Err(ClientError::Cancelled)
    ));
    assert_eq!(state.invite_create_calls.load(Ordering::SeqCst), 0);

    let created = client
        .create_workspace_invite_link(&create_request, None, &cancel)
        .await
        .expect("create invite");
    assert_eq!(
        created.invite.status,
        domain::WorkspaceInviteStatus::Pending
    );
    assert_eq!(created.workspace_version, 4);
    assert_eq!(
        created.invite.expires_at - created.invite.created_at,
        chrono::Duration::days(7)
    );
    assert!(created.invite_url.contains("valid-invite-token-"));
    let created_json = serde_json::to_string(&created).expect("serialize created invite");
    assert_eq!(created_json.matches(&created.invite_url).count(), 1);

    let replayed = client
        .create_workspace_invite_link(&create_request, None, &cancel)
        .await
        .expect("idempotent invite replay");
    assert_eq!(replayed, created);
    assert_eq!(state.invite_create_calls.load(Ordering::SeqCst), 2);

    let listed = client
        .list_workspace_invite_links(workspace_id(), None, &cancel)
        .await
        .expect("list invite metadata");
    assert_eq!(listed.len(), 1);
    let listed_json = serde_json::to_string(&listed).expect("serialize invite list");
    assert!(!listed_json.contains("invite_url"));
    assert!(!listed_json.contains("kshift.invalid"));
    assert!(!listed_json.contains("valid-invite-token"));

    let revoke_request = domain::WorkspaceInviteRevokeRequest {
        client_id: Uuid::new_v4(),
        command_id: Uuid::new_v4(),
        workspace_id: workspace_id(),
        invite_link_id: created.invite.id.clone(),
        expected_workspace_version: 3,
    };
    let revoked = client
        .revoke_workspace_invite_link(&revoke_request, None, &cancel)
        .await
        .expect("revoke invite");
    assert_eq!(
        revoked.invite.status,
        domain::WorkspaceInviteStatus::Revoked
    );
    let revoked_json = serde_json::to_string(&revoked).expect("serialize revoked invite");
    assert!(!revoked_json.contains("invite_url"));
    assert!(!revoked_json.contains("valid-invite-token"));

    let accept_request = domain::WorkspaceInviteAcceptRequest {
        client_id: Uuid::new_v4(),
        command_id: Uuid::new_v4(),
        invite_token: "valid-invite-token".to_owned(),
    };
    let first_accept = client
        .accept_workspace_invite_link(&accept_request, None, &cancel)
        .await
        .expect("accept invite");
    assert_eq!(first_accept.workspace_id, workspace_id());
    assert_eq!(first_accept.member.role, domain::WorkspaceRole::Member);
    let replay_accept = client
        .accept_workspace_invite_link(&accept_request, None, &cancel)
        .await
        .expect("idempotent accept replay");
    assert_eq!(replay_accept, first_accept);
    assert_eq!(state.invite_accept_calls.load(Ordering::SeqCst), 2);

    for (token, expected) in [
        (
            "expired-invite-token",
            domain::WorkspaceInviteErrorCode::Expired,
        ),
        (
            "revoked-invite-token",
            domain::WorkspaceInviteErrorCode::Revoked,
        ),
        (
            "accepted-invite-token",
            domain::WorkspaceInviteErrorCode::AlreadyAccepted,
        ),
        (
            "unknown-invite-token",
            domain::WorkspaceInviteErrorCode::NotFound,
        ),
    ] {
        let request = domain::WorkspaceInviteAcceptRequest {
            client_id: Uuid::new_v4(),
            command_id: Uuid::new_v4(),
            invite_token: token.to_owned(),
        };
        match client
            .accept_workspace_invite_link(&request, None, &cancel)
            .await
        {
            Err(ClientError::WorkspaceInvite { code, message }) => {
                assert_eq!(code, expected);
                assert!(!message.contains(token));
            }
            other => panic!("expected structured invite error, got {other:?}"),
        }
    }

    let _ = shutdown.send(());
    server.await.expect("server shutdown");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn sign_in_with_apple_is_single_attempt_and_linking_requires_bearer() {
    let state = Arc::new(MockState::default());
    let (endpoint, shutdown, server) = start_server(state.clone()).await;
    let client = client(&endpoint);
    let cancel = tokio_util::sync::CancellationToken::new();

    let cancelled = tokio_util::sync::CancellationToken::new();
    cancelled.cancel();
    let cancelled_request = AppleSignInRequest {
        identity_token: "fixture-identity-token".to_owned(),
        authorization_code: "fixture-authorization-code".to_owned(),
        nonce: "fixture-nonce".to_owned(),
        device_name: "Test Mac".to_owned(),
        platform: DevicePlatform::Macos,
        link_to_authenticated_user: false,
    };
    assert!(matches!(
        client
            .sign_in_with_apple(&cancelled_request, None, &cancelled)
            .await,
        Err(ClientError::Cancelled)
    ));
    assert_eq!(state.apple_sign_in_calls.load(Ordering::SeqCst), 0);

    let invalid = AppleSignInRequest {
        identity_token: "invalid-fixture-identity-token".to_owned(),
        authorization_code: "fixture-authorization-code".to_owned(),
        nonce: "fixture-nonce".to_owned(),
        device_name: "Test Mac".to_owned(),
        platform: DevicePlatform::Macos,
        link_to_authenticated_user: false,
    };
    assert!(matches!(
        client.sign_in_with_apple(&invalid, None, &cancel).await,
        Err(ClientError::Unauthenticated)
    ));
    assert_eq!(state.apple_sign_in_calls.load(Ordering::SeqCst), 1);

    let request = AppleSignInRequest {
        identity_token: "fixture-identity-token".to_owned(),
        authorization_code: "fixture-authorization-code".to_owned(),
        nonce: "fixture-nonce".to_owned(),
        device_name: "Test Mac".to_owned(),
        platform: DevicePlatform::Macos,
        link_to_authenticated_user: false,
    };
    let signed_in = client
        .sign_in_with_apple(&request, None, &cancel)
        .await
        .expect("apple sign in");
    assert!(signed_in.account_created);
    assert!(!signed_in.apple_identity_linked);
    assert_eq!(signed_in.identity.user_id, user_id());
    assert_eq!(signed_in.session.access_token, "fixture-access-token");
    assert_eq!(state.apple_sign_in_calls.load(Ordering::SeqCst), 2);

    let link_request = AppleSignInRequest {
        identity_token: request.identity_token.clone(),
        authorization_code: request.authorization_code.clone(),
        nonce: request.nonce.clone(),
        device_name: request.device_name.clone(),
        platform: request.platform,
        link_to_authenticated_user: true,
    };
    assert!(matches!(
        client
            .sign_in_with_apple(&link_request, None, &cancel)
            .await,
        Err(ClientError::AuthenticationRequired)
    ));
    assert_eq!(state.apple_sign_in_calls.load(Ordering::SeqCst), 2);

    client.set_token(AuthToken::new(TOKEN).unwrap()).await;
    let linked = client
        .sign_in_with_apple(&link_request, None, &cancel)
        .await
        .expect("apple account link");
    assert!(linked.apple_identity_linked);
    assert!(!linked.account_created);
    assert_eq!(state.apple_sign_in_calls.load(Ordering::SeqCst), 3);

    let _ = shutdown.send(());
    server.await.expect("server shutdown");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn plan_depth_snapshot_command_and_report_use_typed_grpc() {
    let state = Arc::new(MockState::default());
    let (endpoint, shutdown, server) = start_server(state).await;
    let client = client(&endpoint);
    client.set_token(AuthToken::new(TOKEN).unwrap()).await;
    let cancel = tokio_util::sync::CancellationToken::new();

    let session = client
        .get_plan_depth_snapshot(project_id(), None, &cancel)
        .await
        .expect("plan depth snapshot");
    assert_eq!(session.actor_role, PlanActorRole::Admin);
    assert_eq!(session.snapshot.project.revision, 7);
    let task = session
        .snapshot
        .tasks
        .first()
        .expect("demo task should exist")
        .clone();

    let input = contract::PlanDepthCommandInput {
        client_id: None,
        request_id: Uuid::new_v4(),
        project_id: project_id(),
        expected_revision: 7,
        command: PlanCommand::SetTaskStatus {
            task_id: task.id,
            status: kshift_core::TaskStatus::Done,
            expected_version: task.version,
        },
    };
    let updated = client
        .execute_plan_depth_command(&input, None, &cancel)
        .await
        .expect("plan depth command");
    assert_eq!(updated.snapshot.project.revision, 8);
    assert_eq!(
        updated.snapshot.tasks[0].status,
        kshift_core::TaskStatus::Done
    );

    let report = client
        .get_plan_depth_report(
            project_id(),
            &kshift_core::ReportRange {
                starts_on: NaiveDate::from_ymd_opt(2026, 11, 1).unwrap(),
                ends_on: NaiveDate::from_ymd_opt(2026, 11, 30).unwrap(),
            },
            NaiveDate::from_ymd_opt(2026, 11, 13).unwrap(),
            None,
            &cancel,
        )
        .await
        .expect("plan depth report");
    assert_eq!(report.source_revision, 7);
    assert!(!report.tasks.is_empty());

    let _ = shutdown.send(());
    server.await.expect("server shutdown");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn cancellation_and_deadline_are_typed() {
    let state = Arc::new(MockState::default());
    *state
        .execute_delay
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner()) = Duration::from_secs(2);
    let (endpoint, shutdown, server) = start_server(state).await;
    let client = client(&endpoint);
    client.set_token(AuthToken::new(TOKEN).unwrap()).await;
    let command = create_task_command("Slow");
    let cancel = tokio_util::sync::CancellationToken::new();
    let cancel_task = tokio::spawn({
        let cancel = cancel.clone();
        async move {
            tokio::time::sleep(Duration::from_millis(50)).await;
            cancel.cancel();
        }
    });
    let error = client
        .execute_command(&command, Some(Duration::from_secs(3)), &cancel)
        .await
        .expect_err("command should cancel");
    assert!(matches!(error, ClientError::Cancelled));
    cancel_task.await.unwrap();

    let deadline_error = client
        .execute_command(
            &command,
            Some(Duration::from_millis(100)),
            &tokio_util::sync::CancellationToken::new(),
        )
        .await
        .expect_err("command should time out");
    assert!(
        matches!(deadline_error, ClientError::DeadlineExceeded),
        "unexpected error: {deadline_error:?}"
    );

    let _ = shutdown.send(());
    server.await.expect("server shutdown");
}

#[tokio::test(flavor = "multi_thread", worker_threads = 2)]
async fn revision_gap_resets_and_refetches_snapshot() {
    let state = Arc::new(MockState::default());
    let (endpoint, shutdown, server) = start_server(state.clone()).await;
    let client = client(&endpoint);
    client.set_token(AuthToken::new(TOKEN).unwrap()).await;
    let cancel = tokio_util::sync::CancellationToken::new();
    let (tx, mut rx) = mpsc::channel(16);
    let watch = tokio::spawn({
        let cancel = cancel.clone();
        async move { client.watch_project(project_id(), None, cancel, tx).await }
    });

    let first = tokio::time::timeout(Duration::from_secs(3), rx.recv())
        .await
        .unwrap()
        .unwrap();
    assert!(
        matches!(first, ClientEvent::Snapshot(ref value) if value.project.current_revision == 5)
    );
    let reset = tokio::time::timeout(Duration::from_secs(3), rx.recv())
        .await
        .unwrap()
        .unwrap();
    assert!(matches!(reset, ClientEvent::ResetRequired(_)));
    let mut saw_snapshot = false;
    let mut saw_change = false;
    for _ in 0..6 {
        let event = tokio::time::timeout(Duration::from_secs(3), rx.recv())
            .await
            .unwrap()
            .expect("watch event");
        match event {
            ClientEvent::Snapshot(value) => {
                assert_eq!(value.project.current_revision, 5);
                saw_snapshot = true;
            }
            ClientEvent::Change(value) => {
                assert_eq!(value.revision, 6);
                saw_change = true;
                break;
            }
            ClientEvent::Reconnecting(_) => {}
            other => panic!("unexpected event: {other:?}"),
        }
    }
    assert!(saw_snapshot && saw_change);
    assert!(state.watch_calls.load(Ordering::SeqCst) >= 2);
    cancel.cancel();
    let _ = tokio::time::timeout(Duration::from_secs(2), watch).await;
    let _ = shutdown.send(());
    server.await.expect("server shutdown");
}
