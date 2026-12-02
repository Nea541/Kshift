---
slug: /evidence/windows-views/2026-12-03-utm-win11-conflict-focus-8c85b06
title: Windows conflict preserves an already focused planned-date field
type: evidence
status: active
updated: "2026-12-03"
owner: "@wyz541"
keywords:
  - Windows
  - keyboard focus
  - conflict refresh
  - DPI
description: Verifies that an already focused date field stays visible through stale-save rejection and refresh on 8c85b06.
---

# Windows conflict preserves an already focused planned-date field

**PASS for the requested reverse sequence at 1280×800 DIPs / 150% / 144 DPI.** The planned date already had focus **before** the remote write and stayed visible when the stale-save footer appeared and after an actual Refresh click, without Tab, pointer refocus, or manual scroll to return to the field. Retry kept both clients' changes and the original date. The [earlier forward-order retest](../2026-12-03-utm-win11-conflict-focus-cb6faa4/README.md) remains separate.

## Exact build and capture

- [PR #276](https://github.com/wyz541/Kshift/pull/276), source and [runner checkout](runner-provenance.txt) `8c85b06f31a929907a4381cbb19fb1b96dacc3b6`; [successful Windows run 46968064506 / artifact 15656060428](https://github.com/wyz541/Kshift/actions/runs/46968064506/artifacts/15656060428). Independent ZIP hash equals the [artifact digest](artifact.json): `0d563eb4c7cdd41d87c120dcef3b76e9f4a2a029234170078261cb67865f63d0`. Runner verified the embedded Common Controls v6 activation manifest. Windows x86-64 MSVC Release EXE SHA-256 `3801970d82b04cd42e48ab31f272ce5b02242afd90247fbaaf3bef72ee7eeb34` matched the runner, independently extracted host copy and [guest process](guest.meta.json).
- Windows 11 Pro ARM64 build 26300, UTM session 1, PID 9164, simplified-Chinese UI, isolated TLS `kshift-server` and PostgreSQL 18.7. Foreground client `(8,8)` at 1920×1200 px inside a 2560×1368 work area; the raw client PNGs are 1280×800 DIPs at 144 DPI, without taskbar or external overlap. Companion JSON shows client geometry and foreground ownership; click frames use the same pointer trace. Host Computer Use sent keys via UTM. The Refresh click used guest Win32 `SendInput`; neither path is physical input.

## Reverse-order result

| Step | Observed |
| --- | --- |
| Focus date before conflict | The [seed receipt](seed-receipt.json) and [read-only baseline](baseline.json) show 9 Markdown lines at R31/v25. In the [starting editor](wrap275r4-baseline.png), host End then `4` appended one title character. Tab×2 from Title through Markdown put the [complete date label, focus outline and caret](wrap275r4-date-before.png) in view before any remote write. |
| Reject stale save without moving focus | Independent CLI [wrote only the 24-line description](remote-receipt.json) over TLS, advancing to [R32/v26](remote.json). In Windows, without refocus, Tab, or wheel usage, Ctrl+S showed [the full date label, focus outline and caret, red warning and yellow line](wrap275r4-stale-date.png), including `Version 未知。刷新后草稿仍会保留。`. Refresh, disabled Save and Close remained visible. The [DB fence](stale-fence.json) is byte-identical to the remote readback. |
| Type and restore the date | Still at the date, End, Backspace, `2` [changed the draft to `2026-12-02`](wrap275r4-date-typed.png); Backspace, `1` [restored `2026-12-01`](wrap275r4-date-restored.png). No date edit was submitted. |
| Refresh with the date still focused | [Guest pointer click](refresh-pointer.json) at `(1359,1122)` activated Refresh ([before](click-refresh-before.png), [after](click-refresh-after.png)). The [next frame](wrap275r4-refreshed.png) shows the remote description now in the viewport, including line 24, the date label/outline/caret still visible, and complete green guidance `已刷新到 R32/v26；请确认后再次保存。` above unobstructed Save and Close. The title is above this scrolled viewport; persistence is verified by the retry, not inferred from the refreshed image. |
| Retry and read back | Ctrl+S [reports a successful save at R33](wrap275r4-retry.png). PostgreSQL `BEGIN READ ONLY` [confirmed R33/v27](retry-db.json), the title ending `trial90784`, all 24 remote Markdown lines unchanged, and the original planned, due and start dates and assignees. No wire patch was captured. |

[SHA-256 manifest](SHA256SUMS). Scope: only the reverse sequence on this EXE. The forward-order matrix, shorter-window follow-up, other DPI or locales, physical input, and overall human or post-merge acceptance were not rerun. No merge, closure or cleanup performed.
