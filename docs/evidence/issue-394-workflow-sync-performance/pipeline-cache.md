---
slug: /evidence/issue-394-workflow-sync-performance/pipeline-cache
title: "`workflow.pipeline.get` immutable cache"
type: report
status: active
updated: "2026-12-13"
keywords:
  - performance
  - pipeline
  - cache
  - PostgreSQL
description: Records the correctness-safe immutable cache benchmark for workflow.pipeline.get.
---

# `workflow.pipeline.get` immutable cache

## Result

The server now keeps a bounded, immutable snapshot cache for
`workflow.pipeline.get`. A warm hit returns the exact previously adjudicated
protobuf snapshot; it does not rebuild the graph, re-read source bodies or
re-evaluate rules.

The deterministic P256/W64 Core benchmark produced:

| Path | p50 | p95 | Throughput at p50 |
| --- | ---: | ---: | ---: |
| Cold build | 18.336 ms | 19.067 ms | 54.54/s |
| Warm immutable cache | 0.133 ms | 0.212 ms | 7,532.96/s |

- Narrow-path p50 speedup: **138.12×**
- Narrow-path p95 speedup: **89.98×**
- Exact cold/warm JSON byte equality: **PASS**
- Classification: **`narrow_server_core`**
- Path classification: **`narrow_path`**
- Measurement surface: **`warm_server_core_only`**
- Catalog capability-level 100×: **false**
- Narrow-path target status for this exact run: **`narrow_path_missed`**

The fixture contains 256 graph objects, 255 relations, 256 source documents,
256 source comments, 64 workflow attestations and 8 workflow evidence refs. It
is intentionally large and exercises the existing bounded graph behavior,
including truncation and quarantine. Cached output retains those exact flags.

## Cache key

The immutable entry is keyed by:

- project, binding and anchor IDs;
- actor ID plus `viewer` / `editor` / `admin` authorization scope;
- template SHA-256 and ruleset SHA-256;
- database schema version and migration digest;
- project revision;
- facts/source revision derived from the binding projection revision, anchor
  source version/timestamps and workflow invalidation token;
- a bounded freshness epoch;
- an exact entry deadline derived from the earliest fresh source/evidence
  timestamp plus the configured freshness budget.

Entries are capped at 128 items and 64 MiB of estimated serialized JSON, use LRU
eviction, expire after at most five seconds, and also expire at the earliest
freshness deadline. The cold path runs in the existing
`REPEATABLE READ READ ONLY` transaction. Warm preflight uses one consistent
read-only SQL statement; a miss enters the same transaction, rechecks the key,
then reuses the already-batched source/fact readers.

## Invalidation

- Migration `0018` uses statement-level transition-table triggers to advance
  `pipeline_cache_revision` for:
  - `github_external_object`;
  - `github_object_relation`;
  - `github_source_document`;
  - `github_source_comment`;
  - `github_project_binding`;
  - `github_sync_state`;
  - `workflow_instance`;
  - `workflow_attestation`;
  - `workflow_principal`;
  - `project`;
  - `project_member`.
- `pipeline_cache_revision_triggers_cover_all_fact_tables` mutates every table
  above and asserts the project revision advances.
- Binding `projection_revision` remains part of the facts/source revision key;
  the trigger token provides defense in depth for direct source writes.
- Preflight requires an enabled binding and an active GitHub connection; a
  warm entry cannot be served after the connection is disabled.
- Authorization changes are represented by actor, role and member update time.
- Template, ruleset and schema changes alter the key directly.
- Provider freshness can only extend a cached entry to the earliest exact
  binding, object, source-document/comment and workflow-evidence deadline. A
  stale/unknown/truncated/quarantined result is never upgraded by cache reuse.

`pipeline_snapshot_cache_invalidates_on_source_workflow_project_and_scope_changes`
covers warm-cache-then-disable connection behavior, source/workflow/project/
authorization mutations and the stale transition. `pipeline_cache_deadline_uses_source_fetched_at`
verifies a new `last_synced_at` cannot extend a cache entry past an older source
document `fetched_at + freshness_budget`.

## Benchmark commands

```bash
./scripts/benchmark-pipeline-cache.sh
```

The script starts an isolated PostgreSQL 18 cluster, runs the cache invalidation
integration test, then runs the ignored release benchmark with five warm-ups and
30 measured samples. Raw results are in
[`pipeline-cache-benchmark.json`](pipeline-cache-benchmark.json); command output
is in [`pipeline-cache-tests.txt`](pipeline-cache-tests.txt).

## Scope limit

This result is explicitly classified as `narrow_server_core`, with
`narrow_path` scope and `warm_server_core_only` measurement surface: the server
Core API with local PostgreSQL. It is
**not** a catalog capability-level 100× claim and does not include gRPC/TLS,
client/FFI/MCP process boundaries or SwiftUI rendering. No provider RTT,
transport, process startup or UI time is included.
