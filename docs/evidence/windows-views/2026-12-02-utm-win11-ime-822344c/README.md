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

**Editor and search keyboard IME paths passed (6/6).** The search-to-card pointer handoff and Board drag were not demonstrated; the guest pointer probe did not record the requested button/movement sequence. A focused Table row did not move on Down. These are not a complete #196/#197 acceptance or a Windows Stable decision.

## Provenance and environment

- [PR #267](https://github.com/wyz541/Kshift/pull/267), source and Windows CI checkout `822344ca9710e006b25946d7f20f2497b3aec00e`, [run 46888514196 / artifact 15609512361](https://github.com/wyz541/Kshift/actions/runs/46888514196/artifacts/15609512361). Windows x86-64 MSVC Release; embedded `RT_MANIFEST` with Microsoft Windows Common Controls. ZIP SHA-256 `ba03a61b3df5f58a15ab683dd26c5e5d2c98991a64d32040e12505694d80af69`, EXE SHA-256 `afae36909d63710f97c501eabc93e97bb77ad81d8479130db75d1a35519b1e95`. ZIP verified against Actions; EXE rehashed on host and in each guest launch. No diagnostic build or trace was used. [Artifact metadata](artifact-metadata.json).
- UTM/QEMU Windows 11 Pro ARM64 build 26300, console session 1, live TLS `kshift-server` and PostgreSQL 18.7, Alpha Project dated November 15, 2026. The UI showed Revision 5 and `Shared roadmap task` v1; no IME drafts were saved. Each primary PNG is a guest-native, unscaled 1920×1200 client capture. The paired JSON confirms the EXE hash, 150% monitor scale, 144 window DPI, 1280×800 DIPs, client bounds `(8,8)` within the 2560×1368 work area of a 2560×1440 display, foreground ownership and sampled points. Captures exclude the taskbar. The native IME popup was seen in the live UTM view, not in the client capture.
- Keyboard route: individual host macOS Computer Use `pressKey` calls to the captured frontmost UTM window; no guest SendKeys, direct text entry, clipboard, or mock IME callbacks. Main trials used fresh processes (see `*.meta.json`). This is software-driven VM input, not human hardware keyboard sign-off.

## Result matrix

| Trial | Observed | Result |
| --- | --- | --- |
| Editor Space, PID 2044 | Composed `ceshi`; candidate 1 `测试` was visible. Space [committed `测试` once in the title](clean822-editor-space-after.png). | PASS |
| Editor top-row `1`, PID 4776 | Started with an unchanged title in a new process; `1` [committed `测试` once](clean822-editor-digit-after.png), not a literal `1`. | PASS |
| Editor Escape and resume, PID 1676 | Entered an unsaved `2` marker and started composition; Escape and immediate `3` left [the editor focused and open, with both markers retained and no preedit](clean822-editor-escape-after.png). | PASS |
| Search Space, PID 1548 | From empty focused search, Space [committed `测试` and activated filtering](clean822-search-space-after.png). No seeded rows matched. | PASS |
| Search top-row `1`, PID 4364 | From a separate empty search, `1` [committed `测试` and activated filtering](clean822-search-digit-after.png). | PASS |
| Search Escape and resume, PID 2828 | Entered `2`, composed, then Escape and immediately `3`. [Search retained the prior query and accepted the next key without refocus](clean822-search-escape-after.png); no preedit remained. | PASS |
| Search → Board card, PID 6840 | Clicked Admin lane `Shared roadmap task` while candidates were visible. [Candidate UI dismissed; the Board remained open, with no editor](clean822-handoff-click-after.png). No successful card opening in this pointer trial, so late-result routing to its editor could not be judged by this test. | INCONCLUSIVE |
| Board drag, PID 6840 | Host UTM capture enabled. From a fresh 2048-wide UTM observation, attempted `app.drag` from the Admin card `(126,373)` to the Noah Li lane `(400,451)` (coordinates scaled to the native UTM observation size before sending). The [Board remained at Revision 5 with both assignee cards](clean822-board-after-drag.png). A second read-only Win32 sampler after a drag and held-click control [recorded only the stationary guest pointer at `(1280,720)`, button up, while PID 6840 was foreground](board-pointer-second.json), not the intended press/move/release. No visible drop feedback or revision advance. This does **not** establish a product drag defect; independently delivered guest pointer input and a verified server write are still needed. | INPUT NOT VERIFIED |
| Table arrows, PID 6840 | A pointer attempt did not select a row; Tab traversal reached [gold focus on the first task row](clean822-table-row-focused.png). A single Down left the [foreground capture byte-identical](clean822-table-after-down.png); another Down, Up, and Enter [opened that same first task](clean822-table-return-after-arrows.png). UTM AX exposes the VM container, not its GPUI rows; the focus ring and opened title are the evidence. | Arrow movement FAIL; keyboard activation PASS |
| Full 150% layout / manual UX | This batch shows unobstructed Board, Table, and editor clients. Schedule, Calendar, readable conflict recapture and human parity/sign-off remain open. | PARTIAL |

See [checksums](SHA256SUMS), the [earlier 524f62f mixed-run evidence](../2026-12-02-utm-win11-ime-524f62f/README.md), and its [isolated retest](../2026-12-02-utm-win11-ime-524f62f/isolated-retest/README.md). They are distinct runs. Passing the editor/search key tests here does not certify untested focus handoffs or unblock feature acceptance.
