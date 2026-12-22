//! Workspace session state, typed command JSON, and readable recovery errors.
//!
//! This module owns only client-side orchestration, compatibility parsing and
//! presentation state. Authorization and business invariants remain on the
//! server; every write is revalidated by the shared `kshift-ffi` client.

use std::fmt;

use serde::Deserialize;
use serde_json::{json, Value};
use uuid::Uuid;

use crate::editing::CommandIds;
use crate::model::{
    ProjectSummary, Role, Snapshot, WorkspaceList, WorkspaceMember, WorkspaceProjects,
    WorkspaceRole, WorkspaceSnapshot, WorkspaceSummary, WorkspaceUser,
};

/// Maximum normalized Workspace name length from the Workspace contract.
pub const MAX_WORKSPACE_NAME_CHARS: usize = 120;

/// Result of initial or refreshed Workspace selection.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct WorkspaceSelection {
    /// Selected Workspace, or `None` when no personal Workspace is available.
    pub workspace_id: Option<String>,
    /// Whether the active Workspace changed.
    pub changed: bool,
    /// Whether a previously stored selection was unavailable and personal won.
    pub used_fallback: bool,
}

/// Result of reconciling a refreshed server Workspace list.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct WorkspaceReconcile {
    /// Active Workspace after reconciliation.
    pub workspace_id: Option<String>,
    /// Whether the active Workspace was revoked and replaced.
    pub switched: bool,
    /// Whether the actor role for the active Workspace changed.
    pub role_changed: bool,
    /// Whether the UI must reload the current Workspace context.
    pub reload_required: bool,
}

/// Pure Workspace context state owned by the Windows host.
#[derive(Debug, Clone, Default)]
pub struct WorkspaceState {
    workspaces: Vec<WorkspaceSummary>,
    active_workspace_id: Option<String>,
    projects: Vec<ProjectSummary>,
    selected_project_id: Option<String>,
    workspace_snapshot: Option<WorkspaceSnapshot>,
    project_snapshot: Option<Snapshot>,
    loading_workspace_id: Option<String>,
    loading_project_id: Option<String>,
}

impl WorkspaceState {
    /// Build a read-only fixture context around one snapshot.
    pub fn fixture(snapshot: &Snapshot) -> Self {
        let workspace_id = snapshot
            .project
            .workspace_id
            .clone()
            .unwrap_or_else(|| "00000000-0000-4000-8000-000000000001".to_owned());
        let workspace = WorkspaceSummary {
            id: workspace_id.clone(),
            name: "个人空间".to_owned(),
            kind: crate::model::WorkspaceKind::Personal,
            color_hex: "#0A84FF".to_owned(),
            version: 1,
            role: WorkspaceRole::Owner,
            created_at: String::new(),
            updated_at: String::new(),
        };
        let project = ProjectSummary::from_project(&snapshot.project, Some(Role::Admin));
        let workspace_snapshot = WorkspaceSnapshot {
            schema_version: "1".to_owned(),
            workspace: workspace.clone(),
            actor_role: WorkspaceRole::Owner,
            users: Vec::new(),
            members: Vec::new(),
            generated_at: String::new(),
        };
        let selected_project_id =
            (!snapshot.project.id.is_empty()).then(|| snapshot.project.id.clone());
        Self {
            workspaces: vec![workspace],
            active_workspace_id: Some(workspace_id),
            projects: selected_project_id
                .as_ref()
                .map(|_| vec![project])
                .unwrap_or_default(),
            selected_project_id,
            workspace_snapshot: Some(workspace_snapshot),
            project_snapshot: Some(snapshot.clone()),
            loading_workspace_id: None,
            loading_project_id: None,
        }
    }

    /// All accessible Workspaces, personal first.
    pub fn workspaces(&self) -> &[WorkspaceSummary] {
        &self.workspaces
    }

    /// Currently selected Workspace identifier.
    pub fn active_workspace_id(&self) -> Option<&str> {
        self.active_workspace_id.as_deref()
    }

    /// Currently selected Workspace metadata.
    pub fn active_workspace(&self) -> Option<&WorkspaceSummary> {
        let id = self.active_workspace_id.as_deref()?;
        self.workspaces.iter().find(|workspace| workspace.id == id)
    }

    /// Projects strictly scoped to the active Workspace.
    pub fn projects(&self) -> &[ProjectSummary] {
        &self.projects
    }

    /// Active project identifier inside the active Workspace.
    pub fn selected_project_id(&self) -> Option<&str> {
        self.selected_project_id.as_deref()
    }

    /// Active project metadata.
    pub fn selected_project(&self) -> Option<&ProjectSummary> {
        let id = self.selected_project_id.as_deref()?;
        self.projects.iter().find(|project| project.id == id)
    }

    /// Server-authoritative Workspace snapshot for the active Workspace.
    pub fn workspace_snapshot(&self) -> Option<&WorkspaceSnapshot> {
        self.workspace_snapshot.as_ref()
    }

    /// Current project snapshot, cleared during Workspace/project loads.
    pub fn project_snapshot(&self) -> Option<&Snapshot> {
        self.project_snapshot.as_ref()
    }

    /// Authoritative actor role, or unknown until the snapshot arrives.
    pub fn actor_role(&self) -> WorkspaceRole {
        self.workspace_snapshot
            .as_ref()
            .map(|snapshot| snapshot.actor_role)
            .or_else(|| self.active_workspace().map(|workspace| workspace.role))
            .unwrap_or(WorkspaceRole::Unknown)
    }

    /// Whether the active Workspace is personal.
    pub fn active_is_personal(&self) -> bool {
        self.active_workspace()
            .is_some_and(|workspace| workspace.kind == crate::model::WorkspaceKind::Personal)
    }

    /// Whether a Workspace load is in flight.
    pub fn is_loading_workspace(&self) -> bool {
        self.loading_workspace_id
            .as_deref()
            .is_some_and(|id| Some(id) == self.active_workspace_id.as_deref())
    }

    /// Whether a project snapshot load is in flight.
    pub fn is_loading_project(&self) -> bool {
        self.loading_project_id
            .as_deref()
            .is_some_and(|id| Some(id) == self.selected_project_id.as_deref())
    }

    /// Workspace currently being loaded, if any.
    pub fn loading_workspace_id(&self) -> Option<&str> {
        self.loading_workspace_id.as_deref()
    }

    /// Load an initial list and choose a valid saved Workspace or personal.
    pub fn load_workspaces(
        &mut self,
        list: WorkspaceList,
        saved_workspace_id: Option<&str>,
    ) -> WorkspaceSelection {
        self.workspaces = normalize_workspace_list(list);
        let previous = self.active_workspace_id.clone();
        let saved = saved_workspace_id.filter(|id| self.has_workspace(id));
        let selected = saved
            .map(str::to_owned)
            .or_else(|| self.personal_workspace_id());
        if selected != previous {
            self.clear_content();
        }
        self.active_workspace_id.clone_from(&selected);
        self.loading_workspace_id.clone_from(&selected);
        WorkspaceSelection {
            workspace_id: selected,
            changed: self.active_workspace_id != previous,
            used_fallback: saved_workspace_id.is_some() && saved.is_none(),
        }
    }

    /// Reconcile a refreshed Workspace list without leaking revoked contexts.
    pub fn reconcile_workspaces(&mut self, list: WorkspaceList) -> WorkspaceReconcile {
        let normalized = normalize_workspace_list(list);
        let previous_active = self.active_workspace_id.clone();
        let previous_role = self.active_workspace().map(|workspace| workspace.role);
        self.workspaces = normalized;
        let active_exists = self
            .active_workspace_id
            .as_deref()
            .is_some_and(|id| self.has_workspace(id));
        if !active_exists {
            let fallback = self.personal_workspace_id();
            self.clear_content();
            self.active_workspace_id.clone_from(&fallback);
            self.loading_workspace_id.clone_from(&fallback);
            return WorkspaceReconcile {
                workspace_id: fallback,
                switched: self.active_workspace_id != previous_active,
                role_changed: false,
                reload_required: self.active_workspace_id.is_some(),
            };
        }

        let new_role = self.active_workspace().map(|workspace| workspace.role);
        let role_changed = previous_role.is_some_and(|role| new_role != Some(role));
        if role_changed {
            // The server changed the actor's authority. Drop every derived
            // context immediately and force a fresh authoritative fetch.
            let active = self.active_workspace_id.clone();
            self.projects.clear();
            self.selected_project_id = None;
            self.workspace_snapshot = None;
            self.project_snapshot = None;
            self.loading_project_id = None;
            self.loading_workspace_id = active;
        }
        WorkspaceReconcile {
            workspace_id: self.active_workspace_id.clone(),
            switched: false,
            role_changed,
            reload_required: role_changed,
        }
    }

    /// Switch to one accessible Workspace, atomically clearing the old context.
    pub fn switch_workspace(&mut self, workspace_id: &str) -> Result<bool, WorkspaceStateError> {
        if !self.has_workspace(workspace_id) {
            return Err(WorkspaceStateError::UnknownWorkspace(
                workspace_id.to_owned(),
            ));
        }
        if self.active_workspace_id.as_deref() == Some(workspace_id) {
            return Ok(false);
        }
        self.active_workspace_id = Some(workspace_id.to_owned());
        self.clear_content();
        self.loading_workspace_id = Some(workspace_id.to_owned());
        Ok(true)
    }

    /// Install a Workspace-scoped project list and choose its project.
    ///
    /// Returns `Ok(None)` for a stale response for an older Workspace.
    pub fn install_projects(
        &mut self,
        workspace_id: &str,
        list: WorkspaceProjects,
        preferred_project_id: Option<&str>,
    ) -> Result<Option<String>, WorkspaceStateError> {
        if self.active_workspace_id.as_deref() != Some(workspace_id) {
            return Ok(None);
        }
        if !list.workspace_id.is_empty() && list.workspace_id != workspace_id {
            self.projects.clear();
            self.selected_project_id = None;
            self.project_snapshot = None;
            self.loading_project_id = None;
            return Err(WorkspaceStateError::WorkspaceMismatch {
                requested: workspace_id.to_owned(),
                received: list.workspace_id,
            });
        }
        let projects: Vec<_> = list
            .projects
            .into_iter()
            .filter(|project| !project.id.is_empty() && project.belongs_to(workspace_id))
            .collect();
        let existing = self
            .selected_project_id
            .as_deref()
            .filter(|id| projects.iter().any(|project| project.id == *id))
            .map(str::to_owned);
        let preferred = preferred_project_id
            .filter(|id| projects.iter().any(|project| project.id == *id))
            .map(str::to_owned);
        let selected = existing
            .or(preferred)
            .or_else(|| projects.first().map(|project| project.id.clone()));
        let selection_changed = selected != self.selected_project_id;
        self.projects = projects;
        self.selected_project_id.clone_from(&selected);
        self.loading_workspace_id = None;
        if selection_changed {
            self.project_snapshot = None;
            self.loading_project_id = selected.clone();
        } else if selected.is_some() && self.project_snapshot.is_none() {
            self.loading_project_id = selected.clone();
        } else if selected.is_none() {
            self.loading_project_id = None;
        }
        Ok(selected)
    }

    /// Install the authoritative Workspace snapshot.
    ///
    /// Returns `false` for stale responses from another Workspace.
    pub fn install_workspace_snapshot(
        &mut self,
        workspace_id: &str,
        snapshot: WorkspaceSnapshot,
    ) -> bool {
        if self.active_workspace_id.as_deref() != Some(workspace_id)
            || snapshot.workspace.id != workspace_id
        {
            return false;
        }
        if let Some(workspace) = self
            .workspaces
            .iter_mut()
            .find(|workspace| workspace.id == workspace_id)
        {
            workspace.name.clone_from(&snapshot.workspace.name);
            workspace.kind = snapshot.workspace.kind;
            workspace
                .color_hex
                .clone_from(&snapshot.workspace.color_hex);
            workspace.version = snapshot.workspace.version;
            workspace.role = snapshot.actor_role;
            if !snapshot.workspace.created_at.is_empty() {
                workspace
                    .created_at
                    .clone_from(&snapshot.workspace.created_at);
            }
            if !snapshot.workspace.updated_at.is_empty() {
                workspace
                    .updated_at
                    .clone_from(&snapshot.workspace.updated_at);
            }
        }
        self.workspace_snapshot = Some(snapshot);
        if self.loading_workspace_id.as_deref() == Some(workspace_id) {
            self.loading_workspace_id = None;
        }
        true
    }

    /// Mark an explicit project switch and remove the old project projection.
    pub fn begin_project_load(&mut self, project_id: &str) -> Result<(), WorkspaceStateError> {
        let Some(workspace_id) = self.active_workspace_id.as_deref() else {
            return Err(WorkspaceStateError::NoActiveWorkspace);
        };
        let Some(project) = self
            .projects
            .iter()
            .find(|project| project.id == project_id && project.belongs_to(workspace_id))
        else {
            return Err(WorkspaceStateError::ProjectNotInWorkspace(
                project_id.to_owned(),
            ));
        };
        self.selected_project_id = Some(project.id.clone());
        self.project_snapshot = None;
        self.loading_project_id = Some(project.id.clone());
        Ok(())
    }

    /// Install a project snapshot only when it matches the active scope.
    ///
    /// Returns `Ok(false)` for a stale Workspace response. A mismatched
    /// `project.workspace_id` is rejected as a cross-Workspace leak.
    pub fn install_project_snapshot(
        &mut self,
        workspace_id: &str,
        snapshot: Snapshot,
    ) -> Result<bool, WorkspaceStateError> {
        if self.active_workspace_id.as_deref() != Some(workspace_id) {
            return Ok(false);
        }
        let Some(selected) = self.selected_project_id.as_deref() else {
            return Err(WorkspaceStateError::NoSelectedProject);
        };
        if !snapshot.project.id.is_empty() && snapshot.project.id != selected {
            self.project_snapshot = None;
            self.loading_project_id = None;
            return Err(WorkspaceStateError::ProjectMismatch {
                expected: selected.to_owned(),
                received: snapshot.project.id,
            });
        }
        if snapshot
            .project
            .workspace_id
            .as_deref()
            .is_some_and(|project_workspace| project_workspace != workspace_id)
        {
            self.project_snapshot = None;
            self.loading_project_id = None;
            return Err(WorkspaceStateError::ProjectWorkspaceMismatch {
                workspace_id: workspace_id.to_owned(),
                project_workspace_id: snapshot.project.workspace_id.unwrap_or_default(),
            });
        }
        self.project_snapshot = Some(snapshot);
        self.loading_project_id = None;
        Ok(true)
    }

    /// Clear the active project snapshot and finish any pending project load.
    pub fn clear_project_snapshot(&mut self) {
        self.project_snapshot = None;
        self.loading_project_id = None;
    }

    /// Fall back to the pinned personal Workspace after a permission failure.
    pub fn fallback_to_personal(&mut self) -> Option<String> {
        let fallback = self.personal_workspace_id();
        if fallback != self.active_workspace_id {
            self.clear_content();
            self.active_workspace_id.clone_from(&fallback);
            self.loading_workspace_id.clone_from(&fallback);
        } else {
            self.clear_content();
        }
        fallback
    }

    /// Remove all project/task/editor projections while keeping the list.
    pub fn clear_content(&mut self) {
        self.projects.clear();
        self.selected_project_id = None;
        self.workspace_snapshot = None;
        self.project_snapshot = None;
        self.loading_workspace_id = None;
        self.loading_project_id = None;
    }

    /// Update a Workspace's name/color/version from a command result.
    pub fn apply_workspace_metadata(&mut self, workspace: &WorkspaceSummary) {
        if let Some(existing) = self
            .workspaces
            .iter_mut()
            .find(|candidate| candidate.id == workspace.id)
        {
            existing.name.clone_from(&workspace.name);
            existing.kind = workspace.kind;
            existing.color_hex.clone_from(&workspace.color_hex);
            existing.version = workspace.version;
        }
    }

    fn has_workspace(&self, workspace_id: &str) -> bool {
        self.workspaces
            .iter()
            .any(|workspace| workspace.id == workspace_id)
    }

    fn personal_workspace_id(&self) -> Option<String> {
        self.workspaces
            .iter()
            .find(|workspace| workspace.kind == crate::model::WorkspaceKind::Personal)
            .map(|workspace| workspace.id.clone())
    }
}

fn normalize_workspace_list(list: WorkspaceList) -> Vec<WorkspaceSummary> {
    WorkspaceList::normalized(list.workspaces, Vec::new()).workspaces
}

/// Typed Workspace command accepted by `execute_workspace_command_json`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum WorkspaceCommand {
    /// Create a new team Workspace.
    Create {
        /// Normalized name.
        name: String,
        /// Normalized `#RRGGBB` color.
        color_hex: String,
    },
    /// Update name and/or color.
    Update {
        /// Optional normalized name.
        name: Option<String>,
        /// Optional normalized color.
        color_hex: Option<String>,
    },
    /// Add a member or change an existing member's role.
    UpsertMember {
        /// Target existing active user.
        user_id: String,
        /// New role.
        role: WorkspaceRole,
    },
    /// Remove a member.
    RemoveMember {
        /// Target user.
        user_id: String,
    },
}

/// Produce a client-generated Workspace UUID for `create_workspace`.
pub fn new_workspace_id() -> String {
    Uuid::new_v4().to_string()
}

/// Validate and trim a Workspace name.
pub fn normalize_workspace_name(value: &str) -> Result<String, String> {
    let trimmed = value.trim();
    let count = trimmed.chars().count();
    if !(1..=MAX_WORKSPACE_NAME_CHARS).contains(&count) {
        return Err(format!(
            "工作区名称必须为 1–{MAX_WORKSPACE_NAME_CHARS} 个字符"
        ));
    }
    Ok(trimmed.to_owned())
}

/// Validate and normalize a `#RRGGBB` color.
pub fn normalize_workspace_color_hex(value: &str) -> Result<String, String> {
    let trimmed = value.trim();
    let Some(hex) = trimmed.strip_prefix('#') else {
        return Err("颜色必须为 #RRGGBB".to_owned());
    };
    if hex.len() != 6 || !hex.bytes().all(|byte| byte.is_ascii_hexdigit()) {
        return Err("颜色必须为 #RRGGBB".to_owned());
    }
    Ok(format!("#{}", hex.to_ascii_uppercase()))
}

/// Build strict snake_case Workspace command JSON.
pub fn build_workspace_command_json(
    ids: &CommandIds,
    workspace_id: &str,
    expected_workspace_version: Option<u64>,
    command: WorkspaceCommand,
) -> Result<String, String> {
    if workspace_id.trim().is_empty() {
        return Err("workspace_id 不能为空".to_owned());
    }
    let mut object = serde_json::Map::new();
    object.insert("client_id".to_owned(), json!(ids.client_id));
    object.insert("command_id".to_owned(), json!(ids.command_id));
    object.insert("workspace_id".to_owned(), json!(workspace_id));
    match command {
        WorkspaceCommand::Create { name, color_hex } => {
            if !matches!(expected_workspace_version, None | Some(0)) {
                return Err("创建工作区时不能提供非零版本".to_owned());
            }
            let name = normalize_workspace_name(&name)?;
            let color_hex = normalize_workspace_color_hex(&color_hex)?;
            object.insert(
                "command".to_owned(),
                json!({
                    "type": "create_workspace",
                    "value": {"name": name, "color_hex": color_hex}
                }),
            );
        }
        WorkspaceCommand::Update { name, color_hex } => {
            require_version(expected_workspace_version, "更新工作区")?;
            if name.is_none() && color_hex.is_none() {
                return Err("没有需要保存的工作区更改".to_owned());
            }
            let mut value = serde_json::Map::new();
            if let Some(name) = name {
                value.insert("name".to_owned(), json!(normalize_workspace_name(&name)?));
            }
            if let Some(color_hex) = color_hex {
                value.insert(
                    "color_hex".to_owned(),
                    json!(normalize_workspace_color_hex(&color_hex)?),
                );
            }
            object.insert(
                "expected_workspace_version".to_owned(),
                json!(expected_workspace_version.unwrap()),
            );
            object.insert(
                "command".to_owned(),
                json!({"type": "update_workspace", "value": Value::Object(value)}),
            );
        }
        WorkspaceCommand::UpsertMember { user_id, role } => {
            require_version(expected_workspace_version, "更新成员")?;
            let role = role
                .wire_name()
                .ok_or_else(|| "请选择有效的成员角色".to_owned())?;
            if user_id.trim().is_empty() {
                return Err("user_id 不能为空".to_owned());
            }
            object.insert(
                "expected_workspace_version".to_owned(),
                json!(expected_workspace_version.unwrap()),
            );
            object.insert(
                "command".to_owned(),
                json!({
                    "type": "upsert_workspace_member",
                    "value": {"user_id": user_id, "role": role}
                }),
            );
        }
        WorkspaceCommand::RemoveMember { user_id } => {
            require_version(expected_workspace_version, "移除成员")?;
            if user_id.trim().is_empty() {
                return Err("user_id 不能为空".to_owned());
            }
            object.insert(
                "expected_workspace_version".to_owned(),
                json!(expected_workspace_version.unwrap()),
            );
            object.insert(
                "command".to_owned(),
                json!({
                    "type": "remove_workspace_member",
                    "value": {"user_id": user_id}
                }),
            );
        }
    }
    serde_json::to_string(&Value::Object(object)).map_err(|error| error.to_string())
}

fn require_version(version: Option<u64>, operation: &str) -> Result<(), String> {
    if version.is_some_and(|version| version >= 1) {
        Ok(())
    } else {
        Err(format!("{operation}缺少有效的工作区版本，请刷新后重试"))
    }
}

/// Result returned by `execute_workspace_command`.
#[derive(Debug, Clone, Deserialize, PartialEq, Eq)]
pub struct WorkspaceCommandResult {
    /// Command identifier.
    #[serde(default)]
    pub command_id: String,
    /// Updated Workspace version.
    #[serde(default)]
    pub workspace_version: u64,
    /// Authoritative Workspace after the command.
    pub workspace: WorkspaceSummary,
    /// Returned member for upsert commands.
    #[serde(default)]
    pub member: Option<WorkspaceMember>,
    /// Removed user for remove commands.
    #[serde(default)]
    pub removed_user_id: Option<String>,
}

/// Operation used to choose a readable Chinese recovery message.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum WorkspaceOperation {
    CreateWorkspace,
    UpdateWorkspace,
    AddMember,
    ChangeMemberRole,
    RemoveMember,
    LoadWorkspace,
    LoadProjects,
    LoadProject,
    SearchMembers,
}

/// Structured Workspace error returned by FFI JSON.
#[derive(Debug, Clone, Deserialize, PartialEq, Eq)]
pub struct WorkspaceFailure {
    /// Stable machine-readable error code.
    #[serde(default = "default_error_code")]
    pub code: String,
    /// Bounded user-safe server message.
    #[serde(default)]
    pub message: String,
    /// Whether retrying may succeed.
    #[serde(default)]
    pub retryable: bool,
    /// Conflicting Workspace identifier.
    #[serde(default)]
    pub workspace_id: Option<String>,
    /// Current Workspace version on a conflict.
    #[serde(default)]
    pub current_workspace_version: Option<u64>,
}

impl WorkspaceFailure {
    /// Parse one FFI error JSON string with a visible fallback.
    pub fn parse(value: &str) -> Self {
        serde_json::from_str(value).unwrap_or_else(|_| Self {
            code: "protocol_error".to_owned(),
            message: value.to_owned(),
            retryable: false,
            workspace_id: None,
            current_workspace_version: None,
        })
    }

    /// Build a local state/transport error that is not a server response.
    pub fn local(code: &str, message: impl Into<String>, retryable: bool) -> Self {
        Self {
            code: code.to_owned(),
            message: message.into(),
            retryable,
            workspace_id: None,
            current_workspace_version: None,
        }
    }

    /// Whether this is an optimistic-concurrency conflict.
    pub fn is_conflict(&self) -> bool {
        self.code == "conflict"
    }

    /// Whether the server denied Workspace access.
    pub fn is_permission_denied(&self) -> bool {
        self.code == "permission_denied" || self.code == "unauthenticated"
    }

    /// Readable Chinese copy with an actionable recovery hint.
    pub fn readable(&self, operation: WorkspaceOperation) -> String {
        let server_message = self.message.trim().to_ascii_lowercase();
        match self.code.as_str() {
            "conflict" => match self.current_workspace_version {
                Some(version) => format!(
                    "工作区已被其他成员更新（当前版本 {version}）。已保留草稿，请核对最新内容后重试。"
                ),
                None => "工作区已被其他成员更新。已保留草稿，请刷新后重试。".to_owned(),
            },
            "permission_denied" => {
                "没有权限执行此操作。请确认你仍是该工作区的有效成员并具有所需角色。".to_owned()
            }
            "unauthenticated" => "登录已失效，请重新登录后重试。".to_owned(),
            "already_exists" => "该工作区已存在。请刷新工作区列表后重试。".to_owned(),
            "not_found" => "工作区或成员已不存在。请刷新后重试。".to_owned(),
            "invalid_argument" => format!("输入无效：{}。请修正后重试。", self.message.trim()),
            "failed_precondition" if server_message.contains("last workspace owner") => {
                "工作区必须至少保留一位所有者。请先指定另一位所有者，再重试。".to_owned()
            }
            "failed_precondition"
                if server_message.contains("active task assignment")
                    || server_message.contains("active task assignments") =>
            {
                "该成员仍有未完成的任务指派，无法移除。请先重新指派这些任务，再重试。".to_owned()
            }
            "failed_precondition" if operation == WorkspaceOperation::RemoveMember => {
                format!(
                    "服务器拒绝了移除操作：{}。请检查成员关系与任务指派后重试。",
                    self.message.trim()
                )
            }
            "failed_precondition" if operation == WorkspaceOperation::UpdateWorkspace
                || operation == WorkspaceOperation::ChangeMemberRole =>
            {
                format!(
                    "服务器拒绝了此操作：{}。请刷新工作区并核对角色后重试。",
                    self.message.trim()
                )
            }
            "failed_precondition" => "服务器前置条件未满足，请刷新后重试。".to_owned(),
            "unavailable" | "deadline_exceeded" | "cancelled" | "resource_exhausted" => {
                "服务器暂时无法响应，请稍后重试。".to_owned()
            }
            _ if self.message.trim().is_empty() => {
                format!("操作失败（{}），请刷新后重试。", self.code)
            }
            _ => format!(
                "操作失败（{}）：{}。请刷新后重试。",
                self.code,
                self.message.trim()
            ),
        }
    }
}

fn default_error_code() -> String {
    "protocol_error".to_owned()
}

/// Local Workspace state rejection.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum WorkspaceStateError {
    /// No personal Workspace was available.
    NoActiveWorkspace,
    /// A requested Workspace does not exist in the current list.
    UnknownWorkspace(String),
    /// A project response carried an outer Workspace mismatch.
    WorkspaceMismatch {
        /// Requested Workspace.
        requested: String,
        /// Workspace echoed by the server.
        received: String,
    },
    /// No project is selected.
    NoSelectedProject,
    /// A project is not part of the active Workspace list.
    ProjectNotInWorkspace(String),
    /// A project snapshot identity did not match the selected project.
    ProjectMismatch {
        /// Expected project.
        expected: String,
        /// Received project.
        received: String,
    },
    /// A project snapshot leaked into another Workspace.
    ProjectWorkspaceMismatch {
        /// Active Workspace.
        workspace_id: String,
        /// Project Workspace from the response.
        project_workspace_id: String,
    },
}

impl fmt::Display for WorkspaceStateError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::NoActiveWorkspace => write!(formatter, "没有可访问的工作区"),
            Self::UnknownWorkspace(id) => write!(formatter, "工作区 {id} 不存在或已无权访问"),
            Self::WorkspaceMismatch {
                requested,
                received,
            } => write!(
                formatter,
                "项目列表作用域不匹配：请求 {requested}，收到 {received}"
            ),
            Self::NoSelectedProject => write!(formatter, "当前工作区没有选中的项目"),
            Self::ProjectNotInWorkspace(id) => {
                write!(formatter, "项目 {id} 不属于当前工作区")
            }
            Self::ProjectMismatch { expected, received } => write!(
                formatter,
                "项目响应不匹配：期望 {expected}，收到 {received}"
            ),
            Self::ProjectWorkspaceMismatch {
                workspace_id,
                project_workspace_id,
            } => write!(
                formatter,
                "已拒绝跨工作区项目响应：当前 {workspace_id}，项目属于 {project_workspace_id}"
            ),
        }
    }
}

impl std::error::Error for WorkspaceStateError {}

/// Build a candidate-search request JSON.
pub fn member_search_command_json(
    workspace_id: &str,
    query: &str,
    limit: Option<u32>,
) -> Result<String, String> {
    let mut object = serde_json::Map::new();
    object.insert("workspace_id".to_owned(), json!(workspace_id));
    object.insert("query".to_owned(), json!(query));
    if let Some(limit) = limit {
        object.insert("limit".to_owned(), json!(limit));
    }
    serde_json::to_string(&Value::Object(object)).map_err(|error| error.to_string())
}

/// Build a sorted display-name/id candidate list for stable UI rendering.
pub fn sort_member_candidates(candidates: &mut [WorkspaceUser]) {
    candidates.sort_by(|left, right| {
        left.display_name
            .cmp(&right.display_name)
            .then_with(|| left.id.cmp(&right.id))
    });
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::{
        parse_workspace_list, parse_workspace_snapshot, Project, Status, Task, WorkspaceKind,
    };
    use crate::workspace_preferences::WorkspacePreferences;
    use std::path::PathBuf;

    fn workspace_list() -> WorkspaceList {
        parse_workspace_list(
            r##"{"workspaces":[
                {"id":"11111111-1111-4111-8111-111111111111","name":"Team A","kind":"team","color_hex":"#5E5CE6","version":3,"role":"admin"},
                {"id":"22222222-2222-4222-8222-222222222222","name":"个人空间","kind":"personal","color_hex":"#0A84FF","version":1,"role":"owner"}
            ]}"##,
        )
        .unwrap()
    }

    fn project(id: &str, workspace_id: Option<&str>) -> ProjectSummary {
        ProjectSummary {
            id: id.to_owned(),
            workspace_id: workspace_id.map(str::to_owned),
            name: format!("Project {id}"),
            time_zone: "UTC".to_owned(),
            current_revision: 1,
            role: Some(Role::Admin),
        }
    }

    fn snapshot(id: &str, workspace_id: Option<&str>) -> Snapshot {
        Snapshot {
            project: Project {
                id: id.to_owned(),
                workspace_id: workspace_id.map(str::to_owned),
                name: format!("Project {id}"),
                time_zone: "UTC".to_owned(),
                current_revision: 7,
            },
            members: Vec::new(),
            tasks: vec![Task {
                id: "t1".to_owned(),
                title: "Task".to_owned(),
                description_markdown: String::new(),
                status: Status::Todo,
                priority: crate::model::Priority::Low,
                assignee_ids: Vec::new(),
                planned_on: "2026-12-18".to_owned(),
                starts_on: None,
                due_on: None,
                tags: Vec::new(),
                version: 1,
                updated_at: String::new(),
                time_block: None,
                reminder_minutes_before: None,
                repeat_rule: None,
                travel_minutes_before: None,
            }],
        }
    }

    fn workspace_snapshot(workspace_id: &str, role: WorkspaceRole) -> WorkspaceSnapshot {
        workspace_snapshot_parse(&format!(
            r##"{{"schema_version":"1","workspace":{{"id":"{workspace_id}","name":"Team A","kind":"team","color_hex":"#5E5CE6","version":4}},"actor_role":"{}","users":[],"members":[]}}"##,
            role.wire_name().unwrap_or("guest")
        ))
    }

    fn workspace_snapshot_parse(json: &str) -> WorkspaceSnapshot {
        parse_workspace_snapshot(json).unwrap()
    }

    #[test]
    fn personal_is_default_and_invalid_saved_selection_falls_back() {
        let mut state = WorkspaceState::default();
        let selection = state.load_workspaces(
            parse_workspace_list(
                r#"{"workspaces":[
                    {"id":"11111111-1111-4111-8111-111111111111","name":"Team","kind":"team","role":"admin"},
                    {"id":"22222222-2222-4222-8222-222222222222","name":"个人空间","kind":"personal","role":"owner"}
                ]}"#,
            )
            .unwrap(),
            Some("33333333-3333-4333-8333-333333333333"),
        );
        assert_eq!(
            selection.workspace_id.as_deref(),
            Some("22222222-2222-4222-8222-222222222222")
        );
        assert!(selection.used_fallback);
        assert!(state.active_is_personal());

        let selection = state.load_workspaces(
            workspace_list(),
            Some("11111111-1111-4111-8111-111111111111"),
        );
        assert_eq!(
            selection.workspace_id.as_deref(),
            Some("11111111-1111-4111-8111-111111111111")
        );
        assert!(!selection.used_fallback);
    }

    #[test]
    fn workspace_switch_clears_old_projects_tasks_and_snapshots_atomically() {
        let team = "11111111-1111-4111-8111-111111111111";
        let personal = "22222222-2222-4222-8222-222222222222";
        let mut state = WorkspaceState::default();
        state.load_workspaces(workspace_list(), Some(team));
        state.install_workspace_snapshot(team, workspace_snapshot(team, WorkspaceRole::Admin));
        state
            .install_projects(
                team,
                WorkspaceProjects {
                    workspace_id: team.to_owned(),
                    projects: vec![project("p1", Some(team))],
                },
                None,
            )
            .unwrap();
        state
            .install_project_snapshot(team, snapshot("p1", Some(team)))
            .unwrap();
        assert!(state.project_snapshot().is_some());

        assert!(state.switch_workspace(personal).unwrap());
        assert_eq!(state.active_workspace_id(), Some(personal));
        assert!(state.projects().is_empty());
        assert_eq!(state.selected_project_id(), None);
        assert!(state.workspace_snapshot().is_none());
        assert!(state.project_snapshot().is_none());
        assert!(state.is_loading_workspace());
    }

    #[test]
    fn stale_workspace_loads_are_ignored_after_switch() {
        let team = "11111111-1111-4111-8111-111111111111";
        let personal = "22222222-2222-4222-8222-222222222222";
        let mut state = WorkspaceState::default();
        state.load_workspaces(workspace_list(), Some(team));
        state.switch_workspace(personal).unwrap();
        assert_eq!(
            state
                .install_projects(
                    team,
                    WorkspaceProjects {
                        workspace_id: team.to_owned(),
                        projects: vec![project("p1", Some(team))],
                    },
                    None,
                )
                .unwrap(),
            None
        );
        assert!(state.projects().is_empty());
        assert!(
            !state.install_workspace_snapshot(team, workspace_snapshot(team, WorkspaceRole::Admin))
        );
        assert!(state.workspace_snapshot().is_none());
    }

    #[test]
    fn project_snapshot_rejects_cross_workspace_leak_and_retains_legacy_rows() {
        let team = "11111111-1111-4111-8111-111111111111";
        let mut state = WorkspaceState::default();
        state.load_workspaces(workspace_list(), Some(team));
        state
            .install_projects(
                team,
                WorkspaceProjects {
                    workspace_id: team.to_owned(),
                    projects: vec![
                        project("legacy", None),
                        project("foreign", Some("other")),
                        project("p1", Some(team)),
                    ],
                },
                Some("p1"),
            )
            .unwrap();
        let ids: Vec<_> = state.projects().iter().map(|p| p.id.as_str()).collect();
        assert_eq!(ids, ["legacy", "p1"]);
        assert_eq!(state.selected_project_id(), Some("p1"));
        let error = state
            .install_project_snapshot(team, snapshot("p1", Some("other-workspace")))
            .unwrap_err();
        assert!(matches!(
            error,
            WorkspaceStateError::ProjectWorkspaceMismatch { .. }
        ));
        assert!(state.project_snapshot().is_none());
    }

    #[test]
    fn role_downgrade_clears_derived_context_until_reload() {
        let team = "11111111-1111-4111-8111-111111111111";
        let mut state = WorkspaceState::default();
        state.load_workspaces(workspace_list(), Some(team));
        state.install_workspace_snapshot(team, workspace_snapshot(team, WorkspaceRole::Admin));
        state
            .install_projects(
                team,
                WorkspaceProjects {
                    workspace_id: team.to_owned(),
                    projects: vec![project("p1", Some(team))],
                },
                None,
            )
            .unwrap();
        state
            .install_project_snapshot(team, snapshot("p1", Some(team)))
            .unwrap();
        let refreshed = parse_workspace_list(
            r#"{"workspaces":[{"id":"11111111-1111-4111-8111-111111111111","name":"Team A","kind":"team","role":"member"},{"id":"22222222-2222-4222-8222-222222222222","name":"个人空间","kind":"personal","role":"owner"}]}"#,
        )
        .unwrap();
        let result = state.reconcile_workspaces(refreshed);
        assert!(result.role_changed);
        assert!(result.reload_required);
        assert!(state.projects().is_empty());
        assert!(state.project_snapshot().is_none());
        assert!(state.workspace_snapshot().is_none());
    }

    #[test]
    fn revoked_workspace_falls_back_to_personal() {
        let team = "11111111-1111-4111-8111-111111111111";
        let personal = "22222222-2222-4222-8222-222222222222";
        let mut state = WorkspaceState::default();
        state.load_workspaces(workspace_list(), Some(team));
        state.install_workspace_snapshot(team, workspace_snapshot(team, WorkspaceRole::Admin));
        let refreshed = parse_workspace_list(
            r#"{"workspaces":[{"id":"22222222-2222-4222-8222-222222222222","name":"个人空间","kind":"personal","role":"owner"}]}"#,
        )
        .unwrap();
        let result = state.reconcile_workspaces(refreshed);
        assert!(result.switched);
        assert!(result.reload_required);
        assert_eq!(state.active_workspace_id(), Some(personal));
        assert!(state.project_snapshot().is_none());
    }

    #[test]
    fn command_builders_validate_and_emit_strict_snake_case_json() {
        let ids = CommandIds::next("cccccccc-cccc-4ccc-8ccc-cccccccccccc");
        let created = build_workspace_command_json(
            &ids,
            "11111111-1111-4111-8111-111111111111",
            None,
            WorkspaceCommand::Create {
                name: "  Acme  ".to_owned(),
                color_hex: "#5e5ce6".to_owned(),
            },
        )
        .unwrap();
        let value: Value = serde_json::from_str(&created).unwrap();
        assert_eq!(value["command"]["type"], "create_workspace");
        assert_eq!(value["command"]["value"]["name"], "Acme");
        assert_eq!(value["command"]["value"]["color_hex"], "#5E5CE6");
        assert!(value.get("expected_workspace_version").is_none());

        let update = build_workspace_command_json(
            &ids,
            "11111111-1111-4111-8111-111111111111",
            Some(4),
            WorkspaceCommand::Update {
                name: None,
                color_hex: Some("#30d158".to_owned()),
            },
        )
        .unwrap();
        let value: Value = serde_json::from_str(&update).unwrap();
        assert_eq!(value["expected_workspace_version"], 4);
        assert_eq!(value["command"]["type"], "update_workspace");
        assert_eq!(value["command"]["value"]["color_hex"], "#30D158");
        assert!(value["command"]["value"].get("name").is_none());

        assert!(build_workspace_command_json(
            &ids,
            "11111111-1111-4111-8111-111111111111",
            Some(0),
            WorkspaceCommand::Update {
                name: Some("Acme".to_owned()),
                color_hex: None,
            },
        )
        .is_err());
        assert!(build_workspace_command_json(
            &ids,
            "11111111-1111-4111-8111-111111111111",
            Some(1),
            WorkspaceCommand::Create {
                name: "Acme".to_owned(),
                color_hex: "#5E5CE6".to_owned(),
            },
        )
        .is_err());
        assert_eq!(
            normalize_workspace_name(&"a".repeat(120)).unwrap().len(),
            120
        );
        assert!(normalize_workspace_name(&"a".repeat(121)).is_err());
        assert!(normalize_workspace_color_hex("#12345").is_err());
    }

    #[test]
    fn command_result_and_conflict_fields_parse() {
        let value: WorkspaceCommandResult = serde_json::from_str(
            r##"{"command_id":"c","workspace_version":5,"workspace":{"id":"w","name":"Acme","kind":"team","color_hex":"#5E5CE6","version":5},"member":{"user_id":"u","role":"admin"}}"##,
        )
        .unwrap();
        assert_eq!(value.workspace_version, 5);
        assert_eq!(value.member.unwrap().role, WorkspaceRole::Admin);

        let failure = WorkspaceFailure::parse(
            r#"{"code":"conflict","message":"workspace version conflict","retryable":false,"workspace_id":"w","current_workspace_version":5}"#,
        );
        assert_eq!(failure.current_workspace_version, Some(5));
        assert!(failure
            .readable(WorkspaceOperation::UpdateWorkspace)
            .contains("当前版本 5"));
    }

    #[test]
    fn readable_errors_cover_last_owner_and_active_assignments() {
        let owner = WorkspaceFailure::parse(
            r#"{"code":"failed_precondition","message":"last workspace owner cannot be removed"}"#,
        );
        assert!(owner
            .readable(WorkspaceOperation::RemoveMember)
            .contains("至少保留一位所有者"));
        let assignments = WorkspaceFailure::parse(
            r#"{"code":"failed_precondition","message":"workspace member has active task assignments"}"#,
        );
        assert!(assignments
            .readable(WorkspaceOperation::RemoveMember)
            .contains("未完成的任务指派"));
        let denied = WorkspaceFailure::parse(r#"{"code":"permission_denied","message":"denied"}"#);
        assert!(denied
            .readable(WorkspaceOperation::UpdateWorkspace)
            .contains("没有权限"));
    }

    #[test]
    fn member_role_gates_are_presentation_only_and_reflect_role() {
        assert_eq!(WorkspaceRole::Owner.capability_label(), "可管理");
        assert_eq!(WorkspaceRole::Admin.capability_label(), "可管理");
        assert_eq!(WorkspaceRole::Member.capability_label(), "只读");
        assert_eq!(WorkspaceRole::Guest.capability_label(), "只读");
        assert!(WorkspaceRole::Owner.can_assign_role_for_ui(WorkspaceRole::Owner));
        assert!(WorkspaceRole::Admin.can_assign_role_for_ui(WorkspaceRole::Member));
        assert!(!WorkspaceRole::Admin.can_assign_role_for_ui(WorkspaceRole::Admin));
        assert!(!WorkspaceRole::Member.can_assign_role_for_ui(WorkspaceRole::Guest));
        assert!(!WorkspaceRole::Guest.can_manage_for_ui());
        assert_eq!(WorkspaceKind::Personal.rank(), 0);
    }

    #[test]
    fn workspace_preferences_are_isolated_by_actor() {
        let dir: PathBuf = std::env::temp_dir().join(format!("kshift-ws-test-{}", Uuid::new_v4()));
        let preferences = WorkspacePreferences::new(dir.clone());
        let actor_a = "aaaaaaaa-aaaa-4aaa-8aaa-aaaaaaaaaaaa";
        let actor_b = "bbbbbbbb-bbbb-4bbb-8bbb-bbbbbbbbbbbb";
        let team = "11111111-1111-4111-8111-111111111111";
        let project = "22222222-2222-4222-8222-222222222222";
        preferences.save_active_workspace(actor_a, team).unwrap();
        preferences
            .save_selected_project(actor_a, team, project)
            .unwrap();
        let loaded = preferences.load(actor_a);
        assert_eq!(loaded.active_workspace_id.as_deref(), Some(team));
        assert_eq!(
            loaded.selected_projects.get(team).map(String::as_str),
            Some(project)
        );
        assert_eq!(preferences.load(actor_b).active_workspace_id, None);
        let _ = std::fs::remove_dir_all(dir);
    }
}
