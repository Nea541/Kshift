---
slug: /evidence/issue-391-project-overview
title: Issue #391 project.overview compact projection benchmark
type: report
status: complete
updated: "2026-12-13"
keywords:
  - performance
  - postgresql
  - project.overview
  - server
description: Deterministic P5K before/after evidence for the compact project.overview server projection.
---

# Issue #391 project.overview compact projection benchmark

## Result

The capability now has a dedicated additive `GetProjectOverview` path. The
server authorizes the caller and computes member/task/status/priority counts in
one PostgreSQL statement, without loading task descriptions, assignees,
dependencies, or audit payloads.

Same P5K fixture, release profile, PostgreSQL 18.6, 5 warm-up and 30 measured
samples:

| Path | p50 | p95 | Throughput |
| --- | ---: | ---: | ---: |
| Before: full snapshot then in-memory projection | 24.266583 ms | 27.208791 ms | 41.208933/s |
| After: direct compact PostgreSQL projection | 0.822625 ms | 1.016375 ms | 1,215.620726/s |
| Improvement | **29.50x** | **26.77x** | **29.50x** |

The 100x gate is **not met** on p50 or p95, so this evidence does not claim a
capability-level 100x result. The raw 30 samples are in `benchmark.json`.

## Fixture

`scripts/benchmark-project-overview.sh` creates an isolated database and seeds:

- 1 project and 100 project members.
- 5,000 active tasks with deterministic status and priority distribution.
- 5,000 task-assignee rows and 4,999 task-dependency rows.
- 100 bounded audit rows with before/after JSON payloads.
- Deterministic UUIDs and timestamps; `VACUUM (ANALYZE)` runs before measurement.

The benchmark verifies that the direct result equals the old snapshot-derived
projection for project metadata, revision, member count, task count, status
counts, and priority counts. It also rejects an unexpected P5K shape.

## Work avoided

The before path executes authorization, members, tasks, two relation reads, and
bounded audit reads inside a transaction before projecting counts in memory. The
after path executes one authorization-and-count SQL statement. This statement
reduction is descriptive only; the measured result above is the latency metric.

`0017_project_overview_covering_index.sql` adds an active-task
`(project_id, status, priority)` partial index so count reads can use an
index-only scan after normal vacuum visibility.

## Reproduce

```bash
BENCH_DATABASE_URL='postgresql:///postgres' \
  ./scripts/benchmark-project-overview.sh
```

The command writes `docs/evidence/issue-391-project-overview/benchmark.json` and
requires PostgreSQL 18 plus a disposable maintenance database. No GitHub or
external network latency is included.

## Verification

Actual command output is captured in `verification.txt` and `r0.txt`.

| Check | Result |
| --- | --- |
| `cargo fmt --all -- --check` | PASS |
| Strict clippy for server/client/CLI/MCP all targets | PASS |
| `./scripts/check-r0.sh` | PASS |
| Capability catalog / reverse coverage | PASS; 69 capabilities / 48 RPCs / 47 client methods |
| `buf lint` and `buf breaking --against origin/main` | PASS |
| PostgreSQL migration integration | PASS; 3/3 |
| Server service integration | PASS; 12/12 |
| Client TLS compact-overview path | PASS; 1/1 |
| MCP protocol suite | PASS; 6/6 |
| CLI/PostgreSQL/TLS/FFI conformance | PASS; 1/1 |
| Core API conformance | PASS; 2/2 |
| Affected-library unit suites | PASS; 96 passed, 1 existing ignored benchmark |
