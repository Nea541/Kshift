---
slug: /evidence/work-list-restoration
title: Issue #253 Work List restoration evidence
type: evidence
status: review
updated: "2026-12-02"
owner: "@wyz541"
keywords:
  - Work List
  - restoration
  - Project Tabs
  - SwiftUI scroll position
  - Peek
  - iOS
  - macOS
description: Records versioned tab-scoped Work List selection, Peek and real SwiftUI scroll restoration evidence for Issue #253.
---

# Issue #253 Work List restoration evidence

## Scope

This evidence covers Work List reading-state restoration for each `tabID + projectID` scope:

- selected `WorkItemID`;
- Peek open state;
- stable row anchor for List, Table and Timeline;
- Board horizontal status and per-column row anchors;
- cleanup when a stored item or project is no longer available;
- compatibility with the previous project-only V1 preferences payload;
- actual SwiftUI scroll container restoration, not only model-field retention.

It does not change Work Item relationships, GitHub sync, GitHub writes or Source Reader window restoration.

## Implementation

- `WorkListPreferences` schema version is `2`.
- New keys use `kshift.work-list.v2.<tabID>.<projectID>`.
- `kshift.work-list.v1.<projectID>` is decoded and migrated on first load.
- `WorkListSession` owns selection, Peek, layout anchors and Board column anchors for one project Tab.
- `ProjectTabSession` injects its stable tab UUID into `WorkListSession`.
- `WorkspaceModel` injects one shared `WorkListPreferencesStore` and removes state when a Tab closes or its project is confirmed missing.
- List, Table and Timeline use SwiftUI `scrollPosition(id:)` with stable `WorkItemID` targets.
- Board persists its visible status column and each status column's row anchor.
- Closing Peek keeps selection and scroll position.
- A missing or inaccessible selected object clears selection/Peek and presents `work-list-restoration-notice`.
- Filtering a still-valid object out of the current result does not delete its restoration state.

## macOS evidence

![macOS restored bottom item with Peek](macos-restored-bottom-peek.png)

Metrics: [macos-restored-bottom-peek.json](macos-restored-bottom-peek.json)

The macOS capture uses the deterministic Demo client with `KSHIFT_WORK_LIST_INITIAL_ITEM=issue-233`, so it visually proves the bottom row, selected state and Peek presentation on the shared macOS layout. The persistence and interaction path is proven by the unit tests and iOS UI test below.

## iOS compact evidence

![iOS restoration contact sheet](ios-contact-sheet.png)

| Scenario | Screenshot |
| --- | --- |
| Scroll to bottom and open Peek | [ios-bottom-peek.png](ios-bottom-peek.png) |
| Open second project Tab, then return to first Tab | [ios-returned-tab.png](ios-returned-tab.png) |
| Terminate and relaunch; Peek restored | [ios-relaunch-peek.png](ios-relaunch-peek.png) |
| Terminate and relaunch; bottom list position restored | [ios-relaunch-list.png](ios-relaunch-list.png) |

The XCUITest uses one persistent UI-test defaults suite across relaunch. It performs the following actual interaction sequence:

1. Launch demo Work List on `Launch Room`.
2. Swipe the real app content until `issue-233` is hittable at the bottom.
3. Tap the row and assert Peek content.
4. Terminate the app while Peek is open and relaunch with the same defaults suite.
5. Assert Peek and the same bottom item are restored after relaunch.
6. Close Peek and confirm the bottom item remains selected and hittable.
7. Open `Customer Follow-up` in a second project Tab.
8. Activate the original `Launch Room` Tab and assert `issue-233` remains hittable.

## Automated checks

| Check | Actual result |
| --- | --- |
| `swift test --filter WorkListSessionTests` | Passed: 8 tests, 0 failures |
| `swift test --filter WorkspaceModelTests` | Passed: 10 tests, 0 failures |
| `xcodebuild ... test -only-testing:Kshift-iOS-PlannerUITests/KshiftIOSUITests/testWorkListRestorationAcrossTabsAndRelaunch` | Passed: 1 UI test, 0 failures, iPhone 17e iOS 27.0 simulator |
| `make mac-build` | Passed |
| `make ios-build` | Passed |

The full repository gate results are recorded in the Issue #253 delivery comment and PR.

## Not run

- Windows gpui visual or interaction test: not run on this macOS host. The change does not alter the shared FFI JSON contract; restoration remains a client-local UI preference and the Windows Work List surface still needs equivalent local implementation when delivered.
- Physical iOS device: not run.
- Large-dataset memory soak: not run. The restoration store contains one value per Tab/project/layout/status and does not persist Work Item content.

## Rollback

Delete the new `v2` preference keys or fall back to the V1 decoder. Do not delete project data or GitHub projections. Reverting the UI modifiers returns layouts to top-of-list behavior while the additive schema-2 payload remains readable by older code only through its legacy fields.
