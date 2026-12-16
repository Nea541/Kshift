---
slug: /evidence/issue-394-workflow-sync-performance/apply-page-batch
title: Issue 394 GitHub sync apply_page batching
type: evidence
status: review
updated: "2026-12-13"
keywords:
  - GitHub sync
  - apply_page
  - PostgreSQL
  - N+1
  - performance
description: Records the set-based object, relation and tombstone write path for GitHub sync apply_page.
---

# Issue 394 GitHub sync apply_page batching

## Scope

This change replaces the per-object, per-relation and per-tombstone SQL loop in
`github::repository::apply_page` with a bounded set-based write path.

The measured page contains:

- 50 issue objects;
- 8 native relations per issue, for 400 relation rows on the page;
- 10 tombstones;
- an initial 60-object page used to create the same rows and 480 stored
  relations before the measured reconcile page;
- one GitHub binding and one local PostgreSQL transaction per page;
- 30 measured warm reconcile applications after one warm-up application.

The fixture is deterministic and runs on an ephemeral PostgreSQL 18.6 local
cluster with `fsync=off`, `synchronous_commit=off` and
`full_page_writes=off`. It intentionally excludes external GitHub RTT.

## Result

| Metric | Legacy loop at `fd4bdab` | Set-based path | Improvement |
| --- | ---: | ---: | ---: |
| p50 | 137.852 ms | 39.333 ms | **3.50× faster** |
| p95 | 146.856 ms | 42.172 ms | **3.48× faster** |
| PostgreSQL statements per apply | 1,422 | 18 | **79× fewer** |
| Semantic SHA-256 | `3ba4a142421442f88e8c37a2f1a7c284dc7767dd69409640a078e444432a935e` | `3ba4a142421442f88e8c37a2f1a7c284dc7767dd69409640a078e444432a935e` | **exact match** |

The statement count comes from `pg_stat_statements` for the benchmark database,
including transaction-control statements. It is not an inferred `4N + 3M`
budget. The 79× statement reduction did **not** produce a 100× p50/p95
improvement, so this evidence makes no capability-level 100× claim.

## Implementation

- Objects are inserted/upserted from one bounded `jsonb_to_recordset` input.
- Pending fact invalidations are removed in one set-based delete.
- Equal-or-older object observations are loaded in one ordered `FOR UPDATE`
  statement and refreshed from one bounded update.
- A duplicate object identity in a malformed page falls back to the legacy
  per-object path to preserve its sequential conflict semantics.
- Native issue relations are reconciled as a set: unchanged identities are
  retained, removed edges are deleted, and missing edges are inserted.
- Relation duplicate rows are deduplicated by their unique identity before SQL.
- Tombstones are applied in one `ANY($array)` update.
- The caller's single transaction, binding lock, sync-state barrier and
  projection revision/event transaction boundaries are unchanged.

## Preserved semantics

- Source version and `external_updated_at` ordering remain per object.
- Equal-version conflict handling remains fail-closed and sets
  `source_conflict_pending`.
- Freshness, truncation, `source_document_dirty` and
  `source_document_generation` merge behavior remains unchanged.
- Pending fact invalidations are still consumed exactly for observed objects.
- Tombstones still require an explicit provider deletion input; they do not
  infer absence from an incomplete page.
- Native relation replacement still affects only `parent_of` and `blocked_by`
  for observed issue sources when `native_relations` is present.
- `kshift_local` relation authority remains independent and cannot be
  overwritten by a GitHub-native upsert.
- Relation target resolution remains nullable until the target object exists.
- Authorization, binding ownership, visibility and transaction scope are
  unchanged.

## Correctness tests

`apply_page_batch_preserves_large_page_semantics` uses the same 50-object,
400-relation and 10-tombstone shape and verifies:

- 60 persisted objects and 10 tombstones after the page;
- 480 stored relations after accounting for the retained local edge;
- a `kshift_local` relation survives a conflicting native observation;
- pending invalidation produces `stale`, dirty source state and generation 2;
- duplicate relation rows are idempotent;
- repeated page application preserves semantic state and projection revision;
- removing six native edges deletes exactly those edges while retaining the
  unchanged relation UUID;
- restoring the page restores the native relation set.

The existing `github_sync_integration` suite also passes all 14 non-benchmark
tests, including stale/older observations, conflicting same-version payloads,
truncation, promotion generations, visibility and relation resolution. The
TLS/PostgreSQL/FFI interleave test now detects the shorter, stable batch-upsert
prefix before `pg_stat_activity` truncates the longer SQL text; the reverse
lock-prefix assertions remain unchanged.

## Commands

```sh
./scripts/benchmark-github-apply-page.sh

TEST_DATABASE_URL='postgresql://postgres@127.0.0.1:55439/postgres' \
  ./scripts/rust-toolchain.sh run cargo test -p kshift-server \
  --test github_sync_integration apply_page_batch_preserves_large_page_semantics \
  -- --nocapture
```

## Limitations

- This is an internal PostgreSQL write-path benchmark, not an end-to-end GitHub
  sync worker or user-visible capability benchmark.
- External GitHub API latency, TLS, worker scheduling and PostgreSQL connection
  establishment are excluded.
- The measured page is synthetic but deterministic and exercises a
  relation-heavy workload. PostgreSQL/OS scheduling produced run-to-run p95
  variation across identical post-change runs; statement count and semantic
  SHA-256 remained stable.
- The representative final run is 3.50×/3.48× on p50/p95 and 79× fewer
  statements; it is not a 100× latency result.
