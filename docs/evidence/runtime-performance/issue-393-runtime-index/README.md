---
slug: /evidence/runtime-performance/issue-393-runtime-index
title: SwiftUI RuntimeIndex Optimization Evidence
type: report
status: review
updated: "2026-12-13"
keywords:
  - performance
  - SwiftUI
  - People Schedule
  - Calendar
  - RuntimeIndex
description: Before/after release-mode evidence for the shared immutable AppModel task index used by People Schedule and Calendar.
---

# SwiftUI RuntimeIndex Optimization Evidence

## Scope

This change addresses AppModel-derived computation only. It does not claim that SwiftUI layout, rendering, GPU composition, accessibility traversal, launch or network paths improved by 100×.

Implemented path:

- `RuntimeTaskDataIndex` is an immutable task/person index for one snapshot generation.
- `RuntimeFilteredTaskIndex` is keyed by the data generation plus normalized search, filter and sort state. It materializes sorted tasks once and exposes due-date and assignee dictionaries.
- `RuntimeScheduleProjection` is keyed by the query revision plus the visible day IDs. It builds person rows once and pre-groups every person × day cell into `tasksByDayIndex`.
- `CalendarView` day counts now read the filtered due-date dictionary instead of invoking the full filter/sort pipeline once per visible day.
- Snapshot replacement invalidates data/query/schedule caches. Search, filter and sort changes invalidate only query/schedule projections. Period/date changes use the schedule key instead of rebuilding the data index.

## Environment

- Host: MacBookPro18,2, Apple M1 Max, 64 GiB RAM, arm64
- OS: macOS 27.0.1 (26A434)
- Swift: 6.4.2
- Build mode: `swift test -c release -Xswiftc -DDEBUG`
- `-DDEBUG` is required only because this repository's existing live P0 test symbols are DEBUG-gated; the measured libraries are built by SwiftPM's release configuration.
- Fixture: 1,000 tasks, 50 people, 30 calendar days, including multi-assignee and unassigned tasks
- Samples: 5 warmups + 30 measured runs for both before and after paths
- Metric: process-local wall clock around AppModel-derived computation only

## Results

| Path | Before p50 | Before p95 | After p50 | After p95 | p50 improvement | p95 improvement |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| People Schedule rows + person/day cells | 408,567,500 ns | 417,074,666 ns | 128,750 ns | 151,875 ns | **3,173.34×** | **2,746.17×** |
| 30-day Calendar counts | 232,152,416 ns | 238,870,250 ns | 261,000 ns | 293,291 ns | **889.47×** | **814.45×** |

Cold index/projection build for the same fixture took 15,909,375 ns. This is approximately 25.7× faster than the measured legacy schedule read, not 100×. The 100× claims above apply to repeated/warm AppModel-derived reads backed by the immutable index; they do not apply to first build, UI rendering or end-to-end interaction.

## Correctness and counters

- The indexed schedule rows matched legacy task membership, slices and sorted day-cell contents exactly.
- Filtered task order matched the legacy query for all four planner sort modes.
- Calendar day counts matched the legacy per-day full scans exactly.
- Selected-day tasks matched the legacy filtered-day projection.
- After 5 warmups and 30 measured reads, build counters remained: data index `1`, filtered index `1`, schedule projection `1`.
- Refreshing the snapshot increments the data generation and forces one rebuild; query changes force a filtered/schedule rebuild without rebuilding task data.

## Reproduction

```bash
KSHIFT_FFI_PATH="$PWD/.build/ffi/macos/libkshift_ffi.a" \
KSHIFT_RUNTIME_INDEX_BENCHMARK=1 \
swift test -c release -Xswiftc -DDEBUG \
  --filter RuntimeIndexPerformanceTests.testLargeFixtureBeforeAfter
```

Focused correctness/cache regression:

```bash
swift test --filter RuntimeIndexPerformanceTests.testRuntimeIndexMatchesLegacyProjectionAndCachesByRevision
swift test --filter PeopleScheduleTests
```

Raw benchmark output is in [benchmark.txt](benchmark.txt).

## Limits

- No Instruments SwiftUI frame trace, XCUITest hitch metric, GPU capture or peak-memory measurement was collected for this change.
- The benchmark exercises 50 person rows × 30 day cells on synthetic data but does not measure OS text layout, window compositing or scrolling.
- First-build cost still exists. The optimization targets repeated body evaluation and cell lookup, which were the audited hotspots.
