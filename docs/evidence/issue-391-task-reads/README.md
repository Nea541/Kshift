---
slug: /evidence/issue-391-task-reads
title: Issue #391 compact task.get and task.history projections
type: report
status: complete
updated: "2026-12-14"
keywords:
  - performance
  - postgresql
  - task.get
  - task.history
  - server
description: Deterministic P5K before/after evidence for compact task server projections.
---

# Issue #391 compact task.get and task.history projections

## Result

The compact read path removes the full `ProjectSnapshot` load from both
capabilities. A cold task summary uses one authorization-and-task SQL statement.
A cold task history uses one statement snapshot for current
membership/active-user authorization, project revision, task visibility, and the
project's latest 100 audit rows. Warm reads revalidate authorization and project
revision, then use a weighted bounded revision-pinned cache.

Primary same-fixture run: PostgreSQL 18.6, release profile, 5 warm-up and 30
measured samples per path.

| Capability | Before p50 | After p50 | p50 speedup | Before p95 | After p95 | p95 speedup |
| --- | ---: | ---: | ---: | ---: | ---: | ---: |
| `task.get` | 23.106125 ms | 0.107458 ms | **215.02x** | 25.096875 ms | 0.169458 ms | **148.10x** |
| `task.history` | 22.998791 ms | 0.136375 ms | **168.64x** | 25.377916 ms | 0.188625 ms | **134.54x** |

Both p50 and p95 pass the 100x gate in the primary run. Raw samples are in
[benchmark.json](benchmark.json).

This is a **Core API warm-path benchmark**. It does not include CLI process
startup, TLS transport, FFI framing, or UI rendering. The cold first call,
including first-use database/pool work, was `6.238250 ms` for `task.get` and
`1.552333 ms` for `task.history`; the 100x claim is limited to the measured warm
path.

## Repeatability

Four independent normal-priority runs are retained in `benchmark.json` and
`repeat-1.json` through `repeat-3.json`. [repeatability.json](repeatability.json)
contains their exact p50/p95 values.

- `task.history`: 4/4 runs passed both percentiles; minimum p50/p95 was
  `168.64x` / `133.32x`.
- `task.get`: 3/4 runs passed both percentiles; minimum passing p50/p95 was
  `182.46x` / `125.26x`. One retained run missed only the p95 gate at `96.41x`
  while p50 passed at `198.00x`.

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
- Cold task history reads current membership/active-user authorization, project
  revision, task visibility, and audit rows from the same PostgreSQL statement
  snapshot. Revocation cannot pass a warm cache entry at an unchanged revision.
- A cache hit is accepted only after rechecking current authorization and project
  revision. Supported writes advance project revision, making old entries
  unreachable.
- Summary and history caches retain both a 4,096-entry cap and weighted byte
  budgets of 16 MiB / 32 MiB. LRU eviction tracks estimated key/value and heap
  allocation bytes; oversized entries are not cached.
- Retention persists recoverable `audit_log.project_revision` values before
  deleting their `change_event` rows, so cold and warm history return the same
  revision evidence after retention.

`0019_audit_summary_label.sql` is numbered after #407's reserved `0018`. It
materializes the existing audit label fallback as a generated column and
backfills recoverable audit revisions. Snapshot and history reads therefore avoid
detoasting every before/after JSON payload while preserving the exact fallback
precedence.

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
| Runtime read cache unit tests | PASS; 3/3 |
| Strict workspace Clippy with `-D warnings` | PASS |
| `./scripts/check-r0.sh` | PASS |
| Capability catalog | PASS; 69 capabilities / 50 RPCs |
| Reverse coverage | PASS; 69 capabilities / 50 RPCs / 50 client methods |
| `buf lint` | PASS |
| `buf breaking --against origin/main` | PASS |
| PostgreSQL service integration | PASS; 14/14 |
| PostgreSQL migration integration | PASS; 4/4 |
| Client TLS | PASS; 4/4 |
| MCP protocol | PASS; 6/6 |
| CLI/PostgreSQL/TLS/FFI conformance | PASS; 1/1 |
