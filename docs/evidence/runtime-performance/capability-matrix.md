---
slug: /evidence/runtime-performance/capability-matrix
title: Kshift Runtime Capability Performance Matrix
type: report
status: in_progress
updated: "2026-12-14"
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

- Catalog SHA-256: `4ff94cea208889c8fd0a0353d1f8ec51ee5aebd3c7e921d678b8aa6331fd08aa`
- Catalog RPCs: **50**
- Capabilities: **69**
- External-bound capabilities: **23**
- Classification: `{"capability_achieved": 0, "missed": 4, "narrow_path_achieved": 5, "not_measured": 60}`
- Measurement state: `{"baseline_only": 3, "before_after_measured": 9, "unmeasured": 57}`
- Comparable measurements: **18**
- Baseline observations: **7**
- Narrow/non-capability observations: **6**
- Owner participation: `{"390": 1, "391": 24, "392": 68, "393": 53, "394": 44}`

## Classification policy

- `capability_achieved`: a gate-eligible, comparable `catalog_capability` workload has both p50 and p95 at least 100× faster.
- `narrow_path_achieved`: a gate-eligible narrow path reaches 100×, but the capability-level boundary remains unmeasured.
- `missed`: a comparable before/after measurement exists and does not meet the capability-level gate.
- `not_measured`: no comparable before/after p50/p95 exists. Baseline-only data remains visible below.
- Adapter, cache-counter, warm UI, SQL-slice and statement-count evidence is never promoted to capability-level 100×.

## Comparable before/after measurements

| Capability | Measurement | Scope class | Before p50 / p95 | After p50 / p95 | Speedup p50 / p95 | Gate eligible | Correctness | Caveat |
| --- | --- | --- | ---: | ---: | ---: | --- | --- | --- |
| `github.sync.reconcile` | `apply-page-set-based-postgresql` | narrow_path | 137.852084 ms / 146.856292 ms → 39.332500 ms / 42.172416 ms | 3.504788× / 3.482283× | no | PASS | — |
| `project.overview` | `compact-server-projection-p5k` | narrow_path | 24.266583 ms / 27.208791 ms → 822.625 µs / 1.016375 ms | 29.498961× / 26.770425× | yes | PASS | — |
| `project.snapshot` | `snapshot-client-cache-canonical-json-warm` | narrow_path | 4.437439 ms / 4.655385 ms → 14.328125 ns / 29.296875 ns | 309701.291167× / 158903.8× | yes | PASS | Adapter-only path. FFI-owned-buffer subpath remains below target at 28.11x p50 / 25.27x p95; no full capability claim. |
| `task.get` | `task-get-compact-core-warm-p5k` | narrow_path | 23.106125 ms / 25.096875 ms → 107.458 µs / 169.458 µs | 215.024707× / 148.100857× | yes | PASS | 4-run repeatability: 3/4 passed both percentiles; one retained run missed p95 at 96.41x while p50 was 198.00x. Classification remains narrow_path_achieved, never capability_achieved. |
| `task.history` | `task-history-compact-core-warm-p5k` | narrow_path | 22.998791 ms / 25.377916 ms → 136.375 µs / 188.625 µs | 168.643747× / 134.541636× | yes | PASS | 4/4 repeat runs passed both percentiles; minimum observed p50/p95 was 168.64x / 133.32x. |
| `task.search` | `runtime-index-people-schedule-warm` | narrow_path | 414.412125 ms / 644.495834 ms → 127.750 µs / 141.834 µs | 3243.930528× / 4544.015074× | yes | PASS | — |
| `task.search` | `runtime-index-calendar-warm` | narrow_path | 236.320292 ms / 362.052041 ms → 265.375 µs / 371.958 µs | 890.514525× / 973.368071× | yes | PASS | — |
| `work_item.search` | `worklist-matrix-list-rows-warm` | narrow_path | 473.036833 ms / 741.403542 ms → 5.208 µs / 5.375 µs | 90828.884985× / 137935.542698× | yes | PASS | Issue #447 warm cached subitem reaches p50/p95 >= 1000x; fresh presentation rebuild is diagnostic only (1.90x-28.06x p50, 2.37x-43.50x p95) and is not a capability-level claim. |
| `work_item.search` | `worklist-matrix-table-rows-warm` | narrow_path | 108.998708 ms / 123.215709 ms → 5.292 µs / 5.459 µs | 20596.883598× / 22571.113574× | yes | PASS | Issue #447 warm cached subitem reaches p50/p95 >= 1000x; fresh presentation rebuild is diagnostic only (1.90x-28.06x p50, 2.37x-43.50x p95) and is not a capability-level claim. |
| `work_item.search` | `worklist-matrix-search-status-warm` | narrow_path | 115.120584 ms / 190.216875 ms → 5.250 µs / 5.375 µs | 21927.730286× / 35389.186047× | yes | PASS | Issue #447 warm cached subitem reaches p50/p95 >= 1000x; fresh presentation rebuild is diagnostic only (1.90x-28.06x p50, 2.37x-43.50x p95) and is not a capability-level claim. |
| `work_item.search` | `worklist-matrix-group-priority-warm` | narrow_path | 417.290917 ms / 503.352417 ms → 4.791 µs / 4.875 µs | 87098.91818× / 103251.777846× | yes | PASS | Issue #447 warm cached subitem reaches p50/p95 >= 1000x; fresh presentation rebuild is diagnostic only (1.90x-28.06x p50, 2.37x-43.50x p95) and is not a capability-level claim. |
| `work_item.search` | `worklist-matrix-group-assignee-warm` | narrow_path | 443.033250 ms / 739.123958 ms → 4.833 µs / 15.250 µs | 91668.373681× / 48467.144787× | yes | PASS | Issue #447 warm cached subitem reaches p50/p95 >= 1000x; fresh presentation rebuild is diagnostic only (1.90x-28.06x p50, 2.37x-43.50x p95) and is not a capability-level claim. |
| `work_item.search` | `worklist-matrix-group-source-warm` | narrow_path | 354.513708 ms / 608.225291 ms → 4.666 µs / 4.750 µs | 75978.077154× / 128047.429684× | yes | PASS | Issue #447 warm cached subitem reaches p50/p95 >= 1000x; fresh presentation rebuild is diagnostic only (1.90x-28.06x p50, 2.37x-43.50x p95) and is not a capability-level claim. |
| `work_item.search` | `worklist-matrix-hierarchy-subitems-warm` | narrow_path | 290.248125 ms / 356.257250 ms → 4.667 µs / 4.833 µs | 62191.58453× / 73713.48024× | yes | PASS | Issue #447 warm cached subitem reaches p50/p95 >= 1000x; fresh presentation rebuild is diagnostic only (1.90x-28.06x p50, 2.37x-43.50x p95) and is not a capability-level claim. |
| `work_item.search` | `worklist-matrix-board-status-warm` | narrow_path | 77.213875 ms / 109.848166 ms → 4.375 µs / 4.667 µs | 17648.885714× / 23537.211485× | yes | PASS | Issue #447 warm cached subitem reaches p50/p95 >= 1000x; fresh presentation rebuild is diagnostic only (1.90x-28.06x p50, 2.37x-43.50x p95) and is not a capability-level claim. |
| `work_item.search` | `worklist-matrix-timeline-geometry-warm` | narrow_path | 570.453583 ms / 704.303875 ms → 10.084 µs / 10.208 µs | 56570.168881× / 68995.28556× | yes | PASS | Issue #447 warm cached subitem reaches p50/p95 >= 1000x; fresh presentation rebuild is diagnostic only (1.90x-28.06x p50, 2.37x-43.50x p95) and is not a capability-level claim. |
| `workflow.gates.explain` | `workflow-provider-fact-read-w64` | narrow_path | 68.613125 ms / 107.149125 ms → 17.091375 ms / 21.653125 ms | 4.014488× / 4.948437× | yes | PASS | — |
| `workflow.pipeline.get` | `pipeline-immutable-cache-p256-w64-server-core` | narrow_path | 18.540250 ms / 19.374250 ms → 250.125 µs / 317.125 µs | 74.123938× / 61.093417× | yes | PASS | Exact cold/warm JSON byte equality passed after cache invalidation and freshness safety tests. This is a warm server Core path, not a catalog capability-level result. |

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
| `project.snapshot` | read | grpc, core, client, ffi, ui | #391 | #391, #392, #393 | no | **narrow_path_achieved** | Client snapshot-cache canonical JSON reuse only; excludes TLS/gRPC, complete snapshot RPC, FFI owned-buffer materialization, MCP stdio, process startup, network and UI. | docs/evidence/issue-392-client-ffi-performance/round2.md, docs/evidence/issue-392-client-ffi-performance/round2.json, docs/evidence/issue-392-client-ffi-performance/round2-benchmark.txt |
| `task.batch_update` | write | grpc, core, client, ffi, cli, ui | #391 | #391, #392, #393 | no | **not_measured** | — | — |
| `task.create` | write | grpc, core, client, ffi, cli, ui | #391 | #391, #392, #393 | no | **not_measured** | — | — |
| `task.delete` | destructive | grpc, core, client, ffi, cli, ui | #391 | #391, #392, #393 | no | **not_measured** | — | — |
| `task.get` | read | grpc, core, client, cli, mcp, ui | #391 | #391, #392, #393 | no | **narrow_path_achieved** | Core API warm read path on local PostgreSQL P5K; excludes CLI process startup, TLS/gRPC transport, FFI framing, MCP stdio and UI rendering. | docs/evidence/issue-391-task-reads/README.md, docs/evidence/issue-391-task-reads/benchmark.json, docs/evidence/issue-391-task-reads/repeatability.json, docs/evidence/runtime-performance/baseline-2026-12-13.json |
| `task.history` | read | grpc, core, client, cli, ui | #391 | #391, #392, #393 | no | **narrow_path_achieved** | Core API warm read path on local PostgreSQL P5K; excludes CLI process startup, TLS/gRPC transport, FFI framing, MCP stdio and UI rendering. | docs/evidence/issue-391-task-reads/README.md, docs/evidence/issue-391-task-reads/benchmark.json, docs/evidence/issue-391-task-reads/repeatability.json, docs/evidence/runtime-performance/baseline-2026-12-13.json |
| `task.search` | read | grpc, core, client, cli, mcp, ui | #391 | #391, #392, #393 | no | **narrow_path_achieved** | Warm 30-day Calendar count derivation only; excludes first build, SwiftUI layout, GPU, accessibility, launch and network., Warm AppModel-derived People Schedule rows and person/day cells only; excludes first build, SwiftUI layout, GPU, accessibility, launch and network. | docs/evidence/runtime-performance/issue-393-runtime-index/README.md, docs/evidence/runtime-performance/issue-393-runtime-index/benchmark.txt, docs/evidence/runtime-performance/baseline-2026-12-13.json |
| `task.update` | write | grpc, core, client, ffi, cli, ui | #391 | #391, #392, #393 | no | **not_measured** | — | — |
| `work_item.search` | read | core, client, ui | #390 | #390, #392, #393 | no | **narrow_path_achieved** | Work List Board status columns. Warm WorkListSession cached read only; baseline is the legacy full matrix presentation rebuild over a prebuilt reference index. Excludes WorkItemProjection construction, fresh query rebuild, SwiftUI layout/rendering, Accessibility, GPU and network., Work List List matrix: status grouping with priority sort. Warm WorkListSession cached read only; baseline is the legacy full matrix presentation rebuild over a prebuilt reference index. Excludes WorkItemProjection construction, fresh query rebuild, SwiftUI layout/rendering, Accessibility, GPU and network., Work List Table matrix: status/priority filtering, status grouping with due-date sort. Warm WorkListSession cached read only; baseline is the legacy full matrix presentation rebuild over a prebuilt reference index. Excludes WorkItemProjection construction, fresh query rebuild, SwiftUI layout/rendering, Accessibility, GPU and network., Work List Timeline date-range and bar geometry. Warm WorkListSession cached read only; baseline is the legacy full matrix presentation rebuild over a prebuilt reference index. Excludes WorkItemProjection construction, fresh query rebuild, SwiftUI layout/rendering, Accessibility, GPU and network., Work List assignee grouping matrix. Warm WorkListSession cached read only; baseline is the legacy full matrix presentation rebuild over a prebuilt reference index. Excludes WorkItemProjection construction, fresh query rebuild, SwiftUI layout/rendering, Accessibility, GPU and network., Work List hierarchy expansion and descendant aggregates. Warm WorkListSession cached read only; baseline is the legacy full matrix presentation rebuild over a prebuilt reference index. Excludes WorkItemProjection construction, fresh query rebuild, SwiftUI layout/rendering, Accessibility, GPU and network., Work List priority grouping matrix. Warm WorkListSession cached read only; baseline is the legacy full matrix presentation rebuild over a prebuilt reference index. Excludes WorkItemProjection construction, fresh query rebuild, SwiftUI layout/rendering, Accessibility, GPU and network., Work List search matrix: full-text search with status grouping. Warm WorkListSession cached read only; baseline is the legacy full matrix presentation rebuild over a prebuilt reference index. Excludes WorkItemProjection construction, fresh query rebuild, SwiftUI layout/rendering, Accessibility, GPU and network., Work List source grouping matrix. Warm WorkListSession cached read only; baseline is the legacy full matrix presentation rebuild over a prebuilt reference index. Excludes WorkItemProjection construction, fresh query rebuild, SwiftUI layout/rendering, Accessibility, GPU and network. | docs/evidence/runtime-performance/issue-447-worklist-matrix-1000x/README.md, docs/evidence/runtime-performance/issue-447-worklist-matrix-1000x/worklist-matrix-1000x.json, docs/evidence/runtime-performance/issue-447-worklist-matrix-1000x/benchmark.txt, docs/evidence/issue-393-swiftui-performance/README.md, docs/evidence/issue-393-swiftui-performance/large-cache-benchmark.txt |
| `workflow.binding.commit` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | no | **not_measured** | — | — |
| `workflow.binding.preview` | read | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | no | **not_measured** | — | — |
| `workflow.binding.sources` | read | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | **not_measured** | — | — |
| `workflow.evidence.record` | write | grpc, core, client, ffi | #394 | #392, #394 | no | **not_measured** | — | — |
| `workflow.gates.explain` | read | grpc, core, client, ffi, mcp, ui | #394 | #392, #393, #394 | no | **missed** | Workflow provider-fact database read slice only; excludes gRPC/TLS, PostgreSQL connection setup, roster loading and the complete workflow gates RPC. | docs/evidence/issue-394-workflow-sync-performance/workflow-fact-batch.md, docs/evidence/issue-394-workflow-sync-performance/workflow-fact-batch-benchmark.txt |
| `workflow.instance.create` | write | grpc, core, client, ffi | #394 | #392, #394 | no | **not_measured** | — | — |
| `workflow.instance.get` | read | grpc, core, client, ffi, mcp, ui | #394 | #392, #393, #394 | no | **not_measured** | — | — |
| `workflow.pipeline.get` | read | grpc, core, client, ffi, mcp, ui | #394 | #392, #393, #394 | no | **missed** | Server Core API with immutable warm cache on local PostgreSQL only; excludes gRPC/TLS, client/FFI, MCP process boundaries and UI rendering. | docs/evidence/issue-394-workflow-sync-performance/pipeline-cache.md, docs/evidence/issue-394-workflow-sync-performance/pipeline-cache-benchmark.json, docs/evidence/issue-394-workflow-sync-performance/pipeline-cache-tests.txt, docs/evidence/issue-394-workflow-sync-performance/README.md, docs/evidence/issue-394-workflow-sync-performance/source-batch-tests.txt |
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
| `project-snapshot-ffi-owned-buffer` | `project.snapshot` | **missed** | cached canonical JSON plus required owned C-buffer materialization | 4437438.8125 ns/call → 157873.703125 ns/call (28.107523×) | PASS | p95 speedup is 25.27x; retained as subpath information and never used to claim the parent adapter 100x result. | docs/evidence/issue-392-client-ffi-performance/round2.md, docs/evidence/issue-392-client-ffi-performance/round2.json |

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

- None.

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
- #403 `28e3d039d84ab212046e1ce2143307121fe69ad1`: Snapshot canonical JSON cache and FFI buffer ownership
- #407 `e1cba2dca214eed81ada67e09c3ae4cecf762ab3`: Bounded immutable workflow.pipeline.get cache
- #409 `614e37c2ffb6619ee73d4af2498adbccb6ec820e`: Compact task.get and task.history Core projections
