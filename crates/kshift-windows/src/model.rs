//! Snapshot and Workspace JSON projections shared with the macOS host.
//!
//! Field names match the `kshift-ffi` JSON projection, which is the
//! `kshift-domain` snapshot serialized with `snake_case` names.

use std::collections::BTreeMap;
use std::path::Path;

use serde::{Deserialize, Deserializer, Serialize};

/// One project snapshot returned by `kshift-ffi`.
#[derive(Debug, Clone, Deserialize)]
pub struct Snapshot {
    /// Project header.
    pub project: Project,
    /// Project members.
    #[serde(default)]
    pub members: Vec<Member>,
    /// Project tasks.
    #[serde(default)]
    pub tasks: Vec<Task>,
}

/// Project header fields used by the schedule.
#[derive(Debug, Clone, Deserialize)]
pub struct Project {
    /// Stable project identifier.
    #[serde(default)]
    pub id: String,
    /// Owning Workspace. Missing, null and empty values are legacy data.
    #[serde(default, deserialize_with = "deserialize_optional_nonempty_string")]
    pub workspace_id: Option<String>,
    /// Display name.
    pub name: String,
    /// IANA time zone. It decides natural dates on the server.
    #[serde(default)]
    pub time_zone: String,
    /// Current project revision.
    #[serde(default)]
    pub current_revision: u64,
}

/// One project row returned by Workspace-scoped project listing.
#[derive(Debug, Clone, Deserialize, PartialEq, Eq)]
pub struct ProjectSummary {
    /// Stable project identifier.
    #[serde(default)]
    pub id: String,
    /// Owning Workspace. Present as `None` for legacy servers.
    #[serde(default, deserialize_with = "deserialize_optional_nonempty_string")]
    pub workspace_id: Option<String>,
    /// Display name.
    #[serde(default)]
    pub name: String,
    /// IANA time zone.
    #[serde(default)]
    pub time_zone: String,
    /// Current project revision.
    #[serde(default)]
    pub current_revision: u64,
    /// Server-authoritative project role, or `None` for metadata-only rows.
    #[serde(default)]
    pub role: Option<Role>,
}

impl ProjectSummary {
    /// Build a project summary from a snapshot header.
    pub fn from_project(project: &Project, role: Option<Role>) -> Self {
        Self {
            id: project.id.clone(),
            workspace_id: project.workspace_id.clone(),
            name: project.name.clone(),
            time_zone: project.time_zone.clone(),
            current_revision: project.current_revision,
            role,
        }
    }

    /// Whether a legacy or current project row belongs to `workspace_id`.
    ///
    /// Legacy rows have no `workspace_id` and are retained; a non-empty value
    /// that disagrees with the requested Workspace is rejected.
    pub fn belongs_to(&self, workspace_id: &str) -> bool {
        self.workspace_id
            .as_deref()
            .is_none_or(|candidate| candidate == workspace_id)
    }

    /// Human-readable project role, including the server metadata-only state.
    pub fn role_label(&self) -> &'static str {
        match self.role {
            Some(role) => role.label(),
            None => "未加入项目",
        }
    }
}

/// One project member.
#[derive(Debug, Clone, Deserialize)]
pub struct Member {
    /// Stable user identifier.
    pub user_id: String,
    /// Display name.
    pub display_name: String,
    /// Project role.
    #[serde(default)]
    pub role: Role,
}

/// Project role. Defaults to `viewer` when the field is absent.
#[derive(Debug, Clone, Copy, Default, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum Role {
    /// Read-only member.
    #[default]
    Viewer,
    /// Member who can edit tasks.
    Editor,
    /// Member who can manage the project.
    Admin,
}

impl Role {
    /// Short label for the schedule row.
    pub fn label(self) -> &'static str {
        match self {
            Self::Viewer => "只读",
            Self::Editor => "编辑",
            Self::Admin => "管理",
        }
    }
}

/// Workspace kind returned by Workspace list and snapshot projections.
#[derive(Debug, Clone, Copy, Default, Serialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum WorkspaceKind {
    /// The caller's default personal Workspace.
    Personal,
    /// A collaborative team Workspace.
    Team,
    /// Missing or unrecognized kind; never treated as the personal default.
    #[default]
    Unknown,
}

impl WorkspaceKind {
    /// Stable sort rank: personal Workspaces are always first.
    pub fn rank(self) -> u8 {
        match self {
            Self::Personal => 0,
            Self::Team => 1,
            Self::Unknown => 2,
        }
    }

    /// Short, non-color semantic label.
    pub fn label(self) -> &'static str {
        match self {
            Self::Personal => "个人",
            Self::Team => "团队",
            Self::Unknown => "未知类型",
        }
    }
}

/// Workspace role returned by the server for the authenticated actor.
#[derive(Debug, Clone, Copy, Default, Serialize, PartialEq, Eq)]
#[serde(rename_all = "snake_case")]
pub enum WorkspaceRole {
    /// Workspace owner.
    Owner,
    /// Workspace administrator.
    Admin,
    /// Regular Workspace member.
    Member,
    /// Read-only Workspace guest.
    Guest,
    /// Missing or unrecognized role. Never treated as writable.
    #[default]
    Unknown,
}

impl WorkspaceRole {
    /// Chinese label used by the Windows UI.
    pub fn label(self) -> &'static str {
        match self {
            Self::Owner => "所有者",
            Self::Admin => "管理员",
            Self::Member => "成员",
            Self::Guest => "访客",
            Self::Unknown => "未知角色",
        }
    }

    /// Textual capability label. This is presentation copy, not authorization.
    pub fn capability_label(self) -> &'static str {
        match self {
            Self::Owner | Self::Admin => "可管理",
            Self::Member | Self::Guest | Self::Unknown => "只读",
        }
    }

    /// Semantic description for the switcher and roles.
    pub fn semantic_label(self) -> &'static str {
        match self {
            Self::Owner => "所有者 · 可管理",
            Self::Admin => "管理员 · 可管理",
            Self::Member => "成员 · 只读",
            Self::Guest => "访客 · 只读",
            Self::Unknown => "未知角色 · 只读",
        }
    }

    /// Wire value accepted by the strict Workspace command JSON.
    pub fn wire_name(self) -> Option<&'static str> {
        match self {
            Self::Owner => Some("owner"),
            Self::Admin => Some("admin"),
            Self::Member => Some("member"),
            Self::Guest => Some("guest"),
            Self::Unknown => None,
        }
    }

    /// Presentation gate only. The server always authorizes every write.
    pub fn can_manage_for_ui(self) -> bool {
        matches!(self, Self::Owner | Self::Admin)
    }

    /// Whether the UI may offer Workspace configuration editing.
    pub fn can_edit_general_for_ui(self) -> bool {
        self.can_manage_for_ui()
    }

    /// Whether the UI may offer member add/change/remove controls.
    pub fn can_manage_members_for_ui(self) -> bool {
        self.can_manage_for_ui()
    }

    /// Whether the UI may show the authoritative member directory.
    pub fn can_view_members_for_ui(self) -> bool {
        self.can_manage_for_ui()
    }

    /// Presentation gate for role choices. The server rechecks this rule.
    pub fn can_assign_role_for_ui(self, target_role: WorkspaceRole) -> bool {
        match self {
            Self::Owner => target_role != Self::Unknown,
            Self::Admin => matches!(target_role, Self::Member | Self::Guest),
            Self::Member | Self::Guest | Self::Unknown => false,
        }
    }

    /// Presentation gate for removing an existing member.
    pub fn can_remove_member_for_ui(self, target_role: WorkspaceRole) -> bool {
        match self {
            Self::Owner => target_role != Self::Unknown,
            Self::Admin => matches!(target_role, Self::Member | Self::Guest),
            Self::Member | Self::Guest | Self::Unknown => false,
        }
    }
}

impl<'de> Deserialize<'de> for WorkspaceKind {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: Deserializer<'de>,
    {
        let value = String::deserialize(deserializer)?;
        Ok(match value.trim().to_ascii_lowercase().as_str() {
            "personal" | "workspace_kind_personal" => Self::Personal,
            "team" | "workspace_kind_team" => Self::Team,
            _ => Self::Unknown,
        })
    }
}

impl<'de> Deserialize<'de> for WorkspaceRole {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: Deserializer<'de>,
    {
        let value = String::deserialize(deserializer)?;
        Ok(match value.trim().to_ascii_lowercase().as_str() {
            "owner" | "workspace_role_owner" => Self::Owner,
            "admin" | "workspace_role_admin" => Self::Admin,
            "member" | "workspace_role_member" => Self::Member,
            "guest" | "workspace_role_guest" => Self::Guest,
            _ => Self::Unknown,
        })
    }
}

/// One Workspace row flattened with the caller's server-authoritative role.
#[derive(Debug, Clone, Deserialize, PartialEq, Eq)]
pub struct WorkspaceSummary {
    /// Stable Workspace identifier.
    #[serde(default, alias = "workspace_id")]
    pub id: String,
    /// Display name.
    #[serde(default)]
    pub name: String,
    /// Personal or team.
    #[serde(default)]
    pub kind: WorkspaceKind,
    /// Canonical server color, when supplied.
    #[serde(default)]
    pub color_hex: String,
    /// Server Workspace version.
    #[serde(default)]
    pub version: u64,
    /// Caller's authoritative Workspace role.
    #[serde(default)]
    pub role: WorkspaceRole,
    /// Creation timestamp.
    #[serde(default)]
    pub created_at: String,
    /// Last update timestamp.
    #[serde(default)]
    pub updated_at: String,
}

impl WorkspaceSummary {
    /// Parse a `#RRGGBB` color without treating malformed data as a crash.
    pub fn color_rgb(&self) -> Option<u32> {
        parse_hex_color(&self.color_hex)
    }

    /// Non-color semantic description used in menus and accessibility values.
    pub fn semantic_label(&self) -> String {
        format!("{} · {}", self.kind.label(), self.role.semantic_label())
    }
}

/// One Workspace access row used by legacy list projections.
#[derive(Debug, Clone, Deserialize, PartialEq, Eq)]
pub struct WorkspaceAccess {
    /// Workspace identifier.
    #[serde(default, alias = "id")]
    pub workspace_id: String,
    /// Authoritative role for the workspace.
    #[serde(default)]
    pub role: WorkspaceRole,
}

/// Workspace list projection returned by `list_workspaces`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct WorkspaceList {
    /// Workspaces sorted with personal first, then stable team order.
    pub workspaces: Vec<WorkspaceSummary>,
}

impl WorkspaceList {
    /// Normalize a list: fill roles from access rows, de-duplicate and sort.
    pub fn normalized(workspaces: Vec<WorkspaceSummary>, access: Vec<WorkspaceAccess>) -> Self {
        let access_by_workspace: BTreeMap<_, _> = access
            .into_iter()
            .filter(|item| !item.workspace_id.is_empty())
            .map(|item| (item.workspace_id, item.role))
            .collect();
        let mut by_id: BTreeMap<String, WorkspaceSummary> = BTreeMap::new();
        for mut workspace in workspaces {
            if workspace.id.is_empty() {
                continue;
            }
            if workspace.role == WorkspaceRole::Unknown {
                if let Some(role) = access_by_workspace.get(&workspace.id) {
                    workspace.role = *role;
                }
            }
            match by_id.get(&workspace.id) {
                Some(existing)
                    if existing.role != WorkspaceRole::Unknown
                        || workspace.role == WorkspaceRole::Unknown => {}
                _ => {
                    by_id.insert(workspace.id.clone(), workspace);
                }
            }
        }
        let mut workspaces: Vec<_> = by_id.into_values().collect();
        workspaces.sort_by(|left, right| {
            left.kind
                .rank()
                .cmp(&right.kind.rank())
                .then_with(|| left.name.cmp(&right.name))
                .then_with(|| left.id.cmp(&right.id))
        });
        Self { workspaces }
    }
}

#[derive(Deserialize)]
#[serde(untagged)]
enum WorkspaceListWire {
    Envelope {
        workspaces: Vec<WorkspaceSummary>,
        #[serde(default)]
        access: Vec<WorkspaceAccess>,
    },
    Bare(Vec<WorkspaceSummary>),
}

impl<'de> Deserialize<'de> for WorkspaceList {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: Deserializer<'de>,
    {
        match WorkspaceListWire::deserialize(deserializer)? {
            WorkspaceListWire::Envelope { workspaces, access } => {
                Ok(Self::normalized(workspaces, access))
            }
            WorkspaceListWire::Bare(workspaces) => Ok(Self::normalized(workspaces, Vec::new())),
        }
    }
}

/// One active user returned by a Workspace snapshot or candidate search.
#[derive(Debug, Clone, Deserialize, PartialEq, Eq)]
pub struct WorkspaceUser {
    /// Stable user identifier.
    #[serde(default, alias = "user_id")]
    pub id: String,
    /// Display name.
    #[serde(default)]
    pub display_name: String,
}

/// One Workspace membership entry.
#[derive(Debug, Clone, Deserialize, PartialEq, Eq)]
pub struct WorkspaceMember {
    /// Stable user identifier.
    #[serde(default, alias = "id")]
    pub user_id: String,
    /// Display name when the projection joins it, otherwise empty.
    #[serde(default)]
    pub display_name: String,
    /// Server-authoritative Workspace role.
    #[serde(default, alias = "workspace_role")]
    pub role: WorkspaceRole,
    /// Optional nested user shape accepted for compatibility.
    #[serde(default)]
    pub user: Option<WorkspaceUser>,
}

impl WorkspaceMember {
    fn normalize(&mut self) {
        if let Some(user) = &self.user {
            if self.user_id.is_empty() {
                self.user_id.clone_from(&user.id);
            }
            if self.display_name.is_empty() {
                self.display_name.clone_from(&user.display_name);
            }
        }
    }
}

/// Current Workspace snapshot with the server-authoritative actor role.
#[derive(Debug, Clone, Deserialize, PartialEq, Eq)]
pub struct WorkspaceSnapshot {
    /// Snapshot schema version.
    #[serde(default)]
    pub schema_version: String,
    /// Current Workspace metadata.
    pub workspace: WorkspaceSummary,
    /// Authoritative role of the authenticated actor.
    #[serde(default, alias = "role")]
    pub actor_role: WorkspaceRole,
    /// Full user directory for owner/admin; empty otherwise.
    #[serde(default)]
    pub users: Vec<WorkspaceUser>,
    /// Full member list for owner/admin; empty otherwise.
    #[serde(default)]
    pub members: Vec<WorkspaceMember>,
    /// Snapshot generation timestamp.
    #[serde(default)]
    pub generated_at: String,
}

impl WorkspaceSnapshot {
    /// Normalize compatibility fields after deserialization.
    pub fn normalized(mut self) -> Self {
        if self.actor_role == WorkspaceRole::Unknown {
            self.actor_role = self.workspace.role;
        }
        if self.workspace.role == WorkspaceRole::Unknown {
            self.workspace.role = self.actor_role;
        }
        for member in &mut self.members {
            member.normalize();
        }
        self
    }

    /// Whether the UI should display a member directory or the hidden notice.
    pub fn member_directory_visible(&self) -> bool {
        self.actor_role.can_view_members_for_ui()
    }

    /// Join the snapshot's `users` and `members` projections for display.
    ///
    /// Member/guest snapshots return an empty directory regardless of any
    /// accidental extra payload; authorization remains server-side.
    pub fn directory_members(&self) -> Vec<WorkspaceMember> {
        if !self.member_directory_visible() {
            return Vec::new();
        }
        let users: BTreeMap<&str, &str> = self
            .users
            .iter()
            .map(|user| (user.id.as_str(), user.display_name.as_str()))
            .collect();
        let mut by_user: BTreeMap<String, WorkspaceMember> = BTreeMap::new();
        for mut member in self.members.clone() {
            member.normalize();
            if member.user_id.is_empty() {
                continue;
            }
            if member.display_name.is_empty() {
                if let Some(display_name) = users.get(member.user_id.as_str()) {
                    member.display_name = (*display_name).to_owned();
                }
            }
            by_user.entry(member.user_id.clone()).or_insert(member);
        }
        let mut members: Vec<_> = by_user.into_values().collect();
        members.sort_by(|left, right| {
            left.display_name
                .cmp(&right.display_name)
                .then_with(|| left.user_id.cmp(&right.user_id))
        });
        members
    }
}

/// Workspace-scoped project list projection.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct WorkspaceProjects {
    /// Requested Workspace identity.
    pub workspace_id: String,
    /// Projects visible in the requested Workspace.
    pub projects: Vec<ProjectSummary>,
}

#[derive(Deserialize)]
#[serde(untagged)]
enum WorkspaceProjectsWire {
    Envelope {
        #[serde(default)]
        workspace_id: String,
        #[serde(default)]
        projects: Vec<ProjectSummary>,
    },
    Bare(Vec<ProjectSummary>),
}

impl<'de> Deserialize<'de> for WorkspaceProjects {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: Deserializer<'de>,
    {
        match WorkspaceProjectsWire::deserialize(deserializer)? {
            WorkspaceProjectsWire::Envelope {
                workspace_id,
                projects,
            } => Ok(Self {
                workspace_id,
                projects,
            }),
            WorkspaceProjectsWire::Bare(projects) => Ok(Self {
                workspace_id: String::new(),
                projects,
            }),
        }
    }
}

/// Bounded member-candidate search projection.
#[derive(Debug, Clone, Deserialize, PartialEq, Eq)]
pub struct WorkspaceMemberCandidates {
    /// Active users that are not yet members of the Workspace.
    #[serde(default)]
    pub candidates: Vec<WorkspaceUser>,
}

/// Optional wall-clock block anchored to the task's planned natural date.
#[derive(Debug, Clone, Copy, Deserialize, PartialEq, Eq)]
pub struct TaskTimeBlock {
    /// Minutes since project-local midnight.
    pub start_minute: u32,
    /// Duration in minutes.
    pub duration_minutes: u32,
}

/// One task.
#[derive(Debug, Clone, Deserialize)]
pub struct Task {
    /// Stable task identifier.
    pub id: String,
    /// Title.
    pub title: String,
    /// Markdown description. The skeleton does not render it.
    #[serde(default)]
    pub description_markdown: String,
    /// Task status.
    pub status: Status,
    /// Task priority.
    pub priority: Priority,
    /// Assignees. A task can have zero or more.
    #[serde(default)]
    pub assignee_ids: Vec<String>,
    /// Planned natural date in `YYYY-MM-DD`.
    pub planned_on: String,
    /// Optional start date in `YYYY-MM-DD`.
    #[serde(default)]
    pub starts_on: Option<String>,
    /// Optional due date in `YYYY-MM-DD`.
    #[serde(default)]
    pub due_on: Option<String>,
    /// Tags.
    #[serde(default)]
    pub tags: Vec<String>,
    /// Entity version.
    #[serde(default)]
    pub version: u64,
    /// Last update, as projected by FFI (UTC RFC 3339).
    #[serde(default)]
    pub updated_at: String,
    /// Optional timed block; absent means all-day/untimed.
    #[serde(default)]
    pub time_block: Option<TaskTimeBlock>,
    /// Optional reminder offset in minutes before task start.
    #[serde(default)]
    pub reminder_minutes_before: Option<u16>,
    /// Optional repeat rule: daily, weekly, monthly, or yearly.
    #[serde(default)]
    pub repeat_rule: Option<String>,
    /// Optional travel buffer in minutes before task start.
    #[serde(default)]
    pub travel_minutes_before: Option<u16>,
}

/// Task status.
#[derive(Debug, Clone, Copy, Deserialize, PartialEq, Eq, PartialOrd, Ord)]
#[serde(rename_all = "snake_case")]
pub enum Status {
    /// Not started.
    Todo,
    /// In progress.
    InProgress,
    /// Blocked.
    Blocked,
    /// Done.
    Done,
}

impl Status {
    /// Chinese label aligned with the macOS host.
    pub fn label(self) -> &'static str {
        match self {
            Self::Todo => "待处理",
            Self::InProgress => "进行中",
            Self::Blocked => "受阻",
            Self::Done => "已完成",
        }
    }
}

/// Task priority.
#[derive(Debug, Clone, Copy, Deserialize, PartialEq, Eq, PartialOrd, Ord)]
#[serde(rename_all = "snake_case")]
pub enum Priority {
    /// P3.
    Low,
    /// P2.
    Medium,
    /// P1.
    High,
    /// P0.
    Urgent,
}

impl Priority {
    /// Badge text aligned with the macOS host.
    pub fn badge(self) -> &'static str {
        match self {
            Self::Urgent => "P0",
            Self::High => "P1",
            Self::Medium => "P2",
            Self::Low => "P3",
        }
    }
}

fn deserialize_optional_nonempty_string<'de, D>(deserializer: D) -> Result<Option<String>, D::Error>
where
    D: Deserializer<'de>,
{
    let value = Option::<String>::deserialize(deserializer)?;
    Ok(value.and_then(|value| {
        let trimmed = value.trim();
        (!trimmed.is_empty()).then(|| trimmed.to_owned())
    }))
}

fn parse_hex_color(value: &str) -> Option<u32> {
    let value = value.trim();
    let hex = value.strip_prefix('#')?;
    if hex.len() != 6 || !hex.bytes().all(|byte| byte.is_ascii_hexdigit()) {
        return None;
    }
    u32::from_str_radix(hex, 16).ok()
}

/// Parse one snapshot JSON string.
pub fn parse(json: &str) -> Result<Snapshot, serde_json::Error> {
    serde_json::from_str(json)
}

/// Read and parse one snapshot JSON file.
pub fn load(path: impl AsRef<Path>) -> Result<Snapshot, String> {
    let path = path.as_ref();
    let text = std::fs::read_to_string(path)
        .map_err(|error| format!("read {}: {error}", path.display()))?;
    parse(&text).map_err(|error| format!("parse {}: {error}", path.display()))
}

/// Parse one Workspace list JSON string.
pub fn parse_workspace_list(json: &str) -> Result<WorkspaceList, serde_json::Error> {
    serde_json::from_str(json)
}

/// Parse one current Workspace snapshot JSON string.
pub fn parse_workspace_snapshot(json: &str) -> Result<WorkspaceSnapshot, serde_json::Error> {
    serde_json::from_str::<WorkspaceSnapshot>(json).map(WorkspaceSnapshot::normalized)
}

/// Parse one Workspace project list JSON string.
pub fn parse_workspace_projects(json: &str) -> Result<WorkspaceProjects, serde_json::Error> {
    serde_json::from_str(json)
}

/// Parse one member-candidate search response.
pub fn parse_member_candidates(json: &str) -> Result<WorkspaceMemberCandidates, serde_json::Error> {
    serde_json::from_str(json)
}

/// Parse a strict Workspace command result.
pub fn parse_workspace_command_result(
    json: &str,
) -> Result<crate::workspace::WorkspaceCommandResult, serde_json::Error> {
    serde_json::from_str(json)
}

#[cfg(test)]
mod tests {
    use super::*;

    const MINIMAL: &str = r#"{
        "project": {"name": "Launch Room", "current_revision": 12},
        "members": [
            {"user_id": "u1", "display_name": "Mia Chen", "role": "editor"}
        ],
        "tasks": [
            {
                "id": "t1",
                "title": "Ship brief",
                "status": "in_progress",
                "priority": "urgent",
                "assignee_ids": ["u1"],
                "planned_on": "2026-11-23"
            }
        ]
    }"#;

    #[test]
    fn parses_the_ffi_projection() {
        let snapshot = parse(MINIMAL).expect("snapshot parses");
        assert_eq!(snapshot.project.name, "Launch Room");
        assert_eq!(snapshot.project.current_revision, 12);
        assert_eq!(snapshot.project.workspace_id, None);
        assert_eq!(snapshot.members.len(), 1);
        assert_eq!(snapshot.members[0].role, Role::Editor);
        assert_eq!(snapshot.tasks.len(), 1);
        assert_eq!(snapshot.tasks[0].status, Status::InProgress);
        assert_eq!(snapshot.tasks[0].priority, Priority::Urgent);
        assert_eq!(snapshot.tasks[0].assignee_ids, ["u1".to_owned()]);
        assert_eq!(snapshot.tasks[0].time_block, None);
    }

    #[test]
    fn parses_optional_time_block_and_keeps_old_projection_compatible() {
        let snapshot = parse(
            r#"{
            "project": {"name": "Launch Room", "current_revision": 12},
            "tasks": [{
                "id": "t1",
                "title": "Timed",
                "status": "todo",
                "priority": "medium",
                "planned_on": "2026-12-19",
                "time_block": {"start_minute": 540, "duration_minutes": 90}
            }]
        }"#,
        )
        .expect("snapshot parses");
        assert_eq!(
            snapshot.tasks[0].time_block,
            Some(TaskTimeBlock {
                start_minute: 540,
                duration_minutes: 90
            })
        );
    }

    #[test]
    fn missing_optional_fields_use_defaults() {
        let json = r#"{"project": {"name": "Empty"}}"#;
        let snapshot = parse(json).expect("snapshot parses");
        assert!(snapshot.members.is_empty());
        assert!(snapshot.tasks.is_empty());
        assert_eq!(snapshot.project.current_revision, 0);
    }

    #[test]
    fn project_workspace_id_accepts_missing_empty_and_nonempty_values() {
        for (json, expected) in [
            (r#"{"project":{"name":"P"}}"#, None),
            (r#"{"project":{"name":"P","workspace_id":""}}"#, None),
            (r#"{"project":{"name":"P","workspace_id":null}}"#, None),
            (
                r#"{"project":{"name":"P","workspace_id":"ws-1"}}"#,
                Some("ws-1".to_owned()),
            ),
        ] {
            let snapshot = parse(json).expect("snapshot parses");
            assert_eq!(snapshot.project.workspace_id, expected);
        }
        let summaries: WorkspaceProjects = serde_json::from_str(
            r#"{"workspace_id":"ws-1","projects":[
                {"id":"p1","workspace_id":"","name":"Legacy Empty"},
                {"id":"p2","name":"Legacy Missing"},
                {"id":"p3","workspace_id":"ws-1","name":"Scoped","role":"editor"}
            ]}"#,
        )
        .expect("projects parse");
        assert_eq!(summaries.projects[0].workspace_id, None);
        assert_eq!(summaries.projects[1].workspace_id, None);
        assert_eq!(summaries.projects[2].workspace_id.as_deref(), Some("ws-1"));
        assert_eq!(summaries.projects[2].role, Some(Role::Editor));
    }

    #[test]
    fn workspace_list_flattens_access_and_pins_personal_first() {
        let list = parse_workspace_list(
            r##"{
                "workspaces": [
                    {"id":"team-b","name":"Beta","kind":"team","color_hex":"#5E5CE6","version":2},
                    {"id":"team-a","name":"Alpha","kind":"team","color_hex":"#30D158","version":3,"role":"admin"},
                    {"id":"personal","name":"个人空间","kind":"personal","color_hex":"#0A84FF","version":1}
                ],
                "access": [
                    {"workspace_id":"team-b","role":"member"},
                    {"workspace_id":"personal","role":"owner"}
                ]
            }"##,
        )
        .expect("workspace list parses");
        let ids: Vec<_> = list.workspaces.iter().map(|w| w.id.as_str()).collect();
        assert_eq!(ids, ["personal", "team-a", "team-b"]);
        assert_eq!(list.workspaces[0].role, WorkspaceRole::Owner);
        assert_eq!(list.workspaces[1].role, WorkspaceRole::Admin);
        assert_eq!(list.workspaces[2].role, WorkspaceRole::Member);
    }

    #[test]
    fn workspace_roles_accept_compatibility_aliases() {
        let list: WorkspaceList = serde_json::from_str(
            r#"{"workspaces":[
                {"id":"w1","name":"W1","kind":"WORKSPACE_KIND_TEAM","role":"WORKSPACE_ROLE_OWNER"},
                {"id":"w2","name":"W2","role":"ADMIN"},
                {"workspace_id":"w3","name":"W3","role":"unexpected"}
            ]}"#,
        )
        .expect("compat list parses");
        assert_eq!(list.workspaces[0].kind, WorkspaceKind::Team);
        assert_eq!(list.workspaces[0].role, WorkspaceRole::Owner);
        assert_eq!(list.workspaces[1].role, WorkspaceRole::Admin);
        assert_eq!(list.workspaces[2].role, WorkspaceRole::Unknown);
    }

    #[test]
    fn workspace_snapshot_joins_users_members_and_falls_back_actor_role() {
        let snapshot = parse_workspace_snapshot(
            r##"{
                "schema_version":"1",
                "workspace":{"id":"w1","name":"Acme","kind":"team","color_hex":"#5E5CE6","version":4,"role":"owner"},
                "users":[{"id":"u1","display_name":"Mia Chen"}],
                "members":[{"user_id":"u1","role":"member"},{"user":{"id":"u2","display_name":"Noah Li"},"role":"admin"}]
            }"##,
        )
        .expect("snapshot parses");
        assert_eq!(snapshot.actor_role, WorkspaceRole::Owner);
        let directory = snapshot.directory_members();
        assert_eq!(directory.len(), 2);
        assert_eq!(directory[0].display_name, "Mia Chen");
        assert_eq!(directory[1].display_name, "Noah Li");
    }

    #[test]
    fn member_and_guest_snapshots_hide_the_member_directory() {
        for role in [WorkspaceRole::Member, WorkspaceRole::Guest] {
            let json = format!(
                r##"{{"workspace":{{"id":"w","name":"Acme","kind":"team","color_hex":"#5E5CE6","version":2}},"actor_role":"{}","users":[{{"id":"u1","display_name":"Mia"}}],"members":[{{"user_id":"u1","role":"owner"}}]}}"##,
                role.wire_name().unwrap()
            );
            let snapshot = parse_workspace_snapshot(&json).expect("snapshot parses");
            assert!(!snapshot.member_directory_visible());
            assert!(snapshot.directory_members().is_empty());
        }
    }

    #[test]
    fn role_defaults_to_viewer() {
        let json = r#"{"project":{"name":"P"},"members":[{"user_id":"u","display_name":"U"}]}"#;
        let snapshot = parse(json).expect("snapshot parses");
        assert_eq!(snapshot.members[0].role, Role::Viewer);
    }

    #[test]
    fn labels_match_the_macos_host() {
        assert_eq!(Status::Todo.label(), "待处理");
        assert_eq!(Status::InProgress.label(), "进行中");
        assert_eq!(Status::Blocked.label(), "受阻");
        assert_eq!(Status::Done.label(), "已完成");
        assert_eq!(Priority::Urgent.badge(), "P0");
        assert_eq!(Priority::High.badge(), "P1");
        assert_eq!(Priority::Medium.badge(), "P2");
        assert_eq!(Priority::Low.badge(), "P3");
        assert_eq!(WorkspaceRole::Owner.label(), "所有者");
        assert_eq!(WorkspaceRole::Admin.label(), "管理员");
        assert_eq!(WorkspaceRole::Member.label(), "成员");
        assert_eq!(WorkspaceRole::Guest.label(), "访客");
        assert_eq!(WorkspaceRole::Unknown.capability_label(), "只读");
    }
}
