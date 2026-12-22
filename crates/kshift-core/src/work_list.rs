//! Shared Work List projection.
//!
//! The Work List is a bounded, read-only projection over an already authorized
//! Kshift project snapshot and already authorized GitHub object projections.
//! It must not open a second source of truth, call GitHub directly, or perform
//! permission/freshness checks. Those remain server/Core responsibilities.

use chrono::{DateTime, Utc};
use domain::{ProjectSnapshot, TaskPriority, TaskStatus, integration::GitHubObjectKind};
use serde::{Deserialize, Serialize};
use thiserror::Error;
use uuid::Uuid;

/// Stable derived capability id for the cross-source Work List query.
pub const WORK_ITEM_SEARCH_CAPABILITY_ID: &str = "work_item.search";
/// Default Work List result limit.
pub const DEFAULT_WORK_ITEM_LIMIT: usize = 50;
/// Maximum Work List result limit.
pub const MAX_WORK_ITEM_LIMIT: usize = 200;

/// Source of one Work List item.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum WorkItemSource {
    KshiftTask,
    GitHub,
}

/// A GitHub object projection supplied to the shared Work List projection.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct GitHubWorkItem {
    pub id: String,
    pub kind: GitHubObjectKind,
    pub title: String,
    pub state: Option<String>,
    pub assignee_login: Option<String>,
    pub source_url: String,
    pub updated_at: Option<DateTime<Utc>>,
}

/// One normalized Work List row.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct WorkListItemProjection {
    pub source: WorkItemSource,
    pub id: String,
    pub title: String,
    pub state: Option<String>,
    pub task_status: Option<TaskStatus>,
    pub task_priority: Option<TaskPriority>,
    pub assignees: Vec<Uuid>,
    pub github_kind: Option<GitHubObjectKind>,
    pub github_assignee_login: Option<String>,
    pub source_url: Option<String>,
    pub updated_at: Option<DateTime<Utc>>,
    pub entity_version: Option<u64>,
}

/// Bounded Work List response pinned to one project revision.
#[derive(Clone, Debug, Eq, PartialEq, Serialize, Deserialize)]
pub struct WorkListProjection {
    pub capability_id: String,
    pub project_id: Uuid,
    pub revision: u64,
    pub query: String,
    pub items: Vec<WorkListItemProjection>,
    pub total_matches: usize,
    pub truncated: bool,
}

/// Invalid Work List input.
#[derive(Clone, Debug, Error, Eq, PartialEq)]
pub enum WorkListError {
    #[error("query must not exceed 200 characters")]
    QueryTooLong,
    #[error("limit must be between 1 and {MAX_WORK_ITEM_LIMIT}")]
    InvalidLimit,
}

/// Build a cross-source Work List projection without introducing state.
pub fn project_work_list(
    snapshot: &ProjectSnapshot,
    github_items: &[GitHubWorkItem],
    query: &str,
    limit: usize,
) -> Result<WorkListProjection, WorkListError> {
    if query.chars().count() > 200 {
        return Err(WorkListError::QueryTooLong);
    }
    if limit == 0 || limit > MAX_WORK_ITEM_LIMIT {
        return Err(WorkListError::InvalidLimit);
    }
    let normalized_query = query.trim().to_lowercase();
    let mut items = Vec::new();

    for task in &snapshot.tasks {
        if !matches_query(
            &normalized_query,
            &[task.title.as_str(), &task.id.to_string()],
        ) {
            continue;
        }
        items.push(WorkListItemProjection {
            source: WorkItemSource::KshiftTask,
            id: task.id.to_string(),
            title: task.title.clone(),
            state: Some(task_status_name(task.status).to_owned()),
            task_status: Some(task.status),
            task_priority: Some(task.priority),
            assignees: task.assignee_ids.clone(),
            github_kind: None,
            github_assignee_login: None,
            source_url: None,
            updated_at: Some(task.updated_at),
            entity_version: Some(task.version),
        });
    }

    for item in github_items {
        if !matches_query(&normalized_query, &[item.title.as_str(), item.id.as_str()]) {
            continue;
        }
        items.push(WorkListItemProjection {
            source: WorkItemSource::GitHub,
            id: item.id.clone(),
            title: item.title.clone(),
            state: item.state.clone(),
            task_status: None,
            task_priority: None,
            assignees: Vec::new(),
            github_kind: Some(item.kind),
            github_assignee_login: item.assignee_login.clone(),
            source_url: Some(item.source_url.clone()),
            updated_at: item.updated_at,
            entity_version: None,
        });
    }

    items.sort_by(|left, right| {
        source_rank(&left.source)
            .cmp(&source_rank(&right.source))
            .then_with(|| left.title.to_lowercase().cmp(&right.title.to_lowercase()))
            .then_with(|| left.id.cmp(&right.id))
    });
    let total_matches = items.len();
    items.truncate(limit);
    Ok(WorkListProjection {
        capability_id: WORK_ITEM_SEARCH_CAPABILITY_ID.to_owned(),
        project_id: snapshot.project.id,
        revision: snapshot.project.current_revision,
        query: query.trim().to_owned(),
        truncated: total_matches > items.len(),
        items,
        total_matches,
    })
}

fn matches_query(query: &str, values: &[&str]) -> bool {
    query.is_empty()
        || values
            .iter()
            .any(|value| value.to_lowercase().contains(query))
}

fn task_status_name(status: TaskStatus) -> &'static str {
    match status {
        TaskStatus::Todo => "todo",
        TaskStatus::InProgress => "in_progress",
        TaskStatus::Blocked => "blocked",
        TaskStatus::Done => "done",
    }
}

fn source_rank(source: &WorkItemSource) -> u8 {
    match source {
        WorkItemSource::KshiftTask => 0,
        WorkItemSource::GitHub => 1,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use chrono::TimeZone;

    fn task(id: Uuid, title: &str, status: TaskStatus) -> domain::Task {
        domain::Task {
            id,
            project_id: Uuid::new_v4(),
            title: title.to_owned(),
            description_markdown: String::new(),
            status,
            priority: TaskPriority::Medium,
            assignee_ids: Vec::new(),
            planned_on: chrono::NaiveDate::from_ymd_opt(2026, 12, 2).unwrap(),
            starts_on: None,
            due_on: None,
            tags: Vec::new(),
            parent_task_id: None,
            dependency_task_ids: Vec::new(),
            version: 1,
            created_by: Uuid::new_v4(),
            updated_by: Uuid::new_v4(),
            created_at: Utc.with_ymd_and_hms(2026, 12, 2, 0, 0, 0).unwrap(),
            updated_at: Utc.with_ymd_and_hms(2026, 12, 2, 1, 0, 0).unwrap(),
            time_block: None,
            reminder_minutes_before: None,
            repeat_rule: None,
            travel_minutes_before: None,
        }
    }

    fn snapshot(tasks: Vec<domain::Task>) -> ProjectSnapshot {
        let project_id = Uuid::new_v4();
        ProjectSnapshot {
            project: domain::Project {
                id: project_id,
                name: "Work".to_owned(),
                time_zone: "UTC".to_owned(),
                current_revision: 2,
                workspace_id: None,
                created_at: Utc::now(),
                updated_at: Utc::now(),
            },
            members: Vec::new(),
            tasks,
            audit: Vec::new(),
            generated_at: Utc::now(),
        }
    }

    #[test]
    fn combines_tasks_and_github_objects_without_a_new_store() {
        let task = task(Uuid::new_v4(), "Fix login", TaskStatus::Todo);
        let result = project_work_list(
            &snapshot(vec![task]),
            &[GitHubWorkItem {
                id: "issue-7".to_owned(),
                kind: GitHubObjectKind::Issue,
                title: "Fix login in GitHub".to_owned(),
                state: Some("open".to_owned()),
                assignee_login: Some("octocat".to_owned()),
                source_url: "https://github.com/acme/project/issues/7".to_owned(),
                updated_at: None,
            }],
            "fix",
            10,
        )
        .unwrap();
        assert_eq!(result.capability_id, WORK_ITEM_SEARCH_CAPABILITY_ID);
        assert_eq!(result.total_matches, 2);
        assert_eq!(result.items[0].source, WorkItemSource::KshiftTask);
        assert_eq!(result.items[1].source, WorkItemSource::GitHub);
    }

    #[test]
    fn applies_a_deterministic_limit_and_truncation_flag() {
        let tasks = (0..3)
            .map(|index| task(Uuid::new_v4(), &format!("Task {index}"), TaskStatus::Todo))
            .collect();
        let result = project_work_list(&snapshot(tasks), &[], "", 2).unwrap();
        assert_eq!(result.items.len(), 2);
        assert_eq!(result.total_matches, 3);
        assert!(result.truncated);
    }
}
