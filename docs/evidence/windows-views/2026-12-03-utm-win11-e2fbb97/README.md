---
slug: /evidence/windows-views/2026-12-03-utm-win11-e2fbb97
title: Windows native Schedule restart and planner badge retest
status: active
type: evidence
updated: "2026-12-03"
owner: "@wyz541"
keywords:
  - Windows
  - NLS
  - schedule
  - parity
description: Verifies exact e2fbb97 Windows restart traces, schedule rendering, planner badges, and no-write readbacks.
---

# Windows native Schedule restart and planner badge retest

**PASS for the #277 scope on exact `e2fbb97`.** The fresh Windows application processes agreed with an independent x64 probe on the effective first weekday, and the native viewport showed the matching ranges. Havana and the scoped color/control checks passed. This does not certify #196/#197, a different PR head, or a post-merge build.

## Exact build and environment

- [#279](https://github.com/wyz541/Kshift/pull/279), runner checkout `e2fbb97f303415fd2e01fbdee52601b8a67b466c`, [successful Windows run 46988314105 / artifact 15662119832](https://github.com/wyz541/Kshift/actions/runs/46988314105/artifacts/15662119832). ZIP SHA-256 `df4a8bd7895c92faf68ef3c5ed4c044d2520b3bf01714d4a9188331e557bffb4` equals the [artifact digest](artifact.json). Windows x86-64 MSVC Release EXE SHA-256 `ee0c37c582545c4236660fb3136821c050b8795f423eb810aff92cad47ae6bac` matches the [runner](runner-provenance.txt), independently downloaded host EXE, and guest. Runner verified its embedded Common Controls v6 manifest.
- UTM Windows 11 Pro ARM64 build 26300, zh-CN user, session 1, 2560×1440 display / 2560×1368 work area. Client PNGs are original 1920×1200, 1280×800 DIPs at 150% / 144 DPI. Frame JSON verifies foreground, client ownership and geometry. No taskbar overlap; some frames show the guest OS activation watermark away from the checked controls. Navigation and editor/filter spot checks used guest Win32 software pointer input, not a physical device.
- Real isolated TLS/PG 18.7 projects: R25 parity fixture clone and R1 `America/Havana`, identical to the earlier [paired macOS/Windows candidate evidence and fixture](../2026-12-03-utm-win11-macos-1359734/README.md). UI date anchors came from `--today`; the Windows runtime clock-to-local-date conversion is not asserted. No macOS rebuild or UI recapture in this run; the product macOS source was unchanged between the two candidates.
- The fresh architecture-matched [x64 C probe](nls.c) passes a true `NULL` to `GetLocaleInfoEx`; the controlling launcher sets the user override, verifies it via the fresh probe, waits for the product's startup render, restores the prior setting and verifies restoration via another probe. No PowerShell `$null` string marshaling is used for readback. `KSHIFT_SCHEDULE_TRACE=1` yielded only the two archived schedule lines per case from the **same application process**; startup PID matches guest process metadata. This trace logs initial render; button navigation is evidenced separately by PNGs.

## Schedule startup and navigation

| Case | Native outcome |
| --- | --- |
| NLS Monday `0`, Nov 15 | Fresh PID 2080 [trace](ordinary-mon-15.trace.txt), [guest facts](ordinary-mon-15.meta.json): **11/09–11/15**; [Previous](k196e2-mon-prev.png) **11/02–11/08**, [Next](k196e2-mon-next.png) **11/16–11/22**, [Today](k196e2-mon-today.png) back to **11/09–11/15**. The Nov 14–16 task is clipped at the boundary. |
| Restore Sunday `6`, restart Nov 15 | Fresh PID 1872 [trace](ordinary-sun-15.trace.txt), [guest facts](ordinary-sun-15.meta.json), [client](k196e2-sun15-final.png): **11/15–11/21**; [Previous](k196e2-sun-prev.png) **11/08–11/14**, [Next](k196e2-sun-next.png) **11/22–11/28**, [Today](k196e2-sun-today.png) back to **11/15–11/21**. The cross-week task appears in previous Saturday and current Sun–Mon, not next week. |
| Return to Monday `0`, restart Nov 16 | Fresh PID 4936 [trace](ordinary-mon-16.trace.txt), [guest facts](ordinary-mon-16.meta.json), [client](k196e2-ordinary-mon-16.png): **11/16–11/22**. This completes the Windows `0 → 6 → 0` ordinary-fixture restart sequence; the guest preference was restored to `6`. |
| Havana March 8 and 9, Sunday `6` | New PIDs 4180 and 5912 ([March 8 trace](havana-sun-8.trace.txt), [March 9 trace](havana-sun-9.trace.txt)). Both [March 8](k196e2-havana-sun-8.png) and [March 9](k196e2-havana-sun-9.png) contain seven **03/08–03/14** columns. `Havana Saturday` occupies zero-based column **6**; the cross-week task occupies **0–6**. [Next from March 8](k196e2-havana-sun-8-next.png) and [March 9](k196e2-havana-sun-9-next.png) render **03/15–03/21**, with the cross-week task at **0–1** and no Saturday-only task. One task in the week beginning March 15, not a Calendar day-count claim. |

For **Before**, see the [original mismatched week/status comparison](../2026-12-03-utm-win11-macos-parity-ec9a47e/README.md) and the [separate earlier contradictory startup](../2026-12-03-utm-win11-macos-1359734/k196p279-ordinary-sun-15.png). That earlier process did not have this same-process trace; its root cause remains unproven. No mismatch was observed in these five fresh startups.

## Status and read-only controls

- [Board](k196e2-board.png), [Calendar](k196e2-calendar.png) and [Table](k196e2-table.png) show amber `#FF9F0A` for Blocked, retaining round indicator and label, green `#30D158` for Completed, and blue `#0066FF` for P2. The status colors apply to these planner badges, not to every Editor or Schedule control.
- [Title sort](k196e2-title-sort.png) gives `Alpha done task` → `Alpha review task` → `Different remote title…` → `Monday only` → `Spans boundary`. [Blocked filter](k196e2-blocked.png) keeps Alpha review and Spans boundary. The [editor](k196e2-editor.png) opens the correct Alpha review task and is exited without saving. The [paired macOS screenshots and AX](../2026-12-03-utm-win11-macos-1359734/README.md#badges-filter-sorting-and-editor) remain tied to their actual build.
- PostgreSQL `BEGIN READ ONLY` [before](db-before.json) and [after](db-after.json) outputs are byte-identical, including project revisions, task versions and sampled fields. The run did not submit a write or inspect wire patch fields.

[SHA-256 manifest](SHA256SUMS). Physical input, human sign-off, other locale/DPI matrices, and the post-merge product were not run. #278 is separate. No merge, issue closure, or cleanup was performed.
