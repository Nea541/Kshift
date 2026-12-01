//! Shared JSON command envelopes for FFI and the headless CLI.

use chrono::NaiveDate;
use domain::{
    Change, ChangeEvent, Command, CommandEnvelope, Maybe, ProjectRole, TaskMutation, TaskPatch,
    TaskPriority, TaskStatus,
};
use serde::Deserialize;
use serde_json::{json, Value};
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
    UpdateTask(UpdateTaskDto),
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
    Create(CreateTaskDto),
    #[serde(rename = "update_task")]
    Update(UpdateTaskDto),
    #[serde(rename = "delete_task")]
    Delete(DeleteTaskDto),
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct CreateProjectDto {
    name: String,
    time_zone: String,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct AddProjectMemberDto {
    user_id: String,
    role: ProjectRoleDto,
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
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct UpdateTaskDto {
    task_id: String,
    expected_entity_version: u64,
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
    patch: TaskPatchDto,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct TaskPatchDto {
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
        },
        CommandDto::AddProjectMember(value) => Command::AddProjectMember {
            user_id: parse_uuid("user_id", &value.user_id)?,
            role: project_role(value.role),
        },
        CommandDto::CreateTask(value) => Command::CreateTask {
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
            dependency_task_ids: parse_uuid_list("dependency_task_ids", value.dependency_task_ids)?,
        },
        CommandDto::UpdateTask(value) => Command::UpdateTask {
            task_id: parse_uuid("task_id", &value.task_id)?,
            expected_entity_version: value.expected_entity_version,
            patch: task_patch_from_update(value)?,
        },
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

fn task_mutation(value: TaskMutationDto) -> Result<TaskMutation, ApiError> {
    match value {
        TaskMutationDto::Create(value) => Ok(TaskMutation::CreateTask {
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
            dependency_task_ids: parse_uuid_list("dependency_task_ids", value.dependency_task_ids)?,
        }),
        TaskMutationDto::Update(value) => Ok(TaskMutation::UpdateTask {
            task_id: parse_uuid("task_id", &value.task_id)?,
            expected_entity_version: value.expected_entity_version,
            patch: task_patch_from_update(value)?,
        }),
        TaskMutationDto::Delete(value) => Ok(TaskMutation::DeleteTask {
            task_id: parse_uuid("task_id", &value.task_id)?,
            expected_entity_version: value.expected_entity_version,
        }),
    }
}

fn task_patch_from_update(value: UpdateTaskDto) -> Result<TaskPatch, ApiError> {
    task_patch_from_fields(
        value.title,
        value.description_markdown,
        value.status,
        value.priority,
        value.assignee_ids,
        value.planned_on,
        value.starts_on,
        value.due_on,
        value.tags,
        value.parent_task_id,
        value.dependency_task_ids,
    )
}

fn task_patch_from_dto(value: TaskPatchDto) -> Result<TaskPatch, ApiError> {
    task_patch_from_fields(
        value.title,
        value.description_markdown,
        value.status,
        value.priority,
        value.assignee_ids,
        value.planned_on,
        value.starts_on,
        value.due_on,
        value.tags,
        value.parent_task_id,
        value.dependency_task_ids,
    )
}

#[allow(clippy::too_many_arguments)]
fn task_patch_from_fields(
    title: PatchField<String>,
    description_markdown: PatchField<String>,
    status: PatchField<TaskStatusDto>,
    priority: PatchField<TaskPriorityDto>,
    assignee_ids: PatchField<Vec<String>>,
    planned_on: PatchField<String>,
    starts_on: PatchField<String>,
    due_on: PatchField<String>,
    tags: PatchField<Vec<String>>,
    parent_task_id: PatchField<String>,
    dependency_task_ids: PatchField<Vec<String>>,
) -> Result<TaskPatch, ApiError> {
    Ok(TaskPatch {
        title: maybe_scalar(title, |value| value),
        description_markdown: maybe_scalar(description_markdown, |value| value),
        status: maybe_scalar(status, task_status),
        priority: maybe_scalar(priority, task_priority),
        assignee_ids: maybe_uuid_list("assignee_ids", assignee_ids)?,
        planned_on: maybe_date("planned_on", planned_on)?,
        starts_on: maybe_optional_date("starts_on", starts_on)?,
        due_on: maybe_optional_date("due_on", due_on)?,
        tags: maybe_string_list(tags),
        parent_task_id: maybe_optional_uuid("parent_task_id", parent_task_id)?,
        dependency_task_ids: maybe_uuid_list("dependency_task_ids", dependency_task_ids)?,
    })
}

fn maybe_scalar<T, U>(value: PatchField<T>, map: impl FnOnce(T) -> U) -> Maybe<U> {
    match value {
        PatchField::Unset => Maybe::Unset,
        PatchField::Null => Maybe::Null,
        PatchField::Value(value) => Maybe::Value(map(value)),
    }
}

fn maybe_uuid_list(
    field: &'static str,
    value: PatchField<Vec<String>>,
) -> Result<Maybe<Vec<Uuid>>, ApiError> {
    match value {
        PatchField::Unset => Ok(Maybe::Unset),
        PatchField::Null => Ok(Maybe::Null),
        PatchField::Value(values) => Ok(Maybe::Value(parse_uuid_list(field, values)?)),
    }
}

fn maybe_string_list(value: PatchField<Vec<String>>) -> Maybe<Vec<String>> {
    maybe_scalar(value, |values| values)
}

fn maybe_date(
    field: &'static str,
    value: PatchField<String>,
) -> Result<Maybe<NaiveDate>, ApiError> {
    match value {
        PatchField::Unset => Ok(Maybe::Unset),
        PatchField::Null => Ok(Maybe::Null),
        PatchField::Value(value) => Ok(Maybe::Value(parse_date(field, &value)?)),
    }
}

fn maybe_optional_date(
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

fn maybe_optional_uuid(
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
                    title: "Updated".to_owned(),
                    description_markdown: String::new(),
                    status: TaskStatus::Todo,
                    priority: TaskPriority::Medium,
                    assignee_ids: Vec::new(),
                    planned_on: NaiveDate::from_ymd_opt(2026, 12, 1).unwrap(),
                    starts_on: None,
                    due_on: None,
                    tags: Vec::new(),
                    parent_task_id: None,
                    dependency_task_ids: Vec::new(),
                    version: 3,
                    created_by: Uuid::nil(),
                    updated_by: Uuid::nil(),
                    created_at: chrono::Utc
                        .with_ymd_and_hms(2026, 12, 1, 0, 0, 0)
                        .single()
                        .unwrap(),
                    updated_at: chrono::Utc
                        .with_ymd_and_hms(2026, 12, 1, 0, 0, 0)
                        .single()
                        .unwrap(),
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
        assert_eq!(value["entity_version"], 3);
        assert_eq!(value["event"]["changes"][0]["type"], "task_updated");
    }
}
