---
slug: /evidence/issue-230-github-write-ui
title: Issue #230 GitHub write UI evidence
type: evidence
status: review
updated: "2026-12-02"
owner: "@wyz541"
keywords:
  - GitHub
  - UI
  - operation
  - confirmation
  - screenshots
description: Records GitHub write UI implementation, iOS acceptance tests, screenshots and remaining limits.
---

# Issue #230 GitHub write UI evidence

## Scope

This slice adds shared SwiftUI write actions over backend PR [#241](https://github.com/wyz541/Kshift/pull/241). It does not modify Source Reader core files and never issues GitHub HTTP from the shell.

## Implemented

- `KshiftGitHubWriteBoundary` exposes submit/get/list/reconcile/retry/abandon; RustClient maps these through `kshift_client_*` FFI functions.
- WorkItemPeek offers comment, label, assignee, milestone and Issue close/reopen actions with the target's exact projection identity and source version.
- WorkList has one fixed, compact-safe GitHub create control with identifier `work-list-create-github-item`. It is always present and opens a sheet that explains when binding/permission data is still pending.
- GitHubCreateWorkItemSheet supports Issue, Discussion and Pull Request. PR creation accepts only existing head/base branch refs and has no branch creation/rewrite/merge operation.
- Confirmation shows target, repository, operation summary, Kshift role, GitHub permission and source version. Submission is explicit.
- Pending uses operation API polling. Confirmed/failed/unknown render distinct states. Unknown exposes Reconcile, Open GitHub and Abandon, with no automatic re-submit.
- DemoClient fixtures cover pending, confirmed, failed, unknown, reconcile and abandon.
- Capability/UI mappings, FAQ and release note impact are updated.

## Automated evidence

| Check | Actual result |
| --- | --- |
| `swift build` | passed |
| `swift test` | passed: 114 tests, 3 pre-existing skips, 0 failures |
| macOS `xcodebuild ... build` | passed |
| iOS Simulator `xcodebuild ... build` | passed |
| `testGitHubCreateIssueConfirmationAndConfirmedState` | passed, 1 test; `build/github-write-create-final-clean.xcresult` |
| `testGitHubCreatePullRequestFromExistingBranches` | passed, 1 test; `build/github-write-pr-branch-safety.xcresult` |
| `testGitHubWriteUnknownStateEvidence` | passed, 1 test; `build/github-write-unknown-final.xcresult` |
| `check_capability_catalog.py` | passed: 35 capabilities, 26 RPCs |
| `check_ui_capability_boundaries.py` | passed: 2 platforms, 38 mappings, 4 exceptions |
| `check_spec_governance.py` / `check_docs.py` | passed |

The pending/confirmed/failed screenshots were captured by the four-state evidence fixture before an XCTest runner restart on the local simulator. The unknown-state test was rerun independently and passed. Issue creation and existing-branch PR creation were also rerun independently and passed against the final shared SwiftUI source.

## Screenshots

All screenshots are iOS Simulator evidence under `docs/evidence/issue-230-github-write-ui/screenshots/`:

- `ios-github-create-confirmation.png`
- `ios-github-create-confirmed.png`
- `ios-github-create-pr-confirmation.png`
- `ios-github-create-pr-confirmed.png`
- `ios-github-operation-pending.png`
- `ios-github-operation-confirmed.png`
- `ios-github-operation-failed.png`
- `ios-github-operation-unknown.png`

The PR confirmation shows Head branch and Base branch separately and visibly includes the existing-branch-only warning. The unknown screenshot includes Reconcile, Open GitHub and Abandon; all three are asserted in the passing unknown UI test.

## Not run

- macOS interaction screenshots: the concurrent local capture was blocked by existing Kshift app instances; the macOS target built successfully and the same shared SwiftUI source is covered by iOS screenshots.
- The pending/confirmed/failed tests were not rerun independently after the combined XCTest runner restart; their screenshots and assertions completed before the restart. A later pending-only retry was interrupted with exit 143 after the Runner launched, so this document does not claim a new pass.
- Real GitHub App writes and GHES 3.18 qualification are not run because no sandbox credentials are available.

## Recovery

The retained branch/worktree can rerun any state test individually with the simulator destination and exported `xcresult` attachment workflow documented above.
