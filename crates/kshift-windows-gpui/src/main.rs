//! Kshift Windows Preview client shell.
//!
//! The shell renders planner views and a shared typed task editor. All business
//! data and writes come from `kshift-ffi`; this file owns presentation and
//! temporary UI state only.

use std::cell::Cell;
use std::collections::BTreeMap;
use std::time::Duration;
use std::{path::PathBuf, sync::Arc};

use chrono::{DateTime, Datelike, NaiveDate, Utc, Weekday};

mod accessibility;
mod editor_input;
mod ime;
#[cfg(test)]
mod interaction_tests;
mod planner_view;
mod search_input;
mod workspace_actions;
#[cfg(test)]
mod workspace_interaction_tests;
mod workspace_ui;
use editor_input::EditorPreedit;
use gpui::prelude::*;
use gpui::{
    canvas, div, point, px, rgb, size, App, Application, Bounds, Context, ElementInputHandler,
    Entity, FocusHandle, Focusable, IntoElement, KeyDownEvent, MouseButton, Render, ScrollHandle,
    SharedString, StyledText, Window, WindowBounds, WindowOptions,
};
use kshift_ffi::host::HostClient;
use kshift_windows::editing::{
    self, CommandFailure, CommandIds, CommandOutcome, DataSource, DraftField, TaskDraft, TextField,
};
use kshift_windows::model::{self, Member, Priority, Project, Snapshot, Status};
use kshift_windows::planner::{self, Mode, Planner};
use kshift_windows::schedule::{self, PersonRow};
use kshift_windows::view_preferences::ViewPreferences;
use kshift_windows::workspace::{WorkspaceFailure, WorkspaceState};
use kshift_windows::workspace_preferences::WorkspacePreferences;
use search_input::SearchInput;
use workspace_ui::WorkspaceUiState;

const NAME_WIDTH: f32 = 196.0;
const DAY_WIDTH: f32 = 116.0;
const BAR_HEIGHT: f32 = 30.0;
const LANE_STEP: f32 = 38.0;
const ROW_PADDING: f32 = 12.0;
const BAR_INSET: f32 = 8.0;
const MIN_ROW_HEIGHT: f32 = 72.0;
const DAY_COUNT: i64 = 7;
const WINDOW_WIDTH: f32 = 1280.0;
const WINDOW_HEIGHT: f32 = 800.0;
const EDITOR_COMPACT_HEIGHT: f32 = 400.0;

const BG: u32 = 0x0F_11_15;
const PANEL: u32 = 0x17_1A_21;
const EDITOR_PANEL: u32 = 0x1B_20_29;
const HEADER: u32 = 0x1F_24_30;
const WEEKEND: u32 = 0x1A_1F_2A;
const BORDER: u32 = 0x2C_33_42;
const TEXT: u32 = 0xE6_E8_EE;
const MUTED: u32 = 0x9A_A1_B0;
const ACCENT: u32 = 0x0A_84_FF;
const SUCCESS: u32 = 0x30_D1_58;
const WARNING: u32 = 0xFF_C4_00;

struct ServerSession {
    client: Arc<dyn PlannerClient>,
    project_id: String,
}

trait PlannerClient: Send + Sync {
    fn snapshot_json(&self, project_id: &str) -> Result<String, String>;

    fn execute_command_json(&self, command_json: &str) -> Result<String, String>;

    fn list_workspaces_json(&self) -> Result<String, String> {
        Err("workspace API is not available in this test double".to_owned())
    }

    fn list_workspace_projects_json(&self, _workspace_id: &str) -> Result<String, String> {
        Err("workspace API is not available in this test double".to_owned())
    }

    fn workspace_snapshot_json(&self, _workspace_id: &str) -> Result<String, String> {
        Err("workspace API is not available in this test double".to_owned())
    }

    fn search_workspace_member_candidates_json(
        &self,
        _request_json: &str,
    ) -> Result<String, String> {
        Err("workspace API is not available in this test double".to_owned())
    }

    fn execute_workspace_command_json(&self, _command_json: &str) -> Result<String, String> {
        Err("workspace API is not available in this test double".to_owned())
    }

    fn clear_workspace_cache(&self, _workspace_id: &str) -> Result<(), String> {
        Ok(())
    }
}

impl PlannerClient for HostClient {
    fn snapshot_json(&self, project_id: &str) -> Result<String, String> {
        HostClient::snapshot_json(self, project_id)
    }

    fn execute_command_json(&self, command_json: &str) -> Result<String, String> {
        HostClient::execute_command_json(self, command_json)
    }

    fn list_workspaces_json(&self) -> Result<String, String> {
        HostClient::list_workspaces_json(self)
    }

    fn list_workspace_projects_json(&self, workspace_id: &str) -> Result<String, String> {
        HostClient::list_workspace_projects_json(self, workspace_id)
    }

    fn workspace_snapshot_json(&self, workspace_id: &str) -> Result<String, String> {
        HostClient::workspace_snapshot_json(self, workspace_id)
    }

    fn search_workspace_member_candidates_json(
        &self,
        request_json: &str,
    ) -> Result<String, String> {
        HostClient::search_workspace_member_candidates_json(self, request_json)
    }

    fn execute_workspace_command_json(&self, command_json: &str) -> Result<String, String> {
        HostClient::execute_workspace_command_json(self, command_json)
    }

    fn clear_workspace_cache(&self, workspace_id: &str) -> Result<(), String> {
        HostClient::clear_workspace_cache(self, workspace_id)
    }
}

struct LoadedSnapshot {
    snapshot: Snapshot,
    server: Option<ServerSession>,
    workspace: Option<WorkspaceBootstrap>,
}

struct WorkspaceBootstrap {
    state: WorkspaceState,
    actor_id: Option<String>,
    preferences: Option<WorkspacePreferences>,
    error: Option<WorkspaceFailure>,
    notice: Option<String>,
}

#[derive(Debug, Clone, Copy, Eq, PartialEq)]
enum RefreshPurpose {
    KeepDraft,
    CloseAfterCommit,
}

#[derive(Debug, Clone, Eq, PartialEq)]
enum EditorStatus {
    Idle,
    Saving,
    SaveFailed(String),
    Conflict(CommandFailure),
    Refreshing,
    RefreshRequired {
        committed_revision: u64,
        message: String,
    },
    ReadyAfterRefresh(String),
    OverlappingEdits(Vec<DraftField>),
    Blocked(String),
}

#[derive(Clone, Copy)]
enum EditorSection {
    Title,
    Description,
    Status,
    Priority,
    Assignees,
    PlannedOn,
}

impl EditorSection {
    fn index(self) -> usize {
        // Direct scroll children in render_editor: heading, metadata, then fields.
        self as usize + 2
    }

    fn selector(self) -> &'static str {
        match self {
            Self::Title => "editor-title-field",
            Self::Description => "editor-description-field",
            Self::Status => "editor-status-field",
            Self::Priority => "editor-priority-field",
            Self::Assignees => "editor-assignees-field",
            Self::PlannedOn => "editor-planned-on-field",
        }
    }
}

impl From<TextField> for EditorSection {
    fn from(field: TextField) -> Self {
        match field {
            TextField::Title => Self::Title,
            TextField::Description => Self::Description,
            TextField::PlannedOn => Self::PlannedOn,
        }
    }
}

fn reveal_editor_section(
    scroll: &ScrollHandle,
    section: EditorSection,
    window: &Window,
    cx: &mut App,
) {
    let Some(item) = scroll.bounds_for_item(section.index()) else {
        return;
    };
    let viewport = scroll.bounds();
    let offset = scroll.offset();
    let y = if item.size.height > viewport.size.height {
        // Keyboard focus puts the caret at the end of a text field. For an
        // oversized selector group the clicked control was already visible.
        match section {
            EditorSection::Title | EditorSection::Description | EditorSection::PlannedOn => {
                viewport.bottom() - item.bottom()
            }
            _ => return,
        }
    } else if item.top() + offset.y < viewport.top() {
        viewport.top() - item.top()
    } else if item.bottom() + offset.y > viewport.bottom() {
        viewport.bottom() - item.bottom()
    } else {
        return;
    };
    let y = y.clamp(-scroll.max_offset().height, px(0.));
    if offset.y != y {
        let scroll = scroll.clone();
        // The current frame already prepainted its children. Move on the next
        // frame, without overwriting a wheel event in between.
        window.defer(cx, move |window, _| {
            if scroll.offset() == offset {
                scroll.set_offset(point(offset.x, y));
                window.refresh();
            }
        });
    }
}

struct EditorState {
    task_id: String,
    expected_project_revision: u64,
    baseline: TaskDraft,
    draft: TaskDraft,
    editable: bool,
    assignee_only: bool,
    field: TextField,
    fields_scroll: ScrollHandle,
    reveal_section: Cell<Option<EditorSection>>,
    cursor: usize,
    preedit: Option<EditorPreedit>,
    client_id: String,
    status: EditorStatus,
}

impl EditorState {
    fn new(
        task: &model::Task,
        expected_project_revision: u64,
        editable: bool,
        client_id: String,
    ) -> Self {
        let baseline = TaskDraft::from_task(task);
        Self {
            task_id: task.id.clone(),
            expected_project_revision,
            draft: baseline.clone(),
            baseline,
            editable,
            assignee_only: false,
            field: TextField::Title,
            fields_scroll: ScrollHandle::new(),
            reveal_section: Cell::new(None),
            cursor: task.title.len(),
            preedit: None,
            client_id,
            status: EditorStatus::Idle,
        }
    }

    fn busy(&self) -> bool {
        matches!(self.status, EditorStatus::Saving | EditorStatus::Refreshing)
    }

    fn input_enabled(&self) -> bool {
        self.editable && !self.busy()
    }

    fn fields_enabled(&self) -> bool {
        !self.assignee_only && self.input_enabled()
    }

    fn can_save(&self) -> bool {
        self.editable
            && self.preedit.is_none()
            && self.draft.has_changes(&self.baseline)
            && matches!(
                self.status,
                EditorStatus::Idle
                    | EditorStatus::SaveFailed(_)
                    | EditorStatus::ReadyAfterRefresh(_)
            )
    }

    fn set_status(&mut self, status: EditorStatus) {
        if self.status == status {
            return;
        }
        if self.editable && !self.assignee_only {
            let section = EditorSection::from(self.field);
            let viewport = self.fields_scroll.bounds();
            let y = self.fields_scroll.offset().y;
            // Read the previous frame before changing the footer, accounting
            // for GPUI's pixel rounding. Do not pull a manually hidden field
            // back into view. The one-shot reveal checks the new layout.
            let was_visible = self
                .fields_scroll
                .bounds_for_item(section.index())
                .is_some_and(|item| {
                    viewport.size.height > px(0.)
                        && item.top() + y >= viewport.top() - px(1.)
                        && item.bottom() + y <= viewport.bottom() + px(1.)
                });
            if was_visible && self.reveal_section.get().is_none() {
                self.reveal_section.set(Some(section));
            }
        }
        self.status = status;
    }

    fn rebase(&mut self, latest: &model::Task, revision: u64) {
        let latest = TaskDraft::from_task(latest);
        let focused_before = self.text_value().to_owned();
        let conflicts = self.draft.rebase(&self.baseline, &latest);
        if self.text_value() != focused_before {
            self.move_end();
        }
        if !conflicts.is_empty() {
            self.set_status(EditorStatus::OverlappingEdits(conflicts));
            return;
        }
        self.expected_project_revision = revision;
        let version = latest.expected_entity_version;
        self.baseline = latest;
        self.set_status(EditorStatus::ReadyAfterRefresh(
            if !self.draft.has_changes(&self.baseline) {
                format!("已刷新到 R{revision}/v{version}；没有待保存的修改。")
            } else {
                format!("已刷新到 R{revision}/v{version}；请确认后再次保存。")
            },
        ));
    }

    fn focus_field(&mut self, field: TextField) {
        // Keep IME callbacks bound to the same field until it commits or cancels.
        if self.preedit.is_some() {
            return;
        }
        self.field = field;
        self.cursor = self.draft.text_field(field).len();
        self.reveal_section.set(Some(field.into()));
    }

    fn text_value(&self) -> &str {
        self.draft.text_field(self.field)
    }

    fn text_value_mut(&mut self) -> &mut String {
        self.draft.text_field_mut(self.field)
    }

    fn insert(&mut self, text: &str) {
        let mut cursor = self.cursor;
        editing::insert_text(self.text_value_mut(), &mut cursor, text);
        self.cursor = cursor;
    }

    fn backspace(&mut self) {
        let mut cursor = self.cursor;
        editing::backspace(self.text_value_mut(), &mut cursor);
        self.cursor = cursor;
    }

    fn delete(&mut self) {
        let mut cursor = self.cursor;
        editing::delete(self.text_value_mut(), &mut cursor);
        self.cursor = cursor;
    }

    fn move_left(&mut self) {
        let value = self.text_value().to_owned();
        editing::move_left(&value, &mut self.cursor);
    }

    fn move_right(&mut self) {
        let value = self.text_value().to_owned();
        editing::move_right(&value, &mut self.cursor);
    }

    fn move_home(&mut self) {
        editing::move_home(&mut self.cursor);
    }

    fn move_end(&mut self) {
        self.cursor = self.text_value().len();
    }

    fn next_field(&mut self) {
        self.focus_field(self.field.next());
    }
}

enum SaveWorkerResult {
    Committed {
        task_id: String,
        outcome: CommandOutcome,
        snapshot: Result<Snapshot, String>,
    },
    Rejected {
        task_id: String,
        failure: CommandFailure,
    },
}

struct RefreshWorkerResult {
    task_id: String,
    purpose: RefreshPurpose,
    snapshot: Result<Snapshot, String>,
}

struct PlannerView {
    title: SharedString,
    subtitle: SharedString,
    schedule_selected_date: NaiveDate,
    schedule_first_weekday: Weekday,
    days: Vec<NaiveDate>,
    rows: Vec<PersonRow>,
    tasks: Vec<model::Task>,
    members: Vec<Member>,
    current_revision: u64,
    source: DataSource,
    server: Option<ServerSession>,
    client_id: String,
    notice: Option<String>,
    error: Option<String>,
    editor: Option<EditorState>,
    focus_handle: FocusHandle,
    search: Entity<SearchInput>,
    #[cfg(any(windows, test))]
    ime: std::rc::Rc<ime::protocol::Protocol>,
    planner: Planner,
    table_row_focus: BTreeMap<String, FocusHandle>,
    table_viewport: planner_view::TableViewport,
    project_id: String,
    preferences: Option<ViewPreferences>,
    fixed_view: Option<Mode>,
    workspace: WorkspaceUiState,
    clock: ProjectClock,
    today: NaiveDate,
    show_filters: bool,
    smoke_frame_pending: bool,
    schedule_trace_pending: bool,
}

struct ProjectClock {
    fixed: Option<NaiveDate>,
    time_zone: String,
    now: fn() -> DateTime<Utc>,
}

impl ProjectClock {
    fn today(&self) -> NaiveDate {
        self.fixed
            .unwrap_or_else(|| planner::project_today((self.now)(), &self.time_zone))
    }
}

/// Sample the effective regional override once, before client or GPUI setup.
/// This requests the user's locale, independently of the thread/UI locale.
fn system_first_weekday(trace: bool) -> Weekday {
    #[cfg(windows)]
    {
        use windows::core::PCWSTR;
        use windows::Win32::Globalization::{
            GetLocaleInfoEx, GetThreadLocale, GetUserDefaultLocaleName, LOCALE_IFIRSTDAYOFWEEK,
        };

        let mut value = [0u16; 2];
        // NULL is LOCALE_NAME_USER_DEFAULT. Without LOCALE_NOUSEROVERRIDE,
        // NLS returns the user's override, or the locale default if unset.
        let written =
            unsafe { GetLocaleInfoEx(PCWSTR::null(), LOCALE_IFIRSTDAYOFWEEK, Some(&mut value)) };
        let nls_weekday = if written == 2 {
            weekday_from_nls(value[0])
        } else {
            None
        };
        let effective = nls_weekday.unwrap_or(Weekday::Mon);
        if trace {
            let error = (written == 0).then(std::io::Error::last_os_error);
            let mut name = [0u16; 85]; // LOCALE_NAME_MAX_LENGTH, including NUL
            let name_len = unsafe { GetUserDefaultLocaleName(&mut name) };
            let user_locale =
                String::from_utf16_lossy(&name[..name_len.saturating_sub(1) as usize]);
            let thread_locale = unsafe { GetThreadLocale() };
            let weekday = nls_weekday.map_or_else(
                || "unavailable".into(),
                |day| day.num_days_from_monday().to_string(),
            );
            eprintln!(
                "kshift-schedule startup pid={} locale={user_locale} thread_lcid={thread_locale:#x} error={error:?} nls_result={written} nls_weekday={weekday} effective={effective}",
                std::process::id(),
            );
        }
        effective
    }
    #[cfg(not(windows))]
    {
        let _ = trace;
        Weekday::Mon
    }
}

#[cfg(any(windows, test))]
fn weekday_from_nls(value: u16) -> Option<Weekday> {
    // NLS returns a single ASCII digit (0 Monday … 6 Sunday) and NUL.
    Weekday::try_from(u8::try_from(value.checked_sub(u16::from(b'0'))?).ok()?).ok()
}

fn app_data_directory() -> Option<PathBuf> {
    let base = if cfg!(windows) {
        std::env::var_os("LOCALAPPDATA").map(PathBuf::from)
    } else if cfg!(target_os = "macos") {
        std::env::home_dir().map(|dir| dir.join("Library/Application Support"))
    } else {
        std::env::var_os("XDG_CONFIG_HOME")
            .map(PathBuf::from)
            .or_else(|| std::env::home_dir().map(|dir| dir.join(".config")))
    };
    base.map(|dir| dir.join("Kshift"))
}

fn preferences_directory() -> Option<PathBuf> {
    app_data_directory().map(|dir| dir.join("planner-views"))
}

fn workspace_preferences_directory() -> Option<PathBuf> {
    app_data_directory().map(|dir| dir.join("workspace-preferences"))
}

impl PlannerView {
    fn from_loaded(
        loaded: LoadedSnapshot,
        fixed_today: Option<NaiveDate>,
        fixed_view: Option<Mode>,
        first_weekday: Weekday,
        preferences: Option<ViewPreferences>,
        cx: &mut Context<Self>,
    ) -> Self {
        let LoadedSnapshot {
            snapshot: loaded_snapshot,
            server,
            workspace: bootstrap,
        } = loaded;
        let workspace = match bootstrap {
            Some(bootstrap) => WorkspaceUiState::from_bootstrap(
                bootstrap.state,
                bootstrap.actor_id,
                bootstrap.preferences,
                bootstrap.error,
                bootstrap.notice,
            ),
            None => WorkspaceUiState::fixture(&loaded_snapshot),
        };
        let snapshot = workspace
            .state
            .project_snapshot()
            .cloned()
            .unwrap_or(loaded_snapshot);
        let active_workspace_id = workspace
            .state
            .active_workspace_id()
            .unwrap_or_default()
            .to_owned();
        let clock = ProjectClock {
            fixed: fixed_today,
            time_zone: snapshot.project.time_zone.clone(),
            now: Utc::now,
        };
        let anchor = clock.today();
        let project_id = snapshot.project.id.clone();
        let mut planner = Planner::new(anchor);
        planner.mode = preferences.as_ref().map_or_else(
            || fixed_view.unwrap_or_default(),
            |prefs| prefs.initial_mode_for_workspace(&active_workspace_id, &project_id, fixed_view),
        );
        let window_start = schedule::week_start(anchor, first_weekday);
        let days = schedule::week_days(window_start);
        let rows =
            schedule::build_rows(&snapshot.members, &snapshot.tasks, window_start, DAY_COUNT);
        let source = if server.is_some() {
            DataSource::Server
        } else {
            DataSource::Fixture
        };
        let workspace_title = workspace
            .state
            .active_workspace()
            .map(|item| item.name.clone());
        let title = if !project_id.is_empty() {
            snapshot.project.name.clone()
        } else {
            workspace_title.unwrap_or_else(|| "Kshift".to_owned())
        };
        let subtitle: SharedString = if project_id.is_empty() {
            "请选择工作区项目".into()
        } else {
            format!(
                "Revision {} · {}",
                snapshot.project.current_revision,
                source.label()
            )
            .into()
        };
        let search = cx.new(SearchInput::new);
        cx.observe(&search, |this, search, cx| {
            let query = search.read(cx).committed();
            if query != this.planner.filter.query {
                this.planner.filter.query = query.to_owned();
                cx.notify();
            }
        })
        .detach();
        if fixed_today.is_none() {
            cx.spawn(async |view, cx| loop {
                cx.background_executor()
                    .timer(Duration::from_secs(15))
                    .await;
                if view.update(cx, |this, cx| this.refresh_today(cx)).is_err() {
                    break;
                }
            })
            .detach();
        }
        Self {
            title: title.into(),
            subtitle,
            schedule_selected_date: anchor,
            schedule_first_weekday: first_weekday,
            days,
            rows,
            tasks: snapshot.tasks.clone(),
            members: snapshot.members.clone(),
            current_revision: snapshot.project.current_revision,
            source,
            server,
            client_id: CommandIds::client_id(),
            notice: None,
            error: None,
            editor: None,
            focus_handle: cx.focus_handle(),
            search,
            #[cfg(any(windows, test))]
            ime: Default::default(),
            planner,
            table_row_focus: BTreeMap::new(),
            table_viewport: planner_view::TableViewport::default(),
            project_id,
            preferences,
            fixed_view,
            workspace,
            clock,
            today: anchor,
            show_filters: false,
            smoke_frame_pending: std::env::var_os("KSHIFT_SMOKE_SECONDS").is_some(),
            schedule_trace_pending: schedule_trace_enabled(),
        }
    }

    fn error(message: String, first_weekday: Weekday, cx: &mut Context<Self>) -> Self {
        let today = Utc::now().date_naive();
        Self {
            title: "Kshift".into(),
            subtitle: "无法加载快照".into(),
            schedule_selected_date: today,
            schedule_first_weekday: first_weekday,
            days: schedule::week_days(schedule::week_start(today, first_weekday)),
            rows: Vec::new(),
            tasks: Vec::new(),
            members: Vec::new(),
            current_revision: 0,
            source: DataSource::Fixture,
            server: None,
            client_id: CommandIds::client_id(),
            notice: None,
            error: Some(message),
            editor: None,
            focus_handle: cx.focus_handle(),
            search: cx.new(SearchInput::new),
            #[cfg(any(windows, test))]
            ime: Default::default(),
            planner: Planner::new(today),
            table_row_focus: BTreeMap::new(),
            table_viewport: planner_view::TableViewport::default(),
            project_id: String::new(),
            preferences: None,
            fixed_view: None,
            workspace: WorkspaceUiState::default(),
            clock: ProjectClock {
                fixed: None,
                time_zone: "UTC".into(),
                now: Utc::now,
            },
            today,
            show_filters: false,
            smoke_frame_pending: false,
            schedule_trace_pending: false,
        }
    }

    fn select_mode(&mut self, mode: Mode, window: &mut Window, cx: &mut Context<Self>) {
        if mode == Mode::Schedule && self.planner.mode != Mode::Schedule && self.editor.is_none() {
            self.leave_search(window, cx);
            if self.search.read(cx).focus_handle(cx).is_focused(window) {
                self.focus_handle.focus(window);
            }
        }
        self.planner.mode = mode;
        if let Some(prefs) = &self.preferences {
            let workspace_id = self
                .workspace
                .state
                .active_workspace_id()
                .unwrap_or_default();
            if let Err(error) = prefs.save_for_workspace(workspace_id, &self.project_id, mode) {
                self.notice = Some(format!("无法保存视图偏好：{error}"));
            }
        }
        cx.notify();
    }

    fn refresh_today(&mut self, cx: &mut Context<Self>) {
        let today = self.clock.today();
        if self.today != today {
            self.today = today;
            cx.notify();
        }
    }

    fn observe_input_focus(&self, window: &mut Window, cx: &mut Context<Self>) {
        let search_focus = self.search.read(cx).focus_handle(cx);
        cx.on_focus(&search_focus, window, |this, window, cx| {
            this.sync_ime_owner(window, cx)
        })
        .detach();
        cx.on_blur(&search_focus, window, |this, window, cx| {
            // If a card click already moved focus, don't retire the newly
            // focused editor when the delayed search blur is delivered.
            this.search
                .update(cx, |search, cx| search.cancel_preedit(cx));
            this.sync_ime_owner(window, cx);
        })
        .detach();
        cx.on_blur(&self.focus_handle, window, |this, window, cx| {
            this.sync_ime_owner(window, cx)
        })
        .detach();
    }

    fn sync_ime_owner(&self, _window: &Window, _cx: &App) {
        #[cfg(any(windows, test))]
        {
            use ime::protocol::Owner;
            let owner = if self
                .editor
                .as_ref()
                .is_some_and(EditorState::fields_enabled)
                && self.focus_handle.is_focused(_window)
            {
                Some(Owner::Editor)
            } else if self.workspace.has_focused_input(_window, _cx) {
                Some(Owner::Workspace)
            } else if self.editor.is_none()
                && self.planner.mode != Mode::Schedule
                && self.search.read(_cx).focus_handle(_cx).is_focused(_window)
            {
                Some(Owner::Search)
            } else {
                None
            };
            if self.ime.focus(owner) {
                Self::cancel_native_ime(_window);
            }
        }
    }

    #[cfg(any(windows, test))]
    fn cancel_native_ime(_window: &Window) {
        #[cfg(windows)]
        if !cfg!(test) {
            // GPUI TestPlatform deliberately has no HWND.
            ime::post_cancel(_window);
        }
    }

    fn retire_ime(&self, _window: &Window) {
        #[cfg(any(windows, test))]
        if self.ime.retire() {
            Self::cancel_native_ime(_window);
        }
    }

    fn leave_search(&self, _window: &Window, cx: &mut Context<Self>) {
        // Fence the native session *before* focus changes or the field is
        // removed, even when START has arrived but no mark is visible yet.
        #[cfg(any(windows, test))]
        if self.ime.owner() == Some(ime::protocol::Owner::Search) && self.ime.focus(None) {
            Self::cancel_native_ime(_window);
        }
        self.search
            .update(cx, |search, cx| search.cancel_preedit(cx));
    }

    fn open_editor_by_id(&mut self, task_id: &str) {
        let Some(task) = self.tasks.iter().find(|task| task.id == task_id).cloned() else {
            self.notice = Some(format!("找不到任务 {task_id}"));
            return;
        };
        self.editor = Some(EditorState::new(
            &task,
            self.current_revision,
            self.source.can_edit(),
            self.client_id.clone(),
        ));
        self.notice = None;
    }

    fn open_editor(&mut self, task_id: String, window: &mut Window, cx: &mut Context<Self>) {
        self.leave_search(window, cx);
        self.open_editor_by_id(&task_id);
        self.focus_handle.focus(window);
        self.sync_ime_owner(window, cx);
        if let Some(editor) = &self.editor {
            println!(
                "kshift-windows: editor opened task={} revision={} version={} editable={}",
                editor.task_id,
                editor.expected_project_revision,
                editor.draft.expected_entity_version,
                editor.editable
            );
        }
        cx.notify();
    }

    fn close_editor(&mut self, window: &Window, cx: &mut Context<Self>) {
        if self.editor.as_ref().is_some_and(EditorState::busy) {
            return;
        }
        self.retire_ime(window);
        self.editor = None;
        self.sync_ime_owner(window, cx);
        cx.notify();
    }

    fn reassign_from_board(
        &mut self,
        task_id: &str,
        assignee: Option<&str>,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        if self.editor.is_some() || !self.source.can_edit() {
            return;
        }
        self.leave_search(window, cx);
        self.open_editor_by_id(task_id);
        let Some(editor) = self.editor.as_mut() else {
            return;
        };
        editor.assignee_only = true;
        editor.draft.assignee_ids = assignee.into_iter().map(str::to_owned).collect();
        if !editor.draft.has_changes(&editor.baseline) {
            self.close_editor(window, cx);
            return;
        }
        self.focus_handle.focus(window);
        self.save_editor(cx);
    }

    fn install_snapshot(&mut self, snapshot: Snapshot) {
        self.clock.time_zone.clone_from(&snapshot.project.time_zone);
        self.today = self.clock.today();
        self.title = snapshot.project.name.clone().into();
        self.current_revision = snapshot.project.current_revision;
        self.members = snapshot.members.clone();
        self.tasks = snapshot.tasks.clone();
        self.rebuild_schedule();
        self.subtitle = format!(
            "Revision {} · {}",
            self.current_revision,
            self.source.label()
        )
        .into();
    }

    fn rebuild_schedule(&mut self) {
        let start = schedule::week_start(self.schedule_selected_date, self.schedule_first_weekday);
        self.days = schedule::week_days(start);
        self.rows = schedule::build_rows(&self.members, &self.tasks, start, DAY_COUNT);
    }

    fn select_schedule_date(&mut self, date: NaiveDate, cx: &mut Context<Self>) {
        self.schedule_selected_date = date;
        self.rebuild_schedule();
        cx.notify();
    }

    fn navigate_schedule_week(&mut self, amount: i32, cx: &mut Context<Self>) {
        self.select_schedule_date(schedule::move_week(self.schedule_selected_date, amount), cx);
    }

    fn save_editor(&mut self, cx: &mut Context<Self>) {
        let Some(editor) = self.editor.as_mut() else {
            return;
        };
        if !editor.can_save() {
            return;
        }
        let Some(server) = &self.server else {
            editor.set_status(EditorStatus::Blocked(
                "没有可写的 server session".to_owned(),
            ));
            cx.notify();
            return;
        };
        let ids = CommandIds::next(&editor.client_id);
        let build_command = if editor.assignee_only {
            TaskDraft::reassignment_command_json
        } else {
            TaskDraft::update_command_json
        };
        let command_json = match build_command(
            &editor.draft,
            &editor.baseline,
            &server.project_id,
            editor.expected_project_revision,
            &ids.client_id,
            &ids.command_id,
        ) {
            Ok(json) => json,
            Err(error) => {
                editor.set_status(EditorStatus::SaveFailed(error));
                cx.notify();
                return;
            }
        };
        let client = server.client.clone();
        let project_id = server.project_id.clone();
        let task_id = editor.task_id.clone();
        editor.set_status(EditorStatus::Saving);

        let task = cx.spawn(async move |view, cx| {
            let result = cx
                .background_spawn(async move {
                    match client.execute_command_json(&command_json) {
                        Ok(value) => match CommandOutcome::parse(&value) {
                            Ok(outcome) => {
                                let snapshot = client.snapshot_json(&project_id).and_then(|json| {
                                    model::parse(&json)
                                        .map_err(|error| format!("parse ffi snapshot: {error}"))
                                });
                                SaveWorkerResult::Committed {
                                    task_id,
                                    outcome,
                                    snapshot,
                                }
                            }
                            Err(error) => SaveWorkerResult::Rejected {
                                task_id,
                                failure: CommandFailure {
                                    code: "protocol_error".to_owned(),
                                    message: error,
                                    retryable: false,
                                    current_revision: None,
                                    entity_id: None,
                                    entity_version: None,
                                },
                            },
                        },
                        Err(error) => SaveWorkerResult::Rejected {
                            task_id,
                            failure: CommandFailure::parse(&error),
                        },
                    }
                })
                .await;
            let _ = view.update(cx, |this, cx| {
                this.complete_save(result);
                cx.notify();
            });
        });
        task.detach();
        cx.notify();
    }

    fn complete_save(&mut self, result: SaveWorkerResult) {
        match result {
            SaveWorkerResult::Committed {
                task_id,
                outcome,
                snapshot,
            } => {
                if self
                    .editor
                    .as_ref()
                    .is_none_or(|editor| editor.task_id != task_id)
                {
                    return;
                }
                match snapshot {
                    Ok(snapshot) => {
                        self.install_snapshot(snapshot);
                        self.editor = None;
                        self.notice = Some(format!(
                            "已保存任务 · Revision {} · Command {}",
                            outcome.revision, outcome.command_id
                        ));
                        println!(
                            "kshift-windows: save committed task={} revision={} command={}",
                            task_id, outcome.revision, outcome.command_id
                        );
                    }
                    Err(message) => {
                        if let Some(editor) = self.editor.as_mut() {
                            editor.set_status(EditorStatus::RefreshRequired {
                                committed_revision: outcome.revision,
                                message: format!("保存已提交，但刷新快照失败：{message}"),
                            });
                        }
                    }
                }
            }
            SaveWorkerResult::Rejected { task_id, failure } => {
                let Some(editor) = self.editor.as_mut() else {
                    return;
                };
                if editor.task_id != task_id {
                    return;
                }
                if failure.is_conflict() {
                    println!(
                        "kshift-windows: save conflict task={} current_revision={:?} current_entity_version={:?} draft_preserved=true",
                        task_id, failure.current_revision, failure.entity_version
                    );
                    editor.set_status(EditorStatus::Conflict(failure));
                } else {
                    eprintln!(
                        "kshift-windows: save failed task={} code={} message={}",
                        task_id, failure.code, failure.message
                    );
                    editor.set_status(EditorStatus::SaveFailed(failure.message));
                }
            }
        }
    }

    fn refresh_editor(&mut self, purpose: RefreshPurpose, cx: &mut Context<Self>) {
        let Some(editor) = self.editor.as_mut() else {
            return;
        };
        if editor.busy() || editor.preedit.is_some() {
            return;
        }
        let Some(server) = &self.server else {
            editor.set_status(EditorStatus::Blocked(
                "没有可刷新的 server session".to_owned(),
            ));
            cx.notify();
            return;
        };
        let client = server.client.clone();
        let project_id = server.project_id.clone();
        let task_id = editor.task_id.clone();
        editor.set_status(EditorStatus::Refreshing);

        let task = cx.spawn(async move |view, cx| {
            let result = cx
                .background_spawn(async move {
                    let snapshot = client.snapshot_json(&project_id).and_then(|json| {
                        model::parse(&json).map_err(|error| format!("parse ffi snapshot: {error}"))
                    });
                    RefreshWorkerResult {
                        task_id,
                        purpose,
                        snapshot,
                    }
                })
                .await;
            let _ = view.update(cx, |this, cx| {
                this.complete_refresh(result);
                cx.notify();
            });
        });
        task.detach();
        cx.notify();
    }

    fn complete_refresh(&mut self, result: RefreshWorkerResult) {
        let Some(editor) = self.editor.as_ref() else {
            return;
        };
        if editor.task_id != result.task_id {
            return;
        }
        match result.snapshot {
            Ok(snapshot) => match result.purpose {
                RefreshPurpose::CloseAfterCommit => {
                    let revision = snapshot.project.current_revision;
                    self.install_snapshot(snapshot);
                    self.editor = None;
                    self.notice = Some(format!("已刷新到 Revision {revision}"));
                }
                RefreshPurpose::KeepDraft => {
                    let task_id = result.task_id;
                    let Some(latest) = snapshot
                        .tasks
                        .iter()
                        .find(|task| task.id == task_id)
                        .cloned()
                    else {
                        if let Some(editor) = self.editor.as_mut() {
                            editor.set_status(EditorStatus::Blocked(
                                "任务已被删除或已无权限读取".to_owned(),
                            ));
                        }
                        return;
                    };
                    let revision = snapshot.project.current_revision;
                    self.install_snapshot(snapshot);
                    if let Some(editor) = self.editor.as_mut() {
                        editor.rebase(&latest, revision);
                    }
                }
            },
            Err(message) => {
                if let Some(editor) = self.editor.as_mut() {
                    editor.set_status(EditorStatus::Blocked(format!("刷新失败：{message}")));
                }
            }
        }
    }

    fn on_key_down(&mut self, event: &KeyDownEvent, window: &mut Window, cx: &mut Context<Self>) {
        let key = event.keystroke.key.as_str();
        let Some(editor) = self.editor.as_mut() else {
            if key == "escape" {
                if self.workspace.create.is_some() {
                    self.close_create_workspace(cx);
                    cx.stop_propagation();
                    return;
                }
                if self.workspace.management.is_some() {
                    self.close_management(cx);
                    cx.stop_propagation();
                    return;
                }
                if self.workspace.menu_open {
                    self.workspace.menu_open = false;
                    cx.notify();
                    cx.stop_propagation();
                    return;
                }
            }
            let search = self.search.read(cx);
            let search_focused = search.focus_handle(cx).is_focused(window);
            if search_focused && search.is_composing() {
                return;
            }
            if key == "tab" {
                if event.keystroke.modifiers.shift {
                    window.focus_prev();
                } else {
                    window.focus_next();
                }
                cx.stop_propagation();
            } else if key == "escape" && search_focused {
                self.focus_handle.focus(window);
            }
            self.sync_ime_owner(window, cx);
            return;
        };
        // Windows normally routes composing keys straight to the IME when the
        // focused handler reports a marked range. If a key reaches GPUI anyway,
        // leave it unhandled: Escape is an IME cancel, not an editor close.
        if editor.preedit.is_some() {
            return;
        }
        if key == "escape" {
            self.close_editor(window, cx);
            cx.stop_propagation();
            return;
        }
        if event.keystroke.modifiers.secondary() && key.eq_ignore_ascii_case("s") {
            self.save_editor(cx);
            cx.stop_propagation();
            return;
        }
        if !editor.fields_enabled() {
            return;
        }
        if event.keystroke.modifiers.secondary() && key.eq_ignore_ascii_case("v") {
            if let Some(text) = cx.read_from_clipboard().and_then(|item| item.text()) {
                editor.insert(&text);
                cx.notify();
            }
            cx.stop_propagation();
            return;
        }
        match key {
            "backspace" => editor.backspace(),
            "delete" => editor.delete(),
            "left" => editor.move_left(),
            "right" => editor.move_right(),
            "home" => editor.move_home(),
            "end" => editor.move_end(),
            "tab" => editor.next_field(),
            "enter" => {
                if editor.field == TextField::Description {
                    editor.insert("\n");
                } else if editor.field == TextField::Title {
                    editor.focus_field(TextField::Description);
                }
            }
            // The platform text-input handler inserts both ordinary typed text
            // and committed IME candidates. KeyDown is not a text commit.
            _ => return,
        }
        self.focus_handle.focus(window);
        cx.stop_propagation();
        cx.notify();
    }

    fn render_header(&self) -> impl IntoElement {
        div().flex().items_center().gap_4().child(
            div()
                .flex()
                .flex_col()
                .gap_1()
                .child(
                    div()
                        .text_xl()
                        .text_color(rgb(TEXT))
                        .child(self.title.clone()),
                )
                .child(
                    div()
                        .text_sm()
                        .text_color(rgb(MUTED))
                        .child(self.subtitle.clone()),
                ),
        )
    }

    fn render_day_headers(&self, cx: &mut Context<Self>) -> impl IntoElement {
        let mut row = div()
            .flex()
            .h(px(44.0))
            .border_b_1()
            .border_color(rgb(BORDER))
            .child(
                div()
                    .w(px(NAME_WIDTH))
                    .text_sm()
                    .text_color(rgb(MUTED))
                    .child("成员"),
            );
        for &day in &self.days {
            let selected = day == self.schedule_selected_date;
            let mut cell = div()
                .id(SharedString::from(format!("schedule-day-{day}")))
                .focusable()
                .tab_stop(true)
                .cursor_pointer()
                .on_click(cx.listener(move |this, _, _, cx| this.select_schedule_date(day, cx)))
                .flex()
                .flex_col()
                .w(px(DAY_WIDTH))
                .justify_center()
                .child(
                    div()
                        .text_sm()
                        .text_color(rgb(if selected { ACCENT } else { TEXT }))
                        .child(schedule::weekday_label(day)),
                )
                .child(
                    div()
                        .text_sm()
                        .text_color(rgb(MUTED))
                        .child(schedule::date_label(day)),
                )
                .border_b_1()
                .border_color(rgb(if selected { ACCENT } else { BORDER }))
                .focus(|style| style.border_color(rgb(WARNING)));
            if schedule::is_weekend(day) {
                cell = cell.bg(rgb(WEEKEND));
            }
            row = row.child(cell);
        }
        row
    }

    fn render_row(&self, row: &PersonRow, cx: &mut Context<Self>) -> impl IntoElement {
        let debug = |part| format!("schedule-{part}:{}", row.id);
        let lanes = row.bars.iter().map(|bar| bar.lane + 1).max().unwrap_or(1);
        let min_height = (ROW_PADDING * 2.0 + LANE_STEP * lanes as f32).max(MIN_ROW_HEIGHT);
        let name = SharedString::from(row.name.clone());
        let role = SharedString::from(row.role_label.clone());
        let counts = SharedString::from(format!(
            "{} 项 · 进行中 {} · P0 {}",
            row.task_count, row.in_progress_count, row.urgent_count
        ));

        let mut timeline = div()
            .relative()
            .flex()
            .flex_none()
            .w(px(DAY_WIDTH * DAY_COUNT as f32));
        for &day in &self.days {
            let mut cell = div().w(px(DAY_WIDTH));
            if schedule::is_weekend(day) {
                cell = cell.bg(rgb(WEEKEND));
            }
            if day.weekday() == Weekday::Sun {
                cell = cell.debug_selector(|| debug("sunday"));
            }
            timeline = timeline.child(cell);
        }
        for bar in &row.bars {
            let task = &self.tasks[bar.task_index];
            let color = schedule::priority_color(task.priority);
            let width = (bar.day_count() as f32 * DAY_WIDTH - BAR_INSET * 2.0).max(32.0);
            let left = bar.start_index as f32 * DAY_WIDTH + BAR_INSET;
            let top = ROW_PADDING + bar.lane as f32 * LANE_STEP;
            let task_id = task.id.clone();
            timeline = timeline.child(
                div()
                    .absolute()
                    .left(px(left))
                    .top(px(top))
                    .w(px(width))
                    .h(px(BAR_HEIGHT))
                    .flex()
                    .items_center()
                    .gap_2()
                    .px_2()
                    .rounded_md()
                    .bg(rgb(color))
                    .text_sm()
                    .text_color(rgb(text_on(color)))
                    .overflow_hidden()
                    .on_mouse_down(
                        MouseButton::Left,
                        cx.listener(move |this, _event, window, cx| {
                            this.open_editor(task_id.clone(), window, cx);
                        }),
                    )
                    .child(schedule::status_glyph(task.status))
                    .child(SharedString::from(task.title.clone()))
                    .child(SharedString::from(task.priority.badge())),
            );
        }

        div()
            .debug_selector(|| debug("row"))
            .flex()
            .flex_none()
            // Absolute task bars do not participate in sizing. Reserve their lanes,
            // but let the member column grow the row to fit its text and padding.
            .min_h(px(min_height))
            .border_b_1()
            .border_color(rgb(BORDER))
            .child(
                div()
                    .flex()
                    .flex_col()
                    .flex_none()
                    .w(px(NAME_WIDTH))
                    .p_2()
                    .gap_1()
                    .child(
                        div()
                            .debug_selector(|| debug("name"))
                            .text_sm()
                            .text_color(rgb(TEXT))
                            .child(name),
                    )
                    .child(
                        div()
                            .debug_selector(|| debug("role"))
                            .text_sm()
                            .text_color(rgb(MUTED))
                            .child(role),
                    )
                    .child(
                        div()
                            .debug_selector(|| debug("counts"))
                            .text_sm()
                            .text_color(rgb(MUTED))
                            .child(counts),
                    ),
            )
            .child(timeline)
    }

    fn render_schedule(&self, cx: &mut Context<Self>) -> gpui::Div {
        let mut list = div()
            .flex()
            .flex_col()
            .min_w(px(NAME_WIDTH + DAY_WIDTH * 7.0))
            .bg(rgb(PANEL))
            .rounded_md()
            .child(
                div()
                    .text_sm()
                    .text_color(rgb(MUTED))
                    .bg(rgb(HEADER))
                    .p_2()
                    .child(format!(
                        "人员 × 自然日期 · {} 至 {}",
                        schedule::date_label(self.days[0]),
                        schedule::date_label(self.days[6])
                    )),
            )
            .child(self.render_day_headers(cx));
        for row in &self.rows {
            list = list.child(self.render_row(row, cx));
        }
        div().flex_1().min_h_0().child(
            div()
                .id("schedule-view")
                .size_full()
                .overflow_scroll()
                .child(list),
        )
    }

    fn render_text_field(
        &self,
        label: &'static str,
        field: TextField,
        editor: &EditorState,
        multiline: bool,
        cx: &mut Context<Self>,
    ) -> impl IntoElement {
        let value = editor.draft.text_field(field);
        let focused = editor.field == field && editor.fields_enabled();
        let caret = editor.input_selection().end;
        let (content, color) = if focused {
            let (before, after) = editing::cursor_parts(editor.input_text(), caret);
            (format!("{before}│{after}"), TEXT)
        } else if value.is_empty() {
            (
                match field {
                    TextField::Title => "任务标题".to_owned(),
                    TextField::Description => "Markdown 说明".to_owned(),
                    TextField::PlannedOn => "YYYY-MM-DD".to_owned(),
                },
                MUTED,
            )
        } else {
            (value.to_owned(), TEXT)
        };

        let text = StyledText::new(content);
        let layout = text.layout().clone();
        let mut input = div()
            .relative()
            .w_full()
            .min_h(px(if multiline { 112.0 } else { 38.0 }))
            .p_2()
            .rounded_md()
            .border_1()
            .border_color(rgb(if focused { ACCENT } else { BORDER }))
            .bg(rgb(BG))
            .text_sm()
            .line_height(px(21.0))
            .whitespace_normal()
            .text_color(rgb(color))
            .child(text);
        if focused {
            let view = cx.entity();
            let focus = self.focus_handle.clone();
            input = input.child(
                canvas(
                    |_, _, _| (),
                    move |bounds, (), window, cx| {
                        // Use the same wrapped layout that draws the visible caret.
                        let origin = layout.position_for_index(caret).unwrap_or_else(|| {
                            point(bounds.left() + px(8.), bounds.top() + px(8.))
                        });
                        let caret_bounds = Bounds::new(origin, size(px(1.), layout.line_height()));
                        window.handle_input(
                            &focus,
                            ElementInputHandler::new(caret_bounds, view),
                            cx,
                        );
                    },
                )
                .absolute()
                .inset_0(),
            );
        }
        if editor.fields_enabled() {
            input = input.on_mouse_down(
                MouseButton::Left,
                cx.listener(move |this, _event, window, cx| {
                    if let Some(editor) = this.editor.as_mut() {
                        editor.focus_field(field);
                    }
                    this.focus_handle.focus(window);
                    cx.notify();
                }),
            );
        }

        div()
            .debug_selector(move || EditorSection::from(field).selector().into())
            .flex()
            .flex_col()
            .gap_1()
            .w_full()
            .child(div().text_sm().text_color(rgb(MUTED)).child(label))
            .child(input)
    }

    fn render_status_selector(
        &self,
        editor: &EditorState,
        cx: &mut Context<Self>,
    ) -> impl IntoElement {
        let mut row = div().flex().flex_wrap().gap_2();
        for status in [
            Status::Todo,
            Status::InProgress,
            Status::Blocked,
            Status::Done,
        ] {
            let selected = editor.draft.status == status;
            let color = if selected {
                schedule::status_color(status)
            } else {
                HEADER
            };
            let text = if selected { text_on(color) } else { TEXT };
            let mut button = div()
                .px_2()
                .py_1()
                .rounded_md()
                .border_1()
                .border_color(rgb(if selected { color } else { BORDER }))
                .bg(rgb(color))
                .text_sm()
                .text_color(rgb(text))
                .debug_selector(move || format!("editor-status:{}", status.label()))
                .child(status.label());
            if editor.fields_enabled() {
                button = button.on_mouse_down(
                    MouseButton::Left,
                    cx.listener(move |this, _event, _window, cx| {
                        if let Some(editor) = this.editor.as_mut() {
                            editor.draft.status = status;
                            editor.reveal_section.set(Some(EditorSection::Status));
                        }
                        cx.notify();
                    }),
                );
            }
            row = row.child(button);
        }
        row
    }

    fn render_priority_selector(
        &self,
        editor: &EditorState,
        cx: &mut Context<Self>,
    ) -> impl IntoElement {
        let mut row = div().flex().flex_wrap().gap_2();
        for priority in [
            Priority::Urgent,
            Priority::High,
            Priority::Medium,
            Priority::Low,
        ] {
            let selected = editor.draft.priority == priority;
            let color = if selected {
                schedule::priority_color(priority)
            } else {
                HEADER
            };
            let text = if selected { text_on(color) } else { TEXT };
            let mut button = div()
                .px_2()
                .py_1()
                .rounded_md()
                .border_1()
                .border_color(rgb(if selected { color } else { BORDER }))
                .bg(rgb(color))
                .text_sm()
                .text_color(rgb(text))
                .debug_selector(move || format!("editor-priority:{}", priority.badge()))
                .child(priority.badge());
            if editor.fields_enabled() {
                button = button.on_mouse_down(
                    MouseButton::Left,
                    cx.listener(move |this, _event, _window, cx| {
                        if let Some(editor) = this.editor.as_mut() {
                            editor.draft.priority = priority;
                            editor.reveal_section.set(Some(EditorSection::Priority));
                        }
                        cx.notify();
                    }),
                );
            }
            row = row.child(button);
        }
        row
    }

    fn render_assignees(&self, editor: &EditorState, cx: &mut Context<Self>) -> impl IntoElement {
        let mut row = div().flex().flex_wrap().gap_2();
        if self.members.is_empty() {
            row = row.child(div().text_sm().text_color(rgb(MUTED)).child("无项目成员"));
        }
        for member in &self.members {
            let selected = editor.draft.assignee_ids.contains(&member.user_id);
            let color = if selected { ACCENT } else { HEADER };
            let text = if selected { text_on(color) } else { TEXT };
            let user_id = member.user_id.clone();
            let debug_user_id = user_id.clone();
            let label = format!("{} · {}", member.display_name, member.role.label());
            let mut button = div()
                .px_2()
                .py_1()
                .rounded_md()
                .border_1()
                .border_color(rgb(if selected { color } else { BORDER }))
                .bg(rgb(color))
                .text_sm()
                .text_color(rgb(text))
                .debug_selector(move || format!("editor-assignee:{debug_user_id}"))
                .child(SharedString::from(label));
            if editor.input_enabled() {
                button = button.on_mouse_down(
                    MouseButton::Left,
                    cx.listener(move |this, _event, _window, cx| {
                        if let Some(editor) = this.editor.as_mut() {
                            editor.draft.toggle_assignee(&user_id);
                            editor.reveal_section.set(Some(EditorSection::Assignees));
                        }
                        cx.notify();
                    }),
                );
            }
            row = row.child(button);
        }
        row
    }

    fn render_editor(&self, window: &Window, cx: &mut Context<Self>) -> impl IntoElement {
        let panel = div().id("task-editor");
        let Some(editor) = &self.editor else {
            return panel;
        };
        let compact = window.viewport_size().height < px(EDITOR_COMPACT_HEIGHT);
        let busy = editor.busy();
        let can_save = editor.can_save();
        let title = if editor.editable {
            "编辑任务"
        } else {
            "任务详情 · 只读"
        };
        let meta = format!(
            "Project revision {} · Task version {} · {}",
            editor.expected_project_revision, editor.draft.expected_entity_version, editor.task_id
        );

        let close = {
            let mut button = div()
                .debug_selector(|| "editor-close".into())
                .px_2()
                .py_1()
                .rounded_md()
                .border_1()
                .border_color(rgb(BORDER))
                .text_sm()
                .text_color(rgb(TEXT))
                .child("关闭");
            if !busy {
                button = button.on_mouse_down(
                    MouseButton::Left,
                    cx.listener(|this, _event, window, cx| this.close_editor(window, cx)),
                );
            }
            button
        };

        // Give copy and actions separate rows: long notices must never consume
        // the horizontal space reserved for Refresh, Save and Close.
        let mut actions = div().flex().flex_wrap().items_center().gap_2();
        let mut status = div()
            .id("task-editor-status")
            .debug_selector(|| "editor-status-viewport".into())
            .flex()
            .flex_col()
            .gap_1()
            .min_w_0()
            .when(!compact, |status| {
                status.max_h(px(160.)).overflow_y_scroll()
            });
        match &editor.status {
            EditorStatus::Idle => {}
            EditorStatus::Saving => {
                status = status.child(editor_status_copy("editor-status", ACCENT, "正在保存…"));
            }
            EditorStatus::SaveFailed(message) | EditorStatus::Blocked(message) => {
                status = status.child(editor_status_copy(
                    "editor-status",
                    schedule::STATUS_BLOCKED,
                    message.clone(),
                ));
            }
            EditorStatus::Conflict(failure) => {
                let revision = failure
                    .current_revision
                    .map(|value| value.to_string())
                    .unwrap_or_else(|| "未知".to_owned());
                let version = failure
                    .entity_version
                    .map(|value| value.to_string())
                    .unwrap_or_else(|| "未知".to_owned());
                status = status
                    .child(editor_status_copy(
                        "editor-status",
                        schedule::STATUS_BLOCKED,
                        "版本冲突：未覆盖服务器数据。",
                    ))
                    .child(editor_status_copy(
                        "editor-status-detail",
                        WARNING,
                        format!(
                            "最新 Revision {revision} · Version {version}。刷新后草稿仍会保留。"
                        ),
                    ));
                actions = actions.child(
                    div()
                        .debug_selector(|| "editor-refresh".into())
                        .px_2()
                        .py_1()
                        .rounded_md()
                        .bg(rgb(WARNING))
                        .text_sm()
                        .text_color(rgb(text_on(WARNING)))
                        .on_mouse_down(
                            MouseButton::Left,
                            cx.listener(|this, _event, _window, cx| {
                                this.refresh_editor(RefreshPurpose::KeepDraft, cx);
                            }),
                        )
                        .child("刷新并保留草稿"),
                );
            }
            EditorStatus::Refreshing => {
                status = status.child(editor_status_copy("editor-status", ACCENT, "正在刷新快照…"));
            }
            EditorStatus::RefreshRequired {
                committed_revision,
                message,
            } => {
                status = status
                    .child(editor_status_copy(
                        "editor-status",
                        SUCCESS,
                        format!("Revision {committed_revision} 已提交。"),
                    ))
                    .child(editor_status_copy(
                        "editor-status-detail",
                        WARNING,
                        message.clone(),
                    ));
                actions = actions.child(
                    div()
                        .px_2()
                        .py_1()
                        .rounded_md()
                        .bg(rgb(WARNING))
                        .text_sm()
                        .text_color(rgb(text_on(WARNING)))
                        .on_mouse_down(
                            MouseButton::Left,
                            cx.listener(|this, _event, _window, cx| {
                                this.refresh_editor(RefreshPurpose::CloseAfterCommit, cx);
                            }),
                        )
                        .child("刷新并关闭"),
                );
            }
            EditorStatus::ReadyAfterRefresh(message) => {
                status = status.child(editor_status_copy(
                    "editor-status",
                    SUCCESS,
                    message.clone(),
                ));
            }
            EditorStatus::OverlappingEdits(fields) => {
                let labels = fields
                    .iter()
                    .map(|field| match field {
                        DraftField::Title => "标题",
                        DraftField::Description => "说明",
                        DraftField::Status => "状态",
                        DraftField::Priority => "优先级",
                        DraftField::Assignees => "负责人",
                        DraftField::PlannedOn => "计划日期",
                    })
                    .collect::<Vec<_>>()
                    .join("、");
                status = status
                    .child(editor_status_copy(
                        "editor-overlapping-edits",
                        WARNING,
                        format!("字段冲突：{labels}"),
                    ))
                    .child(editor_status_copy(
                        "editor-status-detail",
                        WARNING,
                        "不能重试。请记录草稿，关闭后重新编辑。",
                    ));
            }
        }

        if editor.editable {
            let mut save = div()
                .debug_selector(|| "editor-save".into())
                .px_3()
                .py_1()
                .rounded_md()
                .border_1()
                .border_color(rgb(if can_save { ACCENT } else { BORDER }))
                .bg(rgb(if can_save { ACCENT } else { HEADER }))
                .text_sm()
                .text_color(rgb(if can_save { 0xFF_FF_FF } else { MUTED }))
                .child("保存");
            if can_save {
                save = save.on_mouse_down(
                    MouseButton::Left,
                    cx.listener(|this, _event, _window, cx| this.save_editor(cx)),
                );
            }
            actions = actions.child(save);
        } else {
            status = status.child(editor_status_copy(
                "editor-read-only",
                MUTED,
                "fixture 模式只读；设置 KSHIFT_ENDPOINT 后可编辑。",
            ));
        }

        // Let the editor fields scroll first so new notices stay next to
        // the actions even when the form grows taller in a narrow window.
        let fields = div()
            .debug_selector(|| "editor-fields".into())
            .flex()
            .flex_col()
            .gap_3()
            .min_h_0()
            .child(
                div()
                    .flex()
                    .items_center()
                    .gap_2()
                    .child(div().flex_1().text_lg().text_color(rgb(TEXT)).child(title))
                    .child(
                        div()
                            .text_sm()
                            .text_color(rgb(MUTED))
                            .child("Esc 关闭 · Ctrl+S 保存"),
                    ),
            )
            .child(
                div()
                    .text_sm()
                    .text_color(rgb(MUTED))
                    .child(SharedString::from(meta)),
            )
            .child(self.render_text_field("标题", TextField::Title, editor, false, cx))
            .child(self.render_text_field(
                "Markdown 说明",
                TextField::Description,
                editor,
                true,
                cx,
            ))
            .child(
                div()
                    .flex()
                    .flex_col()
                    .gap_1()
                    .debug_selector(|| EditorSection::Status.selector().into())
                    .child(div().text_sm().text_color(rgb(MUTED)).child("状态"))
                    .child(self.render_status_selector(editor, cx)),
            )
            .child(
                div()
                    .flex()
                    .flex_col()
                    .gap_1()
                    .debug_selector(|| EditorSection::Priority.selector().into())
                    .child(div().text_sm().text_color(rgb(MUTED)).child("优先级"))
                    .child(self.render_priority_selector(editor, cx)),
            )
            .child(
                div()
                    .flex()
                    .flex_col()
                    .gap_1()
                    .debug_selector(|| EditorSection::Assignees.selector().into())
                    .child(div().text_sm().text_color(rgb(MUTED)).child("负责人"))
                    .child(self.render_assignees(editor, cx)),
            )
            .child(self.render_text_field("计划日期", TextField::PlannedOn, editor, false, cx));
        let fields = if let Some(section) = editor.reveal_section.take() {
            let scroll = editor.fields_scroll.clone();
            let pending = Cell::new(Some(section));
            fields.on_children_prepainted(move |_, window, cx| {
                if let Some(section) = pending.take() {
                    reveal_editor_section(&scroll, section, window, cx);
                }
            })
        } else {
            fields
        };

        let footer = div()
            .flex()
            .flex_col()
            .flex_none()
            .gap_2()
            .min_w_0()
            .border_t_1()
            .border_color(rgb(BORDER))
            .pt_3()
            .when(
                !matches!(editor.status, EditorStatus::Idle) || !editor.editable,
                |footer| footer.child(status),
            )
            .child(actions.child(close));
        // In a short client the pinned footer could consume the entire form.
        // Put it after the fields in their scroll region instead of nesting
        // scroll areas. Appending it preserves the field indices for focus.
        let (fields, pinned_footer) = if compact {
            (fields.child(footer), None)
        } else {
            (fields, Some(footer))
        };

        panel
            .debug_selector(|| "editor-panel".into())
            .w(px(430.0))
            .min_w_0()
            .max_w_full()
            .max_h_full()
            .when(!compact, |panel| panel.overflow_y_scroll())
            .flex()
            .flex_col()
            .gap_3()
            .p_4()
            .rounded_md()
            .border_1()
            .border_color(rgb(BORDER))
            .bg(rgb(EDITOR_PANEL))
            .child(
                fields
                    .id("task-editor-fields")
                    .track_scroll(&editor.fields_scroll)
                    .overflow_y_scroll(),
            )
            .when_some(pinned_footer, |panel, footer| panel.child(footer))
    }
}

impl Render for PlannerView {
    fn render(&mut self, window: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        accessibility::begin_frame();
        self.sync_ime_owner(window, cx);
        let mut root = div()
            .relative()
            .flex()
            .flex_col()
            .size_full()
            .bg(rgb(BG))
            .p_6()
            .gap_4()
            .track_focus(&self.focus_handle)
            .on_key_down(cx.listener(Self::on_key_down))
            .child(self.render_header())
            .child(self.render_workspace_navigation(cx));
        if let Some(message) = &self.error {
            root = root.child(
                div()
                    .rounded_md()
                    .border_1()
                    .border_color(rgb(schedule::STATUS_BLOCKED))
                    .p_4()
                    .text_sm()
                    .text_color(rgb(TEXT))
                    .child(SharedString::from(message.clone())),
            );
            return root;
        }
        if let Some(notice) = &self.notice {
            root = root.child(
                div()
                    .rounded_md()
                    .border_1()
                    .border_color(rgb(SUCCESS))
                    .p_3()
                    .text_sm()
                    .text_color(rgb(TEXT))
                    .child(SharedString::from(notice.clone())),
            );
        }
        if self.workspace.state.project_snapshot().is_some() {
            let planner = div()
                .flex()
                .flex_col()
                .flex_1()
                .min_h_0()
                .gap_2()
                .child(self.render_planner_toolbar(cx))
                .child(self.render_planner_content(window, cx));
            root = root.child(planner);
        } else {
            root = root.child(self.render_workspace_empty_state(cx));
        }
        if self.schedule_trace_pending && self.planner.mode == Mode::Schedule {
            eprintln!(
                "kshift-schedule render first={} selected={} start={} end={} columns={}",
                self.schedule_first_weekday,
                self.schedule_selected_date,
                self.days[0],
                self.days[6],
                self.days.len(),
            );
            self.schedule_trace_pending = false;
        }
        if self.smoke_frame_pending {
            println!(
                "kshift-windows: planner rendered view={:?}",
                self.planner.mode
            );
            self.smoke_frame_pending = false;
        }
        if self.workspace.management.is_some() || self.workspace.create.is_some() {
            root = root.child(self.render_workspace_panels(cx));
        }
        if self.editor.is_some() {
            // Prevent a click on a card behind the editor from replacing an unsaved draft.
            root = root.child(
                div()
                    .absolute()
                    .top_0()
                    .left_0()
                    .size_full()
                    .p_6()
                    .flex()
                    .justify_end()
                    .items_start()
                    .occlude()
                    .child(self.render_editor(window, cx)),
            );
        }
        root
    }
}

impl Focusable for PlannerView {
    fn focus_handle(&self, _: &App) -> FocusHandle {
        self.focus_handle.clone()
    }
}

fn editor_status_copy(
    selector: &'static str,
    color: u32,
    message: impl Into<SharedString>,
) -> gpui::Div {
    div()
        .debug_selector(move || selector.into())
        .min_w_0()
        .whitespace_normal()
        .text_sm()
        .text_color(rgb(color))
        .child(message.into())
}

fn text_on(background: u32) -> u32 {
    let red = (background >> 16) & 0xFF;
    let green = (background >> 8) & 0xFF;
    let blue = background & 0xFF;
    let luminance = (red * 299 + green * 587 + blue * 114) / 1000;
    if luminance > 160 {
        0x101216
    } else {
        0xFF_FF_FF
    }
}

#[derive(Default)]
struct CliArgs {
    snapshot: Option<String>,
    today: Option<NaiveDate>,
    open_task: Option<String>,
    smoke_edit: bool,
    mode: Option<Mode>,
}

fn parse_args() -> CliArgs {
    let mut parsed = CliArgs::default();
    let mut args = std::env::args().skip(1);
    while let Some(arg) = args.next() {
        match arg.as_str() {
            "--snapshot" => parsed.snapshot = args.next(),
            "--today" => parsed.today = args.next().and_then(|value| schedule::parse_date(&value)),
            "--open-task" => parsed.open_task = args.next(),
            "--smoke-edit" => parsed.smoke_edit = true,
            "--view" => {
                parsed.mode = args.next().as_deref().and_then(Mode::from_key);
                if parsed.mode.is_none() {
                    eprintln!("--view expects schedule, board, calendar or table");
                    std::process::exit(2);
                }
            }
            other => parsed.snapshot = Some(other.to_owned()),
        }
    }
    parsed
}

fn load_snapshot(args: &CliArgs) -> Result<LoadedSnapshot, String> {
    if let Some(path) = &args.snapshot {
        return model::load(path).map(|snapshot| LoadedSnapshot {
            snapshot,
            server: None,
            workspace: None,
        });
    }
    if let Ok(path) = std::env::var("KSHIFT_SNAPSHOT") {
        return model::load(path).map(|snapshot| LoadedSnapshot {
            snapshot,
            server: None,
            workspace: None,
        });
    }
    if std::env::var("KSHIFT_ENDPOINT").is_ok() {
        return load_from_ffi();
    }
    Err("缺少数据源。使用 --snapshot <path>，或设置 KSHIFT_SNAPSHOT。".to_owned())
}

fn parse_workspace_response<T>(
    result: Result<String, String>,
    parse: impl FnOnce(&str) -> Result<T, serde_json::Error>,
    label: &str,
) -> Result<T, WorkspaceFailure> {
    let text = result.map_err(|error| WorkspaceFailure::parse(&error))?;
    parse(&text).map_err(|error| {
        WorkspaceFailure::local("protocol_error", format!("解析{label}失败：{error}"), false)
    })
}

fn placeholder_snapshot(workspace_id: Option<&str>, name: Option<String>) -> Snapshot {
    Snapshot {
        project: Project {
            id: String::new(),
            workspace_id: workspace_id.map(str::to_owned),
            name: name.unwrap_or_default(),
            time_zone: "UTC".to_owned(),
            current_revision: 0,
        },
        members: Vec::new(),
        tasks: Vec::new(),
    }
}

fn locate_hinted_project(
    client: &dyn PlannerClient,
    workspaces: &[kshift_windows::model::WorkspaceSummary],
    project_id: &str,
) -> Option<(String, String)> {
    for workspace in workspaces {
        let Ok(json) = client.list_workspace_projects_json(&workspace.id) else {
            continue;
        };
        let Ok(projects) = model::parse_workspace_projects(&json) else {
            continue;
        };
        if let Some(project) = projects
            .projects
            .iter()
            .find(|project| project.id.eq_ignore_ascii_case(project_id))
        {
            return Some((workspace.id.clone(), project.id.clone()));
        }
    }
    None
}

fn load_workspace_into_state(
    client: &dyn PlannerClient,
    state: &mut WorkspaceState,
    workspace_id: &str,
    preferred_project: Option<&str>,
    error: &mut Option<WorkspaceFailure>,
    notice: &mut Option<String>,
) {
    match parse_workspace_response(
        client.workspace_snapshot_json(workspace_id),
        model::parse_workspace_snapshot,
        "工作区快照",
    ) {
        Ok(snapshot) => {
            state.install_workspace_snapshot(workspace_id, snapshot);
        }
        Err(failure) => {
            if failure.is_permission_denied() && !state.active_is_personal() {
                if let Some(personal) = state.fallback_to_personal() {
                    if personal != workspace_id {
                        *notice = Some("当前工作区已不可访问，已返回个人空间。".to_owned());
                        load_workspace_into_state(client, state, &personal, None, error, notice);
                        return;
                    }
                }
            }
            *error = Some(failure);
        }
    }

    let list = match parse_workspace_response(
        client.list_workspace_projects_json(workspace_id),
        model::parse_workspace_projects,
        "项目列表",
    ) {
        Ok(list) => list,
        Err(failure) => {
            *error = Some(failure);
            return;
        }
    };
    let selected_project = match state.install_projects(workspace_id, list, preferred_project) {
        Ok(selected) => selected,
        Err(state_error) => {
            *error = Some(WorkspaceFailure::local(
                "protocol_error",
                state_error.to_string(),
                false,
            ));
            return;
        }
    };
    let Some(project_id) = selected_project else {
        return;
    };

    let Some(project) = state.selected_project() else {
        return;
    };
    // Workspace Owner/Admin can see metadata for projects they have not
    // joined. Do not request task content in that case.
    if project.role.is_none() {
        state.clear_project_snapshot();
        return;
    }
    match parse_workspace_response(client.snapshot_json(&project_id), model::parse, "项目快照")
    {
        Ok(snapshot) => {
            if let Err(state_error) = state.install_project_snapshot(workspace_id, snapshot) {
                *error = Some(WorkspaceFailure::local(
                    "protocol_error",
                    state_error.to_string(),
                    false,
                ));
            }
        }
        Err(failure) => {
            state.clear_project_snapshot();
            *error = Some(failure);
        }
    }
}

fn load_from_ffi() -> Result<LoadedSnapshot, String> {
    let endpoint = required_env("KSHIFT_ENDPOINT")?;
    let ca_path = required_env("KSHIFT_CA_PEM")?;
    let token = required_env("KSHIFT_TOKEN")?;
    let ca = std::fs::read(&ca_path).map_err(|error| format!("read {ca_path}: {error}"))?;
    let host = Arc::new(kshift_ffi::host::HostClient::connect(
        &endpoint,
        ca,
        std::env::var("KSHIFT_TLS_DOMAIN").ok(),
        None,
    )?);
    host.set_token(&token)?;
    let client: Arc<dyn PlannerClient> = host;

    let workspace_preferences = workspace_preferences_directory().map(WorkspacePreferences::new);
    let actor_id = std::env::var("KSHIFT_ACTOR_ID")
        .ok()
        .map(|value| value.trim().to_owned())
        .filter(|value| !value.is_empty());
    let saved_preferences = actor_id
        .as_deref()
        .and_then(|actor| {
            workspace_preferences
                .as_ref()
                .map(|store| store.load(actor))
        })
        .unwrap_or_default();
    let mut state = WorkspaceState::default();
    let mut error = None;
    let mut notice = None;

    let workspaces = match parse_workspace_response(
        client.list_workspaces_json(),
        model::parse_workspace_list,
        "工作区列表",
    ) {
        Ok(list) => list,
        Err(failure) => {
            let snapshot = placeholder_snapshot(None, None);
            return Ok(LoadedSnapshot {
                snapshot,
                server: Some(ServerSession {
                    client,
                    project_id: String::new(),
                }),
                workspace: Some(WorkspaceBootstrap {
                    state,
                    actor_id,
                    preferences: workspace_preferences,
                    error: Some(failure),
                    notice,
                }),
            });
        }
    };

    let project_hint = std::env::var("KSHIFT_PROJECT_ID")
        .ok()
        .map(|value| value.trim().to_owned())
        .filter(|value| !value.is_empty());
    let hinted = project_hint.as_deref().and_then(|project_id| {
        locate_hinted_project(client.as_ref(), &workspaces.workspaces, project_id)
    });
    let selected_override = hinted
        .as_ref()
        .map(|(workspace_id, _)| workspace_id.as_str());
    let selection = state.load_workspaces(
        workspaces,
        selected_override.or(saved_preferences.active_workspace_id.as_deref()),
    );
    if selection.used_fallback {
        notice = Some("已保存的工作区不再可访问，已恢复个人空间。".to_owned());
    }
    if let Some(workspace_id) = state.active_workspace_id().map(str::to_owned) {
        let preferred_project = hinted
            .as_ref()
            .map(|(_, project_id)| project_id.clone())
            .or_else(|| {
                saved_preferences
                    .selected_projects
                    .get(&workspace_id)
                    .cloned()
            });
        load_workspace_into_state(
            client.as_ref(),
            &mut state,
            &workspace_id,
            preferred_project.as_deref(),
            &mut error,
            &mut notice,
        );
    } else {
        error = Some(WorkspaceFailure::local(
            "no_workspace",
            "没有可访问的默认个人工作区。请确认账号状态后重试。",
            true,
        ));
    }

    let snapshot = state
        .project_snapshot()
        .cloned()
        .unwrap_or_else(|| placeholder_snapshot(state.active_workspace_id(), None));
    let project_id = state.selected_project_id().unwrap_or_default().to_owned();
    Ok(LoadedSnapshot {
        snapshot,
        server: Some(ServerSession { client, project_id }),
        workspace: Some(WorkspaceBootstrap {
            state,
            actor_id,
            preferences: workspace_preferences,
            error,
            notice,
        }),
    })
}

fn required_env(name: &str) -> Result<String, String> {
    std::env::var(name).map_err(|_| format!("缺少环境变量 {name}"))
}

fn schedule_trace_enabled() -> bool {
    std::env::var("KSHIFT_SCHEDULE_TRACE").as_deref() == Ok("1")
}

fn main() {
    let first_weekday = system_first_weekday(schedule_trace_enabled());
    if let Ok(seconds) = std::env::var("KSHIFT_SMOKE_SECONDS") {
        let seconds: u64 = seconds.parse().unwrap_or(3);
        std::thread::spawn(move || {
            std::thread::sleep(Duration::from_secs(seconds));
            println!("kshift-windows: smoke window alive; exiting");
            std::process::exit(0);
        });
    }

    let args = parse_args();
    let mode = args.mode;
    let open_task = args.open_task.clone();
    let smoke_edit = args.smoke_edit
        || std::env::var("KSHIFT_SMOKE_EDIT")
            .is_ok_and(|value| matches!(value.as_str(), "1" | "true" | "yes"));
    let loaded = match load_snapshot(&args) {
        Ok(loaded) => {
            println!(
                "kshift-windows: snapshot loaded project={} tasks={} editable={}",
                loaded.snapshot.project.name,
                loaded.snapshot.tasks.len(),
                loaded.server.is_some()
            );
            loaded
        }
        Err(message) => {
            eprintln!("kshift-windows: {message}");
            Application::new().run(move |cx: &mut App| {
                let bounds = Bounds::centered(None, size(px(WINDOW_WIDTH), px(WINDOW_HEIGHT)), cx);
                cx.open_window(
                    WindowOptions {
                        window_bounds: Some(WindowBounds::Windowed(bounds)),
                        ..Default::default()
                    },
                    move |window, cx| {
                        let view =
                            cx.new(|cx| PlannerView::error(message.clone(), first_weekday, cx));
                        window.focus(&view.read(cx).focus_handle);
                        view
                    },
                )
                .expect("open window");
                cx.activate(true);
                println!("kshift-windows: window opened");
            });
            return;
        }
    };

    Application::new().run(move |cx: &mut App| {
        SearchInput::bind_keys(cx);
        let bounds = Bounds::centered(None, size(px(WINDOW_WIDTH), px(WINDOW_HEIGHT)), cx);
        cx.open_window(
            WindowOptions {
                window_bounds: Some(WindowBounds::Windowed(bounds)),
                ..Default::default()
            },
            move |window, cx| {
                let view = cx.new(|cx| {
                    let mut view = PlannerView::from_loaded(
                        loaded,
                        args.today,
                        mode,
                        first_weekday,
                        preferences_directory().map(ViewPreferences::new),
                        cx,
                    );
                    if let Some(task_id) = open_task.as_deref() {
                        view.open_editor_by_id(task_id);
                        if let Some(editor) = &view.editor {
                            println!(
                                "kshift-windows: editor opened at startup task={} editable={}",
                                editor.task_id, editor.editable
                            );
                        }
                    }
                    if smoke_edit {
                        if let Some(editor) = &mut view.editor {
                            editor.draft.title = format!("{} [smoke]", editor.draft.title);
                            editor.cursor = editor.draft.title.len();
                        }
                        view.save_editor(cx);
                    }
                    view
                });
                #[cfg(windows)]
                assert!(
                    ime::install(window, view.read(cx).ime.clone()),
                    "could not install the Windows text-input adapter"
                );
                view.update(cx, |this, cx| this.observe_input_focus(window, cx));
                window.focus(&view.read(cx).focus_handle);
                view
            },
        )
        .expect("open window");
        cx.activate(true);
        println!("kshift-windows: window opened");
    });
}
