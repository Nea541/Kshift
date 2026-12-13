---
slug: /evidence/issue-394-workflow-sync-performance
title: Issue 394 workflow, pipeline and sync performance evidence
type: report
status: active
updated: "2026-12-13"
keywords:
  - performance
  - pipeline
  - PostgreSQL
  - N+1
description: Records workflow, pipeline and GitHub sync performance evidence for Issue 394.
---

# Issue 394 workflow, pipeline and sync performance evidence

## Result

The source-content phase changed from up to **3 sequential SQL statements per graph object** to **1 set-based SQL statement for the bounded graph**.

| Fixture | Before statements | After statements | Reduction |
| --- | ---: | ---: | ---: |
| 256 objects | 768 | 1 | **768× fewer statements** |

The full small integration test remained roughly flat (median 1.51 s before / 1.50 s after) because setup, TLS, gRPC, client, FFI and MCP dominate a five-object fixture. The optimization target is the max-size graph, not the small end-to-end test.

## Preserved limits

- document body ≤ 256 KiB;
- ≤ 64 comments per object;
- comment bytes ≤ 512 KiB per object;
- total source bytes ≤ 2 MiB;
- provider comment ordering and freshness merge;
- body/comment source indicators;
- truncation flags and visibility semantics.

## Checks

- `cargo fmt --all -- --check`: PASS.
- `cargo clippy -p kshift-server --all-targets -- -D warnings`: PASS.
- `cargo test -p kshift-server pipeline`: PASS — 32 unit + 1 PostgreSQL/TLS integration.
- Focused source-content tests: PASS — 4/4.
- `cargo test --workspace --all-targets` with PostgreSQL: PASS; 1 existing interaction test ignored.
- `./scripts/check-r0.sh`: PASS.

## Limits

- No 256-object/16,000-comment `EXPLAIN (ANALYZE, BUFFERS)` timing was collected yet.
- The statement-count reduction is measured by the deterministic batching budget test, not a production trace.
- This change does not yet optimize graph traversal, workflow facts, sync `apply_page`, webhook secret reads or caches.

## Second bounded optimization: workflow provider facts

The workflow evidence path now loads all referenced provider facts in one
bounded SQL query instead of performing one `fetch_optional` per reference.

W64 fixture: 64 attestations × 8 source facts = 512 provider reads.

- Legacy p50/p95: `68.61 ms` / `107.15 ms`.
- Batched p50/p95: `17.09 ms` / `21.65 ms`.
- Provider fact SELECT statements: `512 → 1`.
- Attestation read SQL including the attestation SELECT: `513 → 2`.
- Observed p50/p95 speedups in the representative run: `4.01×` / `4.95×`.

The result surface is the database fact-read slice only; it is not an
end-to-end 100× claim. See
[`workflow-fact-batch.md`](workflow-fact-batch.md) and the raw
[`workflow-fact-batch-benchmark.txt`](workflow-fact-batch-benchmark.txt).

## Third bounded optimization: GitHub sync `apply_page`

The GitHub sync page writer now uses bounded set-based object, relation and
tombstone writes instead of per-row SQL.

- Fixture: 50 objects, 400 page relations, 10 tombstones, 60-object seed.
- p50: `137.85 ms -> 39.33 ms` (**3.50x**).
- p95: `146.86 ms -> 42.17 ms` (**3.48x**).
- PostgreSQL statements: `1,422 -> 18` (**79x fewer**).
- Semantic SHA-256 is an exact match before and after.
- This is not a capability-level 100x latency claim.

See [`apply-page-batch.md`](apply-page-batch.md) and the raw
[`apply-page-batch-benchmark.txt`](apply-page-batch-benchmark.txt).

## Fourth bounded optimization: pipeline immutable cache

`workflow.pipeline.get` now has a bounded immutable snapshot cache keyed by
project/binding/anchor, authorization scope, template/ruleset/schema digests,
project/source/workflow revisions and freshness.

- Classification: `narrow_server_core`; path classification: `narrow_path`; measurement surface: `warm_server_core_only`.
- Fixture: P256 graph + W64 workflow attestations; 5 warm-ups and 30 samples.
- Cold p50/p95: `18.336 ms` / `19.067 ms`.
- Warm p50/p95: `0.133 ms` / `0.212 ms`.
- Narrow-path speedups: `138.12x` / `89.98x` on the exact measured run; status `narrow_path_missed`.
- Catalog capability-level 100x: `false`.
- Cache policy: entries and estimated serialized bytes are bounded, with LRU eviction.
- Cold and warm JSON bytes were exactly equal.
- Scope is the server Core API with local PostgreSQL, not full gRPC/TLS/process/FFI/MCP/UI end to end.

See [`pipeline-cache.md`](pipeline-cache.md) and
[`pipeline-cache-benchmark.json`](pipeline-cache-benchmark.json).
