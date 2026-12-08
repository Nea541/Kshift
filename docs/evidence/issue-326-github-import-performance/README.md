---
slug: /evidence/issue-326-github-import-performance
title: Issue #326 GitHub import performance evidence
type: evidence
status: active
updated: "2026-12-08"
owner: "@wyz541"
keywords:
  - GitHub import
  - performance
  - request amplification
  - GraphQL batching
  - backfill progress
description: Request-count analysis and optimized GitHub backfill evidence for Issue #326.
---

# Issue #326 GitHub import performance evidence

## Scope

- Target: `wyz541/Kshift`
- Base: `3244abb743d0b1c28ac6fce064052d0326571e5c`
- Platform: macOS 27.0.1 arm64, Rust server, PostgreSQL 18
- Read-only provider measurements used the authenticated GitHub session; no write was made to the target repository.

## Baseline request amplification

Provider inventory at measurement time:

- 157 Issues
- 160 Pull Requests
- 8 Discussions
- 341 default-branch Commits in the 90-day window
- 6 Reviews
- about 584 Check runs/contexts

The pre-fix backfill path made approximately 701 HTTP requests:

| Path | Requests |
| --- | ---: |
| Installation token / repository metadata | 2 |
| Issue list pages | 7 |
| Issue native relation calls | 19 |
| Discussion list | 1 |
| PR list pages | 4 |
| Per-PR Reviews REST calls | 160 |
| Per-PR Check Runs REST calls | 160 |
| Commit list pages | 7 |
| Per-Commit detail calls | 341 |
| **Total** | **~701** |

Three N+1 paths accounted for about 661 requests. One-page commit hydration could spend roughly 60–75 seconds without advancing UI progress because all commit details were fetched before `apply_page`.

## Optimization

- Commit backfill now uses only bounded list pages. Per-commit file details are marked `files_loaded=false` and `files_truncated=true` until an on-demand reader is introduced; the initial import no longer makes 341 detail calls.
- PR reviews and latest-head status contexts are fetched in GraphQL batches of 25 PRs. The measured Kshift batch returned 25 PRs, 153 check contexts, 0 reviews, GitHub GraphQL cost `1`, in `2245 ms`.
- Issue relation hydration and PR-detail batches use bounded parallelism. A 60-PR fixture produced 8 total provider requests, maximum 3 in flight, and 189 ms elapsed with a deterministic 20 ms fake provider delay.
- PR review/check connections that exceed the GraphQL first page fall back to the existing paginated REST endpoints, so the large-repository fast path does not trade completeness for speed.
- Nullable GraphQL CheckRun identifiers/URLs also trigger the REST fallback instead of failing an otherwise valid 25-PR batch.
- Each sync round fetches one page from all four top-level streams before advancing any stream to its second page, so Issue, Discussion, PR and Commit first data are not serialized behind the longest stream.
- Commit file lists are no longer fetched for every commit during initial backfill. Opening a Commit Source Reader fetches that SHA on demand and caches the bounded file summary.
- The Work List monitor polls every 2 seconds while a binding is backfilling and shows pages plus discovered object count.
- A `projectionRevision` change automatically refreshes the visible external Work Items; users no longer need to press Refresh to see newly backfilled data.
- Concurrent revision updates coalesce into one projection refresh. Work Item projection failures preserve the last visible list and surface an explicit error instead of blanking the Work List.
- The C ABI projection now drains all server pages under the deadline (up to a 100,000-item safety ceiling), and reports truncation instead of silently stopping after 1,000 objects.

Estimated post-fix request count for the same Kshift snapshot:

| Path | Requests |
| --- | ---: |
| Installation token / repository metadata | 2 |
| Issue list pages | 7 |
| Issue native relation calls | 19 |
| Discussion list | 1 |
| PR list pages | 4 |
| Batched PR detail GraphQL calls | 7 |
| Commit list pages | 7 |
| **Total** | **~47** |

This is approximately a 93% reduction in requests. The Worker List no longer stalls behind commit-specific detail requests; the remaining dominant cost is the bounded Issue relation stream.

## Test evidence

| Check | Result |
| --- | --- |
| `cargo test -p kshift-server --test github_http_transport` | PASS; includes one-request commit list and batched PR detail parsing |
| `TEST_DATABASE_URL=... cargo test -p kshift-server --test github_sync_integration` | PASS; 7/7 with real PostgreSQL; 60-PR fixture: `requests=8 max_active=3 elapsed_ms=193` |
| `cargo test -p kshift-server --lib --test github_write_integration` | PASS |
| `swift test` | PASS |
| `./scripts/check-r0.sh` | PASS |
| GitHub GraphQL batch benchmark | 25 PRs, 153 checks, 0 reviews, cost 1, 2245 ms |

## Live sandbox verification

The optimized server was rebuilt and run through the formal Swift → Rust FFI → TLS → PostgreSQL → GitHub App installation path against `wyz541/Kshift-288-sandbox`:

- 18 provider objects were projected: 6 Issues, 4 Discussions, 3 Pull Requests, 3 Check runs and 2 Commits.
- The fresh Work List displayed all 18 objects, as shown in `work-list-18-objects.png`.
- Opening a Commit from that list loaded its file summary on demand in `commit-source-reader.png`; it did not trigger a new full import or per-commit backfill fan-out.
- A complete reconcile took 3.662 seconds and 6 provider requests: repository metadata, Issue page, Discussion page, batched PR details, PR page and Commit page.
- An immediately following incremental run took 4.405 seconds and 5 requests when no projection changes were present.
- Server logs report per-stream and total elapsed time plus request counts.

## Boundaries

- The GraphQL batch benchmark used the authenticated interactive GitHub session, not the installation token; provider data and query shape are the same, but token-specific rate-limit behavior must still be checked in the final installation-backed import.
- The live 18-object verification used the existing sandbox installation. `wyz541/Kshift` has not yet been selected in that installation, so the final large-repository installation-backed timing is not claimed here.
- Per-commit file lists are not fetched during initial backfill. They are loaded on demand from the Commit Source Reader; until then the projection explicitly marks file data as not loaded.
