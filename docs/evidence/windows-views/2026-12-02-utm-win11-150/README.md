---
slug: /evidence/windows-views/2026-12-02-utm-win11-150
title: Windows 11 150% Interactive Acceptance Evidence
type: evidence
status: active
updated: "2026-12-02"
owner: "@wyz541"
keywords:
  - Windows
  - 150%
  - 144 DPI
  - UTM
  - UI-WIN-005
description: Audits partial Windows 11 desktop captures, their artifact provenance and the outstanding acceptance checks for Issue #196.
---

# Windows 11 150% Interactive Acceptance Evidence

## Result: partial evidence only

The archived captures show the Windows app and several interaction states, but do **not** verify an unobstructed 1280×800-DIP client area at 150%. The images include the Windows taskbar and some text is clipped. Keep them as historical evidence, not as a passing screenshot gate or as evidence for the latest PR head.

## Artifact provenance and environment

| Field | Recorded or verified value |
| --- | --- |
| Guest | UTM/QEMU Windows 11 Pro ARM64, build 26300; interactive console session 1 |
| Display | `2048×1280` physical display, 150% / 144 DPI reported in [environment.json](environment.json) and [display-dpi.json](display-dpi.json) |
| Historical executable | `windows-client-exe` from [Windows run 46830507622 / artifact 15581371440](https://github.com/wyz541/Kshift/actions/runs/46830507622/artifacts/15581371440); x86-64 Windows executable, not a native ARM64 build |
| PR source commit | `4db69367c4e8e5ebea7f89a7904e7793bb2fba38` |
| CI checkout | `c472d02525aca02fef43b928b3a0e9fb6ebfe166` (`refs/pull/263/merge`, per the checkout log) |
| SHA-256 | ZIP: `097eef7bd7ec88cd02cb0db6c0e9b7755509686c9e9b750326639e52ed46d382`; extracted EXE: `52b97b53070535c3199f0d6ee7cc4c8bd2cff51f235f2ff65586761924f22970` (both reverified from Actions) |
| Fixture | Real TLS `kshift-server` / PostgreSQL 18.7; Alpha and Beta projects from `live_ui_fixture` ([fixture](real-server-fixture.json), [migration](server-migration.json)) |

`5f9732357a5682a044d94eac2e5440dd8d63ede2` archived the screenshots; it did not build the executable used in the session. That head has its own [run 46848310683 / artifact 15589351486](https://github.com/wyz541/Kshift/actions/runs/46848310683/artifacts/15589351486); it is not the source of these captures. Hash verification confirms file identity, not desktop acceptance.

## Five-view screenshot check — FAIL (evidence quality)

[Schedule](schedule-150pct.png), [Board](board-150pct.png), [Calendar](calendar-150pct.png), [Table](table-150pct.png) and [Editor](editor-150pct.png) each measure 1920×1200 px. All five contain the Windows taskbar in the bottom 49 pixels, so PNG dimensions and the reported 144 DPI do not prove a completely visible 1280×800-DIP client area. The other seven PNGs also show the taskbar. [capture-results.jsonl](capture-results.jsonl) reports client geometry and names five logs, but those logs are not in the archive; the JSONL is not independent proof of an unobstructed capture.

## Interaction evidence

| Check | What is actually visible or recorded | Result |
| --- | --- | --- |
| Microsoft Pinyin | The [candidate window](pinyin-candidate-desktop.png) is visible in the title editor; the [session note](pinyin-candidate-meta.txt) records 144 DPI. The historical test reported no observable Chinese commit with Space/number selection and Escape closed the editor during composition. The still image does not demonstrate either key sequence. | Candidate display **observed**; selection/commit and cancellation **FAIL (historical report)**, tracked in [#266](https://github.com/wyz541/Kshift/issues/266). |
| Search across views | [Board](search-board-keyboard.png), [Calendar](search-calendar-keyboard.png) and [Table](search-table-keyboard.png) show `roadmap`, `Shared roadmap task` and project Revision 5. Board shows the same task in both assignee lanes. | **Partial**: the screenshots corroborate the shared filter state, not the method of entry, key sequence or immediate editing after IME cancellation. |
| Editable conflict and refresh | [Draft](conflict-draft.png): Revision 5 / Task Version 1, Noah Li selected. [Save](conflict-save.png): conflict with latest Revision 6 / Version unknown. [Refresh](conflict-refreshed.png): Revision 6 / Task Version 2, with Noah Li still selected. Conflict/refresh text is clipped on the right. | **Partial**: the displayed states support draft retention through refresh; full notice legibility, confirmed retry and server-side write verification are not established. |
| Board drag and Table keyboard navigation | The historical frames show neither a drag result nor row navigation by keyboard. | **NOT RUN**. |
| Manual UI/UX parity and final sign-off | Static screenshots do not establish same-fixture Windows/macOS parity, complete interaction behavior or post-merge UX approval. | **NOT RUN**. |

The historical [100% baseline](../2026-12-01-github-windows-vm/README.md) is separate. An unobstructed 150% recapture with measurements and logs, a real keyboard retest for #266, Board drop/refresh/retry and Table navigation checks, and manual UX review remain outstanding. These files do not complete `UI-WIN-005` or unblock #196/#197; they do not qualify Windows for Stable.
