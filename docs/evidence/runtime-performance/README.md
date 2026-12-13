---
slug: /evidence/runtime-performance
title: Kshift runtime capability performance matrix
type: report
status: in_progress
updated: "2026-12-13"
keywords:
  - performance
  - capability matrix
  - benchmark
  - 100x
  - p50
  - p95
description: 记录 Kshift 69 项 runtime capability 的可比性能证据、baseline、narrow-path 结果和 100x 分类。
---

# Kshift runtime capability performance matrix

## 结论

矩阵继续覆盖 catalog 的全部 **69 项 capability**，并将 merged evidence 按测量边界重新归类。当前没有任何 catalog capability 达到 capability-level 100×。

- Classification：`capability_achieved=0`、`narrow_path_achieved=1`、`missed=3`、`not_measured=65`
- Measurement state：`before_after_measured=4`、`baseline_only=5`、`unmeasured=60`
- Comparable before/after measurements：5（位于 4 项 capability）
- Baseline observations：7
- Narrow / non-capability observations：5
- External-bound capabilities：23
- Catalog：69 capabilities / 48 RPCs
- Catalog SHA-256：`c10605f55fc45f1d95ae61b61f0d068b107f95d414dfb1f0e80b61db172138ed`

完整机器数据见 `capability-matrix.json`，可读矩阵见 `capability-matrix.md`。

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
| `task.search` | People Schedule warm RuntimeIndex | AppModel-derived task filtering/index reads only | 414.412125 / 644.495834 ms | 0.127750 / 0.141834 ms | 3,243.93× / 4,544.02× | yes | PASS |
| `task.search` | Calendar warm RuntimeIndex | AppModel-derived task filtering/index reads only | 236.320292 / 362.052041 ms | 0.265375 / 0.371958 ms | 890.51× / 973.37× | yes | PASS |
| `workflow.gates.explain` | W64 provider-fact read | PostgreSQL fact-read slice | 68.613125 / 107.149125 ms | 17.091375 / 21.653125 ms | 4.01× / 4.95× | yes | PASS |
| `github.sync.reconcile` | `apply_page` set-based writes | PostgreSQL write path; 1 warm-up | 137.852084 / 146.856292 ms | 39.332500 / 42.172416 ms | 3.50× / 3.48× | no | PASS |

`task.search` 之所以分类为 `narrow_path_achieved`，是因为两个 merged RuntimeIndex 测量复用 filtered task/person/date indexes，属于 AppModel-derived task filtering。它们不代表完整 `task.search` RPC、`task.get`、snapshot transport、FFI、SwiftUI frame 或端到端交互提升 100×。`task.get` 没有单独 benchmark，因此未被提升。

## Narrow / non-capability evidence

| Observation | Result | Honest boundary |
| --- | ---: | --- |
| MCP warm `tools/list` | 231.66× | 非 catalog capability；无 p50/p95，排除 process/stdio |
| MCP 1 MiB tool result | 2.19× | 非 catalog capability；受 text mirror + `structuredContent` 双表示限制 |
| `project.audit` PostgreSQL slice | 22.92× | pgbench 平均值；排除 auth/Core/gRPC/client/UI |
| Pipeline source-content statements | 768× fewer | 仅 statement count；不是 end-to-end latency |
| Work List presentation cache | cache counter | 3 次 uncached 与 50 次 warm read 不是可比 workload；无 p50/p95/frame trace |

## Baseline-only observations

以下 7 项来自 `baseline-2026-12-13.json`，每个 workload 5 次 warm-up、30 次测量，包含 Debug CLI、TLS、gRPC 和固定 mock fixture。它们没有同边界 optimized after，因此不能计算速度倍数。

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
| #401 | 独立 Acceptance | 保留 `PASS WITH EXCEPTIONS` 的诚实边界 |
| #402 | Workflow provider fact batching | 计入 `workflow.gates.explain` 的可比 p50/p95；`missed` |
| #404 | compact `project.overview` | 计入可比 p50/p95；`missed` |
| #405 | People Schedule / Calendar RuntimeIndex | 计入 `task.search` narrow paths；`narrow_path_achieved` |
| #406 | GitHub sync `apply_page` batching | 计入可比 p50/p95；`missed`，且 warm-up 只有 1 次，gate eligible=no |

## Pending input

PR **#403**（`project.snapshot` client cache / FFI buffer optimization）仍为 OPEN，未合并。其 adapter 结果未写入矩阵；`project.snapshot` 保持 `not_measured`。合并后必须在同一 fixture、environment、concurrency、samples、warm-up 和 metric 下补齐 before/after p50/p95，并重新生成矩阵。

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
