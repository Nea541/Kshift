---
slug: /evidence/issue-230-github-write-actions
title: Issue #230 controlled GitHub write actions evidence
type: evidence
status: review
updated: "2026-12-01"
owner: "@wyz541"
keywords:
  - GitHub
  - write operation
  - idempotency
  - reconciliation
  - PostgreSQL
  - fixtures
description: Records local server, contract, client, FFI, PostgreSQL and HTTP-fixture evidence for controlled GitHub writes.
---

# Issue #230 controlled GitHub write actions evidence

## Scope

This evidence covers the server/contract/client/FFI implementation of controlled GitHub Issue, Discussion, comment, label, assignee, milestone, Issue state and existing-branch Pull Request creation operations. It does not include Workspace or SwiftUI integration, #230 Merge/delete/branch-rewrite actions, a live GitHub App write sandbox, or GHES 3.18 write qualification.

## Implementation evidence

- Added compatible typed mutation and operation messages plus six GitHub write/reconcile RPCs in `proto/kshift/v1/github.proto`.
- Added `migrations/0004_github_write.sql` for durable operation, attempt, append-only operation event, idempotency digest, lease fencing, unknown/reconcile state, sanitized result and actor attribution.
- Added `write_repository`, `write_worker` and `write_client` under `crates/kshift-server/src/github/`.
- Submission and execution both enforce the Kshift project-role/GitHub-user/App-installation permission intersection.
- `(client_id, command_id)` is unique and digest-bound to actor/project/binding/expected revision/source version/mutation payload.
- `403` maps to a definite permission failure; `429`/secondary rate limit maps to retryable pending and honors `Retry-After`/reset time; timeout, 5xx and invalid success responses map to `unknown`.
- `unknown` operations require explicit read-only reconciliation and cannot be reissued by the normal retry RPC.
- Issue metadata mutations perform an explicit read-back and never claim confirmation when the read-back is unavailable or mismatched.
- Operation transitions are lease-fenced. A second worker cannot claim a valid lease, and stale transitions fail closed.
- Audit stores bounded summaries and body digests, Kshift/GitHub actor identity and sanitized provider error classes, not tokens, complete body text, raw webhook data or perform payloads.
- Added Rust client wrappers and bounded FFI entry points for submit/get/list/reconcile/retry/abandon.
- No `ProjectSnapshot` schema or payload was widened.
- Registered the affected backend capabilities in `capabilities/catalog.v1.json`: eight typed mutation IDs plus five operation get/list/reconcile/retry/abandon IDs. Their UI exposure is `planned` until the #226/#229 UI slice lands; no Workspace root or SwiftUI file was modified.

## Automated checks

All checks below were executed in `/Users/wyz/repo/_worktrees/Kshift/issue-230-github-write-actions` on 2026-12-01.

| Check | Actual result |
| --- | --- |
| `./scripts/rust-toolchain.sh run cargo fmt --all -- --check` | passed |
| `./scripts/rust-toolchain.sh run cargo clippy --workspace --all-targets --offline -- -D warnings` | passed |
| `./scripts/rust-toolchain.sh run cargo test --workspace --offline` with `TEST_DATABASE_URL` pointing to a temporary PostgreSQL 18.6 cluster | passed |
| `buf lint` | passed |
| `buf breaking --against '.git#branch=origin/main'` | passed |
| `./scripts/check-r0.sh` | passed; Mermaid extractor skipped because `MERMAID_EXTRACTOR` is unset |
| `python3 scripts/check_capability_catalog.py` | passed; 29 capabilities, 23 RPCs |
| `./scripts/check-platform-boundaries.sh` | passed |
| `python3 scripts/check_spec_governance.py` | passed |
| `python3 scripts/check_docs.py` | passed |
| `python3 scripts/audit_issue_relations.py --repo wyz541/Kshift --issue 230` | 0 errors, 0 warnings |
| `git diff --check` | passed |

## PostgreSQL and fixture evidence

`crates/kshift-server/tests/github_write_integration.rs` passed five tests covering:

- concurrent same-command submission returning one operation;
- same command key with a different digest being rejected;
- second lease claim returning none while the first lease is valid;
- confirmed operation and actor attribution with redacted audit;
- `403` definite failure and `429` retry scheduling without resend;
- persisted `Retry-After` metadata and delayed retry;
- timeout/5xx-style ambiguity remaining `unknown` without automatic resend;
- explicit reconcile confirming an unknown operation;
- permission revocation blocking provider send and preserving unknown status;
- explicit abandon after unresolved reconciliation.

`crates/kshift-server/tests/github_http_transport.rs` passed seven tests total, including four GitHub-write HTTP tests covering:

- create Issue using the user token and operation marker;
- `403`, `429` and `5xx` classification;
- timeout remaining `unknown`;
- Pull Request creation against branch refs without a branch-create/rewrite API call;
- Issue state PATCH followed by explicit read-back.

## Not run

- Real GitHub App installation sandbox writes: not run because this worktree has no GitHub App private key, installation ID or user-authorization sandbox.
- Real branch-backed Pull Request creation against GitHub: not run for the same credential reason; request shape and no-branch-rewrite behavior were verified with a local HTTP fixture.
- GHES 3.18 write qualification: not run; GitHub.com remains the v1 release gate.
- SwiftUI/macOS/iOS/Windows pending/failed/unknown visual evidence: not applicable to this server/contract slice. #226 is not merged, so Workspace root files were not modified; UI integration remains for #226/#227/#229.
- Live webhook relay: not run and not enabled.

## Release note impact

`release/notes/v0.2.0.md` records that the GitHub synchronization/write foundation is server-only and disabled by default. UI exposure and user-facing rollout are not claimed by this Issue.

## Rollback

Disable writes with `KSHIFT_GITHUB_WRITE_ENABLED=false`. Keep the additive `0004` tables, audit, operation state and tombstones for investigation. Do not restore revoked credentials, resend an `unknown` operation, or mark an operation confirmed without provider evidence.
