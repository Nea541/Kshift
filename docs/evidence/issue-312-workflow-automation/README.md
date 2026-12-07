---
slug: /evidence/issue-312-workflow-automation
title: Issue #312 Workflow Automation runtime evidence
type: evidence
status: active
updated: "2026-12-07"
owner: "@wyz541"
keywords:
  - workflow automation
  - runtime
  - PostgreSQL
  - TLS
description: Runtime, migration, TLS, PostgreSQL and rejection evidence for Workflow Automation Authorization.
---

# Issue #312 Workflow Automation runtime evidence

## Scope

- Base: `e19ae26d0e734468170e9d4e689bf3bb524491e5`
- Branch: `issue/312-workflow-automation-runtime`
- Runtime remains default-off. No project policy, automation principal or GitHub bot identity is seeded by migration. MCP remains read-only.

## PostgreSQL 18.6 migration

Command:

```bash
KSHIFT_DATABASE_URL=postgresql://<local-user>@127.0.0.1/kshift_automation_test \
  ./scripts/rust-toolchain.sh run cargo run --locked -p kshift-server -- migrate
```

Observed:

- `migration_count`: `11`
- `schema_version`: `3`
- PostgreSQL: `18.6`
- `kshift.workflow_automation_policy` exists with zero rows immediately after migration.
- `upgrade_from_0009_installs_inactive_s3_without_rewriting_legacy_projects`: PASS, including `0011` and zero automation policies.

## Runtime and TLS

`cargo test --locked --workspace` with a real isolated PostgreSQL test database: PASS.

The automation test suite has 10 passing tests covering:

- enforce Prepare/Execute success with one event, receipt and bot-attributed outbox intent;
- exact Execute replay and concurrent Prepare/Execute idempotency;
- observation-first Recover, stable first-seen/TTL, repeated observation, expired terminal tombstone, repeated tombstone, late Prepare/Execute rejection;
- observe/suspend/revoke and wrong-principal denial;
- wrong revision/edge/source, stale Discussion and limits;
- principal, GitHub bot identity and binding-grant revocation;
- sync-state lock interleaving before workflow state;
- a real TLS gRPC `WorkflowAutomationService` call with the dedicated workload bearer.

The existing interactive SwiftUI/TLS fixture remains intentionally ignored by its pre-existing marker; this evidence does not claim human or managed-device acceptance.

## Bot writeback boundary

The runtime writes automation outbox rows with `automation_principal_id`, `policy_id`, `policy_epoch` and `github_bot_identity_id`. The existing human-user writeback worker explicitly excludes rows with a bot identity. A test confirms those rows are not dispatched by the human worker.

Not yet implemented: a dedicated GitHub App/bot worker that sends the queued Discussion comment, provider `Unknown` reconciliation for that worker, real installation credential rotation, and live GitHub sandbox delivery. These remain explicit follow-up work and are not claimed as complete.

## Other checks

- `buf lint`, `buf build`, `buf breaking --against '.git#branch=origin/main'`: PASS
- `cargo clippy --locked -p kshift-server -p kshift-client -p kshift-mcp -p kshift-workflow-automation --all-targets -- -D warnings`: PASS
- `cargo fmt --all -- --check`: PASS
- `./scripts/check-r0.sh`: PASS; Mermaid extraction not configured and skipped.
- `cargo test -p kshift-mcp --test workflow_tls`: PASS; no writes were dispatched.
- `cargo test -p kshift-workflow-automation`: PASS; journal persistence test.

## Still not covered

- Live GitHub App/bot installation, real Discussion comment delivery, and provider Unknown reconciliation.
- Production policy enrollment or any project opt-in.
- Managed/signed deployment credentials and human acceptance. The runtime is exercised with test-only auth mappings and fixture TLS.
