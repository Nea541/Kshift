use chrono::NaiveDate;
use domain::CommandEnvelope;
use kshift_core::PlanCommand;
use serde::Deserialize;
use uuid::Uuid;

use crate::error::FfiError;

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct PlanDepthCommandRequestDto {
    client_id: Option<String>,
    request_id: String,
    project_id: String,
    expected_revision: u64,
    command: PlanDepthCommandDto,
}

#[derive(Debug, Deserialize)]
#[serde(tag = "type", content = "value", rename_all = "snake_case")]
enum PlanDepthCommandDto {
    SetTaskStatus(SetPlanTaskStatusDto),
    RescheduleTask(ReschedulePlanTaskDto),
    Rollback(RollbackPlanDto),
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct SetPlanTaskStatusDto {
    task_id: String,
    status: TaskStatusDto,
    expected_version: u64,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct ReschedulePlanTaskDto {
    task_id: String,
    expected_version: u64,
    starts_on: String,
    due_on: String,
    reason: String,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct RollbackPlanDto {
    target_revision: u64,
    reason: String,
}

#[derive(Clone, Copy, Debug, Deserialize)]
#[serde(rename_all = "snake_case")]
enum TaskStatusDto {
    Todo,
    InProgress,
    Blocked,
    Done,
}

/// Standard command tags are parsed by the shared `kshift-contract` command
/// JSON implementation: #[serde(rename = "create_task")],
/// #[serde(rename = "update_task")], #[serde(rename = "delete_task")], and
/// `"type": "batch_update_tasks"`.
pub fn command_from_json(bytes: &[u8]) -> Result<CommandEnvelope, FfiError> {
    contract::parse_command_json(bytes)
        .map_err(|error| FfiError::InvalidArgument(error.to_string()))
}

pub fn linked_reschedule_from_json(
    bytes: &[u8],
) -> Result<contract::v1::ExecuteLinkedRescheduleRequest, FfiError> {
    serde_json::from_slice(bytes).map_err(|error| {
        FfiError::InvalidArgument(format!("invalid scheduling request JSON: {error}"))
    })
}

pub fn plan_depth_command_from_json(
    bytes: &[u8],
) -> Result<contract::PlanDepthCommandInput, FfiError> {
    let dto: PlanDepthCommandRequestDto = serde_json::from_slice(bytes)
        .map_err(|error| FfiError::InvalidArgument(format!("invalid R3 command JSON: {error}")))?;
    let command = match dto.command {
        PlanDepthCommandDto::SetTaskStatus(value) => PlanCommand::SetTaskStatus {
            task_id: parse_uuid("task_id", &value.task_id)?.to_string(),
            status: plan_task_status(value.status),
            expected_version: value.expected_version,
        },
        PlanDepthCommandDto::RescheduleTask(value) => PlanCommand::RescheduleTask {
            task_id: parse_uuid("task_id", &value.task_id)?.to_string(),
            expected_version: value.expected_version,
            starts_on: parse_date("starts_on", &value.starts_on)?,
            due_on: parse_date("due_on", &value.due_on)?,
            reason: value.reason,
        },
        PlanDepthCommandDto::Rollback(value) => PlanCommand::Rollback {
            target_revision: value.target_revision,
            reason: value.reason,
        },
    };
    Ok(contract::PlanDepthCommandInput {
        client_id: dto
            .client_id
            .as_deref()
            .map(|id| parse_uuid("client_id", id))
            .transpose()?,
        request_id: parse_uuid("request_id", &dto.request_id)?,
        project_id: parse_uuid("project_id", &dto.project_id)?,
        expected_revision: dto.expected_revision,
        command,
    })
}

fn parse_uuid(field: &'static str, value: &str) -> Result<Uuid, FfiError> {
    Uuid::parse_str(value).map_err(|_| FfiError::InvalidArgument(format!("{field} must be a UUID")))
}

fn parse_date(field: &'static str, value: &str) -> Result<NaiveDate, FfiError> {
    NaiveDate::parse_from_str(value, "%Y-%m-%d")
        .map_err(|_| FfiError::InvalidArgument(format!("{field} must use YYYY-MM-DD")))
}

fn plan_task_status(value: TaskStatusDto) -> kshift_core::TaskStatus {
    match value {
        TaskStatusDto::Todo => kshift_core::TaskStatus::Todo,
        TaskStatusDto::InProgress => kshift_core::TaskStatus::InProgress,
        TaskStatusDto::Blocked => kshift_core::TaskStatus::Blocked,
        TaskStatusDto::Done => kshift_core::TaskStatus::Done,
    }
}

#[cfg(test)]
mod tests {
    use domain::{Command, Maybe};

    use super::*;

    #[test]
    fn update_task_distinguishes_equivalent_planned_dates_from_empty_null_and_unset() {
        let parse = |planned_on: Option<serde_json::Value>| {
            let mut payload = serde_json::json!({
                "client_id": "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee",
                "command_id": "99999999-8888-4777-8666-555555555555",
                "project_id": "11111111-2222-4333-8444-555555555555",
                "expected_project_revision": 8,
                "command": {"type": "update_task", "value": {
                    "task_id": "22222222-2222-4222-8222-222222222222",
                    "expected_entity_version": 4,
                    "assignee_ids": [],
                }},
            });
            if let Some(value) = planned_on {
                payload["command"]["value"]["planned_on"] = value;
            }
            command_from_json(payload.to_string().as_bytes())
        };
        assert_eq!(
            parse(Some(serde_json::json!("2026-12-01"))).unwrap(),
            parse(Some(serde_json::json!("2026-12-1"))).unwrap(),
        );
        for value in ["", "2026-02-30"] {
            assert!(matches!(
                parse(Some(serde_json::json!(value))),
                Err(FfiError::InvalidArgument(message)) if message.contains("planned_on must use YYYY-MM-DD")
            ));
        }
        assert!(matches!(
            parse(Some(serde_json::Value::Null)),
            Err(FfiError::InvalidArgument(message)) if message.contains("planned_on cannot be null")
        ));
        let Command::UpdateTask { patch, .. } = parse(None).unwrap().command else {
            panic!("expected task update");
        };
        assert_eq!(patch.planned_on, Maybe::Unset);
        assert_eq!(patch.assignee_ids, Maybe::Value(vec![]));
    }

    #[test]
    fn parses_atomic_batch_update() {
        let json = br#"{
          "client_id": "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee",
          "command_id": "99999999-8888-4777-8666-555555555555",
          "project_id": "11111111-2222-4333-8444-555555555555",
          "expected_project_revision": 7,
          "command": {
            "type": "batch_update_tasks",
            "value": {
              "mutations": [
                {
                  "type": "update_task",
                  "value": {
                    "task_id": "22222222-2222-4222-8222-222222222222",
                    "expected_entity_version": 3,
                    "status": "done"
                  }
                },
                {
                  "type": "update_task",
                  "value": {
                    "task_id": "33333333-3333-4333-8333-333333333333",
                    "expected_entity_version": 4,
                    "status": "done"
                  }
                }
              ]
            }
          }
        }"#;
        let envelope = command_from_json(json).expect("batch JSON should parse");
        let Command::BatchUpdateTasks { mutations } = envelope.command else {
            panic!("expected batch command");
        };
        assert_eq!(mutations.len(), 2);
        assert!(matches!(
            &mutations[0],
            domain::TaskMutation::UpdateTask {
                expected_entity_version: 3,
                patch: domain::TaskPatch {
                    status: Maybe::Value(domain::TaskStatus::Done),
                    ..
                },
                ..
            }
        ));
    }

    #[test]
    fn checked_in_task_update_fixture_parses() {
        let json = include_bytes!(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/../../capabilities/fixtures/task.update.ffi.input.json"
        ));
        let envelope = command_from_json(json).expect("checked-in update fixture should parse");
        assert!(matches!(
            envelope.command,
            Command::UpdateTask {
                expected_entity_version: 2,
                patch: domain::TaskPatch {
                    status: Maybe::Value(domain::TaskStatus::Done),
                    ..
                },
                ..
            }
        ));
    }

    #[test]
    fn update_patch_distinguishes_omitted_and_explicit_null() {
        let json = br#"{
          "client_id": "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee",
          "command_id": "99999999-8888-4777-8666-555555555555",
          "project_id": "11111111-2222-4333-8444-555555555555",
          "expected_project_revision": 7,
          "command": {
            "type": "update_task",
            "value": {
              "task_id": "22222222-2222-4222-8222-222222222222",
              "expected_entity_version": 3,
              "title": "Updated",
              "starts_on": null
            }
          }
        }"#;
        let envelope = command_from_json(json).expect("update JSON should parse");
        let Command::UpdateTask {
            expected_entity_version,
            patch,
            ..
        } = envelope.command
        else {
            panic!("expected update command");
        };
        assert_eq!(expected_entity_version, 3);
        assert!(matches!(patch.title, Maybe::Value(ref title) if title == "Updated"));
        assert!(matches!(patch.starts_on, Maybe::Null));
        assert!(matches!(patch.due_on, Maybe::Unset));
        assert!(matches!(patch.tags, Maybe::Unset));
    }

    #[test]
    fn parses_r3_reschedule_command() {
        let json = br#"{
          "request_id": "99999999-8888-4777-8666-555555555555",
          "project_id": "11111111-2222-4333-8444-555555555555",
          "expected_revision": 7,
          "command": {
            "type": "reschedule_task",
            "value": {
              "task_id": "22222222-2222-4222-8222-222222222222",
              "expected_version": 3,
              "starts_on": "2026-11-27",
              "due_on": "2026-11-30",
              "reason": "Waiting for API integration"
            }
          }
        }"#;
        let input = plan_depth_command_from_json(json).expect("R3 reschedule should parse");
        assert_eq!(input.expected_revision, 7);
        assert!(matches!(
            input.command,
            PlanCommand::RescheduleTask {
                expected_version: 3,
                reason,
                ..
            } if reason == "Waiting for API integration"
        ));
    }

    #[test]
    fn parses_r3_status_command() {
        let json = br#"{
          "request_id": "99999999-8888-4777-8666-555555555555",
          "project_id": "11111111-2222-4333-8444-555555555555",
          "expected_revision": 7,
          "command": {
            "type": "set_task_status",
            "value": {
              "task_id": "22222222-2222-4222-8222-222222222222",
              "status": "done",
              "expected_version": 3
            }
          }
        }"#;
        let input = plan_depth_command_from_json(json).expect("R3 command should parse");
        assert_eq!(input.expected_revision, 7);
        assert!(matches!(
            input.command,
            PlanCommand::SetTaskStatus {
                status: kshift_core::TaskStatus::Done,
                expected_version: 3,
                ..
            }
        ));
    }
}
