---
slug: /evidence/workflow/issue-294-s3
title: Workflow S3 runtime evidence
status: active
type: reference
updated: "2026-12-05"
keywords:
  - workflow
  - S3
  - macOS
  - confirmation
description: Records automated runtime and native visual fixture checks, not human rollout acceptance.
---

# Workflow S3 runtime evidence

[Issue #294](https://github.com/wyz541/Kshift/issues/294), base `92e52c5`. No production project or key was enrolled. The server tests provision a disposable public key and use loopback TLS and PostgreSQL; the key is a software test fixture, not a substitute for macOS user presence.

- `s3_is_opt_in_signed_serial_and_fail_closed` exercises project opt-in/suspension, ordinary bearer denial, permission, illegal/excluded and stale commands, changed entity version, tampering, cross-session use, expiry, revocation, concurrent commit, exact receipt recovery and no repeated Discussion send when the provider result is Unknown. The same integration suite rechecks legacy Workflow and #304 binding through TLS/FFI.
- `stdio_workflow_reads_and_preview_use_typed_tls_without_any_writes` exercises the draft fixture and rejects injected confirmation, with no GUI or write RPCs.
- Native view evidence: [before](294-before.png) (existing workflow entry) and [after](294-after.png) (S3 review window with inert sample content). `KSHIFT_S3_VISUAL_DIR=<directory> KSHIFT_CARGO_OFFLINE=1 make swift-test` renders the actual views. No button runs a confirmation, no credential is enrolled, and no command is submitted during capture.

## PR #307 re-review regressions

- PostgreSQL owns the policy epoch: attempted epoch reuse at re-enable advances the epoch, and the signed pre-suspension challenge no longer commits over real TLS.
- Preview allocates no storage. Sixteen concurrent same-account requests with no registered-key proof allocate zero slots; cross-session and forged-ticket requests deny; concurrent retries with the same proof reserve one slot. Verified issuance removes expired/superseded rows and revocation removes pending rows without touching the consumed receipt.
- The loopback TLS fixture suppresses the success response **after** Core commits, and separately drops a request **before** dispatch. The first case recovers the exact receipt without writing; the second stays Unknown before expiry, then returns read-only `s3_not_committed_expired`. Two Swift adapter-restart tests preserve and compare the original signed envelope through an inert storage fixture. They exercise neither managed Keychain entitlements nor real signing.
- The migration smoke builds the real schema through `0009`, inserts an existing project, applies the production migrator and verifies `0010` applied, the project is unchanged, and no policy, credential or challenge was activated.

Local service CI reproduction on disposable PostgreSQL 18 passed: Rust fmt, Buf formatting/lint/breaking, catalog/UI tests, CLI/TLS contract, strict workspace/all-features Clippy, and workspace tests (249 passed, one interactive fixture ignored). `legacy_plan_upgrade` passed 7/7. Swift tests and the macOS app build passed; five environment-dependent Swift checks were skipped in this re-review (including the optional native screenshot re-capture). R0, platform boundaries and reverse coverage also passed. This is local evidence, not a declaration that hosted CI or human acceptance passed.

#295 must separately verify a managed signed app on biometric-capable macOS, independent admin enrollment/revocation, actual user review, cancellation and per-use confirmation, receipt recovery and Discussion status, and keyboard/VoiceOver interaction before production opt-in. No live GitHub or device evidence is claimed here.
