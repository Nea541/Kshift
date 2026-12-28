//! Shared JSON command envelopes for FFI and the headless CLI.

use chrono::NaiveDate;
use domain::{
    Change, ChangeEvent, Command, CommandEnvelope, Maybe, ProjectRole, TaskMutation, TaskPatch,
    TaskPriority, TaskRepeatRule, TaskStatus, WorkspaceCommand, WorkspaceCommandEnvelope,
    WorkspaceInviteAcceptRequest, WorkspaceInviteCreateRequest, WorkspaceInviteRevokeRequest,
    WorkspaceRole,
};
use serde::Deserialize;
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use uuid::Uuid;

use crate::ApiError;

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct CommandEnvelopeDto {
    client_id: String,
    command_id: String,
    project_id: String,
    #[serde(default)]
    expected_project_revision: Option<u64>,
    command: CommandDto,
}

#[derive(Debug, Deserialize)]
#[serde(tag = "type", content = "value", rename_all = "snake_case")]
enum CommandDto {
    CreateProject(CreateProjectDto),
    AddProjectMember(AddProjectMemberDto),
    CreateTask(CreateTaskDto),
    UpdateTask(Value),
    DeleteTask(DeleteTaskDto),
    BatchUpdateTasks(BatchUpdateTasksDto),
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct BatchUpdateTasksDto {
    mutations: Vec<TaskMutationDto>,
}

#[derive(Debug, Deserialize)]
#[serde(tag = "type", content = "value", rename_all = "snake_case")]
enum TaskMutationDto {
    #[serde(rename = "create_task")]
    Create(Box<CreateTaskDto>),
    #[serde(rename = "update_task")]
    Update(Value),
    #[serde(rename = "delete_task")]
    Delete(DeleteTaskDto),
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct CreateProjectDto {
    name: String,
    time_zone: String,
    #[serde(default, deserialize_with = "deserialize_non_null_option")]
    workspace_id: Option<String>,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct AddProjectMemberDto {
    user_id: String,
    role: ProjectRoleDto,
}

#[derive(Clone, Copy, Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct TaskTimeBlockDto {
    start_minute: u32,
    duration_minutes: u32,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct CreateTaskDto {
    title: String,
    #[serde(default)]
    description_markdown: String,
    status: TaskStatusDto,
    priority: TaskPriorityDto,
    #[serde(default)]
    assignee_ids: Vec<String>,
    planned_on: String,
    #[serde(default)]
    starts_on: Option<String>,
    #[serde(default)]
    due_on: Option<String>,
    #[serde(default)]
    tags: Vec<String>,
    #[serde(default)]
    parent_task_id: Option<String>,
    #[serde(default)]
    dependency_task_ids: Vec<String>,
    #[serde(default)]
    time_block: Option<TaskTimeBlockDto>,
    #[serde(default)]
    reminder_minutes_before: Option<u16>,
    #[serde(default)]
    repeat_rule: Option<String>,
    #[serde(default)]
    travel_minutes_before: Option<u16>,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct DeleteTaskDto {
    task_id: String,
    expected_entity_version: u64,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct TaskUpdateInputDto {
    client_id: String,
    command_id: String,
    project_id: String,
    expected_project_revision: u64,
    task_id: String,
    expected_entity_version: u64,
    patch: UpdateTaskPatchDto,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct UpdateTaskPatchDto {
    #[serde(default)]
    title: PatchField<String>,
    #[serde(default)]
    description_markdown: PatchField<String>,
    #[serde(default)]
    status: PatchField<TaskStatusDto>,
    #[serde(default)]
    priority: PatchField<TaskPriorityDto>,
    #[serde(default)]
    assignee_ids: PatchField<Vec<String>>,
    #[serde(default)]
    planned_on: PatchField<String>,
    #[serde(default)]
    starts_on: PatchField<String>,
    #[serde(default)]
    due_on: PatchField<String>,
    #[serde(default)]
    tags: PatchField<Vec<String>>,
    #[serde(default)]
    parent_task_id: PatchField<String>,
    #[serde(default)]
    dependency_task_ids: PatchField<Vec<String>>,
    #[serde(default)]
    time_block: PatchField<TaskTimeBlockDto>,
    #[serde(default)]
    reminder_minutes_before: PatchField<u16>,
    #[serde(default)]
    repeat_rule: PatchField<String>,
    #[serde(default)]
    travel_minutes_before: PatchField<u16>,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct ProjectCreateInputDto {
    client_id: String,
    command_id: String,
    project_id: String,
    #[serde(default)]
    expected_project_revision: Option<u64>,
    name: String,
    time_zone: String,
    #[serde(default, deserialize_with = "deserialize_non_null_option")]
    workspace_id: Option<String>,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct WorkspaceCommandInputDto {
    client_id: String,
    command_id: String,
    workspace_id: String,
    #[serde(default, deserialize_with = "deserialize_non_null_option")]
    expected_workspace_version: Option<u64>,
    command: WorkspaceCommandDto,
}

#[derive(Debug, Deserialize)]
#[serde(tag = "type", content = "value", rename_all = "snake_case")]
enum WorkspaceCommandDto {
    CreateWorkspace(CreateWorkspaceDto),
    UpdateWorkspace(UpdateWorkspaceDto),
    UpsertWorkspaceMember(UpsertWorkspaceMemberDto),
    RemoveWorkspaceMember(RemoveWorkspaceMemberDto),
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct CreateWorkspaceDto {
    name: String,
    color_hex: String,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct UpdateWorkspaceDto {
    #[serde(default, deserialize_with = "deserialize_non_null_option")]
    name: Option<String>,
    #[serde(default, deserialize_with = "deserialize_non_null_option")]
    color_hex: Option<String>,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct UpsertWorkspaceMemberDto {
    user_id: String,
    role: WorkspaceRoleDto,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct RemoveWorkspaceMemberDto {
    user_id: String,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct ProjectMemberAddInputDto {
    client_id: String,
    command_id: String,
    project_id: String,
    expected_project_revision: u64,
    user_id: String,
    role: ProjectRoleDto,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct TaskCreateInputDto {
    client_id: String,
    command_id: String,
    project_id: String,
    expected_project_revision: u64,
    draft: CreateTaskDto,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct TaskDeleteInputDto {
    client_id: String,
    command_id: String,
    project_id: String,
    #[serde(default)]
    expected_project_revision: Option<u64>,
    task_id: String,
    expected_entity_version: u64,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct TaskBatchUpdateInputDto {
    client_id: String,
    command_id: String,
    project_id: String,
    expected_project_revision: u64,
    mutations: Vec<TaskMutationDto>,
}

#[derive(Clone, Copy, Debug, Deserialize)]
#[serde(rename_all = "snake_case")]
enum ProjectRoleDto {
    Viewer,
    Editor,
    Admin,
}

#[derive(Clone, Copy, Debug, Deserialize)]
#[serde(rename_all = "snake_case")]
enum WorkspaceRoleDto {
    Owner,
    Admin,
    Member,
    Guest,
}

#[derive(Clone, Copy, Debug, Deserialize)]
#[serde(rename_all = "snake_case")]
enum TaskStatusDto {
    Todo,
    InProgress,
    Blocked,
    Done,
}

#[derive(Clone, Copy, Debug, Deserialize)]
#[serde(rename_all = "snake_case")]
enum TaskPriorityDto {
    None,
    Low,
    Medium,
    High,
    Urgent,
}

#[derive(Clone, Debug, Default)]
enum PatchField<T> {
    #[default]
    Unset,
    Null,
    Value(T),
}

impl<'de, T> Deserialize<'de> for PatchField<T>
where
    T: Deserialize<'de>,
{
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: serde::Deserializer<'de>,
    {
        Ok(Option::<T>::deserialize(deserializer)?.map_or(Self::Null, Self::Value))
    }
}

/// Parse and validate the shared nested command JSON used by FFI clients.
pub fn parse_command_json(bytes: &[u8]) -> Result<CommandEnvelope, ApiError> {
    let dto: CommandEnvelopeDto = serde_json::from_slice(bytes).map_err(invalid_json)?;
    let command = match dto.command {
        CommandDto::CreateProject(value) => Command::CreateProject {
            name: value.name,
            time_zone: value.time_zone,
            workspace_id: value
                .workspace_id
                .as_deref()
                .map(|value| parse_uuid("workspace_id", value))
                .transpose()?,
        },
        CommandDto::AddProjectMember(value) => Command::AddProjectMember {
            user_id: parse_uuid("user_id", &value.user_id)?,
            role: project_role(value.role),
        },
        CommandDto::CreateTask(value) => create_task_command(Uuid::new_v4(), value)?,
        CommandDto::UpdateTask(value) => update_task_command(value)?,
        CommandDto::DeleteTask(value) => Command::DeleteTask {
            task_id: parse_uuid("task_id", &value.task_id)?,
            expected_entity_version: value.expected_entity_version,
        },
        CommandDto::BatchUpdateTasks(value) => Command::BatchUpdateTasks {
            mutations: value
                .mutations
                .into_iter()
                .map(task_mutation)
                .collect::<Result<Vec<_>, _>>()?,
        },
    };
    let envelope = CommandEnvelope {
        client_id: parse_uuid("client_id", &dto.client_id)?,
        command_id: parse_uuid("command_id", &dto.command_id)?,
        project_id: parse_uuid("project_id", &dto.project_id)?,
        expected_revision: dto.expected_project_revision,
        command,
    };
    envelope.validate().map_err(ApiError::from)?;
    Ok(envelope)
}

/// One validated CLI capability command and its primary entity identity.
#[derive(Clone, Debug)]
pub struct ParsedCapabilityCommand {
    command: CommandEnvelope,
    entity_id: Option<Uuid>,
}

impl ParsedCapabilityCommand {
    /// Validated domain command envelope.
    pub fn command(&self) -> &CommandEnvelope {
        &self.command
    }

    /// Primary task identity when the command produces a task entity version.
    pub fn entity_id(&self) -> Option<Uuid> {
        self.entity_id
    }
}

/// Parse the strict snake_case Workspace command JSON used by FFI/CLI hosts.
pub fn parse_workspace_command_json(bytes: &[u8]) -> Result<WorkspaceCommandEnvelope, ApiError> {
    let dto: WorkspaceCommandInputDto = serde_json::from_slice(bytes).map_err(invalid_json)?;
    let command = match dto.command {
        WorkspaceCommandDto::CreateWorkspace(value) => WorkspaceCommand::CreateWorkspace {
            name: value.name,
            color_hex: value.color_hex,
        },
        WorkspaceCommandDto::UpdateWorkspace(value) => WorkspaceCommand::UpdateWorkspace {
            name: value.name,
            color_hex: value.color_hex,
        },
        WorkspaceCommandDto::UpsertWorkspaceMember(value) => {
            WorkspaceCommand::UpsertWorkspaceMember {
                user_id: parse_uuid("user_id", &value.user_id)?,
                role: workspace_role(value.role),
            }
        }
        WorkspaceCommandDto::RemoveWorkspaceMember(value) => {
            WorkspaceCommand::RemoveWorkspaceMember {
                user_id: parse_uuid("user_id", &value.user_id)?,
            }
        }
    };
    WorkspaceCommandEnvelope {
        client_id: parse_uuid("client_id", &dto.client_id)?,
        command_id: parse_uuid("command_id", &dto.command_id)?,
        workspace_id: parse_uuid("workspace_id", &dto.workspace_id)?,
        expected_workspace_version: dto.expected_workspace_version,
        command,
    }
    .normalized()
    .map_err(ApiError::from)
}

/// Parse strict snake_case JSON for one invite-link creation request.
pub fn parse_workspace_invite_create_json(
    bytes: &[u8],
) -> Result<WorkspaceInviteCreateRequest, ApiError> {
    let request: WorkspaceInviteCreateRequest =
        serde_json::from_slice(bytes).map_err(invalid_json)?;
    request.validate().map_err(ApiError::from)?;
    Ok(request)
}

/// Parse strict snake_case JSON for one invite-link revocation request.
pub fn parse_workspace_invite_revoke_json(
    bytes: &[u8],
) -> Result<WorkspaceInviteRevokeRequest, ApiError> {
    let request: WorkspaceInviteRevokeRequest =
        serde_json::from_slice(bytes).map_err(invalid_json)?;
    request.validate().map_err(ApiError::from)?;
    Ok(request)
}

/// Parse strict snake_case JSON for one invite-link acceptance request.
pub fn parse_workspace_invite_accept_json(
    bytes: &[u8],
) -> Result<WorkspaceInviteAcceptRequest, ApiError> {
    let request: WorkspaceInviteAcceptRequest =
        serde_json::from_slice(bytes).map_err(invalid_json)?;
    request.validate().map_err(ApiError::from)?;
    Ok(request)
}

/// Parse one flat CLI command for a write capability.
pub fn parse_capability_command_json(
    capability: &str,
    bytes: &[u8],
) -> Result<ParsedCapabilityCommand, ApiError> {
    match capability {
        "project.create" => {
            let dto: ProjectCreateInputDto = serde_json::from_slice(bytes).map_err(invalid_json)?;
            let envelope = CommandEnvelope {
                client_id: parse_uuid("client_id", &dto.client_id)?,
                command_id: parse_uuid("command_id", &dto.command_id)?,
                project_id: parse_uuid("project_id", &dto.project_id)?,
                expected_revision: dto.expected_project_revision,
                command: Command::CreateProject {
                    name: dto.name,
                    time_zone: dto.time_zone,
                    workspace_id: dto
                        .workspace_id
                        .as_deref()
                        .map(|value| parse_uuid("workspace_id", value))
                        .transpose()?,
                },
            };
            envelope.validate().map_err(ApiError::from)?;
            Ok(ParsedCapabilityCommand {
                command: envelope,
                entity_id: None,
            })
        }
        "project.member.add" => {
            let dto: ProjectMemberAddInputDto =
                serde_json::from_slice(bytes).map_err(invalid_json)?;
            let envelope = CommandEnvelope {
                client_id: parse_uuid("client_id", &dto.client_id)?,
                command_id: parse_uuid("command_id", &dto.command_id)?,
                project_id: parse_uuid("project_id", &dto.project_id)?,
                expected_revision: Some(dto.expected_project_revision),
                command: Command::AddProjectMember {
                    user_id: parse_uuid("user_id", &dto.user_id)?,
                    role: project_role(dto.role),
                },
            };
            envelope.validate().map_err(ApiError::from)?;
            Ok(ParsedCapabilityCommand {
                command: envelope,
                entity_id: None,
            })
        }
        "task.create" => {
            let dto: TaskCreateInputDto = serde_json::from_slice(bytes).map_err(invalid_json)?;
            let command_id = parse_uuid("command_id", &dto.command_id)?;
            let task_id = deterministic_entity_id(command_id, 0);
            let envelope = CommandEnvelope {
                client_id: parse_uuid("client_id", &dto.client_id)?,
                command_id,
                project_id: parse_uuid("project_id", &dto.project_id)?,
                expected_revision: Some(dto.expected_project_revision),
                command: create_task_command(task_id, dto.draft)?,
            };
            envelope.validate().map_err(ApiError::from)?;
            Ok(ParsedCapabilityCommand {
                command: envelope,
                entity_id: Some(task_id),
            })
        }
        "task.delete" => {
            let dto: TaskDeleteInputDto = serde_json::from_slice(bytes).map_err(invalid_json)?;
            let envelope = CommandEnvelope {
                client_id: parse_uuid("client_id", &dto.client_id)?,
                command_id: parse_uuid("command_id", &dto.command_id)?,
                project_id: parse_uuid("project_id", &dto.project_id)?,
                expected_revision: dto.expected_project_revision,
                command: Command::DeleteTask {
                    task_id: parse_uuid("task_id", &dto.task_id)?,
                    expected_entity_version: dto.expected_entity_version,
                },
            };
            envelope.validate().map_err(ApiError::from)?;
            Ok(ParsedCapabilityCommand {
                command: envelope,
                entity_id: None,
            })
        }
        "task.batch_update" => {
            let dto: TaskBatchUpdateInputDto =
                serde_json::from_slice(bytes).map_err(invalid_json)?;
            let command_id = parse_uuid("command_id", &dto.command_id)?;
            let mutations = dto
                .mutations
                .into_iter()
                .enumerate()
                .map(|(index, mutation)| task_mutation_with_seed(mutation, command_id, index))
                .collect::<Result<Vec<_>, _>>()?;
            let envelope = CommandEnvelope {
                client_id: parse_uuid("client_id", &dto.client_id)?,
                command_id,
                project_id: parse_uuid("project_id", &dto.project_id)?,
                expected_revision: Some(dto.expected_project_revision),
                command: Command::BatchUpdateTasks { mutations },
            };
            envelope.validate().map_err(ApiError::from)?;
            Ok(ParsedCapabilityCommand {
                command: envelope,
                entity_id: None,
            })
        }
        "task.update" => {
            let parsed = parse_task_update_json(bytes)?;
            Ok(ParsedCapabilityCommand {
                command: parsed.command,
                entity_id: Some(parsed.task_id),
            })
        }
        _ => Err(ApiError::InvalidArgument(format!(
            "unsupported CLI write capability: {capability}"
        ))),
    }
}

/// One validated canonical `task.update` command for the headless CLI.
#[derive(Clone, Debug)]
pub struct ParsedTaskUpdate {
    command: CommandEnvelope,
    task_id: Uuid,
}

impl ParsedTaskUpdate {
    /// Validated domain command envelope.
    pub fn command(&self) -> &CommandEnvelope {
        &self.command
    }

    /// Task identity used for entity-version projection.
    pub fn task_id(&self) -> Uuid {
        self.task_id
    }
}

/// Parse the canonical flat `task.update` JSON consumed by `kshift-cli`.
pub fn parse_task_update_json(bytes: &[u8]) -> Result<ParsedTaskUpdate, ApiError> {
    let dto: TaskUpdateInputDto = serde_json::from_slice(bytes).map_err(invalid_json)?;
    let envelope = CommandEnvelope {
        client_id: parse_uuid("client_id", &dto.client_id)?,
        command_id: parse_uuid("command_id", &dto.command_id)?,
        project_id: parse_uuid("project_id", &dto.project_id)?,
        expected_revision: Some(dto.expected_project_revision),
        command: Command::UpdateTask {
            task_id: parse_uuid("task_id", &dto.task_id)?,
            expected_entity_version: dto.expected_entity_version,
            patch: task_patch_from_dto(dto.patch)?,
        },
    };
    envelope.validate().map_err(ApiError::from)?;
    let task_id = match &envelope.command {
        Command::UpdateTask { task_id, .. } => *task_id,
        _ => unreachable!("task update parser must produce an update command"),
    };
    Ok(ParsedTaskUpdate {
        command: envelope,
        task_id,
    })
}

/// Serialize a command outcome into the shared adapter JSON shape.
///
/// When `entity_id` is supplied, the entity version is derived from the
/// authoritative task upsert in the committed event.
pub fn command_outcome_value(
    command_id: Uuid,
    revision: u64,
    event: &ChangeEvent,
    entity_id: Option<Uuid>,
) -> Result<Value, ApiError> {
    let mut value = json!({
        "command_id": command_id,
        "revision": revision,
        "event": change_event_value(event),
    });
    if let Some(entity_id) = entity_id {
        let entity_version = event
            .changes
            .iter()
            .find_map(|change| match change {
                Change::TaskCreated { task } | Change::TaskUpdated { task }
                    if task.id == entity_id =>
                {
                    Some(task.version)
                }
                _ => None,
            })
            .ok_or_else(|| {
                ApiError::FailedPrecondition(
                    "command event does not contain the updated task".to_owned(),
                )
            })?;
        value
            .as_object_mut()
            .expect("command outcome is an object")
            .insert("entity_version".to_owned(), json!(entity_version));
    }
    Ok(value)
}

/// Serialize one domain change event into the stable adapter JSON projection.
pub fn change_event_value(event: &ChangeEvent) -> Value {
    let changes = event.changes.iter().map(change_json).collect::<Vec<_>>();
    json!({
        "project_id": event.project_id,
        "revision": event.revision,
        "schema_version": event.schema_version,
        "command_id": event.command_id,
        "occurred_at": event.occurred_at,
        "changes": changes,
        "change": changes.first().cloned().unwrap_or(Value::Null),
    })
}

fn change_json(change: &Change) -> Value {
    match change {
        Change::ProjectUpserted { project } => json!({
            "type": "project_upserted",
            "value": {"project": project}
        }),
        Change::ProjectMemberUpserted { member } => json!({
            "type": "project_member_upserted",
            "value": {"member": member}
        }),
        Change::TaskCreated { task } => json!({
            "type": "task_created",
            "value": {"task": task}
        }),
        Change::TaskUpdated { task } => json!({
            "type": "task_updated",
            "value": {"task": task}
        }),
        Change::TaskDeleted { task_id } => json!({
            "type": "task_deleted",
            "value": {"task_id": task_id}
        }),
    }
}

fn deterministic_entity_id(command_id: Uuid, index: usize) -> Uuid {
    let mut hasher = Sha256::new();
    hasher.update(command_id.as_bytes());
    hasher.update((index as u64).to_be_bytes());
    let digest = hasher.finalize();
    let mut bytes = [0_u8; 16];
    bytes.copy_from_slice(&digest[..16]);
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    Uuid::from_bytes(bytes)
}

fn create_task_command(task_id: Uuid, value: CreateTaskDto) -> Result<Command, ApiError> {
    Ok(Command::CreateTask {
        task_id,
        title: value.title,
        description_markdown: value.description_markdown,
        status: task_status(value.status),
        priority: task_priority(value.priority),
        assignee_ids: parse_uuid_list("assignee_ids", value.assignee_ids)?,
        planned_on: parse_date("planned_on", &value.planned_on)?,
        starts_on: value
            .starts_on
            .as_deref()
            .map(|value| parse_date("starts_on", value))
            .transpose()?,
        due_on: value
            .due_on
            .as_deref()
            .map(|value| parse_date("due_on", value))
            .transpose()?,
        tags: value.tags,
        parent_task_id: value
            .parent_task_id
            .as_deref()
            .map(|value| parse_uuid("parent_task_id", value))
            .transpose()?,
        dependency_task_ids: parse_uuid_list("dependency_task_ids", value.dependency_task_ids)?,
        time_block: value.time_block.map(parse_time_block_dto).transpose()?,
        reminder_minutes_before: value.reminder_minutes_before,
        repeat_rule: value
            .repeat_rule
            .as_deref()
            .map(|value| parse_repeat_rule("repeat_rule", value))
            .transpose()?,
        travel_minutes_before: value
            .travel_minutes_before
            .map(|value| parse_travel_minutes("travel_minutes_before", value))
            .transpose()?,
    })
}

fn task_mutation_with_seed(
    value: TaskMutationDto,
    command_id: Uuid,
    index: usize,
) -> Result<TaskMutation, ApiError> {
    match value {
        TaskMutationDto::Create(value) => {
            let value = *value;
            let task_id = deterministic_entity_id(command_id, index + 1);
            let Command::CreateTask {
                task_id: _,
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
            } = create_task_command(task_id, value)?
            else {
                unreachable!("create_task_command must return a create command");
            };
            Ok(TaskMutation::CreateTask {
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
            })
        }
        TaskMutationDto::Update(value) => update_task_mutation(value),
        TaskMutationDto::Delete(value) => Ok(TaskMutation::DeleteTask {
            task_id: parse_uuid("task_id", &value.task_id)?,
            expected_entity_version: value.expected_entity_version,
        }),
    }
}

fn task_mutation(value: TaskMutationDto) -> Result<TaskMutation, ApiError> {
    match value {
        TaskMutationDto::Create(value) => {
            let value = *value;
            Ok(TaskMutation::CreateTask {
                task_id: Uuid::new_v4(),
                title: value.title,
                description_markdown: value.description_markdown,
                status: task_status(value.status),
                priority: task_priority(value.priority),
                assignee_ids: parse_uuid_list("assignee_ids", value.assignee_ids)?,
                planned_on: parse_date("planned_on", &value.planned_on)?,
                starts_on: value
                    .starts_on
                    .as_deref()
                    .map(|value| parse_date("starts_on", value))
                    .transpose()?,
                due_on: value
                    .due_on
                    .as_deref()
                    .map(|value| parse_date("due_on", value))
                    .transpose()?,
                tags: value.tags,
                parent_task_id: value
                    .parent_task_id
                    .as_deref()
                    .map(|value| parse_uuid("parent_task_id", value))
                    .transpose()?,
                dependency_task_ids: parse_uuid_list(
                    "dependency_task_ids",
                    value.dependency_task_ids,
                )?,
                time_block: value.time_block.map(parse_time_block_dto).transpose()?,
                reminder_minutes_before: value.reminder_minutes_before,
                repeat_rule: value
                    .repeat_rule
                    .as_deref()
                    .map(|value| parse_repeat_rule("repeat_rule", value))
                    .transpose()?,
                travel_minutes_before: value
                    .travel_minutes_before
                    .map(|value| parse_travel_minutes("travel_minutes_before", value))
                    .transpose()?,
            })
        }
        TaskMutationDto::Update(value) => update_task_mutation(value),
        TaskMutationDto::Delete(value) => Ok(TaskMutation::DeleteTask {
            task_id: parse_uuid("task_id", &value.task_id)?,
            expected_entity_version: value.expected_entity_version,
        }),
    }
}

fn update_task_command(value: Value) -> Result<Command, ApiError> {
    let (task_id, expected_entity_version, patch) = parse_update_task_value(value)?;
    Ok(Command::UpdateTask {
        task_id,
        expected_entity_version,
        patch,
    })
}

fn update_task_mutation(value: Value) -> Result<TaskMutation, ApiError> {
    let (task_id, expected_entity_version, patch) = parse_update_task_value(value)?;
    Ok(TaskMutation::UpdateTask {
        task_id,
        expected_entity_version,
        patch,
    })
}

fn parse_update_task_value(value: Value) -> Result<(Uuid, u64, TaskPatch), ApiError> {
    let Value::Object(mut object) = value else {
        return Err(ApiError::InvalidArgument(
            "update_task value must be an object".to_owned(),
        ));
    };
    let task_id = object.remove("task_id").ok_or_else(|| {
        ApiError::InvalidArgument("task_id is required for update_task".to_owned())
    })?;
    let expected_entity_version = object.remove("expected_entity_version").ok_or_else(|| {
        ApiError::InvalidArgument("expected_entity_version is required for update_task".to_owned())
    })?;
    let task_id: String = serde_json::from_value(task_id).map_err(|_| {
        ApiError::InvalidArgument("task_id must be a UUID string for update_task".to_owned())
    })?;
    let expected_entity_version: u64 =
        serde_json::from_value(expected_entity_version).map_err(|_| {
            ApiError::InvalidArgument(
                "expected_entity_version must be a nonzero integer for update_task".to_owned(),
            )
        })?;
    let patch: UpdateTaskPatchDto =
        serde_json::from_value(Value::Object(object)).map_err(|error| {
            ApiError::InvalidArgument(format!("invalid update_task patch: {error}"))
        })?;
    Ok((
        parse_uuid("task_id", &task_id)?,
        expected_entity_version,
        task_patch_from_dto(patch)?,
    ))
}

fn task_patch_from_dto(value: UpdateTaskPatchDto) -> Result<TaskPatch, ApiError> {
    Ok(TaskPatch {
        title: required_scalar("title", value.title, |value| value)?,
        description_markdown: required_scalar(
            "description_markdown",
            value.description_markdown,
            |value| value,
        )?,
        status: required_scalar("status", value.status, task_status)?,
        priority: required_scalar("priority", value.priority, task_priority)?,
        assignee_ids: required_uuid_list("assignee_ids", value.assignee_ids)?,
        planned_on: required_date("planned_on", value.planned_on)?,
        starts_on: optional_date("starts_on", value.starts_on)?,
        due_on: optional_date("due_on", value.due_on)?,
        tags: required_scalar("tags", value.tags, |value| value)?,
        parent_task_id: optional_uuid("parent_task_id", value.parent_task_id)?,
        dependency_task_ids: required_uuid_list("dependency_task_ids", value.dependency_task_ids)?,
        time_block: optional_time_block("time_block", value.time_block)?,
        reminder_minutes_before: optional_scalar(
            "reminder_minutes_before",
            value.reminder_minutes_before,
        )?,
        repeat_rule: optional_repeat_rule("repeat_rule", value.repeat_rule)?,
        travel_minutes_before: optional_travel_minutes(
            "travel_minutes_before",
            value.travel_minutes_before,
        )?,
    })
}

fn parse_repeat_rule(field: &'static str, value: &str) -> Result<TaskRepeatRule, ApiError> {
    TaskRepeatRule::parse(value).ok_or_else(|| {
        ApiError::InvalidArgument(format!(
            "{field} must be daily, weekly, monthly, yearly, or every:N:(day|week|month|year)"
        ))
    })
}

fn parse_travel_minutes(field: &'static str, value: u16) -> Result<u16, ApiError> {
    domain::validate_task_travel_minutes(value)
        .map_err(|error| ApiError::InvalidArgument(format!("{field}: {error}")))?;
    Ok(value)
}

fn optional_repeat_rule(
    field: &'static str,
    value: PatchField<String>,
) -> Result<Maybe<Option<TaskRepeatRule>>, ApiError> {
    match value {
        PatchField::Unset => Ok(Maybe::Unset),
        PatchField::Null => Ok(Maybe::Null),
        PatchField::Value(value) => Ok(Maybe::Value(Some(parse_repeat_rule(field, &value)?))),
    }
}

fn optional_travel_minutes(
    field: &'static str,
    value: PatchField<u16>,
) -> Result<Maybe<Option<u16>>, ApiError> {
    match value {
        PatchField::Unset => Ok(Maybe::Unset),
        PatchField::Null => Ok(Maybe::Null),
        PatchField::Value(value) => Ok(Maybe::Value(Some(parse_travel_minutes(field, value)?))),
    }
}

fn parse_time_block_dto(value: TaskTimeBlockDto) -> Result<domain::TaskTimeBlock, ApiError> {
    let start_minute = u16::try_from(value.start_minute).map_err(|_| {
        ApiError::InvalidArgument("time_block.start_minute must be in 0..1439".to_owned())
    })?;
    let duration_minutes = u16::try_from(value.duration_minutes).map_err(|_| {
        ApiError::InvalidArgument("time_block.duration_minutes must be in 15..1440".to_owned())
    })?;
    let block = domain::TaskTimeBlock {
        start_minute,
        duration_minutes,
    };
    domain::validate_task_time_block(&block).map_err(ApiError::from)?;
    Ok(block)
}

fn optional_time_block(
    field: &'static str,
    value: PatchField<TaskTimeBlockDto>,
) -> Result<Maybe<Option<domain::TaskTimeBlock>>, ApiError> {
    match value {
        PatchField::Unset => Ok(Maybe::Unset),
        PatchField::Null => Ok(Maybe::Null),
        PatchField::Value(value) => Ok(Maybe::Value(Some(
            parse_time_block_dto(value)
                .map_err(|error| ApiError::InvalidArgument(format!("{field}: {error}")))?,
        ))),
    }
}

fn required_scalar<T, U>(
    field: &'static str,
    value: PatchField<T>,
    map: impl FnOnce(T) -> U,
) -> Result<Maybe<U>, ApiError> {
    match value {
        PatchField::Unset => Ok(Maybe::Unset),
        PatchField::Null => Err(patch_null_error(field)),
        PatchField::Value(value) => Ok(Maybe::Value(map(value))),
    }
}

fn optional_scalar<T>(
    _field: &'static str,
    value: PatchField<T>,
) -> Result<Maybe<Option<T>>, ApiError> {
    match value {
        PatchField::Unset => Ok(Maybe::Unset),
        PatchField::Null => Ok(Maybe::Null),
        PatchField::Value(value) => Ok(Maybe::Value(Some(value))),
    }
}

fn required_uuid_list(
    field: &'static str,
    value: PatchField<Vec<String>>,
) -> Result<Maybe<Vec<Uuid>>, ApiError> {
    match value {
        PatchField::Unset => Ok(Maybe::Unset),
        PatchField::Null => Err(patch_null_error(field)),
        PatchField::Value(values) => Ok(Maybe::Value(parse_uuid_list(field, values)?)),
    }
}

fn required_date(
    field: &'static str,
    value: PatchField<String>,
) -> Result<Maybe<NaiveDate>, ApiError> {
    match value {
        PatchField::Unset => Ok(Maybe::Unset),
        PatchField::Null => Err(patch_null_error(field)),
        PatchField::Value(value) => Ok(Maybe::Value(parse_date(field, &value)?)),
    }
}

fn optional_date(
    field: &'static str,
    value: PatchField<String>,
) -> Result<Maybe<Option<NaiveDate>>, ApiError> {
    match value {
        PatchField::Unset => Ok(Maybe::Unset),
        PatchField::Null => Ok(Maybe::Null),
        PatchField::Value(value) if value.is_empty() => Ok(Maybe::Null),
        PatchField::Value(value) => Ok(Maybe::Value(Some(parse_date(field, &value)?))),
    }
}

fn optional_uuid(
    field: &'static str,
    value: PatchField<String>,
) -> Result<Maybe<Option<Uuid>>, ApiError> {
    match value {
        PatchField::Unset => Ok(Maybe::Unset),
        PatchField::Null => Ok(Maybe::Null),
        PatchField::Value(value) if value.is_empty() => Ok(Maybe::Null),
        PatchField::Value(value) => Ok(Maybe::Value(Some(parse_uuid(field, &value)?))),
    }
}

fn patch_null_error(field: &'static str) -> ApiError {
    ApiError::InvalidArgument(format!("patch.{field} cannot be null"))
}

fn parse_uuid_list(field: &'static str, values: Vec<String>) -> Result<Vec<Uuid>, ApiError> {
    values
        .iter()
        .map(|value| parse_uuid(field, value))
        .collect()
}

fn parse_uuid(field: &'static str, value: &str) -> Result<Uuid, ApiError> {
    Uuid::parse_str(value).map_err(|_| ApiError::InvalidArgument(format!("{field} must be a UUID")))
}

fn parse_date(field: &'static str, value: &str) -> Result<NaiveDate, ApiError> {
    NaiveDate::parse_from_str(value, "%Y-%m-%d")
        .map_err(|_| ApiError::InvalidArgument(format!("{field} must use YYYY-MM-DD")))
}

fn deserialize_non_null_option<'de, D, T>(deserializer: D) -> Result<Option<T>, D::Error>
where
    D: serde::Deserializer<'de>,
    T: serde::de::DeserializeOwned,
{
    match Option::<serde_json::Value>::deserialize(deserializer)? {
        None => Err(serde::de::Error::custom("explicit null is not allowed")),
        Some(value) => serde_json::from_value(value)
            .map(Some)
            .map_err(serde::de::Error::custom),
    }
}

fn invalid_json(error: serde_json::Error) -> ApiError {
    ApiError::InvalidArgument(format!("invalid command JSON: {error}"))
}

fn project_role(value: ProjectRoleDto) -> ProjectRole {
    match value {
        ProjectRoleDto::Viewer => ProjectRole::Viewer,
        ProjectRoleDto::Editor => ProjectRole::Editor,
        ProjectRoleDto::Admin => ProjectRole::Admin,
    }
}

fn workspace_role(value: WorkspaceRoleDto) -> WorkspaceRole {
    match value {
        WorkspaceRoleDto::Owner => WorkspaceRole::Owner,
        WorkspaceRoleDto::Admin => WorkspaceRole::Admin,
        WorkspaceRoleDto::Member => WorkspaceRole::Member,
        WorkspaceRoleDto::Guest => WorkspaceRole::Guest,
    }
}

fn task_status(value: TaskStatusDto) -> TaskStatus {
    match value {
        TaskStatusDto::Todo => TaskStatus::Todo,
        TaskStatusDto::InProgress => TaskStatus::InProgress,
        TaskStatusDto::Blocked => TaskStatus::Blocked,
        TaskStatusDto::Done => TaskStatus::Done,
    }
}

fn task_priority(value: TaskPriorityDto) -> TaskPriority {
    match value {
        TaskPriorityDto::None => TaskPriority::None,
        TaskPriorityDto::Low => TaskPriority::Low,
        TaskPriorityDto::Medium => TaskPriority::Medium,
        TaskPriorityDto::High => TaskPriority::High,
        TaskPriorityDto::Urgent => TaskPriority::Urgent,
    }
}

#[cfg(test)]
mod tests {
    use chrono::TimeZone;

    use super::*;

    const COMMAND_ID: &str = "33333333-3333-4333-8333-333333333333";
    const PROJECT_ID: &str = "11111111-1111-4111-8111-111111111111";
    const TASK_ID: &str = "44444444-4444-4444-8444-444444444444";

    fn cli_task_update_with_patch(patch: Value) -> Value {
        json!({
            "client_id": "22222222-2222-4222-8222-222222222222",
            "command_id": COMMAND_ID,
            "project_id": PROJECT_ID,
            "expected_project_revision": 4,
            "task_id": TASK_ID,
            "expected_entity_version": 2,
            "patch": patch
        })
    }

    fn ffi_task_update_with_patch(patch: Value) -> Value {
        let mut value = json!({
            "task_id": TASK_ID,
            "expected_entity_version": 2
        });
        for (key, patch_value) in patch.as_object().expect("patch object") {
            value[key] = patch_value.clone();
        }
        json!({
            "client_id": "22222222-2222-4222-8222-222222222222",
            "command_id": COMMAND_ID,
            "project_id": PROJECT_ID,
            "expected_project_revision": 4,
            "command": {
                "type": "update_task",
                "value": value
            }
        })
    }

    #[test]
    fn flat_cli_update_preserves_absent_null_and_value() {
        let input = json!({
            "client_id": "22222222-2222-4222-8222-222222222222",
            "command_id": COMMAND_ID,
            "project_id": PROJECT_ID,
            "expected_project_revision": 4,
            "task_id": TASK_ID,
            "expected_entity_version": 2,
            "patch": {
                "title": "Updated",
                "starts_on": null
            }
        });
        let parsed = parse_task_update_json(&serde_json::to_vec(&input).unwrap()).unwrap();
        let Command::UpdateTask { patch, .. } = &parsed.command().command else {
            panic!("expected update command");
        };
        let patch = patch.clone();
        assert!(matches!(patch.title, Maybe::Value(ref value) if value == "Updated"));
        assert!(matches!(patch.starts_on, Maybe::Null));
        assert!(matches!(patch.due_on, Maybe::Unset));
    }

    #[test]
    fn flat_cli_update_requires_project_revision_and_rejects_unknown_patch_fields() {
        let missing = json!({
            "client_id": "22222222-2222-4222-8222-222222222222",
            "command_id": COMMAND_ID,
            "project_id": PROJECT_ID,
            "task_id": TASK_ID,
            "expected_entity_version": 2,
            "patch": {"title": "Updated"}
        });
        assert!(parse_task_update_json(&serde_json::to_vec(&missing).unwrap()).is_err());

        let unknown = json!({
            "client_id": "22222222-2222-4222-8222-222222222222",
            "command_id": COMMAND_ID,
            "project_id": PROJECT_ID,
            "expected_project_revision": 4,
            "task_id": TASK_ID,
            "expected_entity_version": 2,
            "patch": {"unknown": "Updated"}
        });
        assert!(parse_task_update_json(&serde_json::to_vec(&unknown).unwrap()).is_err());
    }

    #[test]
    fn non_nullable_patch_fields_are_rejected_by_both_json_shapes() {
        for field in [
            "title",
            "description_markdown",
            "status",
            "priority",
            "assignee_ids",
            "planned_on",
            "tags",
            "dependency_task_ids",
        ] {
            let patch = json!({field: null});
            assert!(
                parse_task_update_json(
                    &serde_json::to_vec(&cli_task_update_with_patch(patch.clone())).unwrap()
                )
                .is_err(),
                "CLI accepted null for {field}"
            );
            assert!(
                parse_command_json(
                    &serde_json::to_vec(&ffi_task_update_with_patch(patch)).unwrap()
                )
                .is_err(),
                "FFI accepted null for {field}"
            );
        }
    }

    #[test]
    fn nullable_patch_fields_preserve_explicit_null_in_both_json_shapes() {
        let patch_json = json!({
            "starts_on": null,
            "due_on": null,
            "parent_task_id": null
        });
        let cli = parse_task_update_json(
            &serde_json::to_vec(&cli_task_update_with_patch(patch_json.clone())).unwrap(),
        )
        .unwrap();
        let Command::UpdateTask { patch, .. } = cli.command().command.clone() else {
            panic!("expected update command");
        };
        assert!(matches!(patch.starts_on, Maybe::Null));
        assert!(matches!(patch.due_on, Maybe::Null));
        assert!(matches!(patch.parent_task_id, Maybe::Null));

        let ffi = parse_command_json(
            &serde_json::to_vec(&ffi_task_update_with_patch(patch_json)).unwrap(),
        )
        .unwrap();
        let Command::UpdateTask { patch, .. } = ffi.command else {
            panic!("expected update command");
        };
        assert!(matches!(patch.starts_on, Maybe::Null));
        assert!(matches!(patch.due_on, Maybe::Null));
        assert!(matches!(patch.parent_task_id, Maybe::Null));
    }

    #[test]
    fn flat_project_and_member_commands_parse() {
        let create = json!({
            "client_id": "22222222-2222-4222-8222-222222222222",
            "command_id": COMMAND_ID,
            "project_id": PROJECT_ID,
            "name": "CLI Project",
            "time_zone": "UTC"
        });
        let parsed =
            parse_capability_command_json("project.create", &serde_json::to_vec(&create).unwrap())
                .unwrap();
        assert!(matches!(
            parsed.command().command,
            Command::CreateProject { .. }
        ));

        let member = json!({
            "client_id": "22222222-2222-4222-8222-222222222222",
            "command_id": COMMAND_ID,
            "project_id": PROJECT_ID,
            "expected_project_revision": 1,
            "user_id": "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee",
            "role": "viewer"
        });
        let parsed = parse_capability_command_json(
            "project.member.add",
            &serde_json::to_vec(&member).unwrap(),
        )
        .unwrap();
        assert!(matches!(
            parsed.command().command,
            Command::AddProjectMember { .. }
        ));
    }

    #[test]
    fn flat_task_create_is_deterministic_across_parses() {
        let input = json!({
            "client_id": "22222222-2222-4222-8222-222222222222",
            "command_id": COMMAND_ID,
            "project_id": PROJECT_ID,
            "expected_project_revision": 4,
            "draft": {
                "title": "CLI task",
                "status": "todo",
                "priority": "medium",
                "assignee_ids": [],
                "planned_on": "2026-12-02"
            }
        });
        let first =
            parse_capability_command_json("task.create", &serde_json::to_vec(&input).unwrap())
                .unwrap();
        let second =
            parse_capability_command_json("task.create", &serde_json::to_vec(&input).unwrap())
                .unwrap();
        let Command::CreateTask {
            task_id: first_id, ..
        } = first.command().command
        else {
            panic!("expected create task");
        };
        let Command::CreateTask {
            task_id: second_id, ..
        } = second.command().command
        else {
            panic!("expected create task");
        };
        assert_eq!(first_id, second_id);
        assert_eq!(first.entity_id(), Some(first_id));
    }

    #[test]
    fn flat_task_batch_and_delete_commands_parse() {
        let batch = json!({
            "client_id": "22222222-2222-4222-8222-222222222222",
            "command_id": COMMAND_ID,
            "project_id": PROJECT_ID,
            "expected_project_revision": 4,
            "mutations": [
                {
                    "type": "create_task",
                    "value": {
                        "title": "Batch task",
                        "status": "todo",
                        "priority": "medium",
                        "assignee_ids": [],
                        "planned_on": "2026-12-02"
                    }
                },
                {
                    "type": "delete_task",
                    "value": {
                        "task_id": TASK_ID,
                        "expected_entity_version": 2
                    }
                }
            ]
        });
        let parsed = parse_capability_command_json(
            "task.batch_update",
            &serde_json::to_vec(&batch).unwrap(),
        )
        .unwrap();
        let Command::BatchUpdateTasks { mutations } = &parsed.command().command else {
            panic!("expected batch command");
        };
        assert_eq!(mutations.len(), 2);

        let delete = json!({
            "client_id": "22222222-2222-4222-8222-222222222222",
            "command_id": "55555555-5555-4555-8555-555555555555",
            "project_id": PROJECT_ID,
            "task_id": TASK_ID,
            "expected_entity_version": 2
        });
        let parsed =
            parse_capability_command_json("task.delete", &serde_json::to_vec(&delete).unwrap())
                .unwrap();
        assert!(matches!(
            parsed.command().command,
            Command::DeleteTask { .. }
        ));
    }

    #[test]
    fn command_outcome_includes_authoritative_entity_version() {
        let task_id = Uuid::parse_str(TASK_ID).unwrap();
        let event = ChangeEvent {
            project_id: Uuid::parse_str(PROJECT_ID).unwrap(),
            revision: 5,
            schema_version: 1,
            command_id: Uuid::parse_str(COMMAND_ID).unwrap(),
            occurred_at: chrono::Utc
                .with_ymd_and_hms(2026, 12, 1, 0, 0, 0)
                .single()
                .unwrap(),
            changes: vec![Change::TaskUpdated {
                task: domain::Task {
                    id: task_id,
                    project_id: Uuid::parse_str(PROJECT_ID).unwrap(),
                    title: "Updated task".to_owned(),
                    description_markdown: String::new(),
                    status: TaskStatus::Done,
                    priority: TaskPriority::Medium,
                    assignee_ids: Vec::new(),
                    planned_on: NaiveDate::from_ymd_opt(2026, 12, 1).unwrap(),
                    starts_on: None,
                    due_on: None,
                    tags: Vec::new(),
                    parent_task_id: None,
                    dependency_task_ids: Vec::new(),
                    version: 3,
                    created_by: Uuid::parse_str("22222222-2222-4222-8222-222222222222").unwrap(),
                    updated_by: Uuid::parse_str("22222222-2222-4222-8222-222222222222").unwrap(),
                    created_at: chrono::Utc
                        .with_ymd_and_hms(2026, 12, 1, 0, 0, 0)
                        .single()
                        .unwrap(),
                    updated_at: chrono::Utc
                        .with_ymd_and_hms(2026, 12, 1, 0, 0, 0)
                        .single()
                        .unwrap(),
                    time_block: None,
                    reminder_minutes_before: None,
                    repeat_rule: None,
                    travel_minutes_before: None,
                },
            }],
        };
        let value = command_outcome_value(
            Uuid::parse_str(COMMAND_ID).unwrap(),
            5,
            &event,
            Some(task_id),
        )
        .unwrap();
        let canonical: Value = serde_json::from_str(include_str!(
            "../../../capabilities/fixtures/task.update.canonical.output.json"
        ))
        .unwrap();
        let ffi: Value = serde_json::from_str(include_str!(
            "../../../capabilities/fixtures/task.update.ffi.output.json"
        ))
        .unwrap();
        assert_eq!(canonical, ffi);
        assert_eq!(value, canonical);
        assert_eq!(value["entity_version"], 3);
        assert_eq!(value["event"]["changes"][0]["type"], "task_updated");
    }
}

#[cfg(test)]
mod time_block_json_tests {
    use super::*;

    const CLIENT_ID: &str = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee";
    const COMMAND_ID: &str = "99999999-8888-4777-8666-555555555555";
    const PROJECT_ID: &str = "11111111-2222-4333-8444-555555555555";
    const TASK_ID: &str = "22222222-2222-4222-8222-222222222222";

    fn update(patch: Value) -> Result<CommandEnvelope, ApiError> {
        let mut payload = json!({
            "client_id": CLIENT_ID,
            "command_id": COMMAND_ID,
            "project_id": PROJECT_ID,
            "expected_project_revision": 4,
            "command": {"type": "update_task", "value": {
                "task_id": TASK_ID,
                "expected_entity_version": 2
            }}
        });
        for (key, value) in patch.as_object().expect("patch object") {
            payload["command"]["value"][key] = value.clone();
        }
        parse_command_json(&serde_json::to_vec(&payload).unwrap())
    }

    #[test]
    fn create_task_parses_optional_time_block() {
        let payload = json!({
            "client_id": CLIENT_ID,
            "command_id": COMMAND_ID,
            "project_id": PROJECT_ID,
            "expected_project_revision": 4,
            "command": {"type": "create_task", "value": {
                "title": "Timed task",
                "status": "todo",
                "priority": "medium",
                "planned_on": "2026-12-19",
                "time_block": {"start_minute": 540, "duration_minutes": 90}
            }}
        });
        let envelope = parse_command_json(&serde_json::to_vec(&payload).unwrap()).unwrap();
        let Command::CreateTask { time_block, .. } = envelope.command else {
            panic!("expected create task");
        };
        assert_eq!(
            time_block,
            Some(domain::TaskTimeBlock {
                start_minute: 540,
                duration_minutes: 90
            })
        );
    }

    #[test]
    fn update_task_distinguishes_keep_clear_and_set_time_block() {
        let keep = update(json!({"title": "No time block change"})).unwrap();
        let Command::UpdateTask { patch, .. } = keep.command else {
            panic!("expected update");
        };
        assert_eq!(patch.time_block, Maybe::Unset);

        let clear = update(json!({"time_block": null})).unwrap();
        let Command::UpdateTask { patch, .. } = clear.command else {
            panic!("expected update");
        };
        assert_eq!(patch.time_block, Maybe::Null);

        let set =
            update(json!({"time_block": {"start_minute": 1380, "duration_minutes": 120}})).unwrap();
        let Command::UpdateTask { patch, .. } = set.command else {
            panic!("expected update");
        };
        assert_eq!(
            patch.time_block,
            Maybe::Value(Some(domain::TaskTimeBlock {
                start_minute: 1380,
                duration_minutes: 120
            }))
        );
    }

    #[test]
    fn invalid_time_block_is_rejected() {
        for patch in [
            json!({"time_block": {"start_minute": 1440, "duration_minutes": 60}}),
            json!({"time_block": {"start_minute": 540, "duration_minutes": 5}}),
            json!({"time_block": {"start_minute": 545, "duration_minutes": 60}}),
            json!({"time_block": {"start_minute": 540}}),
        ] {
            assert!(matches!(update(patch), Err(ApiError::InvalidArgument(_))));
        }
    }
}

#[cfg(test)]
mod reminder_json_tests {
    use super::*;

    const CLIENT_ID: &str = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee";
    const COMMAND_ID: &str = "99999999-8888-4777-8666-555555555555";
    const PROJECT_ID: &str = "11111111-2222-4333-8444-555555555555";
    const TASK_ID: &str = "22222222-2222-4222-8222-222222222222";

    fn update(value: Value) -> Result<CommandEnvelope, ApiError> {
        parse_command_json(
            serde_json::to_vec(&serde_json::json!({
                "client_id": CLIENT_ID,
                "command_id": COMMAND_ID,
                "project_id": PROJECT_ID,
                "expected_project_revision": 7,
                "command": {"type": "update_task", "value": value}
            }))
            .unwrap()
            .as_slice(),
        )
    }

    #[test]
    fn create_task_parses_reminder() {
        let envelope = parse_command_json(
            serde_json::to_vec(&serde_json::json!({
                "client_id": CLIENT_ID,
                "command_id": COMMAND_ID,
                "project_id": PROJECT_ID,
                "expected_project_revision": 7,
                "command": {
                    "type": "create_task",
                    "value": {
                        "title": "Reminder",
                        "status": "todo",
                        "priority": "medium",
                        "planned_on": "2026-12-24",
                        "reminder_minutes_before": 15
                    }
                }
            }))
            .unwrap()
            .as_slice(),
        )
        .unwrap();
        let Command::CreateTask {
            reminder_minutes_before,
            ..
        } = envelope.command
        else {
            panic!("expected create task");
        };
        assert_eq!(reminder_minutes_before, Some(15));
    }

    #[test]
    fn update_task_distinguishes_keep_clear_and_set_reminder() {
        let Command::UpdateTask { patch, .. } = update(serde_json::json!({"task_id": TASK_ID, "expected_entity_version": 2, "title": "Reminder task"})).unwrap().command else {
            panic!("expected update");
        };
        assert_eq!(patch.reminder_minutes_before, Maybe::Unset);

        let Command::UpdateTask { patch, .. } = update(serde_json::json!({"task_id": TASK_ID, "expected_entity_version": 2, "title": "Reminder task", "reminder_minutes_before": null})).unwrap().command else {
            panic!("expected update");
        };
        assert_eq!(patch.reminder_minutes_before, Maybe::Null);

        let Command::UpdateTask { patch, .. } = update(serde_json::json!({"task_id": TASK_ID, "expected_entity_version": 2, "title": "Reminder task", "reminder_minutes_before": 30})).unwrap().command else {
            panic!("expected update");
        };
        assert_eq!(patch.reminder_minutes_before, Maybe::Value(Some(30)));
    }

    #[test]
    fn invalid_reminder_is_rejected() {
        assert!(update(serde_json::json!({"task_id": TASK_ID, "expected_entity_version": 2, "reminder_minutes_before": 6})).is_err());
        assert!(update(serde_json::json!({"task_id": TASK_ID, "expected_entity_version": 2, "reminder_minutes_before": 10085})).is_err());
    }
}

#[cfg(test)]
mod repeat_travel_json_tests {
    use super::*;

    const CLIENT_ID: &str = "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee";
    const COMMAND_ID: &str = "99999999-8888-4777-8666-555555555555";
    const PROJECT_ID: &str = "11111111-2222-4333-8444-555555555555";
    const TASK_ID: &str = "22222222-2222-4222-8222-222222222222";

    fn update(value: Value) -> Result<CommandEnvelope, ApiError> {
        parse_command_json(
            serde_json::to_vec(&serde_json::json!({
                "client_id": CLIENT_ID,
                "command_id": COMMAND_ID,
                "project_id": PROJECT_ID,
                "expected_project_revision": 7,
                "command": {"type": "update_task", "value": value}
            }))
            .unwrap()
            .as_slice(),
        )
    }

    #[test]
    fn create_task_parses_repeat_and_travel() {
        let envelope = parse_command_json(
            serde_json::to_vec(&serde_json::json!({
                "client_id": CLIENT_ID,
                "command_id": COMMAND_ID,
                "project_id": PROJECT_ID,
                "expected_project_revision": 7,
                "command": {
                    "type": "create_task",
                    "value": {
                        "title": "Recurring commute",
                        "status": "todo",
                        "priority": "medium",
                        "planned_on": "2026-12-24",
                        "repeat_rule": "every:2:week",
                        "travel_minutes_before": 30
                    }
                }
            }))
            .unwrap()
            .as_slice(),
        )
        .unwrap();
        let Command::CreateTask {
            repeat_rule,
            travel_minutes_before,
            ..
        } = envelope.command
        else {
            panic!("expected create task");
        };
        assert_eq!(
            repeat_rule,
            Some(TaskRepeatRule::Every {
                interval: 2,
                unit: domain::TaskRepeatUnit::Week,
            })
        );
        assert_eq!(travel_minutes_before, Some(30));
    }

    #[test]
    fn update_task_distinguishes_keep_clear_and_set_repeat_and_travel() {
        let Command::UpdateTask { patch, .. } = update(serde_json::json!({
            "task_id": TASK_ID,
            "expected_entity_version": 2,
            "title": "Keep schedule options"
        }))
        .unwrap()
        .command
        else {
            panic!("expected update");
        };
        assert_eq!(patch.repeat_rule, Maybe::Unset);
        assert_eq!(patch.travel_minutes_before, Maybe::Unset);

        let Command::UpdateTask { patch, .. } = update(serde_json::json!({
            "task_id": TASK_ID,
            "expected_entity_version": 2,
            "repeat_rule": null,
            "travel_minutes_before": null
        }))
        .unwrap()
        .command
        else {
            panic!("expected update");
        };
        assert_eq!(patch.repeat_rule, Maybe::Null);
        assert_eq!(patch.travel_minutes_before, Maybe::Null);

        let Command::UpdateTask { patch, .. } = update(serde_json::json!({
            "task_id": TASK_ID,
            "expected_entity_version": 2,
            "repeat_rule": "every:1:month",
            "travel_minutes_before": 60
        }))
        .unwrap()
        .command
        else {
            panic!("expected update");
        };
        assert_eq!(
            patch.repeat_rule,
            Maybe::Value(Some(TaskRepeatRule::Monthly))
        );
        assert_eq!(patch.travel_minutes_before, Maybe::Value(Some(60)));
    }

    #[test]
    fn invalid_repeat_and_travel_are_rejected() {
        for invalid in [
            "hourly",
            "every:0:day",
            "every:100:day",
            "every:2:fortnight",
        ] {
            assert!(update(serde_json::json!({
                "task_id": TASK_ID,
                "expected_entity_version": 2,
                "repeat_rule": invalid
            }))
            .is_err());
        }
        for minutes in [0, 1, 6, 1_445, 65_535] {
            assert!(update(serde_json::json!({
                "task_id": TASK_ID,
                "expected_entity_version": 2,
                "travel_minutes_before": minutes
            }))
            .is_err());
        }
    }
}
