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
description: 记录 Kshift 69 项 runtime capability 的性能矩阵、测量口径、现有全局基线和 benchmark harness。
---

# Kshift runtime capability performance matrix

## 结论

矩阵已经自动覆盖 catalog 的全部 **69 项 capability**。首轮真实 CLI loopback 基线已测量 7 项；当前没有任何一项具备 capability-specific 的 100× before/after 证据。现有全局压力数据保留为参考，不冒充单项能力基线。

这意味着：

- 已建立不可漏项、不可虚报的性能矩阵。
- 已建立可执行的 benchmark harness 和 baseline/after 比较器。
- 7 项已有真实 baseline，62 项明确标记为 `not_measured`。
- 真正的 100× 结论必须由各 owner Task 的原始样本替换。

## 100× 口径

| 场景 | 目标 |
| --- | --- |
| Rust CPU / JSON / FFI / SQL 本地路径 | Kshift 自身 p50 与 p95 均达到 100× |
| PostgreSQL 本地路径 | 使用固定数据库、fixture、连接池和隔离级别后，自身开销达到 100× |
| SwiftUI | 只对 Kshift 自身计算、投影和主线程阻塞计时；受系统渲染帧上限约束的项不得伪造 100× |
| GitHub / TLS / 远端网络 | 只考核 Kshift internal overhead；provider RTT 单独记录并标记 `external-bound` |

达标必须同时满足：

1. baseline 与 after 使用同一 workload、fixture、并发、机器和 OS。
2. 最少 5 次 warm-up、30 次测量。
3. p50 和 p95 都达到 100×。
4. correctness、权限、freshness、幂等和 evidence 测试通过。
5. 原始 JSON 可复现，不能只提交摘要。

## 当前覆盖

- Capability：69/69
- `measured`：7
- `not_measured`：62
- 外部边界能力：23
- Owner participation：
  - #391 Server/Data：24 项
  - #392 Client/FFI/MCP/CLI：68 项
  - #393 SwiftUI runtime：53 项
  - #394 Workflow/Pipeline/GitHub sync：44 项
  - #390 Matrix 与 harness：全局基础能力
- Acceptance：#395

完整数据见：

- `capability-matrix.md`
- `capability-matrix.json`
- `overrides.v1.json`
- `benchmark-plan.v1.json`
- `existing-baselines.v1.json`

## 首轮单项基线（CLI / TLS loopback）

| Capability | p50 | p95 | Throughput |
| --- | ---: | ---: | ---: |
| `project.list` | 21.305 ms | 22.944 ms | 46.94/s |
| `project.overview` | 21.542 ms | 22.622 ms | 46.42/s |
| `task.search` | 21.835 ms | 24.645 ms | 45.80/s |
| `task.get` | 23.614 ms | 36.915 ms | 42.35/s |
| `mindmap.get` | 21.341 ms | 22.480 ms | 46.86/s |
| `project.audit` | 22.057 ms | 23.251 ms | 45.34/s |
| `task.history` | 23.185 ms | 25.930 ms | 43.13/s |

这些读数来自 `baseline-2026-12-13.json`，使用 `fixtures/tls` 和固定一项目/一任务 mock server；每个 workload 5 次 warm-up、30 次测量。它们包含 CLI 进程启动、TLS、gRPC 和固定 fixture，因此用于 CLI 端到端边界，不能被当成纯 Core CPU 时间。

## Server/Data P5K follow-up

Issue #391 在确定性 P5K PostgreSQL fixture 上为 `project.overview` 增加了
server-side compact projection。旧路径先加载完整 snapshot，新路径在单条授权
SQL 中计算计数：

- p50：`24.266583 ms -> 0.822625 ms`，**29.50×**
- p95：`27.208791 ms -> 1.016375 ms`，**26.77×**

该结果未达到 100× gate，原始 30 个样本、fixture 和复现命令见
[`issue-391-project-overview`](../issue-391-project-overview/README.md)。

## Scout reports

- `scouts/server-data.md`
- `scouts/client-ffi.md`
- `scouts/swiftui.md`
- `scouts/workflow-sync.md`

## 已有全局基线（仅参考）

| 数据 | p50 / 平均 | p95 | 局限 |
| --- | ---: | ---: | --- |
| R4/R5 aggregate command latency | 20.39 ms | 63.87 ms | 聚合命令，不是按 capability |
| R4/R5 network event delay | 522 ms | 994 ms | loopback 容量测试 |
| iOS board horizontal scroll | 2.952 s 平均 | — | XCTest，不是帧耗时 |
| iOS sheet open/close | 7.357 s 平均 | — | XCTest，不是帧耗时 |

## 运行方式

生成并校验完整矩阵：

```bash
python3 scripts/runtime_capability_matrix.py
python3 scripts/runtime_capability_matrix.py --check
```

运行 benchmark plan：

```bash
python3 scripts/runtime_benchmark.py run \
  --plan docs/evidence/runtime-performance/benchmark-plan.v1.json \
  --output docs/evidence/runtime-performance/baseline.json
```

比较 baseline 和 after：

```bash
python3 scripts/runtime_benchmark.py compare \
  --baseline docs/evidence/runtime-performance/baseline.json \
  --after docs/evidence/runtime-performance/after.json \
  --output docs/evidence/runtime-performance/comparison.json
```

## 当前限制

- `benchmark-plan.v1.json` 的 workload 列表为空，直到各 owner Task 提供真实 fixture 和命令。
- 现有全局证据不能拆分为 69 项 capability 的独立读数。
- 对外部边界不允许声称完整墙钟时间达到 100×。
- 这一轮没有在生产数据库或真实 GitHub 仓库上执行破坏性压力测试。

## 相关 Issue

- Feature：#389
- Matrix / harness：#390
- Server/Data：#391
- Client/FFI/MCP/CLI：#392
- SwiftUI：#393
- Workflow/Pipeline/Sync：#394
- Acceptance：#395
