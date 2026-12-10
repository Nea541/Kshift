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
3. The fixed 350pt detail pane squeezed the list and hid item titles.
4. Project tabs and the GitHub freshness banner crossed the sidebar boundary.

## Implemented behavior

- Fresh Work Lists use a `需求单` source scope containing Discussions only.
- `全部事项` exposes Issue, PR, Check, Commit and other facts for existing source filters and grouping.
- Discussion rows carry a visible `需求单` badge and demand-tinted background.
- Selecting a Discussion, Issue or PR opens the delivery pipeline by default in the right pane.
- The pipeline pane defaults to `流水线`; `事项详情` preserves the generic summary, relations, source and actions.
- The detail pane is resizable with a readable 440–720pt range, and the list switches to compact rows while the pane is open.
- The macOS sidebar spans the full workspace height; project tabs and GitHub status are owned by the detail column.

## Screenshots

| Before | After |
| --- | --- |
| [Mixed execution-fact list](before-worklist-mixed.png) | [Discussion-first pipeline detail](after-demand-pipeline.png) |
| [Cross-column tab and banner boundary](before-boundary.png) | [Sidebar/detail boundary](after-demand-pipeline.png) |
|  | [All facts remain filterable/grouped through `全部事项`](after-all-scope.png) |

The screenshots use the local PostgreSQL snapshot containing the real imported `wyz541/Kshift` repository. The snapshot is stale; the UI correctly preserves the stale badge and does not present it as fresh.

## Actual results

| Check | Result | Evidence |
| --- | --- | --- |
| Swift build | PASS | `swift build` |
| Work Item projection tests | PASS — 8 tests | `workitem-projection-tests.log` |
| Work List session tests | PASS — 9 tests | `worklist-session-tests.log` |
| Delivery pipeline tests | PASS — 16 tests, 1 visual test skipped without `KSHIFT_PIPELINE_VISUAL_DIR` | `delivery-pipeline-tests.log` |
| Full Swift test suite | PASS — all XCTest and Swift Testing suites | `swift-tests.log` |
| macOS Debug build | PASS | `make mac-build` |
| R0 governance and UI boundary checks | PASS | terminal output, 556 unique rules, 69 capabilities / 47 RPCs |
| Local live import visual run | PASS — `wyz541/Kshift`, 4 Discussion demand tickets, pipeline visible | screenshots above |

## Not run in this evidence pass

- The environment-gated native pipeline capture suite was not run because `KSHIFT_PIPELINE_VISUAL_DIR` was not set.
- Real GitHub reconcile was not required for this visual pass; the local imported snapshot remained stale and was rendered as stale.
- Full repository CI and final acceptance belong to the PR and #334 follow-up.

## Integrity

The `SHA256SUMS` manifest covers every artifact in this directory.

```bash
(cd docs/evidence/issue-350-worklist-discussion-first && shasum -a 256 -c SHA256SUMS)
```
