//! Minimal MCP stdio JSON-RPC adapter.

use contract::{capability_catalog, fixed_mcp_resource, mcp_resource_bindings};
use kshift_core::{
    project_overview, project_task_mind_map, search_project_tasks, task_summary,
    DEFAULT_MIND_MAP_NODE_LIMIT, DEFAULT_TASK_SEARCH_LIMIT, MAX_MIND_MAP_NODE_LIMIT,
    MAX_TASK_SEARCH_LIMIT,
};
use serde::Deserialize;
use serde_json::{json, Value};
use tokio::io::{AsyncBufReadExt, AsyncWriteExt, BufReader};
use uuid::Uuid;

use crate::{pipeline, workflow, McpBackend, McpError};

const PROTOCOL_VERSION: &str = "2025-06-18";
const MAX_LIST_PROJECTS: usize = 100;
const MCP_ENVELOPE_BYTES: usize = contract::MAX_UNARY_RESPONSE_BYTES;
const MCP_TEXT_MIRROR_BYTES: usize = 4 * 1024 * 1024;

#[derive(Debug, Deserialize)]
struct JsonRpcRequest {
    jsonrpc: Option<String>,
    id: Option<Value>,
    method: String,
    #[serde(default)]
    params: Option<Value>,
}

#[derive(Debug)]
struct JsonRpcError {
    code: i64,
    message: String,
    data: Option<Value>,
}

impl JsonRpcError {
    fn method_not_found(method: &str) -> Self {
        Self {
            code: -32601,
            message: format!("method not found: {method}"),
            data: None,
        }
    }

    fn invalid_params(message: impl Into<String>) -> Self {
        Self {
            code: -32602,
            message: message.into(),
            data: None,
        }
    }

    fn internal(message: impl Into<String>) -> Self {
        Self {
            code: -32603,
            message: message.into(),
            data: None,
        }
    }
}

/// MCP server with a read-only backend.
pub struct McpServer<B> {
    backend: B,
}

impl<B> McpServer<B>
where
    B: McpBackend,
{
    /// Create a server around one backend.
    pub fn new(backend: B) -> Self {
        Self { backend }
    }

    /// Handle one JSON-RPC line and return an optional response line.
    pub async fn handle_line(&self, line: &str) -> Option<String> {
        let line = line.trim();
        if line.is_empty() {
            return None;
        }
        let request = match serde_json::from_str::<JsonRpcRequest>(line) {
            Ok(request) => request,
            Err(error) => {
                return Some(
                    json!({
                        "jsonrpc": "2.0",
                        "id": Value::Null,
                        "error": {
                            "code": -32700,
                            "message": format!("parse error: {error}")
                        }
                    })
                    .to_string(),
                );
            }
        };
        if request.jsonrpc.as_deref() != Some("2.0") {
            return request.id.map(|id| {
                json!({
                    "jsonrpc": "2.0",
                    "id": id,
                    "error": {
                        "code": -32600,
                        "message": "jsonrpc must be 2.0"
                    }
                })
                .to_string()
            });
        }

        let result = self
            .dispatch(&request.method, request.params.as_ref())
            .await;
        let id = request.id?;
        Some(match result {
            Ok(result) => json!({"jsonrpc": "2.0", "id": id, "result": result}).to_string(),
            Err(error) => json!({
                "jsonrpc": "2.0",
                "id": id,
                "error": {
                    "code": error.code,
                    "message": error.message,
                    "data": error.data
                }
            })
            .to_string(),
        })
    }

    async fn dispatch(&self, method: &str, params: Option<&Value>) -> Result<Value, JsonRpcError> {
        match method {
            "initialize" => Ok(json!({
                "protocolVersion": PROTOCOL_VERSION,
                "capabilities": {
                    "tools": {},
                    "resources": {}
                },
                "serverInfo": {
                    "name": "kshift-mcp",
                    "version": env!("CARGO_PKG_VERSION")
                }
            })),
            "notifications/initialized" => Ok(json!({})),
            "ping" => Ok(json!({})),
            "tools/list" => Ok(json!({"tools": tool_definitions()})),
            "tools/call" => self.call_tool(params).await,
            "resources/list" => Ok(json!({
                "resources": mcp_resource_bindings()
                    .iter()
                    .filter(|binding| !binding.is_template)
                    .map(|binding| json!({
                        "uri": binding.uri,
                        "name": binding.name,
                        "description": binding.description,
                        "mimeType": binding.mime_type
                    }))
                    .collect::<Vec<_>>()
            })),
            "resources/templates/list" => Ok(json!({
                "resourceTemplates": mcp_resource_bindings()
                    .iter()
                    .filter(|binding| binding.is_template)
                    .map(|binding| json!({
                        "uriTemplate": binding.uri,
                        "name": binding.name,
                        "description": binding.description,
                        "mimeType": binding.mime_type
                    }))
                    .collect::<Vec<_>>()
            })),
            "resources/read" => self.read_resource(params).await,
            "prompts/list" => Ok(json!({"prompts": []})),
            _ => Err(JsonRpcError::method_not_found(method)),
        }
    }

    async fn call_tool(&self, params: Option<&Value>) -> Result<Value, JsonRpcError> {
        let params = params.unwrap_or(&Value::Null);
        let name = params
            .get("name")
            .and_then(Value::as_str)
            .ok_or_else(|| JsonRpcError::invalid_params("tools/call params.name is required"))?;
        let arguments = params
            .get("arguments")
            .cloned()
            .unwrap_or_else(|| json!({}));
        match name {
            "get_delivery_pipeline" => Ok(workflow_result(
                pipeline::get_delivery_pipeline(&self.backend, arguments).await,
            )),
            "get_workflow_template" => Ok(workflow_result(
                workflow::get_template(&self.backend, arguments).await,
            )),
            "get_workflow" => Ok(workflow_result(
                workflow::get_instance(&self.backend, arguments).await,
            )),
            "explain_workflow_gates" => Ok(workflow_result(
                workflow::explain_gates(&self.backend, arguments).await,
            )),
            "draft_workflow_transition" => Ok(workflow_result(
                workflow::draft_transition(&self.backend, arguments).await,
            )),
            "preview_workflow_transition" => Ok(workflow_result(
                workflow::preview_transition(&self.backend, arguments).await,
            )),
            "list_projects" => self.tool_list_projects().await,
            "get_project_overview" => self.tool_project_overview(&arguments).await,
            "search_tasks" => self.tool_search_tasks(&arguments).await,
            "get_task" => self.tool_get_task(&arguments).await,
            "get_mind_map" => self.tool_get_mind_map(&arguments).await,
            "create_project" | "add_project_member" | "create_task" | "update_task"
            | "delete_task" | "batch_update_tasks" | "set_task_status" => Ok(tool_error(
                McpError::ReadOnly(format!("tool `{name}` is not available in read-only mode")),
            )),
            _ => Ok(tool_error(unregistered_tool(name))),
        }
    }

    async fn tool_list_projects(&self) -> Result<Value, JsonRpcError> {
        let projects = match self.backend.list_projects().await {
            Ok(projects) => projects,
            Err(error) => return Ok(tool_error(error)),
        };
        let total = projects.len();
        let included = projects.iter().take(MAX_LIST_PROJECTS).collect::<Vec<_>>();
        Ok(tool_ok(json!({
            "projects": included,
            "total": total,
            "truncated": total > included.len()
        })))
    }

    async fn tool_project_overview(&self, arguments: &Value) -> Result<Value, JsonRpcError> {
        let project_id = required_uuid(arguments, "project_id")?;
        let snapshot = match self.backend.get_snapshot(project_id).await {
            Ok(snapshot) => snapshot,
            Err(error) => return Ok(tool_error(error)),
        };
        Ok(tool_ok(json!(project_overview(&snapshot))))
    }

    async fn tool_search_tasks(&self, arguments: &Value) -> Result<Value, JsonRpcError> {
        let project_id = required_uuid(arguments, "project_id")?;
        let query = arguments.get("query").and_then(Value::as_str).unwrap_or("");
        let limit = limit_arg(
            arguments,
            "limit",
            DEFAULT_TASK_SEARCH_LIMIT,
            MAX_TASK_SEARCH_LIMIT,
        )?;
        let snapshot = match self.backend.get_snapshot(project_id).await {
            Ok(snapshot) => snapshot,
            Err(error) => return Ok(tool_error(error)),
        };
        match search_project_tasks(&snapshot, query, limit) {
            Ok(result) => Ok(tool_ok(json!(result))),
            Err(error) => Ok(tool_error(McpError::InvalidArgument(error.to_string()))),
        }
    }

    async fn tool_get_task(&self, arguments: &Value) -> Result<Value, JsonRpcError> {
        let project_id = required_uuid(arguments, "project_id")?;
        let task_id = required_uuid(arguments, "task_id")?;
        let snapshot = match self.backend.get_snapshot(project_id).await {
            Ok(snapshot) => snapshot,
            Err(error) => return Ok(tool_error(error)),
        };
        let Some(task) = snapshot.tasks.iter().find(|task| task.id == task_id) else {
            return Ok(tool_error(McpError::NotFound(format!(
                "task {task_id} was not found in project"
            ))));
        };
        Ok(tool_ok(json!(task_summary(task))))
    }

    async fn tool_get_mind_map(&self, arguments: &Value) -> Result<Value, JsonRpcError> {
        let project_id = required_uuid(arguments, "project_id")?;
        let limit = limit_arg(
            arguments,
            "node_limit",
            DEFAULT_MIND_MAP_NODE_LIMIT,
            MAX_MIND_MAP_NODE_LIMIT,
        )?;
        let snapshot = match self.backend.get_snapshot(project_id).await {
            Ok(snapshot) => snapshot,
            Err(error) => return Ok(tool_error(error)),
        };
        let projection = project_task_mind_map(&snapshot, limit).map_err(|error| {
            JsonRpcError::internal(format!("mind-map projection failed: {error}"))
        })?;
        Ok(tool_ok(json!(projection)))
    }

    async fn read_resource(&self, params: Option<&Value>) -> Result<Value, JsonRpcError> {
        let params = params.unwrap_or(&Value::Null);
        let uri = params
            .get("uri")
            .and_then(Value::as_str)
            .ok_or_else(|| JsonRpcError::invalid_params("resources/read params.uri is required"))?;
        if let Some(binding) = fixed_mcp_resource(uri) {
            return match binding.capability_id {
                "project.list" => {
                    let projects = self
                        .backend
                        .list_projects()
                        .await
                        .map_err(mcp_error_to_rpc)?;
                    Ok(resource_contents(uri, json!({"projects": projects})))
                }
                _ => Err(JsonRpcError::invalid_params(format!(
                    "unsupported fixed MCP resource: {uri}"
                ))),
            };
        }
        let Some(rest) = uri.strip_prefix("kshift://project/") else {
            return Err(JsonRpcError::invalid_params(format!(
                "unsupported resource URI: {uri}"
            )));
        };
        let mut parts = rest.split('/');
        let project_id = parse_uuid(parts.next().unwrap_or_default(), "project_id")?;
        let kind = parts.next().unwrap_or_default();
        if parts.next().is_some() {
            return Err(JsonRpcError::invalid_params(format!(
                "invalid resource URI: {uri}"
            )));
        }
        let snapshot = self
            .backend
            .get_snapshot(project_id)
            .await
            .map_err(mcp_error_to_rpc)?;
        let value = match kind {
            "snapshot" => json!(project_overview(&snapshot)),
            "mind-map" => json!(
                project_task_mind_map(&snapshot, DEFAULT_MIND_MAP_NODE_LIMIT).map_err(|error| {
                    JsonRpcError::internal(format!("mind-map projection failed: {error}"))
                })?
            ),
            _ => {
                return Err(JsonRpcError::invalid_params(format!(
                    "unsupported resource URI: {uri}"
                )));
            }
        };
        Ok(resource_contents(uri, value))
    }
}

fn unregistered_tool(name: &str) -> McpError {
    if matches!(
        name,
        "execute_workflow_transition"
            | "create_workflow"
            | "record_workflow_evidence"
            | "prepare_automated_workflow_transition"
            | "execute_automated_workflow_transition"
            | "recover_automated_workflow_transition"
    ) {
        return McpError::ReadOnly("workflow writes are not available over MCP".to_owned());
    }
    McpError::InvalidArgument(format!("unknown tool: {name}"))
}

fn workflow_result(result: Result<Value, McpError>) -> Value {
    match result {
        Ok(value) => tool_ok(value),
        Err(error) => tool_error(error),
    }
}

fn tool_definitions() -> Vec<Value> {
    capability_catalog()
        .mcp_tools()
        .map(|(capability, tool_name)| {
            let mut tool = json!({
                "name": tool_name,
                "description": capability.summary,
                "inputSchema": capability.input_schema_for("mcp")
            });
            if capability.id.starts_with("workflow.") {
                tool["outputSchema"] = capability.output_schema_for("mcp").clone();
                tool["annotations"] = json!({"readOnlyHint": true});
            }
            tool
        })
        .collect()
}

fn tool_ok(value: Value) -> Value {
    let value_bytes = serde_json::to_vec(&value)
        .map(|bytes| bytes.len())
        .unwrap_or(usize::MAX);
    let value_text = if value_bytes <= MCP_TEXT_MIRROR_BYTES {
        Value::String(value.to_string())
    } else {
        Value::String("Structured result is available in structuredContent; text mirror omitted to preserve the MCP envelope budget.".into())
    };
    let result = json!({
        "content": [{"type": "text", "text": value_text}],
        "structuredContent": value,
        "isError": false
    });
    if serde_json::to_vec(&result)
        .map(|bytes| bytes.len() <= MCP_ENVELOPE_BYTES)
        .unwrap_or(false)
    {
        result
    } else {
        tool_error(McpError::ResourceExhausted(
            "MCP tool result exceeds the 16 MiB envelope budget".into(),
        ))
    }
}

fn tool_error(error: McpError) -> Value {
    let value = json!({
        "error": {
            "code": error.code(),
            "message": error.to_string(),
            "retryable": error.retryable()
        }
    });
    json!({
        "content": [{"type": "text", "text": value.to_string()}],
        "structuredContent": value,
        "isError": true
    })
}

fn resource_contents(uri: &str, value: Value) -> Value {
    json!({
        "contents": [{
            "uri": uri,
            "mimeType": "application/json",
            "text": value.to_string()
        }]
    })
}

fn required_uuid(arguments: &Value, key: &str) -> Result<Uuid, JsonRpcError> {
    let value = arguments
        .get(key)
        .and_then(Value::as_str)
        .ok_or_else(|| JsonRpcError::invalid_params(format!("{key} is required")))?;
    parse_uuid(value, key)
}

fn parse_uuid(value: &str, key: &str) -> Result<Uuid, JsonRpcError> {
    Uuid::parse_str(value)
        .map_err(|_| JsonRpcError::invalid_params(format!("{key} must be a UUID")))
}

fn limit_arg(
    arguments: &Value,
    key: &str,
    default: usize,
    maximum: usize,
) -> Result<usize, JsonRpcError> {
    let Some(value) = arguments.get(key) else {
        return Ok(default);
    };
    let Some(value) = value.as_u64() else {
        return Err(JsonRpcError::invalid_params(format!(
            "{key} must be an integer"
        )));
    };
    let value = usize::try_from(value)
        .map_err(|_| JsonRpcError::invalid_params(format!("{key} is too large")))?;
    if value == 0 || value > maximum {
        return Err(JsonRpcError::invalid_params(format!(
            "{key} must be between 1 and {maximum}"
        )));
    }
    Ok(value)
}

fn mcp_error_to_rpc(error: McpError) -> JsonRpcError {
    match error {
        McpError::InvalidArgument(message) => JsonRpcError::invalid_params(message),
        McpError::Unauthenticated => JsonRpcError::invalid_params("authentication is required"),
        McpError::PermissionDenied => JsonRpcError::invalid_params("permission denied"),
        McpError::NotFound(message) => JsonRpcError::invalid_params(message),
        McpError::ReadOnly(message) => JsonRpcError::invalid_params(message),
        McpError::ResourceExhausted(message) => JsonRpcError::internal(message),
        McpError::Unavailable(message) => JsonRpcError::internal(message),
        McpError::FailedPrecondition(message) => JsonRpcError::invalid_params(message),
        McpError::DeadlineExceeded => JsonRpcError::internal("request deadline exceeded"),
        McpError::Cancelled => JsonRpcError::internal("request cancelled"),
        McpError::Internal => JsonRpcError::internal("internal MCP adapter error"),
    }
}

/// Run the MCP server over stdin/stdout until EOF.
pub async fn run_stdio<B>(backend: B) -> anyhow::Result<()>
where
    B: McpBackend,
{
    let server = McpServer::new(backend);
    let stdin = BufReader::new(tokio::io::stdin());
    let mut lines = stdin.lines();
    let mut stdout = tokio::io::stdout();
    while let Some(line) = lines.next_line().await? {
        if let Some(response) = server.handle_line(&line).await {
            stdout.write_all(response.as_bytes()).await?;
            stdout.write_all(b"\n").await?;
            stdout.flush().await?;
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use domain::{Task, TaskPriority, TaskStatus};
    use kshift_client::ProjectSummary;

    use super::*;

    #[test]
    fn task_summary_uses_stable_names() {
        let task = Task {
            id: Uuid::new_v4(),
            project_id: Uuid::new_v4(),
            title: "Stable".to_owned(),
            description_markdown: String::new(),
            status: TaskStatus::InProgress,
            priority: TaskPriority::High,
            assignee_ids: Vec::new(),
            planned_on: chrono::NaiveDate::from_ymd_opt(2026, 11, 26).unwrap(),
            starts_on: None,
            due_on: None,
            tags: Vec::new(),
            parent_task_id: None,
            dependency_task_ids: Vec::new(),
            version: 3,
            created_by: Uuid::new_v4(),
            updated_by: Uuid::new_v4(),
            created_at: chrono::Utc::now(),
            updated_at: chrono::Utc::now(),
        };
        let summary = serde_json::to_value(task_summary(&task)).unwrap();
        assert_eq!(summary["status"], "in_progress");
        assert_eq!(summary["priority"], "high");
    }

    #[test]
    fn unknown_resource_is_rejected() {
        let error = parse_uuid("not-a-uuid", "project_id").expect_err("invalid UUID must fail");
        assert_eq!(error.code, -32602);
    }

    #[test]
    fn limit_is_bounded() {
        let args = json!({"limit": 201});
        assert!(limit_arg(&args, "limit", 50, 200).is_err());
        assert_eq!(limit_arg(&json!({}), "limit", 50, 200).unwrap(), 50);
    }

    #[test]
    fn project_summaries_serialize_for_tools() {
        let project = ProjectSummary {
            id: Uuid::new_v4(),
            name: "Project".to_owned(),
            time_zone: "UTC".to_owned(),
            current_revision: 4,
        };
        let value = serde_json::to_value(project).unwrap();
        assert_eq!(value["current_revision"], 4);
    }

    #[test]
    fn large_tool_results_do_not_duplicate_text_and_structured_content() {
        let value = json!({"payload": "x".repeat(MCP_TEXT_MIRROR_BYTES + 1)});
        let result = tool_ok(value);
        assert_eq!(result["isError"], false);
        assert!(result["structuredContent"]["payload"].is_string());
        assert!(result["content"][0]["text"]
            .as_str()
            .unwrap()
            .contains("text mirror omitted"));
        assert!(serde_json::to_vec(&result).unwrap().len() <= MCP_ENVELOPE_BYTES);
    }
}
