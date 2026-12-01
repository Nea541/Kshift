---
slug: /evidence/windows-views/2026-12-01-github-windows-vm
title: Windows planner desktop capture on a GitHub-hosted VM
type: report
status: review
updated: "2026-12-01"
owner: "@wyz541"
keywords:
  - Windows
  - desktop evidence
  - gpui
  - DPI
description: Records the observed desktop capture and the outstanding manual Windows checks for Issue #196.
---

# Windows planner desktop capture on a GitHub-hosted VM

[Issue #196](https://github.com/wyz541/Kshift/issues/196) · [Draft PR #210](https://github.com/wyz541/Kshift/pull/210) · [Windows workflow run 46641432716](https://github.com/wyz541/Kshift/actions/runs/46641432716)

**Result:** Five genuine foreground-window captures verify the 1280×800 layout at 100%. **150% was not captured; `UI-WIN-005` remains incomplete.** This was an interactive GitHub-hosted VM, not a physical Windows PC or a Windows 11 desktop qualification.

## Measured environment

- Microsoft Virtual Machine, hypervisor detected; Windows Server 2025 Datacenter x64, build 26100. `windows-latest` resolved to `win25-vs2026`, image `20261123.321.1`.
- Test checkout `4e825a115ad48d59830d6e705ed9c59a5ba7146d` (`refs/pull/210/merge`), PR head `7306bdc9ee97da2765ec5ffab290fa8b6ffc4a4a`. App and snapshot SHA-256, process IDs, session, and each window's measurements are in [environment.json](environment.json).
- Interactive session 2 with an accessible input desktop. `ChangeDisplaySettings` moved the primary display from 1024×768 to **1440×900 at 64 Hz**, then restored 1024×768. Each foreground window measured **1296×839 frame pixels** and **1280×800 client pixels/DIPs**. All five app processes exited at code 0.
- The display mode query found no usable mode for the 1936×1216 capture target (1920×1200 client pixels plus margins). Windows Display Settings did not expose an identifiable Scale combo box to the automation. The monitor and app stayed at **100% / 96 DPI**; no actual 144 DPI observation was recorded.
- [Original Windows workflow artifact](https://github.com/wyz541/Kshift/actions/runs/46641432716/artifacts/15485574554). The archived PNGs, logs and JSON are byte-for-byte copies verified against the runner's [SHA256SUMS](SHA256SUMS). On macOS/Linux, run `tr -d '\r' < SHA256SUMS | shasum -a 256 -c` from this directory because the runner wrote the checksum list with Windows line endings.

## Screenshot inspection

All five PNGs are 1280×800 at 100% scaling. The checks below are visual inspection of static frames, not keyboard, pointer, or assistive technology tests.

| Screen | Observed |
| --- | --- |
| [Schedule](schedule-100pct.png) | The week header, assignee lanes and priority-colored bars are visible. Statistics for `Ava Wong` and `Unassigned` cross their lower dividers: [Bug #213](https://github.com/wyz541/Kshift/issues/213). |
| [Board](board-100pct.png) | Four assignee lanes, the dated toolbar, and the `Ship brief` card are visible. Its in-progress marker and P0 badge are distinct. |
| [Calendar](calendar-100pct.png) | The November month grid and selected November 25 detail are visible; the task and badges match the board. |
| [Table](table-100pct.png) | Eight task rows and the title/status/priority/assignee/date/version headers are visible. Sort and filter controls are present but were not manually operated. |
| [Read-only editor](editor-100pct.png) | The `Ship brief` panel and read-only notice are visible. Does not exercise editable or conflict state. |

## Capture protocol

- Use the read-only `Launch Room` snapshot and `--today 2026-11-25`. Open schedule, board, calendar and table individually. The editor shot opens `Ship brief` read-only from the same fixture.
- Wait for the startup/render log and visible foreground window. Measure the client's physical size and `GetDpiForWindow`. Use `CopyFromScreen` for the client area, without post-resizing the PNG. Exclude non-client window chrome.
- 1280×800 layout means 1280×800 device-independent pixels (DIPs). At 100%, that is 1280×800 physical pixels; at 150%, it is 1920×1200 physical pixels. Qualifying 150% evidence requires both monitor scale 150% and window DPI 144. A fitted capture smaller than the requested layout is partial evidence only.
- To reproduce the 100% baseline with the hardened collector, start at 100% on a single active display (disable extended or mirrored outputs) and run `pwsh ./scripts/capture-windows-desktop-evidence.ps1 -EvidenceDir <new-directory>`. It binds the original GDI device name, CCD source/target identity, and monitor device path. It applies any temporary resolution through `ChangeDisplaySettingsEx` to that device only. If the original display disappears or changes identity, the collector stops writing display settings and cannot mark restoration verified, even if the replacement has the same mode or GDI name. The collector requires all five 100% frames with exact geometry and clean app exits. Any restoration failure exits nonzero after saving the report and hashes. Check `boundDisplay`, `baseline`, and `displayRestoration` in a new run’s `environment.json` (these fields are not in the historical JSON in this directory).
- `-Request150Percent` records an optional attempt in `optional150`: if no suitable mode is available, the collector skips any scale operation; when a scale change would be needed, it refuses to use the generic Settings control because it cannot bind it to the original display. For 150% acceptance, set the scale manually and capture separate evidence.

## Evidence checklist

| Check | Result |
| --- | --- |
| `UI-WIN-001`: information hierarchy, colors and behavior | **Partial.** The four static layouts and status/priority colors above are visible. The [archived macOS board](../../macos-board.png) gives a structural comparison for assignee lanes, but has a different date/revision. Same-fixture macOS/Windows comparison and interaction parity were not run manually. Schedule overlap tracked in #213. |
| `UI-WIN-002`: solid and high-contrast content, no faux glass | **Observed in VM frames:** solid dark surfaces, discernible text and badges, no visible glass effect. No quantitative contrast measurement or alternate theme check. |
| `UI-WIN-003`: common FFI projection and task semantics | **Automated Windows checks passed:** planner 25, FFI 10, gpui 6 tests. The TLS fixture save committed revision 2; the conflict smoke reported revision/version 2 and `draft_preserved=true`. Static frames alone do not verify the FFI boundary. |
| `UI-WIN-004`: allowed platform differences | **Partial.** Chinese and Latin text rendered in the VM; the cropped client-area images do not show native chrome, menus or file dialogs. Cross-platform behavior review not run. |
| `UI-WIN-005`: 1280×800 layout and 150% scale | **1280×800 layout captured at 100%. 150% not run** (no confirmed 144 DPI session/window). |
| Before/After of board, calendar and table | **No Windows Before counterpart:** the three views did not exist at [the parent of #195's delivery](https://github.com/wyz541/Kshift/commit/5604ac74ed2e10afe0cda88b6cccbc5e24093bea). [PR #204](https://github.com/wyz541/Kshift/pull/204) introduced them. This capture PR does not change product UI. |
| Scroll, search/filter persistence, view switching, board drag, table navigation | **Manual check not run.** Startup frames do not prove interaction behavior. |
| Microsoft Pinyin candidate selection, commit/cancellation, and physical keyboard (`#204` review) | **Not run.** Programmatic input callbacks do not qualify. |
| Editable conflict dialog and refresh preserving reassignment intent | **Visual/manual checks not run.** Distinct from the TLS fixture smoke and gpui interaction tests. |
| Signature / Stable release | Out of scope. |

To finish: use an interactive Windows 11 x64 session with a display such as 2560×1440. Set Windows Display Settings to 150% and capture manually, recording the device, build, scale and geometry. Verify 144 window DPI and 1920×1200 PNGs for the 1280×800 logical layout. Separately exercise the editable conflict, actual Microsoft Pinyin candidate UI, and physical keys; record the results without substituting the automated smoke.
