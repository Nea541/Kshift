use super::*;
use gpui::{
    point, EntityInputHandler, Modifiers, Pixels, Point, TestAppContext, VisualTestContext,
};
use serde_json::{json, Value};
use std::sync::{
    atomic::{AtomicI64, Ordering},
    Mutex,
};

const FIXTURE: &str = include_str!("../../kshift-windows/fixtures/snapshot.json");
const PARITY_FIXTURE: &str =
    include_str!("../../kshift-windows/fixtures/planner-parity-snapshot.json");
const FIRST: &str = "aaaaaaaa-0000-4000-8000-000000000001";
const SECOND: &str = "aaaaaaaa-0000-4000-8000-000000000002";
const THIRD: &str = "aaaaaaaa-0000-4000-8000-000000000003";
const MIA: &str = "11111111-1111-4111-8111-111111111111";
const NOAH: &str = "22222222-2222-4222-8222-222222222222";
const AVA: &str = "33333333-3333-4333-8333-333333333333";
const ANCHOR: &str = "2026-11-25";

fn fixture(snapshot: &str) -> LoadedSnapshot {
    LoadedSnapshot {
        snapshot: model::parse(snapshot).unwrap(),
        server: None,
        workspace: None,
    }
}

fn center(cx: &mut VisualTestContext, selector: &'static str) -> Point<Pixels> {
    cx.run_until_parked();
    cx.debug_bounds(selector)
        .unwrap_or_else(|| panic!("element not drawn: {selector}"))
        .center()
}

fn click(cx: &mut VisualTestContext, selector: &'static str) {
    let position = center(cx, selector);
    cx.simulate_click(position, Modifiers::default());
    cx.run_until_parked();
}

fn editor_bounds(cx: &mut VisualTestContext, selector: &'static str) -> Bounds<Pixels> {
    cx.run_until_parked();
    cx.debug_bounds(selector)
        .unwrap_or_else(|| panic!("element not drawn: {selector}"))
}

fn assert_editor_footer_layout(
    cx: &mut VisualTestContext,
    notices: &[&'static str],
    actions: &[&'static str],
) {
    let panel = editor_bounds(cx, "editor-panel");
    let viewport = cx.update(|window, _| window.viewport_size());
    assert!(panel.left() >= px(0.) && panel.right() <= viewport.width);
    assert!(panel.top() >= px(0.) && panel.bottom() <= viewport.height);

    let contained = |cx: &mut VisualTestContext, selector| {
        let bounds = editor_bounds(cx, selector);
        assert!(
            bounds.left() > panel.left()
                && bounds.right() < panel.right()
                && bounds.top() > panel.top()
                && bounds.bottom() < panel.bottom(),
            "{selector}: {bounds:?} outside editor {panel:?}"
        );
        assert!(bounds.size.width > px(0.) && bounds.size.height > px(0.));
        bounds
    };
    let mut previous_bottom = panel.top();
    for &selector in notices {
        let notice = contained(cx, selector);
        assert!(
            notice.top() >= previous_bottom,
            "overlapping status copy: {selector}"
        );
        previous_bottom = notice.bottom();
    }
    let mut previous_action: Option<Bounds<Pixels>> = None;
    for &selector in actions {
        let action = contained(cx, selector);
        assert!(
            action.top() >= previous_bottom,
            "status copy overlaps {selector}"
        );
        if let Some(previous) = previous_action {
            assert!(
                action.top() >= previous.bottom() || action.left() >= previous.right(),
                "overlapping action: {selector}"
            );
        }
        previous_action = Some(action);
    }
}

fn open(
    cx: &mut TestAppContext,
    loaded: LoadedSnapshot,
    today: Option<NaiveDate>,
    view: Option<Mode>,
    path: Option<PathBuf>,
) -> (Entity<PlannerView>, &mut VisualTestContext) {
    cx.update(SearchInput::bind_keys);
    cx.add_window_view(|window, cx| {
        let planner = PlannerView::from_loaded(
            loaded,
            today,
            view,
            Weekday::Mon,
            path.map(ViewPreferences::new),
            cx,
        );
        planner.observe_input_focus(window, cx);
        planner.focus_handle.focus(window);
        planner
    })
}

#[test]
fn nls_weekday_uses_monday_zero_and_sunday_six() {
    assert_eq!(weekday_from_nls(u16::from(b'0')), Some(Weekday::Mon));
    assert_eq!(weekday_from_nls(u16::from(b'6')), Some(Weekday::Sun));
    assert_eq!(weekday_from_nls(u16::from(b'7')), None);
    assert_eq!(weekday_from_nls(0), None);
}

#[gpui::test]
fn schedule_week_controls_preserve_selected_weekday(cx: &mut TestAppContext) {
    let parse = |day: &str| day.parse::<NaiveDate>().unwrap();
    let selected = parse("2026-11-15");
    for (first_weekday, expected) in [(Weekday::Sun, "2026-11-15"), (Weekday::Mon, "2026-11-09")] {
        cx.update(SearchInput::bind_keys);
        let (view, window) = cx.add_window_view(|_, cx| {
            PlannerView::from_loaded(
                fixture(FIXTURE),
                Some(selected),
                Some(Mode::Schedule),
                first_weekday,
                None,
                cx,
            )
        });
        let state = |window: &mut VisualTestContext| {
            window.read(|cx| {
                let view = view.read(cx);
                (
                    view.schedule_selected_date,
                    view.days[0],
                    view.planner.selected_date,
                )
            })
        };
        let start = parse(expected);
        assert_eq!(state(window), (selected, start, selected));
        click(window, "schedule-previous-week");
        assert_eq!(
            state(window),
            (
                schedule::move_week(selected, -1),
                schedule::move_week(start, -1),
                selected
            )
        );
        click(window, "schedule-next-week");
        click(window, "schedule-next-week");
        assert_eq!(
            state(window),
            (
                schedule::move_week(selected, 1),
                schedule::move_week(start, 1),
                selected
            )
        );
        click(window, "schedule-today");
        assert_eq!(state(window), (selected, start, selected));
    }
}

#[gpui::test]
fn schedule_member_text_stays_above_its_divider_and_next_row(cx: &mut TestAppContext) {
    let mut loaded = fixture(FIXTURE);
    let mut empty_member = loaded.snapshot.members[2].clone();
    empty_member.user_id = "empty-member".into();
    empty_member.display_name =
        "A member with a long display name that takes multiple lines".into();
    loaded.snapshot.members.insert(2, empty_member);

    let (planner, cx) = open(
        cx,
        loaded,
        Some(ANCHOR.parse().unwrap()),
        Some(Mode::Schedule),
        None,
    );
    let viewport = size(px(1280.0), px(800.0));
    cx.simulate_resize(viewport);
    cx.run_until_parked();
    assert_eq!(cx.update(|window, _| window.viewport_size()), viewport);
    assert_eq!(
        cx.read(|cx| planner
            .read(cx)
            .rows
            .iter()
            .map(|row| { row.bars.iter().map(|bar| bar.lane + 1).max().unwrap_or(0) })
            .collect::<Vec<_>>()),
        [2, 2, 0, 1, 1],
    );

    let mut frame = |selector| {
        cx.debug_bounds(selector)
            .unwrap_or_else(|| panic!("element not drawn: {selector}"))
    };
    macro_rules! frames {
        ($id:literal) => {
            [
                frame(concat!("schedule-row:", $id)),
                frame(concat!("schedule-name:", $id)),
                frame(concat!("schedule-role:", $id)),
                frame(concat!("schedule-counts:", $id)),
                frame(concat!("schedule-sunday:", $id)),
            ]
        };
    }
    let rows = [
        frames!("11111111-1111-4111-8111-111111111111"),
        frames!("22222222-2222-4222-8222-222222222222"),
        frames!("empty-member"),
        frames!("33333333-3333-4333-8333-333333333333"),
        frames!("unassigned"),
    ];
    assert!(
        rows[2][1].size.height > rows[3][1].size.height,
        "empty member name must wrap"
    );

    for (index, [row, name, role, stats, _]) in rows.iter().enumerate() {
        // The 1 DIP bottom border occupies the last DIP of the GPUI row frame.
        let divider_top = row.bottom() - px(1.0);
        assert!(
            name.origin.y > row.origin.y,
            "row {index}: name starts outside its row"
        );
        assert!(
            name.bottom() < role.origin.y && role.bottom() < stats.origin.y,
            "row {index}: name, role and statistics must not touch"
        );
        assert!(
            stats.bottom() < divider_top,
            "row {index}: statistics hit its divider: {stats:?}, row: {row:?}"
        );
        if let Some([next, ..]) = rows.get(index + 1) {
            assert!(row.bottom() <= next.origin.y, "row {index}: rows overlap");
            assert!(
                stats.bottom() < next.origin.y,
                "row {index}: statistics enter the next member row"
            );
        }
    }
    for (index, [row, _, _, _, sunday]) in rows.iter().enumerate() {
        let divider_top = row.bottom() - px(1.0);
        assert_eq!(
            sunday.origin.y, row.origin.y,
            "row {index}: weekend fill starts at row top"
        );
        assert_eq!(
            sunday.bottom(),
            divider_top,
            "row {index}: weekend fill ends above the border"
        );
    }
}

#[gpui::test]
fn tabs_persist_per_project_across_new_planner_sessions(cx: &mut TestAppContext) {
    let directory = tempfile::tempdir().unwrap();
    let path = directory.path().to_owned();
    let date = Some(ANCHOR.parse().unwrap());
    {
        let (planner, cx) = open(cx, fixture(FIXTURE), date, None, Some(path.clone()));
        assert_eq!(cx.read(|cx| planner.read(cx).planner.mode), Mode::Schedule);
        click(cx, "日历");
        assert_eq!(cx.read(|cx| planner.read(cx).planner.mode), Mode::Calendar);
        cx.update(|window, _| window.remove_window());
    }
    let (planner, other) = open(cx, fixture(FIXTURE), date, None, Some(path.clone()));
    assert_eq!(
        other.read(|cx| planner.read(cx).planner.mode),
        Mode::Calendar
    );
    let (planner, fixed) = open(
        cx,
        fixture(FIXTURE),
        date,
        Some(Mode::Board),
        Some(path.clone()),
    );
    assert_eq!(fixed.read(|cx| planner.read(cx).planner.mode), Mode::Board);
    let mut second: Value = serde_json::from_str(FIXTURE).unwrap();
    second["project"]["id"] = json!("9f1c2d3e-0000-4000-8000-000000000002");
    let second = second.to_string();
    let (planner, second_window) = open(cx, fixture(&second), date, None, Some(path.clone()));
    assert_eq!(
        second_window.read(|cx| planner.read(cx).planner.mode),
        Mode::Schedule
    );
    click(second_window, "表格");
    let (planner, restored) = open(cx, fixture(&second), date, None, Some(path.clone()));
    assert_eq!(
        restored.read(|cx| planner.read(cx).planner.mode),
        Mode::Table
    );
    let (planner, restored) = open(cx, fixture(FIXTURE), date, None, Some(path));
    assert_eq!(
        restored.read(|cx| planner.read(cx).planner.mode),
        Mode::Calendar
    );
}

#[gpui::test]
fn ime_composition_commit_and_keyboard_selection_keep_filter_across_tabs(cx: &mut TestAppContext) {
    let mut loaded = fixture(FIXTURE);
    loaded.snapshot.tasks[0].title = "项目发布".into();
    let (planner, cx) = open(
        cx,
        loaded,
        Some(ANCHOR.parse().unwrap()),
        Some(Mode::Board),
        None,
    );
    click(cx, "planner-search");
    let search = cx.read(|cx| planner.read(cx).search.clone());
    // Exercise the platform IME protocol, not the clipboard. The OS-side candidate UI
    // and physical Microsoft Pinyin candidate keys still require the desktop acceptance.
    cx.update(|window, cx| {
        search.update(cx, |input, cx| {
            assert!(input.focus_handle(cx).is_focused(window));
            input.replace_and_mark_text_in_range(None, "fa", Some(2..2), window, cx);
            assert_eq!(input.marked_text_range(window, cx), Some(0..2));
        })
    });
    assert!(cx.read(|cx| planner.read(cx).planner.filter.query.is_empty()));
    cx.update(|window, cx| {
        search.update(cx, |input, cx| {
            input.replace_and_mark_text_in_range(None, "fabu", Some(4..4), window, cx);
            ime::deliver(ime::Delivery::Result, || {
                input.replace_text_in_range(None, "发布", window, cx)
            });
            assert!(input.marked_text_range(window, cx).is_none());
        })
    });
    cx.simulate_keystrokes("shift-left");
    cx.update(|window, cx| {
        search.update(cx, |input, cx| {
            let selection = input.selected_text_range(false, window, cx).unwrap();
            assert_eq!(selection.range, 1..2);
            assert!(selection.reversed);
        })
    });
    for (tab, mode) in [
        ("日历", Mode::Calendar),
        ("表格", Mode::Table),
        ("看板", Mode::Board),
    ] {
        click(cx, tab);
        cx.read(|cx| {
            let planner = planner.read(cx);
            assert_eq!(planner.planner.mode, mode);
            assert_eq!(planner.planner.filter.query, "发布");
            let rows = planner.planner.tasks(&planner.tasks).table();
            assert_eq!(
                rows.iter().map(|t| t.id.as_str()).collect::<Vec<_>>(),
                [FIRST]
            );
        });
    }
    click(cx, "filters-reset");
    assert!(cx.read(|cx| planner.read(cx).search.read(cx).committed().is_empty()));
}

struct StubServer {
    state: Mutex<(Value, Vec<Value>)>,
}

impl StubServer {
    fn new() -> Arc<Self> {
        Self::from_fixture(FIXTURE)
    }

    fn from_fixture(snapshot: &str) -> Arc<Self> {
        Arc::new(Self {
            state: Mutex::new((serde_json::from_str(snapshot).unwrap(), Vec::new())),
        })
    }

    // The independent edit commits before the UI tries to save its old draft.
    fn commit_remote(&self, changes: Value) {
        let mut guard = self.state.lock().unwrap();
        let snapshot = &mut guard.0;
        snapshot["tasks"][0]
            .as_object_mut()
            .unwrap()
            .extend(changes.as_object().unwrap().clone());
        Self::advance_versions(snapshot);
    }

    fn advance_versions(snapshot: &mut Value) {
        let revision = &mut snapshot["project"]["current_revision"];
        *revision = json!(revision.as_u64().unwrap() + 1);
        let version = &mut snapshot["tasks"][0]["version"];
        *version = json!(version.as_u64().unwrap() + 1);
    }

    fn load(self: &Arc<Self>) -> LoadedSnapshot {
        let mut loaded = fixture(&self.snapshot_json("").unwrap());
        loaded.server = Some(ServerSession {
            client: self.clone(),
            project_id: loaded.snapshot.project.id.clone(),
        });
        loaded
    }
}

impl PlannerClient for StubServer {
    fn snapshot_json(&self, _: &str) -> Result<String, String> {
        Ok(self.state.lock().unwrap().0.to_string())
    }

    fn execute_command_json(&self, command: &str) -> Result<String, String> {
        let request: Value = serde_json::from_str(command).unwrap();
        let mut guard = self.state.lock().unwrap();
        let (snapshot, requests) = &mut *guard;
        requests.push(request.clone());
        let rev = snapshot["project"]["current_revision"].as_u64().unwrap();
        let version = snapshot["tasks"][0]["version"].as_u64().unwrap();
        let fields = &request["command"]["value"];
        assert_eq!(fields["task_id"], FIRST);
        if request["expected_project_revision"] != rev {
            // The service can reject a stale project revision without returning a task version.
            return Err(json!({"code": "conflict", "current_revision": rev}).to_string());
        }
        if fields["expected_entity_version"] != version {
            return Err(
                json!({"code": "conflict", "current_revision": rev, "entity_version": version})
                    .to_string(),
            );
        }
        for (key, value) in fields.as_object().unwrap() {
            if !matches!(key.as_str(), "expected_entity_version" | "task_id") {
                snapshot["tasks"][0][key] = value.clone();
            }
        }
        Self::advance_versions(snapshot);
        Ok(json!({"revision": rev + 1, "command_id": request["command_id"]}).to_string())
    }
}

#[gpui::test]
fn empty_ime_preedit_unmarks_and_restores_keyboard_editing(cx: &mut TestAppContext) {
    let (planner, cx) = open(
        cx,
        fixture(FIXTURE),
        Some(ANCHOR.parse().unwrap()),
        Some(Mode::Board),
        None,
    );
    click(cx, "planner-search");
    cx.simulate_input("ship");
    let search = cx.read(|cx| planner.read(cx).search.clone());
    cx.update(|window, cx| {
        search.update(cx, |input, cx| {
            let mut actual = None;
            input.replace_and_mark_text_in_range(None, "fa", Some(2..2), window, cx);
            assert_eq!(input.marked_text_range(window, cx), Some(4..6));
            assert_eq!(
                input.text_for_range(0..6, &mut actual, window, cx).unwrap(),
                "shipfa"
            );
            input.replace_and_mark_text_in_range(None, "", None, window, cx);
            assert_eq!(input.marked_text_range(window, cx), None);
            assert_eq!(
                input.selected_text_range(false, window, cx).unwrap().range,
                4..4
            );
            assert_eq!(
                input.text_for_range(0..4, &mut actual, window, cx).unwrap(),
                "ship"
            );
            assert_eq!(actual, Some(0..4));
        });
    });
    cx.simulate_keystrokes("shift-left");
    cx.update(|window, cx| {
        search.update(cx, |input, cx| {
            let selection = input.selected_text_range(false, window, cx).unwrap();
            assert_eq!(selection.range, 3..4);
            assert!(selection.reversed);
        });
    });
    cx.simulate_keystrokes("backspace");
    cx.read(|cx| {
        assert_eq!(search.read(cx).committed(), "shi");
        assert_eq!(planner.read(cx).planner.filter.query, "shi");
    });
    // Empty preedit without an active composition also does not create a marker.
    cx.simulate_keystrokes("home");
    cx.update(|window, cx| {
        search.update(cx, |input, cx| {
            input.replace_and_mark_text_in_range(None, "", None, window, cx);
            assert_eq!(input.marked_text_range(window, cx), None);
            assert_eq!(
                input.selected_text_range(false, window, cx).unwrap().range,
                0..0
            );
        });
    });
    cx.simulate_keystrokes("shift-right");
    cx.update(|window, cx| {
        search.update(cx, |input, cx| {
            input.replace_and_mark_text_in_range(None, "fa", None, window, cx);
            assert_eq!(input.marked_text_range(window, cx), Some(0..2));
            input.replace_and_mark_text_in_range(None, "", None, window, cx);
            assert_eq!(input.marked_text_range(window, cx), None);
            assert_eq!(
                input.selected_text_range(false, window, cx).unwrap().range,
                0..1
            );
            assert_eq!(
                input.text_for_range(0..3, &mut None, window, cx).unwrap(),
                "shi"
            );
        });
    });
}

// Deliver only the key event, not GPUI's simulated text callback. During an
// actual IME session Windows decides what text to commit (if any).
fn assert_ime_keys_propagate(cx: &mut VisualTestContext, keys: &[&str]) {
    let unhandled = std::rc::Rc::new(std::cell::RefCell::new(Vec::new()));
    let observer = cx.update(|_, cx| {
        let unhandled = unhandled.clone();
        cx.observe_keystrokes(move |event, _, _| {
            if event.action.is_none() {
                unhandled.borrow_mut().push(event.keystroke.key.clone());
            }
        })
    });
    for &key in keys {
        let mut keystroke = gpui::Keystroke::parse(key).unwrap();
        keystroke.key_char = match key {
            "space" => Some(" ".to_owned()),
            "1" => Some("1".to_owned()),
            _ => None,
        };
        cx.simulate_event(KeyDownEvent {
            keystroke,
            is_held: false,
        });
    }
    drop(observer);
    assert_eq!(&*unhandled.borrow(), keys, "app consumed a composing key");
}

#[gpui::test]
fn editor_ime_commits_candidates_and_cancels_without_losing_the_draft(cx: &mut TestAppContext) {
    let server = StubServer::new();
    let (planner, cx) = open(cx, server.load(), Some(ANCHOR.parse().unwrap()), None, None);
    cx.update(|window, cx| {
        planner.update(cx, |view, cx| {
            view.open_editor(FIRST.to_owned(), window, cx)
        });
    });
    cx.run_until_parked();
    // Exercises the installed ElementInputHandler, including a supplementary
    // Unicode scalar before the composing range (UTF-8 4 bytes / UTF-16 2 units).
    cx.simulate_keystrokes("home");
    cx.simulate_input("🚀");
    cx.simulate_keystrokes("home right");
    for (key, original, expected) in [
        ("space", "🚀Ship brief", "🚀测试Ship brief"),
        ("1", "🚀测试Ship brief", "🚀测试测试Ship brief"),
    ] {
        let offset = if key == "space" { 2 } else { 4 };
        cx.update(|window, cx| {
            planner.update(cx, |view, cx| {
                view.replace_and_mark_text_in_range(None, "ce", None, window, cx);
                view.replace_and_mark_text_in_range(None, "ceshi", Some(2..3), window, cx);
                assert_eq!(view.marked_text_range(window, cx), Some(offset..offset + 5));
                assert_eq!(
                    view.selected_text_range(false, window, cx).unwrap().range,
                    offset + 2..offset + 3
                );
                assert_eq!(
                    view.text_for_range(offset..offset + 5, &mut None, window, cx)
                        .as_deref(),
                    Some("ceshi")
                );
            });
        });
        assert_ime_keys_propagate(cx, &[key, "left", "backspace", "tab", "enter"]);
        cx.update(|window, cx| {
            planner.update(cx, |view, cx| {
                let editor = view.editor.as_ref().unwrap();
                assert_eq!(editor.draft.title, original);
                assert_eq!(editor.field, TextField::Title);
                assert!(!editor.can_save());
                ime::deliver(ime::Delivery::Result, || {
                    view.replace_text_in_range(None, "测试", window, cx)
                });
                assert_eq!(view.marked_text_range(window, cx), None);
                assert_eq!(view.editor.as_ref().unwrap().draft.title, expected);
            });
        });
    }
    // Both empty GCS_COMPSTR and the empty replacement callback represent
    // cancellation. The same Escape must never act on the modal editor.
    for empty_mark in [true, false] {
        let before = cx.read(|cx| planner.read(cx).editor.as_ref().unwrap().draft.clone());
        cx.update(|window, cx| {
            planner.update(cx, |view, cx| {
                view.replace_and_mark_text_in_range(None, "ceshi", None, window, cx);
            });
        });
        assert_ime_keys_propagate(cx, &["escape"]);
        cx.update(|window, cx| {
            planner.update(cx, |view, cx| {
                if empty_mark {
                    view.replace_and_mark_text_in_range(None, "", None, window, cx);
                } else {
                    view.replace_text_in_range(None, "", window, cx);
                }
                assert_eq!(view.marked_text_range(window, cx), None);
                assert_eq!(
                    view.selected_text_range(false, window, cx).unwrap().range,
                    6..6
                );
                assert_eq!(view.editor.as_ref().unwrap().draft, before);
            });
        });
    }
    cx.simulate_keystrokes("x enter enter y tab");
    cx.read(|cx| {
        let editor = planner.read(cx).editor.as_ref().unwrap();
        assert_eq!(editor.draft.title, "🚀测试测试xShip brief");
        assert!(editor.draft.description_markdown.ends_with("\ny"));
        assert_eq!(editor.field, TextField::PlannedOn);
    });
    cx.simulate_keystrokes("escape");
    assert!(cx.read(|cx| planner.read(cx).editor.is_none()));
}

#[gpui::test]
fn search_keeps_composing_keys_and_preserves_selection_on_cancel(cx: &mut TestAppContext) {
    let (planner, cx) = open(
        cx,
        fixture(FIXTURE),
        Some(ANCHOR.parse().unwrap()),
        Some(Mode::Board),
        None,
    );
    click(cx, "planner-search");
    cx.simulate_input("ship");
    cx.simulate_keystrokes("shift-left");
    let search = cx.read(|cx| planner.read(cx).search.clone());
    cx.update(|window, cx| {
        search.update(cx, |input, cx| {
            input.replace_and_mark_text_in_range(None, "ceshi", None, window, cx);
        });
    });
    assert_ime_keys_propagate(cx, &["space", "1", "left", "backspace", "tab", "escape"]);
    cx.update(|window, cx| {
        search.update(cx, |input, cx| {
            assert!(input.focus_handle(cx).is_focused(window));
            assert_eq!(input.marked_text_range(window, cx), Some(3..8));
            input.replace_text_in_range(None, "", window, cx);
            assert_eq!(input.marked_text_range(window, cx), None);
            let selection = input.selected_text_range(false, window, cx).unwrap();
            assert_eq!(selection.range, 3..4);
            assert!(selection.reversed);
        });
    });
    assert_eq!(
        cx.read(|cx| planner.read(cx).planner.filter.query.clone()),
        "ship"
    );
    cx.simulate_keystrokes("x");
    assert_eq!(
        cx.read(|cx| planner.read(cx).planner.filter.query.clone()),
        "shix"
    );
}

#[gpui::test]
fn clicks_board_calendar_and_table_then_refreshes_and_saves_the_exact_draft(
    cx: &mut TestAppContext,
) {
    let server = StubServer::new();
    let (planner, cx) = open(cx, server.load(), Some(ANCHOR.parse().unwrap()), None, None);
    let viewport = size(px(1280.), px(800.));
    cx.simulate_resize(viewport);
    assert_eq!(cx.update(|window, _| window.viewport_size()), viewport);
    for (tab, selector) in [
        (
            "看板",
            "board-11111111-1111-4111-8111-111111111111-aaaaaaaa-0000-4000-8000-000000000001",
        ),
        ("日历", "calendar-task-aaaaaaaa-0000-4000-8000-000000000001"),
        ("表格", "table-task-aaaaaaaa-0000-4000-8000-000000000001"),
    ] {
        click(cx, tab);
        click(cx, selector);
        assert_eq!(
            cx.read(|cx| planner.read(cx).editor.as_ref().unwrap().task_id.clone()),
            FIRST
        );
        if tab != "表格" {
            cx.simulate_keystrokes("escape");
        }
    }
    cx.simulate_keystrokes("end x");
    server.commit_remote(json!({"description_markdown": "New remote description"}));
    click(cx, "editor-save");
    cx.read(|cx| {
        let editor = planner.read(cx).editor.as_ref().unwrap();
        assert!(matches!(
            &editor.status,
            EditorStatus::Conflict(failure)
                if failure.current_revision == Some(13) && failure.entity_version.is_none()
        ));
        assert_eq!(editor.draft.title, "Ship briefx");
        assert_eq!(
            editor.draft.description_markdown,
            "Publish the launch brief."
        );
        assert!(!editor.can_save());
    });
    assert_editor_footer_layout(
        cx,
        &["editor-status", "editor-status-detail"],
        &["editor-refresh", "editor-save", "editor-close"],
    );
    click(cx, "editor-refresh");
    cx.read(|cx| {
        let editor = planner.read(cx).editor.as_ref().unwrap();
        assert!(matches!(editor.status, EditorStatus::ReadyAfterRefresh(_)));
        assert_eq!(editor.expected_project_revision, 13);
        assert_eq!(editor.draft.expected_entity_version, 4);
        assert_eq!(editor.draft.title, "Ship briefx");
        assert_eq!(editor.draft.description_markdown, "New remote description");
    });
    assert_editor_footer_layout(cx, &["editor-status"], &["editor-save", "editor-close"]);
    click(cx, "editor-save");
    cx.read(|cx| {
        let planner = planner.read(cx);
        assert!(planner.editor.is_none());
        assert_eq!(planner.tasks[0].title, "Ship briefx");
        assert_eq!(
            planner.tasks[0].description_markdown,
            "New remote description"
        );
        assert_eq!(planner.tasks[0].version, 5);
        assert_eq!(planner.current_revision, 14);
    });
    let state = server.state.lock().unwrap();
    assert_eq!(state.1.len(), 2);
    assert_ne!(state.1[0]["command_id"], state.1[1]["command_id"]);
    for (request, rev, version) in [(&state.1[0], 12, 3), (&state.1[1], 13, 4)] {
        assert_eq!(request["expected_project_revision"], rev);
        assert_eq!(
            request["command"]["value"],
            json!({"task_id": FIRST, "expected_entity_version": version, "title": "Ship briefx"})
        );
    }
}

#[gpui::test]
fn long_editor_copy_wraps_above_actions_at_default_and_narrow_window_widths(
    cx: &mut TestAppContext,
) {
    let server = StubServer::new();
    let (planner, cx) = open(cx, server.load(), Some(ANCHOR.parse().unwrap()), None, None);
    cx.update(|window, cx| {
        planner.update(cx, |view, cx| {
            view.open_editor(FIRST.to_owned(), window, cx)
        });
    });
    let show_status = |cx: &mut VisualTestContext, status| {
        cx.update(|_, cx| {
            planner.update(cx, |view, cx| {
                view.editor.as_mut().unwrap().status = status;
                cx.notify();
            });
        });
        editor_bounds(cx, "editor-status").size.height
    };
    for width in [1280., 360.] {
        let viewport = size(px(width), px(800.));
        cx.simulate_resize(viewport);
        assert_eq!(cx.update(|window, _| window.viewport_size()), viewport);
        let one_line = show_status(cx, EditorStatus::ReadyAfterRefresh("已刷新。".into()));
        for status in [
            EditorStatus::ReadyAfterRefresh(
                "已刷新到 Revision 12345678901234567890 · Version 12345678901234567890；草稿仍然保留，请确认最新的服务器数据后再次保存。".into(),
            ),
            // A server error can include an unbroken identifier longer than the panel.
            EditorStatus::SaveFailed("A".repeat(64)),
        ] {
            let height = show_status(cx, status);
            assert!(height > one_line * 1.5, "notice did not wrap at {width} DIPs: {height:?} vs {one_line:?}");
            assert_editor_footer_layout(cx, &["editor-status"], &["editor-save", "editor-close"]);
        }
    }
    show_status(
        cx,
        EditorStatus::SaveFailed("Long server error. ".repeat(32)),
    );
    let status_viewport = editor_bounds(cx, "editor-status-viewport");
    assert!(editor_bounds(cx, "editor-status").bottom() > status_viewport.bottom());
    let close_before = editor_bounds(cx, "editor-close");
    let position = status_viewport.center();
    cx.simulate_mouse_move(position, None, Modifiers::default());
    cx.simulate_event(gpui::ScrollWheelEvent {
        position,
        delta: gpui::ScrollDelta::Pixels(point(px(0.), px(-1600.))),
        ..Default::default()
    });
    assert!(editor_bounds(cx, "editor-status").bottom() <= status_viewport.bottom());
    assert_eq!(editor_bounds(cx, "editor-close"), close_before);
    assert_editor_footer_layout(
        cx,
        &["editor-status-viewport"],
        &["editor-save", "editor-close"],
    );
    click(cx, "editor-close");
    assert!(cx.read(|cx| planner.read(cx).editor.is_none()));
}

fn wheel_editor_fields(cx: &mut VisualTestContext, delta: Pixels) {
    let position = editor_bounds(cx, "editor-fields").center();
    cx.simulate_mouse_move(position, None, Modifiers::default());
    cx.simulate_event(gpui::ScrollWheelEvent {
        position,
        delta: gpui::ScrollDelta::Pixels(point(px(0.), delta)),
        ..Default::default()
    });
    cx.run_until_parked();
}

fn assert_editor_section_visible(cx: &mut VisualTestContext, section: EditorSection) {
    let viewport = editor_bounds(cx, "editor-fields");
    let field = editor_bounds(cx, section.selector());
    // GPUI rounds logical coordinates to the test platform's pixel grid.
    assert!(
        field.top() >= viewport.top() - px(1.) && field.bottom() <= viewport.bottom() + px(1.),
        "{}: field {field:?} is not visible in {viewport:?}",
        section.selector(),
    );
}

fn exercise_editor_focus_with_remote_conflict(cx: &mut TestAppContext, refresh_first: bool) {
    let markdown = |count| {
        (1..=count)
            .map(|n| format!("Line {n}: markdown description"))
            .collect::<Vec<_>>()
            .join("\n")
    };
    let mut snapshot: Value = serde_json::from_str(FIXTURE).unwrap();
    snapshot["tasks"][0]["description_markdown"] = json!(markdown(9));
    let server = StubServer::from_fixture(&snapshot.to_string());
    let (planner, cx) = open(cx, server.load(), Some(ANCHOR.parse().unwrap()), None, None);
    let viewport = size(px(1280.), px(800.));
    cx.simulate_resize(viewport);
    assert_eq!(cx.update(|window, _| window.viewport_size()), viewport);
    cx.update(|window, cx| {
        planner.update(cx, |view, cx| {
            view.open_editor(FIRST.to_owned(), window, cx)
        });
    });
    cx.simulate_keystrokes("end x");
    let remote_description = markdown(24);
    server.commit_remote(json!({"description_markdown": remote_description}));
    cx.simulate_keystrokes(if cfg!(target_os = "macos") {
        "cmd-s"
    } else {
        "ctrl-s"
    });
    cx.run_until_parked();
    assert!(cx.read(|cx| matches!(
        &planner.read(cx).editor.as_ref().unwrap().status,
        EditorStatus::Conflict(failure)
            if failure.current_revision == Some(13) && failure.entity_version.is_none()
    )));
    assert_editor_footer_layout(
        cx,
        &["editor-status", "editor-status-detail"],
        &["editor-refresh", "editor-save", "editor-close"],
    );
    if refresh_first {
        click(cx, "editor-refresh");
        assert_editor_footer_layout(cx, &["editor-status"], &["editor-save", "editor-close"]);
    }

    let save_bounds = editor_bounds(cx, "editor-save");
    let close_bounds = editor_bounds(cx, "editor-close");
    let field =
        |cx: &VisualTestContext| cx.read(|cx| planner.read(cx).editor.as_ref().unwrap().field);
    assert_editor_section_visible(cx, EditorSection::Title);
    cx.simulate_keystrokes("tab");
    assert_eq!(field(cx), TextField::Description);
    assert_editor_section_visible(cx, EditorSection::Description);
    cx.simulate_keystrokes("tab");
    assert_eq!(field(cx), TextField::PlannedOn);
    assert_editor_section_visible(cx, EditorSection::PlannedOn);
    // Verify the focused date is a visible input, not just an updated focus tag.
    cx.simulate_keystrokes("backspace");
    assert_eq!(
        cx.read(|cx| planner
            .read(cx)
            .editor
            .as_ref()
            .unwrap()
            .draft
            .planned_on
            .clone()),
        "2026-11-2"
    );
    assert_editor_section_visible(cx, EditorSection::PlannedOn);
    cx.simulate_keystrokes("3");
    assert_eq!(
        cx.read(|cx| planner
            .read(cx)
            .editor
            .as_ref()
            .unwrap()
            .draft
            .planned_on
            .clone()),
        "2026-11-23"
    );

    // The manual scroll is intentional; even an unrelated render must not
    // snap back to the (still logically selected) date field.
    wheel_editor_fields(cx, px(2000.));
    let offscreen_date = editor_bounds(cx, EditorSection::PlannedOn.selector());
    assert!(offscreen_date.top() > editor_bounds(cx, "editor-fields").bottom());
    cx.update(|_, cx| planner.update(cx, |_, cx| cx.notify()));
    assert_eq!(
        editor_bounds(cx, EditorSection::PlannedOn.selector()),
        offscreen_date
    );

    // Non-text selectors keep their existing pointer semantics. Reach them by
    // scrolling the form, then exercise their actual button hitboxes.
    wheel_editor_fields(cx, px(-2000.));
    for (section, button) in [
        (
            EditorSection::Assignees,
            "editor-assignee:11111111-1111-4111-8111-111111111111",
        ),
        (EditorSection::Priority, "editor-priority:P0"),
        (EditorSection::Status, "editor-status:进行中"),
    ] {
        click(cx, button);
        assert_editor_section_visible(cx, section);
        if matches!(section, EditorSection::Assignees) {
            click(cx, button); // restore the original assignees before retry
        }
    }
    assert_eq!(editor_bounds(cx, "editor-save"), save_bounds);
    assert_eq!(editor_bounds(cx, "editor-close"), close_bounds);

    cx.simulate_keystrokes("tab");
    assert_eq!(field(cx), TextField::Title);
    assert_editor_section_visible(cx, EditorSection::Title);
    if !refresh_first {
        cx.simulate_keystrokes("tab tab");
        assert_editor_section_visible(cx, EditorSection::PlannedOn);
        click(cx, "editor-refresh");
        // A previously visible focused date remains visible when the remote
        // description pushes it down, without needing another Tab cycle.
        assert_editor_section_visible(cx, EditorSection::PlannedOn);
    }
    assert_editor_footer_layout(cx, &["editor-status"], &["editor-save", "editor-close"]);
    cx.read(|cx| {
        let view = planner.read(cx);
        let editor = view.editor.as_ref().unwrap();
        assert_eq!(editor.draft.description_markdown, remote_description);
        assert_eq!(editor.draft.title, "Ship briefx");
        assert!(editor.can_save());
    });
    click(cx, "editor-save");
    cx.read(|cx| {
        let view = planner.read(cx);
        assert!(view.editor.is_none());
        assert_eq!(view.current_revision, 14);
        assert_eq!(view.tasks[0].title, "Ship briefx");
        assert_eq!(view.tasks[0].description_markdown, remote_description);
    });
    // Closing a newly opened form also proves the pinned close hitbox works.
    cx.update(|window, cx| {
        planner.update(cx, |view, cx| {
            view.open_editor(FIRST.to_owned(), window, cx)
        });
    });
    click(cx, "editor-close");
    assert!(cx.read(|cx| planner.read(cx).editor.is_none()));
}

#[gpui::test]
fn editor_reveals_focused_fields_during_unknown_version_conflict(cx: &mut TestAppContext) {
    exercise_editor_focus_with_remote_conflict(cx, false);
}

#[gpui::test]
fn editor_reveals_focused_fields_after_a_long_remote_refresh(cx: &mut TestAppContext) {
    exercise_editor_focus_with_remote_conflict(cx, true);
}

#[gpui::test]
fn stale_save_keeps_a_visible_date_focused_without_undoing_manual_scroll(cx: &mut TestAppContext) {
    for manually_scrolled_away in [false, true] {
        let mut snapshot: Value = serde_json::from_str(FIXTURE).unwrap();
        snapshot["tasks"][0]["description_markdown"] =
            json!("Markdown line\n".repeat(8) + "Markdown line");
        let server = StubServer::from_fixture(&snapshot.to_string());
        let (planner, cx) = open(cx, server.load(), Some(ANCHOR.parse().unwrap()), None, None);
        cx.simulate_resize(size(px(1280.), px(800.)));
        cx.update(|window, cx| {
            planner.update(cx, |view, cx| {
                view.open_editor(FIRST.to_owned(), window, cx)
            });
        });
        cx.simulate_keystrokes("end x tab tab");
        assert_editor_section_visible(cx, EditorSection::PlannedOn);
        let field_selector = EditorSection::PlannedOn.selector();
        if manually_scrolled_away {
            wheel_editor_fields(cx, px(2000.));
            assert!(
                editor_bounds(cx, field_selector).bottom()
                    > editor_bounds(cx, "editor-fields").bottom()
            );
        }
        let before = editor_bounds(cx, "editor-fields");
        let offset = |cx: &VisualTestContext| {
            cx.read(|cx| {
                planner
                    .read(cx)
                    .editor
                    .as_ref()
                    .unwrap()
                    .fields_scroll
                    .offset()
                    .y
            })
        };
        let offset_before = offset(cx);
        server.commit_remote(json!({"description_markdown": "Remote description"}));
        cx.simulate_keystrokes(if cfg!(target_os = "macos") {
            "cmd-s"
        } else {
            "ctrl-s"
        });
        assert_editor_footer_layout(
            cx,
            &["editor-status", "editor-status-detail"],
            &["editor-refresh", "editor-save", "editor-close"],
        );
        let after = editor_bounds(cx, "editor-fields");
        assert!(
            after.bottom() < before.bottom(),
            "rejection should grow the footer: {before:?} → {after:?}"
        );
        cx.read(|cx| {
            let editor = planner.read(cx).editor.as_ref().unwrap();
            assert_eq!(editor.field, TextField::PlannedOn);
            assert!(
                matches!(&editor.status, EditorStatus::Conflict(f) if f.entity_version.is_none())
            );
        });
        if manually_scrolled_away {
            assert_eq!(offset(cx), offset_before);
            assert!(editor_bounds(cx, field_selector).bottom() > after.bottom());
        } else {
            assert!(offset(cx) < offset_before);
            assert_editor_section_visible(cx, EditorSection::PlannedOn);
            cx.simulate_keystrokes("backspace");
            assert_editor_section_visible(cx, EditorSection::PlannedOn);
            cx.read(|cx| {
                let editor = planner.read(cx).editor.as_ref().unwrap();
                assert_eq!(editor.draft.planned_on, "2026-11-2");
            });
            cx.simulate_keystrokes("3");
        }
        click(cx, "editor-refresh");
        click(cx, "editor-save");
        cx.read(|cx| {
            let view = planner.read(cx);
            assert!(view.editor.is_none());
            assert_eq!(view.tasks[0].title, "Ship briefx");
            assert_eq!(view.tasks[0].description_markdown, "Remote description");
            assert_eq!(view.tasks[0].planned_on, "2026-11-23");
        });
    }
}

#[gpui::test]
fn short_editor_scrolls_fields_and_actions_in_one_viewport(cx: &mut TestAppContext) {
    let server = StubServer::new();
    let (planner, cx) = open(cx, server.load(), Some(ANCHOR.parse().unwrap()), None, None);
    let viewport = size(px(360.), px(240.));
    cx.simulate_resize(viewport);
    assert_eq!(cx.update(|window, _| window.viewport_size()), viewport);
    cx.update(|window, cx| {
        planner.update(cx, |view, cx| {
            view.open_editor(FIRST.to_owned(), window, cx);
            view.editor.as_mut().unwrap().status =
                EditorStatus::SaveFailed("Long server error. ".repeat(32));
            cx.notify();
        });
    });
    let fields = editor_bounds(cx, "editor-fields");
    let panel = editor_bounds(cx, "editor-panel");
    assert!(
        fields.size.height > px(100.),
        "short editor has no field viewport: {fields:?}"
    );
    assert!(fields.top() >= panel.top() && fields.bottom() <= panel.bottom());

    cx.simulate_keystrokes("tab tab");
    assert_eq!(
        cx.read(|cx| planner.read(cx).editor.as_ref().unwrap().field),
        TextField::PlannedOn
    );
    assert_editor_section_visible(cx, EditorSection::PlannedOn);
    cx.simulate_keystrokes("tab");
    assert_editor_section_visible(cx, EditorSection::Title);
    cx.simulate_keystrokes("end x");

    // Wheel over the form, not the notice: the same scroll region must expose
    // even a notice taller than the whole viewport, then the action row.
    let notice_height = editor_bounds(cx, "editor-status").size.height;
    assert!(notice_height > fields.size.height);
    let scroll_to_actions = |cx: &mut VisualTestContext, actions: &[&'static str]| {
        wheel_editor_fields(cx, px(-2000.));
        let fields = editor_bounds(cx, "editor-fields");
        for &selector in actions {
            let button = editor_bounds(cx, selector);
            assert!(
                button.top() >= fields.top() - px(1.)
                    && button.bottom() <= fields.bottom() + px(1.),
                "{selector}: button {button:?} is outside scroll viewport {fields:?}"
            );
        }
    };
    scroll_to_actions(cx, &["editor-save", "editor-close"]);
    server.commit_remote(json!({"description_markdown": "Remote description"}));
    click(cx, "editor-save");
    assert!(cx.read(|cx| matches!(
        &planner.read(cx).editor.as_ref().unwrap().status,
        EditorStatus::Conflict(_)
    )));
    scroll_to_actions(cx, &["editor-refresh", "editor-save", "editor-close"]);
    click(cx, "editor-refresh");
    assert!(cx.read(|cx| matches!(
        &planner.read(cx).editor.as_ref().unwrap().status,
        EditorStatus::ReadyAfterRefresh(_)
    )));
    scroll_to_actions(cx, &["editor-save", "editor-close"]);
    click(cx, "editor-save");
    cx.read(|cx| {
        let view = planner.read(cx);
        assert!(view.editor.is_none());
        assert_eq!(view.tasks[0].title, "Ship briefx");
        assert_eq!(view.tasks[0].description_markdown, "Remote description");
    });
    cx.update(|window, cx| {
        planner.update(cx, |view, cx| {
            view.open_editor(FIRST.to_owned(), window, cx)
        });
    });
    scroll_to_actions(cx, &["editor-close"]);
    click(cx, "editor-close");
    assert!(cx.read(|cx| planner.read(cx).editor.is_none()));
}

#[gpui::test]
fn description_retry_keeps_server_title_across_two_refreshes(cx: &mut TestAppContext) {
    let server = StubServer::new();
    let (planner, cx) = open(cx, server.load(), Some(ANCHOR.parse().unwrap()), None, None);
    click(cx, "表格");
    click(cx, "table-task-aaaaaaaa-0000-4000-8000-000000000001");
    cx.simulate_keystrokes("tab end x tab tab");
    // Keep title focused so the shorter multibyte replacement also tests
    // the caret while the description remains dirty.
    for (title, revision, version) in [("Remote title one", 13, 4), ("远程", 14, 5)] {
        server.commit_remote(json!({"title": title}));
        click(cx, "editor-save");
        click(cx, "editor-refresh");
        cx.read(|cx| {
            let editor = planner.read(cx).editor.as_ref().unwrap();
            assert!(editor.can_save());
            assert_eq!(editor.expected_project_revision, revision);
            assert_eq!(editor.draft.expected_entity_version, version);
            assert_eq!(editor.draft.title, title);
            assert_eq!(editor.cursor, title.len());
            assert_eq!(
                editor.draft.description_markdown,
                "Publish the launch brief.x"
            );
        });
    }
    click(cx, "editor-save");
    cx.read(|cx| {
        let planner = planner.read(cx);
        assert!(planner.editor.is_none());
        assert_eq!(planner.tasks[0].title, "远程");
        assert_eq!(
            planner.tasks[0].description_markdown,
            "Publish the launch brief.x"
        );
        assert_eq!(planner.tasks[0].version, 6);
        assert_eq!(planner.current_revision, 15);
    });
    let state = server.state.lock().unwrap();
    assert_eq!(state.1.len(), 3);
    assert_eq!(state.1[2]["expected_project_revision"], 14);
    assert_eq!(
        state.1[2]["command"]["value"],
        json!({
            "task_id": FIRST, "expected_entity_version": 5, "description_markdown": "Publish the launch brief.x"
        })
    );
}

#[gpui::test]
fn divergent_title_and_description_keep_drafts_and_block_click_and_keyboard_retry(
    cx: &mut TestAppContext,
) {
    let server = StubServer::new();
    let (planner, cx) = open(cx, server.load(), Some(ANCHOR.parse().unwrap()), None, None);
    click(cx, "表格");
    click(cx, "table-task-aaaaaaaa-0000-4000-8000-000000000001");
    cx.simulate_keystrokes("end x tab end y");
    server.commit_remote(json!({
        "title": "Remote title", "description_markdown": "Remote description",
    }));
    click(cx, "editor-save");
    click(cx, "editor-refresh");
    assert!(cx.debug_bounds("editor-overlapping-edits").is_some());
    cx.read(|cx| {
        let planner = planner.read(cx);
        let editor = planner.editor.as_ref().unwrap();
        assert_eq!(
            editor.status,
            EditorStatus::OverlappingEdits(vec![DraftField::Title, DraftField::Description])
        );
        assert!(!editor.can_save());
        assert_eq!(editor.expected_project_revision, 12);
        assert_eq!(editor.draft.expected_entity_version, 3);
        assert_eq!(editor.draft.title, "Ship briefx");
        assert_eq!(
            editor.draft.description_markdown,
            "Publish the launch brief.y"
        );
        assert_eq!(planner.current_revision, 13);
        assert_eq!(planner.tasks[0].version, 4);
    });
    click(cx, "editor-save");
    cx.simulate_keystrokes(if cfg!(target_os = "macos") {
        "cmd-s"
    } else {
        "ctrl-s"
    });
    cx.run_until_parked();
    let state = server.state.lock().unwrap();
    assert_eq!(state.1.len(), 1);
    assert_eq!(state.0["tasks"][0]["title"], "Remote title");
    assert_eq!(
        state.0["tasks"][0]["description_markdown"],
        "Remote description"
    );
}

#[gpui::test]
fn restoring_the_same_assignees_in_another_order_keeps_save_disabled(cx: &mut TestAppContext) {
    let server = StubServer::new();
    server.state.lock().unwrap().0["tasks"][0]["assignee_ids"] = json!([MIA, NOAH]);
    let (planner, cx) = open(cx, server.load(), Some(ANCHOR.parse().unwrap()), None, None);
    click(cx, "表格");
    click(cx, "table-task-aaaaaaaa-0000-4000-8000-000000000001");
    cx.update(|_, cx| {
        planner.update(cx, |view, cx| {
            let editor = view.editor.as_mut().unwrap();
            editor.draft.toggle_assignee(MIA);
            assert!(editor.can_save());
            editor.draft.toggle_assignee(MIA);
            assert_eq!(editor.draft.assignee_ids, [NOAH, MIA]);
            assert!(!editor.can_save());
            cx.notify();
        });
    });
    click(cx, "editor-save");
    assert!(server.state.lock().unwrap().1.is_empty());
}

#[gpui::test]
fn equal_assignees_and_dates_converge_and_retry_only_sends_the_title(cx: &mut TestAppContext) {
    let server = StubServer::new();
    server.state.lock().unwrap().0["tasks"][0]["due_on"] = json!("2026-12-05");
    let (planner, cx) = open(cx, server.load(), Some(ANCHOR.parse().unwrap()), None, None);
    click(cx, "表格");
    click(cx, "table-task-aaaaaaaa-0000-4000-8000-000000000001");
    cx.simulate_keystrokes("end x");
    cx.update(|_, cx| {
        planner.update(cx, |view, cx| {
            let editor = view.editor.as_mut().unwrap();
            editor.draft.toggle_assignee(AVA);
            editor.draft.toggle_assignee(NOAH);
            editor.draft.planned_on = "2026-12-1".to_owned();
            editor.focus_field(TextField::PlannedOn);
            assert_eq!(editor.draft.assignee_ids, [MIA, AVA, NOAH]);
            cx.notify();
        });
    });
    server.commit_remote(json!({"assignee_ids": [MIA, NOAH, AVA], "planned_on": "2026-12-01"}));
    click(cx, "editor-save");
    click(cx, "editor-refresh");
    cx.read(|cx| {
        let editor = planner.read(cx).editor.as_ref().unwrap();
        assert!(matches!(editor.status, EditorStatus::ReadyAfterRefresh(_)));
        assert!(editor.can_save());
        assert_eq!(editor.draft.assignee_ids, [MIA, NOAH, AVA]);
        assert_eq!(editor.draft.planned_on, "2026-12-01");
        assert_eq!(editor.cursor, editor.draft.planned_on.len());
    });
    click(cx, "editor-save");
    cx.read(|cx| {
        let planner = planner.read(cx);
        assert!(planner.editor.is_none());
        assert_eq!(planner.tasks[0].assignee_ids, [MIA, NOAH, AVA]);
        assert_eq!(planner.tasks[0].planned_on, "2026-12-01");
        assert_eq!(planner.tasks[0].version, 5);
        assert_eq!(planner.current_revision, 14);
    });
    let state = server.state.lock().unwrap();
    assert_eq!(state.1.len(), 2);
    assert_eq!(
        state.1[0]["command"]["value"]["assignee_ids"],
        json!([MIA, NOAH, AVA])
    );
    assert_eq!(state.1[0]["command"]["value"]["planned_on"], "2026-12-1");
    assert_eq!(state.1[1]["expected_project_revision"], 13);
    assert_eq!(
        state.1[1]["command"]["value"],
        json!({
            "task_id": FIRST, "expected_entity_version": 4, "title": "Ship briefx",
        })
    );
}

fn table_row_focused(cx: &mut VisualTestContext, planner: &Entity<PlannerView>, id: &str) -> bool {
    cx.update(|window, cx| {
        planner
            .read(cx)
            .table_row_focus
            .get(id)
            .is_some_and(|focus| focus.is_focused(window))
    })
}

fn tab_to_first_table_row(cx: &mut VisualTestContext, planner: &Entity<PlannerView>) {
    for _ in 0..16 {
        cx.simulate_keystrokes("tab");
        if table_row_focused(cx, planner, FIRST) {
            return;
        }
    }
    panic!("first table row is not reachable by Tab");
}

// Focused GPUI rows activate on key-up. Send a platform key press without GPUI's
// synthetic IME fallback (that would insert a newline in the search input).
fn press_enter(cx: &mut VisualTestContext) {
    let keystroke = gpui::Keystroke::parse("enter").unwrap();
    cx.simulate_event(gpui::KeyDownEvent {
        keystroke: keystroke.clone(),
        is_held: false,
    });
    cx.simulate_event(gpui::KeyUpEvent { keystroke });
}

#[gpui::test]
fn table_arrows_move_focus_without_wrapping_and_enter_opens_the_same_row_as_click(
    cx: &mut TestAppContext,
) {
    let (planner, cx) = open(
        cx,
        fixture(PARITY_FIXTURE),
        Some(ANCHOR.parse().unwrap()),
        Some(Mode::Table),
        None,
    );
    tab_to_first_table_row(cx, &planner);
    for (key, expected) in [
        ("up", FIRST),
        ("down", SECOND),
        ("up", FIRST),
        ("down", SECOND),
        ("down", THIRD),
        ("down", THIRD),
        ("up", SECOND),
        ("shift-down", SECOND),
    ] {
        cx.simulate_keystrokes(key);
        assert!(
            table_row_focused(cx, &planner, expected),
            "{key} should focus {expected}"
        );
    }
    press_enter(cx);
    cx.read(|cx| assert_eq!(planner.read(cx).editor.as_ref().unwrap().task_id, SECOND));
    cx.simulate_keystrokes("escape");
    let row = center(cx, "table-task-aaaaaaaa-0000-4000-8000-000000000002");
    cx.simulate_mouse_move(row, None, Modifiers::default());
    cx.simulate_mouse_down(row, MouseButton::Left, Modifiers::default());
    assert!(table_row_focused(cx, &planner, SECOND));
    cx.simulate_mouse_up(row, MouseButton::Left, Modifiers::default());
    cx.read(|cx| assert_eq!(planner.read(cx).editor.as_ref().unwrap().task_id, SECOND));
}

#[gpui::test]
fn table_focus_follows_task_identity_and_arrows_use_the_current_projection(
    cx: &mut TestAppContext,
) {
    let (planner, cx) = open(
        cx,
        fixture(PARITY_FIXTURE),
        Some(ANCHOR.parse().unwrap()),
        Some(Mode::Table),
        None,
    );
    tab_to_first_table_row(cx, &planner);
    // Change the projection while a row is focused (e.g. a live snapshot can reorder rows).
    cx.update(|_, cx| {
        planner.update(cx, |view, cx| {
            view.planner.sort = planner::Sort::Title; // Review, Ship, Unrelated
            cx.notify();
        })
    });
    cx.run_until_parked();
    assert!(table_row_focused(cx, &planner, FIRST));
    cx.simulate_keystrokes("up");
    assert!(table_row_focused(cx, &planner, SECOND));
    cx.update(|_, cx| {
        planner.update(cx, |view, cx| {
            view.planner.filter.query = "brief".into(); // Unrelated is no longer a target.
            cx.notify();
        })
    });
    cx.run_until_parked();
    cx.simulate_keystrokes("down down");
    assert!(table_row_focused(cx, &planner, FIRST));
    cx.update(|_, cx| {
        planner.update(cx, |view, cx| {
            view.planner.filter.query = "review".into(); // Remove the focused row.
            cx.notify();
        })
    });
    cx.run_until_parked();
    cx.update(|window, cx| assert!(planner.read(cx).focus_handle.is_focused(window)));
    cx.simulate_keystrokes("down");
    press_enter(cx);
    cx.read(|cx| assert!(planner.read(cx).editor.is_none()));
}

const LAST_TABLE_TASK: &str = "aaaaaaaa-0000-4000-8000-000000000020";
const FIRST_TABLE_SELECTOR: &str = "table-task-aaaaaaaa-0000-4000-8000-000000000001";
const LAST_TABLE_SELECTOR: &str = "table-task-aaaaaaaa-0000-4000-8000-000000000020";

fn long_table_fixture() -> LoadedSnapshot {
    let mut loaded = fixture(PARITY_FIXTURE);
    let template = loaded.snapshot.tasks[0].clone();
    for index in 4..=20 {
        let mut task = template.clone();
        task.id = format!("aaaaaaaa-0000-4000-8000-{index:012}");
        loaded.snapshot.tasks.push(task);
    }
    loaded
}

fn open_long_table(cx: &mut TestAppContext) -> (Entity<PlannerView>, &mut VisualTestContext) {
    let (planner, cx) = open(
        cx,
        long_table_fixture(),
        Some(ANCHOR.parse().unwrap()),
        Some(Mode::Table),
        None,
    );
    cx.simulate_resize(size(px(1280.), px(800.)));
    tab_to_first_table_row(cx, &planner);
    (planner, cx)
}

fn table_row_in_view(
    cx: &mut VisualTestContext,
    planner: &Entity<PlannerView>,
    selector: &'static str,
) -> bool {
    cx.run_until_parked();
    let viewport = cx.read(|cx| planner.read(cx).table_viewport.scroll.bounds());
    cx.debug_bounds(selector)
        .is_some_and(|row| row.top() >= viewport.top() && row.bottom() <= viewport.bottom())
}

#[gpui::test]
fn table_arrows_scroll_the_focused_row_into_the_viewport(cx: &mut TestAppContext) {
    let (planner, cx) = open_long_table(cx);
    assert!(!table_row_in_view(cx, &planner, LAST_TABLE_SELECTOR));
    for _ in 1..20 {
        cx.simulate_keystrokes("down");
    }
    assert!(table_row_focused(cx, &planner, LAST_TABLE_TASK));
    assert!(table_row_in_view(cx, &planner, LAST_TABLE_SELECTOR));
    press_enter(cx);
    cx.read(|cx| {
        assert_eq!(
            planner.read(cx).editor.as_ref().unwrap().task_id,
            LAST_TABLE_TASK
        )
    });
}

#[gpui::test]
fn table_tab_and_shift_tab_reveal_offscreen_rows(cx: &mut TestAppContext) {
    let (planner, cx) = open_long_table(cx);
    for _ in 1..20 {
        cx.simulate_keystrokes("tab");
    }
    assert!(table_row_focused(cx, &planner, LAST_TABLE_TASK));
    assert!(table_row_in_view(cx, &planner, LAST_TABLE_SELECTOR));
    assert!(!table_row_in_view(cx, &planner, FIRST_TABLE_SELECTOR));
    for _ in 1..20 {
        cx.simulate_keystrokes("shift-tab");
    }
    assert!(table_row_focused(cx, &planner, FIRST));
    assert!(table_row_in_view(cx, &planner, FIRST_TABLE_SELECTOR));
}

#[gpui::test]
fn table_snapshot_reorder_reveals_the_same_focused_task(cx: &mut TestAppContext) {
    let (planner, cx) = open_long_table(cx);
    let mut snapshot = long_table_fixture().snapshot;
    snapshot.tasks.rotate_left(1); // The same selected task moves from first to last.
    cx.update(|_, cx| {
        planner.update(cx, |view, cx| {
            view.install_snapshot(snapshot);
            cx.notify();
        })
    });
    assert!(table_row_focused(cx, &planner, FIRST));
    assert!(table_row_in_view(cx, &planner, FIRST_TABLE_SELECTOR));
    press_enter(cx);
    cx.read(|cx| assert_eq!(planner.read(cx).editor.as_ref().unwrap().task_id, FIRST));
}

#[gpui::test]
fn table_keyboard_reveal_preserves_manual_scroll_when_focus_has_not_moved(cx: &mut TestAppContext) {
    let (planner, cx) = open_long_table(cx);
    cx.simulate_resize(size(px(660.), px(800.)));
    cx.run_until_parked();
    let scroll = cx.read(|cx| planner.read(cx).table_viewport.scroll.clone());
    let position = scroll.bounds().center();
    cx.simulate_mouse_move(position, None, Modifiers::default());
    for delta in [point(px(-40.), px(0.)), point(px(0.), px(-200.))] {
        cx.simulate_event(gpui::ScrollWheelEvent {
            position,
            delta: gpui::ScrollDelta::Pixels(delta),
            ..Default::default()
        });
    }
    let manual_x = scroll.offset().x;
    assert!(manual_x < px(0.));
    assert!(table_row_focused(cx, &planner, FIRST));
    assert!(!table_row_in_view(cx, &planner, FIRST_TABLE_SELECTOR));
    cx.simulate_keystrokes("down up");
    assert!(table_row_focused(cx, &planner, FIRST));
    assert!(table_row_in_view(cx, &planner, FIRST_TABLE_SELECTOR));
    assert_eq!(scroll.offset().x, manual_x);
}

fn wheel_table(cx: &mut VisualTestContext, planner: &Entity<PlannerView>, delta: Pixels) {
    let position = cx.read(|cx| planner.read(cx).table_viewport.scroll.bounds().center());
    cx.simulate_mouse_move(position, None, Modifiers::default());
    cx.simulate_event(gpui::ScrollWheelEvent {
        position,
        delta: gpui::ScrollDelta::Pixels(point(px(0.), delta)),
        ..Default::default()
    });
}

#[gpui::test]
fn table_up_at_first_row_reveals_it_after_wheel_scroll(cx: &mut TestAppContext) {
    let (planner, cx) = open_long_table(cx);
    assert!(table_row_in_view(cx, &planner, FIRST_TABLE_SELECTOR));
    wheel_table(cx, &planner, px(-200.));
    assert!(!table_row_in_view(cx, &planner, FIRST_TABLE_SELECTOR));
    cx.simulate_keystrokes("shift-up");
    assert!(table_row_focused(cx, &planner, FIRST));
    assert!(!table_row_in_view(cx, &planner, FIRST_TABLE_SELECTOR));
    cx.simulate_keystrokes("up");
    assert!(table_row_focused(cx, &planner, FIRST));
    assert!(table_row_in_view(cx, &planner, FIRST_TABLE_SELECTOR));
    press_enter(cx);
    cx.read(|cx| assert_eq!(planner.read(cx).editor.as_ref().unwrap().task_id, FIRST));
}

#[gpui::test]
fn table_down_at_last_row_reveals_it_after_wheel_scroll(cx: &mut TestAppContext) {
    let (planner, cx) = open_long_table(cx);
    for _ in 1..20 {
        cx.simulate_keystrokes("down");
    }
    assert!(table_row_in_view(cx, &planner, LAST_TABLE_SELECTOR));
    wheel_table(cx, &planner, px(200.));
    assert!(!table_row_in_view(cx, &planner, LAST_TABLE_SELECTOR));
    cx.simulate_keystrokes("shift-down");
    assert!(table_row_focused(cx, &planner, LAST_TABLE_TASK));
    assert!(!table_row_in_view(cx, &planner, LAST_TABLE_SELECTOR));
    cx.simulate_keystrokes("down");
    assert!(table_row_focused(cx, &planner, LAST_TABLE_TASK));
    assert!(table_row_in_view(cx, &planner, LAST_TABLE_SELECTOR));
    press_enter(cx);
    cx.read(|cx| {
        assert_eq!(
            planner.read(cx).editor.as_ref().unwrap().task_id,
            LAST_TABLE_TASK
        )
    });
}

#[gpui::test]
fn table_navigation_does_not_capture_search_ime_or_editor_keys(cx: &mut TestAppContext) {
    let server = StubServer::from_fixture(PARITY_FIXTURE);
    let (planner, cx) = open(
        cx,
        server.load(),
        Some(ANCHOR.parse().unwrap()),
        Some(Mode::Table),
        None,
    );
    tab_to_first_table_row(cx, &planner);
    cx.simulate_keystrokes("down");
    press_enter(cx);
    cx.simulate_keystrokes("up down");
    press_enter(cx);
    press_enter(cx);
    cx.read(|cx| {
        let editor = planner.read(cx).editor.as_ref().unwrap();
        assert_eq!(editor.task_id, SECOND);
        assert_eq!(editor.field, TextField::Description);
        assert!(editor.draft.description_markdown.ends_with('\n'));
    });
    cx.simulate_keystrokes("escape");
    click(cx, "planner-search");
    let search = cx.read(|cx| planner.read(cx).search.clone());
    cx.update(|window, cx| {
        search.update(cx, |input, cx| {
            input.replace_and_mark_text_in_range(None, "fa", Some(2..2), window, cx);
        })
    });
    cx.simulate_keystrokes("up down");
    press_enter(cx);
    cx.update(|window, cx| {
        search.update(cx, |input, cx| {
            assert!(input.focus_handle(cx).is_focused(window));
            assert_eq!(input.marked_text_range(window, cx), Some(0..2));
        });
        assert!(planner.read(cx).editor.is_none());
    });
    cx.update(|window, cx| {
        search.update(cx, |input, cx| {
            ime::deliver(ime::Delivery::Result, || {
                input.replace_text_in_range(None, "ship", window, cx)
            });
            assert!(input.marked_text_range(window, cx).is_none());
        })
    });
    cx.simulate_keystrokes("up down");
    press_enter(cx);
    cx.simulate_keystrokes("shift-left");
    cx.update(|window, cx| {
        search.update(cx, |input, cx| {
            assert!(input.focus_handle(cx).is_focused(window));
            assert_eq!(
                input.selected_text_range(false, window, cx).unwrap().range,
                3..4
            );
        });
        assert_eq!(planner.read(cx).planner.filter.query, "ship");
        assert!(planner.read(cx).editor.is_none());
    });
}

fn drag(cx: &mut VisualTestContext, from: &'static str, to: &'static str) {
    let from = center(cx, from);
    let to = center(cx, to);
    let mods = Modifiers::default();
    cx.simulate_mouse_move(from, None, mods);
    cx.simulate_mouse_down(from, MouseButton::Left, mods);
    cx.simulate_mouse_move(from + point(px(10.), px(0.)), MouseButton::Left, mods);
    cx.simulate_mouse_move(to, MouseButton::Left, mods);
    cx.simulate_mouse_up(to, MouseButton::Left, mods);
    cx.run_until_parked();
}

#[gpui::test]
fn board_drop_replaces_then_clears_assignees_without_overwriting_remote_fields(
    cx: &mut TestAppContext,
) {
    let server = StubServer::from_fixture(PARITY_FIXTURE);
    let loaded = server.load();
    assert_eq!(loaded.snapshot.tasks[0].assignee_ids.len(), 2);
    let assert_task_dates = |task: &model::Task| {
        assert_eq!(task.planned_on, "2026-11-23");
        assert_eq!(task.starts_on.as_deref(), Some("2026-11-23"));
        assert_eq!(task.due_on.as_deref(), Some(ANCHOR));
    };
    assert_task_dates(&loaded.snapshot.tasks[0]);
    let (planner, cx) = open(
        cx,
        loaded,
        Some(ANCHOR.parse().unwrap()),
        Some(Mode::Board),
        None,
    );
    server.commit_remote(json!({"title": "Remote edit"}));
    drag(
        cx,
        "board-11111111-1111-4111-8111-111111111111-aaaaaaaa-0000-4000-8000-000000000001",
        "board-column-22222222-2222-4222-8222-222222222222",
    );
    cx.read(|cx| {
        let planner = planner.read(cx);
        assert_eq!(planner.tasks[0].assignee_ids[0], MIA);
        let editor = planner.editor.as_ref().unwrap();
        assert!(matches!(editor.status, EditorStatus::Conflict(_)));
        assert_eq!(editor.draft.assignee_ids, [NOAH]);
    });
    click(cx, "editor-refresh");
    cx.read(|cx| {
        let editor = planner.read(cx).editor.as_ref().unwrap();
        assert_eq!(editor.draft.assignee_ids, [NOAH]);
        assert_eq!(editor.draft.title, "Remote edit");
    });
    click(cx, "editor-save");
    cx.read(|cx| {
        let planner = planner.read(cx);
        assert_eq!(planner.tasks[0].assignee_ids, [NOAH]);
        assert_task_dates(&planner.tasks[0]);
    });
    drag(
        cx,
        "board-22222222-2222-4222-8222-222222222222-aaaaaaaa-0000-4000-8000-000000000001",
        "board-column-unassigned",
    );
    cx.read(|cx| {
        let planner = planner.read(cx);
        assert!(planner.editor.is_none());
        assert!(planner.tasks[0].assignee_ids.is_empty());
        assert_eq!(planner.tasks[0].title, "Remote edit");
        assert_task_dates(&planner.tasks[0]);
    });
    let state = server.state.lock().unwrap();
    assert_eq!(state.1.len(), 3);
    for (request, assignees) in state
        .1
        .iter()
        .zip([json!([NOAH]), json!([NOAH]), json!([])])
    {
        assert_eq!(request["command"]["type"], "update_task");
        let fields = request["command"]["value"].as_object().unwrap();
        assert_eq!(fields.len(), 3);
        assert_eq!(fields["assignee_ids"], assignees);
    }
}

#[gpui::test]
fn calendar_today_refreshes_in_project_zone_without_moving_selection(cx: &mut TestAppContext) {
    static CLOCK: AtomicI64 = AtomicI64::new(0);
    fn clock() -> DateTime<Utc> {
        DateTime::from_timestamp(CLOCK.load(Ordering::Relaxed), 0).unwrap()
    }
    CLOCK.store(
        "2026-11-24T15:59:59Z"
            .parse::<DateTime<Utc>>()
            .unwrap()
            .timestamp(),
        Ordering::Relaxed,
    );
    let (planner, cx) = open(cx, fixture(FIXTURE), None, Some(Mode::Calendar), None);
    let yesterday = "2026-11-24".parse().unwrap();
    cx.update(|_, cx| {
        planner.update(cx, |this, cx| {
            this.clock.now = clock;
            this.refresh_today(cx);
            this.planner.selected_date = yesterday;
        })
    });
    CLOCK.fetch_add(1, Ordering::Relaxed);
    cx.background_executor
        .advance_clock(Duration::from_secs(15));
    cx.run_until_parked();
    cx.read(|cx| {
        let planner = planner.read(cx);
        assert_eq!(planner.today, ANCHOR.parse().unwrap());
        assert_eq!(planner.planner.selected_date, yesterday);
    });
    // The button reads the clock even before the next periodic repaint.
    CLOCK.fetch_add(86_400, Ordering::Relaxed);
    click(cx, "date-today");
    assert_eq!(
        cx.read(|cx| planner.read(cx).planner.selected_date),
        "2026-11-26".parse::<NaiveDate>().unwrap()
    );
}

use ime::protocol::{Composition, KeyRoute, Owner, Protocol};

#[gpui::test]
fn changing_search_focus_retires_the_native_composition_not_the_new_editor(
    cx: &mut TestAppContext,
) {
    let server = StubServer::new();
    let (planner, cx) = open(
        cx,
        server.load(),
        Some(ANCHOR.parse().unwrap()),
        Some(Mode::Board),
        None,
    );
    click(cx, "planner-search");
    let search = cx.read(|cx| planner.read(cx).search.clone());
    let native = cx.read(|cx| planner.read(cx).ime.clone());
    native.start();
    cx.update(|window, cx| {
        search.update(cx, |input, cx| {
            input.replace_and_mark_text_in_range(None, "ceshi", None, window, cx);
        })
    });
    click(
        cx,
        "board-11111111-1111-4111-8111-111111111111-aaaaaaaa-0000-4000-8000-000000000001",
    );
    assert!(cx.read(|cx| !search.read(cx).is_composing()));
    // Win32 and TestPlatform aren't interchangeable: simulate_input is plain
    // text, not a result from a retired native session. Replay that result at
    // the actual source boundary instead.
    assert!(
        native.retired(),
        "the card click must retire the HWND composition before focus moves"
    );
    assert_eq!(native.composition(true, true, false), [None, None]);
    assert!(!native.end(false));
    assert_eq!(native.composition(true, false, false), [None, None]);
    assert_eq!(
        cx.read(|cx| planner
            .read(cx)
            .editor
            .as_ref()
            .unwrap()
            .draft
            .title
            .clone()),
        "Ship brief"
    );
    cx.simulate_input("x");
    assert_eq!(
        cx.read(|cx| planner
            .read(cx)
            .editor
            .as_ref()
            .unwrap()
            .draft
            .title
            .clone()),
        "Ship briefx"
    );
    cx.simulate_keystrokes("escape");
    assert!(cx.read(|cx| planner.read(cx).editor.is_none()));
    click(cx, "planner-search");
    assert_eq!(cx.read(|cx| search.read(cx).committed().to_owned()), "");
    assert!(!cx.read(|cx| search.read(cx).is_composing()));
}

#[gpui::test]
fn repeated_native_search_cancel_does_not_delete_the_restored_selection(cx: &mut TestAppContext) {
    let (planner, cx) = open(
        cx,
        fixture(FIXTURE),
        Some(ANCHOR.parse().unwrap()),
        Some(Mode::Board),
        None,
    );
    click(cx, "planner-search");
    cx.simulate_input("ship");
    cx.simulate_keystrokes("shift-left");
    let search = cx.read(|cx| planner.read(cx).search.clone());
    cx.update(|window, cx| {
        search.update(cx, |input, cx| {
            input.replace_and_mark_text_in_range(None, "ceshi", None, window, cx);
            input.replace_and_mark_text_in_range(None, "", None, window, cx);
            input.replace_text_in_range(None, "", window, cx);
            input.replace_text_in_range(None, "", window, cx);
            let selection = input.selected_text_range(false, window, cx).unwrap();
            assert_eq!(selection.range, 3..4);
            assert!(selection.reversed);
            assert_eq!(input.committed(), "ship");
        })
    });
    cx.simulate_keystrokes("backspace");
    assert_eq!(cx.read(|cx| search.read(cx).committed().to_owned()), "shi");
    cx.simulate_keystrokes("shift-left");
    let cut = if cfg!(target_os = "macos") {
        "cmd-x"
    } else {
        "ctrl-x"
    };
    cx.simulate_keystrokes(cut);
    assert_eq!(cx.read(|cx| search.read(cx).committed().to_owned()), "sh");
}

#[gpui::test]
fn dual_native_result_then_new_mark_and_end_only_cancel_uncommitted_text(cx: &mut TestAppContext) {
    let server = StubServer::new();
    let (planner, cx) = open(cx, server.load(), Some(ANCHOR.parse().unwrap()), None, None);
    cx.update(|window, cx| {
        planner.update(cx, |view, cx| {
            view.open_editor(FIRST.to_owned(), window, cx)
        })
    });
    let protocol = Protocol::default();
    protocol.focus(Some(Owner::Editor));
    protocol.start();
    // Space and 1 can arrive as ordinary Win32 virtual keys during the live
    // session: the OS still gets translation, but the app gets no WM_CHAR.
    for scan in [57, 2] {
        assert_eq!(
            protocol.key_down(scan, false, false, true),
            KeyRoute::TranslateIme
        );
        assert!(protocol.suppress_char(scan));
    }
    cx.update(|window, cx| {
        planner.update(cx, |view, cx| {
            view.replace_and_mark_text_in_range(None, "ceshi", None, window, cx);
            for part in protocol
                .composition(true, true, false)
                .into_iter()
                .flatten()
            {
                match part {
                    Composition::Result => ime::deliver(ime::Delivery::Result, || {
                        view.replace_text_in_range(None, "测试", window, cx)
                    }),
                    Composition::Preedit => {
                        view.replace_and_mark_text_in_range(None, "zhong", Some(5..5), window, cx)
                    }
                    Composition::Cancel => unreachable!(),
                }
            }
            assert_eq!(view.editor.as_ref().unwrap().draft.title, "Ship brief测试");
            assert_eq!(
                view.editor.as_ref().unwrap().input_text(),
                "Ship brief测试zhong"
            );
            assert!(
                protocol.end(false),
                "WM_IME_ENDCOMPOSITION should cancel the remaining preedit"
            );
            view.replace_text_in_range(None, "", window, cx);
            assert_eq!(view.editor.as_ref().unwrap().input_text(), "Ship brief测试");
            assert_eq!(view.marked_text_range(window, cx), None);
            assert!(!protocol.end(false));
        })
    });
}

#[gpui::test]
fn native_key_ownership_survives_result_or_cancel_before_key_dispatch(cx: &mut TestAppContext) {
    let server = StubServer::new();
    let (planner, cx) = open(cx, server.load(), Some(ANCHOR.parse().unwrap()), None, None);
    cx.update(|window, cx| {
        planner.update(cx, |view, cx| {
            view.open_editor(FIRST.to_owned(), window, cx)
        })
    });
    cx.simulate_input("draft");
    let protocol = Protocol::default();
    protocol.focus(Some(Owner::Editor));
    for (scan, result, key) in [(1, "", "escape"), (28, "测试", "enter")] {
        protocol.start();
        cx.update(|window, cx| {
            planner.update(cx, |view, cx| {
                view.replace_and_mark_text_in_range(None, "ceshi", None, window, cx);
                let expected = if result.is_empty() {
                    Composition::Cancel
                } else {
                    Composition::Result
                };
                assert_eq!(
                    protocol.composition(!result.is_empty(), false, result.is_empty())[0],
                    Some(expected)
                );
                ime::deliver(ime::Delivery::Result, || {
                    view.replace_text_in_range(None, result, window, cx)
                });
                assert!(protocol.end(false));
                view.replace_text_in_range(None, "", window, cx);
                assert_eq!(view.marked_text_range(window, cx), None);
            })
        });
        assert_eq!(
            protocol.key_down(scan, false, true, true),
            KeyRoute::TranslateIme,
            "native {key} is not a GPUI shortcut"
        );
        assert_eq!(
            protocol.key_down(scan, true, false, true),
            KeyRoute::Suppress,
            "held {key} cannot slip back into the editor"
        );
        assert!(protocol.suppress_char(scan));
        cx.read(|cx| {
            let editor = planner.read(cx).editor.as_ref().unwrap();
            assert_eq!(editor.draft.title, format!("Ship briefdraft{result}"));
            assert_eq!(editor.field, TextField::Title);
        });
    }
    assert_eq!(
        protocol.key_down(28, false, false, true),
        KeyRoute::Application
    );
    assert!(!protocol.suppress_char(28));
    cx.simulate_keystrokes("enter");
    assert_eq!(
        cx.read(|cx| planner.read(cx).editor.as_ref().unwrap().field),
        TextField::Description
    );
    assert_eq!(
        protocol.key_down(1, false, false, true),
        KeyRoute::Application
    );
    cx.simulate_keystrokes("escape");
    assert!(cx.read(|cx| planner.read(cx).editor.is_none()));
}

#[gpui::test]
fn printable_fallback_and_unrelated_explicit_ranges_cannot_commit_preedit(cx: &mut TestAppContext) {
    let server = StubServer::new();
    let (planner, cx) = open(cx, server.load(), Some(ANCHOR.parse().unwrap()), None, None);
    cx.update(|window, cx| {
        planner.update(cx, |view, cx| {
            view.open_editor(FIRST.to_owned(), window, cx)
        })
    });
    cx.simulate_keystrokes("home");
    cx.simulate_input("🚀");
    cx.simulate_keystrokes("end");
    cx.update(|window, cx| {
        planner.update(cx, |view, cx| {
            view.replace_and_mark_text_in_range(None, "ceshi", None, window, cx)
        })
    });
    // GPUI's test `dispatch_keystroke` falls back to an untagged insertion.
    cx.simulate_keystrokes("space 1");
    cx.update(|window, cx| {
        planner.update(cx, |view, cx| {
            let original = "🚀Ship brief";
            ime::deliver(ime::Delivery::Result, || {
                for range in [0..0, 1..2, 12..16, 12..18] {
                    view.replace_text_in_range(Some(range), "A", window, cx);
                    assert_eq!(view.editor.as_ref().unwrap().draft.title, original);
                    assert_eq!(
                        view.editor.as_ref().unwrap().input_text(),
                        "🚀Ship briefceshi"
                    );
                }
            });
            assert_eq!(view.marked_text_range(window, cx), Some(12..17));
            ime::deliver(ime::Delivery::Result, || {
                view.replace_text_in_range(Some(12..17), "测试", window, cx)
            });
            assert_eq!(
                view.editor.as_ref().unwrap().draft.title,
                "🚀Ship brief测试"
            );
        })
    });
}

#[gpui::test]
fn queued_win32_result_after_end_replaces_the_mark_for_the_same_editor(cx: &mut TestAppContext) {
    let server = StubServer::new();
    let (planner, cx) = open(cx, server.load(), Some(ANCHOR.parse().unwrap()), None, None);
    cx.update(|window, cx| {
        planner.update(cx, |view, cx| {
            view.open_editor(FIRST.to_owned(), window, cx)
        })
    });
    cx.simulate_keystrokes("home");
    let native = cx.read(|cx| planner.read(cx).ime.clone());
    assert_eq!(native.owner(), Some(Owner::Editor));
    native.start();
    cx.update(|window, cx| {
        planner.update(cx, |view, cx| {
            view.replace_and_mark_text_in_range(None, "겨", Some(0..0), window, cx);
            assert_eq!(view.marked_text_range(window, cx), Some(0..1));
            assert_eq!(
                native.key_down(0x39, false, true, true),
                KeyRoute::TranslateIme
            );
            assert!(
                !native.end(true),
                "END must not clear a mark with a queued result"
            );
            assert_eq!(view.marked_text_range(window, cx), Some(0..1));
            assert_eq!(
                native.composition(true, false, false),
                [Some(Composition::Result), None]
            );
            ime::deliver(ime::Delivery::Result, || {
                view.replace_text_in_range(None, "겨 ", window, cx)
            });
            assert_eq!(view.marked_text_range(window, cx), None);
            assert_eq!(view.editor.as_ref().unwrap().draft.title, "겨 Ship brief");
            assert_eq!(native.composition(true, false, false), [None, None]);
            assert!(
                !native.ime_char(),
                "don't write the GCS result again via WM_IME_CHAR"
            );
        })
    });
    cx.simulate_input("x");
    assert_eq!(
        cx.read(|cx| planner
            .read(cx)
            .editor
            .as_ref()
            .unwrap()
            .draft
            .title
            .clone()),
        "겨 xShip brief"
    );
}

#[gpui::test]
fn ordinary_win32_search_accepts_a_direct_result_with_or_without_end(cx: &mut TestAppContext) {
    let (planner, cx) = open(
        cx,
        fixture(FIXTURE),
        Some(ANCHOR.parse().unwrap()),
        Some(Mode::Board),
        None,
    );
    click(cx, "planner-search");
    let native = cx.read(|cx| planner.read(cx).ime.clone());
    let search = cx.read(|cx| planner.read(cx).search.clone());
    assert_eq!(native.owner(), Some(Owner::Search));
    // Neither sequence has a START or a mark. The first has an END just
    // before the queued result (the Microsoft Korean IME bare-space trace).
    for (end_first, text) in [(true, " "), (false, "완료")] {
        assert_eq!(
            native.key_down(0x39, false, true, true),
            KeyRoute::TranslateIme
        );
        if end_first {
            assert!(!native.end(true));
        }
        assert_eq!(
            native.composition(true, false, false),
            [Some(Composition::Result), None]
        );
        ime::deliver(ime::Delivery::Result, || cx.simulate_input(text));
        assert!(!native.ime_char());
    }
    assert_eq!(
        cx.read(|cx| search.read(cx).committed().to_owned()),
        " 완료"
    );
}

#[gpui::test]
fn schedule_switch_retires_the_search_before_any_visible_mark(cx: &mut TestAppContext) {
    let server = StubServer::new();
    let (planner, cx) = open(
        cx,
        server.load(),
        Some(ANCHOR.parse().unwrap()),
        Some(Mode::Board),
        None,
    );
    click(cx, "planner-search");
    cx.simulate_input("ship");
    let native = cx.read(|cx| planner.read(cx).ime.clone());
    let search = cx.read(|cx| planner.read(cx).search.clone());
    assert_eq!(native.owner(), Some(Owner::Search));
    native.start();
    assert!(!cx.read(|cx| search.read(cx).is_composing()));
    assert!(!native.end(true)); // queued result, but the owner is about to be removed
    click(cx, "人员排期");
    assert_eq!(cx.read(|cx| planner.read(cx).planner.mode), Mode::Schedule);
    assert_eq!(native.owner(), None);
    assert!(native.retired());
    assert_eq!(native.composition(true, false, false), [None, None]);
    assert!(!native.ime_char());
    click(cx, "看板");
    click(cx, "planner-search");
    assert_eq!(native.owner(), Some(Owner::Search));
    assert!(!native.end(true));
    assert_eq!(native.composition(true, false, false), [None, None]);
    assert_eq!(cx.read(|cx| search.read(cx).committed().to_owned()), "ship");
    assert_eq!(
        native.key_down(0x2c, false, true, true),
        KeyRoute::TranslateIme
    );
    assert_eq!(
        native.composition(true, false, false),
        [Some(Composition::Result), None]
    );
    ime::deliver(ime::Delivery::Result, || cx.simulate_input("中"));
    assert_eq!(
        cx.read(|cx| search.read(cx).committed().to_owned()),
        "ship中"
    );
}

#[test]
fn result_sources_do_not_double_commit_and_end_without_queue_is_final() {
    let native = Protocol::default();
    native.focus(Some(Owner::Editor));
    native.start();
    assert!(native.end(false));
    assert_eq!(native.composition(true, false, false), [None, None]);
    assert!(!native.ime_char());
    assert_eq!(
        native.key_down(57, false, true, true),
        KeyRoute::TranslateIme
    );
    assert!(!native.end(true));
    // The legacy path delivers successive UTF-16 units through GPUI, possibly
    // a surrogate pair. A second result path for the same key must not repeat it.
    assert!(native.ime_char());
    assert!(native.ime_char());
    assert_eq!(native.composition(true, false, false), [None, None]);
    assert!(!native.end(false));
    native.focus(Some(Owner::Search));
    assert!(native.retired());
    assert!(!native.ime_char());
}
