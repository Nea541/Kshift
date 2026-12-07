---
slug: /evidence/issue-315-workflow-automation-bot-writeback
title: Issue #315 Workflow Automation bot writeback evidence
type: evidence
status: active
updated: "2026-12-07"
owner: "@wyz541"
keywords:
  - workflow automation
  - GitHub bot
  - Discussion writeback
  - Unknown
description: Default-off bot-only outbox delivery and reconciliation evidence.
---

# Issue #315 Workflow Automation bot writeback evidence

## Scope

- Worktree: `~/repo/_worktrees/Kshift/issue-315-workflow-automation-bot-writeback`
- Branch: `issue/315-workflow-automation-bot-writeback`
- Base: `0e6280a0ee2c7c4e696a5d9dc07d4cc57f68bd24`
- Bot delivery is default-off and no project is opted in by migration.
- Transition allowlist and MCP write exposure are unchanged.

## Implemented evidence

- A bot-only outbox handoff claims only rows with `github_bot_identity_id`.
- The human handoff/worker excludes bot rows; the bot operation worker claims only `requester_kind=automation_principal`.
- Both handoff and provider operation claims use leases.
- Bot operations carry principal, policy/epoch, bot identity and outbox event attribution.
- Before queueing and before provider send the worker revalidates policy/epoch/mode, principal, bot identity, binding grant, repository allowlist, installation, Discussion visibility/truncation/freshness and expected source version.
- The only accepted mutation is one Discussion comment.
- Provider `Unknown` uses only the existing operation marker in reconciliation mode; the test fixture confirms the write path is not called again. Reconciliation succeeds after the Discussion source version advances and freshness expires.
- `reconcile_requested` remains set across claim/crash and is reasserted when reconciliation stays Unknown, allowing repeatable lease-based claims without resending the mutation.
- `app_installation_ref` is parsed as `installation:<positive-integer>` and compared with the binding's real App installation ID. Installation-token-only credentials are used; there is no human OAuth fallback.
- The provider-returned bot author is compared with the configured bot login; missing or mismatched authorship fails closed.
- Transient installation-token exchange errors remain retryable. Authorization/revocation errors fail closed.
- Revocation/installation/allowlist failures are fail-closed and do not create an outbox operation.

## Actual tests

- `TEST_DATABASE_URL=... cargo test --locked -p kshift-server --test github_write_integration workflow_cases::automation::bot_`
  - PASS: bot handoff, human/bot isolation, lease recovery, duplicate handoff, Unknown reconcile without resend.
  - PASS: allowlist removal, policy suspension, principal/bot/installation revocation, stale source and unavailable installation credential fail closed.
  - PASS: source advance and freshness expiry during Unknown reconcile; installation-reference and provider-author mismatch rejection; repeated Unknown/crashed lease reclaim; transient token exchange retry; queued operation rejection after policy, principal or bot revocation.
- `TEST_DATABASE_URL=... cargo test --locked --workspace`
  - PASS, including migration and existing TLS/PostgreSQL tests.
- Fresh PostgreSQL 18.6 migration: `migration_count=12`, `schema_version=3`,
  `migration_digest=d9be30d169d2778da40c3a1c4c28cf4e23be73ca5f55b46c114e897eca66a961`.
- `cargo fmt --all -- --check`, strict Clippy, Buf lint/build/breaking, R0, catalog, UI boundary and reverse coverage: PASS.

## Not covered

- No live GitHub sandbox run was performed in this worktree; no secret or provider credential is committed.
- Real GitHub App installation token negotiation, real bot author attribution, provider `Unknown` transport behavior and live Discussion delivery remain unverified. Fixture coverage proves the local state machine and isolation, not a live provider write.
- Production bot worker enablement and deployment credential rotation remain operator work.
