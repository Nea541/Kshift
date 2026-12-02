---
slug: /evidence/windows-views/2026-12-02-utm-win11-150
title: Windows 11 150% Interactive Environment Evidence
type: evidence
status: blocked
updated: "2026-12-02"
owner: "@wyz541"
keywords:
  - Windows
  - 150%
  - 144 DPI
  - UTM
  - QEMU
  - UI-WIN-005
description: Records the verified Windows 11 150%/144 DPI environment and the exact remaining blockers for Issue #196; it does not claim UI-WIN-005 acceptance.
---

# Windows 11 150% Interactive Environment Evidence

## 结论

This directory records a real interactive Windows VM at **150% scale / 144 DPI** and its successful network reachability to a real Kshift TLS server. It is **not** final `UI-WIN-005` acceptance evidence: the five 150% UI screenshots, Microsoft Pinyin candidate window, physical-keyboard workflow, editable conflict, refresh/reassignment-intent retention, and manual UX review were not completed before the current time-box expired.

## Environment

| Field | Observed value |
| --- | --- |
| Host | macOS 27.0.1 arm64 |
| Hypervisor | UTM, QEMU 10.0 ARM virtual machine |
| Guest | Microsoft Windows 11 Pro, build 26300, ARM64 |
| Resources | 4 vCPU, 8 GB RAM |
| Interactive session | console session 1, user `wyz` |
| Active displays | one `\\.\DISPLAY1` |
| Physical display mode | 2048×1280 @ 64 Hz |
| System scale | 150% |
| Measured DPI | 144 DPI |
| Registry proof | `AppliedDPI=144`, scale `DpiValue=2` |
| Server | real TLS `kshift-server` on PostgreSQL 18.7 |
| Server fixture | Alpha Project revision 5 and Beta Project revision 3 |
| VM → server network | `192.168.64.1:18443`, TCP test succeeded |

Raw environment output is in [display-dpi.json](display-dpi.json), the real-server seed summary is in [real-server-fixture.json](real-server-fixture.json), and the VM-side port probe is in [server-network-probe.txt](server-network-probe.txt).

## Reproducible setup

1. Start the UTM Windows 11 ARM64 VM and sign in to the interactive console session.
2. Disable UTM automatic display resize and enable Retina Mode in the VM Display settings.
3. In the interactive Windows session, select a physical mode of at least 2048×1280.
4. Set the monitor scale to 150% and restart the interactive session.
5. Confirm `GetDpiForSystem()` returns 144 in a Per-Monitor V2-aware process, while the physical display remains 2048×1280.
6. Start a real TLS `kshift-server` backed by PostgreSQL 18.x, seed the fixture, and verify the guest can reach the host listener.

The exact display query and server setup are not product code. Secrets are intentionally not included.

## Remaining blockers

- The current Windows CI build of `kshift-windows-gpui.exe` had not produced the `windows-client-exe` artifact when the timebox expired. Without a current-commit executable, no UI process or screenshot can be attributed to this environment.
- No 150% screenshot is claimed. The previously archived 1280×800 / 96 DPI images are not substitutes.
- Not run: Microsoft Pinyin real candidate window, physical-keyboard search/selection/editing/board drag/table navigation, editable conflict, refresh after conflict preserving reassignment intent, and manual UI/UX review.

## References

- Issue #196: https://github.com/wyz541/Kshift/issues/196
- Acceptance #197: https://github.com/wyz541/Kshift/issues/197
- Draft evidence-enabling PR #263: https://github.com/wyz541/Kshift/pull/263
