//! Single-line gpui text input. The platform owns IME composition and commits
//! text through EntityInputHandler (UTF-16 for the platform, UTF-8 internally).

use std::ops::Range;

use gpui::prelude::*;
use gpui::{
    actions, canvas, div, fill, point, px, rgb, rgba, size, Action, App, Bounds, ClipboardItem,
    Context, CursorStyle, ElementInputHandler, EntityInputHandler, FocusHandle, Focusable,
    KeyBinding, MouseButton, Pixels, Point, Render, ShapedLine, SharedString, TextRun,
    UTF16Selection, UnderlineStyle, Window,
};
use unicode_segmentation::UnicodeSegmentation;

use super::{
    editor_input::{checked_utf8_range, utf8_offset},
    ime, ACCENT, BORDER, MUTED, PANEL, TEXT, WARNING,
};

actions!(
    planner_search,
    [
        Left,
        Right,
        SelectLeft,
        SelectRight,
        Home,
        End,
        SelectHome,
        SelectEnd,
        SelectAll,
        Backspace,
        Delete,
        Copy,
        Cut,
        Paste
    ]
);
const KEY_CONTEXT: &str = "PlannerSearch";

pub(super) struct SearchInput {
    id: SharedString,
    placeholder: SharedString,
    aria_label: SharedString,
    width: f32,
    focus: FocusHandle,
    content: String,
    committed: String,
    anchor: usize,
    cursor: usize,
    marked: Option<Range<usize>>,
    marked_dead_key: bool,
    preedit_selection: Option<(usize, usize)>,
    layout: Option<(ShapedLine, Bounds<Pixels>)>,
}

impl SearchInput {
    pub fn new(cx: &mut Context<Self>) -> Self {
        Self::with_config(
            "planner-search",
            "搜索标题、描述或标签",
            "搜索标题、描述或标签",
            214.0,
            cx,
        )
    }

    pub fn workspace_field(
        id: impl Into<SharedString>,
        placeholder: impl Into<SharedString>,
        aria_label: impl Into<SharedString>,
        width: f32,
        cx: &mut Context<Self>,
    ) -> Self {
        Self::with_config(id, placeholder, aria_label, width, cx)
    }

    fn with_config(
        id: impl Into<SharedString>,
        placeholder: impl Into<SharedString>,
        aria_label: impl Into<SharedString>,
        width: f32,
        cx: &mut Context<Self>,
    ) -> Self {
        Self {
            id: id.into(),
            placeholder: placeholder.into(),
            aria_label: aria_label.into(),
            width,
            focus: cx.focus_handle().tab_stop(true),
            content: String::new(),
            committed: String::new(),
            anchor: 0,
            cursor: 0,
            marked: None,
            marked_dead_key: false,
            preedit_selection: None,
            layout: None,
        }
    }

    pub fn bind_keys(cx: &mut App) {
        cx.bind_keys([
            KeyBinding::new("left", Left, Some(KEY_CONTEXT)),
            KeyBinding::new("right", Right, Some(KEY_CONTEXT)),
            KeyBinding::new("shift-left", SelectLeft, Some(KEY_CONTEXT)),
            KeyBinding::new("shift-right", SelectRight, Some(KEY_CONTEXT)),
            KeyBinding::new("home", Home, Some(KEY_CONTEXT)),
            KeyBinding::new("end", End, Some(KEY_CONTEXT)),
            KeyBinding::new("shift-home", SelectHome, Some(KEY_CONTEXT)),
            KeyBinding::new("shift-end", SelectEnd, Some(KEY_CONTEXT)),
            KeyBinding::new("backspace", Backspace, Some(KEY_CONTEXT)),
            KeyBinding::new("delete", Delete, Some(KEY_CONTEXT)),
            KeyBinding::new("secondary-a", SelectAll, Some(KEY_CONTEXT)),
            KeyBinding::new("secondary-c", Copy, Some(KEY_CONTEXT)),
            KeyBinding::new("secondary-x", Cut, Some(KEY_CONTEXT)),
            KeyBinding::new("secondary-v", Paste, Some(KEY_CONTEXT)),
        ]);
    }

    pub fn committed(&self) -> &str {
        &self.committed
    }

    pub fn set_value(&mut self, value: impl Into<String>, cx: &mut Context<Self>) {
        self.content = value.into().replace(['\r', '\n'], " ");
        self.committed.clone_from(&self.content);
        self.anchor = self.content.len();
        self.cursor = self.content.len();
        self.marked = None;
        self.preedit_selection = None;
        cx.notify();
    }

    pub fn is_composing(&self) -> bool {
        self.marked.is_some()
    }

    fn edit_action<A: Action>(
        cx: &Context<Self>,
        action: impl Fn(&mut Self, &mut Window, &mut Context<Self>) + 'static,
    ) -> impl Fn(&A, &mut Window, &mut App) + 'static {
        let input = cx.entity().downgrade();
        move |_, window, cx| {
            let _ = input.update(cx, |this, cx| {
                if this.is_composing() {
                    // GPUI actions stop propagation by default. Leave composing
                    // keys to the platform, even if they reached the keymap.
                    cx.propagate();
                } else {
                    action(this, window, cx);
                }
            });
        }
    }

    pub fn clear(&mut self, cx: &mut Context<Self>) {
        self.content.clear();
        self.commit(0, cx);
    }

    fn selection(&self) -> Range<usize> {
        self.anchor.min(self.cursor)..self.anchor.max(self.cursor)
    }

    fn move_to(&mut self, offset: usize, extend: bool, cx: &mut Context<Self>) {
        if !extend {
            self.anchor = offset;
        }
        self.cursor = offset;
        cx.notify();
    }

    fn adjacent(&self, right: bool) -> usize {
        let mut boundaries = self.content.grapheme_indices(true).map(|(i, _)| i);
        if right {
            boundaries
                .find(|&i| i > self.cursor)
                .unwrap_or(self.content.len())
        } else {
            boundaries.rev().find(|&i| i < self.cursor).unwrap_or(0)
        }
    }

    fn arrow(&mut self, right: bool, extend: bool, cx: &mut Context<Self>) {
        let selection = self.selection();
        let position = if extend || selection.is_empty() {
            self.adjacent(right)
        } else if right {
            selection.end
        } else {
            selection.start
        };
        self.move_to(position, extend, cx);
    }

    fn erase(&mut self, right: bool, cx: &mut Context<Self>) {
        if self.selection().is_empty() {
            self.anchor = self.adjacent(right);
        }
        self.replace_committed_selection("", cx);
    }

    fn utf16(&self, offset: usize) -> usize {
        self.content[..offset].encode_utf16().count()
    }

    fn utf8_range(&self, range: Range<usize>) -> Range<usize> {
        utf8_offset(&self.content, range.start)
            ..utf8_offset(&self.content, range.end.max(range.start))
    }

    fn target(&self, range: Option<Range<usize>>) -> Option<Range<usize>> {
        match (range, &self.marked) {
            (Some(range), marked) => {
                let range = checked_utf8_range(&self.content, range)?;
                marked
                    .as_ref()
                    .is_none_or(|mark| *mark == range)
                    .then_some(range)
            }
            (None, marked) => Some(marked.clone().unwrap_or_else(|| self.selection())),
        }
    }

    fn replace_committed_selection(&mut self, text: &str, cx: &mut Context<Self>) {
        let range = self.selection();
        let text = text.replace(['\r', '\n'], " ");
        let caret = range.start + text.len();
        self.content.replace_range(range, &text);
        self.commit(caret, cx);
    }

    pub(super) fn cancel_preedit(&mut self, cx: &mut Context<Self>) {
        if let Some((anchor, cursor)) = self.preedit_selection.take() {
            self.content.clone_from(&self.committed);
            self.marked = None;
            self.anchor = anchor;
            self.cursor = cursor;
            cx.notify();
        }
    }

    fn commit(&mut self, caret: usize, cx: &mut Context<Self>) {
        self.marked = None;
        self.preedit_selection = None;
        self.committed.clone_from(&self.content);
        self.move_to(caret, false, cx);
    }
}

impl Focusable for SearchInput {
    fn focus_handle(&self, _: &App) -> FocusHandle {
        self.focus.clone()
    }
}

impl EntityInputHandler for SearchInput {
    fn text_for_range(
        &mut self,
        range: Range<usize>,
        actual: &mut Option<Range<usize>>,
        _: &mut Window,
        _: &mut Context<Self>,
    ) -> Option<String> {
        let range = self.utf8_range(range);
        *actual = Some(self.utf16(range.start)..self.utf16(range.end));
        Some(self.content[range].to_owned())
    }

    fn selected_text_range(
        &mut self,
        _: bool,
        _: &mut Window,
        _: &mut Context<Self>,
    ) -> Option<UTF16Selection> {
        let range = self.selection();
        Some(UTF16Selection {
            range: self.utf16(range.start)..self.utf16(range.end),
            reversed: self.cursor < self.anchor,
        })
    }

    fn marked_text_range(&self, _: &mut Window, _: &mut Context<Self>) -> Option<Range<usize>> {
        self.marked
            .as_ref()
            .map(|range| self.utf16(range.start)..self.utf16(range.end))
    }

    fn unmark_text(&mut self, _: &mut Window, cx: &mut Context<Self>) {
        self.marked = None;
        self.preedit_selection = None;
        self.committed.clone_from(&self.content);
        cx.notify();
    }

    fn replace_text_in_range(
        &mut self,
        range: Option<Range<usize>>,
        text: &str,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        if !self.focus.is_focused(window) {
            return;
        }
        if range.is_none() && text.is_empty() {
            self.cancel_preedit(cx);
            return;
        }
        if self.is_composing() && !ime::permits_marked_commit(self.marked_dead_key) {
            return;
        }
        let Some(range) = self.target(range) else {
            return;
        };
        let text = text.replace(['\r', '\n'], " ");
        let caret = range.start + text.len();
        self.content.replace_range(range, &text);
        self.commit(caret, cx);
    }

    fn replace_and_mark_text_in_range(
        &mut self,
        range: Option<Range<usize>>,
        text: &str,
        selected: Option<Range<usize>>,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        if !self.focus.is_focused(window) {
            return;
        }
        if text.is_empty() {
            // An empty GCS_COMPSTR ends preedit without committing a candidate.
            self.cancel_preedit(cx);
            return;
        }
        let Some(range) = self.target(range) else {
            return;
        };
        self.preedit_selection
            .get_or_insert((self.anchor, self.cursor));
        let start = range.start;
        self.content.replace_range(range, text);
        self.marked = Some(start..start + text.len());
        self.marked_dead_key = ime::delivery() == ime::Delivery::DeadKey;
        let selected = selected.map_or(text.len()..text.len(), |r| {
            utf8_offset(text, r.start)..utf8_offset(text, r.end)
        });
        self.anchor = start + selected.start;
        self.cursor = start + selected.end;
        cx.notify();
    }

    fn bounds_for_range(
        &mut self,
        range: Range<usize>,
        bounds: Bounds<Pixels>,
        _: &mut Window,
        _: &mut Context<Self>,
    ) -> Option<Bounds<Pixels>> {
        let range = self.utf8_range(range);
        let (line, laid_out) = self.layout.as_ref()?;
        let left =
            (laid_out.left() + line.x_for_index(range.start)).clamp(bounds.left(), bounds.right());
        let right =
            (laid_out.left() + line.x_for_index(range.end)).clamp(bounds.left(), bounds.right());
        Some(Bounds::new(
            point(left.min(right), bounds.top()),
            size((right - left).abs().max(px(1.)), bounds.size.height),
        ))
    }

    fn character_index_for_point(
        &mut self,
        point: Point<Pixels>,
        _: &mut Window,
        _: &mut Context<Self>,
    ) -> Option<usize> {
        let (line, bounds) = self.layout.as_ref()?;
        Some(
            self.utf16(
                line.closest_index_for_x(point.x - bounds.left())
                    .min(self.content.len()),
            ),
        )
    }
}

impl Render for SearchInput {
    fn render(&mut self, _: &mut Window, cx: &mut Context<Self>) -> impl IntoElement {
        let input = cx.entity();
        let input_id = self.id.clone();
        let debug_id = self.id.clone();
        let placeholder = self.placeholder.clone();
        let accessibility_value = if self.content.is_empty() {
            self.placeholder.to_string()
        } else {
            self.content.clone()
        };
        crate::accessibility::declare(
            input_id.to_string(),
            crate::accessibility::AccessibleRole::TextInput,
            self.aria_label.to_string(),
            accessibility_value,
        );
        div()
            .id(input_id)
            .debug_selector(move || debug_id.to_string())
            .key_context(KEY_CONTEXT)
            .track_focus(&self.focus)
            .cursor(CursorStyle::IBeam)
            .flex()
            .items_center()
            .w(px(self.width))
            .h(px(32.))
            .px_2()
            .rounded_md()
            .border_1()
            .border_color(rgb(BORDER))
            .bg(rgb(PANEL))
            .focus(|style| style.border_color(rgb(WARNING)))
            .text_sm()
            .overflow_hidden()
            .on_mouse_down(
                MouseButton::Left,
                cx.listener(|this, event: &gpui::MouseDownEvent, window, cx| {
                    this.focus.focus(window);
                    if this.marked.is_none() {
                        if let Some((line, bounds)) = &this.layout {
                            let index = line
                                .closest_index_for_x(event.position.x - bounds.left())
                                .min(this.content.len());
                            this.move_to(index, event.modifiers.shift, cx);
                        }
                    }
                }),
            )
            .on_action(Self::edit_action::<Left>(cx, |this, _, cx| {
                this.arrow(false, false, cx)
            }))
            .on_action(Self::edit_action::<Right>(cx, |this, _, cx| {
                this.arrow(true, false, cx)
            }))
            .on_action(Self::edit_action::<SelectLeft>(cx, |this, _, cx| {
                this.arrow(false, true, cx)
            }))
            .on_action(Self::edit_action::<SelectRight>(cx, |this, _, cx| {
                this.arrow(true, true, cx)
            }))
            .on_action(Self::edit_action::<Home>(cx, |this, _, cx| {
                this.move_to(0, false, cx)
            }))
            .on_action(Self::edit_action::<End>(cx, |this, _, cx| {
                this.move_to(this.content.len(), false, cx)
            }))
            .on_action(Self::edit_action::<SelectHome>(cx, |this, _, cx| {
                this.move_to(0, true, cx)
            }))
            .on_action(Self::edit_action::<SelectEnd>(cx, |this, _, cx| {
                this.move_to(this.content.len(), true, cx)
            }))
            .on_action(Self::edit_action::<SelectAll>(cx, |this, _, cx| {
                this.anchor = 0;
                this.move_to(this.content.len(), true, cx);
            }))
            .on_action(Self::edit_action::<Backspace>(cx, |this, _, cx| {
                this.erase(false, cx)
            }))
            .on_action(Self::edit_action::<Delete>(cx, |this, _, cx| {
                this.erase(true, cx)
            }))
            .on_action(Self::edit_action::<Copy>(cx, |this, _, cx| {
                if !this.selection().is_empty() {
                    cx.write_to_clipboard(ClipboardItem::new_string(
                        this.content[this.selection()].to_owned(),
                    ));
                }
            }))
            .on_action(Self::edit_action::<Cut>(cx, |this, _, cx| {
                if !this.selection().is_empty() {
                    cx.write_to_clipboard(ClipboardItem::new_string(
                        this.content[this.selection()].to_owned(),
                    ));
                    this.replace_committed_selection("", cx);
                }
            }))
            .on_action(Self::edit_action::<Paste>(cx, |this, _, cx| {
                if let Some(text) = cx.read_from_clipboard().and_then(|item| item.text()) {
                    this.replace_committed_selection(&text, cx);
                }
            }))
            .child(
                canvas(
                    |_, _, _| (),
                    move |bounds, (), window, cx| {
                        let state = input.read(cx);
                        let focus = state.focus.clone();
                        let focused = focus.is_focused(window);
                        let is_placeholder = state.content.is_empty();
                        let text: SharedString = if is_placeholder {
                            placeholder
                        } else {
                            state.content.clone().into()
                        };
                        let style = window.text_style();
                        let color = rgb(if is_placeholder { MUTED } else { TEXT }).into();
                        let run = TextRun {
                            len: text.len(),
                            font: style.font(),
                            color,
                            background_color: None,
                            underline: None,
                            strikethrough: None,
                        };
                        let runs = match state.marked.as_ref().filter(|range| !range.is_empty()) {
                            Some(r) => vec![
                                TextRun {
                                    len: r.start,
                                    ..run.clone()
                                },
                                TextRun {
                                    len: r.len(),
                                    underline: Some(UnderlineStyle {
                                        color: Some(color),
                                        thickness: px(1.),
                                        wavy: false,
                                    }),
                                    ..run.clone()
                                },
                                TextRun {
                                    len: text.len() - r.end,
                                    ..run
                                },
                            ],
                            None => vec![run],
                        };
                        let line = window.text_system().shape_line(
                            text,
                            style.font_size.to_pixels(window.rem_size()),
                            &runs,
                            None,
                        );
                        let cursor = line.x_for_index(state.cursor);
                        let selection = state.selection();
                        let scroll = (cursor - bounds.size.width + px(2.)).max(px(0.));
                        let layout =
                            Bounds::new(point(bounds.left() - scroll, bounds.top()), bounds.size);
                        if focused && !selection.is_empty() {
                            let a = line.x_for_index(selection.start);
                            let b = line.x_for_index(selection.end);
                            window.paint_quad(fill(
                                Bounds::new(
                                    point(layout.left() + a.min(b), bounds.top()),
                                    size((a - b).abs(), bounds.size.height),
                                ),
                                rgba(0x0a84ff66),
                            ));
                        }
                        let _ = line.paint(layout.origin, bounds.size.height, window, cx);
                        if focused && selection.is_empty() {
                            window.paint_quad(fill(
                                Bounds::new(
                                    point(layout.left() + cursor, bounds.top()),
                                    size(px(1.), bounds.size.height),
                                ),
                                rgb(ACCENT),
                            ));
                        }
                        window.handle_input(
                            &focus,
                            ElementInputHandler::new(bounds, input.clone()),
                            cx,
                        );
                        input.update(cx, |this, _| this.layout = Some((line, layout)));
                    },
                )
                .w_full()
                .h(px(20.)),
            )
    }
}
