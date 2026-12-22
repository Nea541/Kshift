//! Windows task-editor state and typed update-command projection.
//!
//! This module owns only UI drafts and JSON envelopes. Domain validation,
//! authorization, revision checks and persistence remain in the Rust client
//! and server. Keeping this layer platform-neutral lets the Windows shell stay
//! a thin gpui adapter and lets command/conflict behavior run in normal tests.

use std::collections::BTreeSet;

use chrono::NaiveDate;
use serde::Deserialize;
use serde_json::{json, Value};
use uuid::Uuid;

use crate::model::{Priority, Status, Task};

/// Where the current Windows snapshot came from.
#[derive(Debug, Clone, Copy, Eq, PartialEq)]
pub enum DataSource {
    /// A local snapshot fixture. The editor is read-only.
    Fixture,
    /// A live FFI-backed server session. Editing is available.
    Server,
}

impl DataSource {
    /// Whether the UI may submit a command for this source.
    pub fn can_edit(self) -> bool {
        matches!(self, Self::Server)
    }

    /// Short label for the schedule subtitle.
    pub fn label(self) -> &'static str {
        match self {
            Self::Fixture => "只读 fixture",
            Self::Server => "server 已连接",
        }
    }
}

/// Editable subset of one task.
#[derive(Debug, Clone, Eq, PartialEq)]
pub struct TaskDraft {
    /// Task identity.
    pub task_id: String,
    /// Version the update is based on.
    pub expected_entity_version: u64,
    /// Title.
    pub title: String,
    /// Markdown description.
    pub description_markdown: String,
    /// Status.
    pub status: Status,
    /// Priority.
    pub priority: Priority,
    /// Assigned member identifiers.
    pub assignee_ids: Vec<String>,
    /// Planned natural date in `YYYY-MM-DD`.
    pub planned_on: String,
}

/// Editable fields that can be reported as concurrent conflicts.
#[derive(Debug, Clone, Copy, Eq, PartialEq)]
pub enum DraftField {
    /// Task title.
    Title,
    /// Markdown description.
    Description,
    /// Task status.
    Status,
    /// Task priority.
    Priority,
    /// Assigned members.
    Assignees,
    /// Planned natural date.
    PlannedOn,
}

impl DraftField {
    const ALL: [Self; 6] = [
        Self::Title,
        Self::Description,
        Self::Status,
        Self::Priority,
        Self::Assignees,
        Self::PlannedOn,
    ];

    fn equivalent(self, left: &TaskDraft, right: &TaskDraft) -> bool {
        match self {
            Self::Title => left.title == right.title,
            Self::Description => left.description_markdown == right.description_markdown,
            Self::Status => left.status == right.status,
            Self::Priority => left.priority == right.priority,
            Self::Assignees => {
                left.assignee_ids == right.assignee_ids
                    || left.assignee_set() == right.assignee_set()
            }
            Self::PlannedOn => {
                // Use the command decoder's date grammar. Failed parses are
                // not equal dates: preserve raw edits for contract validation.
                left.planned_on == right.planned_on
                    || matches!(
                        (
                            NaiveDate::parse_from_str(&left.planned_on, "%Y-%m-%d"),
                            NaiveDate::parse_from_str(&right.planned_on, "%Y-%m-%d"),
                        ),
                        (Ok(left), Ok(right)) if left == right
                    )
            }
        }
    }

    fn copy_from(self, draft: &mut TaskDraft, latest: &TaskDraft) {
        match self {
            Self::Title => draft.title.clone_from(&latest.title),
            Self::Description => draft
                .description_markdown
                .clone_from(&latest.description_markdown),
            Self::Status => draft.status = latest.status,
            Self::Priority => draft.priority = latest.priority,
            Self::Assignees => draft.assignee_ids.clone_from(&latest.assignee_ids),
            Self::PlannedOn => draft.planned_on.clone_from(&latest.planned_on),
        }
    }

    fn add_change(self, draft: &TaskDraft, baseline: &TaskDraft, fields: &mut Value) {
        if self.equivalent(draft, baseline) {
            return;
        }
        let (key, value) = match self {
            Self::Title => ("title", json!(draft.title)),
            Self::Description => ("description_markdown", json!(draft.description_markdown)),
            Self::Status => ("status", json!(status_name(draft.status))),
            Self::Priority => ("priority", json!(priority_name(draft.priority))),
            Self::Assignees => ("assignee_ids", json!(draft.assignee_set())),
            Self::PlannedOn => ("planned_on", json!(draft.planned_on)),
        };
        fields[key] = value;
    }
}

impl TaskDraft {
    /// Build a draft from the current task projection.
    pub fn from_task(task: &Task) -> Self {
        Self {
            task_id: task.id.clone(),
            expected_entity_version: task.version,
            title: task.title.clone(),
            description_markdown: task.description_markdown.clone(),
            status: task.status,
            priority: task.priority,
            assignee_ids: task.assignee_ids.clone(),
            planned_on: task.planned_on.clone(),
        }
    }

    /// Add or remove one assignee while preserving the remaining order.
    pub fn toggle_assignee(&mut self, user_id: &str) {
        if self.assignee_ids.iter().any(|id| id == user_id) {
            self.assignee_ids.retain(|id| id != user_id);
        } else {
            self.assignee_ids.push(user_id.to_owned());
        }
    }

    fn assignee_set(&self) -> BTreeSet<&str> {
        self.assignee_ids.iter().map(String::as_str).collect()
    }

    /// Whether any editable field has changed according to its value semantics.
    /// Task identity and optimistic-concurrency versions are not editable.
    pub fn has_changes(&self, baseline: &Self) -> bool {
        DraftField::ALL
            .into_iter()
            .any(|field| !field.equivalent(self, baseline))
    }

    /// Return the text for one editable field.
    pub fn text_field(&self, field: TextField) -> &str {
        match field {
            TextField::Title => &self.title,
            TextField::Description => &self.description_markdown,
            TextField::PlannedOn => &self.planned_on,
        }
    }

    /// Return one editable text field mutably.
    pub fn text_field_mut(&mut self, field: TextField) -> &mut String {
        match field {
            TextField::Title => &mut self.title,
            TextField::Description => &mut self.description_markdown,
            TextField::PlannedOn => &mut self.planned_on,
        }
    }

    /// Rebase the draft against a snapshot of the same task. Compare each
    /// committed edit with the baseline it was made against, not with the new
    /// snapshot. Adopt untouched and converged values; keep outstanding edits.
    /// Only grant the latest task version if there are no divergent edits.
    pub fn rebase(&mut self, baseline: &Self, latest: &Self) -> Vec<DraftField> {
        let mut conflicts = Vec::new();
        for field in DraftField::ALL {
            if field.equivalent(self, baseline) || field.equivalent(self, latest) {
                field.copy_from(self, latest);
            } else if !field.equivalent(baseline, latest) {
                conflicts.push(field);
            }
        }
        if conflicts.is_empty() {
            self.expected_entity_version = latest.expected_entity_version;
        }
        conflicts
    }

    /// Project one typed `update_task` command with only the dirty fields.
    /// FFI maps omitted fields to `Maybe::Unset`, so a stale untouched value
    /// cannot be written even when the command uses refreshed versions.
    pub fn update_command_json(
        &self,
        baseline: &Self,
        project_id: &str,
        expected_project_revision: u64,
        client_id: &str,
        command_id: &str,
    ) -> Result<String, String> {
        let mut fields = json!({});
        for field in DraftField::ALL {
            field.add_change(self, baseline, &mut fields);
        }
        self.command_json(
            project_id,
            expected_project_revision,
            client_id,
            command_id,
            fields,
        )
    }

    /// Reassign without resubmitting any unrelated fields from a stale snapshot.
    pub fn reassignment_command_json(
        &self,
        baseline: &Self,
        project_id: &str,
        expected_project_revision: u64,
        client_id: &str,
        command_id: &str,
    ) -> Result<String, String> {
        let mut fields = json!({});
        DraftField::Assignees.add_change(self, baseline, &mut fields);
        self.command_json(
            project_id,
            expected_project_revision,
            client_id,
            command_id,
            fields,
        )
    }

    fn command_json(
        &self,
        project_id: &str,
        expected_project_revision: u64,
        client_id: &str,
        command_id: &str,
        mut fields: Value,
    ) -> Result<String, String> {
        fields["task_id"] = json!(self.task_id);
        fields["expected_entity_version"] = json!(self.expected_entity_version);
        let payload = json!({
            "client_id": client_id,
            "command_id": command_id,
            "project_id": project_id,
            "expected_project_revision": expected_project_revision,
            "command": {
                "type": "update_task",
                "value": fields
            }
        });
        serde_json::to_string(&payload).map_err(|error| error.to_string())
    }
}

/// One text field rendered by the editor.
#[derive(Debug, Clone, Copy, Eq, PartialEq)]
pub enum TextField {
    /// Task title.
    Title,
    /// Markdown description.
    Description,
    /// Planned date.
    PlannedOn,
}

impl TextField {
    /// Next focus target after Tab.
    pub fn next(self) -> Self {
        match self {
            Self::Title => Self::Description,
            Self::Description => Self::PlannedOn,
            Self::PlannedOn => Self::Title,
        }
    }
}

/// Successful typed-command projection.
#[derive(Debug, Clone, Deserialize, Eq, PartialEq)]
pub struct CommandOutcome {
    /// Applied command identity.
    pub command_id: String,
    /// New project revision.
    pub revision: u64,
}

impl CommandOutcome {
    /// Parse the host command-outcome JSON.
    pub fn parse(value: &str) -> Result<Self, String> {
        serde_json::from_str(value).map_err(|error| format!("invalid command outcome: {error}"))
    }
}

/// Host/client command error projection, including conflict details.
#[derive(Debug, Clone, Deserialize, Eq, PartialEq)]
pub struct CommandFailure {
    /// Stable error code from `kshift-ffi`.
    #[serde(default = "unknown_error_code")]
    pub code: String,
    /// Bounded, UI-safe message.
    #[serde(default = "unknown_error_message")]
    pub message: String,
    /// Whether retrying may succeed.
    #[serde(default)]
    pub retryable: bool,
    /// Latest project revision reported by the server.
    #[serde(default)]
    pub current_revision: Option<u64>,
    /// Conflicting entity identity.
    #[serde(default)]
    pub entity_id: Option<String>,
    /// Latest entity version reported by the server.
    #[serde(default)]
    pub entity_version: Option<u64>,
}

impl CommandFailure {
    /// Parse one host error JSON string.
    pub fn parse(value: &str) -> Self {
        serde_json::from_str(value).unwrap_or_else(|_| Self {
            code: "protocol_error".to_owned(),
            message: value.to_owned(),
            retryable: false,
            current_revision: None,
            entity_id: None,
            entity_version: None,
        })
    }

    /// Whether this failure is an optimistic-concurrency conflict.
    pub fn is_conflict(&self) -> bool {
        self.code == "conflict"
    }
}

/// New identifiers for one command submission.
#[derive(Debug, Clone, Eq, PartialEq)]
pub struct CommandIds {
    /// Stable client identity for the UI process.
    pub client_id: String,
    /// Unique command identity for this submission.
    pub command_id: String,
}

impl CommandIds {
    /// Create a stable client identity.
    pub fn client_id() -> String {
        Uuid::new_v4().to_string()
    }

    /// Create identifiers for one submission from a stable client identity.
    pub fn next(client_id: &str) -> Self {
        Self {
            client_id: client_id.to_owned(),
            command_id: Uuid::new_v4().to_string(),
        }
    }
}

/// Insert typed text at a UTF-8-safe cursor.
pub fn insert_text(value: &mut String, cursor: &mut usize, text: &str) {
    let offset = clamp_boundary(value, *cursor);
    value.insert_str(offset, text);
    *cursor = offset + text.len();
}

/// Remove the character before the cursor.
pub fn backspace(value: &mut String, cursor: &mut usize) {
    let offset = clamp_boundary(value, *cursor);
    let Some((previous, _)) = value[..offset].char_indices().next_back() else {
        return;
    };
    value.remove(previous);
    *cursor = previous;
}

/// Remove the character at the cursor.
pub fn delete(value: &mut String, cursor: &mut usize) {
    let offset = clamp_boundary(value, *cursor);
    if offset < value.len() {
        value.remove(offset);
    }
}

/// Move the cursor one character left.
pub fn move_left(value: &str, cursor: &mut usize) {
    let offset = clamp_boundary(value, *cursor);
    if let Some((previous, _)) = value[..offset].char_indices().next_back() {
        *cursor = previous;
    }
}

/// Move the cursor one character right.
pub fn move_right(value: &str, cursor: &mut usize) {
    let offset = clamp_boundary(value, *cursor);
    if let Some((next, _)) = value[offset..].char_indices().nth(1) {
        *cursor = offset + next;
    } else {
        *cursor = value.len();
    }
}

/// Move the cursor to the beginning.
pub fn move_home(cursor: &mut usize) {
    *cursor = 0;
}

/// Move the cursor to the end.
pub fn move_end(value: &str, cursor: &mut usize) {
    *cursor = value.len();
}

/// Split text at the cursor for rendering a visible caret.
pub fn cursor_parts(value: &str, cursor: usize) -> (&str, &str) {
    let offset = clamp_boundary(value, cursor);
    (&value[..offset], &value[offset..])
}

fn clamp_boundary(value: &str, cursor: usize) -> usize {
    let mut offset = cursor.min(value.len());
    while !value.is_char_boundary(offset) {
        offset -= 1;
    }
    offset
}

fn status_name(status: Status) -> &'static str {
    match status {
        Status::Todo => "todo",
        Status::InProgress => "in_progress",
        Status::Blocked => "blocked",
        Status::Done => "done",
    }
}

fn priority_name(priority: Priority) -> &'static str {
    match priority {
        Priority::Low => "low",
        Priority::Medium => "medium",
        Priority::High => "high",
        Priority::Urgent => "urgent",
    }
}

fn unknown_error_code() -> String {
    "unknown".to_owned()
}

fn unknown_error_message() -> String {
    "command failed".to_owned()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn task() -> Task {
        Task {
            id: "aaaaaaaa-0000-4000-8000-000000000001".to_owned(),
            title: "Ship brief".to_owned(),
            description_markdown: "Publish it.".to_owned(),
            status: Status::InProgress,
            priority: Priority::Urgent,
            assignee_ids: vec!["11111111-1111-4111-8111-111111111111".to_owned()],
            planned_on: "2026-11-23".to_owned(),
            starts_on: Some("2026-11-23".to_owned()),
            due_on: Some("2026-11-25".to_owned()),
            tags: vec!["launch".to_owned()],
            version: 3,
            updated_at: String::new(),
            time_block: None,
            reminder_minutes_before: None,
            repeat_rule: None,
            travel_minutes_before: None,
        }
    }

    #[test]
    fn draft_preserves_expected_versions_and_fields() {
        let draft = TaskDraft::from_task(&task());
        assert_eq!(draft.expected_entity_version, 3);
        assert_eq!(draft.title, "Ship brief");
        assert_eq!(draft.status, Status::InProgress);
        assert_eq!(draft.priority, Priority::Urgent);
        assert_eq!(draft.planned_on, "2026-11-23");
    }

    #[test]
    fn command_payload_sets_only_editor_fields() {
        let baseline = TaskDraft::from_task(&task());
        let mut draft = baseline.clone();
        draft.title = "Updated title".to_owned();
        draft.description_markdown = "Updated body".to_owned();
        draft.status = Status::Blocked;
        draft.priority = Priority::High;
        draft.planned_on = "2026-11-24".to_owned();
        let json = draft
            .update_command_json(
                &baseline,
                "9f1c2d3e-0000-4000-8000-000000000001",
                12,
                "aaaaaaaa-bbbb-4ccc-8ddd-eeeeeeeeeeee",
                "99999999-8888-4777-8666-555555555555",
            )
            .expect("command JSON");
        let value: Value = serde_json::from_str(&json).expect("valid JSON");
        assert_eq!(value["expected_project_revision"], 12);
        assert_eq!(value["command"]["type"], "update_task");
        let update = &value["command"]["value"];
        assert_eq!(update["expected_entity_version"], 3);
        assert_eq!(update["title"], "Updated title");
        assert_eq!(update["description_markdown"], "Updated body");
        assert_eq!(update["status"], "blocked");
        assert_eq!(update["priority"], "high");
        assert_eq!(update["planned_on"], "2026-11-24");
        assert!(update.get("assignee_ids").is_none());
        assert!(update.get("starts_on").is_none());
        assert!(update.get("due_on").is_none());
        assert!(update.get("tags").is_none());
        assert!(update.get("parent_task_id").is_none());
        assert!(update.get("dependency_task_ids").is_none());
    }

    fn update_fields(draft: &TaskDraft, baseline: &TaskDraft) -> Value {
        let command = draft
            .update_command_json(baseline, "project", 8, "client", "command")
            .unwrap();
        let value: Value = serde_json::from_str(&command).unwrap();
        assert_eq!(value["expected_project_revision"], 8);
        value["command"]["value"].clone()
    }

    #[test]
    fn rebase_and_retry_project_only_the_title_or_description_edit() {
        let baseline = TaskDraft::from_task(&task());
        for dirty in [TextField::Title, TextField::Description] {
            let mut draft = baseline.clone();
            let mut latest = baseline.clone();
            latest.expected_entity_version = 4;
            *draft.text_field_mut(dirty) = match dirty {
                TextField::Title => "My title".to_owned(),
                TextField::Description => String::new(), // An explicit clear is dirty.
                TextField::PlannedOn => unreachable!(),
            };
            let clean = if dirty == TextField::Title {
                TextField::Description
            } else {
                TextField::Title
            };
            assert_eq!(draft.text_field(clean), baseline.text_field(clean));
            *latest.text_field_mut(clean) = "New server value".to_owned();
            latest.status = Status::Done;
            latest.priority = Priority::High;
            latest.assignee_ids.clear();
            latest.planned_on = "2026-11-25".to_owned();
            let local = draft.text_field(dirty).to_owned();

            assert!(draft.rebase(&baseline, &latest).is_empty());
            assert_eq!(draft.text_field(clean), "New server value");
            assert_eq!(draft.text_field(dirty), local);
            assert_eq!(draft.status, latest.status);
            assert_eq!(draft.priority, latest.priority);
            assert_eq!(draft.assignee_ids, latest.assignee_ids);
            assert_eq!(draft.planned_on, latest.planned_on);
            let mut expected = json!({"task_id": latest.task_id, "expected_entity_version": 4});
            let field = if dirty == TextField::Title {
                "title"
            } else {
                "description_markdown"
            };
            expected[field] = json!(local);
            assert_eq!(update_fields(&draft, &latest), expected);
        }
    }

    #[test]
    fn rebase_reports_both_divergent_fields_against_the_old_baseline() {
        let baseline = TaskDraft::from_task(&task());
        let mut draft = baseline.clone();
        draft.title = "My title".to_owned();
        draft.description_markdown = "My description".to_owned();
        let mut latest = baseline.clone();
        latest.title = "Server title".to_owned();
        latest.description_markdown = "Server description".to_owned();
        latest.status = Status::Done;
        latest.expected_entity_version = 4;

        assert_eq!(
            draft.rebase(&baseline, &latest),
            [DraftField::Title, DraftField::Description]
        );
        assert_eq!(draft.title, "My title");
        assert_eq!(draft.description_markdown, "My description");
        assert_eq!(draft.status, Status::Done);
        assert_eq!(draft.expected_entity_version, 3);
    }

    #[test]
    fn rebase_converges_when_local_and_remote_make_the_same_edit() {
        let baseline = TaskDraft::from_task(&task());
        let mut draft = baseline.clone();
        draft.title = "Agreed title".to_owned();
        let mut latest = draft.clone();
        latest.expected_entity_version = 4;

        assert!(draft.rebase(&baseline, &latest).is_empty());
        assert_eq!(draft, latest);
    }

    fn ids(values: &[&str]) -> Vec<String> {
        values.iter().map(|id| (*id).to_owned()).collect()
    }

    fn reassignment_fields(draft: &TaskDraft, baseline: &TaskDraft) -> Value {
        let command = draft
            .reassignment_command_json(baseline, "project", 8, "client", "command")
            .unwrap();
        serde_json::from_str::<Value>(&command).unwrap()["command"]["value"].clone()
    }

    #[test]
    fn assignee_dirty_and_both_patch_paths_use_set_semantics() {
        let mut baseline = TaskDraft::from_task(&task());
        baseline.assignee_ids = ids(&["a", "b"]);
        let mut draft = baseline.clone();
        draft.toggle_assignee("a");
        assert!(draft.has_changes(&baseline));
        assert_eq!(
            update_fields(&draft, &baseline)["assignee_ids"],
            json!(["b"])
        );
        draft.toggle_assignee("a");
        assert_eq!(draft.assignee_ids, ["b", "a"]);
        draft.assignee_ids.push("b".to_owned());
        // The comparison is symmetric even when one side contains repeats.
        for (a, b) in [(&draft, &baseline), (&baseline, &draft)] {
            assert!(!a.has_changes(b));
            assert!(update_fields(a, b).get("assignee_ids").is_none());
            assert!(reassignment_fields(a, b).get("assignee_ids").is_none());
        }
        draft.toggle_assignee("b"); // Removes every instance of b.
        assert_eq!(draft.assignee_ids, ["a"]);
        draft.toggle_assignee("a");
        assert_eq!(update_fields(&draft, &baseline)["assignee_ids"], json!([]));
        assert_eq!(
            reassignment_fields(&draft, &baseline)["assignee_ids"],
            json!([])
        );
        draft.assignee_ids = ids(&["c", "a", "c"]);
        for patch in [
            update_fields(&draft, &baseline),
            reassignment_fields(&draft, &baseline),
        ] {
            assert_eq!(patch["assignee_ids"], json!(["a", "c"]));
        }
    }

    #[test]
    fn assignee_rebase_distinguishes_convergence_adoption_and_conflict() {
        let mut baseline = TaskDraft::from_task(&task());
        baseline.assignee_ids = ids(&["a"]);
        let mut latest = baseline.clone();
        latest.expected_entity_version = 4;
        let mut draft = baseline.clone();
        draft.assignee_ids = ids(&["a", "c", "b", "c"]);
        latest.assignee_ids = ids(&["a", "b", "c"]);
        assert!(draft.rebase(&baseline, &latest).is_empty());
        assert_eq!(draft, latest);

        // Adopting a remote clear stays clean; sending our own clear is dirty.
        let mut draft = latest.clone();
        let mut cleared = latest.clone();
        cleared.assignee_ids.clear();
        cleared.expected_entity_version = 5;
        assert!(draft.rebase(&latest, &cleared).is_empty());
        assert_eq!(draft, cleared);
        draft.assignee_ids = ids(&["c"]);
        assert_eq!(draft.rebase(&cleared, &latest), [DraftField::Assignees]);
        assert_eq!(draft.assignee_ids, ["c"]);
        assert_eq!(draft.expected_entity_version, 5);
    }

    #[test]
    fn planned_date_same_day_converges_and_different_days_conflict() {
        let baseline = TaskDraft::from_task(&task());
        // A valid unpadded day compares equal to its padded snapshot value.
        for (wire, display) in [("2026-12-1", "2026-12-01"), ("2026-12-01", "2026-12-1")] {
            let mut a = baseline.clone();
            let mut b = baseline.clone();
            a.planned_on = wire.to_owned();
            b.planned_on = display.to_owned();
            b.expected_entity_version = 4;
            assert!(!a.has_changes(&b));
            assert!(update_fields(&a, &b).get("planned_on").is_none());
            assert!(a.rebase(&baseline, &b).is_empty());
            assert_eq!(a, b);
        }
        let mut draft = baseline.clone();
        draft.planned_on = "2026-12-1".to_owned();
        let mut latest = baseline.clone();
        latest.planned_on = "2026-12-02".to_owned();
        latest.expected_entity_version = 4;
        assert_eq!(draft.rebase(&baseline, &latest), [DraftField::PlannedOn]);
        assert_eq!(draft.planned_on, "2026-12-1");
        assert_eq!(draft.expected_entity_version, 3);
    }

    #[test]
    fn empty_and_invalid_planned_dates_are_raw_edits_not_unset_or_equal() {
        let baseline = TaskDraft::from_task(&task());
        let mut latest = baseline.clone();
        latest.title = "Remote title".to_owned();
        latest.expected_entity_version = 4;
        for raw in ["", "2026-02-30"] {
            let mut draft = baseline.clone();
            draft.planned_on = raw.to_owned();
            assert!(draft.rebase(&baseline, &latest).is_empty());
            assert_eq!(draft.planned_on, raw);
            assert!(draft.has_changes(&latest));
            assert_eq!(update_fields(&draft, &latest)["planned_on"], raw);
        }
        let mut empty = baseline.clone();
        empty.planned_on.clear();
        let mut invalid = baseline;
        invalid.planned_on = "2026-02-30".to_owned();
        assert!(empty.has_changes(&invalid));
    }

    #[test]
    fn command_outcome_ignores_event_payload() {
        let outcome =
            CommandOutcome::parse(r#"{"command_id":"c","revision":13,"event":{"revision":13}}"#)
                .expect("outcome");
        assert_eq!(outcome.revision, 13);
        assert_eq!(outcome.command_id, "c");
    }

    #[test]
    fn conflict_error_retains_latest_revisions() {
        let failure = CommandFailure::parse(
            r#"{
                "code":"conflict",
                "message":"write conflict",
                "retryable":false,
                "current_revision":14,
                "entity_id":"aaaaaaaa-0000-4000-8000-000000000001",
                "entity_version":5
            }"#,
        );
        assert!(failure.is_conflict());
        assert_eq!(failure.current_revision, Some(14));
        assert_eq!(failure.entity_version, Some(5));
    }

    #[test]
    fn malformed_error_keeps_a_visible_fallback_message() {
        let failure = CommandFailure::parse("not-json");
        assert_eq!(failure.code, "protocol_error");
        assert_eq!(failure.message, "not-json");
        assert!(!failure.retryable);
    }

    #[test]
    fn text_edits_respect_utf8_boundaries() {
        let mut value = "ab计划".to_owned();
        let mut cursor = value.len();
        insert_text(&mut value, &mut cursor, "✓");
        assert_eq!(value, "ab计划✓");
        backspace(&mut value, &mut cursor);
        assert_eq!(value, "ab计划");
        move_left(&value, &mut cursor);
        backspace(&mut value, &mut cursor);
        assert_eq!(value, "ab划");
        move_home(&mut cursor);
        delete(&mut value, &mut cursor);
        assert_eq!(value, "b划");
        move_end(&value, &mut cursor);
        insert_text(&mut value, &mut cursor, "定");
        assert_eq!(value, "b划定");
    }

    #[test]
    fn assignee_toggle_preserves_order_and_removes_existing() {
        let mut draft = TaskDraft::from_task(&task());
        draft.toggle_assignee("22222222-2222-4222-8222-222222222222");
        assert_eq!(draft.assignee_ids.len(), 2);
        draft.toggle_assignee("11111111-1111-4111-8111-111111111111");
        assert_eq!(
            draft.assignee_ids,
            vec!["22222222-2222-4222-8222-222222222222"]
        );
    }
}
