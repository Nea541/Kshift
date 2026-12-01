---
slug: /evidence/windows-views
title: Windows planner view evidence
type: report
status: review
updated: "2026-12-01"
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
| `Windows client` CI | Runs the Rust tests on Windows; builds gpui, renders each view with the fixture and records its log, and runs the existing save/conflict scenarios. See the PR checks for the run result. |
| Before/After desktop screenshots, 1280×800 at 150% (`UI-WIN-005`) | **Not run.** The development host is macOS. [Issue #196](https://github.com/wyz541/Kshift/issues/196) tracks the interactive Windows desktop evidence; the runner smoke is not a substitute. |

## Desktop follow-up

1. Start the client with `--snapshot ../kshift-windows/fixtures/snapshot.json --today 2026-11-25`. Record the OS, effective window/screen size, scaling, and commit. Switch through the schedule, board, calendar and table; verify the toolbar, calendar day grid, and horizontal/vertical scrolling are usable.
2. Search for `ship`, then switch views and apply the `launch` tag; verify the filter stays applied and clearing it restores all matching tasks. On the table, check that recently updated, priority and title change row order. On the calendar, select November 26 and confirm that the board shows the same selected date.
3. Open a task card, a calendar task, and a table row; confirm that each opens the same editor. The fixture is read-only. Perform write/conflict checks with a test server, not by editing the fixture.
