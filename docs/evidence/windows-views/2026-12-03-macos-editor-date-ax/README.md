---
slug: /evidence/windows-views/2026-12-03-macos-editor-date-ax
title: macOS task editor full-window capture and VoiceOver date check
type: evidence
status: active
updated: "2026-12-03"
owner: "@wyz541"
keywords:
  - macOS
  - task editor
  - accessibility
  - VoiceOver
  - natural date
description: Records Issue 278's full native editor capture, PostgreSQL date readback, and the separate VoiceOver wrong-day reproduction.
---

# macOS task editor full-window capture and VoiceOver date check

**Two separate findings on the original macOS build: the editor was not clipped onscreen, but VoiceOver reported the wrong calendar day.** The complete native capture shows the title, both date controls, all Markdown source and the Cancel/Save buttons. VoiceOver's own caption says **November 14, 2026** for a due date the DatePicker, Table and database identify as **November 15, 2026**. This is a macOS accessibility defect ([#280](https://github.com/wyz541/Kshift/issues/280)), not evidence of incorrect Windows data or a changed PostgreSQL date.

## Fixture and provenance

- #278 follows up the [historical #196 comparison](https://github.com/wyz541/Kshift/blob/b7d3dfbc9aac7e8cab1cc476163f738e4001712f/docs/evidence/windows-views/2026-12-03-utm-win11-macos-parity-ec9a47e/README.md#five-surface-comparison-ui-win-001004) for #194; it does not sign off #196 or #197.
- Reused the **original running** macOS Debug instance, not a rebuild or a newly copied fixture. Its retained Table snapshot still showed **Alpha Project R25**, selected day `2026-11-15`, `Alpha review task` v1, ID `5cc3823f-f6d9-4154-aa08-412f254d3ed3`, assigned to Noah Li, with `Blocked work owned by the second member.` as the complete Markdown. The [historical R25 PostgreSQL readback](https://github.com/wyz541/Kshift/blob/b7d3dfbc9aac7e8cab1cc476163f738e4001712f/docs/evidence/windows-views/2026-12-03-utm-win11-macos-parity-ec9a47e/drag-db-before.json) corroborates the ID, version, Markdown and dates.
- The same TLS/PG fixture had since advanced to **R30/v3**. No rollback or refresh was attempted. [Before](db-pre.json) and [after](db-post.json) `BEGIN READ ONLY` queries on the same task/project IDs give identical field values apart from capture time: planned and due are `2026-11-15`, start is `null`; all three columns are PostgreSQL `date`. Assignee and Markdown differ between v1 and v3; no claim is made that these snapshots are identical. [Exact query](readback.sql).
- Build source `697ecbf56eff55e775075470e8cfc752987a59bb`; executable and Debug dylib hashes match the historical originals. macOS 27.0.1 arm64, dark appearance, locale `en_CN` (`en-CN`, `zh-Hans-CN`), Gregorian calendar, display `1778×1000 pt` at `2×`. Host zone `Asia/Shanghai`, project zone `Pacific/Kiritimati`, app user override `UTC`; PostgreSQL session `Etc/UTC`. [Full runtime and hashes](runtime.txt).

## Original captures — no cropping, scaling or compositing

| Frame | Native call and pixel size | Matching native AX |
| --- | --- | --- |
| [Table R25](table-r25.png) | `screencapture -x -o -l5988`, 2360×1600 | [Table](table-r25.ax.json): the selected task's row says `2026-11-15`, `v1`; sidebar says `25`. |
| [Main window and editor, preview](editor-preview-window.png) | `screencapture -x -o -l5988`, 2932×1600 including the attached popover | [Preview](editor-r25.ax.json) |
| [Editor popover, entire Markdown source](editor-source-popover.png) | `screencapture -x -o -a -l6046`, 1172×1212, popover alone (`-a` excludes attachments) | [Source](editor-source-r25.ax.json): `markdown-editor` contains the full description. |
| [Main window and editor, due field focused](voiceover-editor-window.png) | `screencapture -x -o -l5988`, 2932×1600 including the attached popover | [Focused source](voiceover-editor-r25.ax.json): foreground PID 16452, `AXFocused=true` on `task-due-date`. |
| [VoiceOver's own caption](voiceover-due-date.png) | `screencapture -x -o -a -l5546`, 1200×220; native VoiceOver panel only | Same focused source checkpoint, not screen OCR or a string produced by an AX collector. |

On capture, the main window was `(299,78,1180,800)` and the editor popover was `(13,126,586,606)` in top-left screen points. The popover fits within the display, but extends **286 pt left of the main window**. The union is 1466×800 pt (2932×1600 px). Restricting capture to the main window's bounds omits the editor's left side, consistent with the [historical 2360×1600 frame](https://github.com/wyz541/Kshift/blob/b7d3dfbc9aac7e8cab1cc476163f738e4001712f/docs/evidence/windows-views/2026-12-03-utm-win11-macos-parity-ec9a47e/mac-editor.png). The full capture shows no editor clipping in this configuration; this does not establish why the historical tool chose that rectangle or guarantee all window sizes.

## Date comparison

| Surface | Observed value |
| --- | --- |
| PostgreSQL historical R25/v1 and live R30/v3 | `planned_on=2026-11-15`, `due_on=2026-11-15`, `starts_on=null`. These are date-only columns. |
| R25 macOS Table, visible and native AX | `2026-11-15`. Table displays the task's `dueDate` string. |
| R25 macOS editor, visible | Both `开始日期` and `截止日期` show `2026/11/15`. No distinct `PlannedOn` control exists on this macOS task editor; PlannedOn is verified in PostgreSQL rather than relabeling the visible due control. The editor projects an absent start to due for display; the readback still has `starts_on=null`. |
| R25 macOS raw native AX | `task-due-date` is `AXDateTimeArea`. `AXValue` is a typed `CFDate` (`1794650400` Unix seconds), not a localized day string. That instant is `2026-11-14T10:00:00Z` = `2026-11-14 18:00` in Shanghai = **`2026-11-15 00:00` in Kiritimati**. Raw AX therefore carries the project-midnight instant, not an incorrect stored date. `task-start-date` and the planner's date selector expose the same instant in this same-day fixture; VoiceOver confirmation here is for due date only. |
| R25 macOS native VoiceOver | “November 14 2026 截止日期, date area, is in the VoiceOver cursor.” The app was foreground, the native AX due field was focused, and the paired original still visibly reads `2026/11/15`. Both current-keyboard-focus and current-VoiceOver-focus commands reported November 14 during the run. |

The data-to-UI path is consistent with [`RustClient`](https://github.com/wyz541/Kshift/blob/697ecbf56eff55e775075470e8cfc752987a59bb/Sources/KshiftCore/RustClient.swift#L700) mapping `dueOn ?? plannedOn`, and [`AppModel.editDraft`](https://github.com/wyz541/Kshift/blob/697ecbf56eff55e775075470e8cfc752987a59bb/Sources/KshiftUI/AppModel.swift#L1022) interpreting the string via the project calendar. [`TaskEditorView.datePicker`](https://github.com/wyz541/Kshift/blob/697ecbf56eff55e775075470e8cfc752987a59bb/Sources/KshiftUI/TaskEditorView.swift#L364) sets the DatePicker timezone to the project zone. The wrong VoiceOver day is consistent with formatting that same instant outside the project zone. Host and app user zones both give November 14, so this run does **not** establish which zone VoiceOver used or where to patch the framework boundary. This is more than a flattened AX formatting artifact: the actual assistive UI announces the previous day.

### VoiceOver method and limits

1. Open the existing row through its native `AXPress`, then select Markdown source. Native AX snapshots walk `AXWindows` and `AXChildren` and read `AXValue` directly through `AXUIElementCopyAttributeValue`. `CFDate` is exported as type, UTC string and Unix seconds. The JSON retains target window attributes and the VoiceOver window boundary, omitting unrelated windows and unrelated foreground PID.
2. With the app frontmost, set the due element's native `AXFocused` to true. Send VoiceOver cursor sync (`Control+Option+Shift+F4`) and describe-current-item (`Control+Option+F3`) through System Events. Identify the VoiceOver-owned `600×110 pt` caption panel via `CGWindowListCopyWindowInfo`, capture it by window ID and capture the app with the due control still focused. No DatePicker increment, edit or Save was performed. Restored previous foreground and the original Table filter panel after capture.
3. This is an automated local native assistive-technology check, not an audio recording or independent human UX sign-off. No other OS/locale/appearance, accessibility navigation sequence, save path, or Windows UIA was tested. No product code, Spec, server data, or contract changed.

[SHA-256 manifest](SHA256SUMS) · Run `shasum -a 256 -c SHA256SUMS` from this directory.
