---
slug: /evidence/gui-mcp-live/r3/voiceover
title: VoiceOver caption probe summary
type: report
status: review
updated: "2026-12-02"
keywords:
  - VoiceOver
  - caption panel
  - accessibility evidence
description: Native VoiceOver Caption Panel evidence for live R3 predicted and factual delays on macOS and iOS.
---

# VoiceOver caption probe summary

Real VoiceOver Caption Panel output distinguishes predicted delay from factual delay on both macOS and iOS. The macOS follow-up closes the evidence gap, not issue #192 or the separate release acceptance.

## iOS summary

| Run | Time (+08:00) | Result |
| --- | --- | --- |
| iOS demo fixture | 2026-12-02 13:46:50–13:47:37 | 1 passed / 0 failed / 0 skipped |
| iOS R3 live fixture | 2026-12-02 13:47:40–13:48:31 | 1 passed / 0 failed / 0 skipped |

`KshiftVoiceOverProbeUITests/testVoiceOverCaptions` and `testVoiceOverPredictionAndFactCaptions` passed against the dedicated iPhone 18 Pro Simulator, iOS 27.0 (24A434), Xcode 27.2. VoiceOver was running (`VOTIsRunningKey = 1`, `VoiceOverTouchEnabled = 1`) and `VoiceOverCaptionPanelEnabled = true`.

- [Board loaded caption](ios/board-loaded-voiceover-caption.png): `Kshift Dev, Launch Room, 已加载`
- [Factual delay caption](ios/factual-delay-voiceover-caption.png): `实现跨日甘特行, 11-30 至 12-03, 原计划 11-30 至 12-01, 延期 2 天, 1…`
- [R3 live predicted caption](ios/predicted-delay-voiceover-caption.png): `预计延期 3 天`
- [R3 live factual caption](ios/factual-delay-live-voiceover-caption.png): `Linkage root, 11-29 至 12-01, 原计划 11-27 至 11-29, 延期 2 天, 负责…`
- [Runtime and caption settings](ios/probe.txt)
- [Demo xcresult summary](ios/demo-summary.json)
- [Live xcresult summary](ios/live-summary.json)
- [Script result](ios/script-result.txt)
- [Screenshot hashes](ios/screenshots.sha256)

These are caption-panel screenshots, not AX-tree dumps. The focused Gantt row is outlined by VoiceOver and the bottom caption contains the spoken task text.

## Live R3 run

The live TLS fixture was reached after passing the CA PEM in both test-runner and app launch environments. The VoiceOver caption panel independently displayed `预计延期 3 天` for the prediction node and `延期 2 天` for the factual Gantt row.

## macOS live R3 run

On 2026-12-02 (UTC+08:00), `Kshift Dev` built from `07be88baabf5d65fd3434afee8d5f9eda84c6532` ran on a MacBook Pro (MacBookPro18,2), macOS 27.0.1 (26A434), Xcode 27.2 (27B52). The app used a separate local TLS server and a disposable PostgreSQL 18 database. The R3 fixture's linked GUI edit committed revision 6; the typed client confirmed that the forecast also came from revision 6. The two platforms used different fixture runs, so their delay counts differ.

| Live target | What the native panel displayed |
| --- | --- |
| `A Root` Gantt row | [`延期 1 天`](macos/factual-delay-caption.png) with the task name and original and current dates |
| `A Root` separate prediction label | [`预计延期 4 天`](macos/predicted-delay-caption.png) |
| `C Missing dates` separate prediction label | [`预计延期未知：缺少可信的计划起止日期`](macos/unknown-prediction-caption.png) |

The three PNGs were taken directly from the on-screen window owned by the macOS `VoiceOver` process, not from the Kshift window or its AX tree. The [Gantt context](macos/live-gantt-context.png) was captured separately; it is not caption evidence. See the [runtime and navigation record](macos/runtime.txt), [linked GUI receipt](macos/gui-receipt.json), [typed-client checkpoint extract](macos/r3-checkpoint-extract.json), and [SHA-256 manifest](macos/SHA256SUMS).

### Reproduce macOS capture

1. Build `Kshift-macOS` in Debug using `-derivedDataPath build/DerivedData`. Use the isolated TLS/PostgreSQL fixture setup documented in the [live R3 rerun instructions](../README.md): seed with `live_ui_fixture --r3-seed`, launch the Debug app with the live fixture connection, then use `scripts/drive-macos-live-r3.swift` in `linked` mode against the root task. Keep that app open on Plan Depth → Gantt after the linked edit; the full live E2E script itself exits and cleans up its app and server.
2. In VoiceOver Utility → Visuals → Panels and Menus, verify **Show caption panel** is on. In Navigation, verify **Synchronize keyboard focus and VoiceOver cursor** is on. If the panel is enabled but isn't displayed during focus changes, turn VoiceOver off and back on via System Settings → Accessibility → VoiceOver, as in this run.
3. Use **Tab** to focus the root task (not activate it). Confirm the factual caption. Press **Control–Option–Right Arrow** to read the separate prediction. Use **Control–Option–Left Arrow** once to return to the factual row and a second time to read the preceding unknown prediction. In this run the authorized system-wide key input was `osascript -e 'tell application "System Events" to key code 124 using {control down, option down}'` (use `123` for Left Arrow); app-targeted input did not reach the VoiceOver global handler. No VoiceOver AppleScript-control permission was granted or needed.
4. Identify the current on-screen window owned by `VoiceOver` (for example via `CGWindowListCopyWindowInfo`). Run `/usr/sbin/screencapture -x -o -l <caption-window-id> <output.png>` after each utterance and check the actual image content; window IDs are per session. Verify the archive with `(cd docs/evidence/gui-mcp-live/r3/voiceover/macos && shasum -a 256 -c SHA256SUMS)`.

This was a local GUI probe, not a CI test or an audio recording. The earlier [blocked probes](../voiceover-probe.txt) remain historical; the subsequent macOS run did not rely on the VoiceOver scripting API or substitute AX for speech.

## Rerun iOS

```bash
KSHIFT_VOICEOVER_IOS_DEVICE=<dedicated-udid> ./scripts/probe-voiceover-caption-ios.sh
```

Before running the script, enable VoiceOver and Show Caption Panel in the simulator Settings. The script verifies those runtime preferences, captures the Kshift demo captions, and optionally runs the R3 live prediction/fact pair when endpoint, token, actor, and CA PEM variables are configured. It is local-only because it requires a GUI-capable macOS host, a dedicated Simulator, and system accessibility services.
