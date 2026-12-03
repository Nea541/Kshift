---
slug: /evidence/windows-views/2026-12-03-utm-win11-conflict-focus-cb6faa4
title: Windows conflict footer and planned-date focus retest
status: active
type: evidence
updated: "2026-12-03"
owner: "@wyz541"
keywords:
  - Windows
  - keyboard focus
  - conflict refresh
  - DPI
description: Live TLS retest of Windows conflict notices and planned-date focus on the exact cb6faa4 Release.
---

# Windows conflict footer and planned-date focus retest

**PASS on `cb6faa4` at 1280×800 DIPs / 150% / 144 DPI.** The complete rejection and refreshed notices remained visible. Keyboard focus revealed the date field in both editor states, and the retry retained the independent 24-line description. This tests the #275 review-fix candidate, not the earlier `ec9a47e` or subsequent `25247e5` builds.

## Provenance and environment

- [PR #276](https://github.com/wyz541/Kshift/pull/276) source and [recorded runner checkout](runner-provenance.txt) `cb6faa47ecd79d6d7f7b5245b5a93f03609f5054`; [successful Windows run 46961251909 / artifact 15651290125](https://github.com/wyz541/Kshift/actions/runs/46961251909/artifacts/15651290125). [Artifact ZIP metadata](artifact.json) and the independent download match SHA-256 `75d34b9716ce2564d30f08d5802b12db99937cf544ac04168847384b93bb5362`. Native Windows x86-64 MSVC Release (PE32+; runner verified embedded Common Controls v6). Runner, host and [guest launch](guest.meta.json) all recorded EXE SHA-256 `6708bcdb4093dc6db417464c20ef1df114271bc85ab4669f6953a566c9b3420e`.
- Windows 11 Pro ARM64 build 26300, UTM interactive session 1, PID 5788, simplified-Chinese UI, real isolated TLS `kshift-server` and PostgreSQL 18.7. The unmodified foreground client PNGs are 1920×1200 px, at `(8,8)` within the 2560×1368 work area of a 2560×1440 display. Window DPI 144 (1280×800 DIPs), no taskbar or other-window overlap. Companion JSON records geometry and ownership; the two click captures use their pointer trace. Keyboard from macOS Computer Use via captured UTM; guest Win32 `SendInput` for the clicks. Not physical input.

## Observations

| Step | Evidence and result |
| --- | --- |
| Set up the conflicting drafts | The [seed receipt](seed-receipt.json) and [DB baseline](baseline.json) establish 9 Markdown lines, R28/v22. In the [Windows editor](wrap275r2-baseline.png), host End then `8` appended exactly one title character (see [draft](wrap275r2-draft.png)). A separate CLI [wrote only 24 lines of description](remote-receipt.json), yielding [R29/v23](remote.json). |
| Reject stale save | Ctrl+S [showed the full red warning and yellow guidance](wrap275r2-rejected.png): `最新 Revision 29 · Version 未知。刷新后草稿仍会保留。` Refresh, Save (disabled) and Close were fully visible. The [DB after rejection](stale-fence.json) is byte-identical to the R29/v23 result. |
| Reveal and edit the date while conflicted | Host Tab×2 from Title via Markdown [scrolled the label, complete blue focus outline, and caret into view](wrap275r2-rejected-date.png); the conflict footer and buttons remained visible. End, Backspace, `2` [changed the draft date to `2026-12-02`](wrap275r2-date-edited.png); Backspace, `1` [restored `2026-12-01`](wrap275r2-date-restored.png) before Refresh. No date change was submitted. |
| Refresh and reveal again | The [foreground software click at screen `(1359,1122)`](refresh-pointer.json) activated `刷新并保留草稿`. [The refreshed client](wrap275r2-refreshed.png) shows the local title and the new Markdown, with complete green guidance `已刷新到 R29/v23；请确认后再次保存。` above Save and Close. The explicit [title re-focus click](refocus-title.pointer.json) followed by the same Tab×2 [revealed the date outline and caret below the 24-line body with the footer visible](wrap275r2-refreshed-date.png). This proves re-navigation, not that clicking Refresh retained the date focus. |
| Retry | Ctrl+S [saved at R30](wrap275r2-retry.png). PostgreSQL `BEGIN READ ONLY` [confirmed R30/v24](retry-db.json), the title ending `trial9078`, all 24 remote Markdown lines, and unchanged assignees, planned date, due date, and start date versus R29/v23. Wire patch fields were not captured. |

[SHA-256 manifest](SHA256SUMS). Not run on this executable: short-window changes from the subsequent #276 candidate, other DPI or languages, physical input, human sign-off or post-merge acceptance. No merge, closure or cleanup performed.
