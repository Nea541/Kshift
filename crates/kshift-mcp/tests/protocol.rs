use std::collections::HashMap;

use async_trait::async_trait;
use chrono::{TimeZone, Utc};
use contract::{capability_catalog, mcp_resource_bindings, v1};
use domain::{
    Project, ProjectMember, ProjectRole, ProjectSnapshot, Task, TaskPriority, TaskStatus,
    WorkspaceKind, WorkspaceRole,
};
use kshift_client::{
    ProjectSummary, WorkspaceList, WorkspaceProjectSummary, WorkspaceProjects, WorkspaceSummary,
};
use kshift_core::{project_overview, ProjectOverviewProjection};
use kshift_mcp::{McpBackend, McpError, McpServer};
use serde_json::{json, Value};
use uuid::Uuid;

#[derive(Clone)]
struct FakeBackend {
    project_id: Uuid,
    summary: ProjectSummary,
    snapshot: ProjectSnapshot,
}

#[async_trait]
impl McpBackend for FakeBackend {
    async fn list_projects(&self) -> Result<Vec<ProjectSummary>, McpError> {
        Ok(vec![self.summary.clone()])
    }

    async fn list_workspaces(&self) -> Result<WorkspaceList, McpError> {
        let now = Utc.with_ymd_and_hms(2026, 11, 26, 0, 0, 0).unwrap();
        Ok(WorkspaceList {
            workspaces: vec![WorkspaceSummary {
                id: workspace_id(),
                name: "MCP Workspace".to_owned(),
                kind: WorkspaceKind::Team,
                color_hex: "#5E5CE6".to_owned(),
                version: 1,
                role: WorkspaceRole::Admin,
                created_at: now,
                updated_at: now,
            }],
        })
    }

    async fn list_workspace_projects(
        &self,
        requested_workspace_id: Uuid,
    ) -> Result<WorkspaceProjects, McpError> {
        if requested_workspace_id != workspace_id() {
            return Err(McpError::PermissionDenied);
        }
        Ok(WorkspaceProjects {
            workspace_id: requested_workspace_id,
            projects: vec![WorkspaceProjectSummary {
                id: self.summary.id,
                workspace_id: self.summary.workspace_id,
                name: self.summary.name.clone(),
                time_zone: self.summary.time_zone.clone(),
                current_revision: self.summary.current_revision,
                role: Some(ProjectRole::Admin),
            }],
        })
    }

    async fn get_snapshot(&self, project_id: Uuid) -> Result<ProjectSnapshot, McpError> {
        if project_id == self.project_id {
            Ok(self.snapshot.clone())
        } else {
            Err(McpError::PermissionDenied)
        }
    }

    async fn get_project_overview(
        &self,
        project_id: Uuid,
    ) -> Result<ProjectOverviewProjection, McpError> {
        self.get_snapshot(project_id)
            .await
            .map(|snapshot| project_overview(&snapshot))
    }

    async fn get_workflow_template(&self) -> Result<v1::GetWorkflowTemplateResponse, McpError> {
        unreachable!("workflow fixture is tested over TLS")
    }

    async fn get_workflow(
        &self,
        _: v1::GetWorkflowRequest,
    ) -> Result<v1::GetWorkflowResponse, McpError> {
        unreachable!("workflow fixture is tested over TLS")
    }

    async fn explain_workflow_gates(
        &self,
        _: v1::ExplainWorkflowGatesRequest,
    ) -> Result<v1::ExplainWorkflowGatesResponse, McpError> {
        unreachable!("workflow fixture is tested over TLS")
    }

    async fn preview_workflow_transition(
        &self,
        _: v1::PreviewWorkflowTransitionRequest,
    ) -> Result<v1::PreviewWorkflowTransitionResponse, McpError> {
        unreachable!("workflow fixture is tested over TLS")
    }
}

fn task(
    project_id: Uuid,
    id: Uuid,
    title: &str,
    parent_task_id: Option<Uuid>,
    dependency_task_ids: &[Uuid],
) -> Task {
    let now = Utc.with_ymd_and_hms(2026, 11, 26, 0, 0, 0).unwrap();
    Task {
        id,
        project_id,
        title: title.to_owned(),
        description_markdown: format!("{title} description"),
        status: TaskStatus::Todo,
        priority: TaskPriority::Medium,
        assignee_ids: Vec::new(),
        planned_on: now.date_naive(),
        starts_on: None,
        due_on: None,
        tags: Vec::new(),
        parent_task_id,
        dependency_task_ids: dependency_task_ids.to_vec(),
        version: 1,
        created_by: Uuid::new_v4(),
        updated_by: Uuid::new_v4(),
        created_at: now,
        updated_at: now,
        time_block: None,
        reminder_minutes_before: None,
        repeat_rule: None,
        travel_minutes_before: None,
    }
}

fn workspace_id() -> Uuid {
    Uuid::from_u128(0x44444444_4444_4444_8444_444444444444)
}

fn fixture() -> FakeBackend {
    let project_id = Uuid::new_v4();
    let parent_id = Uuid::new_v4();
    let child_id = Uuid::new_v4();
    let now = Utc.with_ymd_and_hms(2026, 11, 26, 0, 0, 0).unwrap();
    let snapshot = ProjectSnapshot {
        project: Project {
            id: project_id,
            name: "MCP Project".to_owned(),
            time_zone: "UTC".to_owned(),
            current_revision: 4,
            workspace_id: Some(workspace_id()),
            created_at: now,
            updated_at: now,
        },
        members: vec![ProjectMember {
            user_id: Uuid::new_v4(),
            display_name: "Editor".to_owned(),
            role: ProjectRole::Editor,
        }],
        tasks: vec![
            task(project_id, parent_id, "Parent", None, &[]),
            task(project_id, child_id, "Child", Some(parent_id), &[]),
        ],
        audit: Vec::new(),
        generated_at: now,
    };
    FakeBackend {
        project_id,
        summary: ProjectSummary {
            id: project_id,
            workspace_id: Some(workspace_id()),
            name: "MCP Project".to_owned(),
            time_zone: "UTC".to_owned(),
            current_revision: 4,
        },
        snapshot,
    }
}

async fn call(server: &McpServer<FakeBackend>, id: u64, method: &str, params: Value) -> Value {
    let request = json!({
        "jsonrpc": "2.0",
        "id": id,
        "method": method,
        "params": params
    });
    let response = server
        .handle_line(&request.to_string())
        .await
        .expect("request should return a response");
    serde_json::from_str(&response).expect("response should be JSON")
}

#[tokio::test]
async fn initialize_and_tools_list_are_read_only() {
    let backend = fixture();
    let server = McpServer::new(backend);
    let initialized = call(&server, 1, "initialize", json!({})).await;
    assert_eq!(initialized["result"]["protocolVersion"], "2025-06-18");
    assert!(initialized["result"]["capabilities"]["tools"].is_object());

    let listed = call(&server, 2, "tools/list", json!({})).await;
    let tools = listed["result"]["tools"]
        .as_array()
        .expect("tools should be an array");
    let expected_tools = capability_catalog()
        .mcp_tools()
        .map(|(_, name)| name)
        .collect::<Vec<_>>();
    let actual_tools = tools
        .iter()
        .filter_map(|tool| tool["name"].as_str())
        .collect::<Vec<_>>();
    assert_eq!(actual_tools, expected_tools);
    assert!(tools.iter().any(|tool| tool["name"] == "get_mind_map"));
    assert!(!tools.iter().any(|tool| tool["name"] == "create_task"));

    for (capability, name) in capability_catalog()
        .mcp_tools()
        .filter(|(capability, _)| capability.id.starts_with("workflow."))
    {
        let tool = tools.iter().find(|tool| tool["name"] == name).unwrap();
        assert_eq!(&tool["inputSchema"], capability.input_schema_for("mcp"));
        assert_eq!(&tool["outputSchema"], capability.output_schema_for("mcp"));
        assert_eq!(tool["annotations"]["readOnlyHint"], true);
    }

    let resources = call(&server, 11, "resources/list", json!({})).await;
    let actual_resources = resources["result"]["resources"]
        .as_array()
        .expect("resources should be an array");
    let expected_resources = mcp_resource_bindings()
        .iter()
        .filter(|binding| !binding.is_template)
        .map(|binding| binding.uri)
        .collect::<Vec<_>>();
    let actual_uris = actual_resources
        .iter()
        .filter_map(|resource| resource["uri"].as_str())
        .collect::<Vec<_>>();
    assert_eq!(actual_uris, expected_resources);

    let templates = call(&server, 12, "resources/templates/list", json!({})).await;
    let template_uris = templates["result"]["resourceTemplates"]
        .as_array()
        .expect("templates should be an array")
        .iter()
        .filter_map(|resource| resource["uriTemplate"].as_str())
        .collect::<Vec<_>>();
    let expected_templates = mcp_resource_bindings()
        .iter()
        .filter(|binding| binding.is_template)
        .map(|binding| binding.uri)
        .collect::<Vec<_>>();
    assert_eq!(template_uris, expected_templates);
}

#[tokio::test]
async fn tools_list_cache_is_stable_and_does_not_mutate_catalog() {
    let catalog_before = serde_json::to_value(capability_catalog()).unwrap();
    let first_server = McpServer::new(fixture());
    let second_server = McpServer::new(fixture());

    let first = call(&first_server, 21, "tools/list", json!({})).await;
    let second = call(&second_server, 22, "tools/list", json!({})).await;

    assert_eq!(first["result"], second["result"]);
    assert_eq!(first["result"]["tools"].as_array().unwrap().len(), 13);
    assert_eq!(
        serde_json::to_value(capability_catalog()).unwrap(),
        catalog_before
    );
}

#[tokio::test]
async fn read_tools_and_mind_map_are_bounded() {
    let backend = fixture();
    let project_id = backend.project_id;
    let task_id = backend.snapshot.tasks[0].id;
    let task_title = backend.snapshot.tasks[0].title.clone();
    let server = McpServer::new(backend);

    let overview = call(
        &server,
        3,
        "tools/call",
        json!({"name": "get_project_overview", "arguments": {"project_id": project_id}}),
    )
    .await;
    assert_eq!(
        overview["result"]["structuredContent"]["task_count"],
        Value::from(2)
    );

    let task = call(
        &server,
        31,
        "tools/call",
        json!({"name": "get_task", "arguments": {"project_id": project_id, "task_id": task_id}}),
    )
    .await;
    assert_eq!(
        task["result"]["structuredContent"]["id"],
        Value::String(task_id.to_string())
    );
    assert_eq!(
        task["result"]["structuredContent"]["title"],
        Value::String(task_title)
    );

    let search = call(
        &server,
        4,
        "tools/call",
        json!({"name": "search_tasks", "arguments": {"project_id": project_id, "query": "Child", "limit": 1}}),
    )
    .await;
    assert_eq!(
        search["result"]["structuredContent"]["tasks"]
            .as_array()
            .expect("tasks should be an array")
            .len(),
        1
    );
    assert_eq!(
        search["result"]["structuredContent"]["truncated"],
        Value::Bool(false)
    );

    let mind_map = call(
        &server,
        5,
        "tools/call",
        json!({"name": "get_mind_map", "arguments": {"project_id": project_id, "node_limit": 1}}),
    )
    .await;
    assert_eq!(
        mind_map["result"]["structuredContent"]["nodes"]
            .as_array()
            .expect("nodes should be an array")
            .len(),
        1
    );
    assert_eq!(
        mind_map["result"]["structuredContent"]["truncated"],
        Value::Bool(true)
    );
}

#[tokio::test]
async fn workspace_read_tools_return_scoped_lists() {
    let backend = fixture();
    let project_id = backend.project_id;
    let server = McpServer::new(backend);

    let workspaces = call(
        &server,
        31,
        "tools/call",
        json!({"name": "list_workspaces", "arguments": {}}),
    )
    .await;
    assert_eq!(
        workspaces["result"]["structuredContent"]["workspaces"][0]["id"],
        workspace_id().to_string()
    );

    let projects = call(
        &server,
        32,
        "tools/call",
        json!({
            "name": "list_workspace_projects",
            "arguments": {"workspace_id": workspace_id()}
        }),
    )
    .await;
    assert_eq!(
        projects["result"]["structuredContent"]["projects"][0]["id"],
        project_id.to_string()
    );
    assert_eq!(
        projects["result"]["structuredContent"]["projects"][0]["role"],
        "admin"
    );

    let legacy_scope = call(
        &server,
        33,
        "tools/call",
        json!({
            "name": "list_projects",
            "arguments": {"workspace_id": workspace_id()}
        }),
    )
    .await;
    assert_eq!(
        legacy_scope["result"]["structuredContent"]["projects"][0]["id"],
        project_id.to_string()
    );

    let denied = call(
        &server,
        34,
        "tools/call",
        json!({
            "name": "list_workspace_projects",
            "arguments": {"workspace_id": Uuid::new_v4()}
        }),
    )
    .await;
    assert_eq!(
        denied["result"]["structuredContent"]["error"]["code"],
        "permission_denied"
    );
}

#[tokio::test]
async fn write_tools_and_unauthorized_projects_are_rejected() {
    let backend = fixture();
    let project_id = backend.project_id;
    let server = McpServer::new(backend);

    let write = call(
        &server,
        6,
        "tools/call",
        json!({"name": "create_task", "arguments": {"project_id": project_id}}),
    )
    .await;
    assert_eq!(write["result"]["isError"], Value::Bool(true));
    assert_eq!(
        write["result"]["structuredContent"]["error"]["code"],
        "read_only"
    );

    let denied = call(
        &server,
        7,
        "tools/call",
        json!({"name": "get_project_overview", "arguments": {"project_id": Uuid::new_v4()}}),
    )
    .await;
    assert_eq!(denied["result"]["isError"], Value::Bool(true));
    assert_eq!(
        denied["result"]["structuredContent"]["error"]["code"],
        "permission_denied"
    );
}

#[tokio::test]
async fn resources_read_returns_compact_snapshot_and_mind_map() {
    let backend = fixture();
    let project_id = backend.project_id;
    let server = McpServer::new(backend);

    let projects = call(
        &server,
        8,
        "resources/read",
        json!({"uri": "kshift://projects"}),
    )
    .await;
    let text = projects["result"]["contents"][0]["text"]
        .as_str()
        .expect("resource text should be a string");
    let value: Value = serde_json::from_str(text).expect("resource text should be JSON");
    assert_eq!(
        value["projects"].as_array().expect("projects array").len(),
        1
    );

    let snapshot = call(
        &server,
        9,
        "resources/read",
        json!({"uri": format!("kshift://project/{project_id}/snapshot")}),
    )
    .await;
    assert!(snapshot["result"]["contents"][0]["text"]
        .as_str()
        .expect("snapshot text")
        .contains("MCP Project"));

    let mind_map = call(
        &server,
        10,
        "resources/read",
        json!({"uri": format!("kshift://project/{project_id}/mind-map")}),
    )
    .await;
    let text = mind_map["result"]["contents"][0]["text"]
        .as_str()
        .expect("mind-map text");
    let value: Value = serde_json::from_str(text).expect("mind-map text should be JSON");
    assert_eq!(value["nodes"].as_array().expect("nodes array").len(), 2);
}

#[test]
fn fixture_is_project_scoped() {
    let backend = fixture();
    assert_eq!(backend.snapshot.tasks.len(), 2);
    let mut ids = HashMap::new();
    for task in &backend.snapshot.tasks {
        ids.insert(task.id, task.project_id);
    }
    assert!(ids
        .values()
        .all(|project_id| *project_id == backend.project_id));
}
