use std::time::Duration;

use kshift_client::KshiftClient;
use kshift_core::{
    project_overview, project_task_mind_map, search_project_tasks, task_summary,
    DEFAULT_MIND_MAP_NODE_LIMIT, DEFAULT_TASK_SEARCH_LIMIT,
};
use serde::de::DeserializeOwned;
use serde::Deserialize;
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
    #[serde(default)]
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
    #[serde(default)]
    node_limit: Option<usize>,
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
                project_id: input.project_id,
            })
        }
        "task.search" => {
            let input = parse_input::<TaskSearchInput>(input)?;
            Ok(CallRequest::TaskSearch {
                project_id: input.project_id,
                query: input.query,
                limit: input.limit.unwrap_or(DEFAULT_TASK_SEARCH_LIMIT),
            })
        }
        "task.get" => {
            let input = parse_input::<TaskGetInput>(input)?;
            Ok(CallRequest::TaskGet {
                project_id: input.project_id,
                task_id: input.task_id,
            })
        }
        "mindmap.get" => {
            let input = parse_input::<MindMapGetInput>(input)?;
            Ok(CallRequest::MindMapGet {
                project_id: input.project_id,
                node_limit: input.node_limit.unwrap_or(DEFAULT_MIND_MAP_NODE_LIMIT),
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
    }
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
