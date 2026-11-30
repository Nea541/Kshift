---
slug: /evidence/ios-commercial-visual-maturity
title: iOS commercial visual maturity evidence
type: report
status: active
updated: "2026-11-30"
owner: "@wyz541"
keywords:
  - iOS
  - People Schedule
  - visual maturity
  - layout
  - accessibility
description: Records Before and After evidence for the compact iOS People Schedule date-control cleanup and the single-row toolbar with week strip.
---

# iOS commercial visual maturity evidence

## People Schedule date-control cleanup

The compact iOS People Schedule operation bar no longer displays the duplicate schedule date range. The global planner header keeps the selected date, and the schedule grid keeps its date columns. The operation bar keeps task and people counts plus navigation and utility controls.

| File | Environment | SHA-256 |
| --- | --- | --- |
| `people-schedule-before-date-cleanup-2026-11-18.png` | iPhone 18 Pro Simulator; Demo data; previous layout | `f8d358abf53ea3a7583797e08a5e463a7faf534355643ba1ad270bcf999fbdd1` |
| `people-schedule-after-date-cleanup-2026-11-18.png` | iPhone 18 Pro Simulator; Demo data; updated layout | `2eb73935ccb6a75d0a65c763b4c4aada4d95988dd2b8b4fb271c47bc363649ab` |

## Verification

- macOS Debug build: passed.
- iPhone 18 Pro Simulator focused tests: passed.
- `testPeopleScheduleIsDefaultViewAndCoreControlsWork`: passed.
- `testAccessibilityTextSizeKeepsCoreActionsAvailable`: passed.
- `testCoreActionsMeetMinimumTouchTargets`: passed.

## People Schedule single-row toolbar and week strip

The compact iOS People Schedule hides the empty navigation bar and uses one schedule toolbar row. The row keeps period navigation, sort and filter visible; period, refresh and layout settings move into the overflow menu. A week strip lists the weeks that have tasks, plus the current and selected weeks. Tapping a week chip shows that week. The task count moves into the content area and counts only tasks in the shown period.

| File | Environment | SHA-256 |
| --- | --- | --- |
| `people-schedule-after-date-cleanup-2026-11-18.png` | Before. iPhone 18 Pro Simulator; Demo data; layout on `main` after #106 | `2eb73935ccb6a75d0a65c763b4c4aada4d95988dd2b8b4fb271c47bc363649ab` |
| `people-schedule-after-week-strip-2026-11-19.png` | After. iPhone 18 Pro Simulator; iOS 27.0; portrait; Demo data; Large text; Light Mode | `7747ac036b35d3462016b8f8f0913835f5d107c4c783fc42c4c78fd56c37e739` |

### Verification

- macOS Debug build: passed.
- `swift test --filter PeopleScheduleTests`: passed, including `testWeekBucketsCountCrossWeekTasksAndKeepIncludedEmptyWeeks`.
- iPhone 18 Pro Simulator full iOS suite: 21 passed, 1 skipped (live E2E), 1 failed. The failure is `testAccessibilityAudit` on the Board task note `## 发布准备`; it fails identically on `main` before this change.
- `testPeopleScheduleIsDefaultViewAndCoreControlsWork`: passed.
- `testPeopleScheduleAccessibilityAudit`: passed.
- `testCoreActionsMeetMinimumTouchTargets`: passed.
- `testCompactLayoutHidesEmptyNavigationBarAndKeepsSearch`: passed.
- `testWeekStripChipSwitchesShownWeek`: passed.
- Manual acceptance on iPhone simulators: passed by `@wyz541` on 2026-11-19.

## Accessibility XXXL compact schedule reflow

The 2026-11-24 pass reproduced a blocking compact-width layout at Accessibility XXXL: schedule controls overlapped, the week strip extended past the viewport, and person/task content was clipped. The reflow keeps the schedule toolbar on one 44pt control row, gives each week chip a bounded width, anchors the selected week, reflows person identity and metrics, and gives compact task capsules a readable title/date stack.

| File | Environment | SHA-256 |
| --- | --- | --- |
| `axxxl-before-2026-11-24.png` | Before. iPhone 18 Pro Simulator; iOS 27.0; portrait; Accessibility XXXL; Demo data | `e0ef7549465d9f38d49f0d75ac17cce90e9be17896a1b38b0bc605e5f8c93f41` |
| `axxxl-after-toolbar-2026-11-24.png` | After. Same environment; toolbar and selected week chip | `c99074048a96a59b809558a087e54971da1231737b7797df7c1cfba6c2c65c56` |
| `axxxl-after-task-2026-11-24.png` | After. Same environment; scrolled task content | `e53d517a7305a266c46e2f26de266af6d6cfd921cebcdeb345f5306549c84975` |

### Verification

- `testAccessibilityTextSizeKeepsCoreActionsAvailable`: passed on iPhone 18 Pro Simulator at `UICTContentSizeCategoryAccessibilityXXXL`.
- The test verifies all six schedule toolbar controls are at least 44pt, inside the window, and non-overlapping.
- The test verifies the selected/current week chip is inside the window and the Mia person header stays inside the window.
- The test verifies a task bar is discoverable by vertical scrolling and stays inside the horizontal window.
- Full iOS suite: 25 tests passed, 2 live-only tests skipped, 0 failures.
- `make swift-test`: 66 tests passed, 3 live-only tests skipped, 0 failures.
- `./scripts/check-r0.sh`: passed.

## People Schedule floating add button clearance

Issue #176 reported that the compact iOS floating add button covers the last
person card. The report came from the #108 delivery, which listed the overlap as
out of scope.

On `main` @ `76b26a9` the overlap no longer reproduces with Demo data on iPhone
17e, iPhone 18 Pro and iPhone 18 Pro Max, at standard text and at Accessibility
XXXL, in Light and Dark Mode. Two insets supply the bottom space. The 88pt
inset at the end of the compact list dates from `f62bfa6` (#42 work, merged by
#68); `eff0d60` (#108) only moved it from the scroll content to the inner
`LazyVStack`. The planner's 76pt reserve below the content dates from `72460f3`
(#42, merged by #57); `1ed0dcb` (#133) raised it to 132pt at accessibility
sizes and showed the button at every compact text size. Both insets were
therefore already present when #108 recorded the overlap at standard text, so
these commits do not explain why the overlap stopped reproducing. The
environment of the #108 observation is not recorded and the cause remains
unknown.

The measured assertion was checked against the defect before being accepted:
with both insets removed, `testCompactScheduleLastCardClearsFloatingAddButton`
and `testCompactScheduleLastCardClearsFloatingAddButtonAtAccessibilitySize` fail
with `Last schedule card schedule-task-task-tomorrow overlaps the floating add
button` (card bottom 787pt, button top 720pt). The two "Before" files below are
the screenshots from that run. They reproduce the symptom and are a diagnostic,
not a shipped state.

The delivered change replaces the two literals with
`FloatingAddButtonMetrics.clearance` (48pt diameter + 2 x 20pt margin = 88pt),
so the clearance follows the button geometry, and adds `UI-PPL-039` plus the two
UI tests as the regression guard. Geometry is unchanged: after the change the
list, cards and button sit at the same positions as on `main`.

| File | Environment | SHA-256 |
| --- | --- | --- |
| `fab-overlap-before-no-inset-2026-11-30.png` | Before, diagnostic. iPhone 18 Pro Simulator; iOS 27.0; portrait; standard text; Light Mode; Demo data; both bottom insets removed | `8a60cac45ea0bb82d9c5c03010c59f8a0a58838e88fc690218172dda4e11a0b3` |
| `fab-overlap-before-no-inset-axxxl-2026-11-30.png` | Before, diagnostic. Same environment at Accessibility XXXL | `02c7035720a8fca4e684c9944882d7c61f509cbaa6f58311d8f48772dbf75bc6` |
| `fab-clearance-main-76b26a9-2026-11-30.png` | Reference. `main` @ `76b26a9`; same environment; standard text; Light Mode; list scrolled to the end | `5d0ac265a425e7de24d1bbab74ab3d046ef2d4d2a5dd20d405ac2ae9df24f53b` |
| `fab-clearance-after-2026-11-30.png` | After. Branch `issue/176-schedule-fab-inset`; same environment; standard text; Light Mode | `d1e86c9da49f6512ce2fb6b6060a5b90332a4cbb14cabd4b38394faec530fd67` |
| `fab-clearance-after-axxxl-2026-11-30.png` | After. Same environment at Accessibility XXXL | `4e0b9580f6b1f1e293e3fb8c56ab77492091bdfe16952b7f9f45a655bb0dd5d9` |
| `fab-clearance-after-dark-2026-11-30.png` | After. Same environment; Dark Mode; standard text | `ff9d3afac41a88e65cdf8f9c0ac32a1b9e69938e37d235398e8c7f173102bb20` |
| `fab-clearance-after-dark-axxxl-2026-11-30.png` | After. Same environment; Dark Mode; Accessibility XXXL | `1b11eb1887dd882fc436b6cb6a4ff711cf03821b25c42d4ddba12053a56f8934` |

### Verification

- `testCompactScheduleLastCardClearsFloatingAddButton`: passed. Standard text.
- `testCompactScheduleLastCardClearsFloatingAddButtonAtAccessibilitySize`: passed.
- Both tests also passed on `main` @ `76b26a9`, on iPhone 17e and iPhone 18 Pro Max. The defect is therefore not reproducible in the recorded environment.
- With both bottom insets removed, both tests fail. The screenshot named `fab-overlap-before-no-inset-*.png` is that failing run.
- Regression tests for the surrounding schedule behavior passed: `testCoreActionsMeetMinimumTouchTargets`, `testPeopleScheduleIsDefaultViewAndCoreControlsWork`, `testPeopleScheduleAccessibilityAudit`, `testAccessibilityTextSizeKeepsCoreActionsAvailable`, `testCompactLayoutHidesEmptyNavigationBarAndKeepsSearch`, `testWeekStripChipSwitchesShownWeek`.
