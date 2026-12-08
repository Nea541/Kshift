---
slug: /evidence/issue-339-source-comments
title: Issue #339 Source Reader comment persistence evidence
type: report
status: active
updated: "2026-12-08"
keywords:
  - Source Reader
  - comments
  - PostgreSQL
  - TLS
  - Pipeline
  - Issue 339
description: 记录 Issue #339 的评论持久化修复、TEXT-030/031 前后状态和 PostgreSQL/TLS 验证。
---

# Issue #339 Source Reader comment persistence evidence

## Original failure

The real sandbox run for #334 found this sequence:

1. GitHub Issue #19 had one issue comment.
2. The GitHub App installation token could read that comment.
3. `GetGitHubSourceDocument` returned the comment.
4. The service passed `&[]` to `store_source_document`, so
   `kshift.github_source_comment` stayed empty.
5. Pipeline `TEXT-030` and `TEXT-031` therefore stayed `UNKNOWN`.

Source failure record: <https://github.com/wyz541/Kshift/issues/339>

## Corrected behavior

- Source Reader now passes the parsed provider comment page into the same
  transaction that stores the source body.
- Issue, pull request and Discussion comments persist:
  - binding and object identity;
  - external comment identity;
  - author and provider position;
  - reply parent;
  - provider created/updated timestamps;
  - provider source URL;
  - body digest and per-comment truncation;
  - fetched-at freshness.
- A successful page is idempotent: repeated identical reads do not duplicate
  comment rows or advance the projection revision. Provider timestamps are
  normalized to PostgreSQL microsecond precision before change detection, so a
  nanosecond source timestamp cannot create a false second write; `fetched_at`
  is deliberately excluded from change detection.
- A non-final page is additive and cannot tombstone comments on unseen pages.
  Its opaque continuation token binds the page chain to one sync id, one
  provider source version, and the first effective page size; skipped, stale,
  cross-size, or foreign page tokens fail closed.
- A final page triggers an authoritative full first-to-last re-read with the
  same page size. The current final page's `body_markdown` and
  `body_is_truncated` are the expected source body. Every verification page must
  carry the same source version, exact body and truncation flags, and provider
  reported comment count; observed count must equal that count. The re-read and
  the persisted current-chain snapshot are compared as an ordered full comment
  snapshot covering body, author, parent, position, source timestamps, URL and
  truncation. Only exact equality can mark `comments_complete=true` and
  soft-tombstone active comments whose comment sync id was not observed.
  A comment that reappears clears its tombstone. Verification has a 15-second
  overall deadline, cancellation checks, and a 100-page hard limit.
- Pipeline comment rules fail closed: an incomplete or truncated thread remains
  `UNKNOWN` even when cached comments contain matching keywords. Only a complete
  snapshot can produce `PASS` or `FAIL`.
- A successful empty thread is a known-empty fact. Missing, truncated,
  incomplete or failed reads remain `UNKNOWN`/`stale`; they are not converted
  into a confirmed empty thread.
- A failed on-demand read marks the cached source stale so pipeline review
  cannot continue to treat the previous comments as fresh.

## Pipeline before/after

The PostgreSQL/TLS pipeline fixture reproduces the pre-fix state by retaining a
source body while marking comment state incomplete and excluding the comment
row. Under that state, both `TEXT-030` and `TEXT-031` remain `UNKNOWN`.
After restoring the persisted comment row and complete provider snapshot, both
rules resolve to `PASS`.

The exact idempotency regression is asserted with comment identities
`comment-1` and `comment-2`: each must occur once, and a second identical Source
Reader page must not add any projection event for the same binding/object or
advance revision. The TLS test also issues two concurrent final continuations;
only one page-chain transition is committed.

A PostgreSQL/TLS end-to-end regression starts from a complete keyword-bearing
thread, opens a new multi-page sync with a non-final page containing no comments,
and verifies that cached old comments keep `TEXT-030/031` at `UNKNOWN`. The
contiguous final page contains only `comment-3`, tombstones `comment-1/2`, and
the Pipeline rules become `FAIL` rather than matching the old keywords.

A separate migration/runtime-role smoke creates `kshift_app` before migration,
runs `0014`, and executes both source-document and source-comment upserts under
`SET LOCAL ROLE kshift_app`, covering the new column grants.

Provider-shape coverage also includes a real two-page REST JSON issue fixture
through the production polling parser and the existing two-page Discussion
GraphQL fixture, including provider-reported comment counts. The PostgreSQL/TLS
E2E verifies fixed first-page size, rejects size changes/missing token
fields/tampered cursors and source-version changes, keeps cached keyword
comments at `UNKNOWN` on a non-final page, and only then allows a verified final
chain to tombstone old comments and produce `FAIL`. Unit regressions reject
same-version body changes, skipped identities, provider count mismatches and
cross-page version changes without exposing a completion candidate.

The regression is asserted in:

- `crates/kshift-server/tests/github_sync_integration.rs`
  - `backfill_reconcile_permissions_and_source_reader_work`
  - `source_reader_comment_persistence_over_tls_postgres`
- `crates/kshift-server/tests/pipeline_core_integration.rs`
  - `pipeline_runtime_is_same_over_grpc_client_ffi_and_mcp_on_postgres_tls`

## Verification

| Check | Actual result | Log |
| --- | --- | --- |
| GitHub Source Reader/PostgreSQL/TLS + Pipeline TEXT E2E | 7 passed, 0 failed | [github-sync-integration.log](github-sync-integration.log) |
| REST two-page parser / Discussion GraphQL pagination | 13 passed, 0 failed | [github-http-transport.log](github-http-transport.log) |
| Source Reader canonical-page idempotency | 10 repeated runs passed | [source-reader-idempotency-10x.log](source-reader-idempotency-10x.log) |
| Pipeline PostgreSQL/TLS/FFI/MCP integration | 1 passed, 0 failed | [pipeline-core-integration.log](pipeline-core-integration.log) |
| Webhook/PostgreSQL/TLS regression | 7 passed, 0 failed | [github-webhook-integration.log](github-webhook-integration.log) |
| Migration + `kshift_app` ACL/upsert smoke | 2 passed, 0 failed | [migration-integration.log](migration-integration.log) |
| Full workspace/all targets | 351 passed, 0 failed, 1 ignored | [workspace-tests.log](workspace-tests.log) |
| Strict Clippy | PASS with `-D warnings` | [cargo-clippy.log](cargo-clippy.log) |
| Rust formatting | PASS | [cargo-fmt-check.log](cargo-fmt-check.log) |
| R0 | PASS | [r0.log](r0.log) |
| Issue relation audit #339 | 0 errors, 0 warnings | [issue-relations.log](issue-relations.log) |
| Worktree audit | #339 active; other pre-existing worktrees require manual review | [worktree-audit.log](worktree-audit.log) |
| Build governance | Existing three fixed-path failures; not introduced by #339 | [build-governance.log](build-governance.log) |

The local live path uses PostgreSQL 18.6 and the repository TLS fixture. No
production GitHub write was performed. A fresh #334 sandbox replay is still
required on the merged candidate before the Acceptance issue is unblocked.
