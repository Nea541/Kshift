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
description: File, ACL, descriptor, isolated Python, privilege-drop and bundle-smoke evidence for the Workflow Automation trusted launcher.
---

# Issue #316 trusted Workflow Automation launcher

## Delivered boundary

- The launcher requires isolated Python `-I`, validates the trusted directory, launcher, ACL helper and executor for owner/mode/ACL, and rejects SUID/SGID and Linux file capabilities.
- The executor bearer is opened before privilege drop from a root-owned `0600` file in a root-owned `0700` direct parent. Relative paths, symlinks, hardlinks, wrong owner/mode and extended ACLs fail closed.
- Linux sets and verifies `NoNewPrivileges`; privilege drop clears supplementary groups and prefers `setresgid/setresuid`, with real/effective/saved ID verification. The executor independently checks non-root identity, empty groups, `NoNewPrivs=1`, SUID/SGID and Linux file capabilities.
- The Linux workflow-automation environment file is parsed by the isolated launcher rather than pre-injected with systemd `EnvironmentFile=`. It must be a root-owned, exact `0600`, non-symlink, ACL-free regular file containing only the allowlisted HTTPS endpoint, absolute root-owned `0644` CA path and optional TLS domain.
- Descriptor cleanup preserves stdio plus one token FD `>=3`; token reads in the executor are bounded to 8192 bytes.
- `ops/launchd/com.wyz541.kshift.workflow-automation.plist.example` and `ops/systemd/com.wyz541.kshift.workflow-automation.service.example` are fixed-command one-shot service templates containing no bearer.
- `release/platform/build-server.sh` packages the executor, launcher and ACL helper in bundle `libexec/`; `scripts/smoke-workflow-automation-bundle.sh` extracts and smoke-tests that archive.

## Verification executed on 2026-12-07

| Check | Result |
| --- | --- |
| `python3 -m unittest deploy.tests.test_workflow_automation_launcher -v` | 19 passed, 4 skipped, 0 failed |
| `./scripts/test-deploy-readiness.sh` | 36 passed, 4 skipped, 0 failed |
| `./scripts/rust-toolchain.sh run cargo test --locked -p kshift-workflow-automation` | 8 passed, 0 failed |
| `./scripts/rust-toolchain.sh run cargo clippy --locked -p kshift-workflow-automation --all-targets -- -D warnings` | PASS |
| `./scripts/rust-toolchain.sh run cargo fmt --all -- --check` | PASS |
| `./scripts/check-r0.sh` | PASS; Mermaid skipped because `MERMAID_EXTRACTOR` is not configured |
| `./scripts/check-platform-boundaries.sh` | PASS; 2 platforms, 61 mappings, 15 exceptions |
| `python3 scripts/check_capability_catalog.py` | PASS; 68 capabilities / 46 RPCs |
| `python3 scripts/check_reverse_coverage.py` | PASS; 68 capabilities / 46 RPCs |
| `KSHIFT_VERSION=0.1.0 KSHIFT_CHANNEL=preview KSHIFT_SOURCE_COMMIT=$(git rev-parse HEAD) ./release/platform/build-server.sh` | PASS |
| `./scripts/smoke-workflow-automation-bundle.sh <archive>` | PASS; trusted modes checked, isolated launcher fail-closed with `root_required`, direct executor rejected |

## Not run

- The root-only `prepare_launch -> execute_plan -> exec` test is implemented but skipped because this runner UID is `501`. It verifies post-exec real/effective UID/GID, empty supplementary groups, inherited token FD, Linux `NoNewPrivs=1`, and inability to reopen the root-owned credential.
- Linux file-capability and `NoNewPrivs` tests are implemented but skipped on this macOS runner. The capability-rejection logic has a Linux-only mock test; the real `setcap` case requires a Linux host with available privilege.
- macOS launchd bootstrap/kickstart was not run: the host is non-root, `sudo -n true` returned `sudo: a password is required`, and `launchctl print system/com.wyz541.kshift.workflow-automation` returned exit 113 because no system service is installed. The plist is syntax-validated only.
- Linux systemd startup was not run because this host is macOS.
- No production policy, automation API, allowlist, MCP surface or GitHub bot delivery path was changed.
