---
slug: /evidence/windows-views/2026-12-03-utm-win11-conflict-focus-8c85b06-forward
title: Windows Tab to planned date after stale-save rejection
type: evidence
status: active
updated: "2026-12-03"
owner: "@wyz541"
keywords:
  - Windows
  - keyboard focus
  - conflict refresh
  - DPI
description: Verifies the forward-order Tab sequence after stale save on the same 8c85b06 EXE as the reverse-order retest.
---

# Windows Tab to planned date after stale-save rejection

**PASS (forward-order spot check on `8c85b06`).** The [reverse-order run](../2026-12-03-utm-win11-conflict-focus-8c85b06/README.md) focused the date *before* the rejection. In this independent process the title kept focus through the rejection, and two Tabs *after* the rejection revealed the date. Both runs tested the same EXE, not a build of the merge commit.

- [Windows run 46968064506 / artifact 15656060428](https://github.com/wyz541/Kshift/actions/runs/46968064506/artifacts/15656060428), native Windows x86-64 MSVC Release `8c85b06f31a929907a4381cbb19fb1b96dacc3b6`. The [runner/host artifact record](../2026-12-03-utm-win11-conflict-focus-8c85b06/README.md#exact-build-and-capture) and [new guest launch](guest.meta.json), PID 6020 in UTM session 1, agree on EXE SHA-256 `3801970d82b04cd42e48ab31f272ce5b02242afd90247fbaaf3bef72ee7eeb34`.
- Windows 11 Pro ARM64 build 26300, isolated real TLS server and PostgreSQL 18.7. Original client PNGs are 1920×1200 px / 1280×800 DIPs / 150% / 144 DPI at `(320,137)`, fully inside the 2560×1368 work area. Frame JSON confirms foreground and visible client ownership; no taskbar or overlapping window. The guest's activation watermark is visible at the lower right, outside the relevant text and controls. Keys went through macOS Computer Use into UTM; Refresh used a guest Win32 `SendInput` software click. Not physical input.

| Step | Result |
| --- | --- |
| Set up at R34/v28 | [9-line baseline](forward8c-baseline.png), [seed receipt](seed-receipt.json), [read-only DB](baseline.json). Host End then `5` appended a single character in the [title draft](forward8c-draft.png), with focus still on the title. The independent CLI [wrote only a 24-line description](remote-receipt.json) at [R35/v29](remote.json). |
| Reject before Tab | Ctrl+S [rejected the stale save](forward8c-stale-title.png). Red warning, complete yellow guidance and action buttons remained readable, with title still focused. [DB fence](stale-fence.json) was byte-identical to the remote readback. |
| Tab×2 after rejection | From Title through Markdown, [the complete date label, blue focus outline and caret came into view](forward8c-stale-tab-date.png) without manual scrolling. The footer and both notices remained visible, including `Version 未知` and the reminder that the draft is kept. |
| Refresh and retry | [Guest click](refresh-pointer.json) activated Refresh; the [refreshed frame](forward8c-refreshed.png) shows date focus and the complete green R35/v29 notice. Ctrl+S [saved at R36](forward8c-retry.png). PostgreSQL `BEGIN READ ONLY` [confirmed R36/v30](retry-db.json), title ending `trial907845`, all 24 CLI description lines, and unchanged planned date (`2026-12-01`), due/start dates and assignees. No wire patch capture. |

[SHA-256 manifest](SHA256SUMS). The smaller-window path, other DPI/locales and human/post-merge acceptance were not run here. No merge, closure, or cleanup was performed by this evidence run.
