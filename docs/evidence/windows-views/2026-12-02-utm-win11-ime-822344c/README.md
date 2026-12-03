---
slug: /evidence/windows-views/2026-12-02-utm-win11-ime-822344c
title: Windows desktop retest of the 822344c Release
status: active
type: evidence
updated: "2026-12-02"
owner: "@wyz541"
keywords:
  - Windows
  - Microsoft Pinyin
  - IME
  - 150% DPI
  - UI-WIN-005
description: Records the final non-diagnostic Release's desktop IME results and remaining Windows acceptance gaps.
---

# Windows desktop retest of the 822344c Release

**The scoped #266 desktop retest passed on the non-diagnostic Release:** six editor/search key trials and the search-to-Board-card handoff. Guest software pointer tests also verified Board reassignment and clearing the assignee through the TLS server. Table arrow movement still fails (#271); #196/#197 are not fully accepted.

## Provenance and environment

- [PR #267](https://github.com/wyz541/Kshift/pull/267), source and Windows CI checkout `822344ca9710e006b25946d7f20f2497b3aec00e`, [run 46888514196 / artifact 15609512361](https://github.com/wyz541/Kshift/actions/runs/46888514196/artifacts/15609512361). Windows x86-64 MSVC Release; embedded `RT_MANIFEST` with Microsoft Windows Common Controls. ZIP SHA-256 `ba03a61b3df5f58a15ab683dd26c5e5d2c98991a64d32040e12505694d80af69`, EXE SHA-256 `afae36909d63710f97c501eabc93e97bb77ad81d8479130db75d1a35519b1e95`. ZIP verified against Actions; EXE rehashed on host and in each guest launch. No diagnostic build or trace was used. [Artifact metadata](artifact-metadata.json).
- UTM/QEMU Windows 11 Pro ARM64 build 26300, console session 1, live TLS `kshift-server` and PostgreSQL 18.7, Alpha Project dated November 15, 2026. The UI showed Revision 5 and `Shared roadmap task` v1; no IME drafts were saved. Each primary PNG is a guest-native, unscaled 1920×1200 client capture. The paired JSON confirms the EXE hash, 150% monitor scale, 144 window DPI, 1280×800 DIPs, client bounds `(8,8)` within the 2560×1368 work area of a 2560×1440 display, foreground ownership and sampled points. Captures exclude the taskbar. The native IME popup was seen in the live UTM view, not in the client capture.
- Keyboard route: individual host macOS Computer Use `pressKey` calls to the captured frontmost UTM window; no guest SendKeys, direct text entry, clipboard, or mock IME callbacks. Main trials used fresh processes (see `*.meta.json`). This is software-driven VM input, not human hardware keyboard sign-off.

## Pointer follow-up

The initial [UTM host click](clean822-handoff-click-after.png) and [UTM host drag](clean822-board-after-drag.png) did not establish guest input delivery: the [Win32 sampling control](board-pointer-second.json) only observed the pointer at `(1280,720)`, button up. We did not classify those attempts as product failures. The follow-up used **guest Win32 `SendInput` software injection, not a human physical mouse or a human UX review**. It ran in console session 1, checked HWND ownership/foreground and the EXE SHA, and recorded accepted events, observed physical cursor coordinates and button state. There was no app WndProc hook; the product-visible drag preview, lane highlights, editor state, and server writes corroborate delivery. For the pointer captures, the per-case JSON applies to all same-case PNGs: exact 1920×1200 px, DPI 144, origin `(8,8)`, foreground and sample ownership verified at capture. [Server event projection](guest-server-events.jsonl) shows two `update_task` operations on the same task, with revisions 6 and 7. We did not confirm an exhaustive field diff or exercise concurrent-update conflict retry in these pointer trials.

## Result matrix

| Trial | Observed | Result |
| --- | --- | --- |
| Editor Space, PID 2044 | Composed `ceshi`; candidate 1 `测试` was visible. Space [committed `测试` once in the title](clean822-editor-space-after.png). | PASS |
| Editor top-row `1`, PID 4776 | Started with an unchanged title in a new process; `1` [committed `测试` once](clean822-editor-digit-after.png), not a literal `1`. | PASS |
| Editor Escape and resume, PID 1676 | Entered an unsaved `2` marker and started composition; Escape and immediate `3` left [the editor focused and open, with both markers retained and no preedit](clean822-editor-escape-after.png). | PASS |
| Search Space, PID 1548 | From empty focused search, Space [committed `测试` and activated filtering](clean822-search-space-after.png). No seeded rows matched. | PASS |
| Search top-row `1`, PID 4364 | From a separate empty search, `1` [committed `测试` and activated filtering](clean822-search-digit-after.png). | PASS |
| Search Escape and resume, PID 2828 | Entered `2`, composed, then Escape and immediately `3`. [Search retained the prior query and accepted the next key without refocus](clean822-search-escape-after.png); no preedit remained. | PASS |
| Search → Board card, PID 6520 | With Microsoft Pinyin candidates visible in the live UTM view, guest `SendInput` sent the [verified click](guest-handoff.json) at physical screen `(148,391)` to foreground HWND `0x2F03A4`. [Before](guest-handoff-before.png) search has active preedit; [after](guest-handoff-after.png) its preedit is gone, the expected card opened, and the title/description still show their original values, with no appended search composition text. Revision stayed 5. | PASS (guest software pointer input) |
| Board reassignment, PID 6852 | [Before](guest-reassign-before.png), both Admin and Noah have the shared task. [Pointer trace](guest-reassign.json): `(148,391)` down, eight moves held, `(518,300)` up. The [drag preview and Noah lane highlight](guest-reassign-over-target.png) are visible before release; [after](guest-reassign-after.png), only Noah has the shared card. Server readback Revision 5 → 6. | PASS (guest software pointer input) |
| Board clearing, PID 1296 | Relaunched at Revision 6; [before](guest-unassigned-before.png) the task is under Noah. [Pointer trace](guest-unassigned.json): `(518,391)` down, eight moves held, `(878,300)` up. The [unassigned lane highlights](guest-unassigned-over-target.png); [after](guest-unassigned-after.png), the card is only under Unassigned. Server readback Revision 6 → 7. | PASS (guest software pointer input) |
| Table arrows, PID 6840 | A pointer attempt did not select a row; Tab traversal reached [gold focus on the first task row](clean822-table-row-focused.png). A single Down left the [foreground capture byte-identical](clean822-table-after-down.png); another Down, Up, and Enter [opened that same first task](clean822-table-return-after-arrows.png). UTM AX exposes the VM container, not its GPUI rows; the focus ring and opened title are the evidence. | Arrow movement FAIL; keyboard activation PASS |
| Full 150% layout / manual UX | This batch shows unobstructed Board, Table, and editor clients. Schedule, Calendar, readable conflict recapture and human parity/sign-off remain open. | PARTIAL |

See [checksums](SHA256SUMS), the [earlier 524f62f mixed-run evidence](../2026-12-02-utm-win11-ime-524f62f/README.md), and its [isolated retest](../2026-12-02-utm-win11-ime-524f62f/isolated-retest/README.md). They are distinct runs. Passing the scoped #266 keyboard/handoff checks and the two Board drop paths does not unblock feature acceptance: #271, remaining visual captures, conflict retry and human UX are separate gates.
