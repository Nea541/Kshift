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
| Cold build | 16.702 ms | 19.123 ms | 59.87/s |
| Warm immutable cache | 0.139 ms | 0.190 ms | 7,189.95/s |

- p50 speedup: **120.09×**
- p95 speedup: **100.47×**
- Exact cold/warm JSON byte equality: **PASS**
- Target status for this exact run: **achieved**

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

Entries are capped at 128, expire after at most five seconds, and also expire at
the earliest freshness deadline. The cold path runs in the existing
`REPEATABLE READ READ ONLY` transaction. Warm preflight uses one consistent
read-only SQL statement; a miss enters the same transaction, rechecks the key,
then reuses the already-batched source/fact readers.

## Invalidation

- Source object, relation, document and comment changes advance
  `github_project_binding.projection_revision`.
- Project and membership changes are represented by project revision and member
  update time/role.
- Workflow instance, attestation and principal changes advance
  `pipeline_cache_revision` through database triggers in migration `0018`.
- Template, ruleset and schema changes alter the key directly.
- Provider freshness can only extend a cached entry to the earliest exact
  source/evidence deadline. A stale/unknown/truncated/quarantined result is
  never upgraded by cache reuse.

The integration test mutates source, workflow, project and authorization state
and verifies each mutation forces a new evaluation. It also waits past a
one-second freshness budget and verifies the next call is stale and
non-compliant.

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

This is a measured warm **server Core API + local PostgreSQL** path, not a full
gRPC/TLS/client/FFI/MCP/UI end-to-end claim. No provider RTT, transport, process
startup or SwiftUI rendering time is included in the speedup.
