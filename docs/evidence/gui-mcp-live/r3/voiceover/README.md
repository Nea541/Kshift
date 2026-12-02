---
slug: /evidence/gui-mcp-live/r3/voiceover
title: VoiceOver caption probe summary
type: report
status: blocked
updated: "2026-12-02"
keywords:
  - VoiceOver
  - caption panel
  - accessibility evidence
description: iOS VoiceOver caption summary with separate demo and live runs; macOS remains blocked.
---

# VoiceOver caption probe summary

Status: **iOS pass; macOS blocked**. Real VoiceOver caption output now covers both predicted and factual delay labels on iOS. #192 remains Open / Blocked because the required macOS real VoiceOver evidence is still unavailable.

## Summary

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

## Remaining blocker

macOS VoiceOver is running and `Show caption panel` is enabled, but the authorized AppleScript setting file is absent and the existing `last phrase`/caption probes return `-1728`. No macOS utterance is claimed. See [voiceover-probe.txt](../voiceover-probe.txt).

## Rerun

```bash
KSHIFT_VOICEOVER_IOS_DEVICE=<dedicated-udid> ./scripts/probe-voiceover-caption-ios.sh
```

Before running the script, enable VoiceOver and Show Caption Panel in the simulator Settings. The script verifies those runtime preferences, captures the Kshift demo captions, and optionally runs the R3 live prediction/fact pair when endpoint, token, actor, and CA PEM variables are configured. It is local-only because it requires a GUI-capable macOS host, a dedicated Simulator, and system accessibility services.
