#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
udid="${KSHIFT_VOICEOVER_IOS_DEVICE:-}"
[[ -n "$udid" ]] || { echo "Set KSHIFT_VOICEOVER_IOS_DEVICE to a dedicated simulator UDID." >&2; exit 2; }
out="${KSHIFT_VOICEOVER_OUTPUT:-$root/build/voiceover-probe-$(date +%Y%m%d-%H%M%S)}"
mkdir -p "$out"
cd "$root"
xcodegen generate >"$out/xcodegen.log" 2>&1
xcrun simctl bootstatus "$udid" -b >"$out/boot.log" 2>&1
xcrun simctl spawn "$udid" defaults read com.apple.Accessibility >"$out/accessibility-defaults.txt"
voiceover_prefs="$HOME/Library/Developer/CoreSimulator/Devices/$udid/data/Library/Preferences/com.apple.VoiceOverTouch.plist"
plutil -p "$voiceover_prefs" >"$out/voiceover-prefs.txt"
rg -q 'VOTIsRunningKey = 1' "$out/accessibility-defaults.txt" || {
  echo "VoiceOver is not running. Enable VoiceOver in Settings first." >&2
  exit 3
}
rg -q '"VoiceOverCaptionPanelEnabled" => true' "$out/voiceover-prefs.txt" || {
  echo "VoiceOver Caption Panel is not enabled. Enable it in Settings first." >&2
  exit 4
}

xcodebuild -project Kshift.xcodeproj -scheme Kshift-iOS -configuration Debug \
  -destination "id=$udid" -derivedDataPath "$root/build/DerivedData" \
  -parallel-testing-enabled NO \
  -only-testing:Kshift-iOS-PlannerUITests/KshiftVoiceOverProbeUITests/testVoiceOverCaptions \
  -resultBundlePath "$out/caption.xcresult" test >"$out/caption.log" 2>&1
xcrun xcresulttool export attachments --path "$out/caption.xcresult" --output-path "$out/attachments" >"$out/export.log" 2>&1
if [[ -n "${KSHIFT_R3_EVIDENCE_ENDPOINT:-}" && -n "${KSHIFT_TOKEN:-}" && -n "${KSHIFT_ACTOR_ID:-}" && -n "${KSHIFT_CA_PEM:-}" ]]; then
  xcodebuild -project Kshift.xcodeproj -scheme Kshift-iOS -configuration Debug \
    -destination "id=$udid" -derivedDataPath "$root/build/DerivedData" \
    -parallel-testing-enabled NO \
    -only-testing:Kshift-iOS-PlannerUITests/KshiftVoiceOverProbeUITests/testVoiceOverPredictionAndFactCaptions \
    -resultBundlePath "$out/live.xcresult" test >"$out/live.log" 2>&1
  xcrun xcresulttool export attachments --path "$out/live.xcresult" --output-path "$out/live-attachments" >"$out/live-export.log" 2>&1
fi
cat >"$out/result.txt" <<EOF
VoiceOver caption probe: PASS
Simulator: $udid
Attachments: $out/attachments
This proves VoiceOver started and the caption panel produced Kshift text.
A separate live R3 prediction run is required to claim prediction-vs-fact coverage.
EOF
cat "$out/result.txt"
