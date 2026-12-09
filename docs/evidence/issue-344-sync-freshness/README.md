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

`finalize_stream_run` now receives the exact object identities observed by the worker run. After every expected stream is complete, it promotes an observed object to `fresh` only when all of the following remain true:

- the object belongs to the binding and was observed by this run;
- `last_seen_generation` matches the run generation;
- visibility is `visible`;
- current freshness is `backfilling` or `stale`;
- `source_document_dirty`, `source_conflict_pending`, and `is_truncated` are all false.

Partial and failed runs return before promotion. Freshness-only changes do not alter payload digest or projection revision. Existing Source Reader CAS, dirty-generation, tombstone, and binding transitions are unchanged.

## Regression coverage

- `github_sync_integration`: 8/8 passed, including complete-run promotion and fail-closed dirty/truncated/conflict/unobserved cases.
- `github_webhook_integration`: 9/9 passed against PostgreSQL and HTTPS webhook ingress, including real Issue/Discussion/PR edits followed by a complete worker reconcile, then partial and failed runs that remain `backfilling`.
- `cargo test --workspace --all-targets`: passed; one pre-existing interactive fixture ignored.
- `cargo fmt --check`, strict Clippy, R0, catalog, UI boundary, reverse coverage, Issue relation audit, and worktree audit passed.

The final #334 live matrix must be rerun on the merged fixed `main`; this implementation does not claim that acceptance run.
