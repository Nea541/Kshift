---
slug: /runbooks/workflow-automation
title: Workflow Automation Authorization operations
type: reference
status: active
updated: "2026-12-07"
keywords:
  - workflow
  - automation
  - workload identity
  - GitHub bot
description: Provision, observe, enforce, suspend and recover the default-off policy-authorized workflow automation channel.
---

# Workflow Automation Authorization operations

> **#312 runtime is implemented, but production remains default-off.** [#311](https://github.com/wyz541/Kshift/issues/311) froze the rules and wire contract; #312 adds the default-off policy tables, workload authentication and gRPC service. No project is opted in, and no production policy may be enabled before deployment-specific evidence and review.

The production automation path is not human confirmation and not an MCP write tool. It is a non-interactive `kshift-workflow-automation` workload executor authenticated as an independent principal and authorized by a server-side project policy. The only allowlisted edge is revision `0`, RequirementsIntake, `NotStarted → InProgress`, `Start`, same attempt, no guard/rollback/unlock successor, no chained Transition, and one Discussion writeback. Every other action remains denied.

The bot delivery worker is default-off behind `KSHIFT_WORKFLOW_AUTOMATION_BOT_WRITE_ENABLED=true`, requires both automation and GitHub writes to be enabled, and is separate from the human outbox/worker. It consumes only bot-attributed outbox rows, creates a bot-attributed operation queue entry, revalidates policy/principal/bot/installation/allowlist/source immediately before sending, and uses only a Discussion-comment mutation. Provider `Unknown` is reconciled through the original operation marker and is never retried as a new comment. Reconciliation deliberately ignores the current source version and freshness: the source may have advanced or expired after the original send. It still requires the original target, active policy/principal/bot/grant, matching installation and repository allowlist, and verifies the provider comment author against the bound bot login.

## 1. Prerequisites

- TLS gRPC and a server clock used for all TTL/epoch checks.
- Server config: `KSHIFT_WORKFLOW_AUTOMATION_ENABLED=true`, `KSHIFT_WORKFLOW_AUTOMATION_AUTH_FILE`, and optional bot worker `KSHIFT_WORKFLOW_AUTOMATION_BOT_WRITE_ENABLED=true`; executor config: `KSHIFT_AUTOMATION_ENDPOINT`, `KSHIFT_AUTOMATION_CA_PATH`, `KSHIFT_AUTOMATION_TOKEN_FD` (>=3), and optional `KSHIFT_AUTOMATION_TLS_DOMAIN`.
- The trusted launcher/system service manager reads the executor bearer from an absolute physical credential file, verifies the service-user owner, exact `0600`, parent directory and extra ACLs, then drops privileges and passes the already-open descriptor as `KSHIFT_AUTOMATION_TOKEN_FD` (>=3). The executor never reopens a path and rejects missing/stdio/invalid FDs. The server automation mapping file is service-user-owned with exact `0600` and stores only the bearer SHA-256 mapped to the automation principal. The raw bearer never enters SQL, server auth state, logs, chat, issue comments, shell arguments or MCP.
- A dedicated project-scoped non-human service actor and `workflow_automation_principal`; it must not reuse a human Workflow Owner, DRI, GUI session, ordinary user bearer or S3 credential.
- A dedicated GitHub App/bot identity with only Discussion comment permission and an explicit repository allowlist. `workflow_automation_github_identity.app_installation_ref` must be `installation:<positive-integer>` and must equal the binding connection's real GitHub App installation ID. The binding's installation must be active and allowlisted; the bot worker resolves a fresh installation token rather than a human OAuth token. There is no fallback to a connection/user OAuth token. A provider comment/reconciliation result is accepted only when its author login equals the configured bot identity; missing or mismatched attribution fails closed.
- A project policy managed only by deployment/IaC or the independent control plane. MCP and the executor cannot mutate policy.
- Per-project limits for total executions, rate, concurrent pending intents, allowed binding scope and expiry.

## 2. Policy modes and routing

| Mode | Result |
| --- | --- |
| no policy | Existing v1 routing remains, but automation is denied; do not create the row merely to test a project. |
| `observe` | Prepare returns a Core-recomputed plan and no persisted intent or business write; Execute is denied; Recover remains available only to the original principal/command for a receipt or expired-uncommitted seal. |
| `enforce` | Prepare may persist one intent; Execute accepts only the exact allowlisted command and valid policy epoch; Recover returns the same receipt/Pending/tombstone result. |
| `suspended` / expired | Prepare/Execute are denied; pending intents and old epochs are invalid; Recover may return an existing receipt or seal an expired uncommitted command. |

Creating a policy row makes routing sticky. A suspended or expired policy never falls back to legacy `ExecuteWorkflowTransition` or legacy S3 manual commit for the protected edge. Enforce-to-observe/suspend/expiry closes new prepare/execute but not exact receipt recovery or expired tombstone sealing. The implementation must retain append-only policy epoch/mode history; a first Recover with no intent may create a tombstone only when the command's expected epoch is proven to have been `enforce`. Re-enable increments the policy epoch; old intents, previews and principals cannot become valid again.

## 3. Enrollment and activation

1. The trusted launcher from #316 deploys and validates the executor credential file, then passes an inherited FD to the executor. #312 does not implement that launcher; do not enroll from the service's runtime bearer or a client-supplied actor field.
2. Register the automation principal with project, service actor, workflow role and bot identity. Record the independent administrator, deployment commit and credential version.
3. Create the policy in `observe` with the single allowlist, binding scope, epoch and all limits. Keep global automation off until observe evidence is reviewed.
4. Run Prepare against one sandbox Discussion. Confirm Core resolved the actual template edge, no guard/rollback/unlock/chained effect, visible/untruncated/fresh source, exact binding/source versions and one outbox intent. Observe must persist no intent and write no event/outbox.
5. Move to `enforce` only after a new epoch and review. Exercise exact retry, same-key-different-content collision, revision/source change, binding scope mismatch, policy expiry, rate/concurrency limit and revoked principal.
6. Enable the GitHub bot only for the same binding allowlist. Verify the bot can create the one intended Discussion comment and cannot create/modify other objects or repositories.

The dedicated executor is not the general `kshift-cli`:

```bash
kshift-workflow-automation prepare --journal /secure/journal/issue.json --command /secure/commands/issue.json
kshift-workflow-automation execute --journal /secure/journal/issue.json
kshift-workflow-automation recover --journal /secure/journal/issue.json
```

The executor atomically persists the original command before the Prepare RPC, reuses the same journal for Execute/Recover, and never changes policy or generates a replacement command ID after an uncertain result.

## 4. Execute and receipt

The executor repeats the same `WorkflowAutomationCommand` for Prepare, Execute and Recover. It must not send actor, role, DRI, confirmed, policy mode or permission fields. The idempotency key is `(project, workflow, client_id, command_id)`; `intent_id` is command content, so changing it under the same key is a collision. The executor must persist the command/intent identity outside process memory before the first network call.

Execute requires the exact intent, policy id/epoch, principal, normalized command digest, impact digest, binding/source version and current freshness. Core must consume the intent and commit one event, receipt and outbox intent atomically. A successful exact retry returns the original receipt; a collision or changed impact is denied without mutation.

Command digest is not JSON-derived: `SHA-256("kshift.workflow.automation.command.v1\0" || WorkflowAutomationCommand.encode_to_vec())`. Impact uses a separate `kshift.workflow.automation.impact.v1\0` domain. The fixed protobuf message version and field numbers are part of the contract; never substitute a client's JSON digest.

## 5. ACK and provider Unknown recovery

- **Submit ACK lost:** Recover the original command only. Do not create a new command ID, call Execute with a new intent, or infer failure from timeout.
- **Request never reached Core:** The first Recover verifies the command's original policy epoch was `enforce` from persisted policy history, takes the same command advisory lock used by Prepare/Execute, and atomically persists a `WorkflowAutomationRecoveryObservation` if no intent/receipt/tombstone exists. It returns PENDING and does not write workflow/outbox. The server records `first_seen_at_unix_seconds` and derives `expires_at_unix_seconds` from the bounded command TTL. Repeated Recover returns the same observation without refreshing the TTL. Only a later Recover after the observation expiry may atomically mark it CLOSED and persist the tombstone with `observation_id`. Prepare/Execute fail `automation_recovery_observation_pending` while PENDING and `automation_command_closed_uncommitted` after CLOSED; neither can revive the key.
- **Intent exists but uncommitted and expired:** Recover seals it under the fixed workflow lock order. Repeating Recover returns the identical `terminal_id` and tombstone response. Do not delete the row or reuse the key.
- **Provider delivery Unknown:** Keep the committed workflow receipt. Reconcile only the original GitHub operation identity and operation marker. Never resend the Transition or create a second comment.
- **Principal or bot revoked:** New Prepare/Execute fail closed. Existing committed receipts remain readable according to audit policy; an operator reconciles persisted evidence. Do not reactivate an old token to recover.

Recover is a write capability because the first observation and later terminal tombstone are both persisted. It still has the same command idempotency key; same-key different content is `automation_command_collision`, PENDING observation blocks Prepare/Execute with `automation_recovery_observation_pending`, and Execute after sealing returns `automation_command_closed_uncommitted`. Before observation expiry, Recover returns the same PENDING response; it must not create a tombstone early.

Automation workflow role is an evaluator overlay only. It must never populate `WorkflowDri`, matrix DRI, human attestation or a “human confirmed” field. Event/receipt/tombstone and `GetWorkflow` recent-history projections must carry `authorization_basis=AUTOMATION_POLICY` plus automation principal, policy/epoch, role and GitHub bot identity; `UNSPECIFIED` role/basis is invalid.

## 5.1 Bot outbox delivery

1. Keep `KSHIFT_WORKFLOW_AUTOMATION_BOT_WRITE_ENABLED=false` until the human/observe evidence and policy review are complete.
2. The bot handoff claims only `workflow_writeback` rows with `github_bot_identity_id`; the human handoff excludes those rows. The bot operation worker claims only `github_outbound_operation.requester_kind='automation_principal'`.
3. Before queueing and again before provider send, Core revalidates policy id/epoch/mode, principal, bot identity, binding grant, repository allowlist, installation, Discussion visibility/untruncated/freshness and expected source version.
4. The frozen request is checked against the current computed request. A mismatch fails closed; it is never silently rebased or converted into a new operation.
5. On provider Unknown, claim the same operation in reconciliation mode and query its operation marker. Do not execute the mutation again and do not create a second comment.
6. Worker leases cover both outbox handoff and provider operation claims. An expired lease permits recovery of the same frozen request/operation; a live lease prevents concurrent sends.
8. Revoke the policy, principal, bot identity or installation before rollback. Preserve outbox, operation, attempt and audit rows.

## 6. Suspend, revoke and rollback

1. Suspend the policy or disable the global automation switch first; PostgreSQL must increment the epoch.
2. Revoke the automation principal and bot identity independently. Preserve event, receipt, outbox, operation and immutable audit rows.
3. Drain or seal pending intents by exact command identity. Never broaden the bot or restore a legacy/S3 path to unblock a stuck command.
4. Confirm policy, principal, credential, App installation and repository allowlist all deny. Returning an already committed receipt performs no additional mutation; Recover is still a write capability because an expired command without a receipt may create one terminal tombstone.
5. Roll back application binaries only after the switch is off. Schema/receipt history is forward-only; do not drop audit or re-enable a revoked credential.

## 7. Required evidence

- Observe plan and zero-write readback.
- Enforce success with one event, one receipt and one outbox intent.
- Same-key exact replay, changed-content collision and concurrent execute.
- Policy suspend/epoch change versus execute, plus principal/bot revocation races.
- Request-not-reached-Core and committed-but-ACK-lost recovery.
- Provider `Unknown` with no Transition resend and no second comment, including after the Discussion source version advances and freshness expires.
- Installation mismatch, provider author mismatch and missing installation credentials fail closed; transient installation-token exchange stays retryable.
- A crashed reconcile claim and repeated `Unknown` result are reclaimable while preserving the same operation identity.
- Binding/source freshness, allowlist mismatch, blast-radius limits and bot permission denial.
- TLS workload authentication, token-FD inheritance, missing/invalid FD rejection, server mapping owner/mode/ACL checks and credential rotation. A trusted launcher implementation is not included in this PR.
- Real PostgreSQL interleavings for sync-versus-automation and policy suspend/revoke-versus-prepare/execute/recover.
- Append-only policy epoch/mode history proving an intent-less Recover's expected epoch was previously `enforce`.
- Two concurrent Recover calls return one tombstone with the same terminal identity; late Prepare/Execute are rejected.
- First/duplicate Recover returns one observation with unchanged first-seen/TTL; after expiry the first terminal Recover creates one tombstone and repeated Recover returns it unchanged.
- Bot installation removal, repository allowlist removal, credential rotation and revocation produce audit and no second comment. `INT-WRITE-001` user-permission intersection applies only to interactive user writes; policy-authorized bot writeback is the sole exception under `INT-WRITE-010`. The dedicated bot delivery worker and live delivery evidence are owned by #315; this runtime only persists and isolates the bot-attributed outbox row.

## 8. Lock order and #312 interleaving gate

The actual lock order shared with #304 repository binding and GitHub sync is:

`command advisory lock → policy → principal → operator/session → GitHub sync-state → connection → repository → project binding → Discussion/source → workflow_instance → intent/receipt/outbox`

The rationale is the current implementation: `locked_imported_binding` acquires `github_sync_state` first and then connection/repository/binding, while `apply_page` also starts with the sync-state projection barrier. Automation must not acquire `workflow_instance` before the sync-state/connection/repository/binding/Discussion prefix. #312's tests use `pg_stat_activity` to observe the sync-first and automation-prefix/sync-state reverse waits, plus suspend/revoke and concurrent Recover. These are lock-prefix regressions, not a full live sync-worker integration claim. A retry after timeout is not proof of correctness.
