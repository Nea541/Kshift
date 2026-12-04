---
slug: /evidence/workflow/core-api-291
title: "Workflow Core API Local Verification (#291)"
type: report
status: review
updated: "2026-12-04"
keywords:
  - workflow
  - PostgreSQL
  - Discussion writeback
  - verification
description: Records the local workflow runtime and adapter checks for Task 291.
---

# Workflow Core API Local Verification (#291)

Scope: branch `issue/291-workflow-core-api`, base `36adab1`. This is local delivery evidence, not final Acceptance #295. No UI or MCP changes were made.

| Check | Result |
| --- | --- |
| `cargo fmt --all -- --check` | Passed. |
| `cargo clippy --offline --locked -p kshift-contract -p kshift-domain -p kshift-core -p kshift-server -p kshift-client -p kshift-ffi --all-targets -- -D warnings` | Passed. |
| `cargo test --offline --locked -p kshift-contract -p kshift-domain -p kshift-core -p kshift-server -p kshift-client -p kshift-ffi` | 181 passed, 0 failed, 0 ignored. `TEST_DATABASE_URL` pointed to a disposable loopback PostgreSQL 18.6 cluster. The fixtures created isolated migrated databases. |
| `buf lint` and `buf breaking --against <local archive of base proto and buf.yaml>` | Passed; changes are additive. |
| `./scripts/check-r0.sh` | Passed. Catalog: 58 capabilities, 36 RPCs. Optional Mermaid parsing was not configured. |
| `git diff --check` | Passed. |

Dedicated PostgreSQL cases live in [`workflow_cases/mod.rs`](../../../crates/kshift-server/tests/workflow_cases/mod.rs):

- Illegal edges, stale revision and unauthorized workflow role/DRI were denied. Concurrent duplicates returned the same event and revision. A deliberately rejected outbox insert left the snapshot and event stream unmodified.
- L1/L2/L3, audited high-risk escalation, platform change approval, platform join and downstream locking were observed. Rollback invalidated earlier attempt evidence and re-lock advanced from Baseline v1 to v2 without replacing v1.
- Stale and failed provider-backed CI gates blocked PR acceptance. Verified Issue, PR, Merge, and Build projections then supported a complete path to Archive.
- The Discussion handoff honored GitHub authorization. Lost handoff acknowledgement recovered the original operation. Unknown delivery reconciled after the source version changed, with one send and one reconciliation. Reclaiming an expired in-flight send fence did not issue another provider mutation.
- A Rust client committed over local TLS gRPC. The C ABI replayed the same request over TLS and returned the identical receipt.

Live GitHub writes and macOS cockpit testing were not run. The provider outcome and reconciliation in this evidence use controlled fixtures, not production OAuth credentials or a real Discussion.
