use std::time::Duration;

use contract::{ParsedCapabilityCommand, ParsedTaskUpdate};
use kshift_client::KshiftClient;
use kshift_core::{
    project_audit, project_overview, project_task_mind_map, search_project_tasks, task_history,
    task_summary, validate_mind_map_node_limit, validate_task_search, DEFAULT_MIND_MAP_NODE_LIMIT,
    DEFAULT_TASK_SEARCH_LIMIT,
};
use serde::de::{DeserializeOwned, Error as DeError};
use serde::{Deserialize, Deserializer};
use serde_json::Value;
use tokio_util::sync::CancellationToken;
use uuid::Uuid;

use crate::CliError;

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct EmptyInput {}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct ProjectOverviewInput {
    project_id: Uuid,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct TaskSearchInput {
    project_id: Uuid,
    #[serde(default)]
    query: String,
    #[serde(default, deserialize_with = "deserialize_non_null_option")]
    limit: Option<usize>,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct TaskGetInput {
    project_id: Uuid,
    task_id: Uuid,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct MindMapGetInput {
    project_id: Uuid,
    #[serde(default, deserialize_with = "deserialize_non_null_option")]
    node_limit: Option<usize>,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct ProjectAuditInput {
    project_id: Uuid,
}

#[derive(Debug, Deserialize)]
#[serde(deny_unknown_fields)]
struct TaskHistoryInput {
    project_id: Uuid,
    task_id: Uuid,
}

#[derive(Debug)]
pub(crate) enum CallRequest {
    ProjectList,
    ProjectOverview {
        project_id: Uuid,
    },
    TaskSearch {
        project_id: Uuid,
        query: String,
        limit: usize,
    },
    TaskGet {
        project_id: Uuid,
        task_id: Uuid,
    },
    MindMapGet {
        project_id: Uuid,
        node_limit: usize,
    },
    TaskUpdate {
        update: Box<ParsedTaskUpdate>,
    },
    WriteCommand {
        parsed: Box<ParsedCapabilityCommand>,
    },
    ProjectAudit {
        project_id: Uuid,
    },
    TaskHistory {
        project_id: Uuid,
        task_id: Uuid,
    },
}

pub(crate) fn prepare(
    capability: &str,
    cli_dispatch: &str,
    input: &Value,
) -> Result<CallRequest, CliError> {
    match cli_dispatch {
        "project.list" => {
            parse_input::<EmptyInput>(input)?;
            Ok(CallRequest::ProjectList)
        }
        "project.overview" => {
            let input = parse_input::<ProjectOverviewInput>(input)?;
            Ok(CallRequest::ProjectOverview {
                project_id: validate_project_id(input.project_id)?,
            })
        }
        "task.search" => {
            let input = parse_input::<TaskSearchInput>(input)?;
            let project_id = validate_project_id(input.project_id)?;
            let limit = input.limit.unwrap_or(DEFAULT_TASK_SEARCH_LIMIT);
            validate_task_search(&input.query, limit)?;
            Ok(CallRequest::TaskSearch {
                project_id,
                query: input.query,
                limit,
            })
        }
        "task.get" => {
            let input = parse_input::<TaskGetInput>(input)?;
            Ok(CallRequest::TaskGet {
                project_id: validate_project_id(input.project_id)?,
                task_id: input.task_id,
            })
        }
        "mindmap.get" => {
            let input = parse_input::<MindMapGetInput>(input)?;
            let project_id = validate_project_id(input.project_id)?;
            let node_limit = input.node_limit.unwrap_or(DEFAULT_MIND_MAP_NODE_LIMIT);
            validate_mind_map_node_limit(node_limit)?;
            Ok(CallRequest::MindMapGet {
                project_id,
                node_limit,
            })
        }
        "task.update" => {
            let bytes = command_input_bytes(input)?;
            let update = contract::parse_task_update_json(&bytes).map_err(|error| {
                CliError::usage(format!(
                    "input does not match the capability schema: {error}"
                ))
            })?;
            Ok(CallRequest::TaskUpdate {
                update: Box::new(update),
            })
        }
        "project.create" => prepare_write_command(capability, input),
        "project.member.add" => prepare_write_command(capability, input),
        "task.create" => prepare_write_command(capability, input),
        "task.delete" => prepare_write_command(capability, input),
        "task.batch_update" => prepare_write_command(capability, input),
        "project.audit" => {
            let input = parse_input::<ProjectAuditInput>(input)?;
            Ok(CallRequest::ProjectAudit {
                project_id: validate_project_id(input.project_id)?,
            })
        }
        "task.history" => {
            let input = parse_input::<TaskHistoryInput>(input)?;
            Ok(CallRequest::TaskHistory {
                project_id: validate_project_id(input.project_id)?,
                task_id: input.task_id,
            })
        }
        _ => Err(CliError::not_exposed(capability)),
    }
}

pub(crate) async fn call(
    client: &KshiftClient,
    request: CallRequest,
    deadline: Duration,
    cancellation: &CancellationToken,
) -> Result<Value, CliError> {
    match request {
        CallRequest::ProjectList => {
            let projects = client.list_projects(Some(deadline), cancellation).await?;
            to_json(projects)
        }
        CallRequest::ProjectOverview { project_id } => {
            let snapshot = client
                .get_snapshot(project_id, Some(deadline), cancellation)
                .await?;
            to_json(project_overview(&snapshot))
        }
        CallRequest::TaskSearch {
            project_id,
            query,
            limit,
        } => {
            let snapshot = client
                .get_snapshot(project_id, Some(deadline), cancellation)
                .await?;
            let result = search_project_tasks(&snapshot, &query, limit)?;
            to_json(result)
        }
        CallRequest::TaskGet {
            project_id,
            task_id,
        } => {
            let snapshot = client
                .get_snapshot(project_id, Some(deadline), cancellation)
                .await?;
            let task = snapshot
                .tasks
                .iter()
                .find(|task| task.id == task_id)
                .ok_or_else(|| {
                    CliError::not_found(format!("task {task_id} was not found in project"))
                })?;
            to_json(task_summary(task))
        }
        CallRequest::MindMapGet {
            project_id,
            node_limit,
        } => {
            let snapshot = client
                .get_snapshot(project_id, Some(deadline), cancellation)
                .await?;
            let projection = project_task_mind_map(&snapshot, node_limit)?;
            to_json(projection)
        }
        CallRequest::TaskUpdate { update } => {
            let task_id = update.task_id();
            let outcome = client
                .execute_command(update.command(), Some(deadline), cancellation)
                .await?;
            contract::command_outcome_value(
                outcome.command_id,
                outcome.revision,
                &outcome.event,
                Some(task_id),
            )
            .map_err(|error| CliError::new("protocol_error", error.to_string(), false, 8))
        }
        CallRequest::WriteCommand { parsed } => {
            let outcome = client
                .execute_command(parsed.command(), Some(deadline), cancellation)
                .await?;
            contract::command_outcome_value(
                outcome.command_id,
                outcome.revision,
                &outcome.event,
                parsed.entity_id(),
            )
            .map_err(|error| CliError::new("protocol_error", error.to_string(), false, 8))
        }
        CallRequest::ProjectAudit { project_id } => {
            let snapshot = client
                .get_snapshot(project_id, Some(deadline), cancellation)
                .await?;
            to_json(project_audit(&snapshot))
        }
        CallRequest::TaskHistory {
            project_id,
            task_id,
        } => {
            let snapshot = client
                .get_snapshot(project_id, Some(deadline), cancellation)
                .await?;
            to_json(task_history(&snapshot, task_id)?)
        }
    }
}

fn prepare_write_command(capability: &str, input: &Value) -> Result<CallRequest, CliError> {
    let bytes = command_input_bytes(input)?;
    let parsed = contract::parse_capability_command_json(capability, &bytes).map_err(|error| {
        CliError::usage(format!(
            "input does not match the capability schema: {error}"
        ))
    })?;
    Ok(CallRequest::WriteCommand {
        parsed: Box::new(parsed),
    })
}

fn command_input_bytes(input: &Value) -> Result<Vec<u8>, CliError> {
    serde_json::to_vec(input).map_err(|error| {
        CliError::usage(format!(
            "input does not match the capability schema: {error}"
        ))
    })
}

fn deserialize_non_null_option<'de, D, T>(deserializer: D) -> Result<Option<T>, D::Error>
where
    D: Deserializer<'de>,
    T: Deserialize<'de>,
{
    T::deserialize(deserializer)
        .map(Some)
        .map_err(|error| D::Error::custom(format!("explicit null is not allowed: {error}")))
}

fn validate_project_id(project_id: Uuid) -> Result<Uuid, CliError> {
    if project_id.is_nil() {
        return Err(CliError::usage("project_id must not be nil"));
    }
    Ok(project_id)
}

fn parse_input<T: DeserializeOwned>(input: &Value) -> Result<T, CliError> {
    serde_json::from_value(input.clone()).map_err(|error| {
        CliError::usage(format!(
            "input does not match the capability schema: {error}"
        ))
    })
}

fn to_json(value: impl serde::Serialize) -> Result<Value, CliError> {
    serde_json::to_value(value)
        .map_err(|error| CliError::new("internal", error.to_string(), false, 8))
}

#[cfg(test)]
mod tests {
    use serde_json::json;

    use super::*;

    const PROJECT_ID: &str = "11111111-2222-4333-8444-555555555555";
    const TASK_ID: &str = "aaaaaaaa-0000-4000-8000-000000000001";

    #[test]
    fn search_rejects_explicit_null_limit() {
        let error = prepare(
            "task.search",
            "task.search",
            &json!({"project_id": PROJECT_ID, "limit": null}),
        )
        .unwrap_err();
        assert_eq!(error.code, "invalid_argument");
    }

    #[test]
    fn search_rejects_null_query_and_out_of_range_values() {
        for input in [
            json!({"project_id": PROJECT_ID, "query": null}),
            json!({"project_id": PROJECT_ID, "limit": 0}),
            json!({"project_id": PROJECT_ID, "limit": 201}),
            json!({"project_id": PROJECT_ID, "query": "x".repeat(201)}),
        ] {
            assert_eq!(
                prepare("task.search", "task.search", &input)
                    .unwrap_err()
                    .code,
                "invalid_argument"
            );
        }
    }

    #[test]
    fn mind_map_rejects_explicit_null_and_out_of_range_node_limit() {
        for input in [
            json!({"project_id": PROJECT_ID, "node_limit": null}),
            json!({"project_id": PROJECT_ID, "node_limit": 0}),
            json!({"project_id": PROJECT_ID, "node_limit": 1001}),
        ] {
            assert_eq!(
                prepare("mindmap.get", "mindmap.get", &input)
                    .unwrap_err()
                    .code,
                "invalid_argument"
            );
        }
    }

    #[test]
    fn project_task_write_capabilities_prepare_before_network() {
        for (capability, input) in [
            (
                "project.create",
                json!({
                    "client_id": "22222222-2222-4222-8222-222222222222",
                    "command_id": "33333333-3333-4333-8333-333333333333",
                    "project_id": PROJECT_ID,
                    "name": "CLI Project",
                    "time_zone": "UTC"
                }),
            ),
            (
                "project.member.add",
                json!({
                    "client_id": "22222222-2222-4222-8222-222222222222",
                    "command_id": "33333333-3333-4333-8333-333333333333",
                    "project_id": PROJECT_ID,
                    "expected_project_revision": 1,
                    "user_id": "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee",
                    "role": "viewer"
                }),
            ),
            (
                "task.create",
                json!({
                    "client_id": "22222222-2222-4222-8222-222222222222",
                    "command_id": "33333333-3333-4333-8333-333333333333",
                    "project_id": PROJECT_ID,
                    "expected_project_revision": 1,
                    "draft": {
                        "title": "CLI task",
                        "status": "todo",
                        "priority": "medium",
                        "assignee_ids": [],
                        "planned_on": "2026-12-02"
                    }
                }),
            ),
            (
                "task.delete",
                json!({
                    "client_id": "22222222-2222-4222-8222-222222222222",
                    "command_id": "33333333-3333-4333-8333-333333333333",
                    "project_id": PROJECT_ID,
                    "task_id": TASK_ID,
                    "expected_entity_version": 1
                }),
            ),
            (
                "task.batch_update",
                json!({
                    "client_id": "22222222-2222-4222-8222-222222222222",
                    "command_id": "33333333-3333-4333-8333-333333333333",
                    "project_id": PROJECT_ID,
                    "expected_project_revision": 1,
                    "mutations": [
                        {
                            "type": "delete_task",
                            "value": {
                                "task_id": TASK_ID,
                                "expected_entity_version": 1
                            }
                        }
                    ]
                }),
            ),
        ] {
            assert!(
                prepare(capability, capability, &input).is_ok(),
                "{capability}"
            );
        }
        assert!(prepare(
            "project.audit",
            "project.audit",
            &json!({"project_id": PROJECT_ID})
        )
        .is_ok());
        assert!(prepare(
            "task.history",
            "task.history",
            &json!({"project_id": PROJECT_ID, "task_id": TASK_ID})
        )
        .is_ok());
    }

    #[test]
    fn required_and_uuid_constraints_are_checked_during_prepare() {
        for (capability, input) in [
            ("project.overview", json!({})),
            ("project.overview", json!({"project_id": "not-a-uuid"})),
            (
                "project.overview",
                json!({"project_id": "00000000-0000-0000-0000-000000000000"}),
            ),
            ("task.get", json!({"project_id": PROJECT_ID})),
            (
                "task.get",
                json!({"project_id": PROJECT_ID, "task_id": "not-a-uuid"}),
            ),
            ("mindmap.get", json!({})),
        ] {
            assert_eq!(
                prepare(capability, capability, &input).unwrap_err().code,
                "invalid_argument"
            );
        }
        assert!(prepare(
            "task.get",
            "task.get",
            &json!({"project_id": PROJECT_ID, "task_id": TASK_ID})
        )
        .is_ok());
    }
}
