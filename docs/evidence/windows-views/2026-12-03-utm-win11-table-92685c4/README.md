---
slug: /evidence/windows-views/2026-12-03-utm-win11-table-92685c4
title: Integrated Windows Table and IME desktop retest
status: active
type: evidence
updated: "2026-12-03"
owner: "@wyz541"
keywords:
  - Windows
  - Table keyboard navigation
  - 150% DPI
description: Records the integrated Table and IME VM retest on the exact 92685c4 Windows Release.
---

# Integrated Windows Table and IME desktop retest

**Table navigation and the targeted IME smoke checks passed.** These results do not replace human UX sign-off or resolve the [separately reproduced conflict retry overwrite](https://github.com/wyz541/Kshift/issues/273).

- [PR #272](https://github.com/wyz541/Kshift/pull/272) source and CI checkout `92685c4000ba823adaaced647e7ad354d6ce7c0d`, includes the merged #267 changes. [Successful Windows run 46913157214 / artifact 15625586347](https://github.com/wyz541/Kshift/actions/runs/46913157214/artifacts/15625586347). Windows x86-64 MSVC Release. Verified Actions ZIP SHA-256 `659227d9b73440c93ec59920a9a456648f5889eaf0c3ba5af8327678a08d1147` and host/guest EXE SHA-256 `6295d4c8fc877a195b71d096001674583a464322659176815819d6620d33fb70`. The EXE contains `RT_MANIFEST`.
- UTM Windows 11 Pro ARM64 build 26300, console session 1, 2560×1440 display, 150% / 144 DPI. The per-frame records show an unobstructed foreground 1920×1200 px / 1280×800-DIP client at `(8,8)` in a 2560×1368 work area. For the handoff, the same geometry and EXE verification are in the per-scenario pointer JSON. Keyboard input was macOS Computer Use sending discrete keys to the foreground UTM console. Pointer follow-up used Windows guest `SendInput` software injection, **not** a physical mouse or human acceptance.

## Table navigation (#271)

The three-row live TLS Alpha Project was Revision 9. Its first task was titled `Shared roadmap task2`, after the earlier isolated conflict test. No Table test mutation was made.

1. Tab reached the [focused first row](clean926-table-row-one.png), with a gold focus ring.
2. One Down moved the ring to [row 2, `Alpha review task`](clean926-table-down.png).
3. Up returned it to the [first row](clean926-table-up.png).
4. Down then Enter opened the [second task's editor](clean926-table-down-enter.png), not the original first row.

For viewport coverage, a [read-only 40-row fixture](long-fixture.json) cloned the first row of `planner-parity-snapshot.json` with deterministic unique IDs and numbered titles. Starting at [row 01](clean926-long-first.png), 13 Down presses scrolled the viewport and left [row 14 focused and fully visible](clean926-long-down14.png). Twelve Tab presses then scrolled to [visible focused row 26](clean926-long-tab26.png). Twenty-four Shift+Tab presses scrolled back to [visible focused row 02](clean926-long-back02.png). The focus ring is verified at these checkpoints, not asserted for every intermediate animation frame.

## Integrated IME smoke

- A fresh editor kept its unsaved `2` marker and accepted the next `3` after Escape canceled Pinyin without closing the editor: [raw PNG](clean926-editor-cancel-resume.png).
- A separate search process used Space to commit `测试` and activate filtering: [raw PNG](clean926-search-commit.png).
- In a third process at Revision 9, active Pinyin search composition was visible in UTM. A verified guest click at physical `(860,391)` opened the intended unassigned card. The [before](guest-handoff-before.png), [after](guest-handoff-after.png) and [pointer trace](guest-handoff.json) show the editor retained its existing title and description without search preedit being written into them. This test did not save the draft. The native IME popup was observed live, not captured by the client-grab method.

This integrated smoke does not re-run all six IME cases; [83587f0's exact six-case matrix](../2026-12-02-utm-win11-ime-83587f0/README.md) is separate.

## Integrated 150% primary views

[Schedule](clean926-view-schedule.png), [Calendar](clean926-view-calendar.png), [Board](clean926-view-board.png), [Table](clean926-view-table.png), and [Editor](clean926-view-editor.png) are same-build, Revision 9, unobstructed captures. No conflict retry was run on this build. [SHA-256 manifest](SHA256SUMS).
