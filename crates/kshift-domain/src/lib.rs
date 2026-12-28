//! Pure Kshift business types and invariants. This crate performs no I/O.

pub mod github_write;
pub mod integration;
pub mod schedule;

use std::str::FromStr;

use chrono::{DateTime, Days, Months, NaiveDate, Utc};
use chrono_tz::Tz;
use serde::{Deserialize, Serialize};
use thiserror::Error;
use uuid::Uuid;

pub const SCHEMA_VERSION: u32 = 3;
pub const WORKSPACE_SNAPSHOT_SCHEMA_VERSION: u32 = 1;
pub const MAX_PROJECT_NAME_CHARS: usize = 120;
pub const MAX_WORKSPACE_NAME_CHARS: usize = 120;
pub const DEFAULT_WORKSPACE_MEMBER_SEARCH_LIMIT: u32 = 20;
pub const MAX_WORKSPACE_MEMBER_SEARCH_LIMIT: u32 = 50;
pub const MAX_WORKSPACE_MEMBER_SEARCH_QUERY_CHARS: usize = 200;
pub const WORKSPACE_INVITE_LIFETIME_DAYS: i64 = 7;
pub const MAX_WORKSPACE_INVITE_LINK_ID_BYTES: usize = 128;
pub const MAX_WORKSPACE_INVITE_TOKEN_BYTES: usize = 4_096;
pub const MAX_WORKSPACE_INVITE_URL_BYTES: usize = 4_096;
pub const MAX_TIME_ZONE_CHARS: usize = 64;
pub const MAX_TASK_TITLE_CHARS: usize = 200;
pub const MAX_TASK_DESCRIPTION_CHARS: usize = 20_000;
pub const MAX_ASSIGNEES: usize = 20;
pub const MAX_TAGS: usize = 30;
pub const MAX_TAG_CHARS: usize = 32;
pub const MAX_DEPENDENCIES: usize = 50;
pub const MAX_BATCH_MUTATIONS: usize = 100;

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ProjectRole {
    Viewer,
    Editor,
    Admin,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum WorkspaceKind {
    Personal,
    Team,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum WorkspaceRole {
    Owner,
    Admin,
    Member,
    Guest,
}

impl WorkspaceRole {
    pub fn can_manage_workspace(self) -> bool {
        matches!(self, Self::Owner | Self::Admin)
    }

    pub fn can_manage_members(self) -> bool {
        matches!(self, Self::Owner | Self::Admin)
    }

    pub fn can_read_all_project_metadata(self) -> bool {
        matches!(self, Self::Owner | Self::Admin)
    }
}

impl ProjectRole {
    pub fn can_read(self) -> bool {
        true
    }

    pub fn can_write(self) -> bool {
        matches!(self, Self::Editor | Self::Admin)
    }

    pub fn can_manage_members(self) -> bool {
        matches!(self, Self::Admin)
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum TaskStatus {
    Todo,
    InProgress,
    Blocked,
    Done,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum TaskPriority {
    None,
    Low,
    Medium,
    High,
    Urgent,
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct Project {
    pub id: Uuid,
    pub name: String,
    pub time_zone: String,
    pub current_revision: u64,
    pub created_at: DateTime<Utc>,
    pub updated_at: DateTime<Utc>,
    /// Workspace that owns this project. Absent for old servers/cached data.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub workspace_id: Option<Uuid>,
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct Workspace {
    pub id: Uuid,
    pub name: String,
    pub kind: WorkspaceKind,
    pub color_hex: String,
    pub version: u64,
    pub created_at: DateTime<Utc>,
    pub updated_at: DateTime<Utc>,
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct WorkspaceMember {
    pub user_id: Uuid,
    pub role: WorkspaceRole,
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct WorkspaceAccess {
    pub workspace_id: Uuid,
    pub role: WorkspaceRole,
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct ProjectAccess {
    pub project_id: Uuid,
    pub role: Option<ProjectRole>,
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct WorkspaceUser {
    pub id: Uuid,
    pub display_name: String,
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct WorkspaceSnapshot {
    pub schema_version: u32,
    pub workspace: Workspace,
    pub actor_role: WorkspaceRole,
    pub users: Vec<WorkspaceUser>,
    pub members: Vec<WorkspaceMember>,
    pub generated_at: DateTime<Utc>,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum WorkspaceInviteStatus {
    Pending,
    Accepted,
    Revoked,
    Expired,
}

impl WorkspaceInviteStatus {
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Pending => "pending",
            Self::Accepted => "accepted",
            Self::Revoked => "revoked",
            Self::Expired => "expired",
        }
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum WorkspaceInviteErrorCode {
    NotFound,
    Expired,
    Revoked,
    AlreadyAccepted,
    RoleForbidden,
    WorkspaceNotFound,
}

impl WorkspaceInviteErrorCode {
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::NotFound => "not_found",
            Self::Expired => "expired",
            Self::Revoked => "revoked",
            Self::AlreadyAccepted => "already_accepted",
            Self::RoleForbidden => "role_forbidden",
            Self::WorkspaceNotFound => "workspace_not_found",
        }
    }
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct WorkspaceInviteLink {
    pub id: String,
    pub workspace_id: Uuid,
    pub role: WorkspaceRole,
    pub status: WorkspaceInviteStatus,
    pub created_by: Uuid,
    pub created_at: DateTime<Utc>,
    pub expires_at: DateTime<Utc>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub revoked_at: Option<DateTime<Utc>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub accepted_at: Option<DateTime<Utc>>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub accepted_by: Option<Uuid>,
}

impl WorkspaceInviteLink {
    pub fn validate(&self) -> Result<(), DomainError> {
        validate_invite_link_id(&self.id)?;
        if self.workspace_id.is_nil() {
            return Err(validation("workspace invite workspace_id must not be nil"));
        }
        if self.created_by.is_nil() {
            return Err(validation("workspace invite created_by must not be nil"));
        }
        if self.expires_at <= self.created_at {
            return Err(validation(
                "workspace invite expires_at must be after created_at",
            ));
        }
        if self.accepted_by.is_some_and(|value| value.is_nil()) {
            return Err(validation(
                "workspace invite accepted_by must not be nil when present",
            ));
        }
        Ok(())
    }
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct WorkspaceInviteCreateRequest {
    pub client_id: Uuid,
    pub command_id: Uuid,
    pub workspace_id: Uuid,
    pub expected_workspace_version: u64,
    pub role: WorkspaceRole,
}

impl WorkspaceInviteCreateRequest {
    pub fn validate(&self) -> Result<(), DomainError> {
        validate_invite_idempotency(self.client_id, self.command_id)?;
        if self.workspace_id.is_nil() {
            return Err(validation(
                "create_workspace_invite_link workspace_id must not be nil",
            ));
        }
        if self.expected_workspace_version == 0 {
            return Err(validation(
                "create_workspace_invite_link requires a nonzero expected_workspace_version",
            ));
        }
        Ok(())
    }
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct WorkspaceInviteRevokeRequest {
    pub client_id: Uuid,
    pub command_id: Uuid,
    pub workspace_id: Uuid,
    pub invite_link_id: String,
    pub expected_workspace_version: u64,
}

impl WorkspaceInviteRevokeRequest {
    pub fn validate(&self) -> Result<(), DomainError> {
        validate_invite_idempotency(self.client_id, self.command_id)?;
        if self.workspace_id.is_nil() {
            return Err(validation(
                "revoke_workspace_invite_link workspace_id must not be nil",
            ));
        }
        validate_invite_link_id(&self.invite_link_id)?;
        if self.expected_workspace_version == 0 {
            return Err(validation(
                "revoke_workspace_invite_link requires a nonzero expected_workspace_version",
            ));
        }
        Ok(())
    }
}

#[derive(Clone, Eq, PartialEq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct WorkspaceInviteAcceptRequest {
    pub client_id: Uuid,
    pub command_id: Uuid,
    pub invite_token: String,
}

impl std::fmt::Debug for WorkspaceInviteAcceptRequest {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        formatter
            .debug_struct("WorkspaceInviteAcceptRequest")
            .field("client_id", &self.client_id)
            .field("command_id", &self.command_id)
            .field("invite_token", &"<redacted>")
            .finish()
    }
}

impl WorkspaceInviteAcceptRequest {
    pub fn validate(&self) -> Result<(), DomainError> {
        validate_invite_idempotency(self.client_id, self.command_id)?;
        validate_invite_token(&self.invite_token)
    }
}

#[derive(Clone, Eq, PartialEq, Serialize, Deserialize)]
pub struct WorkspaceInviteCreateResult {
    pub invite: WorkspaceInviteLink,
    pub invite_url: String,
    pub workspace_version: u64,
}

impl std::fmt::Debug for WorkspaceInviteCreateResult {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        formatter
            .debug_struct("WorkspaceInviteCreateResult")
            .field("invite", &self.invite)
            .field("invite_url", &"<redacted>")
            .field("workspace_version", &self.workspace_version)
            .finish()
    }
}

impl WorkspaceInviteCreateResult {
    pub fn validate(&self) -> Result<(), DomainError> {
        self.invite.validate()?;
        if self.workspace_version == 0 {
            return Err(validation(
                "workspace invite create result requires a nonzero workspace_version",
            ));
        }
        if self.invite.status != WorkspaceInviteStatus::Pending {
            return Err(validation(
                "newly created workspace invite must have pending status",
            ));
        }
        if self.invite.expires_at - self.invite.created_at
            != chrono::Duration::days(WORKSPACE_INVITE_LIFETIME_DAYS)
        {
            return Err(validation(
                "workspace invite must expire exactly 7 days after creation",
            ));
        }
        validate_invite_url(&self.invite_url)
    }
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct WorkspaceInviteRevokeResult {
    pub invite: WorkspaceInviteLink,
    pub workspace_version: u64,
}

impl WorkspaceInviteRevokeResult {
    pub fn validate(&self) -> Result<(), DomainError> {
        self.invite.validate()?;
        if self.workspace_version == 0 {
            return Err(validation(
                "workspace invite revoke result requires a nonzero workspace_version",
            ));
        }
        Ok(())
    }
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct WorkspaceInviteAcceptResult {
    pub workspace_id: Uuid,
    pub workspace: Workspace,
    pub member: WorkspaceMember,
    pub invite_link_id: String,
    pub workspace_version: u64,
}

impl WorkspaceInviteAcceptResult {
    pub fn validate(&self) -> Result<(), DomainError> {
        if self.workspace_id.is_nil() || self.workspace.id != self.workspace_id {
            return Err(validation(
                "workspace invite accept result workspace does not match workspace_id",
            ));
        }
        if self.workspace_version == 0 || self.workspace_version != self.workspace.version {
            return Err(validation(
                "workspace invite accept result version does not match workspace",
            ));
        }
        if self.member.user_id.is_nil() {
            return Err(validation(
                "workspace invite accept result member user_id must not be nil",
            ));
        }
        validate_invite_link_id(&self.invite_link_id)
    }
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct ProjectMember {
    pub user_id: Uuid,
    pub display_name: String,
    pub role: ProjectRole,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct TaskTimeBlock {
    pub start_minute: u16,
    pub duration_minutes: u16,
}

impl TaskTimeBlock {
    pub fn end_minute(self) -> u16 {
        self.start_minute + self.duration_minutes
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum TaskRepeatUnit {
    Day,
    Week,
    Month,
    Year,
}

impl TaskRepeatUnit {
    pub const fn as_str(self) -> &'static str {
        match self {
            Self::Day => "day",
            Self::Week => "week",
            Self::Month => "month",
            Self::Year => "year",
        }
    }

    pub fn parse(value: &str) -> Option<Self> {
        match value {
            "day" => Some(Self::Day),
            "week" => Some(Self::Week),
            "month" => Some(Self::Month),
            "year" => Some(Self::Year),
            _ => None,
        }
    }
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum TaskRepeatRule {
    Daily,
    Weekly,
    Monthly,
    Yearly,
    Every { interval: u16, unit: TaskRepeatUnit },
}

impl TaskRepeatRule {
    const MIN_CUSTOM_INTERVAL: u16 = 1;
    const MAX_CUSTOM_INTERVAL: u16 = 99;

    fn preset(unit: TaskRepeatUnit) -> Self {
        match unit {
            TaskRepeatUnit::Day => Self::Daily,
            TaskRepeatUnit::Week => Self::Weekly,
            TaskRepeatUnit::Month => Self::Monthly,
            TaskRepeatUnit::Year => Self::Yearly,
        }
    }

    /// Stable wire value. `every:1:*` normalizes to the matching preset.
    pub fn wire_value(self) -> String {
        match self {
            Self::Daily => "daily".to_owned(),
            Self::Weekly => "weekly".to_owned(),
            Self::Monthly => "monthly".to_owned(),
            Self::Yearly => "yearly".to_owned(),
            Self::Every { interval, unit } => {
                format!("every:{interval}:{}", unit.as_str())
            }
        }
    }

    pub fn parse(value: &str) -> Option<Self> {
        match value {
            "daily" => Some(Self::Daily),
            "weekly" => Some(Self::Weekly),
            "monthly" => Some(Self::Monthly),
            "yearly" => Some(Self::Yearly),
            _ => {
                let mut parts = value.split(':');
                if parts.next()? != "every" {
                    return None;
                }
                let interval_text = parts.next()?;
                if interval_text.is_empty()
                    || interval_text.starts_with('0')
                    || !interval_text.bytes().all(|byte| byte.is_ascii_digit())
                {
                    return None;
                }
                let interval = interval_text.parse::<u16>().ok()?;
                let unit = TaskRepeatUnit::parse(parts.next()?)?;
                if parts.next().is_some()
                    || !(Self::MIN_CUSTOM_INTERVAL..=Self::MAX_CUSTOM_INTERVAL).contains(&interval)
                {
                    return None;
                }
                if interval == 1 {
                    Some(Self::preset(unit))
                } else {
                    Some(Self::Every { interval, unit })
                }
            }
        }
    }

    /// Advance one natural date by this recurrence rule.
    ///
    /// Monthly and yearly rules clamp to the last valid day in the target
    /// month (for example Jan 31 -> Feb 28/29 and Feb 29 -> Feb 28).
    pub fn advance(self, date: NaiveDate) -> Option<NaiveDate> {
        match self {
            Self::Daily => Self::advance_by(date, 1, TaskRepeatUnit::Day),
            Self::Weekly => Self::advance_by(date, 1, TaskRepeatUnit::Week),
            Self::Monthly => Self::advance_by(date, 1, TaskRepeatUnit::Month),
            Self::Yearly => Self::advance_by(date, 1, TaskRepeatUnit::Year),
            Self::Every { interval, unit } => Self::advance_by(date, interval, unit),
        }
    }

    fn advance_by(date: NaiveDate, interval: u16, unit: TaskRepeatUnit) -> Option<NaiveDate> {
        match unit {
            TaskRepeatUnit::Day => date.checked_add_days(Days::new(u64::from(interval))),
            TaskRepeatUnit::Week => date.checked_add_days(Days::new(u64::from(interval) * 7)),
            TaskRepeatUnit::Month => date.checked_add_months(Months::new(u32::from(interval))),
            TaskRepeatUnit::Year => date.checked_add_months(Months::new(u32::from(interval) * 12)),
        }
    }
}

impl Serialize for TaskRepeatRule {
    fn serialize<S>(&self, serializer: S) -> Result<S::Ok, S::Error>
    where
        S: serde::Serializer,
    {
        serializer.serialize_str(&self.wire_value())
    }
}

impl<'de> Deserialize<'de> for TaskRepeatRule {
    fn deserialize<D>(deserializer: D) -> Result<Self, D::Error>
    where
        D: serde::Deserializer<'de>,
    {
        let value = String::deserialize(deserializer)?;
        Self::parse(&value).ok_or_else(|| {
            serde::de::Error::custom(
                "repeat_rule must be daily, weekly, monthly, yearly, or every:N:(day|week|month|year)",
            )
        })
    }
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct Task {
    pub id: Uuid,
    pub project_id: Uuid,
    pub title: String,
    pub description_markdown: String,
    pub status: TaskStatus,
    pub priority: TaskPriority,
    pub assignee_ids: Vec<Uuid>,
    pub planned_on: NaiveDate,
    pub starts_on: Option<NaiveDate>,
    pub due_on: Option<NaiveDate>,
    pub tags: Vec<String>,
    pub parent_task_id: Option<Uuid>,
    pub dependency_task_ids: Vec<Uuid>,
    pub version: u64,
    pub created_by: Uuid,
    pub updated_by: Uuid,
    pub created_at: DateTime<Utc>,
    pub updated_at: DateTime<Utc>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub time_block: Option<TaskTimeBlock>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub reminder_minutes_before: Option<u16>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub repeat_rule: Option<TaskRepeatRule>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub travel_minutes_before: Option<u16>,
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct ProjectSnapshot {
    pub project: Project,
    pub members: Vec<ProjectMember>,
    pub tasks: Vec<Task>,
    pub audit: Vec<ProjectAuditEntry>,
    pub generated_at: DateTime<Utc>,
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct ProjectAuditEntry {
    pub id: Uuid,
    pub revision: Option<u64>,
    pub action: String,
    pub summary: String,
    pub task_id: Option<Uuid>,
    pub actor_id: Uuid,
    pub occurred_at: DateTime<Utc>,
}

#[derive(Clone, Debug, Default, Eq, PartialEq)]
pub enum Maybe<T> {
    #[default]
    Unset,
    Null,
    Value(T),
}

#[derive(Clone, Debug, Default, Eq, PartialEq)]
pub struct TaskPatch {
    pub title: Maybe<String>,
    pub description_markdown: Maybe<String>,
    pub status: Maybe<TaskStatus>,
    pub priority: Maybe<TaskPriority>,
    pub assignee_ids: Maybe<Vec<Uuid>>,
    pub planned_on: Maybe<NaiveDate>,
    pub starts_on: Maybe<Option<NaiveDate>>,
    pub due_on: Maybe<Option<NaiveDate>>,
    pub tags: Maybe<Vec<String>>,
    pub parent_task_id: Maybe<Option<Uuid>>,
    pub dependency_task_ids: Maybe<Vec<Uuid>>,
    pub time_block: Maybe<Option<TaskTimeBlock>>,
    pub reminder_minutes_before: Maybe<Option<u16>>,
    pub repeat_rule: Maybe<Option<TaskRepeatRule>>,
    pub travel_minutes_before: Maybe<Option<u16>>,
}

impl TaskPatch {
    pub fn is_empty(&self) -> bool {
        matches!(self.title, Maybe::Unset)
            && matches!(self.description_markdown, Maybe::Unset)
            && matches!(self.status, Maybe::Unset)
            && matches!(self.priority, Maybe::Unset)
            && matches!(self.assignee_ids, Maybe::Unset)
            && matches!(self.planned_on, Maybe::Unset)
            && matches!(self.starts_on, Maybe::Unset)
            && matches!(self.due_on, Maybe::Unset)
            && matches!(self.tags, Maybe::Unset)
            && matches!(self.parent_task_id, Maybe::Unset)
            && matches!(self.dependency_task_ids, Maybe::Unset)
            && matches!(self.time_block, Maybe::Unset)
            && matches!(self.reminder_minutes_before, Maybe::Unset)
            && matches!(self.repeat_rule, Maybe::Unset)
            && matches!(self.travel_minutes_before, Maybe::Unset)
    }
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub enum Command {
    CreateProject {
        name: String,
        time_zone: String,
        workspace_id: Option<Uuid>,
    },
    AddProjectMember {
        user_id: Uuid,
        role: ProjectRole,
    },
    CreateTask {
        task_id: Uuid,
        title: String,
        description_markdown: String,
        status: TaskStatus,
        priority: TaskPriority,
        assignee_ids: Vec<Uuid>,
        planned_on: NaiveDate,
        starts_on: Option<NaiveDate>,
        due_on: Option<NaiveDate>,
        tags: Vec<String>,
        parent_task_id: Option<Uuid>,
        dependency_task_ids: Vec<Uuid>,
        time_block: Option<TaskTimeBlock>,
        reminder_minutes_before: Option<u16>,
        repeat_rule: Option<TaskRepeatRule>,
        travel_minutes_before: Option<u16>,
    },
    UpdateTask {
        task_id: Uuid,
        expected_entity_version: u64,
        patch: TaskPatch,
    },
    DeleteTask {
        task_id: Uuid,
        expected_entity_version: u64,
    },
    BatchUpdateTasks {
        mutations: Vec<TaskMutation>,
    },
}

impl Command {
    pub fn name(&self) -> &'static str {
        match self {
            Self::CreateProject { .. } => "create_project",
            Self::AddProjectMember { .. } => "add_project_member",
            Self::CreateTask { .. } => "create_task",
            Self::UpdateTask { .. } => "update_task",
            Self::DeleteTask { .. } => "delete_task",
            Self::BatchUpdateTasks { .. } => "batch_update_tasks",
        }
    }
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub struct CommandEnvelope {
    pub client_id: Uuid,
    pub command_id: Uuid,
    pub project_id: Uuid,
    pub expected_revision: Option<u64>,
    pub command: Command,
}

impl CommandEnvelope {
    pub fn validate(&self) -> Result<(), DomainError> {
        match &self.command {
            Command::CreateProject {
                name,
                time_zone,
                workspace_id,
            } => {
                if !matches!(self.expected_revision, None | Some(0)) {
                    return Err(validation(
                        "create_project expected_project_revision must be absent or 0",
                    ));
                }
                if workspace_id.as_ref() == Some(&Uuid::nil()) {
                    return Err(validation("workspace_id must not be nil"));
                }
                validate_project_name(name)?;
                validate_time_zone(time_zone)
            }
            Command::AddProjectMember { .. } => {
                require_project_revision(self.expected_revision, "add_project_member")
            }
            Command::CreateTask {
                task_id,
                title,
                description_markdown,
                assignee_ids,
                planned_on,
                starts_on,
                due_on,
                tags,
                parent_task_id,
                dependency_task_ids,
                time_block,
                reminder_minutes_before,
                travel_minutes_before,
                ..
            } => {
                require_project_revision(self.expected_revision, "create_task")?;
                validate_task_title(title)?;
                validate_description(description_markdown)?;
                validate_finite_date(*planned_on, starts_on, due_on)?;
                validate_collection_invariants(
                    task_id,
                    assignee_ids,
                    tags,
                    parent_task_id,
                    dependency_task_ids,
                )?;
                if let Some(block) = time_block {
                    validate_task_time_block(block)?;
                }
                if let Some(minutes) = reminder_minutes_before {
                    validate_task_reminder_minutes(*minutes)?;
                }
                if let Some(minutes) = travel_minutes_before {
                    validate_task_travel_minutes(*minutes)?;
                }
                Ok(())
            }
            Command::UpdateTask {
                expected_entity_version,
                patch,
                ..
            } => {
                validate_optional_project_revision(self.expected_revision, "update_task")?;
                if *expected_entity_version == 0 {
                    return Err(validation("update_task entity version must be nonzero"));
                }
                if patch.is_empty() {
                    return Err(validation(
                        "update_task patch must contain at least one field",
                    ));
                }
                validate_patch(patch)
            }
            Command::DeleteTask {
                expected_entity_version,
                ..
            } => {
                validate_optional_project_revision(self.expected_revision, "delete_task")?;
                if *expected_entity_version == 0 {
                    return Err(validation("delete_task entity version must be nonzero"));
                }
                Ok(())
            }
            Command::BatchUpdateTasks { mutations } => {
                require_project_revision(self.expected_revision, "batch_update_tasks")?;
                validate_batch_mutations(mutations)
            }
        }?;

        if self.project_id.is_nil() {
            return Err(validation("project_id must not be nil"));
        }
        if self.client_id.is_nil() {
            return Err(validation("client_id must not be nil"));
        }
        if self.command_id.is_nil() {
            return Err(validation("command_id must not be nil"));
        }
        Ok(())
    }
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", content = "value", rename_all = "snake_case")]
pub enum WorkspaceCommand {
    CreateWorkspace {
        name: String,
        color_hex: String,
    },
    UpdateWorkspace {
        #[serde(default, skip_serializing_if = "Option::is_none")]
        name: Option<String>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        color_hex: Option<String>,
    },
    UpsertWorkspaceMember {
        user_id: Uuid,
        role: WorkspaceRole,
    },
    RemoveWorkspaceMember {
        user_id: Uuid,
    },
}

impl WorkspaceCommand {
    pub fn name(&self) -> &'static str {
        match self {
            Self::CreateWorkspace { .. } => "create_workspace",
            Self::UpdateWorkspace { .. } => "update_workspace",
            Self::UpsertWorkspaceMember { .. } => "upsert_workspace_member",
            Self::RemoveWorkspaceMember { .. } => "remove_workspace_member",
        }
    }
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct WorkspaceCommandEnvelope {
    pub client_id: Uuid,
    pub command_id: Uuid,
    pub workspace_id: Uuid,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub expected_workspace_version: Option<u64>,
    pub command: WorkspaceCommand,
}

impl WorkspaceCommandEnvelope {
    pub fn normalized(&self) -> Result<Self, DomainError> {
        if self.client_id.is_nil() {
            return Err(validation("client_id must not be nil"));
        }
        if self.command_id.is_nil() {
            return Err(validation("command_id must not be nil"));
        }
        if self.workspace_id.is_nil() {
            return Err(validation("workspace_id must not be nil"));
        }
        let (expected_workspace_version, command) = match &self.command {
            WorkspaceCommand::CreateWorkspace { name, color_hex } => {
                if !matches!(self.expected_workspace_version, None | Some(0)) {
                    return Err(validation(
                        "create_workspace expected_workspace_version must be absent or 0",
                    ));
                }
                let name = normalize_workspace_name(name)?;
                let color_hex = normalize_workspace_color_hex(color_hex)?;
                (None, WorkspaceCommand::CreateWorkspace { name, color_hex })
            }
            WorkspaceCommand::UpdateWorkspace { name, color_hex } => {
                require_workspace_version(self.expected_workspace_version, "update_workspace")?;
                if name.is_none() && color_hex.is_none() {
                    return Err(validation(
                        "update_workspace must contain at least one field",
                    ));
                }
                let name = name.as_deref().map(normalize_workspace_name).transpose()?;
                let color_hex = color_hex
                    .as_deref()
                    .map(normalize_workspace_color_hex)
                    .transpose()?;
                (
                    self.expected_workspace_version,
                    WorkspaceCommand::UpdateWorkspace { name, color_hex },
                )
            }
            WorkspaceCommand::UpsertWorkspaceMember { user_id, role } => {
                require_workspace_version(
                    self.expected_workspace_version,
                    "upsert_workspace_member",
                )?;
                if user_id.is_nil() {
                    return Err(validation("user_id must not be nil"));
                }
                (
                    self.expected_workspace_version,
                    WorkspaceCommand::UpsertWorkspaceMember {
                        user_id: *user_id,
                        role: *role,
                    },
                )
            }
            WorkspaceCommand::RemoveWorkspaceMember { user_id } => {
                require_workspace_version(
                    self.expected_workspace_version,
                    "remove_workspace_member",
                )?;
                if user_id.is_nil() {
                    return Err(validation("user_id must not be nil"));
                }
                (
                    self.expected_workspace_version,
                    WorkspaceCommand::RemoveWorkspaceMember { user_id: *user_id },
                )
            }
        };
        Ok(Self {
            client_id: self.client_id,
            command_id: self.command_id,
            workspace_id: self.workspace_id,
            expected_workspace_version,
            command,
        })
    }

    pub fn validate(&self) -> Result<(), DomainError> {
        self.normalized().map(|_| ())
    }
}

#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct WorkspaceCommandResult {
    pub command_id: Uuid,
    pub workspace_version: u64,
    pub workspace: Workspace,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub member: Option<WorkspaceMember>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub removed_user_id: Option<Uuid>,
}

fn require_workspace_version(value: Option<u64>, command: &str) -> Result<(), DomainError> {
    match value {
        Some(version) if version >= 1 => Ok(()),
        _ => Err(validation(format!(
            "{command} requires a nonzero expected_workspace_version"
        ))),
    }
}

pub fn normalize_workspace_name(value: &str) -> Result<String, DomainError> {
    let trimmed = value.trim();
    if trimmed.is_empty() {
        return Err(validation("workspace name must not be empty"));
    }
    if trimmed.chars().count() > MAX_WORKSPACE_NAME_CHARS {
        return Err(validation(format!(
            "workspace name exceeds {MAX_WORKSPACE_NAME_CHARS} characters"
        )));
    }
    Ok(trimmed.to_owned())
}

fn validate_invite_idempotency(client_id: Uuid, command_id: Uuid) -> Result<(), DomainError> {
    if client_id.is_nil() {
        return Err(validation("client_id must not be nil"));
    }
    if command_id.is_nil() {
        return Err(validation("command_id must not be nil"));
    }
    Ok(())
}

fn validate_invite_link_id(value: &str) -> Result<(), DomainError> {
    if value.is_empty() {
        return Err(validation("invite_link_id must not be empty"));
    }
    if value.len() > MAX_WORKSPACE_INVITE_LINK_ID_BYTES || value.chars().any(char::is_control) {
        return Err(validation("invite_link_id is invalid"));
    }
    Ok(())
}

fn validate_invite_token(value: &str) -> Result<(), DomainError> {
    if value.is_empty() {
        return Err(validation("invite_token must not be empty"));
    }
    if value.len() > MAX_WORKSPACE_INVITE_TOKEN_BYTES
        || value
            .chars()
            .any(|character| character.is_control() || character.is_whitespace())
    {
        return Err(validation("invite_token is invalid"));
    }
    Ok(())
}

fn validate_invite_url(value: &str) -> Result<(), DomainError> {
    if value.is_empty() {
        return Err(validation("invite_url must not be empty"));
    }
    if value.len() > MAX_WORKSPACE_INVITE_URL_BYTES || value.chars().any(char::is_control) {
        return Err(validation("invite_url is invalid"));
    }
    Ok(())
}

pub fn normalize_workspace_color_hex(value: &str) -> Result<String, DomainError> {
    let Some(hex) = value.strip_prefix('#') else {
        return Err(validation("color_hex must use #RRGGBB"));
    };
    if hex.len() != 6 || !hex.bytes().all(|value| value.is_ascii_hexdigit()) {
        return Err(validation("color_hex must use #RRGGBB"));
    }
    Ok(format!("#{}", hex.to_ascii_uppercase()))
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub enum TaskMutation {
    CreateTask {
        task_id: Uuid,
        title: String,
        description_markdown: String,
        status: TaskStatus,
        priority: TaskPriority,
        assignee_ids: Vec<Uuid>,
        planned_on: NaiveDate,
        starts_on: Option<NaiveDate>,
        due_on: Option<NaiveDate>,
        tags: Vec<String>,
        parent_task_id: Option<Uuid>,
        dependency_task_ids: Vec<Uuid>,
        time_block: Option<TaskTimeBlock>,
        reminder_minutes_before: Option<u16>,
        repeat_rule: Option<TaskRepeatRule>,
        travel_minutes_before: Option<u16>,
    },
    UpdateTask {
        task_id: Uuid,
        expected_entity_version: u64,
        patch: TaskPatch,
    },
    DeleteTask {
        task_id: Uuid,
        expected_entity_version: u64,
    },
}

impl TaskMutation {
    fn task_id(&self) -> Uuid {
        match self {
            Self::CreateTask { task_id, .. }
            | Self::UpdateTask { task_id, .. }
            | Self::DeleteTask { task_id, .. } => *task_id,
        }
    }
}

fn validate_batch_mutations(mutations: &[TaskMutation]) -> Result<(), DomainError> {
    if mutations.is_empty() {
        return Err(validation(
            "batch_update_tasks must contain at least one mutation",
        ));
    }
    if mutations.len() > MAX_BATCH_MUTATIONS {
        return Err(validation(format!(
            "batch_update_tasks must contain at most {MAX_BATCH_MUTATIONS} mutations"
        )));
    }
    let mut seen = std::collections::HashSet::with_capacity(mutations.len());
    for mutation in mutations {
        let task_id = mutation.task_id();
        if task_id.is_nil() {
            return Err(validation("batch_update_tasks task_id must not be nil"));
        }
        if !seen.insert(task_id) {
            return Err(validation(
                "batch_update_tasks must not mutate the same task twice",
            ));
        }
        match mutation {
            TaskMutation::CreateTask {
                task_id,
                title,
                description_markdown,
                assignee_ids,
                planned_on,
                starts_on,
                due_on,
                tags,
                parent_task_id,
                dependency_task_ids,
                time_block,
                reminder_minutes_before,
                travel_minutes_before,
                ..
            } => {
                validate_task_title(title)?;
                validate_description(description_markdown)?;
                validate_finite_date(*planned_on, starts_on, due_on)?;
                validate_collection_invariants(
                    task_id,
                    assignee_ids,
                    tags,
                    parent_task_id,
                    dependency_task_ids,
                )?;
                if let Some(block) = time_block {
                    validate_task_time_block(block)?;
                }
                if let Some(minutes) = reminder_minutes_before {
                    validate_task_reminder_minutes(*minutes)?;
                }
                if let Some(minutes) = travel_minutes_before {
                    validate_task_travel_minutes(*minutes)?;
                }
            }
            TaskMutation::UpdateTask {
                expected_entity_version,
                patch,
                ..
            } => {
                if *expected_entity_version == 0 {
                    return Err(validation(
                        "batch_update_tasks entity version must be nonzero",
                    ));
                }
                if patch.is_empty() {
                    return Err(validation(
                        "batch_update_tasks patch must contain at least one field",
                    ));
                }
                validate_patch(patch)?;
            }
            TaskMutation::DeleteTask {
                expected_entity_version,
                ..
            } => {
                if *expected_entity_version == 0 {
                    return Err(validation(
                        "batch_update_tasks entity version must be nonzero",
                    ));
                }
            }
        }
    }
    Ok(())
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub enum Change {
    ProjectUpserted { project: Project },
    ProjectMemberUpserted { member: ProjectMember },
    TaskCreated { task: Task },
    TaskUpdated { task: Task },
    TaskDeleted { task_id: Uuid },
}

#[derive(Clone, Debug, Eq, PartialEq)]
pub struct ChangeEvent {
    pub project_id: Uuid,
    pub revision: u64,
    pub schema_version: u32,
    pub command_id: Uuid,
    pub occurred_at: DateTime<Utc>,
    pub changes: Vec<Change>,
}

#[derive(Clone, Copy, Debug, Eq, PartialEq)]
pub enum ResetReason {
    RetentionGap,
    AheadOfServer,
    SchemaMismatch,
    CorruptStream,
    Backpressure,
}

#[derive(Debug, Error, Eq, PartialEq)]
pub enum DomainError {
    #[error("{0}")]
    Validation(String),
    #[error("{0}")]
    NotFound(String),
    #[error("permission denied")]
    PermissionDenied,
    #[error("revision or entity version conflict")]
    Conflict {
        current_revision: Option<u64>,
        entity_id: Option<Uuid>,
        current_entity_version: Option<u64>,
    },
    #[error("client must fetch a new snapshot")]
    ResetRequired {
        current_revision: u64,
        minimum_retained_revision: u64,
        reason: ResetReason,
    },
    #[error("{0}")]
    AlreadyExists(String),
    #[error("{0}")]
    FailedPrecondition(String),
    #[error("workspace version conflict")]
    WorkspaceConflict {
        workspace_id: Uuid,
        current_workspace_version: u64,
    },
    #[error("{0}")]
    Unsupported(String),
}

pub fn update_task(task: &Task, patch: &TaskPatch, actor_id: Uuid) -> Result<Task, DomainError> {
    validate_patch(patch)?;
    let mut next = task.clone();
    apply_maybe(&mut next.title, &patch.title, |value| {
        validate_task_title(value)
    })?;
    apply_maybe(
        &mut next.description_markdown,
        &patch.description_markdown,
        |value| validate_description(value),
    )?;
    apply_maybe(&mut next.status, &patch.status, |_| Ok(()))?;
    apply_maybe(&mut next.priority, &patch.priority, |_| Ok(()))?;
    apply_maybe(&mut next.assignee_ids, &patch.assignee_ids, |_| Ok(()))?;
    apply_maybe(&mut next.planned_on, &patch.planned_on, |_| Ok(()))?;
    apply_optional(&mut next.starts_on, &patch.starts_on)?;
    apply_optional(&mut next.due_on, &patch.due_on)?;
    apply_maybe(&mut next.tags, &patch.tags, |_| Ok(()))?;
    apply_optional(&mut next.parent_task_id, &patch.parent_task_id)?;
    apply_maybe(
        &mut next.dependency_task_ids,
        &patch.dependency_task_ids,
        |_| Ok(()),
    )?;
    apply_optional(&mut next.time_block, &patch.time_block)?;
    if let Some(block) = &next.time_block {
        validate_task_time_block(block)?;
    }
    apply_optional(
        &mut next.reminder_minutes_before,
        &patch.reminder_minutes_before,
    )?;
    if let Some(minutes) = next.reminder_minutes_before {
        validate_task_reminder_minutes(minutes)?;
    }
    apply_optional(&mut next.repeat_rule, &patch.repeat_rule)?;
    apply_optional(
        &mut next.travel_minutes_before,
        &patch.travel_minutes_before,
    )?;
    if let Some(minutes) = next.travel_minutes_before {
        validate_task_travel_minutes(minutes)?;
    }
    validate_finite_date(next.planned_on, &next.starts_on, &next.due_on)?;
    validate_collection_invariants(
        &next.id,
        &next.assignee_ids,
        &next.tags,
        &next.parent_task_id,
        &next.dependency_task_ids,
    )?;
    next.version = next
        .version
        .checked_add(1)
        .ok_or_else(|| validation("task version overflow"))?;
    next.updated_by = actor_id;
    next.updated_at = Utc::now();
    Ok(next)
}

fn apply_maybe<T, F>(target: &mut T, patch: &Maybe<T>, validate: F) -> Result<(), DomainError>
where
    T: Clone,
    F: Fn(&T) -> Result<(), DomainError>,
{
    match patch {
        Maybe::Unset => Ok(()),
        Maybe::Null => Err(validation("field cannot be null")),
        Maybe::Value(value) => {
            validate(value)?;
            *target = value.clone();
            Ok(())
        }
    }
}

fn apply_optional<T: Clone>(
    target: &mut Option<T>,
    patch: &Maybe<Option<T>>,
) -> Result<(), DomainError> {
    match patch {
        Maybe::Unset => Ok(()),
        Maybe::Null => {
            *target = None;
            Ok(())
        }
        Maybe::Value(value) => {
            *target = value.clone();
            Ok(())
        }
    }
}

fn require_project_revision(value: Option<u64>, command: &str) -> Result<(), DomainError> {
    match value {
        Some(revision) if revision > 0 => Ok(()),
        _ => Err(validation(format!(
            "{command} requires a nonzero expected_project_revision"
        ))),
    }
}

fn validate_optional_project_revision(
    value: Option<u64>,
    command: &str,
) -> Result<(), DomainError> {
    if value == Some(0) {
        return Err(validation(format!(
            "{command} expected_project_revision must be absent or nonzero"
        )));
    }
    Ok(())
}

fn validate_patch(patch: &TaskPatch) -> Result<(), DomainError> {
    if let Maybe::Value(value) = &patch.title {
        validate_task_title(value)?;
    }
    if let Maybe::Value(value) = &patch.description_markdown {
        validate_description(value)?;
    }
    if let Maybe::Value(value) = &patch.tags {
        validate_tags(value)?;
    }
    if let Maybe::Value(value) = &patch.assignee_ids {
        validate_assignee_ids(value)?;
    }
    if let Maybe::Value(value) = &patch.dependency_task_ids {
        validate_dependencies(value, None)?;
    }
    if let Maybe::Value(Some(value)) = &patch.time_block {
        validate_task_time_block(value)?;
    }
    if let Maybe::Value(Some(value)) = &patch.reminder_minutes_before {
        validate_task_reminder_minutes(*value)?;
    }
    if let Maybe::Value(Some(value)) = &patch.travel_minutes_before {
        validate_task_travel_minutes(*value)?;
    }
    Ok(())
}

pub fn validate_project_name(value: &str) -> Result<(), DomainError> {
    validate_nonempty_trimmed(value, MAX_PROJECT_NAME_CHARS, "project name")
}

pub fn validate_time_zone(value: &str) -> Result<(), DomainError> {
    if value.is_empty() || value.chars().count() > MAX_TIME_ZONE_CHARS {
        return Err(validation("time_zone must contain 1 to 64 characters"));
    }
    Tz::from_str(value).map_err(|_| validation("time_zone must be a valid IANA time zone"))?;
    Ok(())
}

pub fn validate_task_title(value: &str) -> Result<(), DomainError> {
    validate_nonempty_trimmed(value, MAX_TASK_TITLE_CHARS, "task title")
}

pub fn validate_description(value: &str) -> Result<(), DomainError> {
    if value.chars().count() > MAX_TASK_DESCRIPTION_CHARS {
        return Err(validation(format!(
            "task description exceeds {MAX_TASK_DESCRIPTION_CHARS} characters"
        )));
    }
    Ok(())
}

fn validate_finite_date(
    planned_on: NaiveDate,
    starts_on: &Option<NaiveDate>,
    due_on: &Option<NaiveDate>,
) -> Result<(), DomainError> {
    if matches!(starts_on, Some(date) if *date > planned_on) {
        return Err(validation("starts_on must not be after planned_on"));
    }
    if matches!(due_on, Some(date) if *date < planned_on) {
        return Err(validation("due_on must not be before planned_on"));
    }
    if let (Some(starts_on), Some(due_on)) = (starts_on, due_on) {
        if due_on < starts_on {
            return Err(validation("due_on must not be before starts_on"));
        }
    }
    Ok(())
}

pub fn validate_task_reminder_minutes(minutes: u16) -> Result<(), DomainError> {
    if minutes > 10_080 {
        return Err(validation("reminder_minutes_before must be in 0..10080"));
    }
    if minutes % 5 != 0 {
        return Err(validation(
            "reminder_minutes_before must use 5-minute boundaries",
        ));
    }
    Ok(())
}

/// Deterministic identity for the next occurrence of a recurring task.
///
/// The source task and target planned date form the recurrence identity. If a
/// completed task is reopened and completed again without moving to a new
/// period, the same ID is produced so the server can skip duplicate creation.
pub fn recurring_task_id(source_task_id: Uuid, planned_on: NaiveDate) -> Uuid {
    Uuid::new_v5(
        &source_task_id,
        format!("recurrence:{planned_on}").as_bytes(),
    )
}

/// Build the next occurrence for a completed repeating task.
///
/// The next occurrence is a fresh todo task with advanced natural dates while
/// preserving the user-authored schedule metadata. Dependencies are not copied
/// because they describe the completed occurrence, not the next one.
pub fn next_recurring_task(task: &Task, actor_id: Uuid, now: DateTime<Utc>) -> Option<Task> {
    if task.status != TaskStatus::Done {
        return None;
    }
    let rule = task.repeat_rule?;
    let planned_on = rule.advance(task.planned_on)?;
    let starts_on = match task.starts_on {
        Some(date) => Some(rule.advance(date)?),
        None => None,
    };
    let due_on = match task.due_on {
        Some(date) => Some(rule.advance(date)?),
        None => None,
    };
    Some(Task {
        id: recurring_task_id(task.id, planned_on),
        project_id: task.project_id,
        title: task.title.clone(),
        description_markdown: task.description_markdown.clone(),
        status: TaskStatus::Todo,
        priority: task.priority,
        assignee_ids: task.assignee_ids.clone(),
        planned_on,
        starts_on,
        due_on,
        tags: task.tags.clone(),
        parent_task_id: task.parent_task_id,
        dependency_task_ids: Vec::new(),
        version: 1,
        created_by: actor_id,
        updated_by: actor_id,
        created_at: now,
        updated_at: now,
        time_block: task.time_block,
        reminder_minutes_before: task.reminder_minutes_before,
        repeat_rule: Some(rule),
        travel_minutes_before: task.travel_minutes_before,
    })
}

pub fn validate_task_travel_minutes(minutes: u16) -> Result<(), DomainError> {
    if !(5..=1_440).contains(&minutes) {
        return Err(validation("travel_minutes_before must be in 5..1440"));
    }
    if minutes % 5 != 0 {
        return Err(validation(
            "travel_minutes_before must use 5-minute boundaries",
        ));
    }
    Ok(())
}

pub fn validate_task_time_block(block: &TaskTimeBlock) -> Result<(), DomainError> {
    if block.start_minute >= 1440 {
        return Err(validation("time_block.start_minute must be in 0..1439"));
    }
    if !(15..=1440).contains(&block.duration_minutes) {
        return Err(validation(
            "time_block.duration_minutes must be in 15..1440",
        ));
    }
    if block.start_minute % 15 != 0 || block.duration_minutes % 15 != 0 {
        return Err(validation(
            "time_block minutes must use 15-minute boundaries",
        ));
    }
    if u32::from(block.start_minute) + u32::from(block.duration_minutes) > 2880 {
        return Err(validation(
            "time_block must not extend beyond the following natural day",
        ));
    }
    Ok(())
}

fn validate_collection_invariants(
    task_id: &Uuid,
    assignee_ids: &[Uuid],
    tags: &[String],
    parent_task_id: &Option<Uuid>,
    dependency_task_ids: &[Uuid],
) -> Result<(), DomainError> {
    validate_assignee_ids(assignee_ids)?;
    validate_tags(tags)?;
    validate_dependencies(dependency_task_ids, Some(task_id))?;
    if parent_task_id.as_ref() == Some(task_id) {
        return Err(validation(
            "parent_task_id must not reference the task itself",
        ));
    }
    Ok(())
}

fn validate_assignee_ids(values: &[Uuid]) -> Result<(), DomainError> {
    if values.len() > MAX_ASSIGNEES {
        return Err(validation(format!(
            "assignee_ids must contain at most {MAX_ASSIGNEES} users"
        )));
    }
    validate_unique_ids(values, "assignee_ids")
}

fn validate_dependencies(values: &[Uuid], task_id: Option<&Uuid>) -> Result<(), DomainError> {
    if values.len() > MAX_DEPENDENCIES {
        return Err(validation(format!(
            "dependency_task_ids must contain at most {MAX_DEPENDENCIES} tasks"
        )));
    }
    if values.iter().any(Uuid::is_nil) {
        return Err(validation("dependency_task_ids must not contain nil UUIDs"));
    }
    if task_id.is_some_and(|task_id| values.contains(task_id)) {
        return Err(validation(
            "dependency_task_ids must not reference the task itself",
        ));
    }
    validate_unique_ids(values, "dependency_task_ids")
}

fn validate_unique_ids(values: &[Uuid], field: &str) -> Result<(), DomainError> {
    if values.iter().any(Uuid::is_nil) {
        return Err(validation(format!("{field} must not contain nil UUIDs")));
    }
    let mut sorted = values.to_vec();
    sorted.sort_unstable();
    sorted.dedup();
    if sorted.len() != values.len() {
        return Err(validation(format!("{field} must not contain duplicates")));
    }
    Ok(())
}

fn validate_tags(values: &[String]) -> Result<(), DomainError> {
    if values.len() > MAX_TAGS {
        return Err(validation(format!(
            "tags must contain at most {MAX_TAGS} values"
        )));
    }
    let mut seen = std::collections::HashSet::with_capacity(values.len());
    for tag in values {
        validate_nonempty_trimmed(tag, MAX_TAG_CHARS, "tag")?;
        if !seen.insert(tag.as_str()) {
            return Err(validation("tags must not contain duplicates"));
        }
    }
    Ok(())
}

fn validate_nonempty_trimmed(value: &str, max: usize, field: &str) -> Result<(), DomainError> {
    let trimmed = value.trim();
    if trimmed.is_empty() {
        return Err(validation(format!("{field} must not be empty")));
    }
    if trimmed.chars().count() > max {
        return Err(validation(format!("{field} exceeds {max} characters")));
    }
    if trimmed.len() != value.len() {
        return Err(validation(format!(
            "{field} must not have leading or trailing whitespace"
        )));
    }
    Ok(())
}

fn validation(message: impl Into<String>) -> DomainError {
    DomainError::Validation(message.into())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn task() -> Task {
        let now = Utc::now();
        Task {
            id: Uuid::new_v4(),
            project_id: Uuid::new_v4(),
            title: "Initial".to_owned(),
            description_markdown: String::new(),
            status: TaskStatus::Todo,
            priority: TaskPriority::Medium,
            assignee_ids: Vec::new(),
            planned_on: NaiveDate::from_ymd_opt(2026, 11, 13).unwrap(),
            starts_on: None,
            due_on: None,
            tags: Vec::new(),
            parent_task_id: None,
            dependency_task_ids: Vec::new(),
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

    #[test]
    fn update_increments_version_and_changes_fields() {
        let actor = Uuid::new_v4();
        let patch = TaskPatch {
            title: Maybe::Value("Changed".to_owned()),
            status: Maybe::Value(TaskStatus::Done),
            ..TaskPatch::default()
        };

        let updated = update_task(&task(), &patch, actor).expect("patch should be valid");

        assert_eq!(updated.title, "Changed");
        assert_eq!(updated.status, TaskStatus::Done);
        assert_eq!(updated.version, 2);
        assert_eq!(updated.updated_by, actor);
    }

    #[test]
    fn null_is_rejected_for_required_fields() {
        let patch = TaskPatch {
            title: Maybe::Null,
            ..TaskPatch::default()
        };

        assert!(matches!(
            update_task(&task(), &patch, Uuid::new_v4()),
            Err(DomainError::Validation(_))
        ));
    }

    #[test]
    fn empty_command_patch_is_rejected() {
        let envelope = CommandEnvelope {
            client_id: Uuid::new_v4(),
            command_id: Uuid::new_v4(),
            project_id: Uuid::new_v4(),
            expected_revision: Some(1),
            command: Command::UpdateTask {
                task_id: Uuid::new_v4(),
                expected_entity_version: 1,
                patch: TaskPatch::default(),
            },
        };

        assert!(matches!(
            envelope.validate(),
            Err(DomainError::Validation(_))
        ));
    }

    #[test]
    fn dependency_cannot_reference_itself() {
        let task = task();
        let patch = TaskPatch {
            dependency_task_ids: Maybe::Value(vec![task.id]),
            ..TaskPatch::default()
        };

        assert!(matches!(
            update_task(&task, &patch, Uuid::new_v4()),
            Err(DomainError::Validation(_))
        ));
    }

    #[test]
    fn assignees_form_a_bounded_unique_set() {
        let assignees = (0..MAX_ASSIGNEES)
            .map(|_| Uuid::new_v4())
            .collect::<Vec<_>>();
        assert!(validate_assignee_ids(&assignees).is_ok());

        let mut too_many = assignees.clone();
        too_many.push(Uuid::new_v4());
        assert!(validate_assignee_ids(&too_many).is_err());

        let duplicate = assignees[0];
        assert!(validate_assignee_ids(&[duplicate, duplicate]).is_err());
        assert!(validate_assignee_ids(&[]).is_ok());
    }

    #[test]
    fn workspace_name_and_color_are_normalized_and_bounded() {
        assert_eq!(
            normalize_workspace_name("  个人空间  ").unwrap(),
            "个人空间"
        );
        assert!(normalize_workspace_name("   ").is_err());
        assert!(normalize_workspace_name(&"x".repeat(MAX_WORKSPACE_NAME_CHARS + 1)).is_err());
        assert_eq!(normalize_workspace_color_hex("#5e5ce6").unwrap(), "#5E5CE6");
        for invalid in ["5E5CE6", "#5E5CE", "#GGGGGG", "#5E5CE60"] {
            assert!(normalize_workspace_color_hex(invalid).is_err(), "{invalid}");
        }
    }

    #[test]
    fn workspace_command_enforces_version_presence_and_canonicalizes_create() {
        let workspace_id = Uuid::new_v4();
        let create = WorkspaceCommandEnvelope {
            client_id: Uuid::new_v4(),
            command_id: Uuid::new_v4(),
            workspace_id,
            expected_workspace_version: Some(0),
            command: WorkspaceCommand::CreateWorkspace {
                name: "  Acme  ".to_owned(),
                color_hex: "#abcdef".to_owned(),
            },
        }
        .normalized()
        .expect("create expected version zero is canonicalized");
        assert_eq!(create.expected_workspace_version, None);
        match create.command {
            WorkspaceCommand::CreateWorkspace { name, color_hex } => {
                assert_eq!(name, "Acme");
                assert_eq!(color_hex, "#ABCDEF");
            }
            other => panic!("unexpected command: {other:?}"),
        }

        let update_without_version = WorkspaceCommandEnvelope {
            client_id: Uuid::new_v4(),
            command_id: Uuid::new_v4(),
            workspace_id,
            expected_workspace_version: None,
            command: WorkspaceCommand::UpdateWorkspace {
                name: Some("Acme".to_owned()),
                color_hex: None,
            },
        };
        assert!(matches!(
            update_without_version.validate(),
            Err(DomainError::Validation(_))
        ));
        let empty_update = WorkspaceCommandEnvelope {
            expected_workspace_version: Some(1),
            command: WorkspaceCommand::UpdateWorkspace {
                name: None,
                color_hex: None,
            },
            ..update_without_version
        };
        assert!(matches!(
            empty_update.validate(),
            Err(DomainError::Validation(_))
        ));
    }

    #[test]
    fn time_zone_accepts_iana_names_only() {
        assert!(validate_time_zone("Asia/Shanghai").is_ok());
        assert!(validate_time_zone("UTC").is_ok());
        assert!(validate_time_zone("Shanghai").is_err());
        assert!(validate_time_zone("Mars/Olympus").is_err());
    }
}

#[cfg(test)]
mod time_block_tests {
    use super::*;
    use chrono::Utc;

    fn task(time_block: Option<TaskTimeBlock>) -> Task {
        let now = Utc::now();
        Task {
            id: Uuid::new_v4(),
            project_id: Uuid::new_v4(),
            title: "Timed task".to_owned(),
            description_markdown: String::new(),
            status: TaskStatus::Todo,
            priority: TaskPriority::Medium,
            assignee_ids: Vec::new(),
            planned_on: NaiveDate::from_ymd_opt(2026, 12, 19).unwrap(),
            starts_on: None,
            due_on: None,
            tags: Vec::new(),
            parent_task_id: None,
            dependency_task_ids: Vec::new(),
            version: 1,
            created_by: Uuid::new_v4(),
            updated_by: Uuid::new_v4(),
            created_at: now,
            updated_at: now,
            time_block,
            reminder_minutes_before: None,
            repeat_rule: None,
            travel_minutes_before: None,
        }
    }

    #[test]
    fn validates_minute_range_alignment_and_cross_midnight_bound() {
        for block in [
            TaskTimeBlock {
                start_minute: 0,
                duration_minutes: 15,
            },
            TaskTimeBlock {
                start_minute: 1439 / 15 * 15,
                duration_minutes: 1440,
            },
            TaskTimeBlock {
                start_minute: 23 * 60,
                duration_minutes: 120,
            },
            TaskTimeBlock {
                start_minute: 1380,
                duration_minutes: 1440,
            },
        ] {
            assert!(validate_task_time_block(&block).is_ok(), "{block:?}");
        }
        for block in [
            TaskTimeBlock {
                start_minute: 1440,
                duration_minutes: 60,
            },
            TaskTimeBlock {
                start_minute: 0,
                duration_minutes: 0,
            },
            TaskTimeBlock {
                start_minute: 0,
                duration_minutes: 14,
            },
            TaskTimeBlock {
                start_minute: 5,
                duration_minutes: 60,
            },
            TaskTimeBlock {
                start_minute: 0,
                duration_minutes: 1455,
            },
        ] {
            assert!(validate_task_time_block(&block).is_err(), "{block:?}");
        }
    }

    #[test]
    fn patch_can_set_clear_and_preserve_time_block() {
        let block = TaskTimeBlock {
            start_minute: 540,
            duration_minutes: 90,
        };
        let created = task(None);
        let set = update_task(
            &created,
            &TaskPatch {
                time_block: Maybe::Value(Some(block)),
                ..TaskPatch::default()
            },
            Uuid::new_v4(),
        )
        .unwrap();
        assert_eq!(set.time_block, Some(block));

        let unchanged = update_task(
            &set,
            &TaskPatch {
                title: Maybe::Value("Renamed".to_owned()),
                ..TaskPatch::default()
            },
            Uuid::new_v4(),
        )
        .unwrap();
        assert_eq!(unchanged.time_block, Some(block));

        let cleared = update_task(
            &unchanged,
            &TaskPatch {
                time_block: Maybe::Null,
                ..TaskPatch::default()
            },
            Uuid::new_v4(),
        )
        .unwrap();
        assert_eq!(cleared.time_block, None);
    }

    #[test]
    fn completing_task_retains_time_block() {
        let block = TaskTimeBlock {
            start_minute: 600,
            duration_minutes: 60,
        };
        let updated = update_task(
            &task(Some(block)),
            &TaskPatch {
                status: Maybe::Value(TaskStatus::Done),
                ..TaskPatch::default()
            },
            Uuid::new_v4(),
        )
        .unwrap();
        assert_eq!(updated.status, TaskStatus::Done);
        assert_eq!(updated.time_block, Some(block));
    }
}

#[cfg(test)]
mod reminder_tests {
    use super::*;
    use chrono::Utc;

    fn task() -> Task {
        let now = Utc::now();
        Task {
            id: Uuid::new_v4(),
            project_id: Uuid::new_v4(),
            title: "Reminder task".to_owned(),
            description_markdown: String::new(),
            status: TaskStatus::Todo,
            priority: TaskPriority::Medium,
            assignee_ids: Vec::new(),
            planned_on: NaiveDate::from_ymd_opt(2026, 12, 24).unwrap(),
            starts_on: None,
            due_on: None,
            tags: Vec::new(),
            parent_task_id: None,
            dependency_task_ids: Vec::new(),
            version: 1,
            created_by: Uuid::new_v4(),
            updated_by: Uuid::new_v4(),
            created_at: now,
            updated_at: now,
            time_block: Some(TaskTimeBlock {
                start_minute: 540,
                duration_minutes: 60,
            }),
            reminder_minutes_before: None,
            repeat_rule: None,
            travel_minutes_before: None,
        }
    }

    #[test]
    fn validates_reminder_offsets() {
        for minutes in [0, 5, 15, 30, 60, 1440, 10_080] {
            assert!(validate_task_reminder_minutes(minutes).is_ok());
        }
        for minutes in [1, 6, 10_081, u16::MAX] {
            assert!(validate_task_reminder_minutes(minutes).is_err());
        }
    }

    #[test]
    fn patch_can_set_preserve_and_clear_reminder() {
        let created = task();
        let set = update_task(
            &created,
            &TaskPatch {
                reminder_minutes_before: Maybe::Value(Some(15)),
                ..TaskPatch::default()
            },
            Uuid::new_v4(),
        )
        .unwrap();
        assert_eq!(set.reminder_minutes_before, Some(15));

        let unchanged = update_task(
            &set,
            &TaskPatch {
                title: Maybe::Value("Renamed".to_owned()),
                ..TaskPatch::default()
            },
            Uuid::new_v4(),
        )
        .unwrap();
        assert_eq!(unchanged.reminder_minutes_before, Some(15));

        let cleared = update_task(
            &unchanged,
            &TaskPatch {
                reminder_minutes_before: Maybe::Null,
                ..TaskPatch::default()
            },
            Uuid::new_v4(),
        )
        .unwrap();
        assert_eq!(cleared.reminder_minutes_before, None);
    }
}

#[cfg(test)]
mod repeat_travel_tests {
    use super::*;
    use chrono::Utc;

    fn task() -> Task {
        let now = Utc::now();
        Task {
            id: Uuid::new_v4(),
            project_id: Uuid::new_v4(),
            title: "Schedule options".to_owned(),
            description_markdown: String::new(),
            status: TaskStatus::Todo,
            priority: TaskPriority::Medium,
            assignee_ids: Vec::new(),
            planned_on: NaiveDate::from_ymd_opt(2026, 12, 24).unwrap(),
            starts_on: None,
            due_on: None,
            tags: Vec::new(),
            parent_task_id: None,
            dependency_task_ids: Vec::new(),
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

    #[test]
    fn validates_travel_minutes() {
        for minutes in [5, 15, 30, 60, 120, 1_440] {
            assert!(validate_task_travel_minutes(minutes).is_ok());
        }
        for minutes in [0, 1, 6, 1_445, u16::MAX] {
            assert!(validate_task_travel_minutes(minutes).is_err());
        }
    }

    #[test]
    fn repeat_rule_round_trips_stable_names() {
        for rule in [
            TaskRepeatRule::Daily,
            TaskRepeatRule::Weekly,
            TaskRepeatRule::Monthly,
            TaskRepeatRule::Yearly,
            TaskRepeatRule::Every {
                interval: 2,
                unit: TaskRepeatUnit::Week,
            },
            TaskRepeatRule::Every {
                interval: 99,
                unit: TaskRepeatUnit::Year,
            },
        ] {
            assert_eq!(TaskRepeatRule::parse(&rule.wire_value()), Some(rule));
            let json = serde_json::to_string(&rule).unwrap();
            assert_eq!(json, format!("\"{}\"", rule.wire_value()));
        }
        assert_eq!(
            TaskRepeatRule::parse("every:1:week"),
            Some(TaskRepeatRule::Weekly)
        );
        for invalid in [
            "every:0:day",
            "every:01:week",
            "every:100:day",
            "every:2:fortnight",
            "every:1:week:extra",
        ] {
            assert!(TaskRepeatRule::parse(invalid).is_none(), "{invalid}");
        }
    }

    #[test]
    fn patch_can_set_preserve_and_clear_repeat_and_travel() {
        let set = update_task(
            &task(),
            &TaskPatch {
                repeat_rule: Maybe::Value(Some(TaskRepeatRule::Weekly)),
                travel_minutes_before: Maybe::Value(Some(30)),
                ..TaskPatch::default()
            },
            Uuid::new_v4(),
        )
        .unwrap();
        assert_eq!(set.repeat_rule, Some(TaskRepeatRule::Weekly));
        assert_eq!(set.travel_minutes_before, Some(30));

        let preserved = update_task(
            &set,
            &TaskPatch {
                title: Maybe::Value("Renamed".to_owned()),
                ..TaskPatch::default()
            },
            Uuid::new_v4(),
        )
        .unwrap();
        assert_eq!(preserved.repeat_rule, Some(TaskRepeatRule::Weekly));
        assert_eq!(preserved.travel_minutes_before, Some(30));

        let cleared = update_task(
            &preserved,
            &TaskPatch {
                repeat_rule: Maybe::Null,
                travel_minutes_before: Maybe::Null,
                ..TaskPatch::default()
            },
            Uuid::new_v4(),
        )
        .unwrap();
        assert_eq!(cleared.repeat_rule, None);
        assert_eq!(cleared.travel_minutes_before, None);
    }

    #[test]
    fn repeat_rules_advance_natural_dates_with_month_end_clamping() {
        let jan_31 = NaiveDate::from_ymd_opt(2026, 1, 31).unwrap();
        assert_eq!(
            TaskRepeatRule::Daily.advance(jan_31),
            NaiveDate::from_ymd_opt(2026, 2, 1)
        );
        assert_eq!(
            TaskRepeatRule::Weekly.advance(jan_31),
            NaiveDate::from_ymd_opt(2026, 2, 7)
        );
        assert_eq!(
            TaskRepeatRule::Monthly.advance(jan_31),
            NaiveDate::from_ymd_opt(2026, 2, 28)
        );
        assert_eq!(
            TaskRepeatRule::Yearly.advance(jan_31),
            NaiveDate::from_ymd_opt(2027, 1, 31)
        );
        let leap_day = NaiveDate::from_ymd_opt(2028, 2, 29).unwrap();
        assert_eq!(
            TaskRepeatRule::Yearly.advance(leap_day),
            NaiveDate::from_ymd_opt(2029, 2, 28)
        );
    }

    #[test]
    fn next_recurring_task_preserves_metadata_and_advances_dates() {
        let mut source = task();
        source.status = TaskStatus::Done;
        source.priority = TaskPriority::High;
        source.repeat_rule = Some(TaskRepeatRule::Weekly);
        source.starts_on = Some(NaiveDate::from_ymd_opt(2026, 12, 23).unwrap());
        source.due_on = Some(NaiveDate::from_ymd_opt(2026, 12, 25).unwrap());
        source.tags = vec!["routine".to_owned()];
        source.dependency_task_ids = vec![Uuid::new_v4()];
        source.time_block = Some(TaskTimeBlock {
            start_minute: 540,
            duration_minutes: 60,
        });
        source.reminder_minutes_before = Some(15);
        source.travel_minutes_before = Some(30);
        let actor = Uuid::new_v4();
        let now = Utc::now();

        let next = next_recurring_task(&source, actor, now).unwrap();
        assert_eq!(next.id, recurring_task_id(source.id, next.planned_on));
        assert_eq!(next.status, TaskStatus::Todo);
        assert_eq!(next.priority, source.priority);
        assert_eq!(
            next.planned_on,
            NaiveDate::from_ymd_opt(2026, 12, 31).unwrap()
        );
        assert_eq!(
            next.starts_on,
            Some(NaiveDate::from_ymd_opt(2026, 12, 30).unwrap())
        );
        assert_eq!(
            next.due_on,
            Some(NaiveDate::from_ymd_opt(2027, 1, 1).unwrap())
        );
        assert_eq!(next.tags, source.tags);
        assert_eq!(next.time_block, source.time_block);
        assert_eq!(next.reminder_minutes_before, Some(15));
        assert_eq!(next.travel_minutes_before, Some(30));
        assert_eq!(next.repeat_rule, Some(TaskRepeatRule::Weekly));
        assert!(next.dependency_task_ids.is_empty());
        assert_eq!(next.version, 1);
        assert_eq!(next.created_by, actor);
        assert_eq!(next.created_at, now);
    }

    #[test]
    fn next_recurring_task_requires_done_and_repeat_rule() {
        let mut source = task();
        assert!(next_recurring_task(&source, Uuid::new_v4(), Utc::now()).is_none());
        source.status = TaskStatus::Done;
        assert!(next_recurring_task(&source, Uuid::new_v4(), Utc::now()).is_none());
    }
}

#[cfg(test)]
mod workspace_invite_tests {
    use super::*;

    #[test]
    fn create_result_requires_seven_days_and_redacts_invite_url() {
        let client_id = Uuid::new_v4();
        let command_id = Uuid::new_v4();
        let workspace_id = Uuid::new_v4();
        let created_at = Utc::now();
        let invite = WorkspaceInviteLink {
            id: "invite-01".to_owned(),
            workspace_id,
            role: WorkspaceRole::Member,
            status: WorkspaceInviteStatus::Pending,
            created_by: Uuid::new_v4(),
            created_at,
            expires_at: created_at + chrono::Duration::days(WORKSPACE_INVITE_LIFETIME_DAYS),
            revoked_at: None,
            accepted_at: None,
            accepted_by: None,
        };
        let result = WorkspaceInviteCreateResult {
            invite,
            invite_url: "https://kshift.invalid/invite/fixture-secret".to_owned(),
            workspace_version: 2,
        };
        result.validate().expect("valid invite result");
        let debug = format!("{result:?}");
        assert!(!debug.contains("fixture-secret"));
        assert!(debug.contains("<redacted>"));

        let mut invalid = result.clone();
        invalid.invite.expires_at = created_at + chrono::Duration::days(6);
        assert!(matches!(
            invalid.validate(),
            Err(DomainError::Validation(message)) if message.contains("exactly 7 days")
        ));

        let accept = WorkspaceInviteAcceptRequest {
            client_id,
            command_id,
            invite_token: "fixture-invite-secret".to_owned(),
        };
        accept.validate().expect("valid accept request");
        assert!(!format!("{accept:?}").contains("fixture-invite-secret"));
    }

    #[test]
    fn invite_tokens_and_ids_are_bounded_and_control_free() {
        let accept = WorkspaceInviteAcceptRequest {
            client_id: Uuid::new_v4(),
            command_id: Uuid::new_v4(),
            invite_token: "token with space".to_owned(),
        };
        assert!(accept.validate().is_err());

        let revoke = WorkspaceInviteRevokeRequest {
            client_id: Uuid::new_v4(),
            command_id: Uuid::new_v4(),
            workspace_id: Uuid::new_v4(),
            invite_link_id: "bad\nid".to_owned(),
            expected_workspace_version: 1,
        };
        assert!(revoke.validate().is_err());
    }
}
