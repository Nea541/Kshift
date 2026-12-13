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
description: Generated matrix for all runtime capabilities, baselines, owner tasks and 100x measurement state.
---

# Kshift Runtime Capability Performance Matrix

> Generated from `capabilities/catalog.v1.json`. `not_measured` means no trustworthy capability-specific baseline exists yet; it is not zero.

## Summary

- Catalog SHA-256: `45621bf829945237c9a01a5308840eade37580ecfd251312bd1dcd8f46430fc7`
- Capabilities: **69**
- External-bound capabilities: **23**
- Status: `{"measured": 7, "not_measured": 62}`
- Owner participation: `{"390": 1, "391": 24, "392": 68, "393": 53, "394": 44}`

## Measurement policy

- Target is **100× Kshift self-owned overhead**, not external provider/network RTT.
- A capability is `achieved` only when raw before/after evidence exists for the same fixture, environment, concurrency, warm-up and Git SHA.
- Correctness, permission, freshness, idempotency and evidence semantics are mandatory guards.
- Low-latency operations must be batch-amplified; a single timer sample cannot establish 100×.

## Capability matrix

| Capability | Effect | Surfaces | Primary owner | All owners | External-bound | Baseline | Target | Status / evidence |
| --- | --- | --- | ---: | --- | --- | --- | --- | --- |
| `attachment.add` | write | — | #391 | #391 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `event.watch` | read | grpc, core, client, ffi | #391 | #391, #392 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `github.authorization.get` | read | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `github.authorization.register` | write | grpc, core, client | #394 | #392, #394 | yes | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `github.bindings.list` | read | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `github.comment.create` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `github.connection.configure` | write | grpc, core, client | #394 | #392, #394 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `github.connections.list` | read | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `github.discussion.create` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `github.issue.create` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `github.issue.set_assignees` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `github.issue.set_labels` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `github.issue.set_milestone` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `github.issue.set_state` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `github.objects.list` | read | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `github.operation.abandon` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `github.operation.get` | read | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `github.operation.list` | read | grpc, core, client, ffi | #394 | #392, #394 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `github.operation.reconcile` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `github.operation.retry` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `github.pull_request.create` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `github.repositories.list` | read | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `github.repository.bind` | write | grpc, core, client | #394 | #392, #394 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `github.repository.import` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `github.source.get` | read | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `github.sync.reconcile` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `github.sync.status.get` | read | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `github.watch` | read | grpc, core, client | #394 | #392, #394 | yes | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `mindmap.get` | read | grpc, core, client, cli, mcp | #391 | #391, #392 | no | p50 21.341 ms / p95 22.480 ms | 100×: p50 0.213410 ms / p95 0.224801 ms | measured; baseline-2026-12-13.json |
| `plan.predictions` | read | grpc, core, client, ffi, ui | #391 | #391, #392, #393 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `plan.report` | read | grpc, core, client, ffi, ui | #391 | #391, #392, #393 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `plan.rollback` | write | grpc, core, client, ffi, ui | #391 | #391, #392, #393 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `plan.snapshot` | read | grpc, core, client, ffi, ui | #391 | #391, #392, #393 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `plan.task.linked_reschedule` | write | grpc, core, client, ffi, ui | #391 | #391, #392, #393 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `plan.task.linked_reschedule_preview` | read | grpc, core, client, ffi, ui | #391 | #391, #392, #393 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `plan.task.reschedule` | write | grpc, core, client, ffi, ui | #391 | #391, #392, #393 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `plan.task.set_status` | write | grpc, core, client, ffi, ui | #391 | #391, #392, #393 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `project.audit` | read | grpc, core, client, cli, ui | #391 | #391, #392, #393 | no | p50 22.056 ms / p95 23.251 ms | 100×: p50 0.220565 ms / p95 0.232507 ms | measured; baseline-2026-12-13.json |
| `project.create` | write | grpc, core, client, ffi, cli, ui | #391 | #391, #392, #393 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `project.list` | read | grpc, core, client, ffi, cli, mcp, ui | #391 | #391, #392, #393 | no | p50 21.305 ms / p95 22.944 ms | 100×: p50 0.213049 ms / p95 0.229442 ms | measured; baseline-2026-12-13.json |
| `project.member.add` | write | grpc, core, client, ffi, cli | #391 | #391, #392 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `project.overview` | read | grpc, core, client, cli, mcp | #391 | #391, #392 | no | p50 21.542 ms / p95 22.622 ms | 100×: p50 0.215425 ms / p95 0.226217 ms | measured; baseline-2026-12-13.json |
| `project.snapshot` | read | grpc, core, client, ffi, ui | #391 | #391, #392, #393 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `task.batch_update` | write | grpc, core, client, ffi, cli, ui | #391 | #391, #392, #393 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `task.create` | write | grpc, core, client, ffi, cli, ui | #391 | #391, #392, #393 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `task.delete` | destructive | grpc, core, client, ffi, cli, ui | #391 | #391, #392, #393 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `task.get` | read | grpc, core, client, cli, mcp, ui | #391 | #391, #392, #393 | no | p50 23.614 ms / p95 36.915 ms | 100×: p50 0.236143 ms / p95 0.369154 ms | measured; baseline-2026-12-13.json |
| `task.history` | read | grpc, core, client, cli, ui | #391 | #391, #392, #393 | no | p50 23.185 ms / p95 25.930 ms | 100×: p50 0.231850 ms / p95 0.259300 ms | measured; baseline-2026-12-13.json |
| `task.search` | read | grpc, core, client, cli, mcp, ui | #391 | #391, #392, #393 | no | p50 21.835 ms / p95 24.645 ms | 100×: p50 0.218351 ms / p95 0.246446 ms | measured; baseline-2026-12-13.json |
| `task.update` | write | grpc, core, client, ffi, cli, ui | #391 | #391, #392, #393 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `work_item.search` | read | core, client, ui | #390 | #390, #392, #393 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `workflow.binding.commit` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `workflow.binding.preview` | read | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `workflow.binding.sources` | read | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | yes | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `workflow.evidence.record` | write | grpc, core, client, ffi | #394 | #392, #394 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `workflow.gates.explain` | read | grpc, core, client, ffi, mcp, ui | #394 | #392, #393, #394 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `workflow.instance.create` | write | grpc, core, client, ffi | #394 | #392, #394 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `workflow.instance.get` | read | grpc, core, client, ffi, mcp, ui | #394 | #392, #393, #394 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `workflow.pipeline.get` | read | grpc, core, client, ffi, mcp, ui | #394 | #392, #393, #394 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `workflow.template.get` | read | grpc, core, client, ffi, mcp, ui | #394 | #392, #393, #394 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `workflow.transition.automation.execute` | write | grpc, core, client | #394 | #392, #394 | yes | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `workflow.transition.automation.prepare` | write | grpc, core, client | #394 | #392, #394 | yes | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `workflow.transition.automation.recover` | write | grpc, core, client | #394 | #392, #394 | yes | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `workflow.transition.draft` | read | grpc, core, client, mcp | #394 | #392, #394 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `workflow.transition.execute` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `workflow.transition.preview` | read | grpc, core, client, ffi, mcp, ui | #394 | #392, #393, #394 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `workflow.transition.s3.challenge` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `workflow.transition.s3.commit` | write | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |
| `workflow.transition.s3.preview` | read | grpc, core, client, ffi, ui | #394 | #392, #393, #394 | no | not measured | 100× self_owned_p50_latency_ms | not_measured; — |

## Initial conclusions

- The catalog inventory is complete at 69/69.
- No capability currently has a capability-specific 100× baseline in this matrix.
- Existing global evidence remains useful but is not silently promoted to per-capability evidence:
  - `docs/r4-r5/evidence/2026-11-16-network-capacity.md`
  - `docs/evidence/performance.md`
- Each owner task must replace `not_measured` with raw baseline and optimized evidence before an achievement claim can be made.
