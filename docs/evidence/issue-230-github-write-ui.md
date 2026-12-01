---
slug: /evidence/issue-230-github-write-ui
title: Issue #230 GitHub write UI checkpoint
type: evidence
status: draft
updated: "2026-12-02"
owner: "@wyz541"
keywords:
  - GitHub
  - UI
  - operation
  - confirmation
  - checkpoint
description: Records the current GitHub write UI checkpoint, successful builds, capability mappings and remaining UI-test blocker.
---

# Issue #230 GitHub write UI checkpoint

## Scope

This checkpoint adds the shared SwiftUI surface for GitHub write operations on top of backend PR [#241](https://github.com/wyz541/Kshift/pull/241). It does not replace Source Reader and does not issue HTTP directly from the shell.

## Implemented at checkpoint

- `KshiftGitHubWriteBoundary` exposes submit/get/list/reconcile/retry/abandon through `RustClient`.
- FFI wrappers cover all six existing GitHub operation functions.
- WorkItemPeek exposes comment, label, assignee, milestone and Issue close/reopen actions for the selected projected object.
- WorkList exposes an explicit GitHub Issue/Discussion creation entry with a current binding/repository picker.
- Composer and confirmation views show target identity, mutation summary, Kshift role, GitHub access and source version before explicit submission.
- Pending operations poll the operation API and never render optimistic success.
- Failed operations show recoverable guidance; unknown operations show Reconcile, Open GitHub and explicit Abandon.
- DemoClient fixtures cover pending, confirmed, failed, unknown, reconcile and abandon paths.
- Capability catalog and shared SwiftUI mappings are registered for the implemented write/operation surfaces.

## Completed checks

| Check | Result |
| --- | --- |
| `swift build` | PASS |
| `swift test` | PASS before final WorkList layout-only adjustment; GitHub write tests 6/6 passed |
| `xcodebuild ... Kshift-macOS build` | PASS |
| `xcodebuild ... Kshift-iOS Simulator build` | PASS on iPhone 18 Pro simulator |
| `python3 scripts/check_ui_capability_boundaries.py` | PASS; 2 platforms, 37 mappings, 4 exceptions |

## Current blocker

The iOS UI test for the creation sheet cannot discover `work-list-create-github-item` after the demo Source Reader overlay is dismissed. The app hierarchy renders the WorkList and GitHub rows, but the create control is absent from the accessibility snapshot. A first attempt placed it in a horizontally clipped toolbar; moving it to summary/overlay/safe-area positions has not yet produced a discoverable control in this simulator run.

Effect:

- macOS/iOS screenshots are not yet captured.
- The confirmation, four operation-state, cancel and create UI tests are not yet passing.
- No UI success is claimed.

## Not run

- Full iOS UI screenshot export.
- macOS UI interaction screenshot for confirmation/operation states.
- Real GitHub App write sandbox.
- GHES 3.18 qualification.

## Recovery

Continue in the retained worktree and branch. The smallest next step is to make the create entry a normal fixed control in the WorkList's non-scrolling toolbar or place it in an existing `TaskCreationButton`-style host, then rerun the two GitHub UI tests and export their `XCTAttachment` screenshots.
