---
slug: /evidence/runtime-performance/acceptance-2026-12-13
title: Kshift runtime performance program acceptance
type: acceptance
status: accepted-with-exceptions
updated: "2026-12-13"
owner: "@wyz541"
keywords:
  - performance
  - acceptance
  - capability matrix
  - 100x
description: Independent acceptance review of Feature #389 and tasks #390-#394 at merged main 8eae7d3.
---

# Kshift runtime performance program acceptance

## Verdict

**PASS WITH EXCEPTIONS**

The matrix, harnesses, and reported optimizations are reproducible and the focused correctness checks pass. The result does **not** support a blanket claim that Kshift runtime capabilities improved 100x:

- catalog coverage is **69/69**;
- **7** capabilities have a real CLI/TLS-loopback baseline but no optimized after result;
- **62** capabilities remain unmeasured at the capability boundary;
- no catalog capability has a same-fixture 30-sample before/after result with both p50 and p95 at least 100x;
- three narrow paths have at least 100x evidence, but their scope is explicitly smaller than the capability-level acceptance gate.

The machine-readable record is [`acceptance-2026-12-13.json`](acceptance-2026-12-13.json). It contains the complete 69-row coverage matrix and all capability lists.

## Review Target

| Field | Value |
| --- | --- |
| Reviewed commit | `8eae7d35235f1f7435906d6b9fe2c79a94db9cd3` |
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

Merged implementations reviewed:

| Task | PR | Merge commit |
| --- | ---: | --- |
| #390 matrix and harness | #396 | `34dc4e6` |
| #391 bounded audit query | #399 | `a0fdc26` |
| #392 MCP adapter | #397 | `03a2937` |
| #393 Work List cache | #398 | `8eae7d3` |
| #394 Pipeline source batching | #400 | `67d8190` |

## Matrix Result

| Check | Result |
| --- | --- |
| Catalog capability count | 69 |
| Matrix capability count | 69 |
| Missing IDs | 0 |
| Duplicate IDs | 0 |
| Matrix statuses | 7 `measured`; 62 `not_measured` |
| External-bound entries | 23 |
| Owner participation | #390: 1; #391: 24; #392: 68; #393: 53; #394: 44 |
| Generator | PASS |
| Generated-file check | PASS |

The generator and check returned:

```text
wrote runtime performance matrix: 69 capabilities
runtime performance matrix is current: 69 capabilities
```

Owner counts overlap by design because one capability can have a primary owner plus client, UI, or workflow owners.

## At Least 100x: Narrow Paths Only

No item in `achieved_100x_items.catalog_capability_level` is present.

| Narrow item | Related capability | Metric | Before | After | Result | Scope limit |
| --- | --- | --- | ---: | ---: | ---: | --- |
| MCP warm `tools/list` | Cross-cutting MCP adapter | in-process JSON-RPC encoding | 108,143.47 ns/call | 577.23 ns/call | **187.35x** | Not a catalog capability; excludes process startup/stdio; microbenchmark, not p50/p95 |
| Work List cached presentation read | `work_item.search` | repeated App-owned presentation read | 699.70 ms derived per uncached read | 0.01129 ms per warm cached read | **61,956.82x derived** | Counter gate proves one build; not an Instruments frame trace or end-to-end UI measure |
| Pipeline source-content SQL | `workflow.pipeline.get` | sequential SQL statements at 256 objects | 768 | 1 | **768x fewer statements** | Statement-count submetric only; no max-graph end-to-end latency claim |

The MCP and Work List results are credible for the paths they measure. They cannot be promoted to catalog capability-level 100x results because they do not satisfy the matrix's same-workload, same-environment, 30-sample p50/p95 gate.

## Measured Below 100x

| Item | Metric | Before | After | Speedup | Correctness | Limit |
| --- | --- | ---: | ---: | ---: | --- | --- |
| `project.audit` SQL slice | pgbench, one client | 12.175 ms | 0.552 ms | **22.06x** | Bounded order, revision recovery, label fallback, task history, migration indexes passed | Excludes Core, gRPC, client, UI |
| MCP 1 MiB tool result | in-process JSON-RPC encoding | 1,621,959.59 ns | 931,232.50 ns | **1.74x** | Exact legacy/optimized byte equality passed | Adapter microbenchmark; not a catalog capability |
| `workflow.pipeline.get` small integration | PostgreSQL/TLS/gRPC/client/FFI/MCP test wall time | 1.51 s median | 1.50 s median | **1.01x** | Pipeline unit and integration tests passed | Five-object fixture; setup/transport dominate |
| Work List cold cache build | cached cold presentation build | 699.70 ms derived uncached single read | 573.29 ms | **1.22x derived** | Cache counters and invalidation passed | Informational derivation, not a formal benchmark |

The independent audit rerun produced these representative plans and latencies:

```text
pre-index-old   latency=12.175 ms
post-index-old  latency=2.768 ms
post-index-new  latency=0.552 ms
```

This confirms the recorded 22.92x result at the same order of magnitude and still stays below the 100x gate.

## Baseline-Only Capabilities

These seven rows have a real p50/p95 baseline from the checked-in TLS-loopback CLI benchmark but no optimized after result:

| Capability | p50 | p95 | Throughput |
| --- | ---: | ---: | ---: |
| `project.list` | 21.305 ms | 22.944 ms | 46.94/s |
| `project.overview` | 21.542 ms | 22.262 ms | 46.42/s |
| `task.search` | 21.835 ms | 24.645 ms | 45.80/s |
| `task.get` | 23.614 ms | 36.915 ms | 42.35/s |
| `mindmap.get` | 21.341 ms | 22.480 ms | 46.86/s |
| `project.audit` | 22.057 ms | 23.251 ms | 45.34/s |
| `task.history` | 23.185 ms | 25.930 ms | 43.13/s |

No speedup factor is assigned to these rows because doing so without a comparable after run would be fabricated.

## External-Bound Scope

The matrix marks 23 capabilities as external-bound. They still require a Kshift internal-overhead benchmark, but provider/network/process RTT is excluded from the 100x target:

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

## Unmeasured Capabilities

**62 of 69** capabilities remain `not_measured` at their capability boundary. The complete list is in `unmeasured_capabilities.capability_ids` in the JSON.

Partial subpath evidence exists only for:

- `project.snapshot`, `project.audit`, and `task.history`: shared bounded-audit SQL work;
- `work_item.search`: Work List presentation cache;
- `workflow.pipeline.get`: source-content statement batching.

Partial evidence is not promoted to a completed capability result. `attachment.add` remains exposure-planned without a runnable capability boundary.

## Commands And Results

| Command | Result |
| --- | --- |
| `python3 scripts/runtime_capability_matrix.py` | PASS: 69 capabilities |
| `python3 scripts/runtime_capability_matrix.py --check` | PASS: matrix current |
| `PYTHONPATH=scripts python3 -m unittest test_runtime_performance_matrix test_runtime_benchmark` | PASS: 6/6 |
| `./scripts/rust-toolchain.sh run cargo test -q -p kshift-mcp` | PASS: 13 passed, 1 ignored |
| MCP release warm benchmark | PASS: `tools/list` 187.35x; 1 MiB result 1.74x; byte equality |
| `./scripts/build-ffi.sh macos` | PASS |
| `KSHIFT_FFI_PATH="$PWD/.build/ffi/macos/libkshift_ffi.a" swift test --filter WorkListSessionTests` | PASS: 14/14; 10,006-item counters |
| `KSHIFT_FFI_PATH="$PWD/.build/ffi/macos/libkshift_ffi.a" swift test` | PASS: full Swift suite exited 0 |
| `./scripts/rust-toolchain.sh run cargo test -q -p kshift-server pipeline` | PASS: 32 unit + 1 PostgreSQL/TLS integration |
| Audit service integration with `TEST_DATABASE_URL=postgresql://localhost/postgres` | PASS: 1/1 with real PostgreSQL |
| Audit migration/index integration with the same database URL | PASS: 1/1 |
| `BENCH_DURATION_SECS=3 ./scripts/benchmark-audit-snapshot-query.sh` | PASS: 12.175 ms → 0.552 ms, 22.06x |
| `./scripts/check-r0.sh` | PASS: docs, schemas, catalog, UI/platform boundaries, reverse coverage, and release examples validated |

An initial PostgreSQL test invocation without `TEST_DATABASE_URL` reported a pass after skipping the database. It was not accepted as integration evidence; the test was rerun against `postgresql://localhost/postgres` and passed. `postgresql:///postgres` is not parseable by this sqlx harness because it has no host.

## Task-Level Assessment

| Task | Assessment |
| --- | --- |
| #390 | Matrix and harness are complete and reproducible. Peak-memory evidence is still missing. |
| #391 | Bounded-audit SQL optimization is real at 22.06x, but not a capability-level 100x result. |
| #392 | MCP `tools/list` wins narrowly; affected per-capability matrix rows were not replaced with full before/after evidence. |
| #393 | Work List repeated-computation cache is well tested; it is not a full SwiftUI frame or interaction performance proof. |
| #394 | Pipeline source-content SQL count drops 768x; small end-to-end integration is flat and sync/webhook remains unmeasured. |

## Remaining Acceptance Gaps

1. Produce capability-level workload fixtures and 30-sample before/after JSON for the 62 unmeasured capabilities.
2. Measure 23 external-bound capabilities at the Kshift internal boundary while reporting provider time separately.
3. Run the full 69-row matrix comparison and require both p50 and p95 speedups of at least 100x before setting any capability status to `achieved`.
4. Replace adapter microbenchmarks and cache counters with p50/p95 gates where the matrix requires them.
5. Add peak RSS or allocation evidence to benchmark results.
6. Measure max-graph Pipeline latency with `EXPLAIN (ANALYZE, BUFFERS)` and end-to-end timing.
7. Add Instruments traces for SwiftUI launch, Work List, Board, Calendar, People Schedule, and detail opening.
8. Update each task's affected matrix rows with actual baseline and after references before closing the owner Issues.

## Final Statement

This acceptance approves the **evidence quality and narrow measured wins** of the merged performance program. It does not approve the original blanket “all capabilities 100x” objective. The correct current technical claim is:

> Kshift has a complete 69-capability performance matrix, one credible 22x SQL-slice improvement, three narrow ≥100x subpath demonstrations, and a reproducible harness for the remaining work. Most capability-level performance results are still unproven.
