#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
udid="${KSHIFT_VOICEOVER_IOS_DEVICE:-}"
[[ -n "$udid" ]] || { echo "Set KSHIFT_VOICEOVER_IOS_DEVICE to a dedicated simulator UDID." >&2; exit 2; }
for name in KSHIFT_R3_EVIDENCE_ENDPOINT KSHIFT_TOKEN KSHIFT_ACTOR_ID KSHIFT_CA_PEM; do
  [[ -n "${!name:-}" ]] || { echo "Set $name for the live R3 VoiceOver probe." >&2; exit 2; }
done
out="${KSHIFT_VOICEOVER_OUTPUT:-$root/build/voiceover-probe-$(date +%Y%m%d-%H%M%S)}"
[[ ! -e "$out" ]] || { echo "Output path already exists: $out" >&2; exit 2; }
mkdir -p "$out"
cd "$root"
xcodegen generate >"$out/xcodegen.log" 2>&1
xcrun simctl bootstatus "$udid" -b >"$out/boot.log" 2>&1
xcrun simctl spawn "$udid" defaults read com.apple.Accessibility >"$out/accessibility-defaults.txt"
voiceover_prefs="$HOME/Library/Developer/CoreSimulator/Devices/$udid/data/Library/Preferences/com.apple.VoiceOverTouch.plist"
plutil -p "$voiceover_prefs" >"$out/voiceover-prefs.txt"
rg -q 'VoiceOverTouchEnabled = 1' "$out/accessibility-defaults.txt" || {
  echo "VoiceOverTouchEnabled is not 1. Enable VoiceOver in Settings first." >&2
  exit 3
}
rg -q 'VOTIsRunningKey = 1' "$out/accessibility-defaults.txt" || {
  echo "VoiceOver is not running. Enable VoiceOver in Settings first." >&2
  exit 3
}
rg -q '"VoiceOverCaptionPanelEnabled" => true' "$out/voiceover-prefs.txt" || {
  echo "VoiceOver Caption Panel is not enabled. Enable it in Settings first." >&2
  exit 4
}

summary_json() {
  local result="$1" summary="$2" label="$3"
  xcrun xcresulttool get test-results summary --path "$result" >"$summary"
  python3 - "$summary" "$label" <<'PY'
import json
import pathlib
import sys
summary = json.loads(pathlib.Path(sys.argv[1]).read_text())
label = sys.argv[2]
passed = summary.get("passedTests")
failed = summary.get("failedTests")
skipped = summary.get("skippedTests")
total = summary.get("totalTestCount")
if passed != 1 or failed != 0 or skipped != 0 or total != 1:
    raise SystemExit(
        f"{label}: expected exactly 1 passed/0 failed/0 skipped/1 total, got "
        f"{passed} passed/{failed} failed/{skipped} skipped/{total} total"
    )
print(f"{label}: passed={passed} failed={failed} skipped={skipped} total={total}")
PY
}

check_attachments() {
  local manifest="$1" label="$2"
  shift 2
  python3 - "$manifest" "$label" "$@" <<'PY'
import json
import pathlib
import sys
manifest_path = pathlib.Path(sys.argv[1])
label = sys.argv[2]
required = sys.argv[3:]
try:
    records = json.loads(manifest_path.read_text())
except Exception as error:
    raise SystemExit(f"{label}: cannot read attachment manifest: {error}")
attachments = [
    attachment
    for record in records
    for attachment in record.get("attachments", [])
]
missing = []
for required_name in required:
    matches = [
        attachment for attachment in attachments
        if attachment.get("suggestedHumanReadableName", "").startswith(required_name)
    ]
    if len(matches) != 1:
        missing.append(f"{required_name} (matches={len(matches)})")
        continue
    exported = manifest_path.parent / matches[0].get("exportedFileName", "")
    if not exported.is_file() or exported.stat().st_size == 0:
        missing.append(f"{required_name} (missing/empty {exported.name})")
if missing:
    raise SystemExit(f"{label}: invalid attachments: {', '.join(missing)}")
print(f"{label}: attachments verified: {', '.join(required)}")
PY
}

live_test_env=(
  "TEST_RUNNER_KSHIFT_R3_EVIDENCE_ENDPOINT=$KSHIFT_R3_EVIDENCE_ENDPOINT"
  "TEST_RUNNER_KSHIFT_TOKEN=$KSHIFT_TOKEN"
  "TEST_RUNNER_KSHIFT_ACTOR_ID=$KSHIFT_ACTOR_ID"
  "TEST_RUNNER_KSHIFT_CA_PEM=$KSHIFT_CA_PEM"
)

run_case() {
  local label="$1" test="$2" result="$3"
  local case_dir="$out/$label"
  mkdir -p "$case_dir"
  env "${live_test_env[@]}" xcodebuild -project Kshift.xcodeproj -scheme Kshift-iOS -configuration Debug \
    -destination "id=$udid" -derivedDataPath "$root/build/DerivedData" \
    -parallel-testing-enabled NO -only-testing:"$test" \
    -resultBundlePath "$result.xcresult" test >"$result.log" 2>&1
  summary_json "$result.xcresult" "$case_dir/summary.json" "$label"
  xcrun xcresulttool export attachments --path "$result.xcresult" --output-path "$case_dir/attachments" \
    >"$case_dir/export.log" 2>&1
  printf '%s\n' "$case_dir/attachments/manifest.json" >/dev/null
}

run_case demo \
  Kshift-iOS-PlannerUITests/KshiftVoiceOverProbeUITests/testVoiceOverCaptions \
  "$out/demo"
check_attachments "$out/demo/attachments/manifest.json" demo \
  ios-voiceover-board-loaded ios-voiceover-factual-delay-caption

run_case live \
  Kshift-iOS-PlannerUITests/KshiftVoiceOverProbeUITests/testVoiceOverPredictionAndFactCaptions \
  "$out/live"
check_attachments "$out/live/attachments/manifest.json" live \
  ios-voiceover-predicted-delay-live-caption ios-voiceover-factual-delay-live-caption

cat >"$out/result.txt" <<EOF
VoiceOver caption probe: PASS
Simulator: $udid
Demo: 1 passed / 0 failed; board and factual caption attachments verified
Live R3: 1 passed / 0 failed; predicted and factual caption attachments verified
VoiceOverTouchEnabled=1; VOTIsRunningKey=1; VoiceOverCaptionPanelEnabled=true
Output: $out
EOF
cat "$out/result.txt"
