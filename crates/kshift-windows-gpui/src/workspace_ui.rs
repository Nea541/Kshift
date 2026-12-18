//! Workspace Switcher, project navigation, and Workspace management UI.
//!
//! Rendering and local UI state live here. All writes are validated by the
//! server through `kshift-ffi`; role checks in this file only decide which
//! controls and semantic labels are presented.

use std::collections::BTreeMap;

use gpui::prelude::*;
use gpui::{div, px, rgb, Context, Div, Entity, IntoElement, SharedString, Stateful};
#[cfg(any(windows, test))]
use gpui::{App, Focusable, Window};
use kshift_windows::model::{Snapshot, WorkspaceKind, WorkspaceRole, WorkspaceUser};
use kshift_windows::workspace::{
    normalize_workspace_color_hex, normalize_workspace_name, WorkspaceFailure, WorkspaceOperation,
    WorkspaceState,
};
use kshift_windows::workspace_preferences::WorkspacePreferences;

use super::{
    PlannerView, ACCENT, BORDER, EDITOR_PANEL, HEADER, MUTED, PANEL, SUCCESS, TEXT, WARNING,
};
use crate::accessibility::{self, AccessibleRole};
use crate::search_input::SearchInput;

pub(super) const WORKSPACE_SWITCHER_HEIGHT: f32 = 44.0;
pub(super) const WORKSPACE_CONTROL_HEIGHT: f32 = 36.0;
const MANAGEMENT_PANEL_WIDTH: f32 = 600.0;
const CREATE_PANEL_WIDTH: f32 = 440.0;
pub(super) const INPUT_WIDTH: f32 = 486.0;
pub(super) const CREATE_INPUT_WIDTH: f32 = 348.0;
const COLOR_PRESETS: [&str; 8] = [
    "#0A84FF", "#5E5CE6", "#30D158", "#FF9F0A", "#FF453A", "#BF5AF2", "#64D2FF", "#8E8E93",
];

#[derive(Default)]
pub(super) struct WorkspaceUiState {
    pub(super) state: WorkspaceState,
    pub(super) actor_id: Option<String>,
    pub(super) preferences: Option<WorkspacePreferences>,
    pub(super) menu_open: bool,
    pub(super) error: Option<WorkspaceFailure>,
    pub(super) notice: Option<String>,
    pub(super) generation: u64,
    pub(super) management: Option<ManagementState>,
    pub(super) create: Option<CreateWorkspaceState>,
}

impl WorkspaceUiState {
    pub(super) fn fixture(snapshot: &Snapshot) -> Self {
        Self {
            state: WorkspaceState::fixture(snapshot),
            ..Self::default()
        }
    }

    pub(super) fn from_bootstrap(
        state: WorkspaceState,
        actor_id: Option<String>,
        preferences: Option<WorkspacePreferences>,
        error: Option<WorkspaceFailure>,
        notice: Option<String>,
    ) -> Self {
        Self {
            state,
            actor_id,
            preferences,
            error,
            notice,
            ..Self::default()
        }
    }

    pub(super) fn selected_project_preference(&self, workspace_id: &str) -> Option<String> {
        let actor = self.actor_id.as_deref()?;
        let preferences = self.preferences.as_ref()?;
        preferences
            .load(actor)
            .selected_projects
            .get(workspace_id)
            .cloned()
    }

    #[cfg(any(windows, test))]
    pub(super) fn has_focused_input(&self, window: &Window, cx: &App) -> bool {
        let management = self.management.as_ref().is_some_and(|management| {
            management
                .name_input
                .read(cx)
                .focus_handle(cx)
                .is_focused(window)
                || management
                    .color_input
                    .read(cx)
                    .focus_handle(cx)
                    .is_focused(window)
                || management
                    .member_search
                    .read(cx)
                    .focus_handle(cx)
                    .is_focused(window)
        });
        let create = self.create.as_ref().is_some_and(|create| {
            create
                .name_input
                .read(cx)
                .focus_handle(cx)
                .is_focused(window)
                || create
                    .color_input
                    .read(cx)
                    .focus_handle(cx)
                    .is_focused(window)
        });
        management || create
    }
}

pub(super) struct ManagementState {
    pub(super) workspace_id: String,
    pub(super) expected_version: u64,
    pub(super) name_input: Entity<SearchInput>,
    pub(super) color_input: Entity<SearchInput>,
    pub(super) member_search: Entity<SearchInput>,
    pub(super) candidate_roles: BTreeMap<String, WorkspaceRole>,
    pub(super) candidates: Vec<WorkspaceUser>,
    pub(super) candidates_loading: bool,
    pub(super) candidates_error: Option<WorkspaceFailure>,
    pub(super) last_query: String,
    pub(super) search_initialized: bool,
    pub(super) search_generation: u64,
    pub(super) pending_removal: Option<PendingRemoval>,
    pub(super) busy: Option<ManagementBusy>,
    pub(super) status: Option<ManagementStatus>,
    pub(super) refresh_generation: u64,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub(super) enum ManagementBusy {
    UpdateWorkspace,
    AddMember(String),
    ChangeMemberRole(String, WorkspaceRole),
    RemoveMember(String),
    Refresh,
}

impl ManagementBusy {
    pub(super) fn label(&self) -> &'static str {
        match self {
            Self::UpdateWorkspace => "正在保存工作区…",
            Self::AddMember(_) | Self::ChangeMemberRole(_, _) => "正在更新成员…",
            Self::RemoveMember(_) => "正在移除成员…",
            Self::Refresh => "正在刷新工作区…",
        }
    }
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub(super) enum ManagementStatus {
    Info(String),
    Success(String),
    Error {
        failure: WorkspaceFailure,
        operation: WorkspaceOperation,
    },
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub(super) struct PendingRemoval {
    pub(super) user_id: String,
    pub(super) display_name: String,
}

pub(super) struct CreateWorkspaceState {
    pub(super) name_input: Entity<SearchInput>,
    pub(super) color_input: Entity<SearchInput>,
    pub(super) busy: bool,
    pub(super) validation_error: Option<String>,
    pub(super) error: Option<WorkspaceFailure>,
    pub(super) committed_workspace_id: Option<String>,
}

fn ax_surface(
    id: impl Into<SharedString>,
    role: AccessibleRole,
    label: impl Into<SharedString>,
    value: impl Into<SharedString>,
) -> Stateful<Div> {
    let id = id.into();
    let label = label.into();
    let value = value.into();
    accessibility::declare(id.to_string(), role, label.to_string(), value.to_string());
    let debug = id.clone();
    div().id(id).debug_selector(move || debug.to_string())
}

fn ax_button(
    id: impl Into<SharedString>,
    label: impl Into<SharedString>,
    value: impl Into<SharedString>,
    active: bool,
) -> Stateful<Div> {
    ax_surface(id, AccessibleRole::Button, label, value)
        .focusable()
        .tab_stop(true)
        .cursor_pointer()
        .flex()
        .items_center()
        .justify_center()
        .gap_2()
        .min_h(px(WORKSPACE_CONTROL_HEIGHT))
        .px_2()
        .py_1()
        .rounded_md()
        .border_1()
        .border_color(rgb(if active { ACCENT } else { BORDER }))
        .bg(rgb(if active { 0x153864 } else { PANEL }))
        .text_sm()
        .text_color(rgb(TEXT))
        .hover(|style| style.bg(rgb(HEADER)))
        .focus(|style| style.border_color(rgb(WARNING)))
}

fn ax_disabled(
    id: impl Into<SharedString>,
    label: impl Into<SharedString>,
    value: impl Into<SharedString>,
) -> Stateful<Div> {
    ax_surface(id, AccessibleRole::Button, label, value)
        .flex()
        .items_center()
        .justify_center()
        .min_h(px(WORKSPACE_CONTROL_HEIGHT))
        .px_2()
        .py_1()
        .rounded_md()
        .border_1()
        .border_color(rgb(BORDER))
        .bg(rgb(PANEL))
        .text_sm()
        .text_color(rgb(MUTED))
}

fn ax_status(
    id: impl Into<SharedString>,
    role: AccessibleRole,
    label: impl Into<SharedString>,
    message: impl Into<SharedString>,
    color: u32,
) -> Stateful<Div> {
    let message = message.into();
    ax_surface(id, role, label, message.clone())
        .flex()
        .items_center()
        .gap_2()
        .min_w_0()
        .whitespace_normal()
        .p_2()
        .rounded_md()
        .border_1()
        .border_color(rgb(color))
        .bg(rgb(PANEL))
        .text_sm()
        .text_color(rgb(TEXT))
        .child(message)
}

fn color_dot(color: u32) -> Div {
    div()
        .size(px(12.0))
        .flex_none()
        .rounded_full()
        .border_1()
        .border_color(rgb(BORDER))
        .bg(rgb(color))
}

fn parse_hex_color(value: &str) -> Option<u32> {
    let value = value.trim().strip_prefix('#')?;
    if value.len() != 6 || !value.bytes().all(|byte| byte.is_ascii_hexdigit()) {
        return None;
    }
    u32::from_str_radix(value, 16).ok()
}

fn role_key(role: WorkspaceRole) -> &'static str {
    role.wire_name().unwrap_or("unknown")
}

fn short_id(id: &str) -> String {
    if id.len() <= 8 {
        id.to_owned()
    } else {
        id[..8].to_owned()
    }
}

impl PlannerView {
    pub(super) fn render_workspace_navigation(&self, cx: &mut Context<Self>) -> Div {
        let active = self.workspace.state.active_workspace();
        let workspace_name = active
            .map(|workspace| workspace.name.clone())
            .unwrap_or_else(|| "无可用工作区".to_owned());
        let workspace_semantic = active
            .map(|workspace| workspace.semantic_label())
            .unwrap_or_else(|| "未知类型 · 未知角色 · 只读".to_owned());
        let workspace_color = active
            .and_then(|workspace| workspace.color_rgb())
            .unwrap_or(MUTED);
        let menu_state = if self.workspace.menu_open {
            "菜单已展开"
        } else {
            "菜单已收起"
        };
        let switcher_value =
            format!("当前工作区：{workspace_name}，{workspace_semantic}，已激活，{menu_state}");
        let switcher = ax_button("workspace-switcher", "工作区切换器", switcher_value, false)
            .min_h(px(WORKSPACE_SWITCHER_HEIGHT))
            .h(px(WORKSPACE_SWITCHER_HEIGHT))
            .on_click(cx.listener(|this, _, _, cx| {
                this.workspace.menu_open = !this.workspace.menu_open;
                cx.notify();
            }))
            .child(color_dot(workspace_color))
            .child(
                div()
                    .flex()
                    .flex_col()
                    .items_start()
                    .min_w_0()
                    .gap_1()
                    .child(
                        div()
                            .text_sm()
                            .text_color(rgb(TEXT))
                            .child(SharedString::from(workspace_name)),
                    )
                    .child(
                        div()
                            .text_sm()
                            .text_color(rgb(MUTED))
                            .child(SharedString::from(workspace_semantic)),
                    ),
            )
            .child(
                div()
                    .text_color(rgb(MUTED))
                    .child(if self.workspace.menu_open {
                        "▴"
                    } else {
                        "▾"
                    }),
            );

        let refresh = if self.server.is_some() {
            ax_button(
                "workspace-refresh",
                "刷新工作区",
                "重新读取工作区列表与当前项目",
                false,
            )
            .on_click(cx.listener(|this, _, _, cx| this.refresh_workspaces(cx)))
            .child("刷新")
        } else {
            ax_disabled("workspace-refresh", "刷新工作区", "fixture 模式无需刷新").child("刷新")
        };

        let mut nav = div()
            .relative()
            .flex()
            .flex_col()
            .gap_2()
            .child(
                div()
                    .flex()
                    .items_center()
                    .flex_wrap()
                    .gap_2()
                    .child(switcher)
                    .child(refresh),
            )
            .child(self.render_project_navigation(cx));

        if let Some(notice) = &self.workspace.notice {
            nav = nav.child(ax_status(
                "workspace-notice",
                AccessibleRole::Status,
                "工作区通知",
                notice.clone(),
                SUCCESS,
            ));
        }
        if let Some(error) = &self.workspace.error {
            let message = error.readable(WorkspaceOperation::LoadWorkspace);
            let mut banner = ax_surface(
                "workspace-error-banner",
                AccessibleRole::Alert,
                "工作区错误",
                message.clone(),
            )
            .flex()
            .items_center()
            .flex_wrap()
            .gap_2()
            .p_3()
            .rounded_md()
            .border_1()
            .border_color(rgb(WARNING))
            .bg(rgb(PANEL))
            .text_sm()
            .text_color(rgb(TEXT))
            .child(div().min_w_0().whitespace_normal().child(message))
            .child(
                ax_button(
                    "workspace-error-retry",
                    "重试",
                    "重新加载工作区列表与当前项目",
                    false,
                )
                .on_click(cx.listener(|this, _, _, cx| this.retry_workspace(cx)))
                .child("重试"),
            );
            let has_personal = self
                .workspace
                .state
                .workspaces()
                .iter()
                .any(|workspace| workspace.kind == WorkspaceKind::Personal);
            if has_personal && !self.workspace.state.active_is_personal() {
                banner =
                    banner.child(
                        ax_button(
                            "workspace-error-personal",
                            "返回个人空间",
                            "切回仍可访问的个人工作区",
                            false,
                        )
                        .on_click(cx.listener(|this, _, window, cx| {
                            this.return_to_personal(Some(window), cx)
                        }))
                        .child("返回个人空间"),
                    );
            }
            nav = nav.child(banner);
        }
        if self.workspace.menu_open {
            nav = nav.child(self.render_workspace_menu(cx));
        }
        nav
    }

    fn render_project_navigation(&self, cx: &mut Context<Self>) -> Stateful<Div> {
        let projects = self.workspace.state.projects();
        let role = self.workspace.state.actor_role();
        let summary = if projects.is_empty() {
            "当前工作区没有项目".to_owned()
        } else {
            projects
                .iter()
                .map(|project| format!("{}，{}", project.name, project.role_label()))
                .collect::<Vec<_>>()
                .join("；")
        };
        let mut row = ax_surface(
            "project-navigation",
            AccessibleRole::Navigation,
            "当前工作区项目",
            summary,
        )
        .flex()
        .items_center()
        .flex_wrap()
        .gap_2()
        .min_h(px(WORKSPACE_CONTROL_HEIGHT))
        .child(div().text_sm().text_color(rgb(MUTED)).child("项目"));

        if self.workspace.state.is_loading_workspace() && projects.is_empty() {
            row = row.child(ax_status(
                "project-navigation-loading",
                AccessibleRole::Status,
                "正在加载工作区项目",
                "正在加载当前工作区的项目…",
                ACCENT,
            ));
        } else if projects.is_empty() {
            let message = if role.can_manage_for_ui() {
                "此工作区还没有项目。"
            } else {
                "当前工作区没有你可访问的项目。"
            };
            row = row.child(ax_status(
                "project-navigation-empty",
                AccessibleRole::Status,
                "工作区没有项目",
                message,
                MUTED,
            ));
        } else {
            for project in projects {
                let active =
                    self.workspace.state.selected_project_id() == Some(project.id.as_str());
                let marker = if active { "✓ " } else { "" };
                let metadata_only = if project.role.is_none() {
                    "，仅元数据"
                } else {
                    ""
                };
                let value = format!(
                    "{}{}，{}{}，{}",
                    marker,
                    project.name,
                    project.role_label(),
                    metadata_only,
                    if active { "已选择" } else { "未选择" }
                );
                let project_id = project.id.clone();
                let button = ax_button(
                    format!("project-option-{}", project.id),
                    "切换项目",
                    value,
                    active,
                )
                .on_click(cx.listener(move |this, _, window, cx| {
                    this.select_project(project_id.clone(), Some(window), cx)
                }))
                .child(if active { "✓" } else { "·" })
                .child(
                    div()
                        .flex()
                        .flex_col()
                        .items_start()
                        .gap_1()
                        .child(
                            div()
                                .text_sm()
                                .child(SharedString::from(project.name.clone())),
                        )
                        .child(div().text_sm().text_color(rgb(MUTED)).child(format!(
                            "{}{}",
                            project.role_label(),
                            if project.role.is_none() {
                                " · 未加入项目"
                            } else {
                                ""
                            }
                        ))),
                );
                row = row.child(button);
            }
            if self.workspace.state.is_loading_project() {
                row = row.child(ax_status(
                    "project-navigation-loading",
                    AccessibleRole::Status,
                    "正在加载项目",
                    "正在加载所选项的项目内容…",
                    ACCENT,
                ));
            }
        }
        row
    }

    fn render_workspace_menu(&self, cx: &mut Context<Self>) -> Stateful<Div> {
        let workspace_count = self.workspace.state.workspaces().len();
        let mut list = ax_surface(
            "workspace-switcher-list",
            AccessibleRole::List,
            "工作区列表",
            format!("{workspace_count} 个工作区，个人工作区置顶"),
        )
        .flex()
        .flex_col()
        .gap_1()
        .max_h(px(320.0))
        .overflow_y_scroll();

        for workspace in self.workspace.state.workspaces() {
            let active = self.workspace.state.active_workspace_id() == Some(workspace.id.as_str());
            let marker = if active { "✓" } else { " " };
            let value = format!(
                "{}{}，{}，{}",
                marker,
                workspace.name,
                workspace.semantic_label(),
                if active { "已激活" } else { "未激活" }
            );
            let id = workspace.id.clone();
            let color = workspace.color_rgb().unwrap_or(MUTED);
            list = list.child(
                ax_button(
                    format!("workspace-menu-option-{}", workspace.id),
                    "切换工作区",
                    value,
                    active,
                )
                .w_full()
                .on_click(cx.listener(move |this, _, window, cx| {
                    this.select_workspace(id.clone(), Some(window), cx)
                }))
                .child(div().w(px(16.0)).child(marker))
                .child(color_dot(color))
                .child(
                    div()
                        .flex()
                        .flex_col()
                        .items_start()
                        .min_w_0()
                        .max_w(px(260.0))
                        .gap_1()
                        .child(
                            div()
                                .text_sm()
                                .truncate()
                                .child(SharedString::from(workspace.name.clone())),
                        )
                        .child(
                            div()
                                .text_sm()
                                .text_color(rgb(MUTED))
                                .truncate()
                                .child(workspace.semantic_label()),
                        ),
                )
                .child(if workspace.kind == WorkspaceKind::Personal {
                    "置顶"
                } else {
                    ""
                }),
            );
        }
        if workspace_count == 0 {
            list = list.child(ax_status(
                "workspace-menu-empty",
                AccessibleRole::Status,
                "没有可访问的工作区",
                "没有可访问的工作区。请刷新或重新登录。",
                MUTED,
            ));
        }

        let server_available = self.server.is_some();
        let create = if server_available {
            ax_button(
                "workspace-menu-create",
                "新建工作区…",
                "打开新建团队工作区表单",
                false,
            )
            .w_full()
            .on_click(cx.listener(|this, _, window, cx| this.open_create_workspace(window, cx)))
            .child("新建工作区…")
        } else {
            ax_disabled("workspace-menu-create", "新建工作区…", "fixture 模式不可用")
                .w_full()
                .child("新建工作区…")
        };
        let manage = if server_available {
            ax_button(
                "workspace-menu-manage",
                "管理工作区…",
                "打开当前工作区的 General 与 Members 管理面板",
                false,
            )
            .w_full()
            .on_click(cx.listener(|this, _, window, cx| this.open_management(window, cx)))
            .child("管理工作区…")
        } else {
            ax_disabled(
                "workspace-menu-manage",
                "管理工作区…",
                "fixture 模式仅支持只读查看",
            )
            .w_full()
            .child("管理工作区…")
        };

        ax_surface(
            "workspace-switcher-menu",
            AccessibleRole::Menu,
            "工作区菜单",
            format!("{workspace_count} 个工作区，底部提供新建与管理入口"),
        )
        .absolute()
        .top(px(52.0))
        .left(px(0.0))
        .w(px(380.0))
        .flex()
        .flex_col()
        .gap_2()
        .p_2()
        .rounded_md()
        .border_1()
        .border_color(rgb(BORDER))
        .bg(rgb(EDITOR_PANEL))
        .occlude()
        .child(list)
        .child(div().h(px(1.0)).bg(rgb(BORDER)))
        .child(create)
        .child(manage)
        .child(div().text_sm().text_color(rgb(MUTED)).child("Esc 关闭菜单"))
    }

    pub(super) fn render_workspace_empty_state(&self, cx: &mut Context<Self>) -> Div {
        let state = &self.workspace.state;
        let role = state.actor_role();
        let selected = state.selected_project();
        let (selector, title, detail) = if state.active_workspace_id().is_none() {
            (
                "workspace-unavailable-state",
                "没有可访问的工作区",
                "请刷新工作区列表或重新登录后重试。".to_owned(),
            )
        } else if state.is_loading_workspace() {
            (
                "workspace-loading-state",
                "正在加载工作区",
                format!(
                    "正在加载{}的项目与权限…",
                    state
                        .active_workspace()
                        .map(|workspace| workspace.name.as_str())
                        .unwrap_or("当前工作区")
                ),
            )
        } else if let Some(project) = selected.filter(|project| project.role.is_none()) {
            (
                "project-unjoined-state",
                "未加入项目",
                format!(
                    "{} 尚未加入。你可以查看项目元数据，但任务、附件和 GitHub 数据需要项目成员权限。请联系项目管理员添加你为项目成员。",
                    project.name
                ),
            )
        } else if state.projects().is_empty() {
            (
                "project-empty-state",
                "工作区为空",
                if role.can_manage_for_ui() {
                    "此工作区还没有项目。".to_owned()
                } else {
                    "当前工作区没有你可访问的项目。".to_owned()
                },
            )
        } else if state.is_loading_project() {
            (
                "project-loading-state",
                "正在加载项目",
                format!(
                    "正在加载 {} 的任务与成员…",
                    selected
                        .map(|project| project.name.as_str())
                        .unwrap_or("所选项目")
                ),
            )
        } else if let Some(error) = &self.workspace.error {
            (
                "project-load-error-state",
                "项目加载失败",
                error.readable(WorkspaceOperation::LoadProject),
            )
        } else {
            (
                "project-empty-state",
                "请选择项目",
                "请从项目列表中选择一个项目。".to_owned(),
            )
        };
        let summary = format!("{title}：{detail}");
        let mut panel = ax_surface(selector, AccessibleRole::Status, title, summary)
            .flex()
            .flex_col()
            .items_center()
            .gap_3()
            .p_5()
            .rounded_md()
            .border_1()
            .border_color(rgb(BORDER))
            .bg(rgb(PANEL))
            .text_color(rgb(TEXT))
            .child(div().text_lg().child(title))
            .child(
                div()
                    .max_w(px(560.0))
                    .text_center()
                    .text_sm()
                    .text_color(rgb(MUTED))
                    .child(detail),
            );
        if self.server.is_some() && !state.is_loading_workspace() {
            panel = panel.child(
                ax_button(
                    "workspace-empty-retry",
                    "刷新当前工作区",
                    "重新读取工作区、项目列表与项目内容",
                    false,
                )
                .on_click(cx.listener(|this, _, _, cx| this.retry_workspace(cx)))
                .child("刷新当前工作区"),
            );
        }
        div()
            .flex_1()
            .min_h_0()
            .flex()
            .items_center()
            .justify_center()
            .child(panel)
    }

    pub(super) fn render_workspace_panels(&self, cx: &mut Context<Self>) -> Div {
        if self.workspace.management.is_some() {
            self.render_management_overlay(cx)
        } else if self.workspace.create.is_some() {
            self.render_create_overlay(cx)
        } else {
            div()
        }
    }

    fn render_management_overlay(&self, cx: &mut Context<Self>) -> Div {
        let Some(management) = &self.workspace.management else {
            return div();
        };
        let workspace_name = self
            .workspace
            .state
            .active_workspace()
            .map(|workspace| workspace.name.clone())
            .unwrap_or_else(|| "工作区".to_owned());
        let panel = ax_surface(
            "workspace-management-panel",
            AccessibleRole::Dialog,
            "管理工作区",
            format!("管理工作区：{workspace_name}"),
        )
        .w(px(MANAGEMENT_PANEL_WIDTH))
        .max_w_full()
        .max_h_full()
        .overflow_y_scroll()
        .flex()
        .flex_col()
        .gap_3()
        .p_4()
        .rounded_md()
        .border_1()
        .border_color(rgb(BORDER))
        .bg(rgb(EDITOR_PANEL))
        .text_sm()
        .text_color(rgb(TEXT))
        .child(
            div()
                .flex()
                .items_center()
                .justify_between()
                .gap_2()
                .child(div().text_lg().child("管理工作区"))
                .child(
                    ax_button(
                        "workspace-management-close",
                        "关闭管理工作区",
                        "关闭管理面板，保留当前工作区与项目",
                        false,
                    )
                    .on_click(cx.listener(|this, _, _, cx| this.close_management(cx)))
                    .child("关闭"),
                ),
        )
        .child(self.render_management_general(management, cx))
        .child(self.render_management_members(management, cx))
        .child(self.render_management_permissions(cx))
        .child(ax_status(
            "workspace-management-boundary-note",
            AccessibleRole::Note,
            "Workspace 管理边界",
            "不提供工作区删除、所有权转移或跨工作区移动项目。",
            MUTED,
        ));
        div()
            .absolute()
            .top_0()
            .left_0()
            .size_full()
            .p_6()
            .flex()
            .justify_end()
            .items_start()
            .occlude()
            .child(panel)
    }

    fn render_management_general(
        &self,
        management: &ManagementState,
        cx: &mut Context<Self>,
    ) -> impl IntoElement {
        let workspace = self.workspace.state.active_workspace();
        let role = self.workspace.state.actor_role();
        let editable = role.can_edit_general_for_ui() && self.server.is_some();
        let name = workspace
            .map(|workspace| workspace.name.clone())
            .unwrap_or_default();
        let color = workspace
            .map(|workspace| workspace.color_hex.clone())
            .unwrap_or_else(|| "#0A84FF".to_owned());
        let version = self
            .workspace
            .state
            .workspace_snapshot()
            .map(|snapshot| snapshot.workspace.version)
            .or_else(|| workspace.map(|workspace| workspace.version))
            .unwrap_or(management.expected_version);
        let summary = format!(
            "类型 {}，当前角色 {}，版本 {}",
            workspace
                .map(|workspace| workspace.kind.label())
                .unwrap_or("未知类型"),
            role.semantic_label(),
            version
        );
        let mut section = ax_surface(
            "workspace-general-section",
            AccessibleRole::Group,
            "General 常规",
            summary.clone(),
        )
        .flex()
        .flex_col()
        .gap_2()
        .p_2()
        .border_1()
        .border_color(rgb(BORDER))
        .child(div().text_base().child("General · 常规"))
        .child(div().text_sm().text_color(rgb(MUTED)).child(summary));

        if !editable {
            section = section
                .child(ax_status(
                    "workspace-readonly-banner",
                    AccessibleRole::Status,
                    "只读工作区",
                    "只读：仅所有者/管理员可修改工作区配置与成员。",
                    WARNING,
                ))
                .child(ax_surface(
                    "workspace-name-readonly",
                    AccessibleRole::Label,
                    "工作区名称，只读",
                    name.clone(),
                ))
                .child(ax_surface(
                    "workspace-color-readonly",
                    AccessibleRole::Label,
                    "工作区颜色，只读",
                    color.clone(),
                ));
            return section;
        }

        let current_name = management.name_input.read(cx).committed().to_owned();
        let current_color = management.color_input.read(cx).committed().to_owned();
        let normalized_name = normalize_workspace_name(&current_name);
        let normalized_color = normalize_workspace_color_hex(&current_color);
        let dirty = normalized_name.as_ref().ok() != Some(&name.trim().to_owned())
            || normalized_color.as_ref().ok() != Some(&color.trim().to_ascii_uppercase());
        let busy = management.busy.is_some();
        let preview = parse_hex_color(&current_color).unwrap_or(ACCENT);

        let mut color_row = div().flex().items_center().flex_wrap().gap_2();
        color_row = color_row.child(color_dot(preview));
        for preset in COLOR_PRESETS {
            let input = management.color_input.clone();
            let active = normalized_color.as_ref().is_ok_and(|value| value == preset);
            color_row = color_row.child(
                ax_button(
                    format!("workspace-color-swatch-{}", &preset[1..]),
                    "选择工作区颜色",
                    format!("颜色 {preset}"),
                    active,
                )
                .min_h(px(32.0))
                .px_2()
                .child(color_dot(parse_hex_color(preset).unwrap_or(ACCENT)))
                .on_click(cx.listener(move |this, _, _, cx| {
                    let input = input.clone();
                    input.update(cx, |input, cx| input.set_value(preset, cx));
                    this.workspace.notice = None;
                    cx.notify();
                })),
            );
        }

        let save_value = if busy {
            management
                .busy
                .as_ref()
                .map(ManagementBusy::label)
                .unwrap_or("正在保存…")
                .to_owned()
        } else if dirty {
            "保存工作区名称与颜色".to_owned()
        } else {
            "没有需要保存的更改".to_owned()
        };
        let save = if dirty && !busy {
            ax_button(
                "workspace-general-save",
                "保存工作区更改",
                save_value,
                false,
            )
            .on_click(cx.listener(|this, _, _, cx| this.save_general(cx)))
            .child("保存更改")
        } else {
            ax_disabled("workspace-general-save", "保存工作区更改", save_value).child("保存更改")
        };

        section
            .child(
                div()
                    .flex()
                    .flex_col()
                    .gap_1()
                    .child(
                        div()
                            .text_sm()
                            .text_color(rgb(MUTED))
                            .child("名称（1–120 字符）"),
                    )
                    .child(management.name_input.clone()),
            )
            .child(
                div()
                    .flex()
                    .flex_col()
                    .gap_1()
                    .child(
                        div()
                            .flex()
                            .items_center()
                            .gap_2()
                            .text_sm()
                            .text_color(rgb(MUTED))
                            .child("颜色（#RRGGBB）")
                            .child(color_dot(preview)),
                    )
                    .child(management.color_input.clone())
                    .child(color_row),
            )
            .child(
                div()
                    .flex()
                    .items_center()
                    .flex_wrap()
                    .gap_2()
                    .child(save)
                    .when(busy, |row| {
                        row.child(ax_status(
                            "workspace-general-busy",
                            AccessibleRole::Status,
                            "正在保存工作区",
                            management
                                .busy
                                .as_ref()
                                .map(ManagementBusy::label)
                                .unwrap_or("正在保存…"),
                            ACCENT,
                        ))
                    }),
            )
    }

    fn render_management_members(
        &self,
        management: &ManagementState,
        cx: &mut Context<Self>,
    ) -> impl IntoElement {
        let actor_role = self.workspace.state.actor_role();
        let personal = self.workspace.state.active_is_personal();
        let snapshot = self.workspace.state.workspace_snapshot();
        let members = snapshot
            .map(|snapshot| snapshot.directory_members())
            .unwrap_or_default();
        let mut section = ax_surface(
            "workspace-members-section",
            AccessibleRole::Group,
            "Members 成员",
            format!("{} 位成员", members.len()),
        )
        .flex()
        .flex_col()
        .gap_2()
        .p_2()
        .border_1()
        .border_color(rgb(BORDER))
        .child(div().text_base().child("Members · 成员"));

        if !actor_role.can_view_members_for_ui() {
            return section.child(ax_status(
                "workspace-members-hidden",
                AccessibleRole::Status,
                "成员目录已隐藏",
                "仅所有者/管理员可查看成员",
                WARNING,
            ));
        }

        if personal {
            section = section.child(ax_status(
                "workspace-personal-members-note",
                AccessibleRole::Status,
                "个人工作区不支持添加成员",
                "个人工作区仅包含你本人，不支持添加成员。",
                MUTED,
            ));
        } else {
            section = section
                .child(div().text_sm().text_color(rgb(MUTED)).child("搜索已有用户"))
                .child(management.member_search.clone());
            if management.candidates_loading {
                section = section.child(ax_status(
                    "workspace-member-candidates-loading",
                    AccessibleRole::Status,
                    "正在搜索成员候选",
                    "正在搜索已有用户…",
                    ACCENT,
                ));
            }
            if let Some(error) = &management.candidates_error {
                let message = error.readable(WorkspaceOperation::SearchMembers);
                section = section.child(
                    ax_surface(
                        "workspace-member-candidates-error",
                        AccessibleRole::Alert,
                        "成员候选搜索失败",
                        message.clone(),
                    )
                    .flex()
                    .items_center()
                    .gap_2()
                    .p_2()
                    .border_1()
                    .border_color(rgb(WARNING))
                    .bg(rgb(PANEL))
                    .child(message)
                    .child(
                        ax_button(
                            "workspace-member-search-retry",
                            "重试搜索",
                            "重新搜索已有用户候选",
                            false,
                        )
                        .on_click(cx.listener(|this, _, _, cx| this.retry_member_search(cx)))
                        .child("重试搜索"),
                    ),
                );
            }
            if !management.candidates.is_empty() {
                let mut candidates = ax_surface(
                    "workspace-member-candidates-list",
                    AccessibleRole::List,
                    "已有用户候选",
                    format!("{} 位候选用户", management.candidates.len()),
                )
                .flex()
                .flex_col()
                .gap_1();
                for candidate in &management.candidates {
                    let allowed = if actor_role == WorkspaceRole::Owner {
                        vec![
                            WorkspaceRole::Owner,
                            WorkspaceRole::Admin,
                            WorkspaceRole::Member,
                            WorkspaceRole::Guest,
                        ]
                    } else if actor_role == WorkspaceRole::Admin {
                        vec![WorkspaceRole::Member, WorkspaceRole::Guest]
                    } else {
                        Vec::new()
                    };
                    let selected_role = management
                        .candidate_roles
                        .get(&candidate.id)
                        .copied()
                        .filter(|role| allowed.contains(role))
                        .unwrap_or(WorkspaceRole::Member);
                    let name = if candidate.display_name.is_empty() {
                        candidate.id.clone()
                    } else {
                        candidate.display_name.clone()
                    };
                    let mut row = ax_surface(
                        format!("workspace-member-candidate-{}", candidate.id),
                        AccessibleRole::ListItem,
                        "成员候选",
                        format!("{name}，{}", short_id(&candidate.id)),
                    )
                    .flex()
                    .flex_wrap()
                    .items_center()
                    .gap_2()
                    .p_1();
                    row = row.child(div().text_sm().child(SharedString::from(name.clone())));
                    row = row.child(
                        div()
                            .text_sm()
                            .text_color(rgb(MUTED))
                            .child(short_id(&candidate.id)),
                    );
                    for role_value in allowed.iter().copied() {
                        let candidate_id = candidate.id.clone();
                        let selected = selected_role == role_value;
                        row = row.child(
                            ax_button(
                                format!(
                                    "workspace-member-add-role-{}-{}",
                                    candidate.id,
                                    role_key(role_value)
                                ),
                                "选择候选角色",
                                format!("{}，设为{}", name, role_value.label()),
                                selected,
                            )
                            .min_h(px(32.0))
                            .on_click(cx.listener(move |this, _, _, cx| {
                                if let Some(management) = this.workspace.management.as_mut() {
                                    management
                                        .candidate_roles
                                        .insert(candidate_id.clone(), role_value);
                                }
                                cx.notify();
                            }))
                            .child(role_value.label()),
                        );
                    }
                    let add_candidate = candidate.id.clone();
                    let add_enabled = management.busy.is_none() && !allowed.is_empty();
                    let add = if add_enabled {
                        ax_button(
                            format!("workspace-member-add-{}", candidate.id),
                            "添加成员",
                            format!("将{}添加为{}", name, selected_role.label()),
                            false,
                        )
                        .on_click(cx.listener(move |this, _, _, cx| {
                            this.submit_member_upsert(add_candidate.clone(), selected_role, cx);
                        }))
                        .child("添加")
                    } else {
                        ax_disabled(
                            format!("workspace-member-add-{}", candidate.id),
                            "添加成员",
                            format!("将{}添加为{}", name, selected_role.label()),
                        )
                        .child("添加")
                    };
                    row = row.child(add);
                    candidates = candidates.child(row);
                }
                section = section.child(candidates);
            } else if !management.candidates_loading && management.candidates_error.is_none() {
                section = section.child(ax_status(
                    "workspace-member-candidates-empty",
                    AccessibleRole::Status,
                    "没有候选用户",
                    "没有匹配的候选用户。",
                    MUTED,
                ));
            }
        }

        let mut directory = ax_surface(
            "workspace-members-list",
            AccessibleRole::List,
            "工作区成员",
            format!("{} 位成员", members.len()),
        )
        .flex()
        .flex_col()
        .gap_1();
        if members.is_empty() {
            directory = directory.child(ax_status(
                "workspace-members-empty",
                AccessibleRole::Status,
                "暂无成员",
                "该工作区暂无成员。",
                MUTED,
            ));
        }
        for member in &members {
            let name = if member.display_name.is_empty() {
                member.user_id.clone()
            } else {
                member.display_name.clone()
            };
            let mut row = ax_surface(
                format!("workspace-member-row-{}", member.user_id),
                AccessibleRole::ListItem,
                "工作区成员",
                format!(
                    "{name}，{}，{}",
                    member.role.label(),
                    member.role.capability_label()
                ),
            )
            .flex()
            .flex_col()
            .gap_1()
            .p_2()
            .border_1()
            .border_color(rgb(BORDER))
            .bg(rgb(PANEL));
            row = row.child(
                div()
                    .flex()
                    .items_center()
                    .gap_2()
                    .child(div().text_sm().child(SharedString::from(name.clone())))
                    .child(
                        div()
                            .text_sm()
                            .text_color(rgb(MUTED))
                            .child(short_id(&member.user_id)),
                    )
                    .child(div().text_sm().text_color(rgb(TEXT)).child(format!(
                        "{} · {}",
                        member.role.label(),
                        member.role.capability_label()
                    ))),
            );

            if !personal && actor_role.can_manage_members_for_ui() {
                let allowed = match actor_role {
                    WorkspaceRole::Owner => vec![
                        WorkspaceRole::Owner,
                        WorkspaceRole::Admin,
                        WorkspaceRole::Member,
                        WorkspaceRole::Guest,
                    ],
                    WorkspaceRole::Admin
                        if matches!(member.role, WorkspaceRole::Member | WorkspaceRole::Guest) =>
                    {
                        vec![WorkspaceRole::Member, WorkspaceRole::Guest]
                    }
                    _ => Vec::new(),
                };
                if allowed.is_empty() {
                    row = row.child(ax_status(
                        format!("workspace-member-readonly-{}", member.user_id),
                        AccessibleRole::Status,
                        "只读成员角色",
                        "管理员不能修改所有者或管理员。",
                        MUTED,
                    ));
                }
                let mut controls = div().flex().items_center().flex_wrap().gap_2();
                for role_value in allowed.iter().copied() {
                    let target = member.user_id.clone();
                    let active = member.role == role_value;
                    let label = if active {
                        format!("当前{}", role_value.label())
                    } else {
                        format!("设为{}", role_value.label())
                    };
                    let button = if !active && management.busy.is_none() {
                        ax_button(
                            format!(
                                "workspace-member-role-{}-{}",
                                member.user_id,
                                role_key(role_value)
                            ),
                            "更改成员角色",
                            format!(
                                "将{name}设为{}，当前{}",
                                role_value.label(),
                                member.role.label()
                            ),
                            active,
                        )
                        .min_h(px(32.0))
                        .on_click(cx.listener(move |this, _, _, cx| {
                            this.submit_member_upsert(target.clone(), role_value, cx);
                        }))
                        .child(label)
                    } else {
                        ax_disabled(
                            format!(
                                "workspace-member-role-{}-{}",
                                member.user_id,
                                role_key(role_value)
                            ),
                            "更改成员角色",
                            format!(
                                "将{name}设为{}，当前{}",
                                role_value.label(),
                                member.role.label()
                            ),
                        )
                        .min_h(px(32.0))
                        .child(label)
                    };
                    controls = controls.child(button);
                }
                if actor_role.can_remove_member_for_ui(member.role) {
                    let target = member.user_id.clone();
                    let display = name.clone();
                    let remove = if management.busy.is_none() {
                        ax_button(
                            format!("workspace-member-remove-{}", member.user_id),
                            "移除成员",
                            format!("移除{name}，{}", member.role.label()),
                            false,
                        )
                        .min_h(px(32.0))
                        .on_click(cx.listener(move |this, _, _, cx| {
                            if let Some(management) = this.workspace.management.as_mut() {
                                management.pending_removal = Some(PendingRemoval {
                                    user_id: target.clone(),
                                    display_name: display.clone(),
                                });
                            }
                            cx.notify();
                        }))
                        .child("移除")
                    } else {
                        ax_disabled(
                            format!("workspace-member-remove-{}", member.user_id),
                            "移除成员",
                            format!("移除{name}，{}", member.role.label()),
                        )
                        .min_h(px(32.0))
                        .child("移除")
                    };
                    controls = controls.child(remove);
                }
                row = row.child(controls);

                if management
                    .pending_removal
                    .as_ref()
                    .is_some_and(|pending| pending.user_id == member.user_id)
                {
                    let confirm_target = member.user_id.clone();
                    row = row.child(
                        ax_surface(
                            format!("workspace-member-remove-confirm-box-{}", member.user_id),
                            AccessibleRole::Alert,
                            "确认移除成员",
                            format!("确认移除{name}？服务器会在存在活跃任务指派或最后一位所有者时拒绝。"),
                        )
                        .flex()
                        .items_center()
                        .flex_wrap()
                        .gap_2()
                        .p_2()
                        .border_1()
                        .border_color(rgb(WARNING))
                        .bg(rgb(HEADER))
                        .child(format!(
                            "确认移除 {name}？移除后将取消其项目成员关系；存在未完成任务指派时服务器会拒绝。"
                        ))
                        .child(
                            ax_button(
                                format!(
                                    "workspace-member-remove-confirm-{}",
                                    member.user_id
                                ),
                                "确认移除成员",
                                format!("确认移除{name}"),
                                false,
                            )
                            .on_click(cx.listener(move |this, _, _, cx| {
                                this.submit_member_remove(confirm_target.clone(), cx)
                            }))
                            .child("确认移除"),
                        )
                        .child(
                            ax_button(
                                format!("workspace-member-remove-cancel-{}", member.user_id),
                                "取消移除成员",
                                format!("取消移除{name}"),
                                false,
                            )
                            .on_click(cx.listener(|this, _, _, cx| {
                                if let Some(management) = this.workspace.management.as_mut() {
                                    management.pending_removal = None;
                                }
                                cx.notify();
                            }))
                            .child("取消"),
                        ),
                    );
                }
            }
            directory = directory.child(row);
        }
        section = section.child(directory);

        if let Some(busy) = &management.busy {
            section = section.child(ax_status(
                "workspace-management-busy",
                AccessibleRole::Status,
                "正在执行工作区操作",
                busy.label(),
                ACCENT,
            ));
        }
        if let Some(status) = &management.status {
            section =
                match status {
                    ManagementStatus::Info(message) | ManagementStatus::Success(message) => {
                        let color = if matches!(status, ManagementStatus::Success(_)) {
                            SUCCESS
                        } else {
                            ACCENT
                        };
                        section.child(ax_status(
                            "workspace-management-status",
                            AccessibleRole::Status,
                            "工作区操作状态",
                            message.clone(),
                            color,
                        ))
                    }
                    ManagementStatus::Error { failure, operation } => section.child(
                        ax_surface(
                            "workspace-management-status",
                            AccessibleRole::Alert,
                            "工作区操作错误",
                            failure.readable(*operation),
                        )
                        .flex()
                        .items_center()
                        .flex_wrap()
                        .gap_2()
                        .p_2()
                        .border_1()
                        .border_color(rgb(WARNING))
                        .bg(rgb(PANEL))
                        .child(failure.readable(*operation))
                        .child(
                            ax_button(
                                "workspace-management-refresh",
                                "刷新工作区",
                                "保留草稿并刷新工作区版本、成员目录与项目列表",
                                false,
                            )
                            .on_click(cx.listener(|this, _, _, cx| {
                                this.refresh_management_snapshot(true, cx)
                            }))
                            .child("刷新工作区"),
                        ),
                    ),
                };
        }
        section
    }

    fn render_management_permissions(&self, _cx: &mut Context<Self>) -> impl IntoElement {
        let role = self.workspace.state.actor_role();
        let rows = [
            (
                WorkspaceRole::Owner,
                "workspace-permission-owner",
                "所有者",
                "可改名/改色、创建/管理项目、管理全部成员与角色",
            ),
            (
                WorkspaceRole::Admin,
                "workspace-permission-admin",
                "管理员",
                "可改名/改色、创建/管理项目、管理成员与访客",
            ),
            (
                WorkspaceRole::Member,
                "workspace-permission-member",
                "成员",
                "只读工作区；仅可访问已加入项目",
            ),
            (
                WorkspaceRole::Guest,
                "workspace-permission-guest",
                "访客",
                "只读工作区；仅可访问已加入项目和允许的任务",
            ),
        ];
        let mut matrix = ax_surface(
            "workspace-permissions-matrix",
            AccessibleRole::List,
            "角色能力矩阵",
            format!("当前角色 {}，展示只读权限摘要", role.label()),
        )
        .flex()
        .flex_col()
        .gap_1()
        .p_2()
        .border_1()
        .border_color(rgb(BORDER));
        for (row_role, id, label, description) in rows {
            let active = role == row_role;
            matrix = matrix.child(
                ax_surface(
                    id,
                    AccessibleRole::ListItem,
                    "角色能力",
                    format!(
                        "{label}：{description}{}",
                        if active { "，当前角色" } else { "" }
                    ),
                )
                .flex()
                .items_center()
                .gap_2()
                .p_1()
                .when(active, |row| {
                    row.border_1().border_color(rgb(ACCENT)).bg(rgb(HEADER))
                })
                .child(div().w(px(65.0)).child(label))
                .child(div().text_sm().text_color(rgb(MUTED)).child(description))
                .when(active, |row| row.child(div().text_sm().child("当前角色"))),
            );
        }
        let projects = self.workspace.state.projects();
        let project_summary = if projects.is_empty() {
            "当前工作区没有项目".to_owned()
        } else {
            projects
                .iter()
                .map(|project| format!("{}：{}", project.name, project.role_label()))
                .collect::<Vec<_>>()
                .join("；")
        };
        let mut project_rows = ax_surface(
            "workspace-project-role-summary",
            AccessibleRole::List,
            "项目角色摘要",
            project_summary,
        )
        .flex()
        .flex_col()
        .gap_1()
        .p_2()
        .border_1()
        .border_color(rgb(BORDER));
        if projects.is_empty() {
            project_rows = project_rows.child(ax_status(
                "workspace-project-role-empty",
                AccessibleRole::Status,
                "项目角色摘要为空",
                "当前工作区没有项目。",
                MUTED,
            ));
        } else {
            for project in projects {
                project_rows = project_rows.child(
                    ax_surface(
                        format!("workspace-project-role-{}", project.id),
                        AccessibleRole::ListItem,
                        "项目角色",
                        format!("{}：{}", project.name, project.role_label()),
                    )
                    .text_sm()
                    .child(format!(
                        "{} · {}",
                        project.name,
                        project.role_label()
                    )),
                );
            }
        }
        div()
            .flex()
            .flex_col()
            .gap_2()
            .p_2()
            .border_1()
            .border_color(rgb(BORDER))
            .child(div().text_base().child("Permissions · 权限"))
            .child(matrix)
            .child(project_rows)
    }

    fn render_create_overlay(&self, cx: &mut Context<Self>) -> Div {
        let Some(create) = &self.workspace.create else {
            return div();
        };
        let color = create.color_input.read(cx).committed().to_owned();
        let preview = parse_hex_color(&color).unwrap_or(ACCENT);
        let mut panel = ax_surface(
            "workspace-create-panel",
            AccessibleRole::Dialog,
            "新建团队工作区",
            "新建工作区。提交前校验名称 1–120 与 #RRGGBB 颜色，并由服务端确认结果。",
        )
        .w(px(CREATE_PANEL_WIDTH))
        .max_w_full()
        .flex()
        .flex_col()
        .gap_3()
        .p_4()
        .rounded_md()
        .border_1()
        .border_color(rgb(BORDER))
        .bg(rgb(EDITOR_PANEL))
        .text_sm()
        .text_color(rgb(TEXT))
        .child(
            div()
                .flex()
                .items_center()
                .justify_between()
                .gap_2()
                .child(div().text_lg().child("新建工作区"))
                .child(
                    ax_button(
                        "workspace-create-cancel-icon",
                        "取消新建工作区",
                        "关闭新建工作区表单",
                        false,
                    )
                    .on_click(cx.listener(|this, _, _, cx| this.close_create_workspace(cx)))
                    .min_w(px(36.0))
                    .child("×"),
                ),
        )
        .child(
            div()
                .text_sm()
                .text_color(rgb(MUTED))
                .child("仅包含名称、颜色与创建动作。创建者成为所有者，服务端确认后才会切换。"),
        )
        .child(
            div()
                .flex()
                .flex_col()
                .gap_1()
                .child(
                    div()
                        .text_sm()
                        .text_color(rgb(MUTED))
                        .child("名称（1–120 字符）"),
                )
                .child(create.name_input.clone()),
        )
        .child(
            div()
                .flex()
                .flex_col()
                .gap_1()
                .child(
                    div()
                        .flex()
                        .items_center()
                        .gap_2()
                        .text_sm()
                        .text_color(rgb(MUTED))
                        .child("颜色（#RRGGBB）")
                        .child(color_dot(preview)),
                )
                .child(create.color_input.clone()),
        );

        let mut swatches = div().flex().items_center().flex_wrap().gap_2();
        for preset in COLOR_PRESETS {
            let input = create.color_input.clone();
            swatches = swatches.child(
                ax_button(
                    format!("workspace-create-color-swatch-{}", &preset[1..]),
                    "选择新工作区颜色",
                    format!("颜色 {preset}"),
                    parse_hex_color(&color) == parse_hex_color(preset),
                )
                .min_h(px(32.0))
                .px_2()
                .child(color_dot(parse_hex_color(preset).unwrap_or(ACCENT)))
                .on_click(cx.listener(move |this, _, _, cx| {
                    let input = input.clone();
                    input.update(cx, |input, cx| input.set_value(preset, cx));
                    if let Some(create) = this.workspace.create.as_mut() {
                        create.validation_error = None;
                    }
                    cx.notify();
                })),
            );
        }
        panel = panel.child(swatches);

        if let Some(validation) = &create.validation_error {
            panel = panel.child(ax_status(
                "workspace-create-validation-error",
                AccessibleRole::Alert,
                "工作区输入无效",
                validation.clone(),
                WARNING,
            ));
        }
        if let Some(error) = &create.error {
            panel = panel.child(ax_status(
                "workspace-create-error",
                AccessibleRole::Alert,
                "创建工作区失败",
                error.readable(WorkspaceOperation::CreateWorkspace),
                WARNING,
            ));
        }
        if create.committed_workspace_id.is_some() {
            panel = panel.child(ax_status(
                "workspace-create-committed-notice",
                AccessibleRole::Status,
                "创建工作区已提交",
                "工作区已创建，但刷新列表尚未完成。请重试刷新。",
                SUCCESS,
            ));
        }

        let (submit_id, submit_label, submit_value) = if create.committed_workspace_id.is_some() {
            (
                "workspace-create-refresh",
                "刷新工作区列表",
                "重新读取服务端工作区列表并切换到已创建的工作区",
            )
        } else {
            (
                "workspace-create-submit",
                "创建工作区",
                "提交创建团队工作区命令",
            )
        };
        let submit = if create.busy {
            ax_disabled(submit_id, submit_label, submit_value).child(submit_label)
        } else if create.committed_workspace_id.is_some() {
            ax_button(submit_id, submit_label, submit_value, false)
                .on_click(cx.listener(|this, _, _, cx| this.retry_create_workspace(cx)))
                .child(submit_label)
        } else {
            ax_button(submit_id, submit_label, submit_value, false)
                .on_click(cx.listener(|this, _, _, cx| this.submit_create_workspace(cx)))
                .child(submit_label)
        };
        panel = panel.child(
            div()
                .flex()
                .items_center()
                .flex_wrap()
                .gap_2()
                .child(submit)
                .child(
                    ax_button(
                        "workspace-create-cancel",
                        "取消新建工作区",
                        "关闭表单并保留当前工作区",
                        false,
                    )
                    .on_click(cx.listener(|this, _, _, cx| this.close_create_workspace(cx)))
                    .child("取消"),
                ),
        );
        div()
            .absolute()
            .top_0()
            .left_0()
            .size_full()
            .p_6()
            .flex()
            .justify_end()
            .items_start()
            .occlude()
            .child(panel)
    }
}
