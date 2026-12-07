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

The actual GitHub bot delivery worker, installation credential rotation, provider `Unknown` reconciliation and live Discussion delivery are owned by #315. #312 only persists the isolated bot-attributed outbox and keeps it out of the human writeback worker; it does not claim delivery completion.

## 1. Prerequisites

- TLS gRPC and a server clock used for all TTL/epoch checks.
- Server config: `KSHIFT_WORKFLOW_AUTOMATION_ENABLED=true`, `KSHIFT_WORKFLOW_AUTOMATION_AUTH_FILE`, and optional bot worker `KSHIFT_WORKFLOW_AUTOMATION_BOT_WRITE_ENABLED=true`; executor config: `KSHIFT_AUTOMATION_ENDPOINT`, `KSHIFT_AUTOMATION_CA_PATH`, `KSHIFT_AUTOMATION_TOKEN_FD` (>=3), and optional `KSHIFT_AUTOMATION_TLS_DOMAIN`.
- The trusted launcher/system service manager reads the executor bearer from an absolute physical credential file. The directory must be root-owned, exact `0700`, have no extended ACL, and be the file's direct parent. The regular file must be root-owned, exact `0600`, single-link and no larger than 8192 bytes. The launcher opens it without following symlinks, then drops privileges and passes the already-open descriptor as `KSHIFT_AUTOMATION_TOKEN_FD` (>=3). It clears unrelated file descriptors and environment variables before `exec`. The executor never reopens a path and rejects missing/stdio/invalid FDs. The server automation mapping file remains service-user-owned with exact `0600` and stores only the bearer SHA-256 mapped to the automation principal. The raw bearer never enters SQL, server auth state, logs, chat, issue comments, shell arguments or MCP.
- The launcher must run with isolated Python (`-I`). It self-validates the trusted directory (`root:wheel`, `0755`), launcher (`root:wheel`, `0755`), ACL helper (`root:wheel`, `0644`), and the executor's containing directory; files must be regular, single-link, non-SUID/SGID, and have no extended ACL. On Linux the executor must have no `security.capability` xattr and the launcher calls `prctl(PR_SET_NO_NEW_PRIVS, 1)` before `exec`; the executor independently checks `NoNewPrivs: 1`, non-root real/effective/saved IDs, matching GIDs and empty supplementary groups.
- The Linux workflow-automation environment file passed to the launcher is root-owned `0600`, not a symlink, has no ACL, and contains only `KSHIFT_AUTOMATION_ENDPOINT`, `KSHIFT_AUTOMATION_CA_PATH`, and optional `KSHIFT_AUTOMATION_TLS_DOMAIN`. The endpoint must be `https://host[:port]` with no userinfo, path, query or fragment. The CA path is absolute root-owned `0644` data, not a symlink, and the TLS domain is validated by the launcher before exec.
- A dedicated project-scoped non-human service actor and `workflow_automation_principal`; it must not reuse a human Workflow Owner, DRI, GUI session, ordinary user bearer or S3 credential.
- A dedicated GitHub App/bot identity with only Discussion comment permission and an explicit repository allowlist.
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

## 2.1 Trusted launcher deployment

The launcher is a root-run system service wrapper, not a CLI that an interactive user invokes. It accepts only `prepare`, `execute` or `recover` after the `--` separator and never accepts a bearer value as an argument. The bearer is opened before identity drop and passed only as an inherited descriptor. A failure prints a stable diagnostic code without arguments, paths, environment values or exception text.

macOS layout:

| Item | Required owner/mode |
| --- | --- |
| `/Library/Application Support/Kshift-trusted/` | `root:wheel`, `0755`, no ACL |
| `workflow-automation-launcher` | `root:wheel`, `0755`, no ACL, no SUID/SGID |
| `acl.py` | `root:wheel`, `0644`, no ACL |
| `kshift-workflow-automation` | `root:wheel`, `0755`, no ACL, no SUID/SGID/file capabilities |
| `/Library/Application Support/Kshift-secrets/` | `root:wheel`, `0700`, no ACL |
| `workflow-automation.token` | `root:wheel`, `0600`, one link, no ACL |
| `kshift-ca.pem` | `root:wheel`, `0644`, no ACL |

Use [the launchd example](../../ops/launchd/com.wyz541.kshift.workflow-automation.plist.example) as a fixed-command template. Replace the service, endpoint, journal and command placeholders, keep `UserName` absent so launchd starts the launcher as root, preserve `/usr/bin/python3 -I`, and let the launcher drop to `__KSHIFT_SERVICE_USER__`/`__KSHIFT_SERVICE_GROUP__`. `RunAtLoad` is intentionally false; an operator or a separately governed scheduler uses `launchctl kickstart -k system/com.wyz541.kshift.workflow-automation` for one exact command. Do not put `KSHIFT_AUTOMATION_TOKEN_FD` or a bearer in the plist, environment file, shell history or command line.

```bash
sudo plutil -lint /secure/rendered/com.wyz541.kshift.workflow-automation.plist
sudo install -o root -g wheel -m 0644 /secure/rendered/com.wyz541.kshift.workflow-automation.plist \
  /Library/LaunchDaemons/com.wyz541.kshift.workflow-automation.plist
sudo launchctl bootstrap system /Library/LaunchDaemons/com.wyz541.kshift.workflow-automation.plist
sudo launchctl kickstart -k system/com.wyz541.kshift.workflow-automation
```

After the one-shot exits, verify the audit journal and executor output. A `root_required` or any file/owner/mode/ACL/FD/drop diagnostic means no executor request was sent.

Linux equivalent: install the same two executables under `/usr/libexec/kshift/`, the token under `/etc/kshift/automation-secrets/workflow-automation.token` (`root:root`, directory `0700`, file `0600`), the CA as root-owned `0644`, and adapt [the systemd example](../../ops/systemd/com.wyz541.kshift.workflow-automation.service.example). The unit does not use systemd `EnvironmentFile=`, because that would inject variables before the isolated launcher can validate the file. Instead it passes `/usr/bin/python3 -I` and `--environment-file /etc/kshift/workflow-automation.env`; the launcher validates that root-owned `0600` file and ignores arbitrary process environment values. The systemd unit is a one-shot invocation and must not be enabled as a long-running daemon without a separately reviewed scheduler policy.

```bash
sudo install -d -o root -g root -m 0700 /etc/kshift/automation-secrets
sudo install -o root -g root -m 0600 /secure/source/workflow-automation.token \
  /etc/kshift/automation-secrets/workflow-automation.token
sudo install -d -o root -g root -m 0755 /etc/kshift
sudo install -o root -g root -m 0600 /secure/rendered/workflow-automation.env \
  /etc/kshift/workflow-automation.env
sudo install -o root -g root -m 0644 /secure/rendered/kshift-workflow-automation.service \
  /etc/systemd/system/kshift-workflow-automation.service
sudo systemctl daemon-reload
sudo systemctl start kshift-workflow-automation.service
```

The unit is one-shot and `Restart=no`; failure is surfaced through `systemctl status` and the executor journal, not by retrying a potentially uncertain command.

Before enabling a project policy, run the launcher as root in an isolated host and verify the resulting process UID, primary GID, empty supplementary groups and inherited descriptor. The `#316` automated suite covers validation and argument/environment/FD behavior without root; actual privileged drop and root-owned credential unreadability are skipped unless the runner is root. Managed-host signing, credential rotation, real launchd/systemd startup and cancellation remain deployment evidence, not claims made by unit tests.

## 3. Enrollment and activation

1. Install `deploy/workflow_automation_launcher.py` and the built `kshift-workflow-automation` executor as root-owned, non-service-writable files. Provision the executor credential in a root-owned `0700` directory as a root-owned `0600` regular file. The launcher validates it and passes an inherited FD to the executor; do not enroll from the service's runtime bearer or a client-supplied actor field.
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
- Provider `Unknown` with no Transition resend and no second comment.
- Binding/source freshness, allowlist mismatch, blast-radius limits and bot permission denial.
- TLS workload authentication, token-FD inheritance, missing/invalid FD rejection, server mapping owner/mode/ACL checks and credential rotation. The trusted launcher implementation, isolated-Python self-validation, SUID/SGID and Linux capability/NoNewPrivileges checks, path/owner/mode/ACL rejection tests and the root-only execute-plan identity/FD test entry point are in #316; production managed-host execution remains an environment gate until run there.
- Real PostgreSQL interleavings for sync-versus-automation and policy suspend/revoke-versus-prepare/execute/recover.
- Append-only policy epoch/mode history proving an intent-less Recover's expected epoch was previously `enforce`.
- Two concurrent Recover calls return one tombstone with the same terminal identity; late Prepare/Execute are rejected.
- First/duplicate Recover returns one observation with unchanged first-seen/TTL; after expiry the first terminal Recover creates one tombstone and repeated Recover returns it unchanged.
- Bot installation removal, repository allowlist removal, credential rotation and revocation produce audit and no second comment. `INT-WRITE-001` user-permission intersection applies only to interactive user writes; policy-authorized bot writeback is the sole exception under `INT-WRITE-010`. The dedicated bot delivery worker and live delivery evidence are owned by #315; this runtime only persists and isolates the bot-attributed outbox row.

## 8. Lock order and #312 interleaving gate

The actual lock order shared with #304 repository binding and GitHub sync is:

`command advisory lock → policy → principal → operator/session → GitHub sync-state → connection → repository → project binding → Discussion/source → workflow_instance → intent/receipt/outbox`

The rationale is the current implementation: `locked_imported_binding` acquires `github_sync_state` first and then connection/repository/binding, while `apply_page` also starts with the sync-state projection barrier. Automation must not acquire `workflow_instance` before the sync-state/connection/repository/binding/Discussion prefix. #312's tests use `pg_stat_activity` to observe the sync-first and automation-prefix/sync-state reverse waits, plus suspend/revoke and concurrent Recover. These are lock-prefix regressions, not a full live sync-worker integration claim. A retry after timeout is not proof of correctness.
