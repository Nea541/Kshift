//! Presentation rules shared by the Windows planner views. No write validation lives here.

use std::collections::{BTreeMap, BTreeSet};

use chrono::{DateTime, Datelike, Months, NaiveDate, Utc, Weekday};
use chrono_tz::Tz;
use icu_casemap::CaseMapper;
use icu_collator::{
    options::CollatorOptions, preferences::CollationNumericOrdering, Collator, CollatorPreferences,
};
use icu_locale_core::Locale;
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
    locale: Locale,
}

impl Planner {
    pub fn new(selected_date: NaiveDate) -> Self {
        let locale = sys_locale::get_locale()
            .and_then(|locale| locale.parse().ok())
            .unwrap_or(Locale::UNKNOWN);
        Self::with_locale(selected_date, locale)
    }

    fn with_locale(selected_date: NaiveDate, locale: Locale) -> Self {
        Self {
            mode: Mode::default(),
            selected_date,
            filter: Filter::default(),
            sort: Sort::default(),
            locale,
        }
    }

    pub fn tasks<'a>(&self, tasks: &'a [Task]) -> ViewTasks<'a> {
        let filter = &self.filter;
        let turkic = matches!(self.locale.id.language.as_str(), "tr" | "az");
        let query = search_key(filter.query.trim(), turkic);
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
                    && (filter.tags.is_empty()
                        || task.tags.iter().any(|tag| filter.tags.contains(tag)))
                    && (query.is_empty()
                        || search_key(
                            &format!(
                                "{} {} {}",
                                task.title,
                                task.description_markdown,
                                task.tags.join(" ")
                            ),
                            turkic,
                        )
                        .contains(&query))
            })
            .collect();
        ViewTasks {
            manual,
            sort: self.sort,
            collation: self.locale.clone().into(),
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
    collation: CollatorPreferences,
    selected_date: NaiveDate,
    show_empty_unassigned: bool,
}

impl<'a> ViewTasks<'a> {
    pub fn table(&self) -> Vec<&'a Task> {
        let mut rows = self.manual.clone();
        match self.sort {
            Sort::Manual => (),
            Sort::Priority => rows.sort_by_key(|task| std::cmp::Reverse(task.priority)),
            Sort::Title => {
                // macOS localizedStandardCompare uses localized numeric ordering.
                let mut prefs = self.collation;
                prefs.numeric_ordering = Some(CollationNumericOrdering::True);
                let collator = Collator::try_new(prefs, CollatorOptions::default()).or_else(|_| {
                    let mut fallback = CollatorPreferences::default();
                    fallback.numeric_ordering = prefs.numeric_ordering;
                    Collator::try_new(fallback, CollatorOptions::default())
                });
                if let Ok(collator) = collator {
                    rows.sort_by(|a, b| {
                        collator
                            .compare(&a.title, &b.title)
                            .then_with(|| a.title.len().cmp(&b.title.len()))
                    });
                }
            }
            Sort::RecentlyUpdated => rows.sort_by(|a, b| b.updated_at.cmp(&a.updated_at)),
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

fn search_key(value: &str, turkic: bool) -> String {
    let nfc = ComposingNormalizer::new_nfc();
    let mapper = CaseMapper::new();
    let value = nfc.normalize(value);
    let folded = if turkic {
        mapper.fold_turkic_string(&value)
    } else {
        mapper.fold_string(&value)
    };
    nfc.normalize(&folded).into_owned()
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
        let mut planner = Planner::with_locale(date("2026-11-25"), "en-US".parse().unwrap());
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
        let mut planner = Planner::with_locale(date("2026-11-25"), "en-US".parse().unwrap());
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
        let mut planner = Planner::with_locale(date("2026-11-25"), "en-US".parse().unwrap());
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
    fn title_and_search_use_unicode_and_the_device_locale() {
        let mut snapshot = fixture();
        snapshot.tasks.truncate(3);
        snapshot.tasks[0].title = "café 10".into();
        snapshot.tasks[1].title = "café 2".into();
        snapshot.tasks[2].title = "Straße İstanbul".into();
        let mut planner = Planner::with_locale(date("2026-11-25"), "tr-TR".parse().unwrap());
        planner.filter.query = "CAFE\u{301}".into();
        planner.sort = Sort::Title;
        assert_eq!(
            titles(&planner.tasks(&snapshot.tasks).table()),
            ["café 2", "café 10"]
        );
        planner.filter.query = "CAFE".into();
        assert!(planner.tasks(&snapshot.tasks).is_empty());
        planner.filter.query = "STRASSE istanbul".into();
        assert_eq!(
            titles(&planner.tasks(&snapshot.tasks).table()),
            ["Straße İstanbul"]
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
