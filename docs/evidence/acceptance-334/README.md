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
after Issue #339. The run requires an explicit expected main SHA. It fails
closed when the branch, worktree cleanliness, `origin/main`, or allowed branch
diff does not match.

## Scope

- macOS local Debug App.
- Real private sandbox `wyz541/Kshift-288-sandbox`.
- Real GitHub App installation read path.
- Real repository webhook events forwarded through a local HMAC bridge.
- Real PostgreSQL and TLS.
- Actual App AX identity and UI/MCP parity.
- SHA-256 indexes for every archived evidence file.

The local bridge is a real GitHub repository-webhook path, but it is not the
original GitHub App webhook delivery path. That distinction is recorded in
`expected-effect.json`. iOS physical devices, human VoiceOver, Developer ID,
production Keychain, root privilege dropping, launchd/systemd, the persistent
waiver provider, and disconnected live orphan loading are explicitly out of
scope and are not counted as passed.

## Run

```bash
KSHIFT_ACCEPTANCE_334_EXPECTED_MAIN=<merged-main-sha> \
KSHIFT_ACCEPTANCE_334_ADMIN_URL=<isolated-postgres-admin-url> \
scripts/acceptance-334/run-backend.sh
```

The harness creates a temporary database, starts temporary server/bridge
processes, writes only to the sandbox repository, archives evidence, and
removes temporary processes and databases on exit. It never writes the stable
`wyz541/Kshift` repository and never submits a Kshift GitHub mutation.

## Expected artifacts

- `preflight.json` and the raw provider fixture;
- backend, webhook, PostgreSQL, MCP, and App logs;
- final backend snapshot and final matrix;
- actual-App AX report, regular/narrow captures, OCR text, and hashes;
- `README.md`, `expected-effect.json`, and `SHA256SUMS`.
