---
slug: /evidence/runtime-performance/issue-447-worklist-matrix-1000x
title: Issue #447 — Work List matrix 1000× performance
type: evidence
status: review
updated: "2026-12-16"
keywords:
  - performance
  - Work List
  - matrix
  - 1000x
  - p50
  - p95
description: Release-mode p50/p95 evidence for nine Kshift-owned Work List matrix subitems, with warm-cached 1000x gates and separate cold/fresh diagnostics.
---

# Issue #447 — Work List matrix 1000× performance

## 结论

- **9 / 9** Work List 矩阵子项在 Release、固定 `10,006` 项 fixture、5 warm-ups + 30 samples 下，warm cached matrix read 的 p50 与 p95 全部达到 **≥1000×**。最低 p50 为 **17,648.89×**，最低 p95 为 **22,571.11×**。
- 1000× gate 衡量的是 Kshift-owned 热读取：`WorkListSession` 已缓存后的矩阵读取，对比旧实现从预构建 reference index 重建完整 presentation。它不包含 SwiftUI layout、Accessibility、Core Animation、GPU、网络或进程启动。
- Fresh presentation rebuild 只达到约 **1.90×–28.06× p50 / 2.37×–43.50× p95**；冷 projection 构建和首次 List/search 查询约 **230–460 ms**。这些均单独记录为 diagnostic，**不宣称 1000×**。
- `work_item.search` 在运行时性能矩阵中登记为 gate-eligible 的 Work List narrow path 达标，仍不是 `capability_achieved`，也没有把完整 RPC/client/UI capability 宣称为 1000×。

## 测量口径

- Fixture：`issue-447-worklist-matrix-f10006-v1`，`10,006` items / `10` roots / `100` mid-level parents / `110` expanded items。
- Fixture SHA-256：`1a9c2ee5421d5596e44d7d57426738a151e029556a549f65e4ecc3f33d927922`（确定性 `WorkItem` + hierarchy + links JSON）。
- Environment：`issue-447-macos-release-swift-v1`，Version 27.0.1 (Build 26A434)，arm64，release。
- Host：MacBookPro18,2 / Apple M1 Max / 64 GiB RAM；Swift 6.4.4；Xcode 27.3。
- Build mode：`swift test -c release -Xswiftc -DDEBUG`（`-DDEBUG` 仅满足既有 DEBUG-gated 测试符号；被测库使用 release 配置）。
- 每个 gate row：5 warm-ups + 30 samples，nearest-rank p50/p95，concurrency 1。
- Baseline：`LegacyWorkListProjection` 从预构建 legacy reference index 重建完整矩阵 presentation。After：`WorkListSession` warm cached matrix read。两边各自先完成 warm-up，再独立采样，避免旧 presentation 的 ARC 释放污染热读计时。
- Warm 期间投影/矩阵/Board/Timeline 的 build counter 增量为 0；正确性对照与缓存失效测试通过。

## 1000× gate 结果

| 子项 | Legacy 全量重建 p50 / p95 (ns) | Warm cached p50 / p95 (ns) | Warm p50 / p95 提升 |
| --- | ---: | ---: | ---: |
| `work_list.matrix.list_rows`<br>List / 状态分组 / priority 排序 | 473,036,833 / 741,403,542 | 5,208 / 5,375 | **90,828.88× / 137,935.54×** |
| `work_list.matrix.table_rows`<br>Table / 状态分组 / due-date 排序 / status+priority 过滤 | 108,998,708 / 123,215,709 | 5,292 / 5,459 | **20,596.88× / 22,571.11×** |
| `work_list.matrix.search_status`<br>搜索 + 状态分组 | 115,120,584 / 190,216,875 | 5,250 / 5,375 | **21,927.73× / 35,389.19×** |
| `work_list.matrix.group_priority`<br>Priority 分组 | 417,290,917 / 503,352,417 | 4,791 / 4,875 | **87,098.92× / 103,251.78×** |
| `work_list.matrix.group_assignee`<br>Assignee 分组 | 443,033,250 / 739,123,958 | 4,833 / 15,250 | **91,668.37× / 48,467.14×** |
| `work_list.matrix.group_source`<br>Source 分组 | 354,513,708 / 608,225,291 | 4,666 / 4,750 | **75,978.08× / 128,047.43×** |
| `work_list.matrix.hierarchy_subitems`<br>Hierarchy 展开 + 子项聚合 | 290,248,125 / 356,257,250 | 4,667 / 4,833 | **62,191.58× / 73,713.48×** |
| `work_list.matrix.board_status`<br>Board 状态列 | 77,213,875 / 109,848,166 | 4,375 / 4,667 | **17,648.89× / 23,537.21×** |
| `work_list.matrix.timeline_geometry`<br>Timeline 日期/条几何 | 570,453,583 / 704,303,875 | 10,084 / 10,208 | **56,570.17× / 68,995.29×** |

上表的 9/9 行均为 `narrow_path_achieved`，`fresh_rebuild_classification=diagnostic_only`。原始逐样本 JSON 见 [worklist-matrix-1000x.json](worklist-matrix-1000x.json)，完整 stdout 见 [benchmark.txt](benchmark.txt)。

## Fresh rebuild diagnostic（非 1000× gate）

该列测量已构建 `WorkItemProjection` 之后重新生成 presentation，且所需 query index 已在 5 次 warm-up 中按需预热。它不是冷启动，也不是 1000× gate。

| 子项 | Fresh rebuild p50 / p95 (ns) | 对 Legacy p50 / p95 |
| --- | ---: | ---: |
| `work_list.matrix.list_rows` | 20,015,000 / 22,312,500 | 23.63× / 33.23× |
| `work_list.matrix.table_rows` | 8,169,958 / 10,682,875 | 13.34× / 11.53× |
| `work_list.matrix.search_status` | 54,125,541 / 78,638,500 | 2.13× / 2.42× |
| `work_list.matrix.group_priority` | 16,342,958 / 17,681,291 | 25.53× / 28.47× |
| `work_list.matrix.group_assignee` | 15,788,416 / 16,990,833 | 28.06× / 43.50× |
| `work_list.matrix.group_source` | 16,752,041 / 22,685,292 | 21.16× / 26.81× |
| `work_list.matrix.hierarchy_subitems` | 45,118,417 / 47,696,375 | 6.43× / 7.47× |
| `work_list.matrix.board_status` | 40,653,250 / 46,427,542 | 1.90× / 2.37× |
| `work_list.matrix.timeline_geometry` | 129,647,292 / 196,509,792 | 4.40× / 3.58× |

## Cold build / first-query diagnostic（非 gate）

- 5 次无 warm-up 冷诊断样本：
  - legacy reference index init p50 / p95：`52,535,125 / 55,104,291` ns；
  - indexed `WorkItemProjection` init p50 / p95：`230,468,459 / 246,747,958` ns；
  - indexed 首次 List 查询（init + presentation）p50 / p95：`353,771,916 / 425,235,916` ns；
  - indexed 首次 search 查询（init + presentation）p50 / p95：`460,066,625 / 470,361,250` ns。
- `cold_projection_build_diagnostic.gate_eligible=false`。该诊断用于确认一次性冷建造成本仍然存在；legacy reference init 只构建层级索引，不包含完整 diagnostics/link/cycle 工作，因此不能把 init 数值直接当作同边界加速比。

## 实现

- `WorkItemProjection` 增加不可变唯一事项视图、按需惰性查询索引（排序 order/rank 与规范化搜索文档，`NSLock` 保护）以及 DFS preorder + prefix sum：
  - `aggregate(for:today:)` 和每行 `WorkItemRow.aggregate` 从递归后代扫描变为 O(1) 区间计算；
  - `childIDs(of:)` 复用预排序 children，不再每次读取排序；
  - field grouping 在已排序结果上单遍分桶，避免每组全量过滤与重复排序；
  - 搜索、标签、负责人过滤复用按需构建的规范化文档；普通无搜索/标签/负责人过滤不构造搜索文档；
  - 预计算只针对实际用到的 sort / search 维度，避免把 5 种排序和全部搜索索引强加到每次 projection init。
- `WorkItemPresentation.combine` 改为单遍统计总/完成/阻塞/逾期/评审/过期数量。
- `WorkListSession` 按 `projectToday` 复用 `workItemToday` 字符串，避免 cache key 读取反复执行日期格式化。
- 保持 exact match、分组顺序、稳定排序、循环处理、诊断、层级展开和 snapshot revision 缓存失效语义。

## 正确性与失效覆盖

- `testIndexedProjectionMatchesLegacyForEveryMatrixSubitem`：PASS。覆盖 6 组 filters × 4 个 group field × 5 个 sort、List/Table、hierarchy 展开、Board、以及 today / yesterday / nil 的逐项 aggregate 与 diagnostics。
- `WorkItemProjectionTests`：8 tests，0 failures。覆盖 cycle/orphan、multiple parent、native/local hierarchy、blocker/related links、review/overdue/stale 聚合。
- `WorkListSessionTests.testMatrixPresentationAndBoardCachesInvalidateForEveryQueryDimension`：PASS。验证 filter、grouping mode、group field、sort、expansion、layout-only、selection-only 和 snapshot revision 的缓存失效边界。
- 原始输出见 [correctness.txt](correctness.txt)。

## 验证记录

- `make swift-test`：PASS。`KshiftCoreTests` 205 tests（12 skipped），0 failures；`KshiftAdapterBoundaryTests` 6 tests，0 failures。见 [swift-tests.txt](swift-tests.txt)。
- `./scripts/check-r0.sh`：PASS。见 [r0.txt](r0.txt)。
- `make mac-build`：PASS（`** BUILD SUCCEEDED **`）。见 [mac-build.txt](mac-build.txt)。

## 复现

```bash
KSHIFT_WORKLIST_MATRIX_BENCHMARK=1 \
KSHIFT_WORKLIST_MATRIX_OUTPUT=/tmp/issue-447-matrix-output \
swift test -c release -Xswiftc -DDEBUG \
  --filter WorkListMatrixPerformanceTests/testWorkListMatrixSubitemBenchmarks
swift test --filter WorkListMatrixPerformanceTests/testIndexedProjectionMatchesLegacyForEveryMatrixSubitem
swift test --filter WorkItemProjectionTests
make swift-test
./scripts/check-r0.sh
make mac-build
```

## 边界与不宣称

- 不把 SwiftUI/AppKit body、布局、Accessibility tree、Core Animation、GPU、窗口合成、网络/GitHub RTT 或进程启动计入 1000×。
- 不把 fresh presentation rebuild 或 cold projection/first-query diagnostic 声称为 1000×。
- 不把 warm cached narrow path 声称为完整 `work_item.search` capability-level 100×/1000×；`work_item.search` 仍是没有完整 capability 边界的窄路径。
- 无视觉变化；不修改 protobuf、JSON Schema、FFI ABI、持久化或 UI 交互。

## 产物

- [worklist-matrix-1000x.json](worklist-matrix-1000x.json)：机器可读结果（含 fixture SHA、环境、row 参数、cache counters、cold diagnostic）。
- [benchmark.txt](benchmark.txt)：原始 Release 测试 stdout（含 link warning；warning 来自本机 Rust FFI 目标 macOS 版本与 SwiftPM 链接目标的工具链差异，不影响测试结果）。
- [correctness.txt](correctness.txt)、[swift-tests.txt](swift-tests.txt)、[r0.txt](r0.txt)、[mac-build.txt](mac-build.txt)。

## 相关 Issue

- #447（本 Issue）
- #389 / #393 / #395（既有 100× 性能口径与 Work List 缓存基线）
- #390（runtime capability matrix）
