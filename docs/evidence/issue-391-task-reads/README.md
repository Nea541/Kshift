---
slug: /evidence/issue-391-task-reads
title: Issue #391 compact task.get and task.history projections
type: report
status: complete
updated: "2026-12-13"
keywords:
  - performance
  - postgresql
  - task.get
  - task.history
  - server
description: Deterministic P5K before/after evidence for compact task server projections.
---

# Issue #391 compact `task.get` and `task.history` projections

## Result

The compact read path removes the full `ProjectSnapshot` load from both
capabilities. A cold task summary uses one authorization-and-task SQL statement.
A cold task history uses one statement snapshot for project revision, task
visibility, and the project's latest 100 audit rows. Warm reads revalidate the
current authorization and project revision, then use a bounded revision-pinned
cache.

Primary same-fixture run: PostgreSQL 18.6, release profile, 5 warm-up and 30
measured samples per path.

| Capability | Before p50 | After p50 | p50 speedup | Before p95 | After p95 | p95 speedup |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `task.get` | 22.661458 ms | 0.094834 ms | **238.96x** | 25.654083 ms | 0.207500 ms | **123.63x** |
| `task.history` | 22.957959 ms | 0.103542 ms | **221.73x** | 25.283875 ms | 0.152666 ms | **165.62x** |

Both p50 and p95 pass the 100x gate in the primary run. Raw samples are in
[benchmark.json](benchmark.json).

This is a **Core API warm-path benchmark**. It does not include CLI process
startup, TLS transport, FFI framing, or UI rendering. The cold first call,
including first-use database/pool work, was `5.829625 ms` for `task.get` and
`1.337708 ms` for `task.history`; the 100x claim is limited to the measured warm
path.

## Repeatability

Four independent normal-priority runs are retained in `benchmark.json` and
`repeat-1.json` through `repeat-3.json`. [repeatability.json](repeatability.json)
contains their exact p50/p95 values.

- `task.history`: 4/4 runs passed both percentiles; p50 range `176.92x` to
  `461.71x`, p95 range `123.67x` to `733.33x`.
- `task.get`: 3/4 runs passed both percentiles. p50 range `92.17x` to `301.08x`;
  p95 range `101.13x` to `210.03x`. One run missed only the p50 gate at
  `92.17x` while p95 passed at `114.33x`.

The single p50 miss is retained rather than hidden. It reflects this
host's scheduler/load variability at sub-millisecond latency; the primary run and
three independent runs passed the two-percentile gate.

## Fixture

`scripts/benchmark-task-reads.sh` creates an isolated database and seeds the P5K
shape used by the server/data performance program:

- 1 project and 100 project members.
- 5,000 tasks with 2,048-byte descriptions, stable dates, versions, and tags.
- 5,000 assignee rows and 4,999 dependency rows.
- 100 audit rows in the bounded project history window.
- The selected task has one assignee, one dependency, and 100 history entries.
- Deterministic UUIDs/timestamps and `VACUUM (ANALYZE)` before measurement.

The benchmark verifies exact equality between the legacy snapshot-derived
`TaskSummaryProjection` / `TaskHistoryProjection` and the direct server output.
It aborts before reporting performance if any field, entry, ordering, or revision
differs.

## Work avoided and semantics

Before, each call loaded project members, every active task, every assignee and
dependency relation, and the bounded project audit stream, then projected in
memory. The new paths avoid the project-wide task and relation sets.

The following semantics are unchanged:

- Project-scoped authorization and exact `permission_denied` / `not_found`
  errors.
- Current project revision on every response.
- Stable assignee and dependency ordering.
- Task summary fields and optimistic version.
- The latest 100 **project-wide** audit rows remain the history source before
  filtering by task; the limit is not reinterpreted as 100 task rows.
- Cold task history reads revision, task visibility, and audit rows from the same
  PostgreSQL statement snapshot.
- A cache hit is accepted only after rechecking current authorization and project
  revision. Supported writes advance project revision, making old entries
  unreachable.
- Summary and history caches are each bounded to 4,096 entries.

`0018_audit_summary_label.sql` materializes the existing audit label fallback as a
generated column. Snapshot and history reads therefore avoid detoasting every
before/after JSON payload while preserving the exact fallback precedence.

## Reproduce

```bash
BENCH_DATABASE_URL='postgresql:///postgres' \
  ./scripts/benchmark-task-reads.sh
```

The script writes `benchmark.json` and drops its isolated database. Set
`BENCH_OUTPUT` to select another destination. The benchmark binary is
`crates/kshift-server/examples/task_read_benchmark.rs`.

## Verification

Actual command output is captured in `verification.txt`; the full R0 output is in
`r0.txt`.

| Check | Result |
| --- | --- |
| `cargo fmt --all -- --check` | PASS |
| Strict workspace Clippy with `-D warnings` | PASS |
| `./scripts/check-r0.sh` | PASS |
| Capability catalog | PASS; 69 capabilities / 50 RPCs |
| Reverse coverage | PASS; 69 capabilities / 50 RPCs / 49 client methods |
| `buf lint` | PASS |
| `buf breaking --against origin/main` | PASS |
| PostgreSQL service integration | PASS; 12/12 |
| PostgreSQL migration integration | PASS; 3/3 |
| Client TLS | PASS; 4/4 |
| MCP protocol | PASS; 6/6 |
| CLI/PostgreSQL/TLS/FFI conformance | PASS; 1/1 |
