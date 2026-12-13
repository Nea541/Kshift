---
slug: /evidence/issue-394-workflow-sync-performance
title: Issue 394 pipeline source batch evidence
type: report
status: active
updated: "2026-12-13"
keywords:
  - performance
  - pipeline
  - PostgreSQL
  - N+1
description: Records the first Pipeline source-content batching optimization for Issue 394.
---

# Issue 394 pipeline source batch evidence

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
