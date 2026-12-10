---
slug: /evidence/issue-346-source-comment-pagination
title: Issue #346 Source Reader comment pagination
type: evidence
status: active
updated: "2026-12-09"
owner: "@wyz541"
keywords:
  - Source Reader
  - pagination
  - GitHub comments
description: Fail-closed and de-duplicated Source Reader comment identities across continuation pages.
---

# Issue #346 Source Reader comment pagination

## Problem

The #334 live run showed a continuation page can repeat an identity already
returned by an earlier page after a provider-side comment deletion shifts REST
pagination. The client then observes a non-unique identity list even though the
persisted active-comment set is unique.

## Fix

- A continuation response loads the current sync id's previously returned
  identities and emits only identities not already returned in that chain.
- Identical repeated boundary identities are filtered from the response.
- If the same identity repeats with different content, the existing final-page
  authoritative verification rejects the chain with `FailedPrecondition`.
- Exact retry uses the persisted last-page response identity set, so it returns
  the same filtered page instead of the raw provider page. `NULL` means the
  response was not recorded (legacy token, fail closed); `[]` is a valid empty
  filtered page.
- Final verification and tombstone completion are unchanged.

## Evidence

- Unit: `github::service::source_comment_verification_tests` — PASS, 3/3.
- PostgreSQL/TLS integration:
  `source_reader_comment_persistence_over_tls_postgres` — PASS; repeated 10/10
  with overlapping pages, non-empty and empty exact-retry equality,
  changed-content fail-closed, and legacy `NULL` rejection.
- Migration integrity: `migration_integration` — PASS, 2/2.
- Webhook worker regression: `github_webhook_integration` — PASS, 9/9.
- Strict Clippy for `kshift-server --all-targets` — PASS.
- #334 rebuilt live matrix remains the final cross-adapter/source-reader acceptance.
