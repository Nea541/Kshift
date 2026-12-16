---
slug: /evidence/runtime-performance
title: Kshift runtime capability performance matrix
type: report
status: in_progress
updated: "2026-12-16"
keywords:
  - performance
  - capability matrix
  - benchmark
  - 100x
  - p50
  - p95
description: 记录 Kshift 69 项 runtime capability 的可比性能证据、baseline、narrow-path 结果、100x 分类与 Work List 1000x 子项。
---

# Kshift runtime capability performance matrix

## 结论

矩阵继续覆盖 catalog 的全部 **69 项 capability**，并将 merged evidence 按测量边界重新归类。当前没有任何 catalog capability 达到 capability-level 100×。

- Classification：`capability_achieved=0`、`narrow_path_achieved=5`、`missed=4`、`not_measured=60`
- Measurement state：`before_after_measured=9`、`baseline_only=3`、`unmeasured=57`
- Comparable before/after measurements：18（位于 9 项 capability）
- Baseline observations：7
- Narrow / non-capability observations：6
- External-bound capabilities：23
- Catalog：69 capabilities / 50 RPCs
- Catalog SHA-256：`4ff94cea208889c8fd0a0353d1f8ec51ee5aebd3c7e921d678b8aa6331fd08aa`

完整机器数据见 `capability-matrix.json`，可读矩阵见 `capability-matrix.md`。

### Navigation / view-mode transition matrix

Issue #393 Round 3 adds a separate UI transition matrix for navigation page preparation and in-page view-mode switches: [`issue-393-navigation/README.md`](issue-393-navigation/README.md).

- 9 Kshift-owned warm preparation rows pass p50/p95 ≥ 100× across People Schedule, Work List, Board, Calendar, Table and Work List Timeline.
- 1 Week↔Month cold probe remains `not_measured` at ~26.59× because it lacks a 30-sample p50/p95 gate.
- Real action-to-first-layout remains `diagnostic_only`; SwiftUI layout, Accessibility, compositing and GPU time are not counted as Kshift-owned 100×.
- This transition matrix does not promote any catalog capability from `not_measured` in the canonical 69-capability matrix.

### Work List matrix 1000× narrow paths

Issue #447 adds the Work List matrix subitem evidence: [`issue-447-worklist-matrix-1000x/README.md`](issue-447-worklist-matrix-1000x/README.md).

- 9 Kshift-owned warm cached matrix subitems pass p50/p95 ≥ **1000×** on the deterministic 10,006-item fixture with 5 warm-ups and 30 samples.
- The gate compares the warm `WorkListSession` cached read with the legacy full presentation rebuild over a prebuilt reference index; it excludes SwiftUI layout, Accessibility, rendering, GPU and network.
- Fresh presentation rebuild is diagnostic only at **1.90×–28.06× p50 / 2.37×–43.50× p95**; cold projection and first-query diagnostics are not 1000×.
- `work_item.search` is recorded as `narrow_path_achieved` for the 100× runtime matrix; it is not promoted to `capability_achieved`.

## 分类口径

| Classification | 含义 |
| --- | --- |
| `capability_achieved` | gate-eligible、同 fixture/environment/concurrency/samples/warm-up/metric 的 `catalog_capability` 测量，p50 与 p95 均 ≥100× |
| `narrow_path_achieved` | gate-eligible narrow path 达到 ≥100×，但 capability-level 边界仍未测 |
| `missed` | 存在可比 before/after p50/p95，但未达到 capability-level gate |
| `not_measured` | 尚无可比 before/after p50/p95；baseline-only 不等于达标或零性能 |

以下证据不得提升为 capability-level 100×：

- MCP adapter warm-path；
- Work List / UI cache counter；
- SwiftUI warm AppModel-derived computation；
- SQL statement-count reduction；
- 单次平均值或非 p50/p95 的 SQL slice；
- 外部 GitHub RTT、Actions、TLS 或 OS/UI render 时间。

## 可比的 before/after p50/p95

| Capability | Measurement | Scope | Before p50 / p95 | After p50 / p95 | p50 / p95 提升 | Gate eligible | Correctness |
| --- | --- | --- | ---: | ---: | ---: | --- | --- |
| `project.overview` | compact server projection | Server Core/PostgreSQL only | 24.266583 / 27.208791 ms | 0.822625 / 1.016375 ms | 29.50× / 26.77× | yes | PASS |
| `project.snapshot` | client cache canonical JSON reuse | Adapter-only warm cache; excludes TLS/gRPC/FFI/stdio/UI | 4.437439 / 4.655385 ms | 14.328125 / 29.296875 ns | 309,701.29× / 158,903.80× | yes | PASS |
| `task.get` | compact Core task summary | Core API warm path on P5K; excludes TLS/FFI/MCP/UI | 23.106125 / 25.096875 ms | 0.107458 / 0.169458 ms | 215.02× / 148.10× | yes | PASS |
| `task.history` | compact Core task history | Core API warm path on P5K; excludes TLS/FFI/MCP/UI | 22.998791 / 25.377916 ms | 0.136375 / 0.188625 ms | 168.64× / 134.54× | yes | PASS |
| `task.search` | People Schedule warm RuntimeIndex | AppModel-derived task filtering/index reads only | 414.412125 / 644.495834 ms | 0.127750 / 0.141834 ms | 3,243.93× / 4,544.02× | yes | PASS |
| `task.search` | Calendar warm RuntimeIndex | AppModel-derived task filtering/index reads only | 236.320292 / 362.052041 ms | 0.265375 / 0.371958 ms | 890.51× / 973.37× | yes | PASS |
| `work_item.search` | List rows + status grouping | Warm WorkListSession cached List matrix read; excludes cold/fresh rebuild | 473.036833 ms / 741.403542 ms | 5.208 µs / 5.375 µs | 90,828.88× / 137,935.54× | yes | PASS |
| `work_item.search` | Table rows + status filtering | Warm WorkListSession cached Table matrix read; excludes cold/fresh rebuild | 108.998708 ms / 123.215709 ms | 5.292 µs / 5.459 µs | 20,596.88× / 22,571.11× | yes | PASS |
| `work_item.search` | Search + status grouping | Warm WorkListSession cached search matrix read; excludes cold/fresh rebuild | 115.120584 ms / 190.216875 ms | 5.250 µs / 5.375 µs | 21,927.73× / 35,389.19× | yes | PASS |
| `work_item.search` | Priority grouping | Warm WorkListSession cached priority groups; excludes cold/fresh rebuild | 417.290917 ms / 503.352417 ms | 4.791 µs / 4.875 µs | 87,098.92× / 103,251.78× | yes | PASS |
| `work_item.search` | Assignee grouping | Warm WorkListSession cached assignee groups; excludes cold/fresh rebuild | 443.033250 ms / 739.123958 ms | 4.833 µs / 15.250 µs | 91,668.37× / 48,467.14× | yes | PASS |
| `work_item.search` | Source grouping | Warm WorkListSession cached source groups; excludes cold/fresh rebuild | 354.513708 ms / 608.225291 ms | 4.666 µs / 4.750 µs | 75,978.08× / 128,047.43× | yes | PASS |
| `work_item.search` | Hierarchy + descendant aggregates | Warm WorkListSession cached hierarchy matrix; excludes cold/fresh rebuild | 290.248125 ms / 356.257250 ms | 4.667 µs / 4.833 µs | 62,191.58× / 73,713.48× | yes | PASS |
| `work_item.search` | Board status columns | Warm WorkListSession cached Board projection; excludes cold/fresh rebuild | 77.213875 ms / 109.848166 ms | 4.375 µs / 4.667 µs | 17,648.89× / 23,537.21× | yes | PASS |
| `work_item.search` | Timeline geometry | Warm WorkListSession cached Timeline projection; excludes cold/fresh rebuild | 570.453583 ms / 704.303875 ms | 10.084 µs / 10.208 µs | 56,570.17× / 68,995.29× | yes | PASS |
| `workflow.gates.explain` | W64 provider-fact read | PostgreSQL fact-read slice | 68.613125 / 107.149125 ms | 17.091375 / 21.653125 ms | 4.01× / 4.95× | yes | PASS |
| `workflow.pipeline.get` | immutable pipeline cache | Warm server Core only; excludes gRPC/TLS/FFI/MCP/UI | 18.540250 / 19.374250 ms | 0.250125 / 0.317125 ms | 74.12× / 61.09× | yes | PASS |
| `github.sync.reconcile` | `apply_page` set-based writes | PostgreSQL write path; 1 warm-up | 137.852084 / 146.856292 ms | 39.332500 / 42.172416 ms | 3.50× / 3.48× | no | PASS |

解释边界：

- `project.snapshot` 的 ≥100× 仅适用于 client cache canonical JSON reuse adapter path。FFI owned-buffer 子路径只有 28.11× / 25.27×，完整 snapshot capability 未达标。
- `task.get` 的主运行达到 215.02× / 148.10×，但一次保留重复运行仅 p50 198.00×、p95 96.41×，所以不是 `capability_achieved`。
- `task.history` 的 4 次重复运行均通过，但仍是 Core API warm path。
- `task.search` 的两个 RuntimeIndex 测量属于 AppModel-derived task filtering，不代表完整 RPC。
- `workflow.pipeline.get` 是安全修复后的 warm server Core cache，74.12× / 61.09×，因此是 `missed`。
- `work_item.search` 的 9 条 Work List 矩阵测量仅覆盖 warm cached narrow path（1000×）；fresh rebuild 仅 1.90×–28.06× p50 / 2.37×–43.50× p95，且完整 capability 边界未测，因此 classification 是 `narrow_path_achieved` 而非 `capability_achieved`。

## Narrow / non-capability evidence

| Observation | Result | Honest boundary |
| --- | ---: | --- |
| MCP warm `tools/list` | 231.66× | 非 catalog capability；无 p50/p95，排除 process/stdio |
| MCP 1 MiB tool result | 2.19× | 非 catalog capability；受 text mirror + `structuredContent` 双表示限制 |
| `project.audit` PostgreSQL slice | 22.92× | pgbench 平均值；排除 auth/Core/gRPC/client/UI |
| Pipeline source-content statements | 768× fewer | 仅 statement count；不是 end-to-end latency |
| Work List presentation cache | cache counter | 3 次 uncached 与 50 次 warm read 不是可比 workload；无 p50/p95/frame trace |
| `project.snapshot` FFI owned buffer | 28.11× / 25.27× | 必要 C-buffer copy 子路径；保留为 subpath info，不参与 adapter 达标 |

## Baseline-only observations

`baseline-2026-12-13.json` 保留 7 个 baseline observations；其中 3 项目前只有 baseline，没有同边界 optimized after，因此不能计算速度倍数。其余项还另有独立 before/after measurement。

| Capability | Workload | p50 / p95 |
| --- | --- | ---: |
| `project.list` | `cli-project-list` | 21.304917 / 22.944250 ms |
| `project.overview` | `cli-project-overview` | 21.542458 / 22.621708 ms |
| `task.search` | `cli-task-search` | 21.835125 / 24.644625 ms |
| `task.get` | `cli-task-get` | 23.614333 / 36.915375 ms |
| `mindmap.get` | `cli-mindmap-get` | 21.341000 / 22.480083 ms |
| `project.audit` | `cli-project-audit` | 22.056500 / 23.250667 ms |
| `task.history` | `cli-task-history` | 23.185000 / 25.929958 ms |

## 已合并输入

| PR | 输入 | 矩阵处理 |
| ---: | --- | --- |
| #396 | 69-capability matrix + benchmark harness | 保留 coverage、policy、7 个 CLI baselines |
| #397 | MCP warm tools cache / single-pass JSON-RPC encoding | 记录为非 capability narrow observation |
| #398 | Work List presentation cache | 记录为 cache counter，不计算 UI capability 100× |
| #399 | bounded audit SQL + indexes | 记录为 PostgreSQL SQL slice，classification 仍非 capability-level |
| #400 | Pipeline source-content batching | statement-count submetric，不是 p50/p95 |
| #401 | 初步独立 Acceptance | 保留历史结论；当前最终结论由 [Final Acceptance](acceptance-2026-12-13.md) 更新 |
| #402 | Workflow provider fact batching | 计入 `workflow.gates.explain` 的可比 p50/p95；`missed` |
| #404 | compact `project.overview` | 计入可比 p50/p95；`missed` |
| #405 | People Schedule / Calendar RuntimeIndex | 计入 `task.search` narrow paths；`narrow_path_achieved` |
| #406 | GitHub sync `apply_page` batching | 计入可比 p50/p95；`missed`，且 warm-up 只有 1 次，gate eligible=no |
| #403 | client canonical snapshot JSON cache + FFI owned buffer | snapshot client cache 为 `project.snapshot` narrow path；FFI miss 作为 subpath info |
| #407 | bounded immutable pipeline cache | 计入 `workflow.pipeline.get` server Core warm path；`missed` |
| #409 | compact `task.get` / `task.history` Core projections | 两项均为 Core warm narrow paths；保留 `task.get` repeatability caveat |

## Pending input

无。PR #403、#407、#409 均已合并并纳入上述边界。

## 生成与检查

```bash
python3 scripts/runtime_capability_matrix.py
python3 scripts/runtime_capability_matrix.py --check
PYTHONPATH=scripts python3 -m unittest test_runtime_performance_matrix test_runtime_benchmark
python3 scripts/check_capability_catalog.py
./scripts/check-r0.sh
```

`overrides.v1.json` 现在保存 classification、comparable measurements、narrow observations、evidence inputs 和 pending input；`capability-matrix.json` / `.md` 必须由生成器产生，不能手工修改。

## 相关 Issue

- Feature：#389
- Matrix / harness：#390
- Server/Data：#391
- Client/FFI/MCP/CLI：#392
- SwiftUI：#393
- Workflow/Pipeline/Sync：#394
- Acceptance：#395
- Work List matrix 1000×：#447
- Final acceptance evidence: [PASS WITH EXCEPTIONS](acceptance-2026-12-13.md)
