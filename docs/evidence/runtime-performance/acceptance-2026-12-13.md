---
slug: /evidence/runtime-performance/acceptance-2026-12-13
title: Kshift runtime performance program acceptance
type: acceptance
status: accepted-with-exceptions
updated: "2026-12-14"
owner: "@wyz541"
keywords:
  - performance
  - acceptance
  - capability matrix
  - 100x
description: Final independent acceptance of Feature #389 and tasks #390-#394 at main 0602c872, including all merged performance evidence.
---

# Kshift runtime performance program acceptance

## Verdict

**PASS WITH EXCEPTIONS**

The final program has a reproducible 69/69 capability matrix and honest, scope-limited performance evidence. It does **not** support a blanket claim that every Kshift runtime capability improved 100x.

| Final check | Result |
| --- | --- |
| Catalog capability count | **69** |
| Catalog RPC count | **50** |
| Matrix coverage | **69/69** |
| `capability_achieved` | **0** |
| `narrow_path_achieved` capability rows | **4** |
| Narrow-path measurements at >=100x | **5** |
| `missed` capability rows | **4** |
| `not_measured` capability rows | **61** |
| External-bound capabilities | **23** |
| Measured before/after capability rows | 8 |
| Raw comparable measurements | 9 |
| Final verdict | **PASS WITH EXCEPTIONS** |

The machine-readable record is [`acceptance-2026-12-13.json`](acceptance-2026-12-13.json). It contains the complete 69-row coverage matrix, all narrow and missed measurements, repeat-miss evidence, external-bound IDs, unmeasured IDs and executed checks.

## Review Target

| Field | Value |
| --- | --- |
| Reviewed main commit | `0602c8725ee020fd7d56ae2a2c581fc380c1d9ba` |
| Branch | `issue/395-runtime-performance-acceptance` |
| Worktree | `/Users/wyz/repo/_worktrees/Kshift/issue-395-runtime-performance-acceptance` |
| Feature | #389 |
| Tasks | #390, #391, #392, #393, #394 |
| Acceptance | #395 |
| Host | Apple M1 Max, arm64 |
| OS | macOS 27.0.1 |
| Rust | 1.99.1 |
| Swift | 6.4.2 |
| PostgreSQL | 18.6, local |

All performance Program PRs were verified as merged and ancestors of final `main`:

| Task | PR | Merge commit | Reviewed contribution |
| --- | ---: | --- | --- |
| #390 | #396 | `34dc4e6d` | 69-capability matrix and benchmark harness |
| #392 | #397 | `03a2937b` | MCP tools cache and single-pass JSON-RPC encoding |
| #393 | #398 | `8eae7d35` | Work List presentation cache |
| #391 | #399 | `a0fdc262` | Bounded audit SQL and indexes |
| #394 | #400 | `67d8190a` | Pipeline source-content batching |
| #395 | #401 | `2ae3140d` | Preliminary acceptance, superseded by this final review |
| #394 | #402 | `fd4bdab1` | Workflow provider-fact batching |
| #392 | #403 | `28e3d039` | Canonical snapshot JSON cache and FFI buffer ownership |
| #391 | #404 | `057c49ef` | Compact `project.overview` projection |
| #393 | #405 | `089290a1` | People Schedule and Calendar RuntimeIndex |
| #394 | #406 | `e3ef1bf8` | GitHub `apply_page` set-based writes |
| #394 | #407 | `e1cba2dc` | Bounded `workflow.pipeline.get` cache after safety hardening |
| #390 | #408 | `0602c872` | Final matrix integration |
| #391 | #409 | `614e37c2` | Compact `task.get` and `task.history` Core projections |

## Matrix Validation

The generator and promotion guard are fail-closed:

- all 69 catalog capability IDs appear exactly once in matrix order;
- duplicate capability IDs fail generation;
- baseline and after records must share fixture, environment, concurrency, sample count, warm-up count and metric;
- a narrow-path result cannot be labelled `capability_achieved`;
- RuntimeIndex evidence is pinned to `task.search` and cannot be attached to `project.snapshot`;
- `capability_achieved=0` because no catalog-boundary workload has comparable p50 and p95 results of at least 100x.

Catalog SHA-256: `4ff94cea208889c8fd0a0353d1f8ec51ee5aebd3c7e921d678b8aa6331fd08aa`.

## Four Narrow-Path Rows

Four capability rows qualify as `narrow_path_achieved`. `task.search` contributes two measurements, so there are five narrow measurements total. Every measurement below is gate-eligible and exceeds 100x for both p50 and p95, but none is a capability-level result.

| Capability | Measurement | Before / after p50 | p50 | Before / after p95 | p95 | Enforced scope |
| --- | --- | ---: | ---: | ---: | ---: | --- |
| `project.snapshot` | Client cache canonical JSON reuse | 4.437439 ms / 14.33 ns | **309,701.29x** | 4.655385 ms / 29.30 ns | **158,903.80x** | Adapter-only warm cache; #403 excludes full RPC, TLS/gRPC, FFI owned buffer, MCP stdio, process startup, network and UI |
| `task.get` | Compact Core task summary | 23.106125 ms / 0.107458 ms | **215.02x** | 25.096875 ms / 0.169458 ms | **148.10x** | Warm Core API on P5K; excludes CLI process, TLS/gRPC, FFI, MCP stdio and UI |
| `task.history` | Compact Core task history | 22.998791 ms / 0.136375 ms | **168.64x** | 25.377916 ms / 0.188625 ms | **134.54x** | Warm Core API on P5K; excludes CLI process, TLS/gRPC, FFI, MCP stdio and UI |
| `task.search` | People Schedule RuntimeIndex | 414.412125 ms / 0.127750 ms | **3,243.93x** | 644.495834 ms / 0.141834 ms | **4,544.02x** | Warm AppModel-derived rows and person/day cells only; excludes first build, layout, GPU, accessibility, launch and network |
| `task.search` | Calendar RuntimeIndex | 236.320292 ms / 0.265375 ms | **890.51x** | 362.052041 ms / 0.371958 ms | **973.37x** | Warm 30-day count derivation only; excludes first build, layout, GPU, accessibility, launch and network |

### Required Scope Guards

- **#403 is adapter-only.** The `project.snapshot` 100x evidence is client snapshot-cache canonical JSON reuse. The FFI owned-buffer path is only 28.11x/25.27x and is not promoted.
- **#405 is warm derived computation only.** People Schedule and Calendar results exclude their first index/projection build and all SwiftUI layout, rendering, GPU, accessibility, launch and network time.
- **#409 is Core warm-path evidence only.** `task.get` and `task.history` exclude CLI startup and complete transport/UI boundaries. The retained repeatability record contains one real `task.get` miss: p50 198.00x, p95 **96.41x**. It remains visible and prevents stronger promotion.
- **#407 remains missed after safety hardening.** The bounded immutable pipeline cache was re-measured after active-connection, source-freshness, invalidation and 64 MiB cache-budget fixes at **74.12x p50 / 61.09x p95**. It is classified `missed`, not `narrow_path_achieved`.

## Four Missed Rows

| Capability | Scope | p50 | p95 | Status |
| --- | --- | ---: | ---: | --- |
| `project.overview` | Compact Server Core/PostgreSQL projection | 29.50x | 26.77x | `missed` |
| `workflow.gates.explain` | W64 provider-fact PostgreSQL read slice | 4.01x | 4.95x | `missed` |
| `workflow.pipeline.get` | Safety-hardened warm server Core cache | 74.12x | 61.09x | `missed` |
| `github.sync.reconcile` | PostgreSQL `apply_page` write path | 3.50x | 3.48x | `missed`; warm-up count does not satisfy the general gate |

## Non-Promoted Narrow Observations

| Observation | Result | Why it is not a catalog capability 100x |
| --- | ---: | --- |
| MCP warm `tools/list` | 231.66x | Cross-cutting adapter microbenchmark; no 30-sample p50/p95; excludes MCP process/stdio |
| MCP 1 MiB tool result | 2.19x | Representation-bound by intentional text mirror plus `structuredContent` |
| `project.audit` SQL slice | 22.92x | PostgreSQL average only; excludes auth, Core, gRPC, client and UI |
| Pipeline source-content statements | 768x fewer | Statement-count submetric only; no max-graph end-to-end latency |
| Work List presentation cache | Counter proof | Uncached and warm-read workloads are not directly comparable; no Instruments frame trace |
| FFI owned-buffer materialization | 28.11x / 25.27x | Required C-buffer copy subpath; below 100x and excluded from the parent adapter claim |

## External-Bound and Unmeasured Work

**23 capabilities are external-bound.** Their future acceptance must measure Kshift-owned internal overhead separately from GitHub, Actions, TLS or network RTT.

```text
github.authorization.get                 github.authorization.register
github.comment.create                    github.discussion.create
github.issue.create                      github.issue.set_assignees
github.issue.set_labels                  github.issue.set_milestone
github.issue.set_state                   github.operation.abandon
github.operation.reconcile               github.operation.retry
github.pull_request.create               github.repositories.list
github.repository.import                 github.source.get
github.sync.reconcile                    github.sync.status.get
github.watch                             workflow.binding.sources
workflow.transition.automation.execute   workflow.transition.automation.prepare
workflow.transition.automation.recover
```

**61 of 69 capabilities remain `not_measured` at the capability boundary.** Three of those also have baseline-only CLI observations. The complete ID list is stored in `unmeasured_capabilities.capability_ids` in the JSON.

## Migration Order

Migration numbering is unique:

- migration count: **19**;
- duplicate SQLx version prefixes: **0**;
- `0018_pipeline_cache_revision.sql`: unique;
- `0019_audit_summary_label.sql`: unique;
- numeric order: `0018` then `0019`.

## Independent Checks

| Command | Result |
| --- | --- |
| `python3 scripts/runtime_capability_matrix.py --check` | PASS: matrix current, 69 capabilities |
| `PYTHONPATH=scripts python3 -m unittest test_runtime_performance_matrix test_runtime_benchmark` | PASS: 12/12 |
| `python3 scripts/check_capability_catalog.py` | PASS: 69 capabilities / 50 RPCs |
| `python3 scripts/check_reverse_coverage.py` | PASS: 69 capabilities / 50 RPCs / 50 client methods / 57 FFI symbols / 21 utilities |
| `python3 scripts/check_ui_capability_boundaries.py` | PASS: 2 platforms / 62 mappings / 15 exceptions |
| Migration filename uniqueness audit | PASS: 19 migrations, no duplicate versions |
| All runtime-performance and Issue #391-#394 `SHA256SUMS` | PASS |
| `./scripts/check-r0.sh` | PASS |
| `git diff --check` | PASS |

## Remaining Gaps

1. Produce capability-level fixtures and comparable 30-sample before/after evidence for the 61 `not_measured` capabilities.
2. Measure the 23 external-bound capabilities at the Kshift-owned internal boundary while reporting provider time separately.
3. Add peak-memory, allocation and Instruments evidence for launch, layout, rendering, Work List, Board, Calendar, People Schedule and pipeline-detail opening.
4. Measure an end-to-end CLI path that includes process startup, TLS, gRPC, client and MCP where applicable; the current CLI baseline does not prove 100x.
5. Produce end-to-end Pipeline evidence across gRPC/TLS, client/FFI, MCP and UI. The safe server Core cache remains below 100x.
6. Keep the #409 repeat miss, #407 74.12x/61.09x result and every adapter/statement/counter-only observation visible until superseded by stronger same-boundary evidence.

## Final Statement

This acceptance approves the **matrix, evidence quality and scope-limited performance results** of the merged program. It does not approve the original blanket “all runtime capabilities 100x” objective.

The correct final technical claim is:

> Kshift has a complete 69-capability performance matrix, four capability rows with five credible scope-limited narrow-path results of at least 100x for p50 and p95, four measured rows that remain below the 100x gate, and 61 capabilities still unmeasured at the capability boundary. No catalog capability currently qualifies as a capability-level 100x achievement.
