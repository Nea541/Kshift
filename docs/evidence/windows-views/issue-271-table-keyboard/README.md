---
slug: /evidence/windows-views/issue-271-table-keyboard
title: Windows Table keyboard navigation regression evidence
type: report
status: review
updated: "2026-12-02"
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
| `cargo test --offline --manifest-path crates/kshift-windows-gpui/Cargo.toml --bin kshift-windows-gpui` | PASS: 11 passed, 0 failed (four new regressions below). |
| `cargo test --locked -p kshift-windows -p kshift-ffi` | PASS: Windows planner/library 25 passed; FFI 15 passed; neither suite had failures. |

```text
test interaction_tests::table_arrows_move_focus_without_wrapping_and_enter_opens_the_same_row_as_click ... ok
test interaction_tests::table_focus_follows_task_identity_and_arrows_use_the_current_projection ... ok
test interaction_tests::table_arrows_scroll_the_focused_row_into_the_viewport ... ok
test interaction_tests::table_navigation_does_not_capture_search_ime_or_editor_keys ... ok
```

The tests verify actual focus handles, exact opened task IDs, and viewport geometry. They exercise Enter as platform key-down and key-up (the latter triggers GPUI's row click handler), and use the search input's platform callbacks for preedit and commit. They do not infer input routing from screenshots alone.

## After — native Windows not run in this worktree

#196 owns the interactive After and `UI-WIN-005`. Use a Windows build from this fix or a descendant, record the checkout and EXE SHA-256, and repeat the baseline at 1280×800 DIPs / 150%, also recording the required 1280×800 layout baseline. Capture Tab to `Shared roadmap task`, one Down to `Alpha review task`, Up back to the first row, then Down and Enter opening `Alpha review task`. Check first/last boundaries and verify that an offscreen target scrolls into view. Compare actual focus and the opened editor against the pinned Before. Do not count CI test windows, macOS renderings, or simulated IME callbacks as this acceptance.
