---
slug: /evidence/runtime-performance/scouts/workflow-sync
title: Workflow/Pipeline/GitHub sync performance scout — Issue #394
type: report
status: in_progress
updated: "2026-12-13"
keywords:
  - performance
  - workflow
  - pipeline
  - GitHub
  - sync
description: Read-only hotspot audit for Workflow, Pipeline, Webhook and GitHub sync runtime overhead.
---

# Workflow/Pipeline/GitHub sync performance scout — Issue #394

Read-only audit at `main@8a8bf12476909fed35b7673d9348ca85e820fe13`.

## Key conclusions

- Webhook measured handler maximum was **9 ms**; a blanket 100x wall-clock target would require 90 µs including PostgreSQL commit and is not credible.
- The enforceable target is Kshift internal overhead: SQL round trips, duplicate scans/serialization, polling, and cache-enabled warm reads.
- External GitHub, Actions, token exchange, rate limits, and provider delivery lag remain outside Kshift's 100x claim.

## Large internal hotspots

1. **Pipeline cold read is ~809 SQL statements/RPC worst-case.**
   - `crates/kshift-server/src/workflow/pipeline.rs:3843-3999,4146-4461`.
   - Batch graph/source/comments and use set-based queries.
2. **Pipeline CPU repeatedly scans and clones.**
   - `pipeline.rs:429-668,1280-1444,2282-2321`.
   - Build indexed facts and cache lowercased text.
3. **Versioned snapshot cache has a clear correctness key.**
   - Key: template digest + ruleset digest + `facts_revision` + schema version.
   - TTL bounded by freshness; invalidate on projection/workflow/source mutation.
4. **Webhook reloads secret files and computes JSON depth separately.**
   - `webhook.rs:149-185,1535-1541`, `github/secret.rs:184-202`.
5. **Sync `apply_page` is object/relation N+1.**
   - `repository.rs:1368-1676`; 50 objects can exceed 200 statements and relation-heavy pages can reach tens of thousands.
6. **Fixed polling creates avoidable DB work.**
   - Sync 5 s: `sync_worker.rs:99-115`
   - Workflow writeback 1 s: `workflow/writeback.rs:42-63`
   - GitHub watch 2 queries/s: `core_github_api.rs:20-25`, `github/service.rs:651-725`.
7. **Workflow automation makes four budget count queries and decodes state twice.**
   - `automation.rs:546-590,997-1017,1295-1315`.

## Priority

1. Pipeline component/source batching.
2. `apply_page` set-based object/relation writes.
3. Event-driven watch/wakeup with outbox fallback.
4. Pipeline revision cache.
5. FactIndex and text normalization reuse.
6. Secret/token/state caches with explicit validity checks.
7. MCP/FFI final envelope optimization.

## Existing baselines

- R4/R5 command latency p50 20.39 ms / p95 63.87 ms.
- Webhook handler max 9 ms; provider lag 4.654-13.545 s.
- GitHub Actions check runtime roughly 2-6 s.
- Pipeline and sync internal latency are not currently measured per operation.
