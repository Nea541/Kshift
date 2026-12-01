---
slug: /evidence/work-list
title: Issue #227 Work List evidence
type: evidence
status: review
updated: "2026-12-01"
owner: "@wyz541"
keywords:
  - Work List
  - GitHub
  - sub-issue
  - SwiftUI
  - FFI
description: Records the shared Work Item projection, hierarchy, layouts, FFI mapping and macOS/iOS visual evidence for Issue #227.
---

# Issue #227 Work List evidence

## Scope

This evidence covers the shared Work Item presentation projection, native GitHub sub-issue and Kshift local parent/child distinction, dependency and relation separation, hierarchy and field grouping, List/Table/Board/Timeline layouts, Peek hand-off and the Swift/FFI projection wiring needed to consume #228's bounded GitHub objects.

Reading-state persistence and real SwiftUI scroll restoration are covered separately by [Issue #253 Work List restoration evidence](../work-list-restoration/README.md).

It does not implement the raw Source Reader (#229), GitHub writes (#230), or a Windows gpui Work List surface. The existing Windows planner remains unchanged; the new FFI projection is available for a Windows host follow-up.

## Implementation evidence

- `KshiftPresentation/WorkList` builds one provider-neutral Work Item projection consumed by every layout.
- Work List is mounted through the existing Workspace `ProjectTabBar -> ProjectTabSession -> AppModel -> PlannerView` path; no second workspace or tab model exists.
- iOS UI evidence verifies the `project-tabs` surface is present while Work List is active.
- `WorkItemHierarchyLink` distinguishes `native_sub_issue` from `local_parent_child`.
- `WorkItemLink` independently models `blocks`, `blocked_by` and `relates_to`.
- Hierarchy projection detects self-parent, multiple-parent, missing-target and cycle diagnostics; cycle nodes remain visible as roots.
- Parent status remains explicit while child progress is derived from descendants.
- List is the primary layout and supports expand/collapse, completion/blocking/overdue/Review/stale summaries and compact hierarchy cards.
- Table supports column configuration, bulk selection and field grouping.
- Work Board groups by status without changing the existing PeopleSchedule owner-column board.
- Timeline renders natural-date spans and Today, with missing-date items kept as rows.
- Saved views persist filter, grouping, sorting, layout, columns and expanded hierarchy per project.
- Each `ProjectTabSession` owns one `AppModel`; Work List state is retained on that model so switching project Tabs does not recreate or leak another project's Work List session.
- Peek shows Kshift-derived context only and exposes `KshiftOpenSourceRequest` through `kshiftOpenSourceAction` for #229.
- `TaskItem`, task commands and FFI command JSON now preserve `parent_task_id` and `dependency_task_ids`.
- `kshift_client_list_github_work_items` pages up to ten bounded GitHub projection pages and returns list metadata/freshness without raw Source Reader bodies.
- Capability `github.objects.list` records the read-only projection binding and maps it to the shared SwiftUI Work List consumer.
- `RustClient` maps Issue, PR, Discussion, Commit, Review and Check projections into Work Items and reconstructs native sub-issue links from `parent_external_object_id`.

## macOS visual evidence

| Layout | Screenshot | Metrics |
| --- | --- | --- |
| List hierarchy | ![macOS Work List](macos-work-list.png) | [JSON](macos-work-list.json) |
| List with Peek | ![macOS Work List Peek](macos-work-list-peek.png) | [JSON](macos-work-list-peek.json) |
| Table | ![macOS Work Table](macos-work-table.png) | [JSON](macos-work-table.json) |
| Status Board | ![macOS Work Board](macos-work-board.png) | [JSON](macos-work-board.json) |
| Timeline | ![macOS Work Timeline](macos-work-timeline.png) | [JSON](macos-work-timeline.json) |

All five macOS captures report `model_loaded=true`, `screenshot_error=null`. They use the deterministic `DemoKshiftClient` fixture with `KSHIFT_NOW=2026-12-01T00:00:00Z`.

## iOS compact evidence

| Scenario | Screenshot |
| --- | --- |
| Compact hierarchy cards | ![iOS Work List](ios-work-list.png) |
| Compact Peek sheet | ![iOS Work List Peek](ios-work-list-peek.png) |
| Status Board | ![iOS Work Board](ios-work-board.png) |
| Timeline | ![iOS Work Timeline](ios-work-timeline.png) |
| Table fallback to cards | ![iOS Work Table fallback](ios-work-table-compact.png) |

The iOS Work List UI test exercised hierarchy rendering, Peek opening/closing, Board, Timeline and compact Table fallback on iPhone 18 Pro, iOS 27.0.

## Automated checks

Executed in `/Users/wyz/repo/_worktrees/Kshift/issue-227-work-list` on 2026-12-01.

| Check | Actual result |
| --- | --- |
| `swift test` | Passed: 106 tests total across FFI/Core/Adapter suites, 3 skipped, 0 failures |
| Focused Work List tests | Passed: 12 Work List/projection tests |
| `xcodebuild ... Kshift-macOS build` | Passed |
| `xcodebuild ... Kshift-iOS test` Work List UI test | Passed: 1 test, 0 failures |
| `cargo test -p kshift-ffi --offline` | Passed: 13 tests |
| `cargo clippy -p kshift-ffi --all-targets --offline -- -D warnings` | Passed |
| `cargo fmt --all -- --check` | Passed |
| `./scripts/check-r0.sh` | Passed; Mermaid extraction skipped because `MERMAID_EXTRACTOR` is unset |
| `python3 scripts/check_spec_governance.py` | Passed: 8 Active Specs, 465 unique rule IDs/texts |
| `python3 scripts/check_docs.py` | Passed: 106 Markdown, 7 JSON, 103 unique slugs |
| `python3 scripts/audit_issue_relations.py --repo wyz541/Kshift --issue 227` | 0 errors, 0 warnings |
| `git diff --check` | Passed |

## Not run

- Windows gpui build and Windows screenshot: not run because this task was executed on macOS and the Windows host/view layer is not present in this worktree. The FFI projection path is implemented, but the Windows Work List surface remains a follow-up.
- Real GitHub App installation and live repository projection: not run because no live server endpoint, App installation credentials or user authorization sandbox were available. The Swift mapping is covered by a checked-in JSON fixture and the FFI conversion has a Rust unit test.
- Large-dataset profiling/soak: not run. The layouts use lazy containers, but no 10k+ Work Item benchmark was executed.
- iOS accessibility audit: attempted on the Work List flow, but XCTest returned `accessibilityAudit Code=-56 "Audit failed to complete in time"`. The passing UI test still verifies hierarchy labels, Peek content, all layouts and compact fallback; a dedicated accessibility evidence run remains open.

## Rollback

Remove the Work List mode entry and the new Work List files to restore the previous planner entry points. Keep the additive FFI function and task relation fields: they are backward-compatible and may be consumed independently. Do not remove persisted Work List preferences or downgrade bounded Task parent/dependency fields during rollback.
