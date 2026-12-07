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
- Provider `Unknown` uses the existing operation marker in reconciliation mode; the test fixture confirms the write path is not called again.
- Revocation/installation/allowlist failures are fail-closed and do not create an outbox operation.

## Actual tests

- `TEST_DATABASE_URL=... cargo test --locked -p kshift-server --test github_write_integration workflow_cases::automation::bot_`
  - PASS: bot handoff, human/bot isolation, lease recovery, duplicate handoff, Unknown reconcile without resend.
  - PASS: allowlist removal, policy suspension, principal/bot/installation revocation, stale source and unavailable installation credential fail closed.
- `TEST_DATABASE_URL=... cargo test --locked --workspace`
  - PASS, including migration and existing TLS/PostgreSQL tests.
- Fresh PostgreSQL 18.6 migration: `migration_count=12`, `schema_version=3`,
  `migration_digest=d9be30d169d2778da40c3a1c4c28cf4e23be73ca5f55b46c114e897eca66a961`.
- `cargo fmt --all -- --check`, strict Clippy, Buf lint/build/breaking, R0, catalog, UI boundary and reverse coverage: PASS.

## Not covered

- No live GitHub sandbox run was performed in this worktree; no secret or provider credential is committed.
- Real GitHub App installation token negotiation, real bot author attribution, provider `Unknown` transport behavior and live Discussion delivery remain unverified. Fixture coverage proves the local state machine and isolation, not a live provider write.
- Production bot worker enablement and deployment credential rotation remain operator work.
