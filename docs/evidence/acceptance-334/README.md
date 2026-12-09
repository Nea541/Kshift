---
slug: /evidence/acceptance-334
title: Issue #334 live acceptance harness
type: evidence
status: active
updated: "2026-12-09"
keywords:
  - acceptance
  - GitHub App
  - repository webhook bridge
  - PostgreSQL
  - macOS
  - AX
description: Fixed-main live acceptance harness for the unified delivery pipeline.
---

# Issue #334 live acceptance harness

## Gate

This harness must run on an acceptance branch based on the final merged `main`
after Issues #339, #342, #344, and #346. The expected main is fixed in the harness to
`7f3226630efa361388ab40fb7dd9e8f078d2313f`. The harness fetches `origin` before
preflight and fails closed when the branch, worktree cleanliness, `origin/main`,
protected-file hashes, semantic acceptance-hook assertions, or allowed branch
diff does not match.

## Accepted run

- Run: `live-334-20261209-1328-final12`
- Accepted branch head: `08dec24eb184b5cfd675f6b5d94d8791b779a821`
- Fixed main: `7f3226630efa361388ab40fb7dd9e8f078d2313f`
- Result: 44 PASS / 0 FAIL / 0 NOT_RUN / 9 OUT_OF_SCOPE (42 unique check keys)
- Evidence: [run directory](live-334-20261209-1328-final12/README.md)
- Integrity: archived `SHA256SUMS` verified in place (210 files).
- Cleanup: no open provider resource or live acceptance process remained.
- Recheck: the same completed run passed the corrected HTTP/DB/auth/unique-comment validator; no acceptance evidence was synthesized.

## Scope

- macOS local Debug App.
- Real private sandbox `wyz541/Kshift-288-sandbox`.
- Real GitHub App installation read path.
- Real repository webhook events forwarded through a local HMAC bridge.
- Source Reader reads the four accepted fixture objects only; unrelated
  repository objects are not allowed to consume the installation API budget.
- Real PostgreSQL and TLS.
- Actual App AX identity and UI/MCP parity after pressing the live refresh
  control and waiting for the re-read to settle.
- A second default-mode App run with `KSHIFT_ACCEPTANCE_MODE` unset, proving the
  production-visible text and VoiceOver label do not expose acceptance IDs.
- Immutable per-delivery webhook expectations. Every applied, stale, duplicate,
  dropped, invalid-HMAC, Discussion, comment, PR and review outcome is bound to
  its own delivery ID, issue number, action, source version and disposition.
- Locked Expected Effect Baseline, E1/Activity evidence-chain, Actual/Expected
  Effect and delivery-prerequisite checks.
- Provider cleanup readback: issues/PR closed, Discussion deleted, branch
  removed, Actions permissions restored, and no open run-scoped resources.
- SHA-256 indexes for every archived evidence file.

The local bridge is a real GitHub repository-webhook path, but it is not the
original GitHub App webhook delivery path. That distinction is recorded in
`expected-effect.json`. The required bridge coverage is issues, issue comments,
discussion, pull request, and pull request review. Check-run delivery is
attempted as a sandbox probe; if the token cannot create it, the expected scope
marks check-run webhook coverage as limited and check facts remain covered by
the App polling/import path. iOS physical devices, human VoiceOver, Developer ID,
production Keychain, root privilege dropping, launchd/systemd, the persistent
waiver provider, and disconnected live orphan loading are explicitly out of
scope and are not counted as passed.

## Run

```bash
KSHIFT_ACCEPTANCE_334_ADMIN_URL=<isolated-postgres-admin-url> \
scripts/acceptance-334/run-backend.sh
```

The harness creates a temporary database, starts temporary server/bridge
processes, writes only to the sandbox repository, archives evidence, and
removes temporary processes and databases on exit. It never writes the stable
`wyz541/Kshift` repository and never submits a Kshift GitHub mutation.

## Expected artifacts

- `preflight.json` and the raw provider fixture;
- `provider-readback.json`, an independent GitHub API readback of repository,
  Discussion, main/child issues, native sub-issue, PR head, checks and review;
- backend, webhook, PostgreSQL, MCP, and App logs;
- `webhook-expectations.json` plus per-delivery bridge/DB readback;
- `workflow-consistency.json` and expected-effect final consistency details;
- final backend snapshot and final matrix;
- acceptance-mode and default-mode AX reports, regular/narrow captures, OCR
  text, hashes and actual `AXSize`/PNG dimensions;
- `provider-cleanup.json` and `ui-process-cleanup.json`;
- `README.md`, `expected-effect.json`, and `SHA256SUMS`.

The default generated evidence directory is `build/acceptance-334/<run-id>/evidence/`.
Set `KSHIFT_ACCEPTANCE_334_EVIDENCE` to an explicit empty directory when a
stable evidence target is required. The harness does not reuse a non-empty
scratch or evidence directory and does not leave generated files in the
tracked tree by default.

The locked expected effect for the complete, untruncated fixture is `UNKNOWN`
at `permission_plan` with explicit `FIELD-051` blocker. The original Discussion
body satisfies the requirements-intake fields; omitting those fields remains a
separate FAIL scenario and does not define the final baseline.
It does not require an unconditional `COMPLIANT` result. E1 and Activity
evidence are verified through `workflow-consistency.json` and the acceptance
attestation chain; they are not required to appear as objects in the final
four-object graph.

The run ID is restricted to `^[A-Za-z0-9._-]{1,128}$` and may not contain
`..`. Scratch and evidence targets must both be new or empty. Process shutdown
uses bounded `SIGTERM`, a timed wait, and local escalation when required.

## Acceptance-only AX exposure

The normal App keeps the original `delivery-pipeline-identity` accessibility
behavior and does not expose project UUIDs or rule identity strings in the
default VoiceOver label. When the harness launches the App with
`KSHIFT_ACCEPTANCE_MODE=1`, the HostView exposes a separate
`delivery-pipeline-acceptance-identity` label containing project, anchor,
facts, result, ruleset, and template identity for evidence collection. This is
an acceptance-only accessibility surface and does not change the default App
UI or VoiceOver behavior.
