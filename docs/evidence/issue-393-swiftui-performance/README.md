---
slug: /evidence/issue-393-swiftui-performance
title: Issue #393 Work List presentation cache
type: evidence
status: review
updated: "2026-12-13"
keywords:
  - SwiftUI
  - Work List
  - Board
  - performance
  - cache
description: Records the first Work List and Board presentation-cache optimization for Issue #393.
---

# Issue #393 Work List presentation cache

## Scope

This evidence covers the first SwiftUI runtime optimization only:

- Cache the shared `WorkItemProjection` in `WorkListSession`.
- Cache List/Table presentation by projection revision, presentation-relevant query fields, expanded-item revision, and Today.
- Cache Board presentation and its four status buckets once per relevant input.
- Use one cached presentation per Work List/Table/Board body.
- Keep selection changes out of presentation invalidation because selection does not affect `WorkItemPresentation`.
- Invalidate caches when snapshot or external Work Item arrays change.

Calendar, People Schedule, server and Rust client behavior were not changed.

## Deterministic cache counter

Test:

```sh
swift test --filter WorkListSessionTests.testPresentationCacheReusesUntilRelevantQueryOrExpansionChanges
```

Result: PASS. The test performs 20 presentation reads and verifies:

- Projection constructions: 1.
- Presentation constructions: 1.
- Selection and layout-only changes do not rebuild.
- Sort and hierarchy-expansion changes invalidate exactly once.

Board test:

```sh
swift test --filter WorkListSessionTests.testBoardPresentationBuildsRowsByStatusOnceAndSelectionDoesNotInvalidate
```

Result: PASS. The test reads all four status buckets 20 times, changes selection, and verifies Board presentation construction remains 1. A sort change invalidates it exactly once.

External-projection test:

```sh
swift test --filter WorkListSessionTests.testExternalProjectionRevisionInvalidatesCachedProjectionAndPresentation
```

Result: PASS. Replacing external Work Items rebuilds the projection and presentation exactly once.

## Large synthetic before/after measurement

Test:

```sh
swift test --filter WorkListSessionTests.testLargePresentationCacheAvoidsRepeatedProjectionConstruction
```

The deterministic fixture contains 10,006 Work Items after local Demo tasks are combined with 10,000 external items and hierarchy/relation edges.

Observed output on the local Apple Silicon macOS host, Debug XCTest build:

```text
KSHIFT_WORKLIST_CACHE_BENCH items=10006 uncached_3=2144.2315ms cached_cold=579.408792ms cached_50=0.5725ms
```

Interpretation:

- Three existing uncached projection + field-presentation constructions: 2,144.23 ms.
- First cached construction: 579.41 ms.
- Fifty subsequent cached reads: 0.57 ms total.
- Projection build count: 1.
- Presentation build count: 1.

The timing is a local microbenchmark, not an Instruments UI frame trace. It proves repeated construction removal and cache invalidation behavior, not end-to-end visual latency.

## Test coverage

```sh
swift build --target KshiftUI
swift test --filter WorkListSessionTests
swift test --filter WorkItemProjectionTests
swift test
./scripts/check-r0.sh
python3 scripts/audit_issue_relations.py --repo wyz541/Kshift --issue 393
python3 scripts/audit_worktrees.py --repo . --expected-task-worktrees 9
```

Actual results:

- `swift build --target KshiftUI`: PASS.
- `WorkListSessionTests`: 14 tests, 0 failures.
- `WorkItemProjectionTests`: 8 tests, 0 failures.
- Full `swift test`: `KshiftCoreTests` 156 tests, 7 skipped, 0 failures; FFI and Adapter targets also passed.
- R0 checks: PASS, including docs, capability catalog, UI/platform boundaries and reverse coverage.
- Issue relation audit: 0 errors, 0 warnings.
- Worktree audit: 9 expected task worktrees, match.

## Limitations

- `swift test -c release` currently fails before running this change's test because the existing `KshiftCoreTests` target references DEBUG-only `KshiftP0E2EExpectations` and `KshiftP0E2EProbe` symbols. The deterministic counter test above remains valid in the normal test configuration.
- No Instruments animation-hitch or visual screenshot evidence was collected for this internal-only cache change.
- Large UI layout/view realization remains a follow-up. This change removes repeated projection construction but does not virtualize Work Timeline or optimize People Schedule/Calendar.
