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
- `migration_digest`: `c0b68122a9bd5c7182089717337e08426214176171520de580a2d3e4db602c1e`
- PostgreSQL: `18.6`
- `kshift.workflow_automation_policy` exists with zero rows immediately after migration.
- `upgrade_from_0009_installs_inactive_s3_without_rewriting_legacy_projects`: PASS, including `0011` and zero automation policies.

## Runtime and TLS

`cargo test --locked --workspace` with a real isolated PostgreSQL test database: PASS.

The automation test suite has 18 passing tests covering:

- enforce Prepare/Execute success with one event, receipt and bot-attributed outbox intent;
- legacy Execute and S3 protected-edge rejection whenever an automation policy row exists, including Observe/Enforce/Suspended and service-disabled routing;
- exact replay/command collision checks for intent/receipt/observation/tombstone, changed impact, and Prepare replay after revision/source advancement;
- observation-first Recover, intent TTL authority, stable first-seen/TTL, repeated observation, expired terminal tombstone, repeated tombstone, late Prepare/Execute rejection, and concurrent Recover;
- observe/suspend/revoke and wrong-principal denial;
- wrong revision/edge/source, stale Discussion and limits;
- principal, GitHub bot identity, binding-grant and binding-ID mismatch revocation/denial;
- `pg_stat_activity`-observed lock-prefix interleavings in both directions; this is not a full live sync-worker integration claim;
- append-only audit attribution and rejection/result rows;
- a real TLS gRPC `WorkflowAutomationService` call with the dedicated workload bearer.

The executor has 6 passing tests covering command collision, prepare outcome classification, execute gating, inherited token FD, journal mode and no-network identity reuse. The existing interactive SwiftUI/TLS fixture remains intentionally ignored by its pre-existing marker; this evidence does not claim human or managed-device acceptance.

## Bot writeback boundary

The runtime writes automation outbox rows with `automation_principal_id`, `policy_id`, `policy_epoch` and `github_bot_identity_id`. The existing human-user writeback worker explicitly excludes rows with a bot identity. A test confirms those rows are not dispatched by the human worker.

Bot delivery is intentionally owned by #315. This PR does not implement the dedicated GitHub App/bot worker, provider `Unknown` reconciliation, real installation credential rotation, or live GitHub sandbox delivery. It only preserves the isolated identity/policy/outbox boundary and does not claim delivery completion.

## Other checks

- `buf lint`, `buf build`, `buf breaking --against '.git#branch=origin/main'`: PASS
- `cargo clippy --locked -p kshift-server -p kshift-client -p kshift-mcp -p kshift-workflow-automation --all-targets -- -D warnings`: PASS
- `cargo fmt --all -- --check`: PASS
- `./scripts/check-r0.sh`: PASS; Mermaid extraction not configured and skipped.
- `cargo test -p kshift-mcp --test workflow_tls`: PASS; no writes were dispatched.
- `cargo test -p kshift-workflow-automation`: PASS; journal persistence test.

## Still not covered

- Live GitHub App/bot installation, real Discussion comment delivery, and provider Unknown reconciliation; these are tracked by #315.
- Production policy enrollment or any project opt-in.
- Managed/signed deployment credentials and human acceptance. The runtime is exercised with test-only auth mappings and fixture TLS.
