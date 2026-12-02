---
slug: /evidence/windows-views/2026-12-03-utm-win11-macos-1359734
title: Native Schedule week and planner status parity retest on 1359734
type: evidence
status: active
updated: "2026-12-03"
owner: "@wyz541"
keywords:
  - Windows
  - macOS
  - schedule
  - daylight saving
  - status color
description: Same-TLS-fixture native week range, Havana rendering, and planner badge comparisons on 1359734.
---

# Native Schedule week and planner status parity retest on 1359734

**PASS for the validated week rules, Havana schedule rendering and scoped planner badges on `1359734`.** This is the exact earlier [#279](https://github.com/wyz541/Kshift/pull/279) candidate, not result evidence for the later candidate `ae2aae6` or for #196/#197 overall. Historical [Before on `ec9a47e`](../2026-12-03-utm-win11-macos-parity-ec9a47e/README.md) remains distinct.

## Provenance and controls

- Native Windows x86-64 Release runner checkout `135973462235e61b9b6a856ce5f47be52e193942`, [successful run 46977664584 / artifact 15660447195](https://github.com/wyz541/Kshift/actions/runs/46977664584/artifacts/15660447195). Downloaded ZIP SHA-256 `a1d448105cfbb2256c7c01e7ba59fe2f26d2c5bc7a8ba193682c4ebd3a193583` matches [artifact metadata](artifact.json); runner, host and guest EXE SHA-256 `c06aee7744415aca161c3898fcd3c0086b54372f46703777f9a967130bd0752a`. [Runner excerpt](runner-provenance.txt) follows the activation-manifest check.
- Windows 11 Pro ARM64 build 26300, UTM console session 1. The original Windows frames are full foreground clients at 1920×1200 px / 1280×800 DIPs, 150% / 144 DPI; each has a geometry/ownership JSON. No taskbar overlap; Windows activation watermark appears around the lower right in some frames without covering tested controls. Guest software pointer, not physical input.
- macOS arm64 Debug + FFI was built from the same source with Xcode 27.2 ([build facts and executable hashes](mac-build-facts.txt)); companion `.ax.txt` files are host AX snapshots. The app used system Gregorian first weekday: Monday initially, Sunday via temporary preference confirmed in a separate launch probe, original value restored. March anchors use fixed UTC instants `2026-03-08T05:30:00Z` and `2026-03-09T04:30:00Z`; Windows uses the corresponding date-only `--today` anchors, so Windows clock-to-civil-date conversion is not asserted by this run.
- Both clients read the same isolated TLS/PostgreSQL projects. The [read-only fixture inventory](fixture-readbacks.json) shows an R25 clone with fresh task IDs, original representative task values restored and `Spans boundary`/`Monday only` added, not a rollback or reuse of the mutated original Alpha project. Havana is a separate R1 project in `America/Havana`. UI actions in this run did not write task data.
- Windows effective first weekday was checked with a **fresh x64 probe in the same guest session**, not the launcher alone: [Monday `0`](ordinary-mon-15.meta.json), [Sunday `6` at Nov 15](ordinary-sun-15.meta.json) and [Nov 16](ordinary-sun-16.meta.json), [diagnostic probe source](nls.c). The [initial 06:07 frame](k196p279-ordinary-sun-15.png) shows Monday although the launcher reported Sunday. It did not have the fresh same-architecture startup probe. A subsequent controlled launch of the same EXE selected Sunday correctly. Both observations are retained; the cause of the initial disagreement is unresolved and an intermittent startup issue is not excluded. The probe does not instrument the application.

## Ordinary R25 Schedule

| First weekday | Anchor and baseline | Previous, next, Today |
| --- | --- | --- |
| Monday | Nov 15 → **11/09–11/15** [Win](k196p279-ordinary-mon-15-rerun.png) / [Mac](mac-mon-base.png) / [AX](mac-mon-base.ax.txt) | **11/02–11/08**, **11/16–11/22**, back to **11/09–11/15**. Win [previous](k196p279-mon15-prev.png) / [next](k196p279-mon15-next.png) / [Today](k196p279-mon15-today.png); Mac [previous](mac-mon-prev.png) / [next](mac-mon-next.png) / [Today](mac-mon-today.png). The 11/14–11/16 task clips to Sat–Sun, then Mon in next week. |
| Sunday | Nov 15 and Nov 16 both → **11/15–11/21** [Win 15](k196p279-ordinary-sun-15-rerun.png) / [Win 16](k196p279-ordinary-sun-16-retry.png) / [Mac 15](mac-sun-base.png) / [Mac 16](mac-sun16.png) | From Nov 15: **11/08–11/14**, **11/22–11/28**, back to **11/15–11/21**. Win [previous](k196p279-sun15-v2-prev.png) / [next](k196p279-sun15-v2-next.png) / [Today](k196p279-sun15-v2-today.png); Mac [previous](mac-sun-prev.png) / [next](mac-sun-next.png) / [Today](mac-sun-today.png). The task appears on prior Saturday and current Sun–Mon, not next week. |

## Havana midnight transition

With Sunday-first on both clients, **03/08 through 03/14** renders as seven columns at either anchor ([Win 8](k196p279-havana-sun-8.png), [Win 9](k196p279-havana-sun-9.png), [Mac 8](mac-havana8.png)/[AX](mac-havana8.ax.txt), [Mac 9](mac-havana9.png)/[AX](mac-havana9.ax.txt)). `Havana Saturday` occupies zero-based column **6**; `Havana cross-week` spans **0–6**, then **0–1** in the week of 03/15 ([Win 8→next](k196p279-havana8-next.png), [Win 9→next](k196p279-havana9-next.png), [Mac 8→next](mac-havana8-next.png), [Mac 9→next](mac-havana9-next.png)/[AX](mac-havana9-next.ax.txt)). The next week contains just that task. The macOS **week-bucket count for 03/15 = 1** is also covered by the independently rerun [shared fixture test](swift-bucket-test.txt), which passed; this is a schedule week bucket, **not** a claim about Calendar day counts.

## Badges, filter, sorting and editor

- Windows [Board](k196p279-ordinary-after-board.png), [Calendar](k196p279-ordinary-after-calendar.png), [Table](k196p279-ordinary-after-table.png): `受阻` keeps the round mark and text and uses amber `#FF9F0A`; `已完成` is green `#30D158`, and P2 is blue `#0066FF` in those captures. Matching fixture [Mac Board](mac-board.png)/[AX](mac-board.ax.txt), [Calendar](mac-calendar.png)/[AX](mac-calendar.ax.txt), [Table](mac-table.png)/[AX](mac-table.ax.txt). The macOS calendar day task details are available in its AX capture; data equivalence is not pixel equivalence. Editor control and Schedule bar colors are outside the badge scope.
- [Title sort on Windows](k196p279-ordinary-after-title-sort.png) and [Mac](mac-title-sort.png)/[AX](mac-title-sort.ax.txt) order the same titles: Alpha done → Alpha review → Different remote title… → Monday only → Spans boundary. [Windows](k196p279-controls-filter-applied.png) and [Mac](mac-blocked-filter.png)/[AX](mac-blocked-filter.ax.txt) Blocked filter retain Alpha review and Spans boundary. [Windows Editor](k196p279-controls-editor.png) and [Mac](mac-editor.png)/[AX](mac-editor.ax.txt) open the same Alpha review task without writing; status/assignee/description remain consistent. The independent #278 macOS editor capture/AX date question is not signed off by this evidence.

Not run: the subsequently published #279 artifact, a post-merge build, all DPI/locale/appearance combinations, physical input, or independent human UX. No merge or issue closure. [SHA-256 manifest](SHA256SUMS).
