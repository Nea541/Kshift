//! Windows Workspace Switcher, management, and isolation interactions.

use std::collections::BTreeMap;
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};

use gpui::{px, Entity, Modifiers, Pixels, Point, TestAppContext, VisualTestContext};
use kshift_windows::model::{self, Project, Snapshot, WorkspaceRole};
use kshift_windows::view_preferences::ViewPreferences;
use kshift_windows::workspace::WorkspaceState;
use kshift_windows::workspace_preferences::WorkspacePreferences;
use serde_json::{json, Value};

use super::accessibility;
use super::*;

const PERSONAL_WS: &str = "10000000-0000-4000-8000-000000000001";
const TEAM_WS: &str = "10000000-0000-4000-8000-000000000002";
const PERSONAL_PROJECT: &str = "20000000-0000-4000-8000-000000000001";
const TEAM_PROJECT: &str = "20000000-0000-4000-8000-000000000002";
const OWNER: &str = "30000000-0000-4000-8000-000000000001";
const MEMBER: &str = "30000000-0000-4000-8000-000000000002";
const CANDIDATE: &str = "30000000-0000-4000-8000-000000000003";
const PERSONAL_TASK: &str = "40000000-0000-4000-8000-000000000001";
const TEAM_TASK: &str = "40000000-0000-4000-8000-000000000002";
const ANCHOR: &str = "2026-11-25";

fn leak(value: String) -> &'static str {
    Box::leak(value.into_boxed_str())
}

fn project_snapshot(project_id: &str, workspace_id: &str, task_id: &str, title: &str) -> Value {
    json!({
        "project": {
            "id": project_id,
            "workspace_id": workspace_id,
            "name": format!("Project {project_id}"),
            "time_zone": "UTC",
            "current_revision": 1
        },
        "members": [
            {"user_id": OWNER, "display_name": "Owner User", "role": "admin"},
            {"user_id": MEMBER, "display_name": "Member User", "role": "editor"}
        ],
        "tasks": [{
            "id": task_id,
            "title": title,
            "description_markdown": "",
            "status": "todo",
            "priority": "medium",
            "assignee_ids": [OWNER],
            "planned_on": ANCHOR,
            "version": 1,
            "updated_at": "2026-11-25T00:00:00Z"
        }]
    })
}

#[derive(Clone)]
struct StubWorkspace {
    id: String,
    name: String,
    kind: &'static str,
    color_hex: String,
    version: u64,
    role: WorkspaceRole,
    projects: Vec<Value>,
    users: Vec<Value>,
    members: Vec<Value>,
}

impl StubWorkspace {
    fn personal() -> Self {
        Self {
            id: PERSONAL_WS.to_owned(),
            name: "个人空间".to_owned(),
            kind: "personal",
            color_hex: "#0A84FF".to_owned(),
            version: 1,
            role: WorkspaceRole::Owner,
            projects: vec![json!({
                "id": PERSONAL_PROJECT,
                "workspace_id": PERSONAL_WS,
                "name": "Personal Project",
                "time_zone": "UTC",
                "current_revision": 1,
                "role": "admin"
            })],
            users: vec![json!({"id": OWNER, "display_name": "Owner User"})],
            members: vec![json!({"user_id": OWNER, "role": "owner"})],
        }
    }

    fn team() -> Self {
        Self {
            id: TEAM_WS.to_owned(),
            name: "Fixture Workspace".to_owned(),
            kind: "team",
            color_hex: "#5E5CE6".to_owned(),
            version: 2,
            role: WorkspaceRole::Owner,
            projects: vec![json!({
                "id": TEAM_PROJECT,
                "workspace_id": TEAM_WS,
                "name": "Team Project",
                "time_zone": "UTC",
                "current_revision": 1,
                "role": "admin"
            })],
            users: vec![
                json!({"id": OWNER, "display_name": "Owner User"}),
                json!({"id": MEMBER, "display_name": "Member User"}),
            ],
            members: vec![
                json!({"user_id": OWNER, "role": "owner"}),
                json!({"user_id": MEMBER, "role": "member"}),
            ],
        }
    }

    fn summary(&self) -> Value {
        json!({
            "id": self.id,
            "name": self.name,
            "kind": self.kind,
            "color_hex": self.color_hex,
            "version": self.version,
            "role": self.role.wire_name().unwrap_or("unknown")
        })
    }

    fn object(&self) -> Value {
        json!({
            "id": self.id,
            "name": self.name,
            "kind": self.kind,
            "color_hex": self.color_hex,
            "version": self.version
        })
    }

    fn snapshot(&self) -> Value {
        json!({
            "schema_version": "1",
            "workspace": self.object(),
            "actor_role": self.role.wire_name().unwrap_or("unknown"),
            "users": self.users,
            "members": self.members,
            "generated_at": "2026-11-25T00:00:00Z"
        })
    }
}

struct StubState {
    workspaces: Vec<StubWorkspace>,
    project_snapshots: BTreeMap<String, Value>,
}

struct WorkspaceStub {
    state: Mutex<StubState>,
    candidates: Mutex<Vec<Value>>,
    commands: Mutex<Vec<Value>>,
    clear_cache: Mutex<Vec<String>>,
    search_queries: Mutex<Vec<String>>,
    snapshot_requests: Mutex<Vec<String>>,
    conflict_next_update: AtomicBool,
    remove_error: Mutex<Option<String>>,
}

impl WorkspaceStub {
    fn new() -> Self {
        let mut project_snapshots = BTreeMap::new();
        project_snapshots.insert(
            PERSONAL_PROJECT.to_owned(),
            project_snapshot(
                PERSONAL_PROJECT,
                PERSONAL_WS,
                PERSONAL_TASK,
                "Personal Task",
            ),
        );
        project_snapshots.insert(
            TEAM_PROJECT.to_owned(),
            project_snapshot(TEAM_PROJECT, TEAM_WS, TEAM_TASK, "Team Task"),
        );
        Self {
            state: Mutex::new(StubState {
                workspaces: vec![StubWorkspace::personal(), StubWorkspace::team()],
                project_snapshots,
            }),
            candidates: Mutex::new(Vec::new()),
            commands: Mutex::new(Vec::new()),
            clear_cache: Mutex::new(Vec::new()),
            search_queries: Mutex::new(Vec::new()),
            snapshot_requests: Mutex::new(Vec::new()),
            conflict_next_update: AtomicBool::new(false),
            remove_error: Mutex::new(None),
        }
    }

    fn set_workspace_role(&self, workspace_id: &str, role: WorkspaceRole) {
        let mut state = self.state.lock().unwrap();
        if let Some(workspace) = state
            .workspaces
            .iter_mut()
            .find(|workspace| workspace.id == workspace_id)
        {
            workspace.role = role;
        }
    }

    fn set_project_role(&self, workspace_id: &str, project_id: &str, role: Option<&str>) {
        let mut state = self.state.lock().unwrap();
        if let Some(workspace) = state
            .workspaces
            .iter_mut()
            .find(|workspace| workspace.id == workspace_id)
        {
            if let Some(project) = workspace
                .projects
                .iter_mut()
                .find(|project| project["id"] == project_id)
            {
                match role {
                    Some(role) => project["role"] = json!(role),
                    None => project["role"] = Value::Null,
                }
            }
        }
    }

    fn clear_projects(&self, workspace_id: &str) {
        let mut state = self.state.lock().unwrap();
        if let Some(workspace) = state
            .workspaces
            .iter_mut()
            .find(|workspace| workspace.id == workspace_id)
        {
            workspace.projects.clear();
        }
    }

    fn set_candidates(&self, candidates: Vec<(&str, &str)>) {
        *self.candidates.lock().unwrap() = candidates
            .into_iter()
            .map(|(id, name)| json!({"id": id, "display_name": name}))
            .collect();
    }

    fn fail_next_remove(&self, message: &str) {
        *self.remove_error.lock().unwrap() = Some(message.to_owned());
    }

    fn conflict_next_update(&self) {
        self.conflict_next_update.store(true, Ordering::SeqCst);
    }

    fn commands(&self) -> Vec<Value> {
        self.commands.lock().unwrap().clone()
    }

    fn clear_cache_calls(&self) -> Vec<String> {
        self.clear_cache.lock().unwrap().clone()
    }

    fn search_queries(&self) -> Vec<String> {
        self.search_queries.lock().unwrap().clone()
    }

    fn snapshot_requests(&self) -> Vec<String> {
        self.snapshot_requests.lock().unwrap().clone()
    }

    fn load(
        self: &Arc<Self>,
        saved_workspace: Option<&str>,
        actor_id: Option<String>,
        preferences: Option<WorkspacePreferences>,
        preferred_project: Option<&str>,
    ) -> LoadedSnapshot {
        let list = model::parse_workspace_list(&self.list_workspaces_json().unwrap()).unwrap();
        let mut state = WorkspaceState::default();
        state.load_workspaces(list, saved_workspace);
        let active = state.active_workspace_id().unwrap().to_owned();
        let workspace_snapshot =
            model::parse_workspace_snapshot(&self.workspace_snapshot_json(&active).unwrap())
                .unwrap();
        state.install_workspace_snapshot(&active, workspace_snapshot);
        let projects =
            model::parse_workspace_projects(&self.list_workspace_projects_json(&active).unwrap())
                .unwrap();
        let selected = state
            .install_projects(&active, projects, preferred_project)
            .unwrap();
        if let Some(project_id) = selected.as_deref() {
            let role = state.selected_project().and_then(|project| project.role);
            if role.is_some() {
                let snapshot = model::parse(&self.snapshot_json(project_id).unwrap()).unwrap();
                state.install_project_snapshot(&active, snapshot).unwrap();
            } else {
                state.clear_project_snapshot();
            }
        }
        let snapshot = state
            .project_snapshot()
            .cloned()
            .unwrap_or_else(|| Snapshot {
                project: Project {
                    id: String::new(),
                    workspace_id: Some(active.clone()),
                    name: state
                        .active_workspace()
                        .map(|workspace| workspace.name.clone())
                        .unwrap_or_default(),
                    time_zone: "UTC".to_owned(),
                    current_revision: 0,
                },
                members: Vec::new(),
                tasks: Vec::new(),
            });
        LoadedSnapshot {
            snapshot,
            server: Some(ServerSession {
                client: self.clone(),
                project_id: selected.unwrap_or_default(),
            }),
            workspace: Some(WorkspaceBootstrap {
                state,
                actor_id,
                preferences,
                error: None,
                notice: None,
            }),
        }
    }
}

impl PlannerClient for WorkspaceStub {
    fn snapshot_json(&self, project_id: &str) -> Result<String, String> {
        self.snapshot_requests
            .lock()
            .unwrap()
            .push(project_id.to_owned());
        self.state
            .lock()
            .unwrap()
            .project_snapshots
            .get(project_id)
            .cloned()
            .map(|value| value.to_string())
            .ok_or_else(|| {
                json!({"code": "permission_denied", "message": "project access denied", "retryable": false})
                    .to_string()
            })
    }

    fn execute_command_json(&self, _: &str) -> Result<String, String> {
        Err(
            json!({"code": "invalid_state", "message": "task writes are not part of this stub"})
                .to_string(),
        )
    }

    fn list_workspaces_json(&self) -> Result<String, String> {
        let state = self.state.lock().unwrap();
        Ok(json!({
            "workspaces": state.workspaces.iter().map(StubWorkspace::summary).collect::<Vec<_>>()
        })
        .to_string())
    }

    fn list_workspace_projects_json(&self, workspace_id: &str) -> Result<String, String> {
        let state = self.state.lock().unwrap();
        let Some(workspace) = state
            .workspaces
            .iter()
            .find(|workspace| workspace.id == workspace_id)
        else {
            return Err(
                json!({"code": "permission_denied", "message": "workspace access denied"})
                    .to_string(),
            );
        };
        Ok(json!({
            "workspace_id": workspace_id,
            "projects": workspace.projects
        })
        .to_string())
    }

    fn workspace_snapshot_json(&self, workspace_id: &str) -> Result<String, String> {
        let state = self.state.lock().unwrap();
        state
            .workspaces
            .iter()
            .find(|workspace| workspace.id == workspace_id)
            .map(|workspace| workspace.snapshot().to_string())
            .ok_or_else(|| {
                json!({"code": "permission_denied", "message": "workspace access denied"})
                    .to_string()
            })
    }

    fn search_workspace_member_candidates_json(
        &self,
        request_json: &str,
    ) -> Result<String, String> {
        let request: Value = serde_json::from_str(request_json).unwrap();
        self.search_queries
            .lock()
            .unwrap()
            .push(request["query"].as_str().unwrap_or_default().to_owned());
        let candidates = self.candidates.lock().unwrap().clone();
        Ok(json!({"candidates": candidates}).to_string())
    }

    fn execute_workspace_command_json(&self, command_json: &str) -> Result<String, String> {
        let command: Value = serde_json::from_str(command_json).unwrap();
        self.commands.lock().unwrap().push(command.clone());
        let workspace_id = command["workspace_id"].as_str().unwrap_or_default();
        let command_id = command["command_id"].clone();
        let mut state = self.state.lock().unwrap();

        if command["command"]["type"] == "create_workspace" {
            let value = &command["command"]["value"];
            let workspace = StubWorkspace {
                id: workspace_id.to_owned(),
                name: value["name"].as_str().unwrap_or_default().to_owned(),
                kind: "team",
                color_hex: value["color_hex"].as_str().unwrap_or("#0A84FF").to_owned(),
                version: 1,
                role: WorkspaceRole::Owner,
                projects: Vec::new(),
                users: vec![json!({"id": OWNER, "display_name": "Owner User"})],
                members: vec![json!({"user_id": OWNER, "role": "owner"})],
            };
            let result = json!({
                "command_id": command_id,
                "workspace_version": 1,
                "workspace": workspace.object()
            });
            state.workspaces.push(workspace);
            return Ok(result.to_string());
        }

        let Some(workspace) = state
            .workspaces
            .iter_mut()
            .find(|workspace| workspace.id == workspace_id)
        else {
            return Err(
                json!({"code": "permission_denied", "message": "workspace access denied"})
                    .to_string(),
            );
        };

        match command["command"]["type"].as_str().unwrap_or_default() {
            "update_workspace" => {
                if self.conflict_next_update.swap(false, Ordering::SeqCst) {
                    workspace.version += 1;
                    return Err(json!({
                        "code": "conflict",
                        "message": "workspace version conflict",
                        "retryable": false,
                        "workspace_id": workspace.id,
                        "current_workspace_version": workspace.version
                    })
                    .to_string());
                }
                if let Some(name) = command["command"]["value"]["name"].as_str() {
                    workspace.name = name.to_owned();
                }
                if let Some(color) = command["command"]["value"]["color_hex"].as_str() {
                    workspace.color_hex = color.to_owned();
                }
                workspace.version += 1;
                Ok(json!({
                    "command_id": command_id,
                    "workspace_version": workspace.version,
                    "workspace": workspace.object()
                })
                .to_string())
            }
            "upsert_workspace_member" => {
                let user_id = command["command"]["value"]["user_id"]
                    .as_str()
                    .unwrap_or_default();
                let role = command["command"]["value"]["role"]
                    .as_str()
                    .unwrap_or("member");
                if let Some(existing) = workspace
                    .members
                    .iter_mut()
                    .find(|member| member["user_id"] == user_id)
                {
                    existing["role"] = json!(role);
                } else {
                    workspace
                        .members
                        .push(json!({"user_id": user_id, "role": role}));
                    workspace
                        .users
                        .push(json!({"id": user_id, "display_name": "Candidate User"}));
                }
                workspace.version += 1;
                Ok(json!({
                    "command_id": command_id,
                    "workspace_version": workspace.version,
                    "workspace": workspace.object(),
                    "member": {"user_id": user_id, "role": role}
                })
                .to_string())
            }
            "remove_workspace_member" => {
                let user_id = command["command"]["value"]["user_id"]
                    .as_str()
                    .unwrap_or_default();
                if let Some(message) = self.remove_error.lock().unwrap().clone() {
                    return Err(json!({
                        "code": "failed_precondition",
                        "message": message,
                        "retryable": false
                    })
                    .to_string());
                }
                workspace
                    .members
                    .retain(|member| member["user_id"] != user_id);
                workspace.version += 1;
                Ok(json!({
                    "command_id": command_id,
                    "workspace_version": workspace.version,
                    "workspace": workspace.object(),
                    "removed_user_id": user_id
                })
                .to_string())
            }
            other => Err(json!({
                "code": "invalid_argument",
                "message": format!("unsupported workspace command {other}")
            })
            .to_string()),
        }
    }

    fn clear_workspace_cache(&self, workspace_id: &str) -> Result<(), String> {
        self.clear_cache
            .lock()
            .unwrap()
            .push(workspace_id.to_owned());
        Ok(())
    }
}

fn open(
    cx: &mut TestAppContext,
    loaded: LoadedSnapshot,
    view_dir: PathBuf,
) -> (Entity<PlannerView>, &mut VisualTestContext) {
    cx.update(SearchInput::bind_keys);
    cx.add_window_view(|window, cx| {
        let planner = PlannerView::from_loaded(
            loaded,
            Some(ANCHOR.parse().unwrap()),
            None,
            Weekday::Mon,
            Some(ViewPreferences::new(view_dir)),
            cx,
        );
        planner.observe_input_focus(window, cx);
        planner.focus_handle.focus(window);
        planner
    })
}

fn center(cx: &mut VisualTestContext, selector: &'static str) -> Point<Pixels> {
    cx.run_until_parked();
    cx.debug_bounds(selector)
        .unwrap_or_else(|| panic!("element not drawn: {selector}"))
        .center()
}

fn click(cx: &mut VisualTestContext, selector: &'static str) {
    let position = center(cx, selector);
    cx.simulate_click(position, Modifiers::default());
    cx.run_until_parked();
}

fn assert_accessible() -> Vec<accessibility::AccessibleNode> {
    let nodes = accessibility::snapshot();
    accessibility::validate(&nodes).unwrap();
    nodes
}

fn node_value<'a>(nodes: &'a [accessibility::AccessibleNode], id: &str) -> Option<&'a str> {
    nodes
        .iter()
        .find(|node| node.id == id)
        .map(|node| node.value.as_str())
}

#[gpui::test]
fn workspace_switch_clears_old_context_atomically_and_persists_actor_choice(
    cx: &mut TestAppContext,
) {
    let directory = tempfile::tempdir().unwrap();
    let workspace_prefs_dir = directory.path().join("workspace-prefs");
    let ui_preferences = WorkspacePreferences::new(workspace_prefs_dir.clone());
    let assertion_preferences = WorkspacePreferences::new(workspace_prefs_dir);
    let stub = Arc::new(WorkspaceStub::new());
    let loaded = stub.load(
        Some(PERSONAL_WS),
        Some(OWNER.to_owned()),
        Some(ui_preferences),
        None,
    );
    let (planner, cx) = open(cx, loaded, directory.path().join("views"));

    cx.read(|cx| {
        let planner = planner.read(cx);
        assert_eq!(planner.project_id, PERSONAL_PROJECT);
        assert_eq!(planner.tasks[0].title, "Personal Task");
        assert_eq!(
            planner.workspace.state.active_workspace_id(),
            Some(PERSONAL_WS)
        );
    });
    let switcher = cx.debug_bounds("workspace-switcher").unwrap();
    assert!(switcher.size.height >= px(44.0));
    assert!(switcher.size.width > px(0.0));

    let switcher_position = center(cx, "workspace-switcher");
    cx.simulate_click(switcher_position, Modifiers::default());
    cx.run_until_parked();
    let menu_nodes = assert_accessible();
    assert!(menu_nodes
        .iter()
        .any(|node| node.id == "workspace-switcher-menu"));
    let team_option = leak(format!("workspace-menu-option-{TEAM_WS}"));
    let option_position = center(cx, team_option);
    cx.simulate_click(option_position, Modifiers::default());

    cx.read(|cx| {
        let planner = planner.read(cx);
        assert_eq!(planner.project_id, TEAM_PROJECT);
        assert_eq!(planner.tasks.len(), 1);
        assert_eq!(planner.tasks[0].title, "Team Task");
        assert_eq!(
            planner
                .workspace
                .state
                .projects()
                .iter()
                .map(|project| project.id.as_str())
                .collect::<Vec<_>>(),
            [TEAM_PROJECT]
        );
        assert!(planner.workspace.state.project_snapshot().is_some());
    });
    assert!(stub.clear_cache_calls().contains(&PERSONAL_WS.to_owned()));
    assert_eq!(
        assertion_preferences
            .load(OWNER)
            .active_workspace_id
            .as_deref(),
        Some(TEAM_WS)
    );
    let nodes = assert_accessible();
    assert!(nodes.iter().any(|node| node.id == "workspace-switcher"));
    assert!(nodes.iter().any(|node| node.id == "project-navigation"));
}

#[gpui::test]
fn member_role_hides_directory_and_management_is_read_only(cx: &mut TestAppContext) {
    let directory = tempfile::tempdir().unwrap();
    let stub = Arc::new(WorkspaceStub::new());
    stub.set_workspace_role(TEAM_WS, WorkspaceRole::Member);
    let loaded = stub.load(Some(TEAM_WS), None, None, None);
    let (planner, cx) = open(cx, loaded, directory.path().join("views"));

    click(cx, "workspace-switcher");
    click(cx, "workspace-menu-manage");

    cx.read(|cx| {
        let planner = planner.read(cx);
        assert_eq!(planner.workspace.state.actor_role(), WorkspaceRole::Member);
        assert!(planner.workspace.management.is_some());
    });
    assert!(cx.debug_bounds("workspace-readonly-banner").is_some());
    assert!(cx.debug_bounds("workspace-members-hidden").is_some());
    let close = cx.debug_bounds("workspace-management-close").unwrap();
    assert!(close.size.height >= px(32.0) && close.size.width >= px(32.0));
    assert!(cx.debug_bounds("workspace-members-list").is_none());
    assert!(cx.debug_bounds("workspace-general-save").is_none());

    let nodes = assert_accessible();
    let hidden = node_value(&nodes, "workspace-members-hidden").unwrap();
    assert!(hidden.contains("仅所有者/管理员可查看成员"));
    cx.update(|window, cx| {
        planner.update(cx, |view, _| view.focus_handle.focus(window));
    });
    cx.simulate_keystrokes("escape");
    cx.run_until_parked();
    cx.read(|cx| assert!(planner.read(cx).workspace.management.is_none()));
}

#[gpui::test]
fn owner_removal_requires_confirmation_and_surfaces_active_assignment_error(
    cx: &mut TestAppContext,
) {
    let directory = tempfile::tempdir().unwrap();
    let stub = Arc::new(WorkspaceStub::new());
    stub.fail_next_remove("workspace member has active task assignments");
    let loaded = stub.load(Some(TEAM_WS), None, None, None);
    let (planner, cx) = open(cx, loaded, directory.path().join("views"));

    click(cx, "workspace-switcher");
    click(cx, "workspace-menu-manage");
    assert!(stub.search_queries().iter().any(String::is_empty));

    let remove_selector = leak(format!("workspace-member-remove-{MEMBER}"));
    let confirm_selector = leak(format!("workspace-member-remove-confirm-{MEMBER}"));
    let confirm_box_selector = leak(format!("workspace-member-remove-confirm-box-{MEMBER}"));
    click(cx, remove_selector);
    assert!(cx.debug_bounds(confirm_box_selector).is_some());
    assert!(stub.commands().is_empty());

    click(cx, confirm_selector);
    let commands = stub.commands();
    assert_eq!(commands.len(), 1);
    assert_eq!(commands[0]["command"]["type"], "remove_workspace_member");
    cx.read(|cx| {
        let planner = planner.read(cx);
        let management = planner.workspace.management.as_ref().unwrap();
        assert!(matches!(
            management.status.as_ref(),
            Some(super::workspace_ui::ManagementStatus::Error { .. })
        ));
        let members = planner
            .workspace
            .state
            .workspace_snapshot()
            .unwrap()
            .directory_members();
        assert_eq!(members.len(), 2);
    });
    let nodes = assert_accessible();
    let status = node_value(&nodes, "workspace-management-status").unwrap();
    assert!(status.contains("未完成的任务指派"));
    assert!(nodes
        .iter()
        .any(|node| node.id == "workspace-management-refresh"));
}

#[gpui::test]
fn owner_adds_candidate_and_changes_member_role(cx: &mut TestAppContext) {
    let directory = tempfile::tempdir().unwrap();
    let stub = Arc::new(WorkspaceStub::new());
    stub.set_candidates(vec![(CANDIDATE, "Candidate User")]);
    let loaded = stub.load(Some(TEAM_WS), None, None, None);
    let (planner, cx) = open(cx, loaded, directory.path().join("views"));

    click(cx, "workspace-switcher");
    click(cx, "workspace-menu-manage");
    let candidate_row = leak(format!("workspace-member-candidate-{CANDIDATE}"));
    assert!(cx.debug_bounds(candidate_row).is_some());
    assert!(stub.search_queries().iter().any(String::is_empty));

    let candidate_admin = leak(format!("workspace-member-add-role-{CANDIDATE}-admin"));
    let candidate_add = leak(format!("workspace-member-add-{CANDIDATE}"));
    click(cx, candidate_admin);
    click(cx, candidate_add);
    let commands = stub.commands();
    assert_eq!(commands.len(), 1);
    assert_eq!(commands[0]["command"]["type"], "upsert_workspace_member");
    assert_eq!(commands[0]["command"]["value"]["user_id"], CANDIDATE);
    assert_eq!(commands[0]["command"]["value"]["role"], "admin");
    cx.read(|cx| {
        let members = planner
            .read(cx)
            .workspace
            .state
            .workspace_snapshot()
            .unwrap()
            .directory_members();
        assert!(members
            .iter()
            .any(|member| member.user_id == CANDIDATE && member.role == WorkspaceRole::Admin));
    });

    let member_guest = leak(format!("workspace-member-role-{MEMBER}-guest"));
    click(cx, member_guest);
    let commands = stub.commands();
    assert_eq!(commands.len(), 2);
    assert_eq!(commands[1]["command"]["type"], "upsert_workspace_member");
    assert_eq!(commands[1]["command"]["value"]["user_id"], MEMBER);
    assert_eq!(commands[1]["command"]["value"]["role"], "guest");
    cx.read(|cx| {
        let members = planner
            .read(cx)
            .workspace
            .state
            .workspace_snapshot()
            .unwrap()
            .directory_members();
        assert!(members
            .iter()
            .any(|member| member.user_id == MEMBER && member.role == WorkspaceRole::Guest));
    });
    let _ = assert_accessible();
}

#[gpui::test]
fn metadata_only_project_shows_unjoined_state_without_task_read(cx: &mut TestAppContext) {
    let directory = tempfile::tempdir().unwrap();
    let stub = Arc::new(WorkspaceStub::new());
    stub.set_project_role(TEAM_WS, TEAM_PROJECT, None);
    let loaded = stub.load(Some(TEAM_WS), None, None, None);
    let (planner, cx) = open(cx, loaded, directory.path().join("views"));

    assert!(stub.snapshot_requests().is_empty());
    cx.read(|cx| {
        let planner = planner.read(cx);
        assert!(planner.tasks.is_empty());
        assert!(planner.workspace.state.project_snapshot().is_none());
        assert_eq!(
            planner
                .workspace
                .state
                .selected_project()
                .unwrap()
                .role_label(),
            "未加入项目"
        );
    });
    assert!(cx.debug_bounds("project-unjoined-state").is_some());
    let nodes = assert_accessible();
    assert!(node_value(&nodes, "project-unjoined-state")
        .unwrap()
        .contains("尚未加入"));
    assert!(!stub
        .snapshot_requests()
        .iter()
        .any(|project| project == TEAM_PROJECT));
}

#[gpui::test]
fn empty_workspace_shows_empty_state_without_stale_tasks(cx: &mut TestAppContext) {
    let directory = tempfile::tempdir().unwrap();
    let stub = Arc::new(WorkspaceStub::new());
    stub.clear_projects(PERSONAL_WS);
    let loaded = stub.load(Some(PERSONAL_WS), None, None, None);
    let (planner, cx) = open(cx, loaded, directory.path().join("views"));

    cx.read(|cx| {
        let planner = planner.read(cx);
        assert!(planner.tasks.is_empty());
        assert!(planner.workspace.state.projects().is_empty());
    });
    assert!(cx.debug_bounds("project-empty-state").is_some());
    assert!(cx.debug_bounds("project-navigation-empty").is_some());
    let nodes = assert_accessible();
    assert!(node_value(&nodes, "project-empty-state")
        .unwrap()
        .contains("此工作区还没有项目"));
}

#[gpui::test]
fn workspace_update_conflict_keeps_draft_and_refreshes_version(cx: &mut TestAppContext) {
    let directory = tempfile::tempdir().unwrap();
    let stub = Arc::new(WorkspaceStub::new());
    stub.conflict_next_update();
    let loaded = stub.load(Some(TEAM_WS), None, None, None);
    let (planner, cx) = open(cx, loaded, directory.path().join("views"));

    click(cx, "workspace-switcher");
    click(cx, "workspace-menu-manage");
    let name_input = cx.read(|cx| {
        planner
            .read(cx)
            .workspace
            .management
            .as_ref()
            .unwrap()
            .name_input
            .clone()
    });
    name_input.update(cx, |input, cx| input.set_value("Renamed Team", cx));
    click(cx, "workspace-general-save");

    let commands = stub.commands();
    assert_eq!(commands.len(), 1);
    assert_eq!(commands[0]["command"]["type"], "update_workspace");
    assert_eq!(commands[0]["expected_workspace_version"], 2);
    cx.read(|cx| {
        let planner = planner.read(cx);
        let management = planner.workspace.management.as_ref().unwrap();
        assert_eq!(management.expected_version, 3);
        assert_eq!(management.name_input.read(cx).committed(), "Renamed Team");
        assert!(matches!(
            management.status.as_ref(),
            Some(super::workspace_ui::ManagementStatus::Error { .. })
        ));
    });
    let nodes = assert_accessible();
    let status = node_value(&nodes, "workspace-management-status").unwrap();
    assert!(status.contains("工作区已被其他成员更新"));
    assert!(status.contains('3'));
}

#[gpui::test]
fn create_workspace_waits_for_server_and_switches_to_new_workspace(cx: &mut TestAppContext) {
    let directory = tempfile::tempdir().unwrap();
    let stub = Arc::new(WorkspaceStub::new());
    let loaded = stub.load(Some(PERSONAL_WS), None, None, None);
    let (planner, cx) = open(cx, loaded, directory.path().join("views"));

    click(cx, "workspace-switcher");
    click(cx, "workspace-menu-create");
    let (name_input, color_input) = cx.read(|cx| {
        let create = planner.read(cx).workspace.create.as_ref().unwrap();
        (create.name_input.clone(), create.color_input.clone())
    });
    name_input.update(cx, |input, cx| input.set_value("New Team", cx));
    color_input.update(cx, |input, cx| input.set_value("#30D158", cx));
    click(cx, "workspace-create-submit");

    let commands = stub.commands();
    assert_eq!(commands.len(), 1);
    assert_eq!(commands[0]["command"]["type"], "create_workspace");
    let created_id = commands[0]["workspace_id"].as_str().unwrap().to_owned();
    cx.read(|cx| {
        let planner = planner.read(cx);
        assert!(planner.workspace.create.is_none());
        assert_eq!(
            planner.workspace.state.active_workspace_id(),
            Some(created_id.as_str())
        );
        assert_eq!(
            planner
                .workspace
                .state
                .active_workspace()
                .map(|workspace| workspace.name.as_str()),
            Some("New Team")
        );
        assert!(planner
            .workspace
            .notice
            .as_deref()
            .is_some_and(|notice| notice.contains("团队工作区已创建")));
    });
    let _ = assert_accessible();
}

fn srgb_channel(value: u32) -> f64 {
    let channel = value as f64 / 255.0;
    if channel <= 0.04045 {
        channel / 12.92
    } else {
        ((channel + 0.055) / 1.055).powf(2.4)
    }
}

fn relative_luminance(color: u32) -> f64 {
    0.2126 * srgb_channel((color >> 16) & 0xFF)
        + 0.7152 * srgb_channel((color >> 8) & 0xFF)
        + 0.0722 * srgb_channel(color & 0xFF)
}

fn contrast_ratio(left: u32, right: u32) -> f64 {
    let left = relative_luminance(left);
    let right = relative_luminance(right);
    (left.max(right) + 0.05) / (left.min(right) + 0.05)
}

#[test]
fn workspace_palette_meets_text_and_signal_contrast() {
    for background in [BG, PANEL, EDITOR_PANEL, HEADER, 0x153864] {
        assert!(
            contrast_ratio(TEXT, background) >= 4.5,
            "TEXT contrast on {background:#08X} was {}",
            contrast_ratio(TEXT, background)
        );
    }
    for background in [BG, PANEL, EDITOR_PANEL, HEADER] {
        assert!(
            contrast_ratio(MUTED, background) >= 4.5,
            "MUTED contrast on {background:#08X} was {}",
            contrast_ratio(MUTED, background)
        );
    }
    for signal in [ACCENT, SUCCESS, WARNING] {
        assert!(contrast_ratio(signal, PANEL) >= 3.0);
        assert!(contrast_ratio(signal, BG) >= 3.0);
    }
}
