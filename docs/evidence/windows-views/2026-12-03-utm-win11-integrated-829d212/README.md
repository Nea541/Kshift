---
slug: /evidence/windows-views/2026-12-03-utm-win11-integrated-829d212
title: Windows integrated Table and conflict smoke retest on 829d212
status: active
type: evidence
updated: "2026-12-03"
owner: "@wyz541"
keywords:
  - Windows
  - Table keyboard navigation
  - conflict retry
  - 150% DPI
description: Records four focused Windows VM checks on the exact integrated 829d212 Release.
---

# Windows integrated Table and conflict smoke retest on 829d212

**All four requested checks passed on the same integrated Windows Release.** This retest covers two offscreen Table boundaries, one short-Table keyboard sequence, and one live conflict retry. It is neither a rerun of the full IME or #273 matrices nor human UX sign-off.

## Provenance and environment

- [Draft PR #272](https://github.com/wyz541/Kshift/pull/272), source and Windows runner checkout `829d212f765359cc173f0e491e9195ff781d38b3`, based on `aa7eafe` with #267 and #274. [Successful Windows run 46935316617 / artifact 15638795138](https://github.com/wyz541/Kshift/actions/runs/46935316617/artifacts/15638795138). Windows x86-64 MSVC Release, embedded `RT_MANIFEST`. Downloaded ZIP SHA-256 `ad25e1e49b0ae9ca770b55f5b49e44ea56461cd1fe760fcee916978738fa97fb` matched [Actions metadata](metadata.json). EXE SHA-256 `44148977c1d101b79c97e48f06d6facb0d100ad624656950059650ce64b1001e` matched on host and at each guest launch (`*.meta.json`).
- UTM Windows 11 Pro ARM64 build 26300, console session 1; 2560×1440 display, 2560×1368 work area, 150% scale. All raw client PNGs are unobstructed 1920×1200 px captures of the foreground window at `(8,8)`, measured at 144 window DPI (1280×800 DIPs). Each has its own frame JSON or the linked same-case pointer JSON. The pointer helpers verified foreground HWND/sample ownership before capture and did not hook the application's window procedure.
- macOS Computer Use sent individual keys to the captured UTM console. Wheel and click events used guest Win32 `SendInput` **software injection**, not a human physical mouse. Boundary and short-Table scenarios did not write to the fixture. The conflict smoke used the isolated live TLS `kshift-server` and PostgreSQL 18.7 with a separate host CLI client; verification used read-only DB queries.

## Table offscreen boundaries — PASS 2/2

The [read-only 40-row fixture](long-fixture.json) is byte-identical to the earlier test fixture (SHA-256 `b55a2b176f63caa77b80f3293b9dc31a9b6a4f2b8283bf66849d5977db7fd911`). Both were run in PID 9212, with each endpoint re-established before scrolling.

| Boundary | Focus before wheel | After wheel, before arrow | After one unmodified arrow |
| --- | --- | --- | --- |
| First | Tab focused [row 01 with a gold ring](wheel-first-down-before.png). | [Eight wheel-down detents](wheel-first-down.json) showed [rows 14–25](wheel-first-down-after.png); row 01 and its ring stayed offscreen without snapping back. | One Up revealed the [same row 01 with a gold ring](clean829-boundary-first-up.png). |
| Last | From row 01, 39 Down presses focused [row 40 with a gold ring](wheel-last-up-before.png). | [Eight wheel-up detents](wheel-last-up.json) showed [rows 15–26](wheel-last-up-after.png); row 40 and its ring stayed offscreen without snapping back. | One Down revealed the [same row 40 with a gold ring](clean829-boundary-last-down.png). |

## Live short Table — PASS

In a separate process (PID 4396) against Alpha Project Revision 21, Tab reached [first row `Alpha review task`](clean829-table-first.png). Down moved the gold ring to [second row `Alpha done task`](clean829-table-down.png), Up [returned the ring to row one](clean829-table-up.png), and Down+Enter [opened the second task's editor](clean829-table-down-enter.png). The row order differs from the earlier R9 fixture after prior isolated edits; the assertion is that Enter opens the actual second row, not a hard-coded task name. This did not save a draft.

## Live two-client conflict smoke — PASS

1. In a separate Windows process (PID 2612), start at [R21/v17](conflict-baseline.json) and append `0` to the [title draft](clean829-conflict-draft.png), without editing the description.
2. The independent host CLI submits `task.update` over TLS with expected R21/v17, changing only `description_markdown` to `Independent description from integrated 829d212 smoke.` The [command result](conflict-remote-update.json) and [DB readback](conflict-remote-before-save.json) show R22/v18.
3. Windows Ctrl+S triggers the [stale-save conflict](click-conflict-refresh-before.png). The [post-rejection DB readback](conflict-stale-fence.json) is byte-identical to the R22/v18 readback; no draft write occurred. The full client is captured, but the application still clips the right end of its stale-save guidance. This frame is not a pass for conflict-message readability.
4. The [verified guest Refresh click](click-conflict-refresh.json) reaches [R22/v18 with the local title draft and new server description both present](click-conflict-refresh-after.png).
5. Windows Ctrl+S [succeeds on retry](clean829-conflict-retry-after.png). PostgreSQL `BEGIN READ ONLY` [readback](conflict-retry-readback.json) confirms **R23/v19**, title `Different remote title for revised same-field trial90`, and the independent description unchanged. The assignee set and date fields in the readback also match R22/v18. The [TLS server events](conflict-server-events.jsonl) record the rejected stale attempt and commits at R22 and R23; they do not capture wire patch fields.

[SHA-256 manifest](SHA256SUMS). The earlier [0e759f7 boundary run](../2026-12-03-utm-win11-table-0e759f7/README.md) and [24cfd18 five-case conflict run](../2026-12-03-utm-win11-conflict-24cfd18/README.md) remain distinct. Not run here: the full Table/IME or #273 matrices, physical input, human UX sign-off, or a post-merge build. No merge or issue closure was performed.
