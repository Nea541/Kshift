//! Shared, serializer-ready projections for read-only capability adapters.
//!
//! CLI and MCP use these functions so adapter-specific behavior stays limited
//! to transport, argument parsing, and output framing.

use std::collections::BTreeMap;

use chrono::{DateTime, NaiveDate, Utc};
use domain::{Project, ProjectAuditEntry, ProjectSnapshot, Task, TaskPriority, TaskStatus};
use serde::{Deserialize, Serialize};
use thiserror::Error;
use uuid::Uuid;

/// Default bounded task-search result size.
pub const DEFAULT_TASK_SEARCH_LIMIT: usize = 50;
/// Maximum accepted task-search result size.
pub const MAX_TASK_SEARCH_LIMIT: usize = 200;
/// Maximum accepted task-search query length in Unicode scalar values.
pub const MAX_TASK_SEARCH_QUERY_CHARS: usize = 200;

/// Compact project overview shared by read-only adapters.
#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct ProjectOverviewProjection {
    /// Project identity and revision metadata.
    pub project: Project,
    /// Current project revision.
    pub revision: u64,
    /// Snapshot generation time.
    pub generated_at: DateTime<Utc>,
    /// Number of project members.
    pub member_count: usize,
    /// Number of project tasks.
    pub task_count: usize,
    /// Task counts keyed by stable status name.
    pub status_counts: BTreeMap<String, usize>,
    /// Task counts keyed by stable priority name.
    pub priority_counts: BTreeMap<String, usize>,
}

/// Compact task representation shared by task search and task lookup.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct TaskSummaryProjection {
    /// Task identity.
    pub id: Uuid,
    /// Task title.
    pub title: String,
    /// Stable task status name.
    pub status: TaskStatus,
    /// Stable task priority name.
    pub priority: TaskPriority,
    /// Assigned project members.
    pub assignee_ids: Vec<Uuid>,
    /// Planned date.
    pub planned_on: NaiveDate,
    /// Optional start date.
    pub starts_on: Option<NaiveDate>,
    /// Optional due date.
    pub due_on: Option<NaiveDate>,
    /// Optional parent task.
    pub parent_task_id: Option<Uuid>,
    /// Task dependencies.
    pub dependency_task_ids: Vec<Uuid>,
    /// Optimistic-concurrency entity version.
    pub version: u64,
    /// Optional timed block anchored to planned_on.
    pub time_block: Option<domain::TaskTimeBlock>,
    /// Optional reminder offset in minutes before task start.
    pub reminder_minutes_before: Option<u16>,
    /// Optional recurrence rule.
    pub repeat_rule: Option<domain::TaskRepeatRule>,
    /// Optional travel buffer in minutes before task start.
    pub travel_minutes_before: Option<u16>,
}

/// Bounded task-search result bound to one project revision.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct TaskSearchProjection {
    /// Project identity.
    pub project_id: Uuid,
    /// Project revision used by the source snapshot.
    pub revision: u64,
    /// Normalized query used for matching.
    pub query: String,
    /// Included task summaries ordered by task ID.
    pub tasks: Vec<TaskSummaryProjection>,
    /// Number of matches before applying the result limit.
    pub total_matches: usize,
    /// Whether one or more matches were omitted.
    pub truncated: bool,
}

/// Read-only project audit projection bound to one project revision.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct ProjectAuditProjection {
    /// Project identity.
    pub project_id: Uuid,
    /// Project revision used by the source snapshot.
    pub revision: u64,
    /// Bounded audit entries in snapshot order.
    pub entries: Vec<ProjectAuditEntry>,
}

/// Read-only task history projection derived from project audit entries.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct TaskHistoryProjection {
    /// Project identity.
    pub project_id: Uuid,
    /// Project revision used by the source snapshot.
    pub revision: u64,
    /// Task identity.
    pub task_id: Uuid,
    /// Bounded audit entries associated with the task.
    pub entries: Vec<ProjectAuditEntry>,
}

/// A shared read projection rejected its bounded input.
#[derive(Clone, Debug, Error, Eq, PartialEq)]
pub enum ProjectionError {
    /// The search query exceeded the supported character count.
    #[error("query must not exceed {MAX_TASK_SEARCH_QUERY_CHARS} characters")]
    QueryTooLong,
    /// The search limit was zero or above the supported maximum.
    #[error("limit must be between 1 and {MAX_TASK_SEARCH_LIMIT}")]
    InvalidSearchLimit,
    /// The requested task is not present in the project snapshot.
    #[error("task {0} was not found in project")]
    TaskNotFound(Uuid),
}

/// Build a compact project overview without returning the full snapshot.
pub fn project_overview(snapshot: &ProjectSnapshot) -> ProjectOverviewProjection {
    let mut status_counts = BTreeMap::new();
    let mut priority_counts = BTreeMap::new();
    for task in &snapshot.tasks {
        *status_counts
            .entry(status_name(task.status).to_owned())
            .or_default() += 1;
        *priority_counts
            .entry(priority_name(task.priority).to_owned())
            .or_default() += 1;
    }
    ProjectOverviewProjection {
        project: snapshot.project.clone(),
        revision: snapshot.project.current_revision,
        generated_at: snapshot.generated_at,
        member_count: snapshot.members.len(),
        task_count: snapshot.tasks.len(),
        status_counts,
        priority_counts,
    }
}

/// Build the bounded project audit projection.
pub fn project_audit(snapshot: &ProjectSnapshot) -> ProjectAuditProjection {
    ProjectAuditProjection {
        project_id: snapshot.project.id,
        revision: snapshot.project.current_revision,
        entries: snapshot.audit.clone(),
    }
}

/// Build a bounded task-history projection from the project audit stream.
pub fn task_history(
    snapshot: &ProjectSnapshot,
    task_id: Uuid,
) -> Result<TaskHistoryProjection, ProjectionError> {
    if !snapshot.tasks.iter().any(|task| task.id == task_id) {
        return Err(ProjectionError::TaskNotFound(task_id));
    }
    Ok(TaskHistoryProjection {
        project_id: snapshot.project.id,
        revision: snapshot.project.current_revision,
        task_id,
        entries: snapshot
            .audit
            .iter()
            .filter(|entry| entry.task_id == Some(task_id))
            .cloned()
            .collect(),
    })
}

/// Project one task into the shared compact task shape.
pub fn task_summary(task: &Task) -> TaskSummaryProjection {
    TaskSummaryProjection {
        id: task.id,
        title: task.title.clone(),
        status: task.status,
        priority: task.priority,
        assignee_ids: task.assignee_ids.clone(),
        planned_on: task.planned_on,
        starts_on: task.starts_on,
        due_on: task.due_on,
        parent_task_id: task.parent_task_id,
        dependency_task_ids: task.dependency_task_ids.clone(),
        version: task.version,
        time_block: task.time_block,
        reminder_minutes_before: task.reminder_minutes_before,
        repeat_rule: task.repeat_rule,
        travel_minutes_before: task.travel_minutes_before,
    }
}

/// Validate task-search bounds against the published capability contract.
pub fn validate_task_search(query: &str, limit: usize) -> Result<(), ProjectionError> {
    if query.chars().count() > MAX_TASK_SEARCH_QUERY_CHARS {
        return Err(ProjectionError::QueryTooLong);
    }
    if limit == 0 || limit > MAX_TASK_SEARCH_LIMIT {
        return Err(ProjectionError::InvalidSearchLimit);
    }
    Ok(())
}

/// Search a snapshot with deterministic ordering and bounded results.
pub fn search_project_tasks(
    snapshot: &ProjectSnapshot,
    query: &str,
    limit: usize,
) -> Result<TaskSearchProjection, ProjectionError> {
    validate_task_search(query, limit)?;

    let query = query.to_lowercase();
    let mut matches = snapshot
        .tasks
        .iter()
        .filter(|task| {
            query.is_empty()
                || task.title.to_lowercase().contains(&query)
                || task.description_markdown.to_lowercase().contains(&query)
        })
        .collect::<Vec<_>>();
    matches.sort_by_key(|task| task.id);
    let total_matches = matches.len();
    let tasks = matches
        .iter()
        .take(limit)
        .map(|task| task_summary(task))
        .collect();

    Ok(TaskSearchProjection {
        project_id: snapshot.project.id,
        revision: snapshot.project.current_revision,
        query,
        tasks,
        total_matches,
        truncated: total_matches > limit,
    })
}

fn status_name(status: TaskStatus) -> &'static str {
    match status {
        TaskStatus::Todo => "todo",
        TaskStatus::InProgress => "in_progress",
        TaskStatus::Blocked => "blocked",
        TaskStatus::Done => "done",
    }
}

fn priority_name(priority: TaskPriority) -> &'static str {
    match priority {
        TaskPriority::None => "none",
        TaskPriority::Low => "low",
        TaskPriority::Medium => "medium",
        TaskPriority::High => "high",
        TaskPriority::Urgent => "urgent",
    }
}

#[cfg(test)]
mod tests {
    use chrono::TimeZone;
    use domain::{Project, ProjectMember, ProjectRole};

    use super::*;

    fn task(project_id: Uuid, id: Uuid, title: &str) -> Task {
        let now = Utc.with_ymd_and_hms(2026, 12, 1, 0, 0, 0).unwrap();
        Task {
            id,
            project_id,
            title: title.to_owned(),
            description_markdown: format!("{title} description"),
            status: TaskStatus::InProgress,
            priority: TaskPriority::High,
            assignee_ids: Vec::new(),
            planned_on: now.date_naive(),
            starts_on: None,
            due_on: None,
            tags: Vec::new(),
            parent_task_id: None,
            dependency_task_ids: Vec::new(),
            version: 2,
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

    fn snapshot(tasks: Vec<Task>) -> ProjectSnapshot {
        let now = Utc.with_ymd_and_hms(2026, 12, 1, 0, 0, 0).unwrap();
        let project_id = tasks
            .first()
            .map(|task| task.project_id)
            .unwrap_or_else(Uuid::new_v4);
        ProjectSnapshot {
            project: Project {
                id: project_id,
                name: "Project".to_owned(),
                time_zone: "UTC".to_owned(),
                current_revision: 7,
                workspace_id: None,
                created_at: now,
                updated_at: now,
            },
            members: vec![ProjectMember {
                user_id: Uuid::new_v4(),
                display_name: "Member".to_owned(),
                role: ProjectRole::Viewer,
            }],
            tasks,
            audit: Vec::new(),
            generated_at: now,
        }
    }

    #[test]
    fn overview_counts_use_stable_names() {
        let project_id = Uuid::new_v4();
        let overview = project_overview(&snapshot(vec![
            task(project_id, Uuid::new_v4(), "One"),
            task(project_id, Uuid::new_v4(), "Two"),
        ]));
        assert_eq!(overview.revision, 7);
        assert_eq!(overview.member_count, 1);
        assert_eq!(overview.task_count, 2);
        assert_eq!(overview.status_counts["in_progress"], 2);
        assert_eq!(overview.priority_counts["high"], 2);
    }

    #[test]
    fn search_is_case_insensitive_and_bounded() {
        let project_id = Uuid::new_v4();
        let first = Uuid::from_u128(1);
        let second = Uuid::from_u128(2);
        let result = search_project_tasks(
            &snapshot(vec![
                task(project_id, second, "Second TASK"),
                task(project_id, first, "First task"),
            ]),
            "TASK",
            1,
        )
        .unwrap();

        assert_eq!(result.query, "task");
        assert_eq!(result.total_matches, 2);
        assert_eq!(result.tasks.len(), 1);
        assert_eq!(result.tasks[0].id, first);
        assert!(result.truncated);
    }

    #[test]
    fn search_rejects_invalid_bounds() {
        let snapshot = snapshot(Vec::new());
        assert_eq!(
            search_project_tasks(&snapshot, "x", 0),
            Err(ProjectionError::InvalidSearchLimit)
        );
        assert_eq!(
            search_project_tasks(&snapshot, &"x".repeat(201), 1),
            Err(ProjectionError::QueryTooLong)
        );
    }

    #[test]
    fn project_audit_and_task_history_are_revision_bound() {
        let project_id = Uuid::new_v4();
        let task_id = Uuid::new_v4();
        let task = task(project_id, task_id, "Audited");
        let mut snapshot = snapshot(vec![task]);
        snapshot.audit = vec![
            ProjectAuditEntry {
                id: Uuid::new_v4(),
                revision: Some(2),
                action: "create_task".to_owned(),
                summary: "created".to_owned(),
                task_id: Some(task_id),
                actor_id: Uuid::new_v4(),
                occurred_at: snapshot.generated_at,
            },
            ProjectAuditEntry {
                id: Uuid::new_v4(),
                revision: Some(3),
                action: "update_task".to_owned(),
                summary: "updated".to_owned(),
                task_id: Some(task_id),
                actor_id: Uuid::new_v4(),
                occurred_at: snapshot.generated_at,
            },
        ];
        let audit = project_audit(&snapshot);
        assert_eq!(audit.revision, 7);
        assert_eq!(audit.entries.len(), 2);
        let history = task_history(&snapshot, task_id).unwrap();
        assert_eq!(history.task_id, task_id);
        assert_eq!(history.entries.len(), 2);
        let missing = Uuid::new_v4();
        assert_eq!(
            task_history(&snapshot, missing),
            Err(ProjectionError::TaskNotFound(missing))
        );
    }

    #[test]
    fn task_summary_preserves_version_and_dates() {
        let project_id = Uuid::new_v4();
        let summary = task_summary(&task(project_id, Uuid::new_v4(), "Stable"));
        assert_eq!(summary.title, "Stable");
        assert_eq!(summary.version, 2);
        assert_eq!(summary.planned_on.to_string(), "2026-12-01");
    }
}
