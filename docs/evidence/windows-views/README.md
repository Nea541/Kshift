---
slug: /evidence/windows-views
title: Windows planner view evidence
type: report
status: review
updated: "2026-12-03"
owner: "@wyz541"
keywords:
  - Windows
  - planner views
  - gpui
  - parity
  - FFI
description: Records the automated checks and remaining Windows desktop evidence for Issue #195.
---

# Windows planner view evidence

[Issue #195](https://github.com/wyz541/Kshift/issues/195) · Windows Preview

| Check | What it verifies |
| --- | --- |
| `cargo test --locked -p kshift-windows -p kshift-ffi` | Assignee overlap including unassigned, OR within and AND across filter dimensions, natural dates with `due_on`/`planned_on` fallback, month boundaries and project timezone, fixed board and calendar detail ordering, table sorts, and the existing FFI write boundary. |
| `swift test --filter PlannerQueryTests` and `cargo test --locked -p kshift-windows` | Both execute the [same query fixture](../../../crates/kshift-windows/fixtures/planner-parity.json) and decode the [same FFI snapshot](../../../crates/kshift-windows/fixtures/planner-parity-snapshot.json): numeric title order, equivalently encoded tags, invalid RFC 3339 input, lowercase separators, offsets, and exact fractional ordering. The Swift test asserts that dragging a Nov 23–25 task on Nov 25 encodes an assignee-only patch, including clearing assignees. |
| `cargo test --bin kshift-windows-gpui` from the gpui workspace | Clicks real task controls, reopens two projects, drives IME commit and empty-preedit cancellation (`ship` → `shipfa` → `ship`, then Shift+Left and Backspace), advances a fake clock across midnight, and drags the same Nov 23–25 task on Nov 25. Asserts the command fields, conflict draft, result snapshot, and that all three natural date fields remain unchanged. |
| `Windows client` CI | Runs the Rust and gpui tests on Windows; builds gpui, renders each view with the fixture, and runs the save/conflict scenarios through FFI and a TLS fixture server. See [Draft PR #204](https://github.com/wyz541/Kshift/pull/204) for results at the current commit. |
| Microsoft Pinyin candidate UI and physical keys | Candidate window captured on the current Windows artifact; selection/commit and Escape cancellation remain failing/not accepted. See [2026-12-02 UTM Windows 11 evidence](2026-12-02-utm-win11-150/README.md). |
| 1280×800 layout and 150% desktop screenshots (`UI-WIN-005`) | The 100% baseline is in [2026-12-01 GitHub Windows VM evidence](2026-12-01-github-windows-vm/README.md). Current-artifact 150% evidence is in [2026-12-02 UTM Windows 11 evidence](2026-12-02-utm-win11-150/README.md): five views at 144 DPI / 1280×800 DIPs, plus Pinyin candidate, keyboard/search persistence and conflict screenshots. Final Pinyin commit/cancel, board drag, table keyboard navigation and manual UX remain incomplete. |

## macOS date follow-up

[#278: native editor and VoiceOver](2026-12-03-macos-editor-date-ax/README.md) closes the capture gap on the retained Alpha Project R25 snapshot. The original full-window PNG shows no editor clipping; a native VoiceOver caption separately confirms the due date is announced one day early despite the correct visible and stored date. This is evidence, not Windows sign-off or a product fix.

## Desktop follow-up

1. Start the client with `--snapshot ../kshift-windows/fixtures/snapshot.json --today 2026-11-25`. Record the OS, effective window/screen size, scaling, and commit. Switch through the schedule, board, calendar and table; verify the toolbar, calendar day grid, and horizontal/vertical scrolling are usable.
2. Search for `ship`, then switch views and apply the `launch` tag; verify the filter stays applied and clearing it restores all matching tasks. On the table, check that recently updated, priority and title change row order. On the calendar, select November 26 and confirm that the board shows the same selected date.
3. Open a task card, a calendar task, and a table row; confirm that each opens the same editor. The fixture is read-only. Perform write/conflict checks with a test server, not by editing the fixture.
4. Enable Microsoft Pinyin. In the search field, compose `fabu` against a project with a task containing `发布`; select a candidate using the keyboard and commit it. Verify that preedit alone does not filter, `发布` filters after commit, Shift+Left selects the last character, and the search survives switching between board, calendar and table. Also cancel an active preedit and verify that the text and selection are available for immediate editing. Record candidate selection, commit, and cancellation in the desktop evidence.
5. With a test server, drag a multi-assignee card to another member, then to unassigned. Check that only assignees change. Repeat with a concurrent server update; verify refresh preserves the intended assignment and retry saves it without overwriting unrelated edits.
