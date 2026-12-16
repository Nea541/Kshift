---
slug: /evidence/issue-348-source-reader-ordering
title: Issue 348 Source Reader ordering and field completeness
type: report
status: active
updated: "2026-12-09"
keywords:
  - Source Reader
  - comments
  - concurrency
  - PostgreSQL
  - TLS
  - Issue 348
description: 记录 Issue #348 的 Source Reader 观察顺序、字段完整性和评论 tombstone 回归验证。
---

# Issue 348 Source Reader ordering and field completeness

## Scope

This evidence covers the follow-up to the #339 review on `c0f14f5758ce`:

- a later Source Reader observation must win over an older in-flight response;
- an older response must not clear a newer comment tombstone or mark the newer result stale;
- missing or wrong-type provider text and Discussion reply metadata must fail closed;
- explicit `null` body remains an explicit empty value;
- comment or body truncation must prevent an authoritative complete snapshot and tombstone.

The implementation reuses the existing `github_external_object.source_document_generation` column and adds the normal `NULL` versus missing distinction in the parser. No migration is required.

## Implementation evidence

- `crates/kshift-server/src/github/repository.rs`: allocates a monotonic read observation token before provider I/O and advances the generation on a committed Source Reader content change.
- `crates/kshift-server/src/github/service.rs`: Source Reader allocates the token before fetching and refuses a final snapshot when the body or comments are truncated.
- `crates/kshift-server/src/github/fact.rs` and `crates/kshift-server/src/github/client.rs`: missing/wrong-type body and reply metadata fail closed; explicit `null` is empty; comment truncation propagates to the thread marker.
- `crates/kshift-server/tests/github_sync_integration.rs`: `older_source_reader_observation_cannot_resurrect_a_newer_tombstone`.
- `crates/kshift-server/src/github/client.rs`, `fact.rs`, and `tests/github_http_transport.rs`: parser and HTTP boundary regressions.

## Actual results

| Check | Result | Evidence |
| --- | --- | --- |
| Full workspace all-target tests | **PASS — 373 passed / 0 failed / 1 ignored** | `workspace-tests.log` |
| GitHub unit/parser tests | **PASS — 21 passed** | `github-unit.log` |
| GitHub sync PostgreSQL/TLS tests | **PASS — 14 passed** | `github-sync-integration.log` |
| GitHub HTTP transport tests | **PASS — 13 passed** | `github-http-transport.log` |
| GitHub webhook PostgreSQL/TLS tests | **PASS — 9 passed** | `github-webhook-integration.log` |
| Pipeline Core/client/FFI/MCP PostgreSQL/TLS test | **PASS — 1 passed** | `pipeline-core-integration.log` |
| `cargo fmt --all -- --check` | **PASS** | `cargo-fmt-check.log` |
| Strict Clippy (`-D warnings`) | **PASS** | `cargo-clippy.log` |
| `./scripts/check-r0.sh` | **PASS** | `r0.log` |

The ignored test is the existing interactive SwiftUI/cross-adapter TLS fixture; it was not run. No live GitHub sandbox write was performed in this implementation branch.

## Residual work

- Re-run the #334 real GitHub sandbox matrix against the final merged main SHA.
- Verify the exact #334 Source Reader uniqueness and `TEXT-030/031` results after merge.
- The pre-existing #334 cleanup/close gate remains pending until that live acceptance is recorded.

## Integrity

The `SHA256SUMS` file covers every evidence artifact in this directory. Verify with:

```bash
(cd docs/evidence/issue-348-source-reader-ordering && shasum -a 256 -c SHA256SUMS)
```
