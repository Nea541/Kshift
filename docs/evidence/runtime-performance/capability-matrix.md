---
slug: /evidence/runtime-performance/capability-matrix
title: Kshift Runtime Capability Performance Matrix
type: report
status: in_progress
updated: "2026-12-13"
keywords:
  - performance
  - capability matrix
  - benchmark
  - 100x
description: Generated matrix for all runtime capabilities, comparable before/after measurements, narrow-path evidence and 100x classification.
---

# Kshift Runtime Capability Performance Matrix

> Generated from `capabilities/catalog.v1.json` and reviewed evidence. `not_measured` means no comparable before/after p50/p95 exists; it is not zero.

## Summary

- Catalog SHA-256: `c10605f55fc45f1d95ae61b61f0d068b107f95d414dfb1f0e80b61db172138ed`
- Capabilities: **69**
- External-bound capabilities: **23**
- Classification: `{"capability_achieved": 0, "missed": 3, "narrow_path_achieved": 1, "not_measured": 65}`
- Measurement state: `{"baseline_only": 6, "before_after_measured": 4, "unmeasured": 59}`
- Comparable measurements: **5**
- Baseline observations: **7**
- Narrow/non-capability observations: **5**
- Owner participation: `{"390": 1, "391": 24, "392": 68, "393": 53, "394": 44}`

## Classification policy

- `capability_achieved`: a gate-eligible, comparable `catalog_capability` workload has both p50 and p95 at least 100× faster.
- `narrow_path_achieved`: a gate-eligible narrow path reaches 100×, but the capability-level boundary remains unmeasured.
- `missed`: a comparable before/after measurement exists and does not meet the capability-level gate.
- `not_measured`: no comparable before/after p50/p95 exists. Baseline-only data remains visible below.
- Adapter, cache-counter, warm UI, SQL-slice and statement-count evidence is never promoted to capability-level 100×.

## Comparable before/after measurements

| Capability | Measurement | Scope class | Before p50 / p95 | After p50 / p95 | Speedup p50 / p95 | Gate eligible | Correctness |
| --- | --- | --- | ---: | ---: | ---: | --- | --- |
| `github.sync.reconcile` | `apply-page-set-based-postgresql` | narrow_path | 137.852084 ms / 146.856292 ms → 39.332500 ms / 42.172416 ms | 3.504788× / 3.482283× | no | PASS |
| `project.overview` | `compact-server-projection-p5k` | narrow_path | 24.266583 ms / 27.208791 ms → 822.625 µs / 1.016375 ms | 29.498961× / 26.770425× | yes | PASS |
| `project.snapshot` | `runtime-index-people-schedule-warm` | narrow_path | 414.412125 ms / 644.495834 ms → 127.750 µs / 141.834 µs | 3243.930528× / 4544.015074× | yes | PASS |
| `project.snapshot` | `runtime-index-calendar-warm` | narrow_path | 236.320292 ms / 362.052041 ms → 265.375 µs / 371.958 µs | 890.514525× / 973.368071× | yes | PASS |
| `workflow.gates.explain` | `workflow-provider-fact-read-w64` | narrow_path | 68.613125 ms / 107.149125 ms → 17.091375 ms / 21.653125 ms | 4.014488× / 4.948437× | yes | PASS |

## Capability matrix

| Capability | Effect | Surfaces | Primary owner | All owners | External-bound | Classification | Measurement scope | Evidence |
| --- | --- | --- | ---: | --- | --- | --- | --- | --- |
| `attachment.add` | write | — | #391 | #391 | no | **not_measured** | — | — |
| `event.watch` | read | grpc, core, client, ffi | #391 | #391, #392 | no | **not_measured** | — | — |
| `github.authorization.get` | read | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | **not_measured** | — | — |
| `github.authorization.register` | write | grpc, core, client | #394 | #392, #394 | yes | **not_measured** | — | — |
| `github.bindings.list` | read | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | no | **not_measured** | — | — |
| `github.comment.create` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | **not_measured** | — | — |
| `github.connection.configure` | write | grpc, core, client | #394 | #392, #394 | no | **not_measured** | — | — |
| `github.connections.list` | read | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | no | **not_measured** | — | — |
| `github.discussion.create` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | **not_measured** | — | — |
| `github.issue.create` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | **not_measured** | — | — |
| `github.issue.set_assignees` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | **not_measured** | — | — |
| `github.issue.set_labels` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | **not_measured** | — | — |
| `github.issue.set_milestone` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | **not_measured** | — | — |
| `github.issue.set_state` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | **not_measured** | — | — |
| `github.objects.list` | read | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | no | **not_measured** | — | — |
| `github.operation.abandon` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | **not_measured** | — | — |
| `github.operation.get` | read | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | no | **not_measured** | — | — |
| `github.operation.list` | read | grpc, core, client, ffi | #394 | #392, #394 | no | **not_measured** | — | — |
| `github.operation.reconcile` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | **not_measured** | — | — |
| `github.operation.retry` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | **not_measured** | — | — |
| `github.pull_request.create` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | **not_measured** | — | — |
| `github.repositories.list` | read | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | **not_measured** | — | — |
| `github.repository.bind` | write | grpc, core, client | #394 | #392, #394 | no | **not_measured** | — | — |
| `github.repository.import` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | **not_measured** | — | — |
| `github.source.get` | read | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | **not_measured** | — | — |
| `github.sync.reconcile` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | **missed** | PostgreSQL apply_page object/relation/tombstone write path; excludes GitHub RTT, worker scheduling and the complete sync RPC. | docs/evidence/issue-394-workflow-sync-performance/apply-page-batch.md, docs/evidence/issue-394-workflow-sync-performance/apply-page-batch-benchmark.txt |
| `github.sync.status.get` | read | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | **not_measured** | — | — |
| `github.watch` | read | grpc, core, client | #394 | #392, #394 | yes | **not_measured** | — | — |
| `mindmap.get` | read | grpc, core, client, cli, mcp | #391 | #391, #392 | no | **not_measured** | — | docs/evidence/runtime-performance/baseline-2026-12-13.json |
| `plan.predictions` | read | grpc, core, client, ffi, ui | #391 | #391, #392, #393 | no | **not_measured** | — | — |
| `plan.report` | read | grpc, core, client, ffi, ui | #391 | #391, #392, #393 | no | **not_measured** | — | — |
| `plan.rollback` | write | grpc, core, client, ffi, ui | #391 | #391, #392, #393 | no | **not_measured** | — | — |
| `plan.snapshot` | read | grpc, core, client, ffi, ui | #391 | #391, #392, #393 | no | **not_measured** | — | — |
| `plan.task.linked_reschedule` | write | grpc, core, client, ffi, ui | #391 | #391, #392, #393 | no | **not_measured** | — | — |
| `plan.task.linked_reschedule_preview` | read | grpc, core, client, ffi, ui | #391 | #391, #392, #393 | no | **not_measured** | — | — |
| `plan.task.reschedule` | write | grpc, core, client, ffi, ui | #391 | #391, #392, #393 | no | **not_measured** | — | — |
| `plan.task.set_status` | write | grpc, core, client, ffi, ui | #391 | #391, #392, #393 | no | **not_measured** | — | — |
| `project.audit` | read | grpc, core, client, cli, ui | #391 | #391, #392, #393 | no | **not_measured** | PostgreSQL bounded-audit SQL slice only; excludes auth, Core conversion, gRPC, client and UI. | docs/evidence/runtime-performance/issue-391-audit-query.md, docs/evidence/runtime-performance/issue-391-cli-contract.txt, docs/evidence/runtime-performance/baseline-2026-12-13.json |
| `project.create` | write | grpc, core, client, ffi, cli, ui | #391 | #391, #392, #393 | no | **not_measured** | — | — |
| `project.list` | read | grpc, core, client, ffi, cli, mcp, ui | #391 | #391, #392, #393 | no | **not_measured** | — | docs/evidence/runtime-performance/baseline-2026-12-13.json |
| `project.member.add` | write | grpc, core, client, ffi, cli | #391 | #391, #392 | no | **not_measured** | — | — |
| `project.overview` | read | grpc, core, client, cli, mcp | #391 | #391, #392 | no | **missed** | Server Core/PostgreSQL compact projection; excludes gRPC, client, CLI, MCP and UI. | docs/evidence/issue-391-project-overview/README.md, docs/evidence/issue-391-project-overview/benchmark.json, docs/evidence/issue-391-project-overview/verification.txt, docs/evidence/runtime-performance/baseline-2026-12-13.json |
| `project.snapshot` | read | grpc, core, client, ffi, ui | #391 | #391, #392, #393 | no | **narrow_path_achieved** | Warm 30-day Calendar count derivation only; excludes first build, SwiftUI layout, GPU, accessibility, launch and network., Warm AppModel-derived People Schedule rows and person/day cells only; excludes first build, SwiftUI layout, GPU, accessibility, launch and network. | docs/evidence/runtime-performance/issue-393-runtime-index/README.md, docs/evidence/runtime-performance/issue-393-runtime-index/benchmark.txt |
| `task.batch_update` | write | grpc, core, client, ffi, cli, ui | #391 | #391, #392, #393 | no | **not_measured** | — | — |
| `task.create` | write | grpc, core, client, ffi, cli, ui | #391 | #391, #392, #393 | no | **not_measured** | — | — |
| `task.delete` | destructive | grpc, core, client, ffi, cli, ui | #391 | #391, #392, #393 | no | **not_measured** | — | — |
| `task.get` | read | grpc, core, client, cli, mcp, ui | #391 | #391, #392, #393 | no | **not_measured** | — | docs/evidence/runtime-performance/baseline-2026-12-13.json |
| `task.history` | read | grpc, core, client, cli, ui | #391 | #391, #392, #393 | no | **not_measured** | — | docs/evidence/runtime-performance/baseline-2026-12-13.json |
| `task.search` | read | grpc, core, client, cli, mcp, ui | #391 | #391, #392, #393 | no | **not_measured** | — | docs/evidence/runtime-performance/baseline-2026-12-13.json |
| `task.update` | write | grpc, core, client, ffi, cli, ui | #391 | #391, #392, #393 | no | **not_measured** | — | — |
| `work_item.search` | read | core, client, ui | #390 | #390, #392, #393 | no | **not_measured** | App-owned repeated Work List presentation read; excludes complete UI frame and visual latency. | docs/evidence/issue-393-swiftui-performance/README.md, docs/evidence/issue-393-swiftui-performance/large-cache-benchmark.txt |
| `workflow.binding.commit` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | no | **not_measured** | — | — |
| `workflow.binding.preview` | read | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | no | **not_measured** | — | — |
| `workflow.binding.sources` | read | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | **not_measured** | — | — |
| `workflow.evidence.record` | write | grpc, core, client, ffi | #394 | #392, #394 | no | **not_measured** | — | — |
| `workflow.gates.explain` | read | grpc, core, client, ffi, mcp, ui | #394 | #392, #393, #394 | no | **missed** | Workflow provider-fact database read slice only; excludes gRPC/TLS, PostgreSQL connection setup, roster loading and the complete workflow gates RPC. | docs/evidence/issue-394-workflow-sync-performance/workflow-fact-batch.md, docs/evidence/issue-394-workflow-sync-performance/workflow-fact-batch-benchmark.txt |
| `workflow.instance.create` | write | grpc, core, client, ffi | #394 | #392, #394 | no | **not_measured** | — | — |
| `workflow.instance.get` | read | grpc, core, client, ffi, mcp, ui | #394 | #392, #393, #394 | no | **not_measured** | — | — |
| `workflow.pipeline.get` | read | grpc, core, client, ffi, mcp, ui | #394 | #392, #393, #394 | no | **not_measured** | Source-document/comment statement budget only; not pipeline graph traversal or end-to-end latency. | docs/evidence/issue-394-workflow-sync-performance/README.md, docs/evidence/issue-394-workflow-sync-performance/source-batch-tests.txt |
| `workflow.template.get` | read | grpc, core, client, ffi, mcp, ui | #394 | #392, #393, #394 | no | **not_measured** | — | — |
| `workflow.transition.automation.execute` | write | grpc, core, client | #394 | #392, #394 | yes | **not_measured** | — | — |
| `workflow.transition.automation.prepare` | write | grpc, core, client | #394 | #392, #394 | yes | **not_measured** | — | — |
| `workflow.transition.automation.recover` | write | grpc, core, client | #394 | #392, #394 | yes | **not_measured** | — | — |
| `workflow.transition.draft` | read | grpc, core, client, mcp | #394 | #392, #394 | no | **not_measured** | — | — |
| `workflow.transition.execute` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | no | **not_measured** | — | — |
| `workflow.transition.preview` | read | grpc, core, client, ffi, mcp, ui | #394 | #392, #393, #394 | no | **not_measured** | — | — |
| `workflow.transition.s3.challenge` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | no | **not_measured** | — | — |
| `workflow.transition.s3.commit` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | no | **not_measured** | — | — |
| `workflow.transition.s3.preview` | read | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | no | **not_measured** | — | — |

## Narrow and non-capability observations

| Observation | Related capability | Result | Metric | Before → after | Correctness | Gate limit | Evidence |
| --- | --- | --- | --- | ---: | --- | --- | --- |
| `mcp-tools-list-warm-adapter` | not a catalog capability | **narrow_path_achieved** | in-process serialized JSON-RPC bytes per call | 138104.658 ns/call → 596.158 ns/call (231.657657×) | PASS | No 30-sample p50/p95 comparison; excludes process startup and stdio transport. | docs/evidence/issue-392-client-ffi-performance/README.md, docs/evidence/issue-392-client-ffi-performance/warm-path-benchmark.txt |
| `mcp-tool-result-1mib` | not a catalog capability | **missed** | in-process JSON-RPC line encoding for a 1 MiB tool result | 2092609.585 ns/call → 956922.915 ns/call (2.186811×) | PASS | No p50/p95 samples; representation-bound by the intentional text mirror plus structuredContent. | docs/evidence/issue-392-client-ffi-performance/README.md, docs/evidence/issue-392-client-ffi-performance/warm-path-benchmark.txt |
| `project-audit-postgresql-slice` | `project.audit` | **missed** | pgbench single-client SQL latency average | 10.978 ms → 0.479 ms (22.92×) | PASS | Latency average only; no raw p50/p95 comparison and no capability-wide boundary. | docs/evidence/runtime-performance/issue-391-audit-query.md, docs/evidence/runtime-performance/issue-391-cli-contract.txt |
| `workflow-pipeline-source-content-statements` | `workflow.pipeline.get` | **submetric_achieved** | sequential source-content SQL statements for a 256-object bounded graph | 768 statements → 1 statement (768×) | PASS | Statement count only; the five-object integration was approximately flat and no max-graph p50/p95 exists. | docs/evidence/issue-394-workflow-sync-performance/README.md, docs/evidence/issue-394-workflow-sync-performance/source-batch-tests.txt |
| `worklist-presentation-cache-counter` | `work_item.search` | **counter_proof** | 10,006-item Work List projection/presentation cache reuse | 2085.01725 ms for three uncached builds → 0.554209 ms for fifty warm cached reads | PASS | The workloads are not directly comparable as before/after; no raw p50/p95 or Instruments frame trace. | docs/evidence/issue-393-swiftui-performance/README.md, docs/evidence/issue-393-swiftui-performance/large-cache-benchmark.txt |

## Baseline-only observations

| Capability | Workload | Surface | p50 / p95 | Samples | Reason | Evidence |
| --- | --- | --- | ---: | ---: | --- | --- |
| `mindmap.get` | `cli-mindmap-get` | cli | 21.341000 ms / 22.480083 ms | 30 | baseline only; no comparable optimized after result exists | docs/evidence/runtime-performance/baseline-2026-12-13.json |
| `project.audit` | `cli-project-audit` | cli | 22.056500 ms / 23.250667 ms | 30 | baseline only; no comparable optimized after result exists | docs/evidence/runtime-performance/baseline-2026-12-13.json |
| `project.list` | `cli-project-list` | cli | 21.304917 ms / 22.944250 ms | 30 | baseline only; no comparable optimized after result exists | docs/evidence/runtime-performance/baseline-2026-12-13.json |
| `project.overview` | `cli-project-overview` | cli | 21.542458 ms / 22.621708 ms | 30 | baseline only; no comparable optimized after result exists | docs/evidence/runtime-performance/baseline-2026-12-13.json |
| `task.get` | `cli-task-get` | cli | 23.614333 ms / 36.915375 ms | 30 | baseline only; no comparable optimized after result exists | docs/evidence/runtime-performance/baseline-2026-12-13.json |
| `task.history` | `cli-task-history` | cli | 23.185000 ms / 25.929958 ms | 30 | baseline only; no comparable optimized after result exists | docs/evidence/runtime-performance/baseline-2026-12-13.json |
| `task.search` | `cli-task-search` | cli | 21.835125 ms / 24.644625 ms | 30 | baseline only; no comparable optimized after result exists | docs/evidence/runtime-performance/baseline-2026-12-13.json |

## Pending inputs

- PR #403 project.snapshot client/FFI optimization is open and not merged: The server cannot promote unmerged adapter evidence. project.snapshot is already classified narrow_path_achieved only for the merged warm RuntimeIndex paths; the pending PR is excluded from all matrix comparisons.

## Evidence inputs

- #396 `34dc4e6df874b8becba99e3af49440c8fcbbcbba`: Runtime capability matrix and benchmark harness
- #397 `03a2937b60a60b8c3eb925446437786868723389`: MCP tools cache and single-pass response encoding
- #398 `8eae7d35235f1f7435906d6b9fe2c79a94db9cd3`: Work List presentation cache
- #399 `a0fdc262936fb217cdf3d623621bc1ce213f80b7`: Bounded audit SQL and indexes
- #400 `67d8190a3ba1eb5be0fbf853fa8991a91cafa7b6`: Pipeline source-content batching
- #401 `2ae3140dbfe3d6f1a489ac2b3db501572d90f6a8`: Independent runtime performance acceptance
- #402 `fd4bdab13291a776446f27013bbba0b50b89c94a`: Workflow provider fact batching
- #404 `057c49efa994d03fb3a16579b70d9aa3c0c07dd0`: Compact project.overview projection
- #405 `089290a13571d6429ebd4981dfa8294440614449`: People Schedule and Calendar RuntimeIndex
- #406 `e3ef1bf84396d536c11c24d7fe01809c59b856df`: GitHub sync apply_page set-based writes
