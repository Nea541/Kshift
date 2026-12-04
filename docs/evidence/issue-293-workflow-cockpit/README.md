---
slug: /evidence/issue-293-workflow-cockpit
title: macOS workflow cockpit evidence
type: reference
status: active
updated: "2026-12-04"
keywords:
  - Workflow
  - macOS
  - Evidence
description: Records the native workflow cockpit fixture, test results, and screenshots for Issue 293.
---

# macOS workflow cockpit evidence

- Baseline: `6082dab` on `origin/main`; After: implementation in `issue/293-macos-workflow-cockpit`.
- Environment: arm64 Mac, macOS 27.0.1, Xcode 27.2, Dark Mode, tested December 4, 2026.
- Scope: native macOS Debug app on local fixtures. No production task, provider authorization, network read, or GitHub write is exercised by the cockpit.

## Before and After

| Evidence | Before | After |
| --- | --- | --- |
| Desktop (1180 pt wide) | [Existing Workspace](macos-before-desktop.png) | [Review rail and all seven gates](macos-after-desktop.png) |
| Narrow (940 pt wide) | [Existing Workspace](macos-before-narrow.png) | [Cockpit at narrow width](macos-after-narrow.png), [rail and matrix scrolled horizontally](macos-after-narrow-scrolled.png) |
| Embedded source and timeline | Not present in this Workspace | [Provider body and comments in order](macos-after-source.png), [automatic simulated writeback after advancing](macos-after-writeback.png) |
| Degraded source states | Not part of baseline | [Stale cache](macos-after-stale.png), [read error](macos-after-error.png), [unauthorized](macos-after-unauthorized.png) |

The native AX probe also checks the loading, missing and permission-denied labels; that a locked node has no `AXPress`; that left/right move between selectable nodes; that Escape restores the Workspace; and that advancing through the fixture at narrow width auto-reveals Archive on the rail. Initial source readback checks native document order and copyable deep links. The stale screenshot shows the retained cache; document retention is independently tested in the fixture suite.

## Checks

| Command | Observed result |
| --- | --- |
| `KSHIFT_CARGO_OFFLINE=1 ./scripts/build-ffi.sh macos` | PASS — built host FFI archive |
| `KSHIFT_FFI_PATH="$PWD/.build/ffi/macos/libkshift_ffi.a" swift test --filter WorkflowCockpitTests` | PASS — 5 tests, including all 7 parameterized provider scenarios |
| `KSHIFT_FFI_PATH="$PWD/.build/ffi/macos/libkshift_ffi.a" swift test` | PASS — 134 XCTest cases reported (3 live-only skips, 0 failures), plus 5 Swift Testing tests |
| `KSHIFT_CARGO_OFFLINE=1 make mac-build` | PASS — `BUILD SUCCEEDED` |
| `./scripts/check-r0.sh` | PASS — including capability catalog (51 capabilities, 29 RPCs), UI capability mapping (2 platforms, 48 mappings, 15 exceptions), and reverse coverage. Optional Mermaid parser skipped because `MERMAID_EXTRACTOR` was unset. The initial sandbox run could not bind the loopback HTTP test; the permitted rerun passed. |
| `./scripts/check-platform-boundaries.sh` | PASS — shared-source and platform capability boundaries |
| `check-macos before ...` and `check-macos after ...` | PASS — native window captures and [AX readback](macos-ax-results.txt) |

## Reproduce

Use the Debug app from `make mac-build`. Start it with `KSHIFT_DEMO_MODE=1` (do not set `KSHIFT_USE_FFI=1`). The entry is **交付链路样例** in the Workspace toolbar, or **⌘⌥W**. Use **样例场景** to inspect source states; changing the scenario restarts the sample.

To drive the same interactions and captures, compile [check-macos.swift](check-macos.swift) with `swiftc`, launch the app binary with the fixture inputs below, then run the probe with the resulting PID. The GUI session needs Accessibility and Screen Recording permission for the probe. Run `before` against a locally built baseline binary and `after` against the new binary. Write generated evidence into a dedicated output directory outside the checked-in captures unless deliberately refreshing them.

```bash
swiftc docs/evidence/issue-293-workflow-cockpit/check-macos.swift -o /tmp/check-kshift-293
app="$PWD/build/DerivedData/Build/Products/Debug/Kshift-macOS.app/Contents/MacOS/Kshift-macOS"
out=$(mktemp -d)
KSHIFT_DEMO_MODE=1 KSHIFT_RESET_PLANNER_VIEW_STATE=1 KSHIFT_NOW=2026-12-04T10:00:00Z \
  "$app" -ApplePersistenceIgnoreState YES -NSQuitAlwaysKeepsWindows NO &
pid=$!
sleep 2
/tmp/check-kshift-293 after "$pid" "$out"
```

## Boundary and remaining acceptance

`WorkflowCockpitBoundary` is a presentation interface, not an API contract. A live adapter needs #291 and the corresponding source/transition contracts. The fixture is registered in `platform-capabilities.v1.json` under `excluded_product_surfaces`; no live capability ID, UI map, adapter schema, CLI path, or cross-adapter parity is claimed. The mock path simulates linear completion, not production approval, rollback, retries, or delivery. Deep links are copyable text to keep navigation inside the cockpit. No production release notes or FAQ change is needed for the Debug-only entry.

Not run: live provider and cross-adapter workflow acceptance (#291 unavailable), iOS/Windows UI acceptance (outside the macOS assignment), dedicated VoiceOver speech, alternate appearance or accessibility-setting runs, and post-merge/CD/UX final acceptance (local commit only).
