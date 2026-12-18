//! Asynchronous Workspace actions, mutations, and permission recovery.

use std::collections::BTreeMap;
use std::sync::Arc;

use gpui::prelude::*;
use gpui::{Context, Focusable, Window};
use kshift_windows::editing::CommandIds;
use kshift_windows::model::{
    self, Snapshot, WorkspaceKind, WorkspaceList, WorkspaceMemberCandidates, WorkspaceProjects,
    WorkspaceRole, WorkspaceSnapshot,
};
use kshift_windows::planner::Planner;
use kshift_windows::workspace::{
    build_workspace_command_json, member_search_command_json, new_workspace_id,
    sort_member_candidates, WorkspaceCommand, WorkspaceCommandResult, WorkspaceFailure,
    WorkspaceOperation,
};

use super::search_input::SearchInput;
use super::workspace_ui::{
    CreateWorkspaceState, ManagementBusy, ManagementState, ManagementStatus, CREATE_INPUT_WIDTH,
    INPUT_WIDTH,
};
use super::{PlannerClient, PlannerView};

struct WorkspaceLoadResult {
    workspace_id: String,
    snapshot: Result<WorkspaceSnapshot, WorkspaceFailure>,
    projects: Result<WorkspaceProjects, WorkspaceFailure>,
    preferred_project: Option<String>,
}

struct ProjectLoadResult {
    workspace_id: String,
    project_id: String,
    snapshot: Result<Snapshot, WorkspaceFailure>,
}

struct ManagementWriteCommitted {
    result: WorkspaceCommandResult,
    snapshot: Result<WorkspaceSnapshot, WorkspaceFailure>,
    list: Result<WorkspaceList, WorkspaceFailure>,
}

struct ManagementWriteWorker {
    workspace_id: String,
    operation: WorkspaceOperation,
    outcome: Result<ManagementWriteCommitted, WorkspaceFailure>,
}

struct ManagementRefreshWorker {
    workspace_id: String,
    snapshot: Result<WorkspaceSnapshot, WorkspaceFailure>,
    list: Result<WorkspaceList, WorkspaceFailure>,
}

struct CreateWorkspaceWorker {
    workspace_id: String,
    outcome: Result<WorkspaceCommandResult, WorkspaceFailure>,
    list: Result<WorkspaceList, WorkspaceFailure>,
}

fn parse_response<T>(
    result: Result<String, String>,
    parse: impl FnOnce(&str) -> Result<T, serde_json::Error>,
    label: &str,
) -> Result<T, WorkspaceFailure> {
    let text = result.map_err(|error| WorkspaceFailure::parse(&error))?;
    parse(&text).map_err(|error| {
        WorkspaceFailure::local("protocol_error", format!("解析{label}失败：{error}"), false)
    })
}

fn command_failure(
    result: Result<String, String>,
) -> Result<WorkspaceCommandResult, WorkspaceFailure> {
    parse_response(
        result,
        model::parse_workspace_command_result,
        "工作区命令结果",
    )
}

impl PlannerView {
    fn workspace_client(&self) -> Option<Arc<dyn PlannerClient>> {
        self.server.as_ref().map(|server| server.client.clone())
    }

    fn save_active_workspace_selection(&mut self, workspace_id: &str) {
        let Some(actor_id) = self.workspace.actor_id.clone() else {
            return;
        };
        let Some(preferences) = self.workspace.preferences.as_ref() else {
            return;
        };
        if let Err(error) = preferences.save_active_workspace(&actor_id, workspace_id) {
            self.workspace.notice = Some(format!("无法保存工作区选择：{error}"));
        }
    }

    fn save_selected_project_selection(&mut self, workspace_id: &str, project_id: &str) {
        let Some(actor_id) = self.workspace.actor_id.clone() else {
            return;
        };
        let Some(preferences) = self.workspace.preferences.as_ref() else {
            return;
        };
        if let Err(error) = preferences.save_selected_project(&actor_id, workspace_id, project_id) {
            self.workspace.notice = Some(format!("无法保存项目选择：{error}"));
        }
    }

    fn clear_planner_scope(&mut self, cx: &mut Context<Self>) {
        self.editor = None;
        self.notice = None;
        self.tasks.clear();
        self.members.clear();
        self.rows.clear();
        self.current_revision = 0;
        self.project_id.clear();
        self.planner = Planner::new(self.today);
        self.table_row_focus.clear();
        self.table_viewport = Default::default();
        self.show_filters = false;
        if let Some(server) = &mut self.server {
            server.project_id.clear();
        }
        self.search.update(cx, |input, cx| input.clear(cx));
    }

    pub(super) fn select_workspace(
        &mut self,
        workspace_id: String,
        window: Option<&mut Window>,
        cx: &mut Context<Self>,
    ) {
        self.workspace.menu_open = false;
        self.workspace.management = None;
        self.workspace.create = None;
        let Some(client) = self.workspace_client() else {
            self.workspace.notice = Some("fixture 模式不支持切换服务端工作区。".to_owned());
            cx.notify();
            return;
        };
        let old_workspace_id = self
            .workspace
            .state
            .active_workspace_id()
            .map(str::to_owned);
        if old_workspace_id.as_deref() == Some(workspace_id.as_str()) {
            if self.workspace.state.project_snapshot().is_none()
                && !self.workspace.state.is_loading_workspace()
                && !self.workspace.state.is_loading_project()
            {
                self.retry_workspace(cx);
            }
            cx.notify();
            return;
        }

        if let Some(window) = window {
            self.leave_search(window, cx);
            self.retire_ime(window);
        } else {
            self.search.update(cx, |input, cx| input.cancel_preedit(cx));
        }
        self.workspace.generation = self.workspace.generation.wrapping_add(1);
        let generation = self.workspace.generation;
        match self.workspace.state.switch_workspace(&workspace_id) {
            Ok(true) => {}
            Ok(false) => {
                cx.notify();
                return;
            }
            Err(error) => {
                self.workspace.error = Some(WorkspaceFailure::local(
                    "workspace_state",
                    error.to_string(),
                    false,
                ));
                cx.notify();
                return;
            }
        }
        let workspace_name = self
            .workspace
            .state
            .active_workspace()
            .map(|workspace| workspace.name.clone())
            .unwrap_or_else(|| "工作区".to_owned());
        self.clear_planner_scope(cx);
        self.title = workspace_name.into();
        self.subtitle = "正在加载工作区…".into();
        self.workspace.error = None;
        self.workspace.notice = None;
        self.save_active_workspace_selection(&workspace_id);
        if let Some(old) = old_workspace_id.as_deref() {
            let _ = client.clear_workspace_cache(old);
        }
        let preferred_project = self.workspace.selected_project_preference(&workspace_id);
        self.load_workspace_context(workspace_id, preferred_project, generation, cx);
        cx.notify();
    }

    pub(super) fn select_project(
        &mut self,
        project_id: String,
        window: Option<&mut Window>,
        cx: &mut Context<Self>,
    ) {
        self.workspace.menu_open = false;
        self.workspace.management = None;
        self.workspace.create = None;
        let Some(workspace_id) = self
            .workspace
            .state
            .active_workspace_id()
            .map(str::to_owned)
        else {
            return;
        };
        let Some(project) = self
            .workspace
            .state
            .projects()
            .iter()
            .find(|project| project.id == project_id)
            .cloned()
        else {
            self.workspace.error = Some(WorkspaceFailure::local(
                "protocol_error",
                "所选项目不在当前工作区列表中，请刷新后重试。",
                true,
            ));
            cx.notify();
            return;
        };
        if self.workspace.state.selected_project_id() == Some(project_id.as_str())
            && self.workspace.state.project_snapshot().is_some()
        {
            cx.notify();
            return;
        }
        let Some(client) = self.workspace_client() else {
            self.workspace.notice = Some("fixture 模式不支持切换项目。".to_owned());
            cx.notify();
            return;
        };
        if let Some(window) = window {
            self.leave_search(window, cx);
            self.retire_ime(window);
        } else {
            self.search.update(cx, |input, cx| input.cancel_preedit(cx));
        }
        self.workspace.generation = self.workspace.generation.wrapping_add(1);
        let generation = self.workspace.generation;
        if let Err(error) = self.workspace.state.begin_project_load(&project_id) {
            self.workspace.error = Some(WorkspaceFailure::local(
                "workspace_state",
                error.to_string(),
                false,
            ));
            cx.notify();
            return;
        }
        self.save_selected_project_selection(&workspace_id, &project_id);
        self.clear_planner_scope(cx);
        self.title = project.name.clone().into();
        self.subtitle = if project.role.is_none() {
            "未加入项目".into()
        } else {
            "正在加载项目…".into()
        };
        self.workspace.error = None;
        self.workspace.notice = None;
        if project.role.is_none() {
            self.workspace.state.clear_project_snapshot();
            self.workspace.notice =
                Some("未加入项目：请联系项目管理员将你加入项目后再重试。".to_owned());
            cx.notify();
            return;
        }
        let _ = client;
        self.load_project_snapshot(workspace_id, project_id, generation, cx);
        cx.notify();
    }

    pub(super) fn refresh_workspaces(&mut self, cx: &mut Context<Self>) {
        let Some(client) = self.workspace_client() else {
            self.workspace.notice = Some("fixture 模式无需刷新工作区。".to_owned());
            cx.notify();
            return;
        };
        self.workspace.generation = self.workspace.generation.wrapping_add(1);
        let generation = self.workspace.generation;
        let task = cx.spawn(async move |view, cx| {
            let list = cx
                .background_spawn(async move {
                    parse_response(
                        client.list_workspaces_json(),
                        model::parse_workspace_list,
                        "工作区列表",
                    )
                })
                .await;
            let _ = view.update(cx, |this, cx| {
                this.complete_workspace_refresh(generation, list, cx);
                cx.notify();
            });
        });
        task.detach();
    }

    fn complete_workspace_refresh(
        &mut self,
        generation: u64,
        list: Result<WorkspaceList, WorkspaceFailure>,
        cx: &mut Context<Self>,
    ) {
        if self.workspace.generation != generation {
            return;
        }
        let list = match list {
            Ok(list) => list,
            Err(failure) => {
                if failure.code == "permission_denied" {
                    self.handle_workspace_permission_denied(failure, cx);
                } else {
                    self.workspace.error = Some(failure);
                }
                return;
            }
        };
        let reconcile = self.workspace.state.reconcile_workspaces(list);
        let Some(workspace_id) = reconcile.workspace_id else {
            self.clear_planner_scope(cx);
            self.title = "Kshift".into();
            self.subtitle = "没有可访问的工作区".into();
            self.workspace.error = Some(WorkspaceFailure::local(
                "no_workspace",
                "没有可访问的工作区。请刷新或重新登录后重试。",
                true,
            ));
            return;
        };
        if reconcile.reload_required || reconcile.switched {
            self.clear_planner_scope(cx);
            self.workspace.error = None;
            self.workspace.notice = Some(if reconcile.role_changed {
                "工作区角色已变化，正在重新加载当前工作区。".to_owned()
            } else {
                "工作区访问已变化，正在重新加载。".to_owned()
            });
            self.title = self
                .workspace
                .state
                .active_workspace()
                .map(|workspace| workspace.name.clone())
                .unwrap_or_else(|| "工作区".to_owned())
                .into();
            self.subtitle = "正在加载工作区…".into();
            let preferred_project = self.workspace.selected_project_preference(&workspace_id);
            self.load_workspace_context(workspace_id, preferred_project, generation, cx);
        } else {
            self.workspace.error = None;
            self.workspace.notice = Some("工作区列表已更新。".to_owned());
        }
    }

    pub(super) fn retry_workspace(&mut self, cx: &mut Context<Self>) {
        self.workspace.error = None;
        self.refresh_workspaces(cx);
    }

    pub(super) fn return_to_personal(
        &mut self,
        window: Option<&mut Window>,
        cx: &mut Context<Self>,
    ) {
        let Some(personal) = self
            .workspace
            .state
            .workspaces()
            .iter()
            .find(|workspace| workspace.kind == WorkspaceKind::Personal)
            .map(|workspace| workspace.id.clone())
        else {
            self.workspace.error = Some(WorkspaceFailure::local(
                "no_workspace",
                "没有可访问的个人工作区。",
                true,
            ));
            cx.notify();
            return;
        };
        self.select_workspace(personal, window, cx);
    }

    fn handle_workspace_permission_denied(
        &mut self,
        failure: WorkspaceFailure,
        cx: &mut Context<Self>,
    ) {
        self.workspace.generation = self.workspace.generation.wrapping_add(1);
        let generation = self.workspace.generation;
        self.workspace.menu_open = false;
        self.workspace.management = None;
        self.workspace.create = None;
        self.clear_planner_scope(cx);
        if self.workspace.state.active_is_personal() {
            self.workspace.state.clear_content();
            self.workspace.state.clear_project_snapshot();
            self.workspace.error = Some(failure);
            self.title = "Kshift".into();
            self.subtitle = "工作区权限已变化".into();
            return;
        }
        if let Some(personal) = self.workspace.state.fallback_to_personal() {
            self.save_active_workspace_selection(&personal);
            self.workspace.error = Some(failure);
            self.workspace.notice =
                Some("当前工作区权限已变化，已清空旧内容并返回个人空间。".to_owned());
            self.title = self
                .workspace
                .state
                .active_workspace()
                .map(|workspace| workspace.name.clone())
                .unwrap_or_else(|| "个人空间".to_owned())
                .into();
            self.subtitle = "正在重新加载个人空间…".into();
            let preferred_project = self.workspace.selected_project_preference(&personal);
            self.load_workspace_context(personal, preferred_project, generation, cx);
        } else {
            self.workspace.error = Some(failure);
            self.title = "Kshift".into();
            self.subtitle = "没有可访问的工作区".into();
        }
    }

    fn load_workspace_context(
        &mut self,
        workspace_id: String,
        preferred_project: Option<String>,
        generation: u64,
        cx: &mut Context<Self>,
    ) {
        let Some(client) = self.workspace_client() else {
            return;
        };
        let workspace_for_task = workspace_id.clone();
        let task = cx.spawn(async move |view, cx| {
            let result = cx
                .background_spawn(async move {
                    let snapshot = parse_response(
                        client.workspace_snapshot_json(&workspace_for_task),
                        model::parse_workspace_snapshot,
                        "工作区快照",
                    );
                    let projects = parse_response(
                        client.list_workspace_projects_json(&workspace_for_task),
                        model::parse_workspace_projects,
                        "项目列表",
                    );
                    WorkspaceLoadResult {
                        workspace_id: workspace_for_task,
                        snapshot,
                        projects,
                        preferred_project,
                    }
                })
                .await;
            let _ = view.update(cx, |this, cx| {
                this.complete_workspace_load(generation, result, cx);
                cx.notify();
            });
        });
        task.detach();
    }

    fn complete_workspace_load(
        &mut self,
        generation: u64,
        result: WorkspaceLoadResult,
        cx: &mut Context<Self>,
    ) {
        if self.workspace.generation != generation
            || self.workspace.state.active_workspace_id() != Some(result.workspace_id.as_str())
        {
            return;
        }
        let mut failure = None;
        match result.snapshot {
            Ok(snapshot) => {
                if !self
                    .workspace
                    .state
                    .install_workspace_snapshot(&result.workspace_id, snapshot)
                {
                    return;
                }
            }
            Err(error) => {
                if error.code == "permission_denied" {
                    self.handle_workspace_permission_denied(error, cx);
                    return;
                }
                failure = Some(error);
            }
        }
        match result.projects {
            Ok(projects) => {
                match self.workspace.state.install_projects(
                    &result.workspace_id,
                    projects,
                    result.preferred_project.as_deref(),
                ) {
                    Ok(Some(project_id)) => {
                        let project = self.workspace.state.selected_project().cloned();
                        if let Some(project) = project {
                            self.title = project.name.clone().into();
                            self.subtitle = if project.role.is_none() {
                                "未加入项目".into()
                            } else {
                                "正在加载项目…".into()
                            };
                            if project.role.is_some() {
                                self.load_project_snapshot(
                                    result.workspace_id.clone(),
                                    project_id,
                                    generation,
                                    cx,
                                );
                            } else {
                                self.workspace.state.clear_project_snapshot();
                            }
                        }
                    }
                    Ok(None) => return,
                    Err(error) => {
                        if failure.is_none() {
                            failure = Some(WorkspaceFailure::local(
                                "workspace_state",
                                error.to_string(),
                                false,
                            ));
                        }
                    }
                }
            }
            Err(error) => {
                if error.code == "permission_denied" {
                    self.handle_workspace_permission_denied(error, cx);
                    return;
                }
                if failure.is_none() {
                    failure = Some(error);
                }
            }
        }
        self.workspace.error = failure;
        if self.workspace.state.selected_project().is_none() {
            self.clear_planner_scope(cx);
            self.title = self
                .workspace
                .state
                .active_workspace()
                .map(|workspace| workspace.name.clone())
                .unwrap_or_else(|| "Kshift".to_owned())
                .into();
            self.subtitle = self
                .workspace
                .state
                .active_workspace()
                .map(|workspace| workspace.semantic_label())
                .unwrap_or_else(|| "没有可访问的工作区".to_owned())
                .into();
        }
    }

    fn load_project_snapshot(
        &mut self,
        workspace_id: String,
        project_id: String,
        generation: u64,
        cx: &mut Context<Self>,
    ) {
        let Some(client) = self.workspace_client() else {
            return;
        };
        let workspace_for_task = workspace_id.clone();
        let project_for_task = project_id.clone();
        let task = cx.spawn(async move |view, cx| {
            let result = cx
                .background_spawn(async move {
                    let snapshot = parse_response(
                        client.snapshot_json(&project_for_task),
                        model::parse,
                        "项目快照",
                    );
                    ProjectLoadResult {
                        workspace_id: workspace_for_task,
                        project_id: project_for_task,
                        snapshot,
                    }
                })
                .await;
            let _ = view.update(cx, |this, cx| {
                this.complete_project_load(generation, result, cx);
                cx.notify();
            });
        });
        task.detach();
    }

    fn complete_project_load(
        &mut self,
        generation: u64,
        result: ProjectLoadResult,
        cx: &mut Context<Self>,
    ) {
        if self.workspace.generation != generation
            || self.workspace.state.active_workspace_id() != Some(result.workspace_id.as_str())
            || self.workspace.state.selected_project_id() != Some(result.project_id.as_str())
        {
            return;
        }
        match result.snapshot {
            Ok(snapshot) => match self
                .workspace
                .state
                .install_project_snapshot(&result.workspace_id, snapshot.clone())
            {
                Ok(true) => self.apply_project_snapshot(snapshot, cx),
                Ok(false) => {}
                Err(error) => {
                    self.workspace.error = Some(WorkspaceFailure::local(
                        "workspace_state",
                        error.to_string(),
                        false,
                    ));
                }
            },
            Err(failure) => {
                self.workspace.state.clear_project_snapshot();
                self.workspace.error = Some(failure);
                self.subtitle = "项目不可访问".into();
            }
        }
    }

    fn apply_project_snapshot(&mut self, snapshot: Snapshot, cx: &mut Context<Self>) {
        let workspace_id = self
            .workspace
            .state
            .active_workspace_id()
            .unwrap_or_default()
            .to_owned();
        let project_id = snapshot.project.id.clone();
        self.clock.time_zone.clone_from(&snapshot.project.time_zone);
        self.today = self.clock.today();
        self.schedule_selected_date = self.today;
        let mut planner = Planner::new(self.today);
        planner.mode = self.preferences.as_ref().map_or_else(
            || self.fixed_view.unwrap_or_default(),
            |preferences| {
                preferences.initial_mode_for_workspace(&workspace_id, &project_id, self.fixed_view)
            },
        );
        self.planner = planner;
        self.search.update(cx, |input, cx| input.clear(cx));
        self.table_row_focus.clear();
        self.table_viewport = Default::default();
        self.show_filters = false;
        self.editor = None;
        self.notice = None;
        self.workspace.error = None;
        self.project_id = project_id.clone();
        if let Some(server) = &mut self.server {
            server.project_id = project_id;
        }
        self.install_snapshot(snapshot);
    }

    pub(super) fn open_management(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if self.server.is_none() {
            self.workspace.notice = Some("fixture 模式不提供工作区管理操作。".to_owned());
            cx.notify();
            return;
        }
        let Some(workspace) = self.workspace.state.active_workspace().cloned() else {
            return;
        };
        self.workspace.menu_open = false;
        let name_value = workspace.name.clone();
        let color_value =
            kshift_windows::workspace::normalize_workspace_color_hex(&workspace.color_hex)
                .unwrap_or_else(|_| "#0A84FF".to_owned());
        let name_input = cx.new(|cx| {
            SearchInput::workspace_field(
                "workspace-name-field",
                "工作区名称",
                "工作区名称",
                INPUT_WIDTH,
                cx,
            )
        });
        name_input.update(cx, |input, cx| input.set_value(name_value, cx));
        let color_input = cx.new(|cx| {
            SearchInput::workspace_field(
                "workspace-color-field",
                "#RRGGBB",
                "工作区颜色",
                INPUT_WIDTH,
                cx,
            )
        });
        color_input.update(cx, |input, cx| input.set_value(color_value, cx));
        let member_search = cx.new(|cx| {
            SearchInput::workspace_field(
                "workspace-member-search",
                "搜索已有用户（姓名或 ID）",
                "搜索已有用户候选",
                INPUT_WIDTH,
                cx,
            )
        });
        let expected_version = self
            .workspace
            .state
            .workspace_snapshot()
            .map(|snapshot| snapshot.workspace.version)
            .unwrap_or(workspace.version);
        self.workspace.management = Some(ManagementState {
            workspace_id: workspace.id.clone(),
            expected_version,
            name_input: name_input.clone(),
            color_input,
            member_search: member_search.clone(),
            candidate_roles: BTreeMap::new(),
            candidates: Vec::new(),
            candidates_loading: false,
            candidates_error: None,
            last_query: String::new(),
            search_initialized: false,
            search_generation: 0,
            pending_removal: None,
            busy: None,
            status: None,
            refresh_generation: 0,
        });
        cx.observe(&member_search, |this, search, cx| {
            let query = search.read(cx).committed().to_owned();
            this.schedule_member_search(query, false, cx);
        })
        .detach();
        if self.workspace.state.actor_role().can_edit_general_for_ui() {
            name_input.read(cx).focus_handle(cx).focus(window);
        } else {
            self.focus_handle.focus(window);
        }
        self.schedule_member_search(String::new(), true, cx);
        cx.notify();
    }

    pub(super) fn close_management(&mut self, cx: &mut Context<Self>) {
        self.workspace.management = None;
        cx.notify();
    }

    pub(super) fn open_create_workspace(&mut self, window: &mut Window, cx: &mut Context<Self>) {
        if self.server.is_none() {
            self.workspace.notice = Some("fixture 模式不提供新建工作区操作。".to_owned());
            cx.notify();
            return;
        }
        self.workspace.menu_open = false;
        self.workspace.management = None;
        let name_input = cx.new(|cx| {
            SearchInput::workspace_field(
                "workspace-create-name-field",
                "工作区名称",
                "新工作区名称",
                CREATE_INPUT_WIDTH,
                cx,
            )
        });
        let color_input = cx.new(|cx| {
            SearchInput::workspace_field(
                "workspace-create-color-field",
                "#RRGGBB",
                "新工作区颜色",
                CREATE_INPUT_WIDTH,
                cx,
            )
        });
        color_input.update(cx, |input, cx| input.set_value("#0A84FF", cx));
        name_input.read(cx).focus_handle(cx).focus(window);
        self.workspace.create = Some(CreateWorkspaceState {
            name_input,
            color_input,
            busy: false,
            validation_error: None,
            error: None,
            committed_workspace_id: None,
        });
        cx.notify();
    }

    pub(super) fn close_create_workspace(&mut self, cx: &mut Context<Self>) {
        self.workspace.create = None;
        cx.notify();
    }

    pub(super) fn schedule_member_search(
        &mut self,
        query: String,
        force: bool,
        cx: &mut Context<Self>,
    ) {
        let Some(client) = self.workspace_client() else {
            return;
        };
        let Some(management) = self.workspace.management.as_mut() else {
            return;
        };
        if !force && management.search_initialized && management.last_query == query {
            return;
        }
        if self.workspace.state.active_is_personal()
            || !self.workspace.state.actor_role().can_view_members_for_ui()
        {
            management.search_initialized = true;
            management.last_query = query;
            management.candidates.clear();
            management.candidates_loading = false;
            management.candidates_error = None;
            cx.notify();
            return;
        }
        let request = match member_search_command_json(&management.workspace_id, &query, Some(20)) {
            Ok(request) => request,
            Err(error) => {
                management.candidates_error =
                    Some(WorkspaceFailure::local("invalid_argument", error, false));
                return;
            }
        };
        let workspace_id = management.workspace_id.clone();
        management.last_query = query;
        management.search_initialized = true;
        management.candidates_loading = true;
        management.candidates_error = None;
        management.search_generation = management.search_generation.wrapping_add(1);
        let search_generation = management.search_generation;
        let task = cx.spawn(async move |view, cx| {
            let result = cx
                .background_spawn(async move {
                    parse_response(
                        client.search_workspace_member_candidates_json(&request),
                        model::parse_member_candidates,
                        "成员候选",
                    )
                })
                .await;
            let _ = view.update(cx, |this, cx| {
                this.complete_member_search(workspace_id, search_generation, result, cx);
                cx.notify();
            });
        });
        task.detach();
        cx.notify();
    }

    fn complete_member_search(
        &mut self,
        workspace_id: String,
        search_generation: u64,
        result: Result<WorkspaceMemberCandidates, WorkspaceFailure>,
        cx: &mut Context<Self>,
    ) {
        let Some(management) = self.workspace.management.as_mut() else {
            return;
        };
        if management.workspace_id != workspace_id
            || management.search_generation != search_generation
        {
            return;
        }
        management.candidates_loading = false;
        match result {
            Ok(mut response) => {
                sort_member_candidates(&mut response.candidates);
                management.candidates = response.candidates;
                management.candidates_error = None;
            }
            Err(failure) => {
                if failure.code == "permission_denied" {
                    self.handle_workspace_permission_denied(failure, cx);
                } else {
                    management.candidates_error = Some(failure);
                }
            }
        }
    }

    pub(super) fn retry_member_search(&mut self, cx: &mut Context<Self>) {
        let query = self
            .workspace
            .management
            .as_ref()
            .map(|management| management.member_search.read(cx).committed().to_owned())
            .unwrap_or_default();
        self.schedule_member_search(query, true, cx);
    }

    pub(super) fn save_general(&mut self, cx: &mut Context<Self>) {
        let Some(management) = self.workspace.management.as_ref() else {
            return;
        };
        if management.busy.is_some() {
            return;
        }
        let workspace = self.workspace.state.active_workspace().cloned();
        let Some(workspace) = workspace else {
            return;
        };
        let raw_name = management.name_input.read(cx).committed().to_owned();
        let raw_color = management.color_input.read(cx).committed().to_owned();
        let name = match kshift_windows::workspace::normalize_workspace_name(&raw_name) {
            Ok(name) => name,
            Err(error) => {
                self.set_management_error(
                    WorkspaceFailure::local("invalid_argument", error, false),
                    WorkspaceOperation::UpdateWorkspace,
                );
                return;
            }
        };
        let color = match kshift_windows::workspace::normalize_workspace_color_hex(&raw_color) {
            Ok(color) => color,
            Err(error) => {
                self.set_management_error(
                    WorkspaceFailure::local("invalid_argument", error, false),
                    WorkspaceOperation::UpdateWorkspace,
                );
                return;
            }
        };
        let name_change = (name != workspace.name.trim()).then_some(name);
        let color_change =
            (color != workspace.color_hex.trim().to_ascii_uppercase()).then_some(color);
        if name_change.is_none() && color_change.is_none() {
            if let Some(management) = self.workspace.management.as_mut() {
                management.status = Some(ManagementStatus::Info("没有需要保存的更改。".to_owned()));
            }
            cx.notify();
            return;
        }
        self.start_management_write(
            workspace.id,
            WorkspaceOperation::UpdateWorkspace,
            WorkspaceCommand::Update {
                name: name_change,
                color_hex: color_change,
            },
            ManagementBusy::UpdateWorkspace,
            cx,
        );
    }

    pub(super) fn submit_member_upsert(
        &mut self,
        user_id: String,
        role: WorkspaceRole,
        cx: &mut Context<Self>,
    ) {
        let Some(management) = self.workspace.management.as_ref() else {
            return;
        };
        if management.busy.is_some() {
            return;
        }
        let workspace_id = management.workspace_id.clone();
        let is_existing = self
            .workspace
            .state
            .workspace_snapshot()
            .is_some_and(|snapshot| {
                snapshot
                    .directory_members()
                    .iter()
                    .any(|member| member.user_id == user_id)
            });
        let (operation, busy) = if is_existing {
            (
                WorkspaceOperation::ChangeMemberRole,
                ManagementBusy::ChangeMemberRole(user_id.clone(), role),
            )
        } else {
            (
                WorkspaceOperation::AddMember,
                ManagementBusy::AddMember(user_id.clone()),
            )
        };
        self.start_management_write(
            workspace_id,
            operation,
            WorkspaceCommand::UpsertMember { user_id, role },
            busy,
            cx,
        );
    }

    pub(super) fn submit_member_remove(&mut self, user_id: String, cx: &mut Context<Self>) {
        let Some(management) = self.workspace.management.as_ref() else {
            return;
        };
        if management.busy.is_some() {
            return;
        }
        let workspace_id = management.workspace_id.clone();
        self.start_management_write(
            workspace_id,
            WorkspaceOperation::RemoveMember,
            WorkspaceCommand::RemoveMember {
                user_id: user_id.clone(),
            },
            ManagementBusy::RemoveMember(user_id),
            cx,
        );
    }

    fn set_management_error(&mut self, failure: WorkspaceFailure, operation: WorkspaceOperation) {
        if let Some(management) = self.workspace.management.as_mut() {
            management.busy = None;
            management.status = Some(ManagementStatus::Error { failure, operation });
        }
    }

    fn start_management_write(
        &mut self,
        workspace_id: String,
        operation: WorkspaceOperation,
        command: WorkspaceCommand,
        busy: ManagementBusy,
        cx: &mut Context<Self>,
    ) {
        let Some(client) = self.workspace_client() else {
            return;
        };
        let Some(management) = self.workspace.management.as_mut() else {
            return;
        };
        let ids = CommandIds::next(&self.client_id);
        let request = match build_workspace_command_json(
            &ids,
            &workspace_id,
            Some(management.expected_version),
            command,
        ) {
            Ok(request) => request,
            Err(error) => {
                management.status = Some(ManagementStatus::Error {
                    failure: WorkspaceFailure::local("invalid_argument", error, false),
                    operation,
                });
                cx.notify();
                return;
            }
        };
        management.busy = Some(busy);
        management.status = None;
        let workspace_for_task = workspace_id.clone();
        let task = cx.spawn(async move |view, cx| {
            let worker = cx
                .background_spawn(async move {
                    let outcome =
                        match command_failure(client.execute_workspace_command_json(&request)) {
                            Ok(result) => {
                                let snapshot = parse_response(
                                    client.workspace_snapshot_json(&workspace_for_task),
                                    model::parse_workspace_snapshot,
                                    "工作区快照",
                                );
                                let list = parse_response(
                                    client.list_workspaces_json(),
                                    model::parse_workspace_list,
                                    "工作区列表",
                                );
                                Ok(ManagementWriteCommitted {
                                    result,
                                    snapshot,
                                    list,
                                })
                            }
                            Err(failure) => Err(failure),
                        };
                    ManagementWriteWorker {
                        workspace_id: workspace_for_task,
                        operation,
                        outcome,
                    }
                })
                .await;
            let _ = view.update(cx, |this, cx| {
                this.complete_management_write(worker, cx);
                cx.notify();
            });
        });
        task.detach();
        cx.notify();
    }

    fn complete_management_write(&mut self, worker: ManagementWriteWorker, cx: &mut Context<Self>) {
        let Some(management) = self.workspace.management.as_mut() else {
            return;
        };
        if management.workspace_id != worker.workspace_id {
            return;
        }
        match worker.outcome {
            Err(failure) => {
                management.busy = None;
                if failure.code == "permission_denied" {
                    self.handle_workspace_permission_denied(failure, cx);
                    return;
                }
                let conflict = failure.is_conflict();
                if conflict {
                    if let Some(version) = failure.current_workspace_version {
                        management.expected_version = version;
                    }
                }
                management.status = Some(ManagementStatus::Error {
                    failure,
                    operation: worker.operation,
                });
                if conflict {
                    self.refresh_management_snapshot(true, cx);
                }
            }
            Ok(ManagementWriteCommitted {
                result,
                snapshot: snapshot_result,
                list: list_result,
            }) => {
                if result.workspace.id != worker.workspace_id
                    || result.workspace_version != result.workspace.version
                {
                    management.busy = None;
                    management.expected_version = result.workspace_version;
                    management.status = Some(ManagementStatus::Error {
                        failure: WorkspaceFailure::local(
                            "protocol_error",
                            "服务器返回的工作区命令结果不匹配，请刷新后核对。",
                            true,
                        ),
                        operation: worker.operation,
                    });
                    self.refresh_management_snapshot(true, cx);
                    return;
                }
                self.workspace
                    .state
                    .apply_workspace_metadata(&result.workspace);
                let snapshot_ok = match snapshot_result {
                    Ok(snapshot) => {
                        let installed = self
                            .workspace
                            .state
                            .install_workspace_snapshot(&worker.workspace_id, snapshot.clone());
                        if installed {
                            if let Some(management) = self.workspace.management.as_mut() {
                                management.expected_version = snapshot.workspace.version;
                            }
                        }
                        installed
                    }
                    Err(_) => false,
                };
                let list_ok = match list_result {
                    Ok(list) => {
                        let reconcile = self.workspace.state.reconcile_workspaces(list);
                        if reconcile.reload_required || reconcile.switched {
                            self.workspace.management = None;
                            self.clear_planner_scope(cx);
                            if let Some(workspace_id) = reconcile.workspace_id {
                                let generation = self.workspace.generation;
                                let preferred =
                                    self.workspace.selected_project_preference(&workspace_id);
                                self.load_workspace_context(
                                    workspace_id,
                                    preferred,
                                    generation,
                                    cx,
                                );
                            }
                            return;
                        }
                        true
                    }
                    Err(_) => false,
                };
                let updated_fields = if snapshot_ok
                    && list_ok
                    && worker.operation == WorkspaceOperation::UpdateWorkspace
                {
                    self.workspace.state.workspace_snapshot().map(|snapshot| {
                        (
                            snapshot.workspace.name.clone(),
                            snapshot.workspace.color_hex.clone(),
                        )
                    })
                } else {
                    None
                };
                let Some(management) = self.workspace.management.as_mut() else {
                    return;
                };
                management.busy = None;
                if !snapshot_ok || !list_ok {
                    management.expected_version = result.workspace_version;
                    management.status = Some(ManagementStatus::Error {
                        failure: WorkspaceFailure::local(
                            "refresh_failed",
                            "操作已提交，但刷新工作区失败。请重试刷新。",
                            true,
                        ),
                        operation: worker.operation,
                    });
                    return;
                }
                match worker.operation {
                    WorkspaceOperation::UpdateWorkspace => {
                        if let Some((name, color)) = updated_fields {
                            management
                                .name_input
                                .update(cx, |input, cx| input.set_value(name, cx));
                            management
                                .color_input
                                .update(cx, |input, cx| input.set_value(color, cx));
                        }
                        management.status =
                            Some(ManagementStatus::Success("工作区已更新。".to_owned()));
                    }
                    WorkspaceOperation::AddMember => {
                        management.candidate_roles.clear();
                        management.status =
                            Some(ManagementStatus::Success("成员已添加。".to_owned()));
                    }
                    WorkspaceOperation::ChangeMemberRole => {
                        management.candidate_roles.clear();
                        management.status =
                            Some(ManagementStatus::Success("成员角色已更新。".to_owned()));
                    }
                    WorkspaceOperation::RemoveMember => {
                        management.pending_removal = None;
                        management.candidate_roles.clear();
                        management.status =
                            Some(ManagementStatus::Success("成员已移除。".to_owned()));
                    }
                    _ => {
                        management.status =
                            Some(ManagementStatus::Success("操作已提交。".to_owned()));
                    }
                }
                if matches!(
                    worker.operation,
                    WorkspaceOperation::AddMember
                        | WorkspaceOperation::ChangeMemberRole
                        | WorkspaceOperation::RemoveMember
                ) {
                    self.schedule_member_search(String::new(), true, cx);
                }
            }
        }
    }

    pub(super) fn refresh_management_snapshot(
        &mut self,
        preserve_drafts: bool,
        cx: &mut Context<Self>,
    ) {
        let Some(client) = self.workspace_client() else {
            return;
        };
        let Some(management) = self.workspace.management.as_mut() else {
            return;
        };
        if management.busy.is_some() {
            return;
        }
        let workspace_id = management.workspace_id.clone();
        management.busy = Some(ManagementBusy::Refresh);
        management.refresh_generation = management.refresh_generation.wrapping_add(1);
        let refresh_generation = management.refresh_generation;
        let workspace_for_task = workspace_id.clone();
        let task = cx.spawn(async move |view, cx| {
            let worker = cx
                .background_spawn(async move {
                    let snapshot = parse_response(
                        client.workspace_snapshot_json(&workspace_for_task),
                        model::parse_workspace_snapshot,
                        "工作区快照",
                    );
                    let list = parse_response(
                        client.list_workspaces_json(),
                        model::parse_workspace_list,
                        "工作区列表",
                    );
                    ManagementRefreshWorker {
                        workspace_id: workspace_for_task,
                        snapshot,
                        list,
                    }
                })
                .await;
            let _ = view.update(cx, |this, cx| {
                this.complete_management_refresh(
                    workspace_id,
                    refresh_generation,
                    preserve_drafts,
                    worker,
                    cx,
                );
                cx.notify();
            });
        });
        task.detach();
        cx.notify();
    }

    fn complete_management_refresh(
        &mut self,
        workspace_id: String,
        refresh_generation: u64,
        preserve_drafts: bool,
        worker: ManagementRefreshWorker,
        cx: &mut Context<Self>,
    ) {
        let Some(management) = self.workspace.management.as_mut() else {
            return;
        };
        if management.workspace_id != workspace_id
            || management.refresh_generation != refresh_generation
            || worker.workspace_id != workspace_id
        {
            return;
        }
        management.busy = None;
        let snapshot = match worker.snapshot {
            Ok(snapshot) => snapshot,
            Err(failure) => {
                if failure.code == "permission_denied" {
                    self.handle_workspace_permission_denied(failure, cx);
                } else {
                    management.status = Some(ManagementStatus::Error {
                        failure,
                        operation: WorkspaceOperation::LoadWorkspace,
                    });
                }
                return;
            }
        };
        if !self
            .workspace
            .state
            .install_workspace_snapshot(&workspace_id, snapshot.clone())
        {
            return;
        }
        if let Ok(list) = worker.list {
            let reconcile = self.workspace.state.reconcile_workspaces(list);
            if reconcile.reload_required || reconcile.switched {
                self.workspace.management = None;
                self.clear_planner_scope(cx);
                if let Some(next_workspace) = reconcile.workspace_id {
                    let generation = self.workspace.generation;
                    let preferred = self.workspace.selected_project_preference(&next_workspace);
                    self.load_workspace_context(next_workspace, preferred, generation, cx);
                }
                return;
            }
        }
        let Some(management) = self.workspace.management.as_mut() else {
            return;
        };
        management.expected_version = snapshot.workspace.version;
        if !preserve_drafts {
            let name = snapshot.workspace.name.clone();
            let color = snapshot.workspace.color_hex.clone();
            management
                .name_input
                .update(cx, |input, cx| input.set_value(name, cx));
            management
                .color_input
                .update(cx, |input, cx| input.set_value(color, cx));
            management.status = Some(ManagementStatus::Info("已刷新最新工作区信息。".to_owned()));
        } else if management.status.is_none() {
            management.status = Some(ManagementStatus::Info("已刷新工作区版本。".to_owned()));
        }
        self.schedule_member_search(String::new(), true, cx);
    }

    pub(super) fn submit_create_workspace(&mut self, cx: &mut Context<Self>) {
        let Some(management_client) = self.workspace_client() else {
            return;
        };
        let Some(create) = self.workspace.create.as_ref() else {
            return;
        };
        if create.busy {
            return;
        }
        if create.committed_workspace_id.is_some() {
            self.retry_create_workspace(cx);
            return;
        }
        let raw_name = create.name_input.read(cx).committed().to_owned();
        let raw_color = create.color_input.read(cx).committed().to_owned();
        let name = match kshift_windows::workspace::normalize_workspace_name(&raw_name) {
            Ok(name) => name,
            Err(error) => {
                if let Some(create) = self.workspace.create.as_mut() {
                    create.validation_error = Some(error);
                }
                cx.notify();
                return;
            }
        };
        let color = match kshift_windows::workspace::normalize_workspace_color_hex(&raw_color) {
            Ok(color) => color,
            Err(error) => {
                if let Some(create) = self.workspace.create.as_mut() {
                    create.validation_error = Some(error);
                }
                cx.notify();
                return;
            }
        };
        let workspace_id = new_workspace_id();
        let ids = CommandIds::next(&self.client_id);
        let request = match build_workspace_command_json(
            &ids,
            &workspace_id,
            None,
            WorkspaceCommand::Create {
                name,
                color_hex: color,
            },
        ) {
            Ok(request) => request,
            Err(error) => {
                if let Some(create) = self.workspace.create.as_mut() {
                    create.validation_error = Some(error);
                }
                cx.notify();
                return;
            }
        };
        if let Some(create) = self.workspace.create.as_mut() {
            create.busy = true;
            create.validation_error = None;
            create.error = None;
        }
        let workspace_for_task = workspace_id.clone();
        let task = cx.spawn(async move |view, cx| {
            let worker = cx
                .background_spawn(async move {
                    match command_failure(
                        management_client.execute_workspace_command_json(&request),
                    ) {
                        Ok(result) => {
                            let list = parse_response(
                                management_client.list_workspaces_json(),
                                model::parse_workspace_list,
                                "工作区列表",
                            );
                            CreateWorkspaceWorker {
                                workspace_id: workspace_for_task,
                                outcome: Ok(result),
                                list,
                            }
                        }
                        Err(failure) => CreateWorkspaceWorker {
                            workspace_id: workspace_for_task,
                            outcome: Err(failure),
                            list: Err(WorkspaceFailure::local(
                                "not_run",
                                "创建命令未成功，未刷新工作区列表。",
                                false,
                            )),
                        },
                    }
                })
                .await;
            let _ = view.update(cx, |this, cx| {
                this.complete_create_workspace(worker, cx);
                cx.notify();
            });
        });
        task.detach();
        cx.notify();
    }

    fn complete_create_workspace(&mut self, worker: CreateWorkspaceWorker, cx: &mut Context<Self>) {
        let Some(create) = self.workspace.create.as_mut() else {
            return;
        };
        create.busy = false;
        let result = match worker.outcome {
            Ok(result) => result,
            Err(failure) => {
                create.error = Some(failure);
                return;
            }
        };
        if result.workspace.id != worker.workspace_id
            || result.workspace_version != result.workspace.version
        {
            create.committed_workspace_id = Some(worker.workspace_id);
            create.error = Some(WorkspaceFailure::local(
                "protocol_error",
                "创建工作区结果不匹配，请刷新工作区列表后核对。",
                true,
            ));
            return;
        }
        let list = match worker.list {
            Ok(list) => list,
            Err(failure) => {
                create.committed_workspace_id = Some(worker.workspace_id);
                create.error = Some(WorkspaceFailure::local(
                    "refresh_failed",
                    format!(
                        "工作区已创建，但刷新列表失败：{}。请重试刷新。",
                        failure.readable(WorkspaceOperation::CreateWorkspace)
                    ),
                    true,
                ));
                return;
            }
        };
        let reconcile = self.workspace.state.reconcile_workspaces(list);
        if reconcile.workspace_id.is_none()
            || !self
                .workspace
                .state
                .workspaces()
                .iter()
                .any(|workspace| workspace.id == worker.workspace_id)
        {
            if let Some(create) = self.workspace.create.as_mut() {
                create.committed_workspace_id = Some(worker.workspace_id);
                create.error = Some(WorkspaceFailure::local(
                    "refresh_failed",
                    "工作区已创建，但列表尚未包含它。请重试刷新。",
                    true,
                ));
            }
            return;
        }
        self.workspace.create = None;
        self.select_workspace(worker.workspace_id, None, cx);
        self.workspace.notice = Some("团队工作区已创建并切换。".to_owned());
    }

    pub(super) fn retry_create_workspace(&mut self, cx: &mut Context<Self>) {
        let Some(client) = self.workspace_client() else {
            return;
        };
        let Some(created_workspace_id) = self
            .workspace
            .create
            .as_ref()
            .and_then(|create| create.committed_workspace_id.clone())
        else {
            return;
        };
        if let Some(create) = self.workspace.create.as_mut() {
            create.busy = true;
            create.error = None;
        }
        let task = cx.spawn(async move |view, cx| {
            let list = cx
                .background_spawn(async move {
                    parse_response(
                        client.list_workspaces_json(),
                        model::parse_workspace_list,
                        "工作区列表",
                    )
                })
                .await;
            let _ = view.update(cx, |this, cx| {
                this.complete_create_retry(created_workspace_id, list, cx);
                cx.notify();
            });
        });
        task.detach();
        cx.notify();
    }

    fn complete_create_retry(
        &mut self,
        workspace_id: String,
        list: Result<WorkspaceList, WorkspaceFailure>,
        cx: &mut Context<Self>,
    ) {
        let Some(create) = self.workspace.create.as_mut() else {
            return;
        };
        create.busy = false;
        let list = match list {
            Ok(list) => list,
            Err(failure) => {
                create.error = Some(failure);
                return;
            }
        };
        let reconcile = self.workspace.state.reconcile_workspaces(list);
        if reconcile.workspace_id.is_none()
            || !self
                .workspace
                .state
                .workspaces()
                .iter()
                .any(|workspace| workspace.id == workspace_id)
        {
            if let Some(create) = self.workspace.create.as_mut() {
                create.error = Some(WorkspaceFailure::local(
                    "refresh_failed",
                    "刷新成功，但列表中仍找不到刚创建的工作区。请检查权限后重试。",
                    true,
                ));
            }
            return;
        }
        self.workspace.create = None;
        self.select_workspace(workspace_id, None, cx);
        self.workspace.notice = Some("已刷新并切换到新工作区。".to_owned());
    }
}
