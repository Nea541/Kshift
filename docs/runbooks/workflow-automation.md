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

> **Contract-only until #312.** [#311](https://github.com/wyz541/Kshift/issues/311) freezes the rules and wire contract. This runbook does not claim that runtime, policy tables, workload authentication or bot writeback are implemented. No production project may be enabled until #312 and its activation evidence are merged and reviewed.

The production automation path is not human confirmation and not an MCP write tool. It is a non-interactive `kshift-workflow-automation` workload executor authenticated as an independent principal and authorized by a server-side project policy. The only allowlisted edge is revision `0`, RequirementsIntake, `NotStarted → InProgress`, `Start`, same attempt, no guard/rollback/unlock successor, no chained Transition, and one Discussion writeback. Every other action remains denied.

## 1. Prerequisites

- TLS gRPC and a server clock used for all TTL/epoch checks.
- A root-owned absolute token file with regular-file type and exact `0600`, plus verified parent-directory and ACL controls. A trusted startup launcher/system service manager reads and validates it before privilege drop; the executor does not read the raw file. Plaintext never enters SQL, logs, chat, issue comments, shell arguments or MCP.
- A dedicated project-scoped non-human service actor and `workflow_automation_principal`; it must not reuse a human Workflow Owner, DRI, GUI session, ordinary user bearer or S3 credential.
- A dedicated GitHub App/bot identity with only Discussion comment permission and an explicit repository allowlist.
- A project policy managed only by deployment/IaC or the independent control plane. MCP and the executor cannot mutate policy.
- Per-project limits for total executions, rate, concurrent pending intents, allowed binding scope and expiry.

## 2. Policy modes and routing

| Mode | Result |
| --- | --- |
| no policy | Existing v1 routing remains, but automation is denied; do not create the row merely to test a project. |
| `observe` | Prepare returns a Core-recomputed plan and no persisted intent or business write; Execute is denied. |
| `enforce` | Prepare may persist one intent; Execute accepts only the exact allowlisted command and valid policy epoch. |
| `suspended` | Prepare/Execute are denied; pending intents and old epochs are invalid; Recover may return an existing receipt or seal an expired uncommitted command. |

Creating a policy row makes routing sticky. A suspended or expired policy never falls back to legacy `ExecuteWorkflowTransition` or legacy S3 manual commit for the protected edge. Re-enable increments the policy epoch; old intents, previews and principals cannot become valid again.

## 3. Enrollment and activation

1. Deploy the executor credential file and verify owner, mode, absolute path, parent permissions and ACL. Do not enroll from the service's runtime bearer or a client-supplied actor field.
2. Register the automation principal with project, service actor, workflow role and bot identity. Record the independent administrator, deployment commit and credential version.
3. Create the policy in `observe` with the single allowlist, binding scope, epoch and all limits. Keep global automation off until observe evidence is reviewed.
4. Run Prepare against one sandbox Discussion. Confirm Core resolved the actual template edge, no guard/rollback/unlock/chained effect, visible/untruncated/fresh source, exact binding/source versions and one outbox intent. Observe must persist no intent and write no event/outbox.
5. Move to `enforce` only after a new epoch and review. Exercise exact retry, same-key-different-content collision, revision/source change, binding scope mismatch, policy expiry, rate/concurrency limit and revoked principal.
6. Enable the GitHub bot only for the same binding allowlist. Verify the bot can create the one intended Discussion comment and cannot create/modify other objects or repositories.

## 4. Execute and receipt

The executor repeats the same `WorkflowAutomationCommand` for Prepare, Execute and Recover. It must not send actor, role, DRI, confirmed, policy mode or permission fields. The idempotency key is `(project, workflow, client_id, command_id)`; `intent_id` is command content, so changing it under the same key is a collision. The executor must persist the command/intent identity outside process memory before the first network call.

Execute requires the exact intent, policy id/epoch, principal, normalized command digest, impact digest, binding/source version and current freshness. Core must consume the intent and commit one event, receipt and outbox intent atomically. A successful exact retry returns the original receipt; a collision or changed impact is denied without mutation.

## 5. ACK and provider Unknown recovery

- **Submit ACK lost:** Recover the original command only. Do not create a new command ID, call Execute with a new intent, or infer failure from timeout.
- **Request never reached Core:** Keep the command pending through its accepted TTL. Before expiry, Recover returns Pending/Unknown. After expiry, Recover must take the same command lock used by Prepare/Execute and persist a closed-uncommitted tombstone before allowing the original command to be retired. A late Execute with that key must fail.
- **Intent exists but uncommitted and expired:** Recover seals it under the workflow lock. Do not delete the row or reuse the key.
- **Provider delivery Unknown:** Keep the committed workflow receipt. Reconcile only the original GitHub operation identity and operation marker. Never resend the Transition or create a second comment.
- **Principal or bot revoked:** New Prepare/Execute fail closed. Existing committed receipts remain readable according to audit policy; an operator reconciles persisted evidence. Do not reactivate an old token to recover.

## 6. Suspend, revoke and rollback

1. Suspend the policy or disable the global automation switch first; PostgreSQL must increment the epoch.
2. Revoke the automation principal and bot identity independently. Preserve event, receipt, outbox, operation and immutable audit rows.
3. Drain or seal pending intents by exact command identity. Never broaden the bot or restore a legacy/S3 path to unblock a stuck command.
4. Confirm policy, principal, credential, App installation and repository allowlist all deny. A recovery of an already committed receipt is read-only and must not create a new mutation.
5. Roll back application binaries only after the switch is off. Schema/receipt history is forward-only; do not drop audit or re-enable a revoked credential.

## 7. Required evidence

- Observe plan and zero-write readback.
- Enforce success with one event, one receipt and one outbox intent.
- Same-key exact replay, changed-content collision and concurrent execute.
- Policy suspend/epoch change versus execute, plus principal/bot revocation races.
- Request-not-reached-Core and committed-but-ACK-lost recovery.
- Provider `Unknown` with no Transition resend and no second comment.
- Binding/source freshness, allowlist mismatch, blast-radius limits and bot permission denial.
- TLS workload authentication, token-file owner/mode/ACL checks and credential rotation.
