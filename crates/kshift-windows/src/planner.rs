//! Presentation rules shared by the Windows planner views. No write validation lives here.

use std::borrow::Cow;
use std::cmp::{Ordering, Reverse};
use std::collections::{BTreeMap, BTreeSet};

use chrono::{DateTime, Datelike, Months, NaiveDate, Utc, Weekday};
use chrono_tz::Tz;
use icu_normalizer::ComposingNormalizer;

use crate::model::{Member, Priority, Status, Task};
use crate::schedule::parse_date;

#[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
pub enum Mode {
    #[default]
    Schedule,
    Board,
    Calendar,
    Table,
}

impl Mode {
    pub const ALL: [Self; 4] = [Self::Schedule, Self::Board, Self::Calendar, Self::Table];

    pub fn key(self) -> &'static str {
        match self {
            Self::Schedule => "schedule",
            Self::Board => "board",
            Self::Calendar => "calendar",
            Self::Table => "table",
        }
    }

    pub fn from_key(key: &str) -> Option<Self> {
        Self::ALL.into_iter().find(|mode| mode.key() == key)
    }

    pub fn label(self) -> &'static str {
        match self {
            Self::Schedule => "人员排期",
            Self::Board => "看板",
            Self::Calendar => "日历",
            Self::Table => "表格",
        }
    }
}

#[derive(Clone, Copy, Debug, Default, Eq, PartialEq)]
pub enum Sort {
    #[default]
    Manual,
    Priority,
    Title,
    RecentlyUpdated,
}

impl Sort {
    pub const ALL: [Self; 4] = [
        Self::Manual,
        Self::Priority,
        Self::Title,
        Self::RecentlyUpdated,
    ];

    pub fn label(self) -> &'static str {
        match self {
            Self::Manual => "手动顺序",
            Self::Priority => "优先级",
            Self::Title => "标题",
            Self::RecentlyUpdated => "最近更新",
        }
    }
}

#[derive(Default)]
pub struct Filter {
    pub query: String,
    pub assignees: BTreeSet<String>,
    pub unassigned: bool,
    pub statuses: BTreeSet<Status>,
    pub priorities: BTreeSet<Priority>,
    pub tags: BTreeSet<String>,
}

impl Filter {
    pub fn is_active(&self) -> bool {
        !self.query.trim().is_empty()
            || self.has_assignee_filter()
            || !self.statuses.is_empty()
            || !self.priorities.is_empty()
            || !self.tags.is_empty()
    }

    fn has_assignee_filter(&self) -> bool {
        self.unassigned || !self.assignees.is_empty()
    }
}

pub struct Planner {
    pub mode: Mode,
    pub selected_date: NaiveDate,
    pub filter: Filter,
    pub sort: Sort,
}

impl Planner {
    pub fn new(selected_date: NaiveDate) -> Self {
        Self {
            mode: Mode::default(),
            selected_date,
            filter: Filter::default(),
            sort: Sort::default(),
        }
    }

    pub fn tasks<'a>(&self, tasks: &'a [Task]) -> ViewTasks<'a> {
        let filter = &self.filter;
        let query = search_key(filter.query.trim());
        let nfc = ComposingNormalizer::new_nfc();
        let selected_tags: BTreeSet<_> = filter.tags.iter().map(|tag| nfc.normalize(tag)).collect();
        // RustClient.swift assigns position from the snapshot index, not from a JSON field.
        let manual: Vec<_> = tasks
            .iter()
            .filter(|task| {
                (!filter.has_assignee_filter()
                    || (filter.unassigned && task.assignee_ids.is_empty())
                    || task
                        .assignee_ids
                        .iter()
                        .any(|id| filter.assignees.contains(id)))
                    && (filter.statuses.is_empty() || filter.statuses.contains(&task.status))
                    && (filter.priorities.is_empty() || filter.priorities.contains(&task.priority))
                    && (selected_tags.is_empty()
                        || task
                            .tags
                            .iter()
                            .any(|tag| selected_tags.contains(&nfc.normalize(tag))))
                    && (query.is_empty()
                        || search_key(&format!(
                            "{} {} {}",
                            task.title,
                            task.description_markdown,
                            task.tags.join(" ")
                        ))
                        .contains(&query))
            })
            .collect();
        ViewTasks {
            manual,
            sort: self.sort,
            selected_date: self.selected_date,
            show_empty_unassigned: !filter.has_assignee_filter(),
        }
    }
}

pub struct BoardColumn<'a> {
    pub member: Option<&'a Member>,
    pub tasks: Vec<&'a Task>,
}

pub struct ViewTasks<'a> {
    manual: Vec<&'a Task>,
    sort: Sort,
    selected_date: NaiveDate,
    show_empty_unassigned: bool,
}

impl<'a> ViewTasks<'a> {
    pub fn table(&self) -> Vec<&'a Task> {
        let mut rows = self.manual.clone();
        match self.sort {
            Sort::Manual => (),
            Sort::Priority => rows.sort_by_key(|task| Reverse(task.priority)),
            Sort::Title => {
                let mut keyed: Vec<_> = rows
                    .into_iter()
                    .map(|t| (search_key(&t.title), t))
                    .collect();
                keyed.sort_by(|a, b| title_order(a.0.as_bytes(), b.0.as_bytes()));
                rows = keyed.into_iter().map(|(_, task)| task).collect();
            }
            Sort::RecentlyUpdated => {
                rows.sort_by_cached_key(|&task| Reverse(timestamp_key(&task.updated_at)));
            }
        }
        rows
    }

    pub fn board(&self, members: &'a [Member]) -> Vec<BoardColumn<'a>> {
        let mut by_person: BTreeMap<&str, Vec<&Task>> = BTreeMap::new();
        let mut unassigned = Vec::new();
        for task in self.selected_day() {
            if task.assignee_ids.is_empty() {
                unassigned.push(task);
            } else {
                for id in &task.assignee_ids {
                    by_person.entry(id).or_default().push(task);
                }
            }
        }
        let mut columns: Vec<_> = members
            .iter()
            .map(|member| BoardColumn {
                member: Some(member),
                tasks: by_person
                    .remove(member.user_id.as_str())
                    .unwrap_or_default(),
            })
            .collect();
        if self.show_empty_unassigned || !unassigned.is_empty() {
            columns.push(BoardColumn {
                member: None,
                tasks: unassigned,
            });
        }
        columns
    }

    pub fn calendar_counts(&self) -> BTreeMap<NaiveDate, usize> {
        let mut counts = BTreeMap::new();
        for date in self
            .manual
            .iter()
            .filter_map(|task| parse_date(due_date(task)))
        {
            *counts.entry(date).or_default() += 1;
        }
        counts
    }

    pub fn calendar_day(&self) -> Vec<&'a Task> {
        let mut tasks: Vec<_> = self.selected_day().collect();
        tasks.sort_by_key(|task| std::cmp::Reverse(task.priority));
        tasks
    }

    pub fn is_empty(&self) -> bool {
        self.manual.is_empty()
    }

    fn selected_day(&self) -> impl Iterator<Item = &'a Task> + '_ {
        let date = self.selected_date.format("%Y-%m-%d").to_string();
        self.manual
            .iter()
            .copied()
            .filter(move |task| due_date(task) == date)
    }
}

/// Same natural-date projection as the macOS RustClient; do not convert to a timestamp.
pub fn due_date(task: &Task) -> &str {
    task.due_on.as_deref().unwrap_or(&task.planned_on)
}

/// Task badge tint for Board, Calendar and Table (not the Schedule badge).
pub fn status_badge_color(status: Status) -> u32 {
    match status {
        Status::Blocked => 0xFF_9F_0A,
        other => crate::schedule::status_color(other),
    }
}

/// The same instant can fall on different natural dates in different projects.
pub fn project_today(now: DateTime<Utc>, time_zone: &str) -> NaiveDate {
    now.with_timezone(&time_zone.parse::<Tz>().unwrap_or(Tz::UTC))
        .date_naive()
}

pub fn shift_month(date: NaiveDate, previous: bool) -> NaiveDate {
    let shifted = if previous {
        date.checked_sub_months(Months::new(1))
    } else {
        date.checked_add_months(Months::new(1))
    };
    shifted.unwrap_or(date)
}

/// Month cells in display order, with leading blanks aligned to the first weekday.
pub fn month_cells(date: NaiveDate, first_weekday: Weekday) -> Vec<Option<NaiveDate>> {
    let first = date.with_day(1).expect("each month starts on day 1");
    let leading = first.weekday().days_since(first_weekday);
    let mut cells = vec![None; leading as usize];
    cells.extend((1..=31).map_while(|day| date.with_day(day)).map(Some));
    cells.resize(cells.len().next_multiple_of(7), None);
    cells
}

/// NFC-normalized, case-sensitive, unique choices without rewriting the snapshot.
pub fn tag_options(tasks: &[Task]) -> BTreeSet<Cow<'_, str>> {
    let nfc = ComposingNormalizer::new_nfc();
    tasks
        .iter()
        .flat_map(|task| &task.tags)
        .map(|tag| nfc.normalize(tag))
        .collect()
}

// Keep these with PlannerQuery.swift; both run the shared parity fixture.
fn timestamp_key(value: &str) -> Option<(i64, &str)> {
    let bytes = value.as_bytes();
    // Chrono also accepts a space separator and models leap seconds. Neither
    // belongs to the wire profile used for recently-updated sorting.
    if !value.is_ascii()
        || !matches!(bytes.get(10), Some(b'T' | b't'))
        || !matches!(bytes.get(17), Some(b'0'..=b'5'))
    {
        return None;
    }
    let parsed = DateTime::parse_from_rfc3339(value).ok()?;
    // Compare the exact fraction rather than Chrono's nanosecond truncation.
    let fraction = value.get(19..)?.strip_prefix('.').map_or("", |rest| {
        let end = rest.bytes().take_while(u8::is_ascii_digit).count();
        rest[..end].trim_end_matches('0')
    });
    Some((parsed.timestamp(), fraction))
}

fn search_key(value: &str) -> String {
    let nfc = ComposingNormalizer::new_nfc();
    let lower: String = nfc
        .normalize(value)
        .chars()
        .flat_map(char::to_lowercase)
        .collect();
    nfc.normalize(&lower).into_owned()
}

fn title_order(mut a: &[u8], mut b: &[u8]) -> Ordering {
    while let (Some(&x), Some(&y)) = (a.first(), b.first()) {
        if x.is_ascii_digit() && y.is_ascii_digit() {
            let (left, rest_a) = digit_run(a);
            let (right, rest_b) = digit_run(b);
            let order = left.len().cmp(&right.len()).then_with(|| left.cmp(right));
            if !order.is_eq() {
                return order;
            }
            (a, b) = (rest_a, rest_b);
        } else {
            if x != y {
                return x.cmp(&y);
            }
            (a, b) = (&a[1..], &b[1..]);
        }
    }
    a.len().cmp(&b.len())
}

fn digit_run(bytes: &[u8]) -> (&[u8], &[u8]) {
    let end = bytes.iter().take_while(|b| b.is_ascii_digit()).count();
    let start = bytes[..end].iter().take_while(|&&b| b == b'0').count();
    (&bytes[start..end], &bytes[end..])
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::model::{self, Snapshot};

    fn fixture() -> Snapshot {
        model::parse(include_str!("../fixtures/snapshot.json")).unwrap()
    }

    fn date(value: &str) -> NaiveDate {
        parse_date(value).unwrap()
    }

    fn titles<'a>(tasks: &[&'a Task]) -> Vec<&'a str> {
        tasks.iter().map(|task| task.title.as_str()).collect()
    }

    #[test]
    fn planner_badges_keep_warning_success_and_p2_distinct_from_schedule_blocked() {
        assert_eq!(status_badge_color(Status::Blocked), 0xFF_9F_0A);
        assert_eq!(status_badge_color(Status::Done), 0x30_D1_58);
        assert_eq!(
            crate::schedule::priority_color(Priority::Medium),
            0x00_66_FF
        );
        assert_eq!(crate::schedule::status_color(Status::Blocked), 0xFF_45_3A);
        assert_eq!(Status::Blocked.label(), "受阻");
    }

    #[test]
    fn views_share_filters_and_date_without_changing_their_local_order() {
        let mut snapshot = fixture();
        let mia = snapshot.members[0].user_id.clone();
        let noah = snapshot.members[1].user_id.clone();
        let tasks = &mut snapshot.tasks;
        tasks[0].assignee_ids.push(noah.clone());
        tasks[1].due_on = None;
        tasks[1].planned_on = "2026-11-25".to_owned();
        tasks[4].description_markdown = "publish this on December 1".to_owned();
        tasks[5].due_on = Some("2026-11-25".to_owned());
        let mut planner = Planner::new(date("2026-11-25"));
        planner.filter.assignees.insert(noah);
        planner.filter.unassigned = true;
        planner.sort = Sort::Title;

        planner.mode = Mode::Board;
        let columns = planner.tasks(tasks).board(&snapshot.members);
        assert_eq!(columns[0].member.unwrap().user_id, mia);
        assert_eq!(titles(&columns[0].tasks), ["Ship brief"]);
        assert_eq!(titles(&columns[1].tasks), ["Ship brief", "VoiceOver"]);
        assert_eq!(titles(&columns[3].tasks), ["Backlog grooming"]);

        planner.mode = Mode::Calendar;
        let calendar = planner.tasks(tasks);
        assert_eq!(calendar.calendar_counts()[&planner.selected_date], 3);
        assert_eq!(
            titles(&calendar.calendar_day()),
            ["Ship brief", "VoiceOver", "Backlog grooming"]
        );

        planner.mode = Mode::Table;
        let table = planner.tasks(tasks).table();
        assert_eq!(
            &titles(&table)[..4],
            ["Backlog grooming", "Review copy", "Ship brief", "VoiceOver"]
        );
        assert_eq!(planner.selected_date, date("2026-11-25"));
    }

    #[test]
    fn filters_use_or_within_each_dimension_and_and_between_dimensions() {
        let snapshot = fixture();
        let mut planner = Planner::new(date("2026-11-25"));
        planner.filter.query = "  PUBLISH  ".into();
        planner
            .filter
            .statuses
            .extend([Status::InProgress, Status::Todo]);
        planner
            .filter
            .priorities
            .extend([Priority::High, Priority::Urgent]);
        planner
            .filter
            .tags
            .extend(["audio".into(), "launch".into()]);
        assert_eq!(
            titles(&planner.tasks(&snapshot.tasks).table()),
            ["Ship brief"]
        );
        planner.filter.query = "AUDIO".into();
        assert_eq!(
            titles(&planner.tasks(&snapshot.tasks).table()),
            ["VoiceOver"]
        );
        planner.filter.unassigned = true;
        let empty = planner.tasks(&snapshot.tasks);
        assert!(empty.is_empty());
        assert!(empty.calendar_counts().is_empty());
        assert!(empty
            .board(&snapshot.members)
            .iter()
            .all(|col| col.member.is_some()));
    }

    #[test]
    fn table_sort_and_local_view_tie_breaks_follow_snapshot_position() {
        let mut snapshot = fixture();
        snapshot.tasks.truncate(3);
        for task in &mut snapshot.tasks {
            task.due_on = Some("2026-11-25".to_owned());
            task.assignee_ids = vec![snapshot.members[0].user_id.clone()];
        }
        snapshot.tasks[0].title = "Item 10".into();
        snapshot.tasks[0].priority = Priority::High;
        snapshot.tasks[0].updated_at = "2026-11-25T00:00:00Z".into();
        snapshot.tasks[1].title = "item 2".into();
        snapshot.tasks[1].updated_at = "2026-11-25T00:00:00Z".into();
        snapshot.tasks[2].title = "A task".into();
        snapshot.tasks[2].priority = Priority::Urgent;
        snapshot.tasks[2].updated_at = "2026-11-26T00:00:00Z".into();
        let mut planner = Planner::new(date("2026-11-25"));
        let tasks = &snapshot.tasks;
        for (sort, want) in [
            (Sort::Manual, ["Item 10", "item 2", "A task"]),
            (Sort::Title, ["A task", "item 2", "Item 10"]),
            (Sort::Priority, ["A task", "Item 10", "item 2"]),
            (Sort::RecentlyUpdated, ["A task", "Item 10", "item 2"]),
        ] {
            planner.sort = sort;
            let views = planner.tasks(tasks);
            assert_eq!(titles(&views.table()), want, "{sort:?}");
            assert_eq!(
                titles(&views.board(&snapshot.members)[0].tasks),
                ["Item 10", "item 2", "A task"]
            );
            assert_eq!(
                titles(&views.calendar_day()),
                ["A task", "Item 10", "item 2"]
            );
        }
    }

    #[test]
    fn shared_macos_planner_queries() {
        #[derive(serde::Deserialize)]
        struct Search {
            text: String,
            query: String,
            matches: bool,
        }
        #[derive(serde::Deserialize)]
        struct Cases {
            search: Vec<Search>,
            titles: Vec<String>,
            title_order: Vec<usize>,
            timestamps: Vec<String>,
            recent_order: Vec<usize>,
        }
        let cases: Cases =
            serde_json::from_str(include_str!("../fixtures/planner-parity.json")).unwrap();
        let mut task = fixture().tasks.remove(0);
        task.description_markdown.clear();
        task.tags.clear();
        let mut planner = Planner::new(date("2026-11-25"));
        for item in cases.search {
            task.title = item.text;
            planner.filter.query = item.query;
            assert_eq!(
                !planner.tasks(std::slice::from_ref(&task)).is_empty(),
                item.matches,
                "{:?} in {:?}",
                planner.filter.query,
                task.title
            );
        }
        planner.filter.query.clear();
        for (sort, values, expected) in [
            (Sort::Title, cases.titles, cases.title_order),
            (Sort::RecentlyUpdated, cases.timestamps, cases.recent_order),
        ] {
            planner.sort = sort;
            let tasks: Vec<_> = values
                .into_iter()
                .enumerate()
                .map(|(i, value)| Task {
                    id: i.to_string(),
                    title: value.clone(),
                    updated_at: value,
                    ..task.clone()
                })
                .collect();
            let actual: Vec<usize> = planner
                .tasks(&tasks)
                .table()
                .into_iter()
                .map(|t| t.id.parse().unwrap())
                .collect();
            assert_eq!(actual, expected, "{sort:?}");
        }
    }

    #[test]
    fn shared_snapshot_deduplicates_and_filters_equivalent_tags() {
        let snapshot =
            model::parse(include_str!("../fixtures/planner-parity-snapshot.json")).unwrap();
        let tasks = &snapshot.tasks;
        assert_eq!(
            tag_options(tasks).into_iter().collect::<Vec<_>>(),
            ["CAFÉ", "café"]
        );
        assert_ne!(tasks[0].tags[0], tasks[1].tags[0]);
        let mut planner = Planner::new(date("2026-11-25"));
        for task in &tasks[..2] {
            planner.filter.tags = BTreeSet::from([task.tags[0].clone()]);
            let matched = planner.tasks(tasks).table();
            assert_eq!(
                titles(&matched),
                [tasks[0].title.as_str(), tasks[1].title.as_str()]
            );
        }
        planner.filter.tags = BTreeSet::from(["CAFÉ".to_owned()]);
        assert_eq!(
            titles(&planner.tasks(tasks).table()),
            [tasks[2].title.as_str()]
        );
    }

    #[test]
    fn calendar_month_clamps_end_of_month_and_keeps_natural_project_days() {
        let leap_day = date("2028-02-29");
        assert_eq!(shift_month(date("2028-01-31"), false), leap_day);
        assert_eq!(shift_month(date("2027-01-31"), false), date("2027-02-28"));
        for (weekday, offset) in [(Weekday::Sun, 2), (Weekday::Mon, 1)] {
            let days = month_cells(leap_day, weekday);
            assert!(days[..offset].iter().all(Option::is_none));
            assert_eq!(days[offset], Some(date("2028-02-01")));
            assert_eq!(days.iter().flatten().count(), 29);
            assert_eq!(days.iter().flatten().last(), Some(&leap_day));
            assert_eq!(days.len() % 7, 0);
        }
        let now = "2026-11-24T23:30:00Z".parse().unwrap();
        assert_eq!(project_today(now, "Asia/Shanghai"), date("2026-11-25"));
        assert_eq!(
            project_today(now, "America/Los_Angeles"),
            date("2026-11-24")
        );
        assert_eq!(project_today(now, "unknown"), date("2026-11-24"));
    }
}
