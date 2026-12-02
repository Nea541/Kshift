//! Adapt GPUI's UTF-16 text-input protocol to the task editor's UTF-8 draft.
//! The platform owns composition. Preedit is never part of a savable draft.

use std::ops::Range;

use gpui::{Bounds, Context, EntityInputHandler, Pixels, UTF16Selection, Window};

use super::{ime, EditorState, PlannerView};

pub(super) struct EditorPreedit {
    text: String,
    marked: Range<usize>,
    selection: Range<usize>,
    dead_key: bool,
}

pub(super) fn utf8_offset(text: &str, offset: usize) -> usize {
    let mut remaining = offset;
    for (i, ch) in text.char_indices() {
        if remaining < ch.len_utf16() {
            return i;
        }
        remaining -= ch.len_utf16();
    }
    text.len()
}

fn utf8_range(text: &str, range: Range<usize>) -> Range<usize> {
    utf8_offset(text, range.start)..utf8_offset(text, range.end.max(range.start))
}

/// Explicit mutations must name valid UTF-16 scalar boundaries, not silently
/// round a malformed request to a different slice.
pub(super) fn checked_utf8_range(text: &str, range: Range<usize>) -> Option<Range<usize>> {
    let bytes = utf8_range(text, range.clone());
    (utf16_range(text, bytes.clone()) == range).then_some(bytes)
}

fn utf16_range(text: &str, range: Range<usize>) -> Range<usize> {
    text[..range.start].encode_utf16().count()..text[..range.end].encode_utf16().count()
}

impl EditorState {
    pub(super) fn input_text(&self) -> &str {
        self.preedit.as_ref().map_or(self.text_value(), |p| &p.text)
    }

    pub(super) fn input_selection(&self) -> Range<usize> {
        self.preedit
            .as_ref()
            .map_or(self.cursor..self.cursor, |p| p.selection.clone())
    }

    fn input_target(&self, range: Option<Range<usize>>) -> Option<Range<usize>> {
        match (range, &self.preedit) {
            (Some(range), Some(preedit)) => {
                // Don't accidentally copy the remaining provisional text into
                // the real draft. Updating a composition must replace it whole.
                let range = checked_utf8_range(self.input_text(), range)?;
                (range == preedit.marked).then_some(range)
            }
            (Some(range), None) => checked_utf8_range(self.input_text(), range),
            (None, Some(preedit)) => Some(preedit.marked.clone()),
            (None, None) => Some(self.input_selection()),
        }
    }

    fn cancel_preedit(&mut self, cx: &mut Context<PlannerView>) {
        if self.preedit.take().is_some() {
            cx.notify();
        }
    }
}

impl EntityInputHandler for PlannerView {
    fn text_for_range(
        &mut self,
        range: Range<usize>,
        actual: &mut Option<Range<usize>>,
        _: &mut Window,
        _: &mut Context<Self>,
    ) -> Option<String> {
        let text = self.editor.as_ref()?.input_text();
        let range = utf8_range(text, range);
        *actual = Some(utf16_range(text, range.clone()));
        Some(text[range].to_owned())
    }

    fn selected_text_range(
        &mut self,
        ignore_disabled_input: bool,
        _: &mut Window,
        _: &mut Context<Self>,
    ) -> Option<UTF16Selection> {
        let editor = self.editor.as_ref()?;
        (ignore_disabled_input || editor.fields_enabled()).then(|| UTF16Selection {
            range: utf16_range(editor.input_text(), editor.input_selection()),
            reversed: false,
        })
    }

    fn marked_text_range(&self, _: &mut Window, _: &mut Context<Self>) -> Option<Range<usize>> {
        let preedit = self.editor.as_ref()?.preedit.as_ref()?;
        Some(utf16_range(&preedit.text, preedit.marked.clone()))
    }

    fn unmark_text(&mut self, _: &mut Window, cx: &mut Context<Self>) {
        if let Some(editor) = self.editor.as_mut().filter(|e| e.fields_enabled()) {
            if let Some(preedit) = editor.preedit.take() {
                *editor.text_value_mut() = preedit.text;
                editor.cursor = preedit.selection.end;
                cx.notify();
            }
        }
    }

    fn replace_text_in_range(
        &mut self,
        range: Option<Range<usize>>,
        text: &str,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        if !self.focus_handle.is_focused(window) {
            return;
        }
        let Some(editor) = self.editor.as_mut().filter(|e| e.fields_enabled()) else {
            return;
        };
        // GPUI translates WM_IME_COMPOSITION with lParam == 0 to this call.
        // A cancel must restore the original draft, not delete from it.
        if range.is_none() && text.is_empty() {
            editor.cancel_preedit(cx);
            return;
        }
        if editor
            .preedit
            .as_ref()
            .is_some_and(|p| !ime::permits_marked_commit(p.dead_key))
        {
            return;
        }
        let Some(target) = editor.input_target(range) else {
            return;
        };
        let cursor = target.start + text.len();
        if let Some(mut preedit) = editor.preedit.take() {
            preedit.text.replace_range(target, text);
            *editor.text_value_mut() = preedit.text;
        } else {
            editor.text_value_mut().replace_range(target, text);
        }
        editor.cursor = cursor;
        cx.notify();
    }

    fn replace_and_mark_text_in_range(
        &mut self,
        range: Option<Range<usize>>,
        text: &str,
        selected: Option<Range<usize>>,
        window: &mut Window,
        cx: &mut Context<Self>,
    ) {
        if !self.focus_handle.is_focused(window) {
            return;
        }
        let Some(editor) = self.editor.as_mut().filter(|e| e.fields_enabled()) else {
            return;
        };
        // GPUI also reports an empty Windows GCS_COMPSTR as an empty mark.
        if text.is_empty() {
            editor.cancel_preedit(cx);
            return;
        }
        let Some(target) = editor.input_target(range) else {
            return;
        };
        let start = target.start;
        let selection = selected.map_or(text.len()..text.len(), |r| utf8_range(text, r));
        let mut visible = editor
            .preedit
            .take()
            .map_or_else(|| editor.text_value().to_owned(), |p| p.text);
        visible.replace_range(target, text);
        editor.preedit = Some(EditorPreedit {
            text: visible,
            marked: start..start + text.len(),
            selection: start + selection.start..start + selection.end,
            dead_key: ime::delivery() == ime::Delivery::DeadKey,
        });
        cx.notify();
    }

    fn bounds_for_range(
        &mut self,
        _: Range<usize>,
        bounds: Bounds<Pixels>,
        _: &mut Window,
        _: &mut Context<Self>,
    ) -> Option<Bounds<Pixels>> {
        // The active field registers the rendered caret's bounds for the
        // native candidate UI, even when its text wraps across lines.
        Some(bounds)
    }

    fn character_index_for_point(
        &mut self,
        _: gpui::Point<Pixels>,
        _: &mut Window,
        _: &mut Context<Self>,
    ) -> Option<usize> {
        None
    }
}
