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
description: Records real Windows 11 150% UI screenshots, Pinyin candidate display, keyboard search persistence and editable conflict evidence for Issue #196.
---

# Windows 11 150% Interactive Acceptance Evidence

## 结论

Valid Windows 11 evidence was captured at 150% scale / 144 DPI from the current PR artifact. The five 1280×800-DIP client screenshots, Microsoft Pinyin candidate window, physical-keyboard search persistence, and editable conflict/refresh draft preservation are present.

This does not establish full `UI-WIN-005` acceptance: selecting and committing a Pinyin candidate was not observed as a committed Chinese value, cancelling composition with Escape closed the task editor, and board drag plus dedicated table keyboard navigation were not completed.

## Environment

| Field | Observed value |
| --- | --- |
| Host | macOS 27.0.1 arm64 |
| Hypervisor | UTM / QEMU 10.0 ARM virtual machine |
| Guest | Windows 11 Pro ARM64, build 26300 |
| Resources | 4 vCPU, 8 GB RAM |
| Session | interactive console session 1, user `wyz` |
| Display | single `\\.\DISPLAY1`, 2048×1280 @ 64 Hz |
| Scale | 150% |
| DPI | 144 DPI |
| App | `windows-client-exe` artifact from Windows run 46830507622 |
| App SHA-256 | `52b97b53070535c3199f0d6ee7cc4c8bd2cff51f235f2ff65586761924f22970` |
| Commit | `4db69367c4e8e5ebea7f89a7904e7793bb2fba38` |
| Server | real TLS `kshift-server`, PostgreSQL 18.7 |
| Fixture | Alpha Project and Beta Project from `live_ui_fixture` |

## Five-view screenshot gate

All five primary-view PNG files are 1920×1200 pixels and were captured with `GetDpiForWindow=144`; therefore their client area is exactly 1280×800 DIPs. All interaction PNG files in this directory use the same window geometry and DPI.

- [schedule-150pct.png](schedule-150pct.png)
- [board-150pct.png](board-150pct.png)
- [calendar-150pct.png](calendar-150pct.png)
- [table-150pct.png](table-150pct.png)
- [editor-150pct.png](editor-150pct.png)

Machine-readable capture records: [capture-results.jsonl](capture-results.jsonl). Environment record: [environment.json](environment.json).

## Interaction evidence

### Microsoft Pinyin

[pinyin-candidate-desktop.png](pinyin-candidate-desktop.png) shows the real Microsoft Pinyin candidate window while editing the task title. `pinyin-candidate-meta.txt` records 144 DPI and interactive session 1.

**Partial/failure:** pressing Space or the first candidate number did not produce an observable committed Chinese title value; the title retained the Latin composition text. Pressing Escape while the editor was composing closed the editor through the application-level Escape shortcut. Candidate display is verified; commit and cancel semantics are not accepted.

### Physical keyboard and view state

Search was entered through physical key events. [search-board-keyboard.png](search-board-keyboard.png) shows `server` filtering the board to one matching task; [search-calendar-keyboard.png](search-calendar-keyboard.png) and [search-table-keyboard.png](search-table-keyboard.png) show the same search/filter state after switching views. Home, Shift+Right and Backspace were also exercised in the search field and changed `server` to `erver` while filtering remained active.

**Not run:** board drag and dedicated table keyboard navigation.

### Editable conflict and refresh

1. [conflict-draft.png](conflict-draft.png): Kshift Admin was toggled off, leaving Noah Li as the desired reassignment.
2. [conflict-save.png](conflict-save.png): save reports `版本冲突：未覆盖服务器数据。` and shows latest Revision 7 while preserving the draft.
3. [conflict-refreshed.png](conflict-refreshed.png): refresh reports `已刷新到 Revision 7 · Version 3；草稿已保留` and Noah Li remains selected.

These three screenshots were taken with the full Kshift window visible at 144 DPI.

## Remaining blockers

- Pinyin candidate selection/commit and cancellation behavior did not pass the interactive check above; tracked as #266.
- Board drag-and-drop and dedicated table keyboard navigation remain not run.
- Board drag and dedicated Table keyboard navigation remain not run.
- Manual full UI/UX acceptance remains incomplete.
- #196 and #197 remain Open / Blocked; `UI-WIN-005` is not fully accepted.
