---
slug: /evidence/issue-300-macos-workflow-live
title: "macOS Workflow Cockpit Live Binding (#300)"
type: report
status: review
updated: "2026-12-05"
keywords:
  - macOS
  - WorkflowService
  - TLS
  - accessibility
description: Local cross-adapter verification of the real workflow cockpit and its isolated Debug fixture.
---

# macOS Workflow Cockpit Live Binding (#300)

The macOS workspace opens **交付链路** for the current project. Enter a registered Workflow ID. It does not create a workflow or look up legacy tasks by ID. The live screen uses the same authenticated `RustClient` as the rest of the workspace. In a Debug build with `KSHIFT_DEMO_MODE=1` (and without `KSHIFT_USE_FFI=1`), **交付链路样例** still uses a separate, in-memory fixture. A live read error never opens the demo.

The UI gets the pinned template, active attempts, locked stages, inherited platforms, matrix, gate explanations and Baseline from the service. The actions in the menu are edges to **preview**, not permissions granted by the UI. Execute uses the exact confirmed request. An unknown Execute result can be retried with the same identity during the open session; after quitting, reopen and check history rather than assuming either success or failure. For unknown Discussion delivery, provide the displayed operation ID to an authorized operator to reconcile using the existing GitHub operation path; do not resend. The cockpit only refreshes delivery state.

The WorkflowService read opt-in exposes recent committed events and original source references for the active attempts. The source panel reads GitHub documents through the existing FFI reader after matching the project-visible binding, kind and external object ID. It shows the provider version, evidence version where present, freshness and first comment page. It does not infer relationships to unreferenced issues/PRs. This is not a complete audit or source pagination surface. Older services can supply the core state/gates but will not return recent history or linked-source references.

## Local results

| Check | Result |
| --- | --- |
| `swift test --filter WorkflowCockpit` against the loopback TLS fixture | Swift-to-FFI integration and five fixture tests passed. |
| `KSHIFT_CARGO_OFFLINE=1 make swift-test` with `KSHIFT_WORKFLOW_FIXTURE_PATH` | Passed. The KshiftCore XCTest target reported 126 tests, 3 existing environment-gated skips and 0 failures; FFI and adapter-boundary targets and 5 Swift Testing cockpit tests also passed. |
| `KSHIFT_CARGO_OFFLINE=1 make mac-build` | Passed, Debug macOS app. |
| `cargo test --offline --locked -p kshift-contract -p kshift-client -p kshift-ffi -p kshift-server` | 139 passed, 0 failed, 1 ignored interactive fixture. PostgreSQL ran locally with real migrations. The ignored fixture was run separately. |
| `./scripts/check-platform-boundaries.sh` and `./scripts/check-r0.sh` | Passed. R0’s optional Mermaid verification was not configured. |
| Native macOS AX | Read back r5, active Requirements Review, inherited `ios` and `macos`, `workflow-source-status=最新`, and a locked Development Plan without AXPress. Native keyboard focus moved left from 方案确认 to 需求评审, right back to 方案确认, and a second right stayed on the still-locked stage. Debug fixture had no live input or preview menu. See [AX results](macos-ax-results.txt). |
| Native Preview/Execute | Passed against the live TLS fixture. Preview displayed `服务端允许 · r5`; confirming Execute advanced the cockpit to r6. |
| Native conflict recovery | Passed with two app instances. Both previewed r6 successfully; the first Execute advanced to r7, the second reported `版本冲突（服务端 r7）。请刷新并重新预览。`, and close + refresh displayed r7. |
| Screenshots | [Before: demo baseline](../issue-293-workflow-cockpit/macos-after-desktop.png). After: [live r6 desktop](macos-live-r6.png) and [live r6 narrow](macos-live-r6-narrow.png). Interaction evidence: [live r5](macos-live-r5.png), [server-approved preview](macos-preview-approved-r5.png), [native conflict](macos-conflict-r6.png), and [refreshed r7](macos-conflict-refreshed-r7.png). |

The Swift integration drove a real PostgreSQL-backed workflow over TLS: r5 gate and source reads, denied Preview for an unassigned role, rejection of an out-of-state action, unchanged r5 after Preview, explicit Execute advancing to r6, conflict on a second confirmation, and recovery by reloading the newer revision with a locked Baseline v1 and the newest writeback. The server regression separately exercised bounded history, source references from earlier materialized Issue/PR attempts, and unknown-delivery reconciliation. The provider document in the integration used controlled GitHub data; this did not contact GitHub.

The native run used the real built app and the same fixture endpoint. WindowServer did not list the app window through `CGWindowListCopyWindowInfo`; the evidence probe resolved the AX window ID through `_AXUIElementGetWindow` and captured that exact window with `screencapture -l`. This private API is confined to the evidence probe; product code does not use it. Real GitHub credentials, external provider fixtures for all object kinds, Release packaging and post-merge UX sign-off are not claimed by this local run.

## Reproduce on a local macOS session

Use an isolated PostgreSQL instance and a fresh rendezvous path per run. The following starts the real services with controlled provider data and test-only authentication. The fixture creates a throwaway migrated database, binds to a loopback port and exits when the matching `.stop` file exists, or after six minutes.

```sh
export TEST_DATABASE_URL='<disposable local PostgreSQL connection URL>'
export KSHIFT_WORKFLOW_FIXTURE_PATH="$(mktemp -d)/workflow.json"
cargo test --offline --locked -p kshift-server --test github_write_integration \
  macos_cockpit_tls_fixture -- --ignored --nocapture
```

In another terminal, use the same `KSHIFT_WORKFLOW_FIXTURE_PATH`, then run `KSHIFT_CARGO_OFFLINE=1 make swift-test` or `swift test --filter WorkflowCockpit`. That test advances the workflow; launch a new fixture for UI capture. For the GUI set `KSHIFT_DEMO_MODE=0`, `KSHIFT_ENDPOINT` from the JSON, `KSHIFT_TLS_DOMAIN=localhost`, `KSHIFT_CA_PATH` to `fixtures/tls/ca.pem`, and `KSHIFT_TOKEN=workflow-owner` **only for this fixture**. Open the fixture project and Workflow ID from the JSON. The Debug fixture path uses `KSHIFT_DEMO_MODE=1` without the TLS variables.

[The native probe](check-macos.swift) can run `live <pid> <out-dir> <project-id> <workflow-id>` or `demo <pid> <out-dir>`; compile it with `swiftc` and run in a visible GUI session with Accessibility and Screen Recording trust. `KSHIFT_AX_ONLY=1` disables capture. Use `prepare-conflict` in one app window, run the `live` sequence in a second instance on the same fixture, then use `finish-conflict` on the first. To stop the fixture, create `${KSHIFT_WORKFLOW_FIXTURE_PATH%.*}.stop`.
