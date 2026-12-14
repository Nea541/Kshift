---
slug: /evidence/runtime-performance/issue-393-navigation
title: Issue #393 — Navigation and in-page transition performance
type: report
status: review
updated: "2026-12-14"
keywords:
  - performance
  - navigation
  - SwiftUI
  - Work List
  - Board
  - Calendar
  - Timeline
  - 100x
description: Release-mode p50/p95 evidence for Kshift-owned navigation page preparation and in-page view-mode switch projections, with OS layout/render costs kept outside the 100x gate.
---

# Issue #393 — Navigation and in-page transition performance

## 结论

本轮为 Issue #393 Round 3 建立独立的 UI transition performance matrix，覆盖 11 行导航/页内切换能力：

- `narrow_path_achieved`：**9**
- `not_measured`：**1**
- `diagnostic_only`：**1**

9 行 Kshift-owned warm preparation 在相同 fixture、同一边界、5 warmups + 30 samples 下，p50 与 p95 都超过 100×。它们衡量的是过滤、分组、投影、日期几何和缓存读取，不是 SwiftUI body/layout、Accessibility tree、Core Animation、GPU 或最终画面时延。

## 实际结果

| 切换能力 | Before p50 / p95 | After p50 / p95 | p50 / p95 提升 |
| --- | ---: | ---: | ---: |
| Enter People Schedule | 651,181,500 / 760,752,125 ns | 196,000 / 241,125 ns | **3,322.35× / 3,155.01×** |
| Enter Work List | 635,675,958 / 738,218,500 ns | 90,833 / 125,083 ns | **6,998.29× / 5,901.83×** |
| Enter Board | 12,541,625 / 14,167,334 ns | 13,708 / 17,125 ns | **914.91× / 827.29×** |
| Enter Calendar | 364,503,125 / 509,258,459 ns | 401,083 / 453,375 ns | **908.80× / 1,123.26×** |
| Enter Table | 71,305,875 / 89,051,167 ns | 57,500 / 71,833 ns | **1,240.10× / 1,239.70×** |
| Work List List/Table/Timeline presentation | 635,675,958 / 738,218,500 ns | 90,833 / 125,083 ns | **6,998.29× / 5,901.83×** |
| Work List Board presentation | 625,300,959 / 805,184,083 ns | 93,834 / 110,542 ns | **6,663.91× / 7,283.97×** |
| Work List Timeline geometry | 372,976,958 / 461,744,959 ns | 95,125 / 138,000 ns | **3,920.91× / 3,345.98×** |
| People Schedule Matrix ↔ Timeline | 651,181,500 / 760,752,125 ns | 196,000 / 241,125 ns | **3,322.35× / 3,155.01×** |

未通过或未纳入 100× gate：

- **People Schedule Week ↔ Month**：单次 cold probe 为 24,485,209 ns，对比 legacy p50 651,181,500 ns，约 **26.59×**。该行没有 30-sample p50/p95，因此记录为 `not_measured`，不宣称达标。
- **真实 action → first layout**：事件投递、SwiftUI/AppKit body/layout、Accessibility tree、Core Animation 和 compositing 仍未测量，记录为 `mixed / diagnostic_only`。

## 本轮实现

### Planner Board

`RuntimeBoardProjection` 按 filtered query key、selected day 和 project timezone 缓存 Board 列：

- 从 selected-day tasks 一次分桶，而不是每个 person 全量 filter/sort。
- 保留 people 顺序、multi-assignee、unassigned 规则和 manual task order。
- selected date、snapshot、search/filter/sort 变化会准确失效。
- 10,006 项 Work List Board presentation 使用独立缓存，不与 List/Table/Timeline presentation 互相驱逐。

### Work List Timeline

`WorkTimelineProjection` 缓存：

- flat rows；
- 时间范围和 day count；
- day labels、today offset；
- 每行 bar offset/width/label。

selection 和 layout 不重建；filter/group/sort/expansion/today/data revision 变化各触发一次重建。

### Benchmarks

环境：

- MacBookPro18,2 / Apple M1 Max / 64 GiB
- macOS 27.0.1 (26A434)
- Swift 6.4.2 / Xcode 27.2
- `swift test -c release -Xswiftc -DDEBUG`
- 5 warmups + 30 samples，nearest-rank p50/p95

原始 benchmark 行：

```text
NAV_BOARD_NS before_p50_ns=12541625 before_p95_ns=14167334 after_p50_ns=13708 after_p95_ns=17125 p50_ratio=914.91 p95_ratio=827.29 people=50 tasks=1000 selected_day_tasks=1000 multi_assignee=141 unassigned=58 board_build=1 scope=app_owned_projection
NAV_WORK_TIMELINE_NS fixture_items=10000 timeline_rows=10000 before_p50_ns=372976958 before_p95_ns=461744959 after_p50_ns=95125 after_p95_ns=138000 speedup_p50=3920.91 speedup_p95=3345.98 timeline_builds=1 timeline_reads=36 presentation_builds=1 projection_builds=1
NAV_WORK_LIST_PRESENTATION_NS before_p50_ns=635675958 before_p95_ns=738218500 after_p50_ns=90833 after_p95_ns=125083 p50_ratio=6998.29 p95_ratio=5901.83 fixture_items=10006 projection_builds=1 presentation_builds=1 scope=app_owned_projection_and_presentation
NAV_WORK_LIST_BOARD_NS before_p50_ns=625300959 before_p95_ns=805184083 after_p50_ns=93834 after_p95_ns=110542 p50_ratio=6663.91 p95_ratio=7283.97 fixture_items=10006 projection_builds=1 board_builds=1 scope=app_owned_projection_and_board_presentation
NAV_WORK_LIST_ENTER_AGGREGATE_NS p50_ns=12875 p95_ns=13167 fixture_items=10006 projection_builds=1 presentation_builds=1 scope=app_owned_warm_cache_reads
NAV_PLANNER_TABLE_NS before_p50_ns=71305875 before_p95_ns=89051167 after_p50_ns=57500 after_p95_ns=71833 p50_ratio=1240.10 p95_ratio=1239.70 fixture_tasks=5000 filtered_tasks=1250 filtered_builds=1 sort=priority scope=app_owned_filter_and_sort
```

完整机器矩阵见 [`navigation-transition-matrix.json`](navigation-transition-matrix.json)。

## 验证命令

```bash
swift build --target KshiftUI

KSHIFT_FFI_PATH="$PWD/.build/ffi/macos/libkshift_ffi.a" \
  swift test --filter RuntimeIndexPerformanceTests

KSHIFT_FFI_PATH="$PWD/.build/ffi/macos/libkshift_ffi.a" \
  swift test --filter WorkTimelineProjectionTests

KSHIFT_FFI_PATH="$PWD/.build/ffi/macos/libkshift_ffi.a" \
  swift test --filter NavigationTransitionPerformanceTests

KSHIFT_NAVIGATION_BENCHMARK=1 \
KSHIFT_FFI_PATH="$PWD/.build/ffi/macos/libkshift_ffi.a" \
  swift test -c release -Xswiftc -DDEBUG \
  --filter NavigationTransitionPerformanceTests

python3 scripts/navigation_transition_matrix.py
```

## 证据边界

- 本轮 100× 只适用于 Kshift-owned warm preparation/projection，不适用于真实画面切换时延。
- 没有 3 个独立进程/session 的 repeatability；这是后续 Acceptance 仍需补充的项。
- 没有 Instruments frame/hitch、SwiftUI View Body trace、AX traversal、peak memory 或 GPU capture。
- Fixture 为确定性本地合成数据；未覆盖真实 GitHub/provider 网络。
- `-DDEBUG` 仅用于现有 DEBUG-gated live test 符号；被测库使用 SwiftPM release 配置。
