---
slug: /evidence/issue-344-sync-freshness
title: Issue #344 reconcile/backfill freshness evidence
type: evidence
status: active
updated: "2026-12-09"
owner: "@wyz541"
keywords:
  - GitHub
  - sync worker
  - freshness
  - PostgreSQL
  - reconcile
description: Records the stale backfilling root cause, complete-run promotion rules, and PostgreSQL/HTTPS webhook worker regression evidence for Issue #344.
---

# Issue #344 reconcile/backfill freshness evidence

## Reproduction

Issue #334 live run `live-334-20261209-1353` recorded:

- `freshness-bootstrap.json`: all four target objects were fresh.
- `reconcile-final-freshness.json`: the completed reconcile observed `scan_generation=7` and `backfill_complete=true`.
- `freshness-final.json`: the final wait timed out while the Discussion, main Issue, child Issue, and PR remained `freshness=backfilling`.

## Root cause

For non-incremental scans, `GitHubSyncWorker` applied pages with `GitHubFreshness::Backfilling`. A successful complete run finalized only the binding. It did not promote the external objects actually observed by that run, so an already-current object could remain `backfilling` after a successful reconcile.

## Fix

After every expected stream in the logical scan is complete, `finalize_stream_run` uses the persisted `last_seen_generation = scan_generation` marker rather than an in-process page list. This preserves observations from earlier checkpointed worker runs. It promotes an object to `fresh` only when all of the following remain true:

- the object belongs to the binding and was observed by this run;
- `last_seen_generation` matches the run generation;
- visibility is `visible`;
- current freshness is `backfilling` or `stale`;
- `source_document_dirty`, `source_conflict_pending`, and `is_truncated` are all false.

Relation pagination truncation and incomplete PR review/check pagination are merged into the object's `is_truncated` state, including when the object source version is unchanged. Partial and failed runs return before promotion. Freshness-only changes do not alter payload digest or projection revision. Existing Source Reader CAS, dirty-generation, tombstone, and binding transitions are unchanged.

## Regression coverage

- `github_sync_integration`: 10/10 passed, including multi-run backfill where page 1 is observed in one run and page 2 completes the scan in the next, plus relation/review/check pagination truncation and dirty/conflict/unobserved fail-closed cases.
- `github_webhook_integration`: 9/9 passed against real PostgreSQL/TLS with synthetic provider payloads sent through the HTTPS webhook ingress. The test covers Issue/Discussion/PR payloads followed by a complete worker reconcile, then partial and failed runs that remain `backfilling`; it is not a live GitHub edit.
- `cargo test --workspace --all-targets`: passed; one pre-existing interactive fixture ignored.
- `cargo fmt --check`, strict Clippy, R0, catalog, UI boundary, reverse coverage, Issue relation audit, and worktree audit passed.

The final #334 live matrix must be rerun on the merged fixed `main`; this implementation does not claim that acceptance run.
