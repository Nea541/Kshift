---
slug: /evidence/windows-views/2026-12-03-utm-win11-macos-parity-ec9a47e
title: Windows and macOS same-fixture planner review
status: active
type: evidence
updated: "2026-12-03"
owner: "@wyz541"
keywords:
  - Windows
  - macOS
  - planner parity
  - concurrent Board reassignment
description: Compares five live planner surfaces and records Windows keyboard persistence and Board conflict recovery on ec9a47e.
---

# Windows and macOS same-fixture planner review

**Windows search/filter persistence and concurrent Board reassignment passed on the tested `ec9a47e` Release. Cross-platform visual and accessibility parity is partial, not signed off.** The five-surface comparison is an agent review, not an independent human or physical-device sign-off.

## Environment and method

- Windows candidate `ec9a47e4e195056a5accb068c0d657c427e2e77d`, [run 46951607480 / artifact 15644438400](https://github.com/wyz541/Kshift/actions/runs/46951607480/artifacts/15644438400), x86-64 MSVC Release with Common Controls v6. Runner, host and guest EXE SHA-256 `146fdabfad035a983982c60863c0e5e7332c7eb44c5626d92d49097b8e7780d9`. [Artifact and manifest evidence](../2026-12-03-utm-win11-conflict-wrap-ec9a47e/README.md), [guest launch](guest.meta.json).
- Windows 11 Pro ARM64 build 26300, UTM interactive session 1. Original foreground client PNGs measure 1920×1200 px / 1280×800 DIPs / 150% / 144 DPI. They show no taskbar; the guest's Windows activation watermark is visible at the lower right on these frames and is not application chrome. Frame JSON records the client box, work area and foreground/point ownership. Pointer events used guest Win32 `SendInput`; key events used host Computer Use through the captured UTM console. Not a human keyboard/mouse. The UTM accessibility tree exposes the console container, not guest app controls; Windows app AX/UIA was not captured here.
- macOS 27.0.1 arm64 Debug with Rust FFI, built through Xcode from evidence branch `697ecbf`; Git comparison against the Windows candidate showed no macOS/FFI build-input differences (only the Windows GPUI code/test). [Build and EXE/dylib hashes](macos-build-provenance.txt). Native-window captures are 2360×1600 px and preserve native chrome; `.ax.txt` files are raw macOS Computer Use trees. This is not a pixel-equivalence check or a 150% macOS scaling test.
- Same isolated PostgreSQL 18.7 / real TLS Alpha Project, **Revision 25**, same task IDs and selected date **2026-11-15** (macOS date aligned via Previous Day). Surface comparisons preceded Board mutations; later macOS filter/sort observations still show its retained Revision 25 snapshot. Both clients display the same seeded Admin/Noah members and common tasks, not copied demo data.

## Five-surface comparison (UI-WIN-001–004)

| Surface | Win / macOS | Match and observable differences |
| --- | --- | --- |
| Schedule | [Win](parity276-schedule.png) / [Mac](mac-schedule.png) · [AX](mac-schedule.ax.txt) | Same task/member mapping on Nov 15: Admin completed `Alpha done task` (P3), Noah blocked `Alpha review task` (P2). Windows week is Nov 9–15 (Monday first); macOS shows Nov 15–21 (Sunday first), with week/month, density and settings controls. Narrow Windows pills truncate both titles; Mac AX exposes full task names. Week-start behavior is a parity difference; this run does not isolate locale preferences from code. |
| Board | [Win](parity276-board.png) / [Mac](mac-board.png) · [AX](mac-board.ax.txt) | Same Admin/Noah/Unassigned columns, counts 1/1/0, and card/status/owner mappings. Mac has a sidebar/toolbar, summary metrics, richer cards and per-column add affordances; Windows uses compact cards with explicit P labels and flat solid surfaces. |
| Calendar | [Win](parity276-calendar.png) / [Mac](mac-calendar.png) · [AX](mac-calendar.ax.txt) | Same November day 15 and two tasks in order: review then done. Windows exposes the day list below the grid; macOS day-task AX exposes both items, but the task panel is outside the shown grid portion of the native window capture. |
| Table | [Win](parity276-table.png) / [Mac](mac-table.png) · [AX](mac-table.ax.txt) | Same three records and default order, corresponding status, priority, owner, displayed dates and versions where visible. Both Title sorts give `Alpha done task` → `Alpha review task` → `Different remote title…`: [Win](parity276-title-sort.png), [Mac](mac-title-sort.png) and [AX](mac-title-sort.ax.txt). Windows has a dedicated version column; Mac AX exposes version even when beyond the captured horizontal viewport. Long text truncates in both; the narrow Windows owner text visually crowds the date in row three. |
| Editor | [Win](parity276-filtered-enter.png) / [Mac](mac-editor.png) · [AX](mac-editor.ax.txt) | Same `Alpha review task`, description, blocked status, medium/P2 and Noah. Windows shows one planned-date field and raw Markdown; macOS offers start/due, Markdown source/preview and tags. Visible Mac due and the underlying Table are Nov 15, but the date picker AX string reports Nov 14; the selected native-window image also crops the left portion of the editor panel. AX supplies values omitted by the capture, not proof the panel is unclipped or that the AX date matches. |

Windows uses plain solid surfaces in the captured dark configuration; no simulated glass was visible. Shared task semantics are supported by this sample and same-fixture results, not exhaustive FFI/capability coverage. `受阻` appears red on Windows and amber on macOS in the sampled surfaces, while completed is green and the P2/medium priority is blue. Do not claim verified visual parity or decide that observed differences are approved exceptions solely from this run.

## Windows host-key search persistence — PASS for the tested path

After resetting guest capture, individually sent `r e v i e w`; Microsoft Pinyin offered `review` and Space committed it. The [Board result](parity276-review-committed.png) shows only `Alpha review task`. Selected the `受阻` filter by guest pointer, and switched using the view buttons (guest pointer): [Board](parity276-blocked-filter.png) → [Calendar](parity276-filtered-calendar.png) → [Table](parity276-filtered-table.png). Both query and status remained applied; Calendar lists one task and Table contains exactly the matching row. With the filter panel closed, host Tab, Tab, Down left the [gold focus ring](parity276-filtered-row-focus.png) on the sole matching row; Return [opened the same task editor](parity276-filtered-enter.png), Escape closed it without saving. This does not claim two-row direction movement in this one-result filter; the earlier [multi-row test](../2026-12-03-utm-win11-integrated-829d212/README.md) covers that separately. On macOS, [the same query plus Blocked](mac-filtered.png) ([AX](mac-filtered.ax.txt)) returned the same task. Other filter combinations and sorts were not run in this comparison.

## Concurrent Board reassignment — PASS for disjoint fields

1. Windows Board still at [R25](parity276-drag-board-before.png); [read-only DB](drag-db-before.json) shows `Alpha review task` v1 assigned to Noah with its original description. A separate host CLI client changed **only** its description over real TLS using R25/v1. [Receipt](drag-remote-command.json) and [readback](drag-db-remote.json) show R26/v2; the Windows client was not refreshed.
2. Dragged the task from Noah to Admin via [guest pointer trace](concurrent-drag-verified.pointer.json), down and eight held moves from screen `(870,515)` to `(505,447)` before up. The [drag preview and destination](concurrent-drag-verified-over-target.png) were visible. An earlier release below the lane and a click-only trial did not submit, and are not counted as conflict attempts. The valid drop [opened the conflict editor](parity276-dispatch-conflict.png) with Admin selected in the draft and the stale-save message visible. The [DB fence](drag-db-fence.json) is byte-identical to the R26/v2 result: no stale reassignment or description loss.
3. The [refresh click](drag-refresh.pointer.json) showed [R26/v2, Admin still selected and the independent description visible](parity276-drag-refreshed.png). Host Ctrl+S [completed the reassignment](parity276-drag-retry.png). A PostgreSQL `BEGIN READ ONLY` [readback](drag-db-retry.json) confirms R27/v3, Admin alone, remote description preserved, and unchanged title and date fields. Wire patch fields and two conflicting changes to the *same* assignee set were not tested in this Board trial.

**Recommendation:** accept the two scoped functional checks as evidence, but do not grant #196/#197 overall PASS merely because #276 merges. This evidence is pinned to `ec9a47e`; subsequent candidate and actual post-merge artifacts are distinct. Human cross-platform sign-off, physical keyboard/mouse, light/dark comparison, large text, localization, and the observed date/visual parity differences remain open. No merge, closure or cleanup performed. [SHA-256 manifest](SHA256SUMS).
