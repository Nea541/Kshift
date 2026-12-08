---
slug: /evidence/issue-319-live-github-app
title: Issue #319 live GitHub App acceptance
type: evidence
status: active
updated: "2026-12-08"
owner: "@wyz541"
keywords:
  - GitHub App
  - live import
  - sandbox
  - Discussion writeback
  - idempotency
description: macOS Debug live acceptance for GitHub App import, provider projection, controlled writeback and replay.
---

# Issue #319 live GitHub App acceptance

This evidence records a local macOS Debug acceptance of the formal GitHub App path. All provider reads and the writeback use Swift → Rust FFI → TLS → `kshift-server` → PostgreSQL → GitHub. Demo mode was disabled.

## Environment

| Field | Value |
| --- | --- |
| Host | macOS 27.0.1 build 26A434, arm64 |
| Xcode | 27.2 build 27B52 |
| Rust | 1.99.1 |
| PostgreSQL | 18.6 |
| Branch | `issue/319-live-github-app` |
| Worktree | `/Users/wyz/repo/_worktrees/Kshift/issue-319-live-github-app` |
| Provider repository | `wyz541/Kshift-288-sandbox` (private) |
| GitHub App | `kshift-local-bot-319`, App ID `6110159` |
| Installation ID | `190311698` |
| Kshift connection | `9ba26556-b99b-41e3-87f6-508a83a6f87d` |
| Kshift project | `b34df781-334f-42a4-a872-4c479ad2f442` |
| GitHub binding | `987b48f5-0b00-43bc-a77c-6ae2f420fff0` |

## Import and projection

The live Project Launcher exposed `GitHub 导入` and listed only the repository granted to the installation: `wyz541/Kshift-288-sandbox`, repository ID `1487824413`.

Provider objects were deliberately expanded to test that the UI does not stop at one fixture object:

| Provider kind | GitHub count | Kshift count |
| --- | ---: | ---: |
| Issue | 6 | 6 |
| Discussion | 4 | 4 |
| Pull request | 3 | 3 |
| Check run | 3 | 3 |
| Commit | 2 | 2 |
| **Total** | **18** | **18** |

The refreshed Work List showed all 18 objects. The Discussion source reader showed provider-authored original text, comment order, source version, visibility, permission result, and `fresh` synchronization state.

## Controlled writeback and replay

Target: Discussion #1 in `wyz541/Kshift-288-sandbox`.

- Command ID: `e05cb697-5a09-496b-80d4-14725430d2e6`
- Operation ID: `ec3d82e3-c00a-4924-9aa4-ec81cfc534de`
- Result: `confirmed`
- GitHub actor: `wyz541`
- Comment: https://github.com/wyz541/Kshift-288-sandbox/discussions/1#discussioncomment-20225527

Submitting the exact same `command_id` and payload again returned the same operation and source URL. GitHub Discussion #1 changed from 1 comment to 2 comments; replay did not create a third comment.

## Transient token failure regression

The first full live run later exposed a transient installation-token request failure at `2026-12-08T14:34:06+08:00`. The provider was reachable and a direct App JWT exchange succeeded, but the server classified the failed exchange as `unauthorized` and moved the connection into fail-closed state.

Root cause: `AppInstallationTokenSource` replaced every token-exchange error with `GitHubSyncErrorClass::Unauthorized`. The fix makes `installation_access_token` return the normal `GitHubFetchError` and uses the existing request/HTTP classifiers, so timeouts and 5xx responses remain `transient`, 429 remains `rate_limited`, 401 and installation-specific 404/410 remain `unauthorized`, and malformed success bodies become `invalid_response`. Transient and rate-limited sync failures now preserve the last successful projection as `stale`; only permanent authorization failures transition the connection to `unauthorized`.

The observed failure predates the fix. After reconfigure/reconcile the connection recovered, and after rebuilding and restarting the fixed server it remained `active`, freshness remained `fresh`, and the Work List again showed all 18 objects. Regression coverage now includes the token-source wrapper and database freshness transitions in addition to success, 401, 404/410, 429, 503, empty-token, invalid-expiry, and malformed-response cases.

## Commands and results

| Check | Result |
| --- | --- |
| `KSHIFT_CARGO_OFFLINE=1 make mac-build` | PASS, `BUILD SUCCEEDED` |
| `cargo test -p kshift-server --test github_http_transport --test github_sync_integration` | PASS, 12 HTTP + 6 sync tests including token-source and stale/unauthorized transitions |
| `KSHIFT_FFI_PATH=.build/ffi/macos/libkshift_ffi.a swift test` | PASS |
| `swift test --filter WorkspaceModelTests` | PASS, 12 tests |
| `./scripts/check-r0.sh` | PASS, including catalog/UI/platform/reverse checks |
| `python3 scripts/audit_issue_relations.py --repo wyz541/Kshift --issue 319` | PASS, 0 errors / 0 warnings |
| GitHub write submit and same-command replay | PASS, one confirmed operation / one comment |

## Evidence files

- `live-import-page.jpg`: live repository selection; only the sandbox repository is available.
- `real-work-list-18.jpg`: refreshed Kshift Work List with all 18 provider objects.
- `discussion-after-writeback.jpg`: Source Reader after writeback, showing both provider-ordered comments.
- `writeback-submit.json`, `writeback-terminal.json`, `writeback-replay.json`: sanitized operation results.
- `discussion-comments.json`: provider readback proving exactly two comments after replay.
- `provider-counts.json`: exact provider-to-Kshift count comparison.
- `connection-recovery.json`: transient token failure classification and recovery record.
- `real-work-list-18-recovered.jpg`: post-recovery Work List with all 18 provider objects.

## Boundaries and not run

- Secrets are stored only under `~/Library/Application Support/Kshift/live-319/secrets` with service-owned `0600` permissions. No private key, client secret, user token, or bearer token is included in this evidence or the repository.
- No write was made to `wyz541/Kshift` or any production data.
- Production S3/automation policy was not enabled.
- Live installation revocation, permission denial, and provider `Unknown` fault injection were not run in this acceptance. Their deterministic behavior remains covered by the existing automated integration suite; this document does not claim them as live evidence.
- The local server ran as the current desktop user for Debug acceptance. Root daemon installation and system-service deployment are outside the approved local-debug scope.
