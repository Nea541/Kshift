---
slug: /evidence/windows-views/issue-271-table-keyboard
title: Windows Table keyboard navigation regression evidence
type: report
status: review
updated: "2026-12-03"
owner: "@wyz541"
keywords:
  - Windows
  - Table
  - keyboard focus
  - gpui
description: Records the automated regression and the pending interactive Windows retest for Issue 271.
---

# Windows Table keyboard navigation regression evidence

[Bug #271](https://github.com/wyz541/Kshift/issues/271) · [Desktop acceptance #196](https://github.com/wyz541/Kshift/issues/196) · Parent #194

## Before — interactive Windows

The baseline used Release `822344ca9710e006b25946d7f20f2497b3aec00e`, Windows 11 build 26300 in UTM, a 1280×800 DIP client area at 150% (144 DPI), and the Alpha Project fixture. The [baseline procedure and Win32 measurements](https://github.com/wyz541/Kshift/blob/c5835894ee8ea9edae3a4df97e5d0fcde60e99d3/docs/evidence/windows-views/2026-12-02-utm-win11-ime-822344c/README.md) are kept with the original evidence.

- [Focused first row](https://github.com/wyz541/Kshift/blob/c5835894ee8ea9edae3a4df97e5d0fcde60e99d3/docs/evidence/windows-views/2026-12-02-utm-win11-ime-822344c/clean822-table-row-focused.png) and [after one Down](https://github.com/wyz541/Kshift/blob/c5835894ee8ea9edae3a4df97e5d0fcde60e99d3/docs/evidence/windows-views/2026-12-02-utm-win11-ime-822344c/clean822-table-after-down.png): checked with `cmp` and SHA-256; both files are `1bf1942b459900aedad809277c0b869a5617d6e5d7a1f710ed120c68b6e056e8`.
- [Editor after Down, Down, Up, Enter](https://github.com/wyz541/Kshift/blob/c5835894ee8ea9edae3a4df97e5d0fcde60e99d3/docs/evidence/windows-views/2026-12-02-utm-win11-ime-822344c/clean822-table-return-after-arrows.png) still shows the first task.

## After — automated GPUI test window

Executed on macOS arm64 with Rust `1.99.1`. GPUI dispatches test-window key and mouse events; this is not evidence of Windows physical input, Windows IME candidate selection, or pixel appearance.

| Command | Result |
| --- | --- |
| `cargo test --offline --manifest-path crates/kshift-windows-gpui/Cargo.toml --bin kshift-windows-gpui` | PASS: 27 passed, 0 failed on the integrated #267 base (nine Table regressions below). |
| `cargo test --locked -p kshift-windows -p kshift-ffi` | PASS: Windows planner/library 25 passed; FFI 15 passed; neither suite had failures. |

```text
test interaction_tests::table_arrows_move_focus_without_wrapping_and_enter_opens_the_same_row_as_click ... ok
test interaction_tests::table_focus_follows_task_identity_and_arrows_use_the_current_projection ... ok
test interaction_tests::table_arrows_scroll_the_focused_row_into_the_viewport ... ok
test interaction_tests::table_navigation_does_not_capture_search_ime_or_editor_keys ... ok
test interaction_tests::table_tab_and_shift_tab_reveal_offscreen_rows ... ok
test interaction_tests::table_snapshot_reorder_reveals_the_same_focused_task ... ok
test interaction_tests::table_keyboard_reveal_preserves_manual_scroll_when_focus_has_not_moved ... ok
test interaction_tests::table_up_at_first_row_reveals_it_after_wheel_scroll ... ok
test interaction_tests::table_down_at_last_row_reveals_it_after_wheel_scroll ... ok
```

The tests verify actual focus handles, exact opened task IDs, and viewport geometry. They exercise Enter as platform key-down and key-up (the latter triggers GPUI's row click handler), and use the search input's platform callbacks for preedit and commit. The test labels a simulated native commit as `ime::Delivery::Result`, preserving #267's requirement that ordinary input cannot commit an active preedit. They do not infer input routing from screenshots alone. The review follow-up reproduced two failures at `6714161`: Tab could focus the offscreen last row, and installing a snapshot could move the still-focused task from first to last without scrolling. Both new tests failed on the painted row bounds before the fix and pass with post-layout reveal. An additional regression checks that wheel scrolling does not snap back and keyboard reveal does not change the horizontal offset.

## After — native Windows evidence

[#196 recorded the full Table and targeted IME retest on Release `92685c4`](https://github.com/wyz541/Kshift/blob/80baa6ffe1ea3963c7c07eb2ca8298911a1db1d6/docs/evidence/windows-views/2026-12-03-utm-win11-table-92685c4/README.md): unobstructed 1280×800 DIPs / 150% (144 DPI), arrow focus transfer and Enter opening the second row, plus offscreen navigation in the 40-row fixture. That evidence applies to the original interaction paths, not the subsequent boundary fix.

The follow-up review found that at `92685c4`, wheel scrolling could hide a still-focused boundary row. Pressing Up on the first row or Down on the last row did not bring it back. Both added GPUI tests failed before and passed after the fix on painted row bounds. They verify that the wheel alone and modified arrows do not cause a snap-back, the plain boundary arrow restores visibility without changing the focused task, and Enter opens that task.

The only outstanding Windows rerun for this patch is the boundary behavior on a Release containing the follow-up. At 150% / 144 DPI, focus the first row and wheel down until it is not shown. Press unmodified Up once; the fixture should show the same first row focused again. Repeat at the last row with wheel up and unmodified Down. Record the test build and EXE SHA, and capture the hidden and restored rows for both directions. A native IME rerun or full desktop matrix is not requested for this focused change.
