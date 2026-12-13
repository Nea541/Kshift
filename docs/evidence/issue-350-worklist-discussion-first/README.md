---
slug: /evidence/issue-350-worklist-discussion-first
title: Issue 350 Discussion-first Work List evidence
type: report
status: active
updated: "2026-12-10"
keywords:
  - Work List
  - Discussion
  - delivery pipeline
  - macOS
  - visual acceptance
  - Issue 350
description: 记录 Work List 的 Discussion-first 重构、侧边栏和详情区边界修复以及流水线链路详情验收。
---

# Issue 350 Discussion-first Work List evidence

## User-visible problem

Using the locally imported `wyz541/Kshift` repository exposed four UX problems:

1. Check and PR execution facts dominated the default Work List, hiding the four Discussion demand tickets.
2. The selected item opened a fixed-width generic Peek instead of the delivery pipeline chain.
3. The split detail pane squeezed the list and hid item titles; details needed to open independently.
4. Project tabs and the GitHub freshness banner crossed the sidebar boundary.

## Implemented behavior

- Fresh Work Lists use a `需求单` source scope containing Discussions only.
- `全部事项` exposes Issue, PR, Check, Commit and other facts for existing source filters and grouping.
- Discussion rows render as the primary demand surface: orange demand anchor, two-line title, `需求单 #N`, review state, ownership and freshness are visible without competing execution-fact columns.
- The interaction demo supplies information hierarchy and layout only. The implementation uses native macOS SwiftUI controls and materials: the presentation segmented control now occupies the leading title position, ordinary actions use native glass/icon controls, and the single primary `新建` action stays at the trailing edge.
- The duplicate Work List title and explanatory subtitle are removed. At regular width the Work List toolbar is one row; below 900pt it falls back to at most two rows instead of clipping controls.
- Result count, completion progress and completed/review/blocked counts moved to a compact Finder-style bottom status bar. Sync time and Revision are not repeated in the Work List toolbar.
- Selecting a Discussion, Issue or PR opens an independent Peek dialog with `交付链路` selected by default; the Work List remains full-width and keeps its current layout density.
- `交付链路` renders two connected, horizontally scrollable rails: a macro stage path and a detailed verification-step path, with completed/current/blocked/waiting states and a legend.
- The wide detail dialog uses the demo-inspired main-column + status-aside layout: blockers, filters and rule matrix on the left; next conditions, facts/graph and identity on the right. Narrow widths fall back to one column.
- The top summary is action-oriented: compliance state, current stage, flow status, next action, blocker/risk/pending-condition counts; backend revision, template and ruleset identities are collapsed under `技术信息`.
- `需要先解决` prioritizes the exact blocker rules and next actions before the detailed verification matrix.
- `事项详情` preserves the generic summary, relations, source and actions.
- The macOS Peek dialog opens at a readable 960×720pt minimum/ideal size instead of sharing width with the Work List.
- The macOS sidebar spans the full workspace height; project tabs and GitHub status are owned by the detail column.
- Shared Work List labels use Chinese product language (`已过期`, `评审中`, `最新`) while keeping raw provider values available in technical/evidence sections.

## Screenshots

| Before | After |
| --- | --- |
| [Mixed execution-fact list](before-worklist-mixed.png) | [Discussion-first demand list](after-demand-list.png) |
| [Cross-column tab and banner boundary](before-boundary.png) | [Independent delivery-chain dialog](after-detail-dialog.png) |
|  | [All facts remain filterable/grouped through `全部事项`](after-all-scope.png) |

### Mode-first toolbar refinement

| Regular width — 1280×800 | Narrow fallback — 940×620 |
| --- | --- |
| [One-row toolbar with view modes in the title position](after-mode-first-toolbar.png) | [Two-row fallback without clipped controls](after-narrow-mode-first-toolbar.png) |

The mode-first screenshots use the bundled `DemoKshiftClient` fixture so the toolbar hierarchy can be reviewed without provider authorization. They validate native layout and visual structure, not GitHub facts. The earlier Discussion/pipeline captures above continue to use the local imported snapshot.

The earlier screenshots use the local PostgreSQL snapshot containing the real imported `wyz541/Kshift` repository. The snapshot is stale; the UI correctly preserves `已过期` and does not present it as fresh.

## Actual results

| Check | Result | Evidence |
| --- | --- | --- |
| Swift build | PASS | `swift build` |
| Work Item projection tests | PASS — 8 tests | `workitem-projection-tests.txt` |
| Work List session tests | PASS — 9 tests | `worklist-session-tests.txt` |
| Delivery pipeline tests | PASS — 16 tests, 1 visual test skipped without `KSHIFT_PIPELINE_VISUAL_DIR` | `delivery-pipeline-tests.txt` |
| Full Swift test suite | PASS — XCTest and Swift Testing suites | `swift-tests.txt` |
| macOS Debug build | PASS | `macos-build.txt` |
| R0 governance and UI boundary checks | PASS | `r0.txt` |
| Local live import visual run | PASS — `wyz541/Kshift`, 4 Discussion demand tickets, connected stage/step paths and blocker actions visible | earlier screenshots above |
| Mode-first toolbar visual run | PASS — no Work List title, view modes at leading edge, one-row regular toolbar, trailing `新建`, bottom status bar | `after-mode-first-toolbar.png` |
| Narrow toolbar fallback | PASS — controls remain visible in two rows at 940×620 | `after-narrow-mode-first-toolbar.png` |

## Not run in this evidence pass

- The environment-gated native pipeline capture suite was not run because `KSHIFT_PIPELINE_VISUAL_DIR` was not set.
- Real GitHub reconcile was not run for the mode-first toolbar capture. The local provider binding was unauthorized during that pass, so the bundled DemoKshiftClient fixture was used for layout-only visual review.
- Full repository CI and final acceptance belong to the PR and #334 follow-up.

## Integrity

The `SHA256SUMS` manifest covers every artifact in this directory.

```bash
(cd docs/evidence/issue-350-worklist-discussion-first && shasum -a 256 -c SHA256SUMS)
```
