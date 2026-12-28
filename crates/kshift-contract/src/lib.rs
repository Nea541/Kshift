//! Shared protobuf contract and wire/domain conversions.

mod attachment;
mod capability;
mod command_json;
mod github_write;
mod mcp_resource;
pub mod pipeline;
mod plan_depth;
pub mod workflow;

pub use attachment::{
    attachment_get_availability, validate_attachment_add, AttachmentAddRequest,
    AttachmentAddResponse, AttachmentContractError, AttachmentGetAvailability, AttachmentMetadata,
    ATTACHMENT_STORAGE_MAX_BYTES, MAX_ATTACHMENT_FILENAME_CHARS, MAX_ATTACHMENT_MEDIA_TYPE_BYTES,
};
pub use command_json::{
    change_event_value, command_outcome_value, parse_capability_command_json, parse_command_json,
    parse_task_update_json, parse_workspace_command_json, parse_workspace_invite_accept_json,
    parse_workspace_invite_create_json, parse_workspace_invite_revoke_json,
    ParsedCapabilityCommand, ParsedTaskUpdate,
};

pub use capability::{
    capability_catalog, capability_catalog_json, compact_capability_catalog_json, Capability,
    CapabilityBindings, CapabilityCatalog, CapabilityEffect, CapabilityExposure, CapabilityStatus,
    ExposureState, KnownGap, CAPABILITY_CATALOG_JSON,
};

pub use github_write::{
    mutation_kind_to_proto, mutation_to_proto, operation_error_to_proto, operation_state_to_proto,
    operation_to_proto, parse_github_mutation,
};
pub use mcp_resource::{
    fixed_mcp_resource, mcp_resource_bindings, template_mcp_resource, McpResourceBinding,
    MCP_RESOURCE_BINDINGS,
};
pub use plan_depth::{
    parse_execute_plan_depth_command, plan_actor_role_from_proto, plan_actor_role_to_proto,
    plan_command_response_to_proto, plan_depth_command_to_proto, plan_depth_snapshot_from_proto,
    plan_depth_snapshot_to_proto, plan_error_to_api, plan_report_from_proto, plan_report_to_proto,
    PlanDepthCommandInput,
};

use std::collections::HashSet;

use chrono::{DateTime, NaiveDate, Utc};
use domain::{
    Change, ChangeEvent, Command, CommandEnvelope, DomainError, Maybe, ProjectAuditEntry,
    ProjectMember, ProjectRole, ProjectSnapshot, ResetReason, Task, TaskMutation, TaskPatch,
    TaskPriority, TaskRepeatRule, TaskStatus, TaskTimeBlock, Workspace, WorkspaceCommand,
    WorkspaceCommandEnvelope, WorkspaceCommandResult, WorkspaceInviteAcceptRequest,
    WorkspaceInviteAcceptResult, WorkspaceInviteCreateRequest, WorkspaceInviteCreateResult,
    WorkspaceInviteErrorCode, WorkspaceInviteLink, WorkspaceInviteRevokeRequest,
    WorkspaceInviteRevokeResult, WorkspaceInviteStatus, WorkspaceKind, WorkspaceMember,
    WorkspaceRole, WorkspaceSnapshot,
};
use kshift_core::{TaskHistoryProjection, TaskSummaryProjection};
use prost::Message;
use sha2::{Digest, Sha256};
use thiserror::Error;
use tonic::{Code, Status};
use uuid::Uuid;

/// Maximum encoded size of one unary request.
pub const MAX_UNARY_REQUEST_BYTES: usize = 1_048_576;
/// Maximum encoded size of one unary response or project snapshot.
pub const MAX_UNARY_RESPONSE_BYTES: usize = 16_777_216;
/// Maximum encoded size of one project change event.
pub const MAX_EVENT_BYTES: usize = 262_144;
/// Maximum size of one attachment returned to a client.
pub const MAX_ATTACHMENT_BYTES: usize = 268_435_456;

#[allow(clippy::all)]
pub mod v1 {
    tonic::include_proto!("kshift.v1");
}

pub mod sync {
    #[allow(clippy::all)]
    pub mod v1 {
        tonic::include_proto!("kshift.sync.v1");
    }
}

pub use sync::v1::kshift_sync_service_client::KshiftSyncServiceClient;
pub use sync::v1::kshift_sync_service_server::{KshiftSyncService, KshiftSyncServiceServer};
pub use v1::git_hub_service_client::GitHubServiceClient;
pub use v1::git_hub_service_server::{GitHubService, GitHubServiceServer};
pub use v1::kshift_service_client::KshiftServiceClient;
pub use v1::kshift_service_server::{KshiftService, KshiftServiceServer};

#[derive(Clone, Debug, Error)]
pub enum ApiError {
    #[error("{0}")]
    InvalidArgument(String),
    #[error("authentication is required")]
    Unauthenticated,
    #[error("permission denied")]
    PermissionDenied,
    #[error("{0}")]
    NotFound(String),
    #[error("revision or entity version conflict")]
    Conflict {
        current_revision: Option<u64>,
        entity_id: Option<Uuid>,
        current_entity_version: Option<u64>,
    },
    #[error("client must fetch a new snapshot")]
    ResetRequired {
        current_revision: u64,
        minimum_retained_revision: u64,
        reason: ResetReason,
    },
    #[error("{0}")]
    AlreadyExists(String),
    #[error("workspace version conflict")]
    WorkspaceConflict {
        workspace_id: Uuid,
        current_workspace_version: u64,
    },
    #[error("{message}")]
    WorkspaceInvite {
        code: WorkspaceInviteErrorCode,
        message: String,
        workspace_id: Option<Uuid>,
    },
    #[error("{0}")]
    ResourceExhausted(String),
    #[error("{0}")]
    FailedPrecondition(String),
    #[error("{0}")]
    Unavailable(String),
    #[error("{0}")]
    Unsupported(String),
    #[error("request deadline exceeded")]
    DeadlineExceeded,
    #[error("request cancelled")]
    Cancelled,
    #[error("internal server error")]
    Internal,
}

impl From<DomainError> for ApiError {
    fn from(value: DomainError) -> Self {
        match value {
            DomainError::Validation(message) => Self::InvalidArgument(message),
            DomainError::NotFound(message) => Self::NotFound(message),
            DomainError::PermissionDenied => Self::PermissionDenied,
            DomainError::Conflict {
                current_revision,
                entity_id,
                current_entity_version,
            } => Self::Conflict {
                current_revision,
                entity_id,
                current_entity_version,
            },
            DomainError::ResetRequired {
                current_revision,
                minimum_retained_revision,
                reason,
            } => Self::ResetRequired {
                current_revision,
                minimum_retained_revision,
                reason,
            },
            DomainError::AlreadyExists(message) => Self::AlreadyExists(message),
            DomainError::FailedPrecondition(message) => Self::FailedPrecondition(message),
            DomainError::WorkspaceConflict {
                workspace_id,
                current_workspace_version,
            } => Self::WorkspaceConflict {
                workspace_id,
                current_workspace_version,
            },
            DomainError::Unsupported(message) => Self::Unsupported(message),
        }
    }
}

impl ApiError {
    pub fn to_status(&self) -> Status {
        let code = match self {
            Self::InvalidArgument(_) => Code::InvalidArgument,
            Self::Unauthenticated => Code::Unauthenticated,
            Self::PermissionDenied => Code::PermissionDenied,
            Self::NotFound(_) => Code::NotFound,
            Self::Conflict { .. } | Self::WorkspaceConflict { .. } => Code::Aborted,
            Self::WorkspaceInvite { code, .. } => match code {
                WorkspaceInviteErrorCode::NotFound
                | WorkspaceInviteErrorCode::WorkspaceNotFound => Code::NotFound,
                WorkspaceInviteErrorCode::Expired | WorkspaceInviteErrorCode::Revoked => {
                    Code::FailedPrecondition
                }
                WorkspaceInviteErrorCode::AlreadyAccepted => Code::AlreadyExists,
                WorkspaceInviteErrorCode::RoleForbidden => Code::PermissionDenied,
            },
            Self::ResetRequired { .. } => Code::FailedPrecondition,
            Self::AlreadyExists(_) => Code::AlreadyExists,
            Self::ResourceExhausted(_) => Code::ResourceExhausted,
            Self::FailedPrecondition(_) | Self::Unsupported(_) => Code::FailedPrecondition,
            Self::Unavailable(_) => Code::Unavailable,
            Self::DeadlineExceeded => Code::DeadlineExceeded,
            Self::Cancelled => Code::Cancelled,
            Self::Internal => Code::Internal,
        };

        let (
            error_code,
            message,
            current_revision,
            entity_id,
            current_entity_version,
            minimum_retained_revision,
            workspace_id,
            current_workspace_version,
        ) = match self {
            Self::InvalidArgument(message) => (
                v1::ErrorCode::InvalidInput,
                message.clone(),
                None,
                None,
                None,
                None,
                None,
                None,
            ),
            Self::Unauthenticated => (
                v1::ErrorCode::AuthRequired,
                "authentication is required".to_owned(),
                None,
                None,
                None,
                None,
                None,
                None,
            ),
            Self::PermissionDenied => (
                v1::ErrorCode::Forbidden,
                "permission denied".to_owned(),
                None,
                None,
                None,
                None,
                None,
                None,
            ),
            Self::NotFound(message) => (
                v1::ErrorCode::InvalidState,
                message.clone(),
                None,
                None,
                None,
                None,
                None,
                None,
            ),
            Self::Conflict {
                current_revision,
                entity_id,
                current_entity_version,
            } => (
                v1::ErrorCode::Conflict,
                "revision or entity version conflict".to_owned(),
                *current_revision,
                entity_id.map(|value| value.to_string()),
                *current_entity_version,
                None,
                None,
                None,
            ),
            Self::WorkspaceConflict {
                workspace_id,
                current_workspace_version,
            } => (
                v1::ErrorCode::Conflict,
                "workspace version conflict".to_owned(),
                None,
                None,
                None,
                None,
                Some(workspace_id.to_string()),
                Some(*current_workspace_version),
            ),
            Self::WorkspaceInvite {
                code,
                message,
                workspace_id,
            } => {
                let error_code = match code {
                    WorkspaceInviteErrorCode::NotFound
                    | WorkspaceInviteErrorCode::WorkspaceNotFound => v1::ErrorCode::InvalidState,
                    WorkspaceInviteErrorCode::Expired | WorkspaceInviteErrorCode::Revoked => {
                        v1::ErrorCode::FailedPrecondition
                    }
                    WorkspaceInviteErrorCode::AlreadyAccepted => v1::ErrorCode::AlreadyExists,
                    WorkspaceInviteErrorCode::RoleForbidden => v1::ErrorCode::Forbidden,
                };
                (
                    error_code,
                    message.clone(),
                    None,
                    None,
                    None,
                    None,
                    workspace_id.map(|value| value.to_string()),
                    None,
                )
            }
            Self::ResetRequired {
                current_revision,
                minimum_retained_revision,
                reason: _,
            } => (
                v1::ErrorCode::ResetRequired,
                "client must fetch a new snapshot".to_owned(),
                Some(*current_revision),
                None,
                None,
                Some(*minimum_retained_revision),
                None,
                None,
            ),
            Self::AlreadyExists(message) => (
                v1::ErrorCode::AlreadyExists,
                message.clone(),
                None,
                None,
                None,
                None,
                None,
                None,
            ),
            Self::ResourceExhausted(message) => (
                v1::ErrorCode::LimitExceeded,
                message.clone(),
                None,
                None,
                None,
                None,
                None,
                None,
            ),
            Self::FailedPrecondition(message) | Self::Unsupported(message) => (
                v1::ErrorCode::FailedPrecondition,
                message.clone(),
                None,
                None,
                None,
                None,
                None,
                None,
            ),
            Self::Unavailable(message) => (
                v1::ErrorCode::Internal,
                message.clone(),
                None,
                None,
                None,
                None,
                None,
                None,
            ),
            Self::DeadlineExceeded => (
                v1::ErrorCode::Internal,
                "request deadline exceeded".to_owned(),
                None,
                None,
                None,
                None,
                None,
                None,
            ),
            Self::Cancelled => (
                v1::ErrorCode::Internal,
                "request cancelled".to_owned(),
                None,
                None,
                None,
                None,
                None,
                None,
            ),
            Self::Internal => (
                v1::ErrorCode::Internal,
                "internal server error".to_owned(),
                None,
                None,
                None,
                None,
                None,
                None,
            ),
        };

        let workspace_invite_error = match self {
            Self::WorkspaceInvite { code, .. } => {
                Some(workspace_invite_error_code_to_proto(*code) as i32)
            }
            _ => None,
        };
        let detail = v1::ErrorDetail {
            code: error_code as i32,
            message: message.clone(),
            request_id: String::new(),
            project_id: String::new(),
            entity_id: entity_id.unwrap_or_default(),
            current_project_revision: current_revision,
            current_entity_version,
            minimum_retained_revision,
            workspace_id,
            current_workspace_version,
            workspace_invite_error,
        };

        Status::with_details(code, message, detail.encode_to_vec().into())
    }
}

pub fn error_detail(status: &Status) -> Result<v1::ErrorDetail, prost::DecodeError> {
    v1::ErrorDetail::decode(status.details())
}

#[derive(Clone, Debug)]
pub struct ParsedCommand {
    pub envelope: CommandEnvelope,
    pub request_digest: Vec<u8>,
}

/// One validated Workspace command plus its canonical normalized digest.
#[derive(Clone, Debug)]
pub struct ParsedWorkspaceCommand {
    pub envelope: WorkspaceCommandEnvelope,
    pub request_digest: Vec<u8>,
}

pub fn parse_execute_command(
    request: &v1::ExecuteCommandRequest,
) -> Result<ParsedCommand, ApiError> {
    let request_digest = Sha256::digest(request.encode_to_vec()).to_vec();
    let envelope = request
        .command
        .as_ref()
        .ok_or_else(|| ApiError::InvalidArgument("command envelope is required".to_owned()))?;
    let client_id = parse_uuid(&envelope.client_id, "client_id")?;
    let command_id = parse_uuid(&envelope.command_id, "command_id")?;
    let project_id = parse_uuid(&envelope.project_id, "project_id")?;

    let command = match envelope.command.as_ref().ok_or_else(|| {
        ApiError::InvalidArgument("command must contain exactly one typed command".to_owned())
    })? {
        v1::command_envelope::Command::CreateProject(command) => Command::CreateProject {
            name: command.name.clone(),
            time_zone: command.time_zone.clone(),
            workspace_id: command
                .workspace_id
                .as_deref()
                .map(|value| parse_uuid(value, "workspace_id"))
                .transpose()?,
        },
        v1::command_envelope::Command::AddProjectMember(command) => Command::AddProjectMember {
            user_id: parse_uuid(&command.user_id, "user_id")?,
            role: project_role_from_proto(command.role)?,
        },
        v1::command_envelope::Command::CreateTask(command) => {
            let draft = command.draft.as_ref().ok_or_else(|| {
                ApiError::InvalidArgument("create_task draft is required".to_owned())
            })?;
            Command::CreateTask {
                task_id: command
                    .task_id
                    .as_deref()
                    .map(|value| parse_uuid(value, "task_id"))
                    .transpose()?
                    .unwrap_or_else(Uuid::new_v4),
                title: draft.title.clone(),
                description_markdown: draft.description_markdown.clone(),
                status: task_status_from_proto_or_default(draft.status)?,
                priority: task_priority_from_proto_or_default(draft.priority)?,
                assignee_ids: parse_uuid_list(&draft.assignee_ids, "assignee_ids")?,
                planned_on: parse_required_date(&draft.planned_on, "planned_on")?,
                starts_on: parse_optional_date(draft.starts_on.as_deref(), "starts_on")?,
                due_on: parse_optional_date(draft.due_on.as_deref(), "due_on")?,
                tags: draft.tags.clone(),
                parent_task_id: parse_optional_uuid(
                    draft.parent_task_id.as_deref(),
                    "parent_task_id",
                )?,
                dependency_task_ids: parse_uuid_list(
                    &draft.dependency_task_ids,
                    "dependency_task_ids",
                )?,
                time_block: parse_optional_time_block(draft.time_block.as_ref())?,
                reminder_minutes_before: parse_optional_reminder_minutes(
                    draft.reminder_minutes_before,
                )?,
                repeat_rule: parse_optional_repeat_rule(draft.repeat_rule.as_deref())?,
                travel_minutes_before: parse_optional_travel_minutes(draft.travel_minutes_before)?,
            }
        }
        v1::command_envelope::Command::UpdateTask(command) => Command::UpdateTask {
            task_id: parse_uuid(&command.task_id, "task_id")?,
            expected_entity_version: command.expected_entity_version,
            patch: parse_task_patch(command.patch.as_ref())?,
        },
        v1::command_envelope::Command::DeleteTask(command) => Command::DeleteTask {
            task_id: parse_uuid(&command.task_id, "task_id")?,
            expected_entity_version: command.expected_entity_version,
        },
        v1::command_envelope::Command::BatchUpdateTasks(command) => Command::BatchUpdateTasks {
            mutations: command
                .mutations
                .iter()
                .cloned()
                .map(parse_task_mutation)
                .collect::<Result<Vec<_>, _>>()?,
        },
    };

    let envelope = CommandEnvelope {
        client_id,
        command_id,
        project_id,
        expected_revision: envelope.expected_project_revision,
        command,
    };
    envelope.validate().map_err(ApiError::from)?;

    Ok(ParsedCommand {
        envelope,
        request_digest,
    })
}

/// Parse and normalize one additive Workspace command request.
pub fn parse_execute_workspace_command(
    request: &v1::ExecuteWorkspaceCommandRequest,
) -> Result<ParsedWorkspaceCommand, ApiError> {
    let envelope = request.command.as_ref().ok_or_else(|| {
        ApiError::InvalidArgument("workspace command envelope is required".to_owned())
    })?;
    let command = match envelope.command.as_ref().ok_or_else(|| {
        ApiError::InvalidArgument(
            "workspace command must contain exactly one typed command".to_owned(),
        )
    })? {
        v1::workspace_command_envelope::Command::CreateWorkspace(command) => {
            WorkspaceCommand::CreateWorkspace {
                name: command.name.clone(),
                color_hex: command.color_hex.clone(),
            }
        }
        v1::workspace_command_envelope::Command::UpdateWorkspace(command) => {
            WorkspaceCommand::UpdateWorkspace {
                name: command.name.clone(),
                color_hex: command.color_hex.clone(),
            }
        }
        v1::workspace_command_envelope::Command::UpsertWorkspaceMember(command) => {
            WorkspaceCommand::UpsertWorkspaceMember {
                user_id: parse_uuid(&command.user_id, "user_id")?,
                role: workspace_role_from_proto(command.role)?,
            }
        }
        v1::workspace_command_envelope::Command::RemoveWorkspaceMember(command) => {
            WorkspaceCommand::RemoveWorkspaceMember {
                user_id: parse_uuid(&command.user_id, "user_id")?,
            }
        }
    };
    let normalized = WorkspaceCommandEnvelope {
        client_id: parse_uuid(&envelope.client_id, "client_id")?,
        command_id: parse_uuid(&envelope.command_id, "command_id")?,
        workspace_id: parse_uuid(&envelope.workspace_id, "workspace_id")?,
        expected_workspace_version: envelope.expected_workspace_version,
        command,
    }
    .normalized()
    .map_err(ApiError::from)?;
    let canonical = serde_json::to_vec(&normalized).map_err(|_| ApiError::Internal)?;
    let request_digest = Sha256::digest(&canonical).to_vec();
    Ok(ParsedWorkspaceCommand {
        envelope: normalized,
        request_digest,
    })
}

fn parse_task_patch(patch: Option<&v1::TaskPatch>) -> Result<TaskPatch, ApiError> {
    let patch = patch
        .ok_or_else(|| ApiError::InvalidArgument("update task patch is required".to_owned()))?;
    Ok(TaskPatch {
        title: patch.title.clone().map_or(Maybe::Unset, Maybe::Value),
        description_markdown: patch
            .description_markdown
            .clone()
            .map_or(Maybe::Unset, Maybe::Value),
        status: patch
            .status
            .map(task_status_from_proto)
            .transpose()?
            .map_or(Maybe::Unset, Maybe::Value),
        priority: patch
            .priority
            .map(task_priority_from_proto)
            .transpose()?
            .map_or(Maybe::Unset, Maybe::Value),
        assignee_ids: patch
            .assignee_ids
            .as_ref()
            .map(|value| parse_uuid_list(&value.values, "assignee_ids"))
            .transpose()?
            .map_or(Maybe::Unset, Maybe::Value),
        planned_on: patch
            .planned_on
            .as_deref()
            .map(|value| parse_required_date(value, "planned_on"))
            .transpose()?
            .map_or(Maybe::Unset, Maybe::Value),
        starts_on: parse_optional_date_patch(patch.starts_on.as_deref(), "starts_on")?,
        due_on: parse_optional_date_patch(patch.due_on.as_deref(), "due_on")?,
        tags: patch
            .tags
            .as_ref()
            .map(|value| Maybe::Value(value.values.clone()))
            .unwrap_or_default(),
        parent_task_id: parse_optional_uuid_patch(
            patch.parent_task_id.as_deref(),
            "parent_task_id",
        )?,
        dependency_task_ids: patch
            .dependency_task_ids
            .as_ref()
            .map(|value| parse_uuid_list(&value.values, "dependency_task_ids"))
            .transpose()?
            .map_or(Maybe::Unset, Maybe::Value),
        time_block: parse_task_time_block_patch(patch.time_block.as_ref())?,
        reminder_minutes_before: parse_task_reminder_patch(patch.reminder.as_ref())?,
        repeat_rule: parse_task_repeat_patch(patch.repeat.as_ref())?,
        travel_minutes_before: parse_task_travel_time_patch(patch.travel_time.as_ref())?,
    })
}

fn parse_task_mutation(value: v1::TaskMutation) -> Result<TaskMutation, ApiError> {
    match value.mutation.ok_or_else(|| {
        ApiError::InvalidArgument("batch_update_tasks mutation is required".to_owned())
    })? {
        v1::task_mutation::Mutation::CreateTask(command) => {
            let draft = command.draft.ok_or_else(|| {
                ApiError::InvalidArgument("batch create_task draft is required".to_owned())
            })?;
            let time_block = parse_optional_time_block(draft.time_block.as_ref())?;
            let reminder_minutes_before =
                parse_optional_reminder_minutes(draft.reminder_minutes_before)?;
            let repeat_rule = parse_optional_repeat_rule(draft.repeat_rule.as_deref())?;
            let travel_minutes_before = parse_optional_travel_minutes(draft.travel_minutes_before)?;
            Ok(TaskMutation::CreateTask {
                task_id: Uuid::new_v4(),
                title: draft.title,
                description_markdown: draft.description_markdown,
                status: task_status_from_proto_or_default(draft.status)?,
                priority: task_priority_from_proto_or_default(draft.priority)?,
                assignee_ids: parse_uuid_list(&draft.assignee_ids, "assignee_ids")?,
                planned_on: parse_required_date(&draft.planned_on, "planned_on")?,
                starts_on: parse_optional_date(draft.starts_on.as_deref(), "starts_on")?,
                due_on: parse_optional_date(draft.due_on.as_deref(), "due_on")?,
                tags: draft.tags,
                parent_task_id: parse_optional_uuid(
                    draft.parent_task_id.as_deref(),
                    "parent_task_id",
                )?,
                dependency_task_ids: parse_uuid_list(
                    &draft.dependency_task_ids,
                    "dependency_task_ids",
                )?,
                time_block,
                reminder_minutes_before,
                repeat_rule,
                travel_minutes_before,
            })
        }
        v1::task_mutation::Mutation::UpdateTask(command) => Ok(TaskMutation::UpdateTask {
            task_id: parse_uuid(&command.task_id, "task_id")?,
            expected_entity_version: command.expected_entity_version,
            patch: parse_task_patch(command.patch.as_ref())?,
        }),
        v1::task_mutation::Mutation::DeleteTask(command) => Ok(TaskMutation::DeleteTask {
            task_id: parse_uuid(&command.task_id, "task_id")?,
            expected_entity_version: command.expected_entity_version,
        }),
    }
}

pub fn project_to_proto(value: &domain::Project) -> v1::Project {
    v1::Project {
        id: value.id.to_string(),
        name: value.name.clone(),
        time_zone: value.time_zone.clone(),
        revision: value.current_revision,
        created_at: Some(datetime_to_timestamp(value.created_at)),
        updated_at: Some(datetime_to_timestamp(value.updated_at)),
        workspace_id: value
            .workspace_id
            .map(|workspace_id| workspace_id.to_string())
            .unwrap_or_default(),
    }
}

pub fn workspace_to_proto(value: &Workspace) -> v1::Workspace {
    v1::Workspace {
        id: value.id.to_string(),
        name: value.name.clone(),
        kind: workspace_kind_to_proto(value.kind) as i32,
        color_hex: value.color_hex.clone(),
        version: value.version,
        created_at: Some(datetime_to_timestamp(value.created_at)),
        updated_at: Some(datetime_to_timestamp(value.updated_at)),
    }
}

pub fn workspace_from_proto(value: v1::Workspace) -> Result<Workspace, ApiError> {
    Ok(Workspace {
        id: parse_uuid(&value.id, "workspace.id")?,
        name: value.name,
        kind: workspace_kind_from_proto(value.kind)?,
        color_hex: value.color_hex,
        version: value.version,
        created_at: value
            .created_at
            .as_ref()
            .and_then(timestamp_to_datetime)
            .ok_or_else(|| {
                ApiError::FailedPrecondition("workspace.created_at is invalid".to_owned())
            })?,
        updated_at: value
            .updated_at
            .as_ref()
            .and_then(timestamp_to_datetime)
            .ok_or_else(|| {
                ApiError::FailedPrecondition("workspace.updated_at is invalid".to_owned())
            })?,
    })
}

pub fn workspace_member_to_proto(value: &WorkspaceMember) -> v1::WorkspaceMember {
    v1::WorkspaceMember {
        user_id: value.user_id.to_string(),
        role: workspace_role_to_proto(value.role) as i32,
    }
}

pub fn workspace_snapshot_to_proto(value: &WorkspaceSnapshot) -> v1::GetWorkspaceSnapshotResponse {
    v1::GetWorkspaceSnapshotResponse {
        schema_version: value.schema_version.to_string(),
        workspace: Some(workspace_to_proto(&value.workspace)),
        actor_role: workspace_role_to_proto(value.actor_role) as i32,
        users: value
            .users
            .iter()
            .map(|user| v1::User {
                id: user.id.to_string(),
                display_name: user.display_name.clone(),
                email: None,
            })
            .collect(),
        members: value
            .members
            .iter()
            .map(workspace_member_to_proto)
            .collect(),
        generated_at: Some(datetime_to_timestamp(value.generated_at)),
    }
}

pub fn workspace_command_result_to_proto(
    value: &WorkspaceCommandResult,
) -> v1::WorkspaceCommandResult {
    v1::WorkspaceCommandResult {
        command_id: value.command_id.to_string(),
        workspace_version: value.workspace_version,
        workspace: Some(workspace_to_proto(&value.workspace)),
        member: value.member.as_ref().map(workspace_member_to_proto),
        removed_user_id: value.removed_user_id.map(|user_id| user_id.to_string()),
    }
}

pub fn workspace_command_result_from_proto(
    value: v1::WorkspaceCommandResult,
) -> Result<WorkspaceCommandResult, ApiError> {
    let workspace = value
        .workspace
        .ok_or_else(|| ApiError::FailedPrecondition("workspace result is required".to_owned()))
        .and_then(workspace_from_proto)?;
    if value.workspace_version == 0 || value.workspace_version != workspace.version {
        return Err(ApiError::FailedPrecondition(
            "workspace result version does not match workspace".to_owned(),
        ));
    }
    let member = value
        .member
        .map(|member| -> Result<WorkspaceMember, ApiError> {
            Ok(WorkspaceMember {
                user_id: parse_uuid(&member.user_id, "workspace_member.user_id")?,
                role: workspace_role_from_proto(member.role)?,
            })
        })
        .transpose()?;
    let removed_user_id = value
        .removed_user_id
        .as_deref()
        .map(|value| parse_uuid(value, "removed_user_id"))
        .transpose()?;
    Ok(WorkspaceCommandResult {
        command_id: parse_uuid(&value.command_id, "workspace_result.command_id")?,
        workspace_version: value.workspace_version,
        workspace,
        member,
        removed_user_id,
    })
}

pub fn workspace_invite_status_to_proto(value: WorkspaceInviteStatus) -> v1::WorkspaceInviteStatus {
    match value {
        WorkspaceInviteStatus::Pending => v1::WorkspaceInviteStatus::Pending,
        WorkspaceInviteStatus::Accepted => v1::WorkspaceInviteStatus::Accepted,
        WorkspaceInviteStatus::Revoked => v1::WorkspaceInviteStatus::Revoked,
        WorkspaceInviteStatus::Expired => v1::WorkspaceInviteStatus::Expired,
    }
}

pub fn workspace_invite_status_from_proto(value: i32) -> Result<WorkspaceInviteStatus, ApiError> {
    match v1::WorkspaceInviteStatus::try_from(value) {
        Ok(v1::WorkspaceInviteStatus::Pending) => Ok(WorkspaceInviteStatus::Pending),
        Ok(v1::WorkspaceInviteStatus::Accepted) => Ok(WorkspaceInviteStatus::Accepted),
        Ok(v1::WorkspaceInviteStatus::Revoked) => Ok(WorkspaceInviteStatus::Revoked),
        Ok(v1::WorkspaceInviteStatus::Expired) => Ok(WorkspaceInviteStatus::Expired),
        Ok(v1::WorkspaceInviteStatus::Unspecified) | Err(_) => Err(ApiError::InvalidArgument(
            "workspace invite status must be PENDING, ACCEPTED, REVOKED, or EXPIRED".to_owned(),
        )),
    }
}

pub fn workspace_invite_error_code_to_proto(
    value: WorkspaceInviteErrorCode,
) -> v1::WorkspaceInviteErrorCode {
    match value {
        WorkspaceInviteErrorCode::NotFound => {
            v1::WorkspaceInviteErrorCode::WorkspaceInviteErrorNotFound
        }
        WorkspaceInviteErrorCode::Expired => {
            v1::WorkspaceInviteErrorCode::WorkspaceInviteErrorExpired
        }
        WorkspaceInviteErrorCode::Revoked => {
            v1::WorkspaceInviteErrorCode::WorkspaceInviteErrorRevoked
        }
        WorkspaceInviteErrorCode::AlreadyAccepted => {
            v1::WorkspaceInviteErrorCode::WorkspaceInviteErrorAlreadyAccepted
        }
        WorkspaceInviteErrorCode::RoleForbidden => {
            v1::WorkspaceInviteErrorCode::WorkspaceInviteErrorRoleForbidden
        }
        WorkspaceInviteErrorCode::WorkspaceNotFound => {
            v1::WorkspaceInviteErrorCode::WorkspaceInviteErrorWorkspaceNotFound
        }
    }
}

pub fn workspace_invite_error_code_from_proto(
    value: i32,
) -> Result<Option<WorkspaceInviteErrorCode>, ApiError> {
    match v1::WorkspaceInviteErrorCode::try_from(value) {
        Ok(v1::WorkspaceInviteErrorCode::WorkspaceInviteErrorUnspecified) => Ok(None),
        Ok(v1::WorkspaceInviteErrorCode::WorkspaceInviteErrorNotFound) => {
            Ok(Some(WorkspaceInviteErrorCode::NotFound))
        }
        Ok(v1::WorkspaceInviteErrorCode::WorkspaceInviteErrorExpired) => {
            Ok(Some(WorkspaceInviteErrorCode::Expired))
        }
        Ok(v1::WorkspaceInviteErrorCode::WorkspaceInviteErrorRevoked) => {
            Ok(Some(WorkspaceInviteErrorCode::Revoked))
        }
        Ok(v1::WorkspaceInviteErrorCode::WorkspaceInviteErrorAlreadyAccepted) => {
            Ok(Some(WorkspaceInviteErrorCode::AlreadyAccepted))
        }
        Ok(v1::WorkspaceInviteErrorCode::WorkspaceInviteErrorRoleForbidden) => {
            Ok(Some(WorkspaceInviteErrorCode::RoleForbidden))
        }
        Ok(v1::WorkspaceInviteErrorCode::WorkspaceInviteErrorWorkspaceNotFound) => {
            Ok(Some(WorkspaceInviteErrorCode::WorkspaceNotFound))
        }
        Err(_) => Err(ApiError::InvalidArgument(
            "workspace invite error code is invalid".to_owned(),
        )),
    }
}

pub fn workspace_invite_link_to_proto(value: &WorkspaceInviteLink) -> v1::WorkspaceInviteLink {
    v1::WorkspaceInviteLink {
        id: value.id.clone(),
        workspace_id: value.workspace_id.to_string(),
        role: workspace_role_to_proto(value.role) as i32,
        status: workspace_invite_status_to_proto(value.status) as i32,
        created_by: value.created_by.to_string(),
        created_at: Some(datetime_to_timestamp(value.created_at)),
        expires_at: Some(datetime_to_timestamp(value.expires_at)),
        revoked_at: value.revoked_at.map(datetime_to_timestamp),
        accepted_at: value.accepted_at.map(datetime_to_timestamp),
        accepted_by: value.accepted_by.map(|value| value.to_string()),
    }
}

pub fn workspace_invite_link_from_proto(
    value: v1::WorkspaceInviteLink,
) -> Result<WorkspaceInviteLink, ApiError> {
    let link = WorkspaceInviteLink {
        id: value.id,
        workspace_id: parse_uuid(&value.workspace_id, "workspace_invite.workspace_id")?,
        role: workspace_role_from_proto(value.role)?,
        status: workspace_invite_status_from_proto(value.status)?,
        created_by: parse_uuid(&value.created_by, "workspace_invite.created_by")?,
        created_at: value
            .created_at
            .as_ref()
            .and_then(timestamp_to_datetime)
            .ok_or_else(|| {
                ApiError::FailedPrecondition("workspace_invite.created_at is invalid".to_owned())
            })?,
        expires_at: value
            .expires_at
            .as_ref()
            .and_then(timestamp_to_datetime)
            .ok_or_else(|| {
                ApiError::FailedPrecondition("workspace_invite.expires_at is invalid".to_owned())
            })?,
        revoked_at: value
            .revoked_at
            .as_ref()
            .map(|value| {
                timestamp_to_datetime(value).ok_or_else(|| {
                    ApiError::FailedPrecondition(
                        "workspace_invite.revoked_at is invalid".to_owned(),
                    )
                })
            })
            .transpose()?,
        accepted_at: value
            .accepted_at
            .as_ref()
            .map(|value| {
                timestamp_to_datetime(value).ok_or_else(|| {
                    ApiError::FailedPrecondition(
                        "workspace_invite.accepted_at is invalid".to_owned(),
                    )
                })
            })
            .transpose()?,
        accepted_by: value
            .accepted_by
            .as_deref()
            .map(|value| parse_uuid(value, "workspace_invite.accepted_by"))
            .transpose()?,
    };
    link.validate().map_err(ApiError::from)?;
    Ok(link)
}

pub fn workspace_invite_create_request_to_proto(
    value: &WorkspaceInviteCreateRequest,
) -> Result<v1::CreateWorkspaceInviteLinkRequest, ApiError> {
    value.validate().map_err(ApiError::from)?;
    Ok(v1::CreateWorkspaceInviteLinkRequest {
        client_id: value.client_id.to_string(),
        command_id: value.command_id.to_string(),
        workspace_id: value.workspace_id.to_string(),
        expected_workspace_version: value.expected_workspace_version,
        role: workspace_role_to_proto(value.role) as i32,
    })
}

pub fn workspace_invite_create_request_from_proto(
    value: v1::CreateWorkspaceInviteLinkRequest,
) -> Result<WorkspaceInviteCreateRequest, ApiError> {
    let request = WorkspaceInviteCreateRequest {
        client_id: parse_uuid(&value.client_id, "client_id")?,
        command_id: parse_uuid(&value.command_id, "command_id")?,
        workspace_id: parse_uuid(&value.workspace_id, "workspace_id")?,
        expected_workspace_version: value.expected_workspace_version,
        role: workspace_role_from_proto(value.role)?,
    };
    request.validate().map_err(ApiError::from)?;
    Ok(request)
}

pub fn workspace_invite_revoke_request_to_proto(
    value: &WorkspaceInviteRevokeRequest,
) -> Result<v1::RevokeWorkspaceInviteLinkRequest, ApiError> {
    value.validate().map_err(ApiError::from)?;
    Ok(v1::RevokeWorkspaceInviteLinkRequest {
        client_id: value.client_id.to_string(),
        command_id: value.command_id.to_string(),
        workspace_id: value.workspace_id.to_string(),
        invite_link_id: value.invite_link_id.clone(),
        expected_workspace_version: value.expected_workspace_version,
    })
}

pub fn workspace_invite_revoke_request_from_proto(
    value: v1::RevokeWorkspaceInviteLinkRequest,
) -> Result<WorkspaceInviteRevokeRequest, ApiError> {
    let request = WorkspaceInviteRevokeRequest {
        client_id: parse_uuid(&value.client_id, "client_id")?,
        command_id: parse_uuid(&value.command_id, "command_id")?,
        workspace_id: parse_uuid(&value.workspace_id, "workspace_id")?,
        invite_link_id: value.invite_link_id,
        expected_workspace_version: value.expected_workspace_version,
    };
    request.validate().map_err(ApiError::from)?;
    Ok(request)
}

pub fn workspace_invite_accept_request_to_proto(
    value: &WorkspaceInviteAcceptRequest,
) -> Result<v1::AcceptWorkspaceInviteLinkRequest, ApiError> {
    value.validate().map_err(ApiError::from)?;
    Ok(v1::AcceptWorkspaceInviteLinkRequest {
        client_id: value.client_id.to_string(),
        command_id: value.command_id.to_string(),
        invite_token: value.invite_token.clone(),
    })
}

pub fn workspace_invite_accept_request_from_proto(
    value: v1::AcceptWorkspaceInviteLinkRequest,
) -> Result<WorkspaceInviteAcceptRequest, ApiError> {
    let request = WorkspaceInviteAcceptRequest {
        client_id: parse_uuid(&value.client_id, "client_id")?,
        command_id: parse_uuid(&value.command_id, "command_id")?,
        invite_token: value.invite_token,
    };
    request.validate().map_err(ApiError::from)?;
    Ok(request)
}

pub fn workspace_invite_create_result_from_proto(
    value: v1::CreateWorkspaceInviteLinkResponse,
) -> Result<WorkspaceInviteCreateResult, ApiError> {
    let invite = value
        .invite
        .ok_or_else(|| ApiError::FailedPrecondition("workspace invite is required".to_owned()))
        .and_then(workspace_invite_link_from_proto)?;
    let result = WorkspaceInviteCreateResult {
        invite,
        invite_url: value.invite_url,
        workspace_version: value.workspace_version,
    };
    result.validate().map_err(ApiError::from)?;
    Ok(result)
}

pub fn workspace_invite_create_result_to_proto(
    value: &WorkspaceInviteCreateResult,
) -> Result<v1::CreateWorkspaceInviteLinkResponse, ApiError> {
    value.validate().map_err(ApiError::from)?;
    Ok(v1::CreateWorkspaceInviteLinkResponse {
        invite: Some(workspace_invite_link_to_proto(&value.invite)),
        invite_url: value.invite_url.clone(),
        workspace_version: value.workspace_version,
    })
}

pub fn workspace_invite_revoke_result_from_proto(
    value: v1::RevokeWorkspaceInviteLinkResponse,
) -> Result<WorkspaceInviteRevokeResult, ApiError> {
    let invite = value
        .invite
        .ok_or_else(|| ApiError::FailedPrecondition("workspace invite is required".to_owned()))
        .and_then(workspace_invite_link_from_proto)?;
    let result = WorkspaceInviteRevokeResult {
        invite,
        workspace_version: value.workspace_version,
    };
    result.validate().map_err(ApiError::from)?;
    Ok(result)
}

pub fn workspace_invite_revoke_result_to_proto(
    value: &WorkspaceInviteRevokeResult,
) -> Result<v1::RevokeWorkspaceInviteLinkResponse, ApiError> {
    value.validate().map_err(ApiError::from)?;
    Ok(v1::RevokeWorkspaceInviteLinkResponse {
        invite: Some(workspace_invite_link_to_proto(&value.invite)),
        workspace_version: value.workspace_version,
    })
}

pub fn workspace_invite_accept_result_from_proto(
    value: v1::AcceptWorkspaceInviteLinkResponse,
) -> Result<WorkspaceInviteAcceptResult, ApiError> {
    let workspace = value
        .workspace
        .ok_or_else(|| ApiError::FailedPrecondition("workspace is required".to_owned()))
        .and_then(workspace_from_proto)?;
    let member = value
        .member
        .ok_or_else(|| ApiError::FailedPrecondition("workspace member is required".to_owned()))?;
    let result = WorkspaceInviteAcceptResult {
        workspace_id: parse_uuid(&value.workspace_id, "workspace_id")?,
        workspace,
        member: WorkspaceMember {
            user_id: parse_uuid(&member.user_id, "workspace_member.user_id")?,
            role: workspace_role_from_proto(member.role)?,
        },
        invite_link_id: value.invite_link_id,
        workspace_version: value.workspace_version,
    };
    result.validate().map_err(ApiError::from)?;
    Ok(result)
}

pub fn workspace_invite_accept_result_to_proto(
    value: &WorkspaceInviteAcceptResult,
) -> Result<v1::AcceptWorkspaceInviteLinkResponse, ApiError> {
    value.validate().map_err(ApiError::from)?;
    Ok(v1::AcceptWorkspaceInviteLinkResponse {
        workspace_id: value.workspace_id.to_string(),
        workspace: Some(workspace_to_proto(&value.workspace)),
        member: Some(workspace_member_to_proto(&value.member)),
        invite_link_id: value.invite_link_id.clone(),
        workspace_version: value.workspace_version,
    })
}

pub fn project_snapshot_to_proto(value: &ProjectSnapshot) -> v1::GetProjectSnapshotResponse {
    v1::GetProjectSnapshotResponse {
        schema_version: domain::SCHEMA_VERSION.to_string(),
        revision: value.project.current_revision,
        project: Some(project_to_proto(&value.project)),
        users: value
            .members
            .iter()
            .map(|member| v1::User {
                id: member.user_id.to_string(),
                display_name: member.display_name.clone(),
                email: None,
            })
            .collect(),
        members: value.members.iter().map(project_member_to_proto).collect(),
        tasks: value.tasks.iter().map(task_to_proto).collect(),
        generated_at: Some(datetime_to_timestamp(value.generated_at)),
        audit: value
            .audit
            .iter()
            .map(project_audit_entry_to_proto)
            .collect(),
    }
}

/// Convert one compact task-get projection to its revision-pinned wire shape.
pub fn task_summary_response_to_proto(
    revision: u64,
    value: &TaskSummaryProjection,
) -> v1::GetTaskResponse {
    v1::GetTaskResponse {
        schema_version: domain::SCHEMA_VERSION.to_string(),
        revision,
        task: Some(v1::TaskSummary {
            id: value.id.to_string(),
            title: value.title.clone(),
            status: task_status_to_proto(value.status) as i32,
            priority: task_priority_to_proto(value.priority) as i32,
            assignee_ids: value.assignee_ids.iter().map(ToString::to_string).collect(),
            planned_on: value.planned_on.format("%Y-%m-%d").to_string(),
            starts_on: value
                .starts_on
                .map(|date| date.format("%Y-%m-%d").to_string()),
            due_on: value.due_on.map(|date| date.format("%Y-%m-%d").to_string()),
            parent_task_id: value.parent_task_id.map(|task_id| task_id.to_string()),
            dependency_task_ids: value
                .dependency_task_ids
                .iter()
                .map(ToString::to_string)
                .collect(),
            version: value.version,
            time_block: value.time_block.as_ref().map(time_block_to_proto),
            reminder_minutes_before: value
                .reminder_minutes_before
                .map(task_reminder_minutes_to_proto),
            repeat_rule: value.repeat_rule.map(|rule| rule.wire_value()),
            travel_minutes_before: value.travel_minutes_before.map(u32::from),
        }),
    }
}

/// Convert one bounded task-history projection to its wire shape.
pub fn task_history_response_to_proto(value: &TaskHistoryProjection) -> v1::GetTaskHistoryResponse {
    v1::GetTaskHistoryResponse {
        schema_version: domain::SCHEMA_VERSION.to_string(),
        revision: value.revision,
        project_id: value.project_id.to_string(),
        task_id: value.task_id.to_string(),
        entries: value
            .entries
            .iter()
            .map(project_audit_entry_to_proto)
            .collect(),
    }
}

pub fn project_audit_entry_to_proto(value: &ProjectAuditEntry) -> v1::ProjectAuditEntry {
    v1::ProjectAuditEntry {
        id: value.id.to_string(),
        revision: value.revision,
        action: value.action.clone(),
        summary: value.summary.clone(),
        task_id: value.task_id.map(|task_id| task_id.to_string()),
        actor_id: value.actor_id.to_string(),
        occurred_at: Some(datetime_to_timestamp(value.occurred_at)),
    }
}

pub fn project_member_to_proto(value: &ProjectMember) -> v1::ProjectMember {
    v1::ProjectMember {
        user_id: value.user_id.to_string(),
        role: project_role_to_proto(value.role) as i32,
    }
}

pub fn task_to_proto(value: &Task) -> v1::Task {
    v1::Task {
        id: value.id.to_string(),
        project_id: value.project_id.to_string(),
        title: value.title.clone(),
        description_markdown: value.description_markdown.clone(),
        status: task_status_to_proto(value.status) as i32,
        priority: task_priority_to_proto(value.priority) as i32,
        assignee_ids: value.assignee_ids.iter().map(ToString::to_string).collect(),
        planned_on: value.planned_on.format("%Y-%m-%d").to_string(),
        starts_on: value
            .starts_on
            .map(|value| value.format("%Y-%m-%d").to_string()),
        due_on: value
            .due_on
            .map(|value| value.format("%Y-%m-%d").to_string()),
        tags: value.tags.clone(),
        parent_task_id: value.parent_task_id.map(|value| value.to_string()),
        dependency_task_ids: value
            .dependency_task_ids
            .iter()
            .map(ToString::to_string)
            .collect(),
        version: value.version,
        created_by: value.created_by.to_string(),
        updated_by: value.updated_by.to_string(),
        created_at: Some(datetime_to_timestamp(value.created_at)),
        updated_at: Some(datetime_to_timestamp(value.updated_at)),
        time_block: value.time_block.as_ref().map(time_block_to_proto),
        reminder_minutes_before: value
            .reminder_minutes_before
            .map(task_reminder_minutes_to_proto),
        repeat_rule: value.repeat_rule.map(|rule| rule.wire_value()),
        travel_minutes_before: value.travel_minutes_before.map(u32::from),
    }
}

pub fn change_event_to_proto(value: &ChangeEvent) -> v1::ProjectChangeEvent {
    v1::ProjectChangeEvent {
        schema_version: value.schema_version.to_string(),
        project_id: value.project_id.to_string(),
        revision: value.revision,
        command_id: value.command_id.to_string(),
        changes: value
            .changes
            .iter()
            .map(|change| v1::Change {
                change: Some(change_to_proto(change)),
            })
            .collect(),
        committed_at: Some(datetime_to_timestamp(value.occurred_at)),
    }
}

fn change_to_proto(value: &Change) -> v1::change::Change {
    match value {
        Change::ProjectUpserted { project } => {
            v1::change::Change::ProjectUpserted(v1::ProjectUpserted {
                project: Some(project_to_proto(project)),
            })
        }
        Change::ProjectMemberUpserted { member } => {
            v1::change::Change::MemberUpserted(v1::ProjectMemberUpserted {
                member: Some(project_member_to_proto(member)),
            })
        }
        Change::TaskCreated { task } | Change::TaskUpdated { task } => {
            v1::change::Change::TaskUpserted(v1::TaskUpserted {
                task: Some(task_to_proto(task)),
            })
        }
        Change::TaskDeleted { task_id } => v1::change::Change::TaskDeleted(v1::TaskDeleted {
            task_id: task_id.to_string(),
        }),
    }
}

pub fn collapse_change_event(
    value: v1::ProjectChangeEvent,
    expected_project_id: Uuid,
) -> Result<ChangeEvent, ApiError> {
    let project_id = parse_uuid(&value.project_id, "event.project_id")?;
    if project_id != expected_project_id {
        return Err(ApiError::FailedPrecondition(
            "event project does not match stream project".to_owned(),
        ));
    }
    let schema_version = value
        .schema_version
        .parse::<u32>()
        .map_err(|_| ApiError::FailedPrecondition("event schema version is invalid".to_owned()))?;
    let command_id = parse_uuid(&value.command_id, "event.command_id")?;
    let occurred_at = value
        .committed_at
        .as_ref()
        .and_then(timestamp_to_datetime)
        .ok_or_else(|| ApiError::FailedPrecondition("event timestamp is invalid".to_owned()))?;
    if value.changes.is_empty() {
        return Err(ApiError::FailedPrecondition(
            "event must contain at least one change".to_owned(),
        ));
    }
    let changes = value
        .changes
        .into_iter()
        .map(change_from_proto)
        .collect::<Result<Vec<_>, _>>()?;

    Ok(ChangeEvent {
        project_id,
        revision: value.revision,
        schema_version,
        command_id,
        occurred_at,
        changes,
    })
}

fn change_from_proto(value: v1::Change) -> Result<Change, ApiError> {
    match value.change {
        Some(v1::change::Change::ProjectUpserted(change)) => Ok(Change::ProjectUpserted {
            project: project_from_proto(change.project.ok_or_else(|| {
                ApiError::FailedPrecondition("event project is missing".to_owned())
            })?)?,
        }),
        Some(v1::change::Change::MemberUpserted(change)) => Ok(Change::ProjectMemberUpserted {
            member: project_member_from_proto(change.member.ok_or_else(|| {
                ApiError::FailedPrecondition("event member is missing".to_owned())
            })?)?,
        }),
        Some(v1::change::Change::TaskUpserted(change)) => Ok(Change::TaskUpdated {
            task: task_from_proto(change.task.ok_or_else(|| {
                ApiError::FailedPrecondition("event task is missing".to_owned())
            })?)?,
        }),
        Some(v1::change::Change::TaskDeleted(change)) => Ok(Change::TaskDeleted {
            task_id: parse_uuid(&change.task_id, "event.task_deleted.task_id")?,
        }),
        Some(v1::change::Change::MemberDeleted(_)) | None => Err(ApiError::FailedPrecondition(
            "event contains an unsupported change".to_owned(),
        )),
    }
}

fn project_from_proto(value: v1::Project) -> Result<domain::Project, ApiError> {
    Ok(domain::Project {
        id: parse_uuid(&value.id, "project.id")?,
        name: value.name,
        time_zone: value.time_zone,
        current_revision: value.revision,
        created_at: value
            .created_at
            .as_ref()
            .and_then(timestamp_to_datetime)
            .ok_or_else(|| {
                ApiError::FailedPrecondition("project.created_at is invalid".to_owned())
            })?,
        updated_at: value
            .updated_at
            .as_ref()
            .and_then(timestamp_to_datetime)
            .ok_or_else(|| {
                ApiError::FailedPrecondition("project.updated_at is invalid".to_owned())
            })?,
        workspace_id: if value.workspace_id.is_empty() {
            None
        } else {
            Some(parse_uuid(&value.workspace_id, "project.workspace_id")?)
        },
    })
}

fn project_member_from_proto(value: v1::ProjectMember) -> Result<ProjectMember, ApiError> {
    Ok(ProjectMember {
        user_id: parse_uuid(&value.user_id, "member.user_id")?,
        display_name: String::new(),
        role: project_role_from_proto(value.role)?,
    })
}

fn task_from_proto(value: v1::Task) -> Result<Task, ApiError> {
    Ok(Task {
        id: parse_uuid(&value.id, "task.id")?,
        project_id: parse_uuid(&value.project_id, "task.project_id")?,
        title: value.title,
        description_markdown: value.description_markdown,
        status: task_status_from_proto_or_default(value.status)?,
        priority: task_priority_from_proto_or_default(value.priority)?,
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
        created_by: parse_uuid(&value.created_by, "task.created_by")?,
        updated_by: parse_uuid(&value.updated_by, "task.updated_by")?,
        created_at: value
            .created_at
            .as_ref()
            .and_then(timestamp_to_datetime)
            .ok_or_else(|| ApiError::FailedPrecondition("task.created_at is invalid".to_owned()))?,
        updated_at: value
            .updated_at
            .as_ref()
            .and_then(timestamp_to_datetime)
            .ok_or_else(|| ApiError::FailedPrecondition("task.updated_at is invalid".to_owned()))?,
        time_block: parse_optional_time_block(value.time_block.as_ref())?,
        reminder_minutes_before: parse_optional_reminder_minutes(value.reminder_minutes_before)?,
        repeat_rule: parse_optional_repeat_rule(value.repeat_rule.as_deref())?,
        travel_minutes_before: parse_optional_travel_minutes(value.travel_minutes_before)?,
    })
}

fn repeat_rule_from_proto(value: &str) -> Result<TaskRepeatRule, ApiError> {
    TaskRepeatRule::parse(value).ok_or_else(|| {
        ApiError::InvalidArgument(
            "repeat_rule must be daily, weekly, monthly, yearly, or every:N:(day|week|month|year)"
                .to_owned(),
        )
    })
}

fn parse_optional_repeat_rule(value: Option<&str>) -> Result<Option<TaskRepeatRule>, ApiError> {
    value.map(repeat_rule_from_proto).transpose()
}

fn travel_minutes_from_proto(value: u32) -> Result<u16, ApiError> {
    let minutes = u16::try_from(value).map_err(|_| {
        ApiError::InvalidArgument("travel_minutes_before must be in 5..1440".to_owned())
    })?;
    domain::validate_task_travel_minutes(minutes).map_err(ApiError::from)?;
    Ok(minutes)
}

fn parse_optional_travel_minutes(value: Option<u32>) -> Result<Option<u16>, ApiError> {
    value.map(travel_minutes_from_proto).transpose()
}

fn parse_task_repeat_patch(
    value: Option<&v1::TaskRepeatRulePatch>,
) -> Result<Maybe<Option<TaskRepeatRule>>, ApiError> {
    let Some(value) = value else {
        return Ok(Maybe::Unset);
    };
    match value.action.as_ref() {
        Some(v1::task_repeat_rule_patch::Action::Clear(true)) => Ok(Maybe::Null),
        Some(v1::task_repeat_rule_patch::Action::Clear(false)) => Err(ApiError::InvalidArgument(
            "task_patch.repeat.clear must be true when present".to_owned(),
        )),
        Some(v1::task_repeat_rule_patch::Action::Rule(rule)) => {
            Ok(Maybe::Value(Some(repeat_rule_from_proto(rule)?)))
        }
        None => Err(ApiError::InvalidArgument(
            "task_patch.repeat must specify clear or rule".to_owned(),
        )),
    }
}

fn parse_task_travel_time_patch(
    value: Option<&v1::TaskTravelTimePatch>,
) -> Result<Maybe<Option<u16>>, ApiError> {
    let Some(value) = value else {
        return Ok(Maybe::Unset);
    };
    match value.action.as_ref() {
        Some(v1::task_travel_time_patch::Action::Clear(true)) => Ok(Maybe::Null),
        Some(v1::task_travel_time_patch::Action::Clear(false)) => Err(ApiError::InvalidArgument(
            "task_patch.travel_time.clear must be true when present".to_owned(),
        )),
        Some(v1::task_travel_time_patch::Action::MinutesBefore(minutes)) => {
            Ok(Maybe::Value(Some(travel_minutes_from_proto(*minutes)?)))
        }
        None => Err(ApiError::InvalidArgument(
            "task_patch.travel_time must specify clear or minutes_before".to_owned(),
        )),
    }
}

fn reminder_minutes_from_proto(value: u32) -> Result<u16, ApiError> {
    let minutes = u16::try_from(value).map_err(|_| {
        ApiError::InvalidArgument("reminder_minutes_before must be in 0..10080".to_owned())
    })?;
    domain::validate_task_reminder_minutes(minutes).map_err(ApiError::from)?;
    Ok(minutes)
}

fn parse_optional_reminder_minutes(value: Option<u32>) -> Result<Option<u16>, ApiError> {
    value.map(reminder_minutes_from_proto).transpose()
}

fn parse_task_reminder_patch(
    value: Option<&v1::TaskReminderPatch>,
) -> Result<Maybe<Option<u16>>, ApiError> {
    let Some(value) = value else {
        return Ok(Maybe::Unset);
    };
    match value.action.as_ref() {
        Some(v1::task_reminder_patch::Action::Clear(true)) => Ok(Maybe::Null),
        Some(v1::task_reminder_patch::Action::Clear(false)) => Err(ApiError::InvalidArgument(
            "task_patch.reminder.clear must be true when present".to_owned(),
        )),
        Some(v1::task_reminder_patch::Action::MinutesBefore(minutes)) => {
            Ok(Maybe::Value(Some(reminder_minutes_from_proto(*minutes)?)))
        }
        None => Err(ApiError::InvalidArgument(
            "task_patch.reminder must specify clear or minutes_before".to_owned(),
        )),
    }
}

fn task_reminder_minutes_to_proto(value: u16) -> u32 {
    u32::from(value)
}

fn time_block_from_proto(value: &v1::TaskTimeBlock) -> Result<TaskTimeBlock, ApiError> {
    let start_minute = u16::try_from(value.start_minute).map_err(|_| {
        ApiError::InvalidArgument("time_block.start_minute must be in 0..1439".to_owned())
    })?;
    let duration_minutes = u16::try_from(value.duration_minutes).map_err(|_| {
        ApiError::InvalidArgument("time_block.duration_minutes must be in 15..1440".to_owned())
    })?;
    let block = TaskTimeBlock {
        start_minute,
        duration_minutes,
    };
    domain::validate_task_time_block(&block).map_err(ApiError::from)?;
    Ok(block)
}

fn parse_optional_time_block(
    value: Option<&v1::TaskTimeBlock>,
) -> Result<Option<TaskTimeBlock>, ApiError> {
    value.map(time_block_from_proto).transpose()
}

fn parse_task_time_block_patch(
    value: Option<&v1::TaskTimeBlockPatch>,
) -> Result<Maybe<Option<TaskTimeBlock>>, ApiError> {
    let Some(value) = value else {
        return Ok(Maybe::Unset);
    };
    match value.action.as_ref() {
        Some(v1::task_time_block_patch::Action::Clear(true)) => Ok(Maybe::Null),
        Some(v1::task_time_block_patch::Action::Clear(false)) => Err(ApiError::InvalidArgument(
            "task_patch.time_block.clear must be true when present".to_owned(),
        )),
        Some(v1::task_time_block_patch::Action::Value(block)) => {
            Ok(Maybe::Value(Some(time_block_from_proto(block)?)))
        }
        None => Err(ApiError::InvalidArgument(
            "task_patch.time_block must specify clear or value".to_owned(),
        )),
    }
}

fn time_block_to_proto(value: &TaskTimeBlock) -> v1::TaskTimeBlock {
    v1::TaskTimeBlock {
        start_minute: u32::from(value.start_minute),
        duration_minutes: u32::from(value.duration_minutes),
    }
}

fn parse_uuid(value: &str, field: &str) -> Result<Uuid, ApiError> {
    Uuid::parse_str(value).map_err(|_| ApiError::InvalidArgument(format!("{field} must be a UUID")))
}

fn parse_uuid_list(values: &[String], field: &str) -> Result<Vec<Uuid>, ApiError> {
    let mut parsed = Vec::with_capacity(values.len());
    let mut seen = HashSet::with_capacity(values.len());
    for value in values {
        let id = parse_uuid(value, field)?;
        if id.is_nil() {
            return Err(ApiError::InvalidArgument(format!(
                "{field} must not contain nil UUIDs"
            )));
        }
        if !seen.insert(id) {
            return Err(ApiError::InvalidArgument(format!(
                "{field} must not contain duplicates"
            )));
        }
        parsed.push(id);
    }
    Ok(parsed)
}

fn parse_optional_uuid(value: Option<&str>, field: &str) -> Result<Option<Uuid>, ApiError> {
    match value {
        None | Some("") => Ok(None),
        Some(value) => parse_uuid(value, field).map(Some),
    }
}

fn parse_optional_uuid_patch(
    value: Option<&str>,
    field: &str,
) -> Result<Maybe<Option<Uuid>>, ApiError> {
    match value {
        None => Ok(Maybe::Unset),
        Some("") => Ok(Maybe::Null),
        Some(value) => parse_uuid(value, field).map(|value| Maybe::Value(Some(value))),
    }
}

fn parse_required_date(value: &str, field: &str) -> Result<NaiveDate, ApiError> {
    NaiveDate::parse_from_str(value, "%Y-%m-%d")
        .map_err(|_| ApiError::InvalidArgument(format!("{field} must use YYYY-MM-DD")))
}

fn parse_optional_date(value: Option<&str>, field: &str) -> Result<Option<NaiveDate>, ApiError> {
    match value {
        None | Some("") => Ok(None),
        Some(value) => parse_required_date(value, field).map(Some),
    }
}

fn parse_optional_date_patch(
    value: Option<&str>,
    field: &str,
) -> Result<Maybe<Option<NaiveDate>>, ApiError> {
    match value {
        None => Ok(Maybe::Unset),
        Some("") => Ok(Maybe::Null),
        Some(value) => parse_required_date(value, field).map(|value| Maybe::Value(Some(value))),
    }
}

pub fn workspace_kind_to_proto(value: WorkspaceKind) -> v1::WorkspaceKind {
    match value {
        WorkspaceKind::Personal => v1::WorkspaceKind::Personal,
        WorkspaceKind::Team => v1::WorkspaceKind::Team,
    }
}

pub fn workspace_kind_from_proto(value: i32) -> Result<WorkspaceKind, ApiError> {
    match v1::WorkspaceKind::try_from(value) {
        Ok(v1::WorkspaceKind::Personal) => Ok(WorkspaceKind::Personal),
        Ok(v1::WorkspaceKind::Team) => Ok(WorkspaceKind::Team),
        _ => Err(ApiError::InvalidArgument(
            "workspace kind must be PERSONAL or TEAM".to_owned(),
        )),
    }
}

pub fn workspace_role_to_proto(value: WorkspaceRole) -> v1::WorkspaceRole {
    match value {
        WorkspaceRole::Owner => v1::WorkspaceRole::Owner,
        WorkspaceRole::Admin => v1::WorkspaceRole::Admin,
        WorkspaceRole::Member => v1::WorkspaceRole::Member,
        WorkspaceRole::Guest => v1::WorkspaceRole::Guest,
    }
}

pub fn workspace_role_from_proto(value: i32) -> Result<WorkspaceRole, ApiError> {
    match v1::WorkspaceRole::try_from(value) {
        Ok(v1::WorkspaceRole::Owner) => Ok(WorkspaceRole::Owner),
        Ok(v1::WorkspaceRole::Admin) => Ok(WorkspaceRole::Admin),
        Ok(v1::WorkspaceRole::Member) => Ok(WorkspaceRole::Member),
        Ok(v1::WorkspaceRole::Guest) => Ok(WorkspaceRole::Guest),
        _ => Err(ApiError::InvalidArgument(
            "workspace role must be OWNER, ADMIN, MEMBER, or GUEST".to_owned(),
        )),
    }
}

pub fn project_role_to_proto(value: ProjectRole) -> v1::ProjectRole {
    match value {
        ProjectRole::Viewer => v1::ProjectRole::Viewer,
        ProjectRole::Editor => v1::ProjectRole::Editor,
        ProjectRole::Admin => v1::ProjectRole::Admin,
    }
}

pub fn project_role_from_proto(value: i32) -> Result<ProjectRole, ApiError> {
    match v1::ProjectRole::try_from(value) {
        Ok(v1::ProjectRole::Viewer) => Ok(ProjectRole::Viewer),
        Ok(v1::ProjectRole::Editor) => Ok(ProjectRole::Editor),
        Ok(v1::ProjectRole::Admin) => Ok(ProjectRole::Admin),
        _ => Err(ApiError::InvalidArgument(
            "role must be VIEWER, EDITOR, or ADMIN".to_owned(),
        )),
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

fn task_status_from_proto_or_default(value: i32) -> Result<TaskStatus, ApiError> {
    match v1::TaskStatus::try_from(value) {
        Ok(v1::TaskStatus::Unspecified) => Ok(TaskStatus::Todo),
        Ok(v1::TaskStatus::Todo) => Ok(TaskStatus::Todo),
        Ok(v1::TaskStatus::InProgress) => Ok(TaskStatus::InProgress),
        Ok(v1::TaskStatus::Blocked) => Ok(TaskStatus::Blocked),
        Ok(v1::TaskStatus::Done) => Ok(TaskStatus::Done),
        Err(_) => Err(ApiError::InvalidArgument(
            "task status is invalid".to_owned(),
        )),
    }
}

fn task_status_from_proto(value: i32) -> Result<TaskStatus, ApiError> {
    match v1::TaskStatus::try_from(value) {
        Ok(v1::TaskStatus::Unspecified) => Err(ApiError::InvalidArgument(
            "task status must not be unspecified".to_owned(),
        )),
        Ok(v1::TaskStatus::Todo) => Ok(TaskStatus::Todo),
        Ok(v1::TaskStatus::InProgress) => Ok(TaskStatus::InProgress),
        Ok(v1::TaskStatus::Blocked) => Ok(TaskStatus::Blocked),
        Ok(v1::TaskStatus::Done) => Ok(TaskStatus::Done),
        Err(_) => Err(ApiError::InvalidArgument(
            "task status is invalid".to_owned(),
        )),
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

fn task_priority_from_proto_or_default(value: i32) -> Result<TaskPriority, ApiError> {
    match v1::TaskPriority::try_from(value) {
        Ok(v1::TaskPriority::Unspecified) => Ok(TaskPriority::Medium),
        Ok(v1::TaskPriority::None) => Ok(TaskPriority::None),
        Ok(v1::TaskPriority::Low) => Ok(TaskPriority::Low),
        Ok(v1::TaskPriority::Medium) => Ok(TaskPriority::Medium),
        Ok(v1::TaskPriority::High) => Ok(TaskPriority::High),
        Ok(v1::TaskPriority::Urgent) => Ok(TaskPriority::Urgent),
        Err(_) => Err(ApiError::InvalidArgument(
            "task priority is invalid".to_owned(),
        )),
    }
}

fn task_priority_from_proto(value: i32) -> Result<TaskPriority, ApiError> {
    match v1::TaskPriority::try_from(value) {
        Ok(v1::TaskPriority::Unspecified) => Err(ApiError::InvalidArgument(
            "task priority must not be unspecified".to_owned(),
        )),
        Ok(v1::TaskPriority::None) => Ok(TaskPriority::None),
        Ok(v1::TaskPriority::Low) => Ok(TaskPriority::Low),
        Ok(v1::TaskPriority::Medium) => Ok(TaskPriority::Medium),
        Ok(v1::TaskPriority::High) => Ok(TaskPriority::High),
        Ok(v1::TaskPriority::Urgent) => Ok(TaskPriority::Urgent),
        Err(_) => Err(ApiError::InvalidArgument(
            "task priority is invalid".to_owned(),
        )),
    }
}

pub fn reset_reason_to_string(value: ResetReason) -> &'static str {
    match value {
        ResetReason::RetentionGap => "retention_gap",
        ResetReason::AheadOfServer => "ahead_of_server",
        ResetReason::SchemaMismatch => "schema_mismatch",
        ResetReason::CorruptStream => "corrupt_stream",
        ResetReason::Backpressure => "backpressure",
    }
}

pub(crate) fn datetime_to_timestamp(value: DateTime<Utc>) -> prost_types::Timestamp {
    prost_types::Timestamp {
        seconds: value.timestamp(),
        nanos: value.timestamp_subsec_nanos() as i32,
    }
}

fn timestamp_to_datetime(value: &prost_types::Timestamp) -> Option<DateTime<Utc>> {
    DateTime::from_timestamp(value.seconds, u32::try_from(value.nanos).ok()?)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn error_status_contains_typed_conflict_detail() {
        let status = ApiError::Conflict {
            current_revision: Some(42),
            entity_id: Some(Uuid::nil()),
            current_entity_version: Some(7),
        }
        .to_status();

        let detail = error_detail(&status).expect("detail should decode");
        assert_eq!(status.code(), Code::Aborted);
        assert_eq!(detail.code, v1::ErrorCode::Conflict as i32);
        assert_eq!(detail.current_project_revision, Some(42));
        assert_eq!(detail.current_entity_version, Some(7));
    }

    #[test]
    fn workspace_command_digest_is_normalized() {
        let request = v1::ExecuteWorkspaceCommandRequest {
            command: Some(v1::WorkspaceCommandEnvelope {
                client_id: Uuid::new_v4().to_string(),
                command_id: Uuid::new_v4().to_string(),
                workspace_id: Uuid::new_v4().to_string(),
                expected_workspace_version: None,
                command: Some(v1::workspace_command_envelope::Command::CreateWorkspace(
                    v1::CreateWorkspaceCommand {
                        name: "  Acme  ".to_owned(),
                        color_hex: "#abcdef".to_owned(),
                    },
                )),
            }),
        };
        let parsed = parse_execute_workspace_command(&request).expect("workspace request");
        let mut canonical_request = request.clone();
        let command = canonical_request.command.as_mut().unwrap();
        command.expected_workspace_version = Some(0);
        let changed_color = command.command.as_mut().unwrap();
        if let v1::workspace_command_envelope::Command::CreateWorkspace(command) = changed_color {
            command.color_hex = "#ABCDEF".to_owned();
        }
        let replay = parse_execute_workspace_command(&canonical_request).expect("replay");
        assert_eq!(parsed.request_digest, replay.request_digest);
        assert_eq!(parsed.envelope.workspace_id, replay.envelope.workspace_id);
        assert_eq!(parsed.envelope.command_id, replay.envelope.command_id);
        assert_eq!(parsed.envelope.client_id, replay.envelope.client_id);
        assert_eq!(parsed.envelope.expected_workspace_version, None);
    }

    #[test]
    fn invalid_typed_command_is_rejected() {
        let request = v1::ExecuteCommandRequest { command: None };

        assert!(matches!(
            parse_execute_command(&request),
            Err(ApiError::InvalidArgument(_))
        ));
    }
}

#[cfg(test)]
mod workspace_invite_contract_tests {
    use super::*;

    #[test]
    fn invite_errors_preserve_structured_reason_in_error_detail() {
        for (code, expected_grpc, expected_error, expected_invite) in [
            (
                WorkspaceInviteErrorCode::Expired,
                Code::FailedPrecondition,
                v1::ErrorCode::FailedPrecondition,
                v1::WorkspaceInviteErrorCode::WorkspaceInviteErrorExpired,
            ),
            (
                WorkspaceInviteErrorCode::AlreadyAccepted,
                Code::AlreadyExists,
                v1::ErrorCode::AlreadyExists,
                v1::WorkspaceInviteErrorCode::WorkspaceInviteErrorAlreadyAccepted,
            ),
            (
                WorkspaceInviteErrorCode::RoleForbidden,
                Code::PermissionDenied,
                v1::ErrorCode::Forbidden,
                v1::WorkspaceInviteErrorCode::WorkspaceInviteErrorRoleForbidden,
            ),
        ] {
            let status = ApiError::WorkspaceInvite {
                code,
                message: "invite error".to_owned(),
                workspace_id: None,
            }
            .to_status();
            let detail = error_detail(&status).expect("invite detail");
            assert_eq!(status.code(), expected_grpc);
            assert_eq!(detail.code, expected_error as i32);
            assert_eq!(detail.workspace_invite_error, Some(expected_invite as i32));
        }
    }

    #[test]
    fn invite_link_proto_round_trip_rejects_wrong_status_and_bad_expiry() {
        let created_at = Utc::now();
        let link = WorkspaceInviteLink {
            id: "invite-01".to_owned(),
            workspace_id: Uuid::new_v4(),
            role: WorkspaceRole::Admin,
            status: WorkspaceInviteStatus::Pending,
            created_by: Uuid::new_v4(),
            created_at,
            expires_at: created_at + chrono::Duration::days(7),
            revoked_at: None,
            accepted_at: None,
            accepted_by: None,
        };
        let proto = workspace_invite_link_to_proto(&link);
        let decoded = workspace_invite_link_from_proto(proto.clone()).expect("round trip");
        assert_eq!(decoded, link);

        let mut unknown = proto;
        unknown.role = v1::WorkspaceRole::Unspecified as i32;
        assert!(workspace_invite_link_from_proto(unknown).is_err());
    }
}
