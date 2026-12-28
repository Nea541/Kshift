use chrono::NaiveDate;
use domain::{
    CommandEnvelope, WorkspaceCommandEnvelope, WorkspaceInviteAcceptRequest,
    WorkspaceInviteCreateRequest, WorkspaceInviteRevokeRequest,
};
use kshift_core::PlanCommand;
use serde::de::DeserializeOwned;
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

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct WorkspaceMemberSearchDto {
    workspace_id: String,
    #[serde(default)]
    query: String,
    #[serde(default, deserialize_with = "deserialize_non_null_option")]
    limit: Option<u32>,
}

/// Validated Workspace candidate-search JSON input for FFI adapters.
#[derive(Clone, Debug, Eq, PartialEq)]
pub struct WorkspaceMemberSearchInput {
    /// Target Workspace.
    pub workspace_id: Uuid,
    /// NFC/case-insensitive candidate query.
    pub query: String,
    /// Optional bounded result limit.
    pub limit: Option<u32>,
}

/// Standard command tags are parsed by the shared `kshift-contract` command
/// JSON implementation: #[serde(rename = "create_task")],
/// #[serde(rename = "update_task")], #[serde(rename = "delete_task")], and
/// `"type": "batch_update_tasks"`.
pub fn command_from_json(bytes: &[u8]) -> Result<CommandEnvelope, FfiError> {
    contract::parse_command_json(bytes)
        .map_err(|error| FfiError::InvalidArgument(error.to_string()))
}

/// Parse and strictly validate the FFI Workspace command envelope JSON.
pub fn workspace_command_from_json(bytes: &[u8]) -> Result<WorkspaceCommandEnvelope, FfiError> {
    contract::parse_workspace_command_json(bytes)
        .map_err(|error| FfiError::InvalidArgument(error.to_string()))
}

/// Parse strict JSON for one Workspace invite-link creation request.
pub fn workspace_invite_create_from_json(
    bytes: &[u8],
) -> Result<WorkspaceInviteCreateRequest, FfiError> {
    contract::parse_workspace_invite_create_json(bytes)
        .map_err(|error| FfiError::InvalidArgument(error.to_string()))
}

/// Parse strict JSON for one Workspace invite-link revocation request.
pub fn workspace_invite_revoke_from_json(
    bytes: &[u8],
) -> Result<WorkspaceInviteRevokeRequest, FfiError> {
    contract::parse_workspace_invite_revoke_json(bytes)
        .map_err(|error| FfiError::InvalidArgument(error.to_string()))
}

/// Parse strict JSON for one Workspace invite-link acceptance request.
pub fn workspace_invite_accept_from_json(
    bytes: &[u8],
) -> Result<WorkspaceInviteAcceptRequest, FfiError> {
    contract::parse_workspace_invite_accept_json(bytes)
        .map_err(|error| FfiError::InvalidArgument(error.to_string()))
}

/// Parse strict JSON for one Apple assertion without echoing secret fields.
pub fn sign_in_with_apple_from_json(
    bytes: &[u8],
) -> Result<kshift_client::AppleSignInRequest, FfiError> {
    let request: kshift_client::AppleSignInRequest =
        serde_json::from_slice(bytes).map_err(|error| {
            FfiError::InvalidArgument(format!("invalid Sign in with Apple request JSON: {error}"))
        })?;
    request.validate().map_err(FfiError::from)?;
    Ok(request)
}

/// Parse the strict FFI JSON input for Workspace member candidate search.
pub fn workspace_member_search_from_json(
    bytes: &[u8],
) -> Result<WorkspaceMemberSearchInput, FfiError> {
    let dto: WorkspaceMemberSearchDto = serde_json::from_slice(bytes).map_err(|error| {
        FfiError::InvalidArgument(format!(
            "invalid workspace member candidate request JSON: {error}"
        ))
    })?;
    Ok(WorkspaceMemberSearchInput {
        workspace_id: parse_uuid("workspace_id", &dto.workspace_id)?,
        query: dto.query,
        limit: dto.limit,
    })
}

fn deserialize_non_null_option<'de, D, T>(deserializer: D) -> Result<Option<T>, D::Error>
where
    D: serde::Deserializer<'de>,
    T: DeserializeOwned,
{
    match Option::<serde_json::Value>::deserialize(deserializer)? {
        None => Err(serde::de::Error::custom("explicit null is not allowed")),
        Some(value) => serde_json::from_value(value)
            .map(Some)
            .map_err(serde::de::Error::custom),
    }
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
    fn parses_and_normalizes_workspace_commands_strictly() {
        let command = workspace_command_from_json(
            br##"{
              "client_id": "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee",
              "command_id": "99999999-8888-4777-8666-555555555555",
              "workspace_id": "11111111-2222-4333-8444-555555555555",
              "expected_workspace_version": 2,
              "command": {
                "type": "update_workspace",
                "value": {"name": "  Acme  ", "color_hex": "#00aaff"}
              }
            }"##,
        )
        .expect("workspace update should parse");
        assert_eq!(command.expected_workspace_version, Some(2));
        match command.command {
            domain::WorkspaceCommand::UpdateWorkspace { name, color_hex } => {
                assert_eq!(name.as_deref(), Some("Acme"));
                assert_eq!(color_hex.as_deref(), Some("#00AAFF"));
            }
            other => panic!("unexpected workspace command: {other:?}"),
        }

        let unknown = workspace_command_from_json(
            br#"{
              "client_id": "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee",
              "command_id": "99999999-8888-4777-8666-555555555555",
              "workspace_id": "11111111-2222-4333-8444-555555555555",
              "expected_workspace_version": 2,
              "command": {
                "type": "update_workspace",
                "value": {"name": "Acme", "owner_role": "owner"}
              }
            }"#,
        );
        assert!(matches!(unknown, Err(FfiError::InvalidArgument(_))));
    }

    #[test]
    fn workspace_candidate_search_is_strict_and_bounded() {
        let input = workspace_member_search_from_json(
            br#"{"workspace_id":"11111111-2222-4333-8444-555555555555","query":"Ada"}"#,
        )
        .expect("candidate search should parse");
        assert_eq!(input.query, "Ada");
        assert_eq!(input.limit, None);

        assert!(matches!(
            workspace_member_search_from_json(
                br#"{"workspace_id":"11111111-2222-4333-8444-555555555555","limit":null}"#
            ),
            Err(FfiError::InvalidArgument(_))
        ));
        assert!(matches!(
            workspace_member_search_from_json(
                br#"{"workspace_id":"11111111-2222-4333-8444-555555555555","extra":true}"#
            ),
            Err(FfiError::InvalidArgument(_))
        ));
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
                    time_block: Maybe::Value(Some(domain::TaskTimeBlock {
                        start_minute: 540,
                        duration_minutes: 90,
                    })),
                    reminder_minutes_before: Maybe::Value(Some(15)),
                    repeat_rule: Maybe::Value(Some(domain::TaskRepeatRule::Every {
                        interval: 2,
                        unit: domain::TaskRepeatUnit::Week,
                    })),
                    travel_minutes_before: Maybe::Value(Some(30)),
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
    fn checked_in_invite_and_apple_fixtures_parse_strictly() {
        let create = include_bytes!(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/../../capabilities/fixtures/workspace.invite_link.create.ffi.input.json"
        ));
        let create = workspace_invite_create_from_json(create).expect("invite create fixture");
        assert_eq!(create.expected_workspace_version, 3);
        assert_eq!(create.role, domain::WorkspaceRole::Member);

        let revoke = include_bytes!(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/../../capabilities/fixtures/workspace.invite_link.revoke.ffi.input.json"
        ));
        let revoke = workspace_invite_revoke_from_json(revoke).expect("invite revoke fixture");
        assert_eq!(revoke.invite_link_id, "invite-01");

        let accept = include_bytes!(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/../../capabilities/fixtures/workspace.invite_link.accept.ffi.input.json"
        ));
        let accept = workspace_invite_accept_from_json(accept).expect("invite accept fixture");
        assert_eq!(accept.invite_token, "fixture-valid-invite-token");
        assert!(!format!("{accept:?}").contains(&accept.invite_token));

        let apple = include_bytes!(concat!(
            env!("CARGO_MANIFEST_DIR"),
            "/../../capabilities/fixtures/identity.apple.sign_in.ffi.input.json"
        ));
        let apple = sign_in_with_apple_from_json(apple).expect("Apple fixture");
        assert!(!apple.link_to_authenticated_user);
        let debug = format!("{apple:?}");
        assert!(!debug.contains("fixture.identity.token"));
        assert!(!debug.contains("fixture-authorization-code"));
        assert!(!debug.contains("fixture-nonce"));
    }

    #[test]
    fn invite_and_apple_inputs_reject_unknown_fields_and_zero_versions() {
        let unknown = br#"{
          "client_id":"11111111-1111-4111-8111-111111111111",
          "command_id":"22222222-2222-4222-8222-222222222222",
          "workspace_id":"33333333-3333-4333-8333-333333333333",
          "expected_workspace_version":1,
          "role":"member",
          "unexpected":true
        }"#;
        assert!(workspace_invite_create_from_json(unknown).is_err());

        let zero = br#"{
          "client_id":"11111111-1111-4111-8111-111111111111",
          "command_id":"22222222-2222-4222-8222-222222222222",
          "workspace_id":"33333333-3333-4333-8333-333333333333",
          "expected_workspace_version":0,
          "role":"member"
        }"#;
        assert!(workspace_invite_create_from_json(zero).is_err());

        let apple = br#"{
          "identity_token":"x",
          "authorization_code":"y",
          "nonce":"z",
          "device_name":"Mac",
          "platform":"macos",
          "link_to_authenticated_user":false,
          "unexpected":true
        }"#;
        assert!(sign_in_with_apple_from_json(apple).is_err());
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
