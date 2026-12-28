use std::path::PathBuf;
use std::sync::atomic::{AtomicU64, Ordering};
use std::sync::Arc;

use chrono::{NaiveDate, TimeZone, Utc};
use contract::v1;
use domain::{
    Change, ChangeEvent, Command, Project, ProjectMember, ProjectRole, ProjectSnapshot, Task,
    Workspace, WorkspaceKind, WorkspaceMember, WorkspaceRole, WorkspaceSnapshot, WorkspaceUser,
};
use tokio::sync::mpsc;
use tokio_stream::wrappers::{ReceiverStream, TcpListenerStream};
use tonic::transport::{Identity, Server, ServerTlsConfig};
use tonic::{Request, Response, Status};
use uuid::Uuid;

const TOKEN: &str = "smoke-token";
const VIEWER_TOKEN: &str = "viewer-token";

fn project_id() -> Uuid {
    Uuid::from_u128(0x11111111_2222_4333_8444_555555555555)
}

fn personal_workspace_id() -> Uuid {
    Uuid::from_u128(0x44444444_4444_4444_8444_444444444441)
}

fn workspace_id() -> Uuid {
    Uuid::from_u128(0x44444444_4444_4444_8444_444444444444)
}

fn workspace_id_for_project() -> Uuid {
    workspace_id()
}

fn user_id() -> Uuid {
    Uuid::from_u128(0xaaaaaaaa_bbbb_4ccc_8ddd_eeeeeeeeeeee)
}

fn now() -> chrono::DateTime<Utc> {
    Utc.with_ymd_and_hms(2026, 11, 13, 0, 0, 0)
        .single()
        .expect("valid timestamp")
}

fn seed_task() -> Task {
    Task {
        id: Uuid::from_u128(0xaaaaaaaa_0000_4000_8000_000000000001),
        project_id: project_id(),
        title: "Windows smoke task".to_owned(),
        description_markdown: "Edit this task through the Windows smoke flow.".to_owned(),
        status: domain::TaskStatus::InProgress,
        priority: domain::TaskPriority::High,
        assignee_ids: vec![user_id()],
        planned_on: NaiveDate::from_ymd_opt(2026, 11, 13).unwrap(),
        starts_on: None,
        due_on: Some(NaiveDate::from_ymd_opt(2026, 11, 20).unwrap()),
        tags: vec!["windows".to_owned()],
        parent_task_id: None,
        dependency_task_ids: Vec::new(),
        version: 1,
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

struct State {
    revision: AtomicU64,
    tasks: std::sync::Mutex<Vec<Task>>,
    plan_task_version: AtomicU64,
    plan_status: std::sync::Mutex<kshift_core::TaskStatus>,
    conflict_on_update: bool,
    delay_ms: u64,
}

#[derive(Clone)]
struct MockService {
    state: Arc<State>,
}

impl MockService {
    async fn apply_delay(&self) {
        if self.state.delay_ms > 0 {
            tokio::time::sleep(std::time::Duration::from_millis(self.state.delay_ms)).await;
        }
    }

    fn snapshot(&self) -> ProjectSnapshot {
        ProjectSnapshot {
            project: Project {
                id: project_id(),
                name: "Kshift smoke".to_owned(),
                time_zone: "Asia/Shanghai".to_owned(),
                current_revision: self.state.revision.load(Ordering::SeqCst),
                workspace_id: Some(workspace_id()),
                created_at: now(),
                updated_at: now(),
            },
            members: vec![ProjectMember {
                user_id: user_id(),
                display_name: "Smoke User".to_owned(),
                role: ProjectRole::Admin,
            }],
            tasks: self
                .state
                .tasks
                .lock()
                .unwrap_or_else(|poisoned| poisoned.into_inner())
                .clone(),
            audit: Vec::new(),
            generated_at: now(),
        }
    }

    fn plan_snapshot(&self) -> kshift_core::PlanDepthSnapshot {
        let snapshot = self.snapshot();
        kshift_core::PlanDepthSnapshot {
            project: kshift_core::PlanProject {
                id: snapshot.project.id.to_string(),
                name: snapshot.project.name,
                revision: snapshot.project.current_revision,
                schema_version: kshift_core::PLAN_SCHEMA_VERSION,
                time_zone: snapshot.project.time_zone,
            },
            people: vec![kshift_core::Person {
                id: user_id().to_string(),
                name: "Smoke User".to_owned(),
                initials: "SU".to_owned(),
                color_hex: "#2F7CF6".to_owned(),
            }],
            tasks: vec![kshift_core::PlanTask {
                id: "e0000000-0000-4000-8000-000000000001".to_owned(),
                project_id: project_id().to_string(),
                parent_id: None,
                title: "R3 smoke task".to_owned(),
                description_markdown: "Typed FFI smoke".to_owned(),
                status: *self
                    .state
                    .plan_status
                    .lock()
                    .unwrap_or_else(|poisoned| poisoned.into_inner()),
                priority: kshift_core::TaskPriority::Medium,
                assignee_id: Some(user_id().to_string()),
                assignee_ids: vec![user_id().to_string()],
                starts_on: NaiveDate::from_ymd_opt(2026, 11, 13).unwrap(),
                due_on: NaiveDate::from_ymd_opt(2026, 11, 14).unwrap(),
                estimate_minutes: 60,
                position: 0,
                version: self.state.plan_task_version.load(Ordering::SeqCst),
                completed_at: None,
                starts_on_is_fallback: false,
                due_on_is_fallback: false,
            }],
            dependencies: Vec::new(),
            reschedules: Vec::new(),
            attachments: Vec::new(),
            attachment_links: Vec::new(),
            history: Vec::new(),
        }
    }
}

#[tonic::async_trait]
impl contract::KshiftService for MockService {
    async fn list_projects(
        &self,
        request: Request<v1::ListProjectsRequest>,
    ) -> Result<Response<v1::ListProjectsResponse>, Status> {
        authorize(&request)?;
        let request = request.into_inner();
        if let Some(workspace_id) = request.workspace_id.as_deref() {
            let workspace_id = Uuid::parse_str(workspace_id)
                .map_err(|_| Status::invalid_argument("workspace_id must be a UUID"))?;
            if workspace_id != workspace_id_for_project() {
                self.apply_delay().await;
                return Ok(Response::new(v1::ListProjectsResponse {
                    projects: Vec::new(),
                    access: Vec::new(),
                }));
            }
        }
        self.apply_delay().await;
        let project = self.snapshot().project;
        Ok(Response::new(v1::ListProjectsResponse {
            projects: vec![contract::project_to_proto(&project)],
            access: vec![v1::ProjectAccess {
                project_id: project.id.to_string(),
                role: v1::ProjectRole::Admin as i32,
            }],
        }))
    }

    async fn list_workspaces(
        &self,
        request: Request<v1::ListWorkspacesRequest>,
    ) -> Result<Response<v1::ListWorkspacesResponse>, Status> {
        authorize(&request)?;
        self.apply_delay().await;
        let personal = Workspace {
            id: personal_workspace_id(),
            name: "个人空间".to_owned(),
            kind: WorkspaceKind::Personal,
            color_hex: "#0A84FF".to_owned(),
            version: 1,
            created_at: now(),
            updated_at: now(),
        };
        let team = Workspace {
            id: workspace_id(),
            name: "Fixture Workspace".to_owned(),
            kind: WorkspaceKind::Team,
            color_hex: "#5E5CE6".to_owned(),
            version: 2,
            created_at: now(),
            updated_at: now(),
        };
        Ok(Response::new(v1::ListWorkspacesResponse {
            workspaces: vec![
                contract::workspace_to_proto(&personal),
                contract::workspace_to_proto(&team),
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
        let requested = Uuid::parse_str(&request.into_inner().workspace_id)
            .map_err(|_| Status::invalid_argument("workspace_id must be a UUID"))?;
        if requested != personal_workspace_id() && requested != workspace_id() {
            return Err(Status::permission_denied("workspace access denied"));
        }
        self.apply_delay().await;
        let team = requested == workspace_id();
        let workspace = Workspace {
            id: requested,
            name: if team {
                "Fixture Workspace".to_owned()
            } else {
                "个人空间".to_owned()
            },
            kind: if team {
                WorkspaceKind::Team
            } else {
                WorkspaceKind::Personal
            },
            color_hex: if team { "#5E5CE6" } else { "#0A84FF" }.to_owned(),
            version: if team { 2 } else { 1 },
            created_at: now(),
            updated_at: now(),
        };
        let snapshot = WorkspaceSnapshot {
            schema_version: domain::WORKSPACE_SNAPSHOT_SCHEMA_VERSION,
            workspace,
            actor_role: if team {
                WorkspaceRole::Admin
            } else {
                WorkspaceRole::Owner
            },
            users: vec![WorkspaceUser {
                id: user_id(),
                display_name: "Smoke User".to_owned(),
            }],
            members: vec![WorkspaceMember {
                user_id: user_id(),
                role: if team {
                    WorkspaceRole::Admin
                } else {
                    WorkspaceRole::Owner
                },
            }],
            generated_at: now(),
        };
        Ok(Response::new(contract::workspace_snapshot_to_proto(
            &snapshot,
        )))
    }

    async fn search_workspace_member_candidates(
        &self,
        request: Request<v1::SearchWorkspaceMemberCandidatesRequest>,
    ) -> Result<Response<v1::SearchWorkspaceMemberCandidatesResponse>, Status> {
        authorize(&request)?;
        let request = request.into_inner();
        let requested = Uuid::parse_str(&request.workspace_id)
            .map_err(|_| Status::invalid_argument("workspace_id must be a UUID"))?;
        if requested == personal_workspace_id() {
            return Err(Status::failed_precondition(
                "personal workspace does not support member candidates",
            ));
        }
        if requested != workspace_id() {
            return Err(Status::permission_denied("workspace access denied"));
        }
        self.apply_delay().await;
        Ok(Response::new(v1::SearchWorkspaceMemberCandidatesResponse {
            candidates: Vec::new(),
        }))
    }

    async fn execute_workspace_command(
        &self,
        request: Request<v1::ExecuteWorkspaceCommandRequest>,
    ) -> Result<Response<v1::ExecuteWorkspaceCommandResponse>, Status> {
        authorize(&request)?;
        Err(Status::unimplemented(
            "mock server does not implement Workspace writes",
        ))
    }

    async fn create_workspace_invite_link(
        &self,
        request: Request<v1::CreateWorkspaceInviteLinkRequest>,
    ) -> Result<Response<v1::CreateWorkspaceInviteLinkResponse>, Status> {
        authorize(&request)?;
        let request = request.into_inner();
        let parsed = contract::workspace_invite_create_request_from_proto(request)
            .map_err(|error| error.to_status())?;
        if parsed.workspace_id == personal_workspace_id() {
            return Err(Status::failed_precondition(
                "personal workspace does not support invitations",
            ));
        }
        if parsed.workspace_id != workspace_id() {
            return Err(Status::permission_denied("workspace access denied"));
        }
        self.apply_delay().await;
        let created_at = now();
        let invite_id = format!("invite-{}", parsed.command_id);
        let token = format!("fixture-invite-{}", parsed.command_id);
        let invite = v1::WorkspaceInviteLink {
            id: invite_id,
            workspace_id: parsed.workspace_id.to_string(),
            role: contract::workspace_role_to_proto(parsed.role) as i32,
            status: v1::WorkspaceInviteStatus::Pending as i32,
            created_by: user_id().to_string(),
            created_at: Some(prost_types::Timestamp {
                seconds: created_at.timestamp(),
                nanos: 0,
            }),
            expires_at: Some(prost_types::Timestamp {
                seconds: (created_at + chrono::Duration::days(7)).timestamp(),
                nanos: 0,
            }),
            revoked_at: None,
            accepted_at: None,
            accepted_by: None,
        };
        Ok(Response::new(v1::CreateWorkspaceInviteLinkResponse {
            invite: Some(invite),
            invite_url: format!("https://kshift.invalid/workspace-invite/{token}"),
            workspace_version: parsed.expected_workspace_version + 1,
        }))
    }

    async fn list_workspace_invite_links(
        &self,
        request: Request<v1::ListWorkspaceInviteLinksRequest>,
    ) -> Result<Response<v1::ListWorkspaceInviteLinksResponse>, Status> {
        authorize(&request)?;
        let requested = Uuid::parse_str(&request.into_inner().workspace_id)
            .map_err(|_| Status::invalid_argument("workspace_id must be a UUID"))?;
        if requested == personal_workspace_id() {
            return Err(Status::failed_precondition(
                "personal workspace does not support invitations",
            ));
        }
        if requested != workspace_id() {
            return Err(Status::permission_denied("workspace access denied"));
        }
        self.apply_delay().await;
        let created_at = now();
        let pending = v1::WorkspaceInviteLink {
            id: "invite-mock-pending".to_owned(),
            workspace_id: requested.to_string(),
            role: v1::WorkspaceRole::Member as i32,
            status: v1::WorkspaceInviteStatus::Pending as i32,
            created_by: user_id().to_string(),
            created_at: Some(prost_types::Timestamp {
                seconds: created_at.timestamp(),
                nanos: 0,
            }),
            expires_at: Some(prost_types::Timestamp {
                seconds: (created_at + chrono::Duration::days(7)).timestamp(),
                nanos: 0,
            }),
            revoked_at: None,
            accepted_at: None,
            accepted_by: None,
        };
        let expired = v1::WorkspaceInviteLink {
            id: "invite-mock-expired".to_owned(),
            status: v1::WorkspaceInviteStatus::Expired as i32,
            created_at: Some(prost_types::Timestamp {
                seconds: (created_at - chrono::Duration::days(10)).timestamp(),
                nanos: 0,
            }),
            expires_at: Some(prost_types::Timestamp {
                seconds: (created_at - chrono::Duration::days(3)).timestamp(),
                nanos: 0,
            }),
            ..pending.clone()
        };
        Ok(Response::new(v1::ListWorkspaceInviteLinksResponse {
            invites: vec![pending, expired],
        }))
    }

    async fn revoke_workspace_invite_link(
        &self,
        request: Request<v1::RevokeWorkspaceInviteLinkRequest>,
    ) -> Result<Response<v1::RevokeWorkspaceInviteLinkResponse>, Status> {
        authorize(&request)?;
        let parsed = contract::workspace_invite_revoke_request_from_proto(request.into_inner())
            .map_err(|error| error.to_status())?;
        if parsed.workspace_id == personal_workspace_id() {
            return Err(Status::failed_precondition(
                "personal workspace does not support invitations",
            ));
        }
        if parsed.workspace_id != workspace_id() {
            return Err(Status::permission_denied("workspace access denied"));
        }
        self.apply_delay().await;
        let created_at = now();
        Ok(Response::new(v1::RevokeWorkspaceInviteLinkResponse {
            invite: Some(v1::WorkspaceInviteLink {
                id: parsed.invite_link_id,
                workspace_id: parsed.workspace_id.to_string(),
                role: v1::WorkspaceRole::Member as i32,
                status: v1::WorkspaceInviteStatus::Revoked as i32,
                created_by: user_id().to_string(),
                created_at: Some(prost_types::Timestamp {
                    seconds: created_at.timestamp(),
                    nanos: 0,
                }),
                expires_at: Some(prost_types::Timestamp {
                    seconds: (created_at + chrono::Duration::days(7)).timestamp(),
                    nanos: 0,
                }),
                revoked_at: Some(prost_types::Timestamp {
                    seconds: created_at.timestamp(),
                    nanos: 0,
                }),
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
        self.apply_delay().await;
        if parsed.invite_token.contains("expired") {
            return Err(contract::ApiError::WorkspaceInvite {
                code: domain::WorkspaceInviteErrorCode::Expired,
                message: "workspace invite has expired".to_owned(),
                workspace_id: None,
            }
            .to_status());
        }
        if parsed.invite_token.contains("revoked") {
            return Err(contract::ApiError::WorkspaceInvite {
                code: domain::WorkspaceInviteErrorCode::Revoked,
                message: "workspace invite was revoked".to_owned(),
                workspace_id: None,
            }
            .to_status());
        }
        if parsed.invite_token.contains("accepted") {
            return Err(contract::ApiError::WorkspaceInvite {
                code: domain::WorkspaceInviteErrorCode::AlreadyAccepted,
                message: "workspace invite was already accepted".to_owned(),
                workspace_id: None,
            }
            .to_status());
        }
        if !parsed.invite_token.starts_with("fixture-invite-") {
            return Err(contract::ApiError::WorkspaceInvite {
                code: domain::WorkspaceInviteErrorCode::NotFound,
                message: "workspace invite not found".to_owned(),
                workspace_id: None,
            }
            .to_status());
        }
        let workspace = Workspace {
            id: workspace_id(),
            name: "Fixture Workspace".to_owned(),
            kind: WorkspaceKind::Team,
            color_hex: "#5E5CE6".to_owned(),
            version: 3,
            created_at: now(),
            updated_at: now(),
        };
        Ok(Response::new(v1::AcceptWorkspaceInviteLinkResponse {
            workspace_id: workspace.id.to_string(),
            workspace: Some(contract::workspace_to_proto(&workspace)),
            member: Some(v1::WorkspaceMember {
                user_id: user_id().to_string(),
                role: v1::WorkspaceRole::Member as i32,
            }),
            invite_link_id: "invite-mock-pending".to_owned(),
            workspace_version: workspace.version,
        }))
    }

    async fn get_project_snapshot(
        &self,
        request: Request<v1::GetProjectSnapshotRequest>,
    ) -> Result<Response<v1::GetProjectSnapshotResponse>, Status> {
        let is_viewer = authorize(&request)?;
        if is_viewer {
            return Err(Status::permission_denied("project access denied"));
        }
        self.apply_delay().await;
        let requested = Uuid::parse_str(&request.into_inner().project_id)
            .map_err(|_| Status::invalid_argument("project_id must be a UUID"))?;
        if requested != project_id() {
            return Err(Status::not_found("project not found"));
        }
        Ok(Response::new(contract::project_snapshot_to_proto(
            &self.snapshot(),
        )))
    }

    async fn get_project_overview(
        &self,
        request: Request<v1::GetProjectOverviewRequest>,
    ) -> Result<Response<v1::GetProjectOverviewResponse>, Status> {
        let is_viewer = authorize(&request)?;
        if is_viewer {
            return Err(Status::permission_denied("project access denied"));
        }
        self.apply_delay().await;
        let requested = Uuid::parse_str(&request.into_inner().project_id)
            .map_err(|_| Status::invalid_argument("project_id must be a UUID"))?;
        if requested != project_id() {
            return Err(Status::not_found("project not found"));
        }
        let overview = kshift_core::project_overview(&self.snapshot());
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
        let is_viewer = authorize(&request)?;
        if is_viewer {
            return Err(Status::permission_denied("project access denied"));
        }
        self.apply_delay().await;
        let request = request.into_inner();
        let requested = Uuid::parse_str(&request.project_id)
            .map_err(|_| Status::invalid_argument("project_id must be a UUID"))?;
        let task_id = Uuid::parse_str(&request.task_id)
            .map_err(|_| Status::invalid_argument("task_id must be a UUID"))?;
        if requested != project_id() {
            return Err(Status::not_found("project not found"));
        }
        let snapshot = self.snapshot();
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
        let is_viewer = authorize(&request)?;
        if is_viewer {
            return Err(Status::permission_denied("project access denied"));
        }
        self.apply_delay().await;
        let request = request.into_inner();
        let requested = Uuid::parse_str(&request.project_id)
            .map_err(|_| Status::invalid_argument("project_id must be a UUID"))?;
        let task_id = Uuid::parse_str(&request.task_id)
            .map_err(|_| Status::invalid_argument("task_id must be a UUID"))?;
        if requested != project_id() {
            return Err(Status::not_found("project not found"));
        }
        let history = kshift_core::task_history(&self.snapshot(), task_id)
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
        let request = request.into_inner();
        let parsed =
            contract::parse_execute_command(&request).map_err(|error| error.to_status())?;
        let task = match parsed.envelope.command {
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
            } => Task {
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
            Command::UpdateTask {
                task_id,
                expected_entity_version,
                patch,
            } => {
                let mut tasks = self
                    .state
                    .tasks
                    .lock()
                    .unwrap_or_else(|poisoned| poisoned.into_inner());
                let index = tasks
                    .iter()
                    .position(|task| task.id == task_id)
                    .ok_or_else(|| Status::not_found("task not found"))?;
                let current = tasks[index].clone();
                if self.state.conflict_on_update || expected_entity_version != current.version {
                    return Err(contract::ApiError::Conflict {
                        current_revision: Some(self.state.revision.load(Ordering::SeqCst) + 1),
                        entity_id: Some(task_id),
                        current_entity_version: Some(current.version + 1),
                    }
                    .to_status());
                }
                let updated = domain::update_task(&current, &patch, user_id())
                    .map_err(contract::ApiError::from)
                    .map_err(|error| error.to_status())?;
                tasks[index] = updated.clone();
                updated
            }
            Command::CreateProject { .. }
            | Command::AddProjectMember { .. }
            | Command::DeleteTask { .. }
            | Command::BatchUpdateTasks { .. } => {
                return Err(Status::invalid_argument(
                    "smoke server only accepts create_task and update_task",
                ));
            }
        };
        let revision = self.state.revision.fetch_add(1, Ordering::SeqCst) + 1;
        let event = ChangeEvent {
            project_id: project_id(),
            revision,
            schema_version: domain::SCHEMA_VERSION,
            command_id: parsed.envelope.command_id,
            occurred_at: now(),
            changes: vec![if task.version == 1 {
                Change::TaskCreated { task }
            } else {
                Change::TaskUpdated { task }
            }],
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
            snapshot: Some(contract::plan_depth_snapshot_to_proto(
                &self.plan_snapshot(),
            )),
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
        let mut store = kshift_core::PlanDepthStore::new(self.plan_snapshot())
            .map_err(|error| Status::failed_precondition(error.to_string()))?;
        let response = store.execute(&kshift_core::PlanCommandEnvelope {
            request_id: input.request_id.to_string(),
            project_id: input.project_id,
            expected_revision: input.expected_revision,
            actor_id: user_id().to_string(),
            actor_role: kshift_core::PlanActorRole::Admin,
            command: input.command,
        });
        if let Some(error) = response.error {
            return Err(contract::plan_error_to_api(error).to_status());
        }
        let task = response
            .snapshot
            .tasks
            .first()
            .ok_or_else(|| Status::internal("R3 smoke task disappeared"))?;
        self.state
            .revision
            .store(response.snapshot.project.revision, Ordering::SeqCst);
        self.state
            .plan_task_version
            .store(task.version, Ordering::SeqCst);
        *self
            .state
            .plan_status
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner()) = task.status;
        Ok(Response::new(contract::plan_command_response_to_proto(
            &response,
            kshift_core::PlanActorRole::Admin,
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
        let requested = Uuid::parse_str(&request.project_id)
            .map_err(|_| Status::invalid_argument("project_id must be a UUID"))?;
        if requested != project_id() {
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
        let report = kshift_core::PlanDepthStore::new(self.plan_snapshot())
            .and_then(|store| store.report(&range, today))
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
        let project = Uuid::parse_str(&request.project_id)
            .map_err(|_| Status::invalid_argument("project_id must be a UUID"))?;
        if project != project_id() {
            return Err(Status::not_found("project not found"));
        }
        let (tx, rx) = mpsc::channel(4);
        let state = self.state.clone();
        tokio::spawn(async move {
            loop {
                let heartbeat = v1::WatchProjectChangesResponse {
                    payload: Some(v1::watch_project_changes_response::Payload::Heartbeat(
                        v1::Heartbeat {
                            project_revision: state.revision.load(Ordering::SeqCst),
                            sent_at: Some(prost_types::Timestamp {
                                seconds: now().timestamp(),
                                nanos: 0,
                            }),
                        },
                    )),
                };
                if tx.send(Ok(heartbeat)).await.is_err() {
                    break;
                }
                tokio::time::sleep(std::time::Duration::from_secs(15)).await;
            }
        });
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
        self.apply_delay().await;
        if value.identity_token.is_empty()
            || value.authorization_code.is_empty()
            || value.nonce.is_empty()
        {
            return Err(Status::invalid_argument(
                "apple identity token, authorization code, and nonce are required",
            ));
        }
        if value.identity_token.contains("invalid") {
            return Err(Status::unauthenticated("apple assertion is invalid"));
        }
        let issued_at_ms = now().timestamp_millis();
        Ok(Response::new(contract::sync::v1::SignInWithAppleResponse {
            session: Some(contract::sync::v1::SessionCredentials {
                access_token: "mock-access-token".to_owned(),
                refresh_token: "mock-refresh-token".to_owned(),
                access_expires_at_unix_ms: issued_at_ms + 15 * 60 * 1000,
                refresh_expires_at_unix_ms: issued_at_ms + 30 * 24 * 60 * 60 * 1000,
                session_id: "mock-session-001".to_owned(),
                device_id: "mock-device-001".to_owned(),
            }),
            identity: Some(contract::sync::v1::Identity {
                user_id: user_id().to_string(),
                display_name: "Smoke User".to_owned(),
            }),
            account_created: !link,
            apple_identity_linked: link,
        }))
    }
}

#[allow(clippy::result_large_err)]
fn authorize<T>(request: &Request<T>) -> Result<bool, Status> {
    let token = request
        .metadata()
        .get("authorization")
        .and_then(|value| value.to_str().ok())
        .and_then(|value| value.strip_prefix("Bearer "));
    if token == Some(TOKEN) {
        Ok(false)
    } else if token == Some(VIEWER_TOKEN) {
        Ok(true)
    } else {
        Err(Status::unauthenticated("missing smoke token"))
    }
}

fn arg_value(args: &[String], name: &str) -> Result<String, String> {
    let position = args
        .iter()
        .position(|value| value == name)
        .ok_or_else(|| format!("missing {name}"))?;
    args.get(position + 1)
        .cloned()
        .ok_or_else(|| format!("missing value for {name}"))
}

#[tokio::main]
async fn main() -> Result<(), Box<dyn std::error::Error>> {
    let args: Vec<String> = std::env::args().collect();
    let cert = PathBuf::from(arg_value(&args, "--cert")?);
    let key = PathBuf::from(arg_value(&args, "--key")?);
    let ready_file = PathBuf::from(arg_value(&args, "--ready-file")?);
    let listener = tokio::net::TcpListener::bind("127.0.0.1:0").await?;
    let address = listener.local_addr()?;
    let delay_ms = args
        .iter()
        .position(|arg| arg == "--delay-ms")
        .and_then(|index| args.get(index + 1))
        .map(|value| value.parse::<u64>())
        .transpose()?
        .unwrap_or(0);
    let state = Arc::new(State {
        revision: AtomicU64::new(1),
        tasks: std::sync::Mutex::new(vec![seed_task()]),
        plan_task_version: AtomicU64::new(1),
        plan_status: std::sync::Mutex::new(kshift_core::TaskStatus::Todo),
        conflict_on_update: args.iter().any(|arg| arg == "--conflict-on-update"),
        delay_ms,
    });
    let service = MockService { state };
    std::fs::write(
        &ready_file,
        format!("https://localhost:{}\n", address.port()),
    )?;
    println!(
        "KSHIFT_MOCK_SERVER_READY https://localhost:{}",
        address.port()
    );
    Server::builder()
        .tls_config(ServerTlsConfig::new().identity(Identity::from_pem(
            std::fs::read(cert)?,
            std::fs::read(key)?,
        )))?
        .add_service(contract::KshiftServiceServer::new(service.clone()))
        .add_service(contract::KshiftSyncServiceServer::new(service))
        .serve_with_incoming_shutdown(TcpListenerStream::new(listener), async {
            let _ = tokio::signal::ctrl_c().await;
        })
        .await?;
    Ok(())
}
