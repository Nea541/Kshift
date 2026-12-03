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
description: Indexes automated Windows planner checks and partial interactive acceptance evidence for Issues #195 and #196.
---

# Windows planner view evidence

[Views #195](https://github.com/wyz541/Kshift/issues/195) · [Desktop evidence #196](https://github.com/wyz541/Kshift/issues/196) · [Feature acceptance #197](https://github.com/wyz541/Kshift/issues/197) · Windows Preview

| Check | What it verifies |
| --- | --- |
| `cargo test --locked -p kshift-windows -p kshift-ffi` | Assignee overlap including unassigned, OR within and AND across filter dimensions, natural dates with `due_on`/`planned_on` fallback, month boundaries and project timezone, fixed board and calendar detail ordering, table sorts, and the existing FFI write boundary. |
| `swift test --filter PlannerQueryTests` and `cargo test --locked -p kshift-windows` | Both execute the [same query fixture](../../../crates/kshift-windows/fixtures/planner-parity.json) and decode the [same FFI snapshot](../../../crates/kshift-windows/fixtures/planner-parity-snapshot.json): numeric title order, equivalently encoded tags, invalid RFC 3339 input, lowercase separators, offsets, and exact fractional ordering. The Swift test asserts that dragging a Nov 23–25 task on Nov 25 encodes an assignee-only patch, including clearing assignees. |
| `cargo test --bin kshift-windows-gpui` from the gpui workspace | Clicks real task controls, reopens two projects, drives IME commit and empty-preedit cancellation (`ship` → `shipfa` → `ship`, then Shift+Left and Backspace), advances a fake clock across midnight, and drags the same Nov 23–25 task on Nov 25. Asserts the command fields, conflict draft, result snapshot, and that all three natural date fields remain unchanged. |
| `Windows client` CI | Runs the Rust and gpui tests on Windows; builds gpui, renders each view with the fixture, and runs the save/conflict scenarios through FFI and a TLS fixture server. See [PR #204](https://github.com/wyz541/Kshift/pull/204) for the original view delivery, not this desktop capture. |
| Microsoft Pinyin candidate UI and keyboard | [#267 retest `524f62f`](2026-12-02-utm-win11-ime-524f62f/README.md): in the editor, Space and digit `1` did not commit Chinese and Escape closed the editor. In search, Space failed; digit `1` committed `测试` and Escape allowed immediate continued input. The [final 822344c Release](2026-12-02-utm-win11-ime-822344c/README.md) passed six isolated editor/search key trials and the search-to-card handoff with guest Win32 software pointer input. The [post-rebase 83587f0 Release](2026-12-02-utm-win11-ime-83587f0/README.md) independently passed the six keyboard cases and search-to-card handoff. A [524f62f fresh-process retest](2026-12-02-utm-win11-ime-524f62f/isolated-retest/README.md) passed the three editor scenarios and demonstrated search commits/cancel under controlled conditions; the click handoff was inconclusive. [#266](https://github.com/wyz541/Kshift/issues/266) is not recorded as fully accepted. |
| 1280×800 layout and 150% desktop screenshots (`UI-WIN-005`) | The [100% GitHub VM baseline](2026-12-01-github-windows-vm/README.md) has five client captures. The [historical 150% UTM archive](2026-12-02-utm-win11-150/README.md) is obstructed by the taskbar. The [83587f0 follow-up](2026-12-02-utm-win11-ime-83587f0/README.md#primary-views-at-150--144-dpi) and the [earlier 92685c4 integration build](2026-12-03-utm-win11-table-92685c4/README.md) have all five primary views unobstructed at 144 DPI. These are build-specific captures, not a manual layout sign-off. |
| Search and editable conflict | Historical UTM stills show `roadmap`, `Shared roadmap task`, and Revision 5 across three views; they do not prove the key sequence. A later [83587f0 search-to-card handoff](2026-12-02-utm-win11-ime-83587f0/README.md) opened the intended editor without carrying search preedit into it. The historical conflict stills show 5/v1 → latest Revision 6/version unknown → 6/v2; the later `83587f0` retry overwrote a remote description. The [24cfd18 five-case regression](2026-12-03-utm-win11-conflict-24cfd18/README.md) and the [829d212 integrated TLS smoke](2026-12-03-utm-win11-integrated-829d212/README.md#live-two-client-conflict-smoke--pass) passed their respective field-merge checks. The `829d212` stale-save message clips inside the application. On the separate [#275 layout candidate `ec9a47e`](2026-12-03-utm-win11-conflict-wrap-ec9a47e/README.md), the complete stale-save and refresh notices fit at 150%, and the retry preserves both edits. |
| Board drag, Table keyboard navigation, and manual UI/UX | Guest Win32 `SendInput` reassigned the Board card to Noah and then to Unassigned (TLS Revision 5→6→7); a later [ec9a47e concurrent Board drag/retry](2026-12-03-utm-win11-macos-parity-ec9a47e/README.md#concurrent-board-reassignment--pass-for-disjoint-fields) preserved an independent description. Human UX was not tested. The old Table Down failure ([#271](https://github.com/wyz541/Kshift/issues/271)) is retained. On the [829d212 integrated Release](2026-12-03-utm-win11-integrated-829d212/README.md), both wheel-offscreen endpoints restored the original row focus, and Tab → Down → Up → Down+Enter correctly opened the second row. Human UX sign-off and a post-merge integrated build were not run. #196/#197 remain blocked; this does not approve Windows Stable. |

## #196 acceptance readout

The [final integrated pre-merge candidate `829d212`](2026-12-03-utm-win11-integrated-829d212/README.md) passed the four checks run on that EXE. It included the Pinyin and conflict fixes and was the candidate for [PR #272](https://github.com/wyz541/Kshift/pull/272). Main subsequently received those Table changes as `b4bf06f1cb98e96d3daec6d4843b1a8294e40f2e`; the #263 evidence branch is based on that merge commit. Rebasing the archive does **not** make a screenshot or EXE a build of `b4bf06f`.

| #196 item | Result and exact evidence scope |
| --- | --- |
| 1280×800 and 150% layout captures | **PASS (capture):** [five 96-DPI client PNGs](2026-12-01-github-windows-vm/README.md) on a separate GitHub VM/fixture; [five primary views at 144 DPI](2026-12-02-utm-win11-ime-83587f0/README.md#primary-views-at-150--144-dpi) on the UTM `83587f0` Release: Schedule, Calendar, Board, Table and Editor. The [earlier `92685c4` integration](2026-12-03-utm-win11-table-92685c4/README.md) independently captured those five surfaces. The historical 150% archive with a taskbar and missing logs is not used to meet this item. |
| Microsoft Pinyin | **PASS on `83587f0`:** six isolated editor/search cases (Space, numeric `1`, Escape cancels and permits immediate continued typing); the host sent individual keys to the foreground guest. [Earlier `92685c4` spot checks](2026-12-03-utm-win11-table-92685c4/README.md) were scoped to editor Escape, search Space and the handoff. Not physical input. |
| Search handoff and Board drag | **PASS (software pointer):** [handoff on `83587f0`](2026-12-02-utm-win11-ime-83587f0/README.md#search--board-editor) opened the expected editor without inserting search preedit; [Board drag on `822344c`](2026-12-02-utm-win11-ime-822344c/README.md) reassigned then removed the assignee, with TLS revisions 5→6→7. [On `ec9a47e`](2026-12-03-utm-win11-macos-parity-ec9a47e/README.md), host keys committed `review`, the Blocked filter and query persisted across Board → Calendar → Table, and Table keys opened the matching editor. The concurrent Board reassignment passed for a disjoint remote description edit. **NOT RUN:** physical input and conflicting writes to the same assignee set. |
| Table navigation | **PASS on `829d212`:** two offscreen endpoint recovery cases and Tab → Down → Up → Down+Enter on the live short table. |
| Conflict field preservation and screenshots | **PASS (data):** [`24cfd18` five-case suite](2026-12-03-utm-win11-conflict-24cfd18/README.md) and [`829d212` integrated title/description smoke](2026-12-03-utm-win11-integrated-829d212/README.md#live-two-client-conflict-smoke--pass). **Historical FAIL:** `829d212` cuts off the right end of the stale-save guidance. **PASS on the separate [#275 candidate `ec9a47e`](2026-12-03-utm-win11-conflict-wrap-ec9a47e/README.md):** full rejection and refreshed notices and separate button row, same DPI, retry verified in PostgreSQL. Not a post-merge or other-locale/DPI retest. |
| `UI-WIN-001`–`004` / manual final acceptance | **PARTIAL:** static Windows captures and shared query/FFI and platform-boundary tests are available. The [same-fixture agent comparison](2026-12-03-utm-win11-macos-parity-ec9a47e/README.md) records both matches and visual/AX differences. Independent human parity review, physical input, and a post-merge integrated build have not been validated. Do not infer Windows Stable approval. |

The capture and functional subchecks above are ready for review. **Do not mark #196 or #197 fully accepted** on that basis: #275 has candidate-only evidence, and the manual parity and physical-input checks are outstanding.

The #275 candidate `8c85b06` passed both [focus-before-rejection](2026-12-03-utm-win11-conflict-focus-8c85b06/README.md) and [Tab after rejection](2026-12-03-utm-win11-conflict-focus-8c85b06-forward/README.md) using the same Windows artifact at 150%. Both stale attempts left the remote data intact; refresh and retry kept both edits and the original date. The shorter-window and post-merge builds were not exercised in these runs.

[#277 parity candidate `1359734`](2026-12-03-utm-win11-macos-1359734/README.md) documents the controlled Sunday/Monday and Havana weeks, status badges, and filter/sort/editor results on a shared TLS fixture. It retains an earlier contradictory startup observation and does not substitute for the later #279 artifact.

The later [exact #277 candidate `e2fbb97`](2026-12-03-utm-win11-e2fbb97/README.md) corroborated the controlled cases with fresh Windows app PIDs and same-process startup/render traces, plus a read-only DB no-write check. That run keeps the unmatched earlier startup separate.

The [rebased `48cfe2e` Windows Release](2026-12-03-utm-win11-48cfe2e/README.md) independently passed the #277 same-TLS Schedule, Havana, badge, filter, sort and editor checks with fresh app process traces and byte-identical PostgreSQL readbacks. The `e2fbb97` and earlier archives remain separate.

## macOS date follow-up

[#278: native editor and VoiceOver](2026-12-03-macos-editor-date-ax/README.md) closes the capture gap on the retained Alpha Project R25 snapshot. The original full-window PNG shows no editor clipping; a native VoiceOver caption separately confirms the due date is announced one day early despite the correct visible and stored date. This is evidence, not Windows sign-off or a product fix.

## Desktop follow-up

1. Start the client with the [read-only snapshot](../../../crates/kshift-windows/fixtures/snapshot.json) and `--today 2026-11-25`. For 150%, choose a display with room for a fully visible 1920×1200 client and window chrome (e.g. 2560×1440), keep the taskbar and other windows out of the frame, and archive OS, DPI, client bounds, run/build checkout, EXE SHA-256 and matching capture logs. Switch through the schedule, board, calendar and table; verify the toolbar, calendar day grid, and horizontal/vertical scrolling are usable.
2. Search for `ship`, then switch views and apply the `launch` tag; verify the filter stays applied and clearing it restores all matching tasks. On the table, check that recently updated, priority and title change row order. On the calendar, select November 26 and confirm that the board shows the same selected date.
3. Open a task card, a calendar task, and a table row; confirm that each opens the same editor. The fixture is read-only. Perform write/conflict checks with a test server, not by editing the fixture.
4. Enable Microsoft Pinyin. In the search field, compose `fabu` against a project with a task containing `发布`; select a candidate using the keyboard and commit it. Verify that preedit alone does not filter, `发布` filters after commit, Shift+Left selects the last character, and the search survives switching between board, calendar and table. Also cancel an active preedit and verify that the text and selection are available for immediate editing. Record candidate selection, commit, and cancellation in the desktop evidence.
5. With a test server, drag a multi-assignee card to another member, then to unassigned. Check that only assignees change. Repeat with a concurrent server update; verify refresh preserves the intended assignment and retry saves it without overwriting unrelated edits.
6. With Table focused, exercise Tab, arrow keys and Enter, and record whether focus and selection visibly move and open the intended task. Have a reviewer compare the same fixture on macOS and Windows and record separate manual UI/UX sign-off.
