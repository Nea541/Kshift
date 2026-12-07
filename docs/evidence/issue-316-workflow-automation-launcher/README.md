---
slug: /evidence/issue-316-workflow-automation-launcher
title: Issue #316 trusted Workflow Automation launcher
type: evidence
status: active
updated: "2026-12-07"
owner: "@wyz541"
keywords:
  - workflow automation
  - trusted launcher
  - workload identity
  - macOS launchd
  - systemd
description: File, ACL, descriptor, environment and privilege-drop evidence for the Workflow Automation trusted launcher.
---

# Issue #316 trusted Workflow Automation launcher

## Delivered boundary

- `deploy/workflow_automation_launcher.py` opens an absolute credential file beneath a root-owned direct parent, rejects symlinks, non-regular files, wrong owner/mode, hardlinks, oversized files and extended ACLs, and passes the opened descriptor to the executor.
- The launcher clears unrelated descriptors and environment values, resolves a dedicated non-root service identity, drops supplementary groups, GID and UID, verifies the resulting identity, and execs only the inherited-FD path.
- `deploy/tests/test_workflow_automation_launcher.py` covers relative and symlink paths, wrong owner/mode, parent mode, hardlinks, ACLs, missing environment, invalid operations, descriptor inheritance, descriptor cleanup, environment sanitization, non-root refusal and the root-only drop test entry point.
- `ops/launchd/com.wyz541.kshift.workflow-automation.plist.example` and `ops/systemd/com.wyz541.kshift.workflow-automation.service.example` are fixed-command service templates. They contain no bearer and launch the root-owned trusted wrapper; the wrapper drops to the configured service account.
- `release/platform/build-server.sh` packages `kshift-workflow-automation`, the launcher and its ACL helper under the server bundle's `libexec/` directory.

## Verification executed on 2026-12-07

| Check | Result |
| --- | --- |
| `python3 -m unittest deploy.tests.test_workflow_automation_launcher -v` | 14 passed, 1 skipped, 0 failed |
| `./scripts/test-deploy-readiness.sh` | 32 passed, 1 skipped, 0 failed |
| `./scripts/rust-toolchain.sh run cargo test --locked -p kshift-workflow-automation` | 6 passed, 0 failed |
| `./scripts/rust-toolchain.sh run cargo clippy --locked -p kshift-workflow-automation --all-targets -- -D warnings` | PASS |
| `./scripts/rust-toolchain.sh run cargo fmt --all -- --check` | PASS |
| `./scripts/check-r0.sh` | PASS; Mermaid skipped because `MERMAID_EXTRACTOR` is not configured |
| `./scripts/check-platform-boundaries.sh` | PASS; 2 platforms, 61 mappings, 15 exceptions |
| `KSHIFT_VERSION=0.1.0 ... ./release/platform/build-server.sh` | PASS; archive contains `libexec/kshift-workflow-automation`, `libexec/workflow-automation-launcher`, `libexec/acl.py` and the launchd example |
| Extracted bundle launcher without root | fail-closed `root_required`, exit 2 |

## Not run

- The root-only test that performs the real `setgroups/setgid/setuid` drop and then proves the dropped process cannot reopen the root-owned credential was skipped because this runner is not root.
- A live macOS launchd bootstrap and a live Linux systemd invocation were not run from this host. The templates are syntax/text checked, but managed-host startup, service-account identity, cancellation and credential rotation remain deployment evidence.
- No production policy, automation API, allowlist, MCP surface or GitHub bot delivery path was changed.
