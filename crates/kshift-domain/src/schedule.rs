//! Natural-date scheduling rules over authoritative task inputs (never display fallbacks).
use std::collections::{BTreeMap, HashMap, HashSet, VecDeque};

use chrono::{DateTime, Days, NaiveDate, Utc};
use serde::{Deserialize, Serialize};
use uuid::Uuid;

use crate::{Task, TaskStatus};

pub const MAX_LINKED_TASKS: usize = 50;
pub const MAX_PREDICTION_TASKS: usize = 50;
const MAX_GRAPH_VISITS: usize = 100_000;
pub const PREDICTION_ALGORITHM: &str = "natural-day-critical-path/v1";

#[derive(Debug, Clone, Eq, PartialEq, Serialize, Deserialize)]
pub struct LinkedChange {
    pub task_id: Uuid,
    pub expected_version: u64,
    pub previous_starts_on: NaiveDate,
    pub previous_due_on: NaiveDate,
    pub new_starts_on: NaiveDate,
    pub new_due_on: NaiveDate,
}

pub fn linked_changes(
    project: Uuid,
    tasks: &[Task],
    root: Uuid,
    starts_on: NaiveDate,
    due_on: NaiveDate,
) -> Result<Vec<LinkedChange>, &'static str> {
    if tasks.len() > MAX_GRAPH_VISITS {
        return Err("oversized task hierarchy");
    }
    let mut children: HashMap<_, Vec<_>> = HashMap::new();
    for task in tasks {
        children.entry(task.parent_task_id).or_default().push(task);
    }
    let root = tasks
        .iter()
        .find(|task| task.id == root && task.project_id == project)
        .ok_or("root task not found in project")?;
    let (start, due) = dates(root).ok_or("root task needs authoritative start and due dates")?;
    let delta = starts_on.signed_duration_since(start).num_days();
    if delta == 0 || delta != due_on.signed_duration_since(due).num_days() {
        return Err(
            "linked reschedule must shift both dates by the same nonzero number of natural days",
        );
    }
    let mut queue = VecDeque::from([root]);
    let mut visited = HashSet::new();
    let mut changes = BTreeMap::new();
    while let Some(task) = queue.pop_front() {
        if !visited.insert(task.id)
            || task.project_id != project
            || visited.len() > MAX_GRAPH_VISITS
        {
            return Err("invalid or oversized task hierarchy");
        }
        if let Some(descendants) = children.get(&Some(task.id)) {
            queue.extend(descendants);
        }
        if task.id != root.id && task.status == TaskStatus::Done {
            continue;
        }
        if changes.len() == MAX_LINKED_TASKS {
            return Err("linked reschedule can change at most 50 tasks including the root");
        }
        let (start, due) =
            dates(task).ok_or("affected task needs authoritative start and due dates")?;
        let shift = |date: NaiveDate| {
            let magnitude = Days::new(delta.unsigned_abs());
            (if delta < 0 {
                date.checked_sub_days(magnitude)
            } else {
                date.checked_add_days(magnitude)
            })
            .filter(|date| wire_date(*date))
            .ok_or("linked reschedule date exceeds the supported range")
        };
        changes.insert(
            task.id,
            LinkedChange {
                task_id: task.id,
                expected_version: task.version,
                previous_starts_on: start,
                previous_due_on: due,
                new_starts_on: shift(start)?,
                new_due_on: shift(due)?,
            },
        );
    }
    Ok(changes.into_values().collect())
}

fn wire_date(date: NaiveDate) -> bool {
    use chrono::Datelike;
    (1..=9999).contains(&date.year())
}

fn dates(task: &Task) -> Option<(NaiveDate, NaiveDate)> {
    let (start, due) = (task.starts_on?, task.due_on?);
    (start <= due && wire_date(start) && wire_date(due)).then_some((start, due))
}

#[derive(Debug, Clone, Eq, PartialEq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum Prediction {
    Calculated {
        earliest_start: NaiveDate,
        earliest_finish: NaiveDate,
        predicted_delay_days: u64,
        basis: PredictionBasis,
    },
    Unknown {
        reason: UnknownReason,
        task_id: Uuid,
    },
    NotApplicable,
}

#[derive(Debug, Clone, Eq, PartialEq, Serialize, Deserialize)]
#[serde(tag = "kind", rename_all = "snake_case")]
pub enum PredictionBasis {
    CurrentStart,
    AsOfDate,
    Predecessor { task_id: Uuid, finish: NaiveDate },
}

#[derive(Debug, Clone, Copy, Eq, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum UnknownReason {
    InvalidPlanDates,
    MissingCompletion,
    MissingPredecessor,
    DependencyCycle,
    DateOverflow,
    BudgetExceeded,
}

/// Iterative DFS with memoization. A budget overrun cannot poison unrelated queries.
pub fn predict_schedule(
    tasks: &[Task],
    completion: &HashMap<Uuid, DateTime<Utc>>,
    tz: chrono_tz::Tz,
    as_of: NaiveDate,
    ids: &[Uuid],
) -> Vec<Prediction> {
    let graph: HashMap<_, _> = tasks.iter().map(|task| (task.id, task)).collect();
    let mut memo = HashMap::new();
    ids.iter()
        .map(|&root| {
            if graph
                .get(&root)
                .is_some_and(|task| task.status == TaskStatus::Done)
            {
                return Prediction::NotApplicable;
            }
            let mut stack = vec![(root, 0)];
            let mut visiting = HashSet::from([root]);
            let mut budget = MAX_GRAPH_VISITS;
            while let Some((id, index)) = stack.last_mut() {
                let id = *id;
                if budget == 0 {
                    return Prediction::Unknown {
                        reason: UnknownReason::BudgetExceeded,
                        task_id: id,
                    };
                }
                budget -= 1;
                if !memo.contains_key(&id) {
                    let outcome = match graph.get(&id) {
                        None => Some(Prediction::Unknown {
                            reason: UnknownReason::MissingPredecessor,
                            task_id: id,
                        }),
                        Some(task) if dates(task).is_none() => Some(Prediction::Unknown {
                            reason: UnknownReason::InvalidPlanDates,
                            task_id: id,
                        }),
                        Some(task) => {
                            if let Some(&dep) = task.dependency_task_ids.get(*index) {
                                *index += 1;
                                if !memo.contains_key(&dep)
                                    && !graph
                                        .get(&dep)
                                        .is_some_and(|task| task.status == TaskStatus::Done)
                                {
                                    if !visiting.insert(dep) {
                                        // Mark only the nodes on the active path; no unrelated root is affected.
                                        let error = Prediction::Unknown {
                                            reason: UnknownReason::DependencyCycle,
                                            task_id: dep,
                                        };
                                        for (node, _) in &stack {
                                            memo.insert(*node, error.clone());
                                        }
                                        return error;
                                    }
                                    stack.push((dep, 0));
                                }
                                continue;
                            }
                            Some(predict_one(task, &graph, completion, &memo, tz, as_of))
                        }
                    };
                    if let Some(outcome) = outcome {
                        memo.insert(id, outcome);
                    }
                }
                stack.pop();
                visiting.remove(&id);
            }
            memo[&root].clone()
        })
        .collect()
}

fn predict_one(
    task: &Task,
    graph: &HashMap<Uuid, &Task>,
    completion: &HashMap<Uuid, DateTime<Utc>>,
    memo: &HashMap<Uuid, Prediction>,
    tz: chrono_tz::Tz,
    as_of: NaiveDate,
) -> Prediction {
    let (start, due) = dates(task).expect("dates checked before prediction");
    let (mut earliest_start, mut basis) = if start >= as_of {
        (start, PredictionBasis::CurrentStart)
    } else {
        (as_of, PredictionBasis::AsOfDate)
    };
    for &dep in &task.dependency_task_ids {
        let finish = if graph
            .get(&dep)
            .is_some_and(|task| task.status == TaskStatus::Done)
        {
            match completion.get(&dep) {
                Some(instant) => instant.with_timezone(&tz).date_naive(),
                None => {
                    return Prediction::Unknown {
                        reason: UnknownReason::MissingCompletion,
                        task_id: dep,
                    }
                }
            }
        } else {
            match &memo[&dep] {
                Prediction::Calculated {
                    earliest_finish, ..
                } => *earliest_finish,
                unknown => return unknown.clone(),
            }
        };
        let Some(after) = finish.succ_opt().filter(|date| wire_date(*date)) else {
            return Prediction::Unknown {
                reason: UnknownReason::DateOverflow,
                task_id: dep,
            };
        };
        if after > earliest_start {
            earliest_start = after;
            basis = PredictionBasis::Predecessor {
                task_id: dep,
                finish,
            };
        }
    }
    let duration = due.signed_duration_since(start).num_days().unsigned_abs();
    let Some(earliest_finish) = earliest_start
        .checked_add_days(Days::new(duration))
        .filter(|date| wire_date(*date))
    else {
        return Prediction::Unknown {
            reason: UnknownReason::DateOverflow,
            task_id: task.id,
        };
    };
    Prediction::Calculated {
        earliest_start,
        earliest_finish,
        predicted_delay_days: earliest_finish.signed_duration_since(due).num_days().max(0) as u64,
        basis,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::TaskPriority;

    fn day(value: &str) -> NaiveDate {
        value.parse().unwrap()
    }
    fn task(id: u128, parent: Option<u128>, status: TaskStatus) -> Task {
        let now = Utc::now();
        Task {
            id: Uuid::from_u128(id),
            project_id: Uuid::from_u128(777),
            title: format!("Task {id}"),
            description_markdown: String::new(),
            status,
            priority: TaskPriority::Medium,
            assignee_ids: vec![],
            planned_on: day("2026-10-31"),
            starts_on: Some(day("2026-10-31")),
            due_on: Some(day("2026-11-01")),
            tags: vec![],
            parent_task_id: parent.map(Uuid::from_u128),
            dependency_task_ids: vec![],
            version: 7,
            created_by: Uuid::nil(),
            updated_by: Uuid::nil(),
            created_at: now,
            updated_at: now,
            time_block: None,
            reminder_minutes_before: None,
            repeat_rule: None,
            travel_minutes_before: None,
        }
    }

    #[test]
    fn linkage_visits_deep_and_wide_trees_with_completed_intermediate_and_ignores_dependencies() {
        let root = task(1, None, TaskStatus::Todo);
        let mut tree = vec![root.clone(), task(2, Some(1), TaskStatus::Done)];
        tree.extend((3..=25).map(|id| task(id, Some(id - 1), TaskStatus::Todo)));
        tree.extend((26..=51).map(|id| task(id, Some(1), TaskStatus::Todo)));
        let mut external = task(101, None, TaskStatus::Todo);
        external.dependency_task_ids = vec![root.id];
        tree.push(external);
        for (start, due) in [("2026-11-01", "2026-11-02"), ("2026-10-30", "2026-10-31")] {
            let changes =
                linked_changes(root.project_id, &tree, root.id, day(start), day(due)).unwrap();
            assert_eq!(changes.len(), 50);
            assert_eq!(changes[1].task_id, Uuid::from_u128(3));
            assert!(changes
                .iter()
                .all(|change| change.new_starts_on == day(start)
                    && change.new_due_on == day(due)
                    && change.expected_version == 7));
        }
        assert!(linked_changes(
            root.project_id,
            &tree,
            root.id,
            day("2026-10-31"),
            day("2026-11-01")
        )
        .is_err());
        assert!(linked_changes(
            root.project_id,
            &tree,
            root.id,
            day("2026-11-01"),
            day("2026-11-03")
        )
        .is_err());
        tree[2].starts_on = None;
        assert!(linked_changes(
            root.project_id,
            &tree,
            root.id,
            day("2026-11-01"),
            day("2026-11-02")
        )
        .is_err());
        tree[2].starts_on = root.starts_on;
        tree.push(task(52, Some(1), TaskStatus::Todo));
        assert_eq!(
            linked_changes(
                root.project_id,
                &tree,
                root.id,
                day("2026-11-01"),
                day("2026-11-02")
            ),
            Err("linked reschedule can change at most 50 tasks including the root")
        );
    }

    #[test]
    fn critical_path_uses_complete_natural_day_duration_and_true_local_finish() {
        let mut a = task(1, None, TaskStatus::Done);
        a.starts_on = None; // A completed predecessor needs its real finish, not a forecast.
        let mut b = task(2, None, TaskStatus::InProgress);
        b.dependency_task_ids = vec![a.id];
        let mut c = task(3, None, TaskStatus::Blocked);
        c.dependency_task_ids = vec![b.id];
        let completed = HashMap::from([(a.id, "2026-11-01T07:00:00Z".parse().unwrap())]);
        let ids = [a.id, b.id, c.id];
        let tasks = [a, b, c];
        let calculate = |tz| predict_schedule(&tasks, &completed, tz, day("2026-10-31"), &ids);
        let west = calculate(chrono_tz::America::Los_Angeles);
        let east = calculate(chrono_tz::Pacific::Kiritimati);
        assert_eq!(west[0], Prediction::NotApplicable);
        assert_eq!(
            west[1],
            Prediction::Calculated {
                earliest_start: day("2026-11-02"),
                earliest_finish: day("2026-11-03"),
                predicted_delay_days: 2,
                basis: PredictionBasis::Predecessor {
                    task_id: ids[0],
                    finish: day("2026-11-01")
                }
            }
        );
        assert_eq!(
            west[2],
            Prediction::Calculated {
                earliest_start: day("2026-11-04"),
                earliest_finish: day("2026-11-05"),
                predicted_delay_days: 4,
                basis: PredictionBasis::Predecessor {
                    task_id: ids[1],
                    finish: day("2026-11-03")
                }
            }
        );
        assert_eq!(east, west);
        let late = HashMap::from([(ids[0], "2026-11-01T23:00:00Z".parse().unwrap())]);
        let east = predict_schedule(
            &tasks,
            &late,
            chrono_tz::Pacific::Kiritimati,
            day("2026-10-31"),
            &ids,
        );
        assert!(matches!(
            east[2],
            Prediction::Calculated {
                predicted_delay_days: 5,
                ..
            }
        ));
    }

    #[test]
    fn unknown_propagates_without_poisoning_unrelated_tasks() {
        let mut tasks = (1..=9)
            .map(|id| task(id, None, TaskStatus::Todo))
            .collect::<Vec<_>>();
        let ids = tasks.iter().map(|task| task.id).collect::<Vec<_>>();
        tasks[0].starts_on = None;
        tasks[1].dependency_task_ids = vec![ids[0]];
        tasks[2].status = TaskStatus::Done;
        tasks[3].dependency_task_ids = vec![ids[2]];
        tasks[4].dependency_task_ids = vec![ids[5]];
        tasks[5].dependency_task_ids = vec![ids[4]];
        tasks[6].dependency_task_ids = vec![Uuid::nil()];
        tasks[7].due_on = Some(day("9999-12-31"));
        let result = predict_schedule(
            &tasks,
            &HashMap::new(),
            chrono_tz::UTC,
            day("2026-11-01"),
            &ids,
        );
        for (index, reason) in [
            (0, UnknownReason::InvalidPlanDates),
            (1, UnknownReason::InvalidPlanDates),
            (3, UnknownReason::MissingCompletion),
            (4, UnknownReason::DependencyCycle),
            (5, UnknownReason::DependencyCycle),
            (6, UnknownReason::MissingPredecessor),
            (7, UnknownReason::DateOverflow),
        ] {
            assert!(
                matches!(result[index], Prediction::Unknown { reason: actual, .. } if actual == reason)
            );
        }
        assert!(matches!(
            result[8],
            Prediction::Calculated {
                predicted_delay_days: 1,
                ..
            }
        ));
    }
}
