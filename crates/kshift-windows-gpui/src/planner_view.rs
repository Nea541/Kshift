//! gpui presentation for the planner. Queries and grouping live in `kshift_windows::planner`.

use chrono::{Datelike, Days, Weekday};
use gpui::prelude::*;
use gpui::{
    div, px, rgb, App, Context, Div, FocusHandle, IntoElement, Pixels, ScrollHandle, SharedString,
    Stateful, Window,
};
use kshift_windows::planner::{self, Filter, Mode, Sort, ViewTasks};
use std::cell::RefCell;
use std::collections::BTreeSet;
use std::rc::Rc;

use kshift_windows::model::{self, Priority, Status};
use kshift_windows::schedule;

use super::{text_on, PlannerView, ACCENT, BORDER, HEADER, MUTED, PANEL, TEXT, WARNING};

struct BoardDrag {
    task_id: String,
    title: String,
}

struct DragPreview(String);

impl gpui::Render for DragPreview {
    fn render(&mut self, _: &mut gpui::Window, _: &mut Context<Self>) -> impl IntoElement {
        div()
            .max_w(px(232.))
            .px_3()
            .py_2()
            .rounded_md()
            .bg(rgb(HEADER))
            .text_color(rgb(TEXT))
            .text_sm()
            .truncate()
            .child(self.0.clone())
    }
}

#[derive(Clone, Default)]
pub(super) struct TableViewport {
    pub(super) scroll: ScrollHandle,
    focused_layout: Rc<RefCell<Option<FocusedRowLayout>>>,
}

#[derive(PartialEq)]
struct FocusedRowLayout {
    focus: FocusHandle,
    top: Pixels,
    bottom: Pixels,
    viewport_height: Pixels,
}

impl TableViewport {
    fn request_focus_reveal(&self) {
        *self.focused_layout.borrow_mut() = None;
    }

    fn reveal_focused_row(
        &self,
        focused_row: Option<&(usize, FocusHandle)>,
        window: &Window,
        cx: &mut App,
    ) {
        let viewport = self.scroll.bounds();
        let layout = focused_row.and_then(|(index, focus)| {
            // Child 0 is the header. These bounds do not include the scroll offset.
            let row = self.scroll.bounds_for_item(index + 1)?;
            Some(FocusedRowLayout {
                focus: focus.clone(),
                top: row.top() - viewport.top(),
                bottom: row.bottom() - viewport.top(),
                viewport_height: viewport.size.height,
            })
        });
        let mut last = self.focused_layout.borrow_mut();
        if *last == layout {
            // Manual scrolling does not change focus or layout; do not snap it back.
            return;
        }
        *last = layout;
        let Some(row) = last.as_ref() else { return };
        let offset = self.scroll.offset();
        let y = if row.top + offset.y < px(0.) || row.bottom - row.top > row.viewport_height {
            -row.top
        } else if row.bottom + offset.y > row.viewport_height {
            row.viewport_height - row.bottom
        } else {
            return;
        };
        let y = y.clamp(-self.scroll.max_offset().height, px(0.));
        if offset.y == y {
            return;
        }
        let scroll = self.scroll.clone();
        let focus = row.focus.clone();
        // The current frame has already prepainted its hitboxes. Change the offset
        // after that frame so paint and hit testing always use the same offset.
        window.defer(cx, move |window, _| {
            if focus.is_focused(window) && scroll.offset() == offset {
                scroll.set_offset(gpui::point(offset.x, y));
                window.refresh();
            }
        });
    }
}

impl PlannerView {
    pub(super) fn render_planner_toolbar(&self, cx: &mut Context<Self>) -> Div {
        let mut tabs = div().flex().gap_2();
        for mode in Mode::ALL {
            tabs = tabs.child(
                control(mode.label(), mode.label(), self.planner.mode == mode).on_click(
                    cx.listener(move |this, _, window, cx| {
                        this.select_mode(mode, window, cx);
                    }),
                ),
            );
        }
        let mut toolbar = div().flex().flex_col().gap_2().child(tabs);
        if self.planner.mode == Mode::Schedule {
            let date = self.schedule_selected_date;
            return toolbar.child(
                div()
                    .flex()
                    .items_center()
                    .gap_2()
                    .child(control("schedule-previous-week", "上一周", false).on_click(
                        cx.listener(|this, _, _, cx| this.navigate_schedule_week(-1, cx)),
                    ))
                    .child(div().text_color(rgb(TEXT)).child(date.to_string()))
                    .child(
                        control("schedule-next-week", "下一周", false).on_click(
                            cx.listener(|this, _, _, cx| this.navigate_schedule_week(1, cx)),
                        ),
                    )
                    .child(
                        control("schedule-today", "今天", date == self.today).on_click(
                            cx.listener(|this, _, _, cx| {
                                this.today = this.clock.today();
                                this.select_schedule_date(this.today, cx);
                            }),
                        ),
                    ),
            );
        }
        let date = self.planner.selected_date;
        let mut actions = div().flex().items_center().flex_wrap().gap_2();
        if self.planner.mode != Mode::Table {
            let step = if self.planner.mode == Mode::Calendar {
                "月"
            } else {
                "日"
            };
            actions =
                actions
                    .child(
                        control("date-prev", format!("上一{step}"), false)
                            .on_click(cx.listener(|this, _, _, cx| this.navigate_date(true, cx))),
                    )
                    .child(div().text_color(rgb(TEXT)).child(date.to_string()))
                    .child(
                        control("date-next", format!("下一{step}"), false)
                            .on_click(cx.listener(|this, _, _, cx| this.navigate_date(false, cx))),
                    )
                    .child(control("date-today", "今天", date == self.today).on_click(
                        cx.listener(|this, _, _, cx| {
                            this.today = this.clock.today();
                            this.planner.selected_date = this.today;
                            cx.notify();
                        }),
                    ));
        }
        let filter = &self.planner.filter;
        actions = actions.child(self.search.clone()).child(
            control(
                "filters",
                if filter.is_active() {
                    "筛选 · 已启用"
                } else {
                    "筛选"
                },
                self.show_filters,
            )
            .on_click(cx.listener(|this, _, _, cx| {
                this.show_filters = !this.show_filters;
                cx.notify();
            })),
        );
        if filter.is_active() {
            actions = actions.child(control("filters-reset", "清除条件", false).on_click(
                cx.listener(|this, _, window, cx| {
                    this.retire_ime(window);
                    this.planner.filter = Filter::default();
                    this.search.update(cx, |input, cx| input.clear(cx));
                    cx.notify();
                }),
            ));
        }
        if self.planner.mode == Mode::Table {
            let mut sorts = filter_line("排序");
            for sort in Sort::ALL {
                sorts = sorts.child(
                    control(sort.label(), sort.label(), self.planner.sort == sort).on_click(
                        cx.listener(move |this, _, _, cx| {
                            this.planner.sort = sort;
                            cx.notify();
                        }),
                    ),
                );
            }
            toolbar = toolbar.child(sorts);
        }
        toolbar = toolbar.child(actions);
        if self.show_filters {
            toolbar = toolbar.child(self.render_filters(cx));
        }
        toolbar
    }

    fn render_filters(&self, cx: &mut Context<Self>) -> impl IntoElement {
        let filter = &self.planner.filter;
        let mut people = filter_line("负责人").child(
            control("filter-unassigned", "未分配", filter.unassigned).on_click(cx.listener(
                |this, _, _, cx| {
                    this.planner.filter.unassigned = !this.planner.filter.unassigned;
                    cx.notify();
                },
            )),
        );
        for member in &self.members {
            let id = member.user_id.clone();
            people = people.child(
                control(
                    format!("filter-person-{id}"),
                    member.display_name.clone(),
                    filter.assignees.contains(&id),
                )
                .on_click(cx.listener(move |this, _, _, cx| {
                    toggle(&mut this.planner.filter.assignees, id.clone());
                    cx.notify();
                })),
            );
        }
        let mut statuses = filter_line("状态");
        for status in [
            Status::Todo,
            Status::InProgress,
            Status::Blocked,
            Status::Done,
        ] {
            statuses = statuses.child(
                control(
                    status.label(),
                    status.label(),
                    filter.statuses.contains(&status),
                )
                .on_click(cx.listener(move |this, _, _, cx| {
                    toggle(&mut this.planner.filter.statuses, status);
                    cx.notify();
                })),
            );
        }
        let mut priorities = filter_line("优先级");
        for priority in [
            Priority::Urgent,
            Priority::High,
            Priority::Medium,
            Priority::Low,
        ] {
            priorities = priorities.child(
                control(
                    priority.badge(),
                    priority.badge(),
                    filter.priorities.contains(&priority),
                )
                .on_click(cx.listener(move |this, _, _, cx| {
                    toggle(&mut this.planner.filter.priorities, priority);
                    cx.notify();
                })),
            );
        }
        let tags = planner::tag_options(&self.tasks);
        let mut panel = div()
            .id("planner-filters")
            .max_h(px(144.))
            .overflow_y_scroll()
            .flex()
            .flex_col()
            .gap_1()
            .p_2()
            .rounded_md()
            .bg(rgb(PANEL))
            .child(people)
            .child(statuses)
            .child(priorities);
        if !tags.is_empty() {
            let mut tag_line = filter_line("标签");
            for tag in tags {
                let tag = tag.into_owned();
                tag_line = tag_line.child(
                    control(
                        format!("filter-tag-{tag}"),
                        tag.clone(),
                        filter.tags.contains(&tag),
                    )
                    .on_click(cx.listener(move |this, _, _, cx| {
                        toggle(&mut this.planner.filter.tags, tag.clone());
                        cx.notify();
                    })),
                );
            }
            panel = panel.child(tag_line);
        }
        panel
    }

    fn navigate_date(&mut self, previous: bool, cx: &mut Context<Self>) {
        let date = self.planner.selected_date;
        self.planner.selected_date = if self.planner.mode == Mode::Calendar {
            planner::shift_month(date, previous)
        } else if previous {
            date.checked_sub_days(Days::new(1)).unwrap_or(date)
        } else {
            date.checked_add_days(Days::new(1)).unwrap_or(date)
        };
        cx.notify();
    }

    pub(super) fn render_planner_content(
        &mut self,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) -> Div {
        match self.planner.mode {
            Mode::Board => self.render_board(&self.planner.tasks(&self.tasks), cx),
            Mode::Calendar => self.render_calendar(&self.planner.tasks(&self.tasks), cx),
            Mode::Table => self.render_table(window, cx),
            Mode::Schedule => self.render_schedule(cx),
        }
    }

    fn render_board(&self, tasks: &ViewTasks<'_>, cx: &mut Context<Self>) -> Div {
        let mut columns = div().flex().items_start().gap_3();
        for column in tasks.board(&self.members) {
            let id = column
                .member
                .map_or("unassigned", |member| member.user_id.as_str());
            let title = column
                .member
                .map_or("未分配", |member| member.display_name.as_str());
            let mut card_list = div()
                .debug_selector(|| format!("board-column-{id}"))
                .flex()
                .flex_col()
                .w(px(232.))
                .flex_none()
                .gap_2()
                .p_3()
                .bg(rgb(PANEL))
                .rounded_md()
                .child(
                    div()
                        .text_color(rgb(TEXT))
                        .child(format!("{title} · {} 项", column.tasks.len())),
                );
            if self.source.can_edit() {
                let assignee = column.member.map(|m| m.user_id.clone());
                card_list = card_list
                    .drag_over::<BoardDrag>(|style, _, _, _| style.bg(rgb(HEADER)))
                    .on_drop(cx.listener(move |this, drag: &BoardDrag, window, cx| {
                        this.reassign_from_board(&drag.task_id, assignee.as_deref(), window, cx);
                    }));
            }
            if column.tasks.is_empty() {
                card_list = card_list.child(empty("没有匹配任务"));
            }
            for task in column.tasks {
                let mut card = self
                    .task_button(format!("board-{id}-{}", task.id), task, cx)
                    .child(summary(task));
                if self.source.can_edit() {
                    card = card.on_drag(
                        BoardDrag {
                            task_id: task.id.clone(),
                            title: task.title.clone(),
                        },
                        |drag, _, _, cx| cx.new(|_| DragPreview(drag.title.clone())),
                    );
                }
                card_list = card_list.child(card);
            }
            columns = columns.child(card_list);
        }
        div()
            .flex_1()
            .min_h_0()
            .child(scroll("board-view").child(columns))
    }

    fn render_calendar(&self, tasks: &ViewTasks<'_>, cx: &mut Context<Self>) -> Div {
        let selected = self.planner.selected_date;
        let counts = tasks.calendar_counts();
        let weekdays = ["日", "一", "二", "三", "四", "五", "六"];
        let mut week_header = div().flex().gap_1().text_color(rgb(MUTED));
        for weekday in weekdays {
            week_header = week_header.child(div().flex_1().min_w_0().text_center().child(weekday));
        }
        let mut grid = div()
            .flex()
            .flex_col()
            .gap_1()
            .p_2()
            .bg(rgb(PANEL))
            .rounded_md()
            .child(week_header);
        for week in planner::month_cells(selected, Weekday::Sun).chunks(7) {
            let mut row = div().flex().gap_1();
            for date in week {
                let mut day = div().flex_1().min_w_0();
                if let Some(date) = *date {
                    let count = counts.get(&date).copied().unwrap_or(0);
                    let today_label = if date == self.today { " · 今天" } else { "" };
                    let label = if count > 0 {
                        format!("{}{today_label} · {count} 项", date.day())
                    } else {
                        format!("{}{today_label}", date.day())
                    };
                    day = day.child(
                        control(format!("calendar-day-{date}"), label, date == selected)
                            .w_full()
                            .h(px(46.))
                            .truncate()
                            .on_click(cx.listener(move |this, _, _, cx| {
                                this.planner.selected_date = date;
                                cx.notify();
                            })),
                    );
                }
                row = row.child(day);
            }
            grid = grid.child(row);
        }
        let day_tasks = tasks.calendar_day();
        let mut detail = div()
            .flex()
            .flex_col()
            .gap_2()
            .p_3()
            .rounded_md()
            .bg(rgb(PANEL))
            .child(
                div()
                    .text_color(rgb(TEXT))
                    .child(format!("{selected} · {} 项任务", day_tasks.len())),
            );
        if day_tasks.is_empty() {
            detail = detail.child(empty("这一天没有匹配任务。"));
        }
        for task in day_tasks {
            detail = detail.child(
                self.task_button(format!("calendar-task-{}", task.id), task, cx)
                    .child(summary(task)),
            );
        }
        div().flex_1().min_h_0().child(
            scroll("calendar-view")
                .child(div().flex().flex_col().gap_3().child(grid).child(detail)),
        )
    }

    fn render_table(&mut self, window: &mut Window, cx: &mut Context<Self>) -> Div {
        const WIDTHS: [f32; 6] = [248., 94., 70., 132., 104., 64.];
        let min_width = px(WIDTHS.iter().sum::<f32>() + 16.);
        let tasks = self.planner.tasks(&self.tasks).table();
        // GPUI focus is the only selection. Reuse it by task ID, not by row index:
        // sorting can move the focused task without transferring focus to a different task.
        let mut previous = std::mem::take(&mut self.table_row_focus);
        let row_focus: Vec<_> = tasks
            .iter()
            .map(|task| {
                let (id, focus) = previous
                    .remove_entry(&task.id)
                    .unwrap_or_else(|| (task.id.clone(), cx.focus_handle().tab_stop(true)));
                self.table_row_focus.insert(id, focus.clone());
                focus
            })
            .collect();
        if previous.values().any(|focus| focus.is_focused(window)) {
            // A filter or snapshot removed the focused row. Don't activate a replacement row
            // or reset focus if the user is typing into search.
            self.focus_handle.focus(window);
        }
        let mut header = div()
            .min_w(min_width)
            .flex_shrink_0()
            .flex()
            .items_center()
            .px_2()
            .h(px(36.))
            .bg(rgb(HEADER));
        for (label, width) in ["任务", "状态", "优先级", "负责人", "日期", "版本"]
            .into_iter()
            .zip(WIDTHS)
        {
            header = header.child(cell(label, width).text_color(rgb(MUTED)));
        }
        let focused_row = row_focus
            .iter()
            .enumerate()
            .find(|(_, focus)| focus.is_focused(window))
            .map(|(index, focus)| (index, focus.clone()));
        let viewport = self.table_viewport.clone();
        let mut rows = scroll_surface(
            div().on_children_prepainted(move |_, window, cx| {
                viewport.reveal_focused_row(focused_row.as_ref(), window, cx);
            }),
            "table-view",
        )
        .track_scroll(&self.table_viewport.scroll)
        .flex()
        .flex_col()
        .child(header);
        if tasks.is_empty() {
            rows = rows.child(empty("没有匹配任务，请修改搜索词或筛选条件。").min_w(min_width));
        }
        for (task, focus) in tasks.into_iter().zip(&row_focus) {
            let assignees = if task.assignee_ids.is_empty() {
                "未分配".to_owned()
            } else {
                task.assignee_ids
                    .iter()
                    .map(|id| {
                        self.members
                            .iter()
                            .find(|p| &p.user_id == id)
                            .map_or(id.as_str(), |p| p.display_name.as_str())
                    })
                    .collect::<Vec<_>>()
                    .join("、")
            };
            rows = rows.child(
                self.task_button(format!("table-task-{}", task.id), task, cx)
                    .track_focus(focus)
                    .min_w(min_width)
                    .flex_shrink_0()
                    .flex()
                    .items_center()
                    .h(px(46.))
                    .child(cell(task.title.clone(), WIDTHS[0]))
                    .child(cell(status_badge(task), WIDTHS[1]))
                    .child(cell(priority_badge(task), WIDTHS[2]))
                    .child(cell(assignees, WIDTHS[3]))
                    .child(cell(planner::due_date(task).to_owned(), WIDTHS[4]))
                    .child(cell(format!("v{}", task.version), WIDTHS[5])),
            );
        }
        let rows = rows.on_key_down(cx.listener(
            move |this, event: &gpui::KeyDownEvent, window, cx| {
                if this.editor.is_some() || event.keystroke.modifiers.modified() {
                    return;
                }
                let previous = match event.keystroke.key.as_str() {
                    "up" => true,
                    "down" => false,
                    // GPUI activates the focused row's existing click callback on Enter.
                    _ => return,
                };
                let Some(current) = row_focus.iter().position(|focus| focus.is_focused(window))
                else {
                    return;
                };
                let next = if previous {
                    current.saturating_sub(1)
                } else {
                    (current + 1).min(row_focus.len() - 1)
                };
                if next == current {
                    // A boundary arrow still requests reveal, even if wheel scrolling
                    // moved the focused row out of view without changing focus or layout.
                    this.table_viewport.request_focus_reveal();
                    cx.notify();
                } else {
                    row_focus[next].focus(window);
                }
                cx.stop_propagation();
            },
        ));
        div().flex_1().min_h_0().child(rows)
    }

    fn task_button(&self, id: String, task: &model::Task, cx: &mut Context<Self>) -> Stateful<Div> {
        let task_id = task.id.clone();
        control_surface(id, false)
            .w_full()
            .py_2()
            .on_click(cx.listener(move |this, _, window, cx| {
                this.open_editor(task_id.clone(), window, cx);
            }))
    }
}

fn toggle<T: Ord>(set: &mut BTreeSet<T>, value: T) {
    if !set.remove(&value) {
        set.insert(value);
    }
}

fn scroll(id: &'static str) -> Stateful<Div> {
    scroll_surface(div(), id)
}

fn scroll_surface(surface: Div, id: &'static str) -> Stateful<Div> {
    surface
        .id(id)
        .size_full()
        .overflow_scroll()
        .bg(rgb(PANEL))
        .rounded_md()
}

fn control(
    id: impl Into<SharedString>,
    label: impl Into<SharedString>,
    active: bool,
) -> Stateful<Div> {
    control_surface(id, active).child(label.into())
}

fn control_surface(id: impl Into<SharedString>, active: bool) -> Stateful<Div> {
    let id = id.into();
    div()
        .debug_selector(|| id.to_string())
        .id(id)
        .focusable()
        .tab_stop(true)
        .cursor_pointer()
        .min_h(px(32.))
        .px_2()
        .py_1()
        .rounded_md()
        .border_1()
        .text_sm()
        .text_color(rgb(TEXT))
        .border_color(rgb(if active { ACCENT } else { BORDER }))
        .bg(rgb(if active { 0x153864 } else { PANEL }))
        .hover(|style| style.bg(rgb(HEADER)))
        .focus(|style| style.border_color(rgb(WARNING)))
}

fn filter_line(label: &'static str) -> Div {
    div().flex().items_center().flex_wrap().gap_1().child(
        div()
            .w(px(58.))
            .text_sm()
            .text_color(rgb(MUTED))
            .child(label),
    )
}

fn empty(label: &'static str) -> Div {
    div().p_2().text_sm().text_color(rgb(MUTED)).child(label)
}

fn cell(content: impl IntoElement, width: f32) -> Div {
    div()
        .w(px(width))
        .flex_none()
        .px_1()
        .truncate()
        .text_sm()
        .child(content)
}

fn summary(task: &model::Task) -> Div {
    div()
        .flex()
        .flex_col()
        .gap_1()
        .child(
            div()
                .truncate()
                .child(SharedString::from(task.title.clone())),
        )
        .child(
            div()
                .flex()
                .gap_2()
                .child(status_badge(task))
                .child(priority_badge(task)),
        )
}

fn status_badge(task: &model::Task) -> Div {
    div()
        .flex()
        .items_center()
        .gap_1()
        .child(
            div()
                .size(px(8.))
                .flex_none()
                .rounded_full()
                .bg(rgb(planner::status_badge_color(task.status))),
        )
        .child(task.status.label())
}

fn priority_badge(task: &model::Task) -> Div {
    let color = schedule::priority_color(task.priority);
    div()
        .px_1()
        .rounded_md()
        .bg(rgb(color))
        .text_color(rgb(text_on(color)))
        .child(task.priority.badge())
}
