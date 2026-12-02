---
slug: /evidence/windows-views/2026-12-03-utm-win11-conflict-wrap-ec9a47e
title: Windows conflict guidance layout retest at 150 percent
status: active
type: evidence
updated: "2026-12-03"
owner: "@wyz541"
keywords:
  - Windows
  - conflict refresh
  - text wrapping
  - DPI
description: Live two-client retest of the Windows conflict message layout fix for Issue #275.
---

# Windows conflict guidance layout retest at 150 percent

**PASS for the tested Chinese locale and 1280×800-DIP client.** The stale-save and refreshed notices are fully readable, the buttons have their own unobstructed row, and the retry preserves the independent description. This is the exact [#276](https://github.com/wyz541/Kshift/pull/276) build, not a post-merge build or overall #196/#197 sign-off.

## Provenance

- Windows x86-64 MSVC Release, runner checkout `ec9a47e4e195056a5accb068c0d657c427e2e77d`. [Windows run 46951607480 / artifact 15644438400](https://github.com/wyz541/Kshift/actions/runs/46951607480/artifacts/15644438400) and [run status](ci-run.json) succeeded. The [runner excerpt](runner-provenance.txt) records checkout and SHA after verifying the embedded Common Controls v6 activation manifest. [Artifact metadata](artifact.json) and the independently downloaded ZIP agree on SHA-256 `768bf9625ae43af1ad0c9fd704b20608cb18c819f7fe34838f26125b5f314958`.
- Runner, independently extracted host PE32+ EXE, and the [guest process](guest.meta.json) agree on EXE SHA-256 `146fdabfad035a983982c60863c0e5e7332c7eb44c5626d92d49097b8e7780d9`. PID 3228, interactive session 1, Windows 11 Pro ARM64 build 26300 in UTM, simplified-Chinese editor, isolated live TLS `kshift-server`, PostgreSQL 18.7.
- Raw foreground client PNGs: 1920×1200 physical pixels, 1280×800 DIPs / 150% / 144 window DPI, top-left `(8,8)` within the 2560×1368 work area of a 2560×1440 display. Frame JSON records foreground ownership and unobstructed sampled points. The two click PNGs use the [same pointer trace](refresh-pointer.json) with foreground/ownership checks. No taskbar, external overlap or image cropping in the archive.

## Observed result

| Step | Observation |
| --- | --- |
| Create a title-only draft | [Baseline](wrap275-baseline.png) and [read-only DB](baseline.json): R23/v19. Host keys through captured UTM appended `7` to the title (`…trial907`); the [draft](wrap275-draft.png) shows no description edit. |
| Independent TLS write | Host CLI submitted only `description_markdown` with expected R23/v19; the [CLI receipt](remote-command.json) and [read-only DB](remote.json) show R24/v20. |
| Reject stale Windows save | Ctrl+S rendered [the original rejection PNG](wrap275-rejected.png). The red warning `版本冲突：未覆盖服务器数据。` and entire yellow notice `最新 Revision 24 · Version 未知。刷新后草稿仍会保留。` fit inside the editor. Refresh, disabled Save, and Close are all fully visible below. [DB after rejection](stale-fence.json) is byte-identical to the R24/v20 server readback. |
| Refresh and keep draft | A guest Win32 `SendInput` click (software pointer, not a physical mouse) at screen `(1359,1122)` activated the newly positioned button. [Before](click-refresh-before.png), [after](click-refresh-after.png), [click trace](refresh-pointer.json) and [measured post-refresh frame](wrap275-refreshed.png) show R24/v20, the retained title and the new description. The complete green notice `已刷新到 R24/v20；请确认后再次保存。` and the Save/Close buttons are unobstructed. |
| Retry and verify | Ctrl+S [reports successful save at R25](wrap275-retry.png). PostgreSQL `BEGIN READ ONLY` [readback](retry-db.json) confirms R25/v21, title `…trial907`, and the independent description unchanged; assignees and date fields match the R24/v20 readback. Wire patch fields were not captured. |

The [unobstructed but internally clipped Before frame](../2026-12-03-utm-win11-integrated-829d212/click-conflict-refresh-before.png) is from a separate executable (`829d212`). The [earlier `83587f0` rejection and refresh](../2026-12-02-utm-win11-ime-83587f0/README.md#editable-conflict-and-retry-separate-failure) remain historical. The field-merge fix (#273) is distinct from this layout check (#275).

**NOT RUN:** other DPI or locales, physical input, human cross-platform UX, or post-merge acceptance. No issue closure, merge or cleanup performed. [SHA-256 manifest](SHA256SUMS).
