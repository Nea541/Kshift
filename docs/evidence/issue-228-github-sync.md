---
slug: /evidence/issue-228-github-sync
title: Issue #228 GitHub read-only synchronization evidence
type: evidence
status: review
updated: "2026-12-01"
owner: "@wyz541"
keywords:
  - GitHub
  - synchronization
  - webhook
  - PostgreSQL
  - fixtures
description: Records local implementation, mock HTTP, fixture and PostgreSQL evidence for the GitHub read-only synchronization path.
---

# Issue #228 GitHub read-only synchronization evidence

## Scope

This evidence covers the GitHub App connection/binding boundary, outbound polling and reconciliation, bounded provider projection, Source Reader pagination, permission intersection, secret references, rate-limit state and projection events. It does not include #230 outbound GitHub writes or an enabled webhook relay.

## Implementation evidence

- Added `GitHubService` in `proto/kshift/v1/github.proto` under the compatible `kshift.v1` package.
- Added `migrations/0003_github_sync.sql` for connection, repository, binding, user identity, permission cache, external object, GitHub-native relation, source body/comment, sync state/cursor/run, delivery, projection event and rate-limit records.
- Added the server-only `github` adapter under `crates/kshift-server/src/github/` with a mockable `GitHubSource`, reqwest transport, Rustls/ring provider, GitHub App JWT exchange, user-token refresh, projection repository, gRPC adapter and single-writer polling worker.
- Added `kshift-client` GitHub RPC wrappers without exposing GitHub credentials to the client.
- Binding-local projection revisions and events keep GitHub object volume out of `ProjectSnapshot` and the original 7-day project outbox.
- GitHub-owned raw bodies and comments are bounded and returned only by Source Reader pagination.

## Automated checks

All checks below were executed in `/Users/wyz/repo/_worktrees/Kshift/issue-228-github-sync` on 2026-12-01.

| Check | Actual result |
| --- | --- |
| `./scripts/rust-toolchain.sh run cargo fmt --all -- --check` | passed |
| `./scripts/rust-toolchain.sh run cargo clippy --workspace --all-targets --offline -- -D warnings` | passed |
| `./scripts/rust-toolchain.sh run cargo test --workspace --offline` with `TEST_DATABASE_URL` pointing to a temporary PostgreSQL 18.6 cluster | passed |
| `buf lint` | passed |
| `buf breaking --against '.git#branch=origin/main'` | passed |
| `./scripts/check-r0.sh` | passed; Mermaid extractor skipped because `MERMAID_EXTRACTOR` is unset |
| `python3 scripts/check_spec_governance.py` | passed |
| `python3 scripts/check_docs.py` | passed |
| `python3 scripts/audit_issue_relations.py --repo wyz541/Kshift --issue 228` | 0 errors, 0 warnings |
| `git diff --check` | passed |

## GitHub fixture and mock-server evidence

`crates/kshift-server/tests/github_sync_integration.rs` passed three tests covering:

- repository binding and initial backfill;
- Issue/sub-issue, Discussion, Pull Request, Review, Check Run and Commit projections;
- GitHub-native parent/child relation persistence;
- projection revision/freshness advancement;
- duplicate webhook delivery receipt rejection;
- full reconciliation tombstone for a disappeared Issue;
- Kshift/GitHub permission intersection;
- Source Reader raw body and ordered comment persistence without injecting Kshift summaries.

`crates/kshift-server/tests/github_http_transport.rs` passed three tests covering:

- outbound Authorization header and repository JSON normalization;
- primary/secondary rate-limit error classification;
- expiring user-token refresh rotation using the GitHub OAuth token endpoint shape.

## Secret evidence

- Server connection and identity rows store references, never raw tokens or App private keys.
- `file:` references require absolute regular files with mode `0600`.
- User access and refresh tokens use `envelope:` references encrypted with AES-256-GCM using the service KEK configured by `KSHIFT_GITHUB_SECRET_KEK_FILE`.
- Provider errors redact the active bearer token before the message can reach synchronization state or logs.
- In-memory and envelope-encrypted secret resolver tests passed.

## Not run

- Real GitHub App installation sandbox polling: not run because this worktree has no GitHub App private key, installation ID, or user authorization sandbox.
- Real GitHub OAuth authorization-code exchange: not run because no registered callback/App client sandbox was available. Token refresh behavior was exercised against a local HTTP fixture.
- GHES 3.18 qualification: not run; GitHub.com is the only v1 release gate.
- Webhook/DMZ relay: not run and not enabled. Configuration rejects webhook relay enablement by design in this task.
- SwiftUI/FFI presentation evidence: not applicable to #228’s server/contract scope; #226/#227/#229 consume this service.

## Rollback

Disable the worker with `KSHIFT_GITHUB_ENABLED=false` and disable or remove GitHub bindings. The additive schema, tombstone, binding and audit data remain available for investigation. Do not restore revoked credentials or mark prior projection data fresh during rollback.
