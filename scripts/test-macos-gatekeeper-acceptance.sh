#!/bin/zsh
emulate -LR zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
source "$ROOT/scripts/macos-gatekeeper-acceptance-lib.sh"

if [[ "$(/usr/bin/uname -s)" != 'Darwin' ]]; then
  printf 'SKIP: macOS Gatekeeper acceptance tests require Darwin tools\n'
  exit 0
fi

scratch="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/kshift-gatekeeper-test.XXXXXX")"
cleanup() {
  /bin/rm -rf -- "$scratch"
}
trap cleanup EXIT

passed=0
fail() {
  printf 'FAIL: %s\n' "$1" >&2
  exit 1
}
pass() {
  printf 'PASS: %s\n' "$1"
  (( passed += 1 ))
}
expect_failure() {
  local description="$1"
  shift
  if "$@" >/dev/null; then
    fail "$description unexpectedly passed"
  fi
  pass "$description fails closed"
}

head -3 "$ROOT/scripts/run-macos-gatekeeper-acceptance.sh" | /usr/bin/grep -n 'emulate -LR zsh' >/dev/null || fail 'runner must emulate zsh before set -euo pipefail'
/usr/bin/grep -Fq 'if ! kga_first_open_classification_matches "$SIGNING_STATUS"' "$ROOT/scripts/run-macos-gatekeeper-acceptance.sh" || fail 'runner does not enforce first-open classification'
/usr/bin/grep -Fq 'curl -q --disable' "$ROOT/scripts/run-macos-gatekeeper-acceptance.sh" || fail 'receipt curl does not disable config injection'
/usr/bin/grep -Fq 'EXPECTED_RELEASE_TRUST_ANCHOR_SHA256="a26c70e1201fb8c94c122bbab334188c20edb7d64eb7b6a805e78212fc5b9d1b"' "$ROOT/scripts/run-macos-gatekeeper-acceptance.sh" || fail 'release trust anchor digest is not pinned in runner code'
if /usr/bin/grep -Fq -- '--release-trust-anchor)' "$ROOT/scripts/run-macos-gatekeeper-acceptance.sh"; then
  fail 'runner still accepts a caller-selected release trust anchor'
fi
pass 'release trust anchor path and digest are code-pinned without caller override'
/usr/bin/grep -Fq -- "--proto '=https'" "$ROOT/scripts/run-macos-gatekeeper-acceptance.sh" || fail 'receipt curl does not pin HTTPS'
if /usr/bin/grep -Fq 'capture_screen "$EVIDENCE_DIR/screenshots' "$ROOT/scripts/run-macos-gatekeeper-acceptance.sh"; then
  fail 'runner captures screenshots directly into evidence before confirmation'
fi
/usr/bin/grep -Fq 'FIRST_SCREENSHOT_STAGE="$STAGE/screenshots/first-open-prompt.png"' "$ROOT/scripts/run-macos-gatekeeper-acceptance.sh" || fail 'prompt screenshot is not captured in private staging'
/usr/bin/grep -Fq 'prompt_text_stage="$STAGE/prompt-text.txt"' "$ROOT/scripts/run-macos-gatekeeper-acceptance.sh" || fail 'free-text prompt is not staged before publication'
/usr/bin/grep -Fq 'kga_finalize_interrupted_evidence "$EVIDENCE_DIR"' "$ROOT/scripts/run-macos-gatekeeper-acceptance.sh" || fail 'EXIT cleanup is not wired to safe interrupted report'
pass 'interrupted capture writes images and free text only to private staging before confirmation'

if kga_version_ge '27.0.1' '26.0' && ! kga_version_ge '25.9.9' '26.0'; then
  pass 'macOS version comparison enforces the manifest minimum'
else
  fail 'macOS version comparison returned an unexpected result'
fi
for malformed in '14.hello' '14..2' '14.0.0.0.1' '14' '14.0.'; do
  expect_failure "malformed version $malformed" kga_version_ge "$malformed" '14.0'
done

fresh_hex="$(/usr/bin/printf '%x' "$(/bin/date +%s)")"
stale_hex="$(/usr/bin/printf '%x' "$(( $(/bin/date +%s) - 172800 ))")"
if kga_natural_quarantine_ok "0083;$fresh_hex;Safari;12345678-1234-1234-1234-123456789ABC" &&
   kga_quarantine_fresh "0083;$fresh_hex;Safari;12345678-1234-1234-1234-123456789ABC" &&
   ! kga_quarantine_fresh "0083;$stale_hex;Safari;12345678-1234-1234-1234-123456789ABC" &&
   kga_natural_quarantine_ok "0083;$fresh_hex;com.apple.archiveutility;12345678-1234-1234-1234-123456789ABC" zip_app &&
   ! kga_natural_quarantine_ok "0083;$fresh_hex;com.apple.archiveutility;12345678-1234-1234-1234-123456789ABC" &&
   ! kga_natural_quarantine_ok "0083;$fresh_hex;sharingd;12345678-1234-1234-1234-123456789ABC" &&
   ! kga_natural_quarantine_ok "083;$fresh_hex;Safari;12345678-1234-1234-1234-123456789ABC" &&
   ! kga_natural_quarantine_ok "0083;$fresh_hex;Safari;not-a-uuid" &&
   ! kga_natural_quarantine_ok "0083;$fresh_hex;Safari;--------" &&
   ! kga_natural_quarantine_ok '0083;KshiftGatekeeperAcceptance;Safari;12345678-1234-1234-1234-123456789ABC'; then
  pass 'natural quarantine requires hex timestamp, browser/Archive Utility agent, valid flags/UUID, and rejects runner provenance'
else
  fail 'natural quarantine validation returned an unexpected result'
fi

uuid='11111111-2222-3333-4444-555555555555'
serial='TESTSERIAL123'
model='Mac16,1'
attestation="$scratch/host-attestation.json"
cat > "$attestation" <<JSON
{
  "schema_version": 1,
  "issue": 184,
  "environment_kind": "physical_external",
  "development_host": false,
  "ci": false,
  "virtual_machine": false,
  "screen_clean": true,
  "no_sensitive_content": true,
  "artifact_download_method": "browser",
  "artifact_open_method": "finder",
  "manual_quarantine_modification": false,
  "host_uuid": "$uuid",
  "hardware_serial": "$serial",
  "machine_model": "$model",
  "attested_by": "@external-operator",
  "approved_by": "@wyz541",
  "attested_at": "2026-12-03T00:00:00Z",
  "receipt_nonce": "11111111-2222-4333-8444-555555555555",
  "notes": "test fixture"
}
JSON
if kga_validate_host_attestation "$attestation" "$uuid" "$serial" "$model" 0 0; then
  pass 'machine-bound physical external attestation passes'
else
  fail "valid attestation failed: $KGA_ATTESTATION_ERROR"
fi
expect_failure 'attestation with CI environment' kga_validate_host_attestation "$attestation" "$uuid" "$serial" "$model" 1 0
expect_failure 'attestation with hosted VM indicator' kga_validate_host_attestation "$attestation" "$uuid" "$serial" "$model" 0 1
expect_failure 'attestation bound to another host serial' kga_validate_host_attestation "$attestation" "$uuid" 'OTHER-SERIAL' "$model" 0 0
sed 's/"manual_quarantine_modification": false/"manual_quarantine_modification": true/' "$attestation" > "$scratch/manual-quarantine-attestation.json"
expect_failure 'attestation admitting manual quarantine modification' kga_validate_host_attestation "$scratch/manual-quarantine-attestation.json" "$uuid" "$serial" "$model" 0 0
sed 's/"approved_by": "@wyz541"/"approved_by": "@other"/' "$attestation" > "$scratch/unapproved-attestation.json"
expect_failure 'attestation without @wyz541 approval' kga_validate_host_attestation "$scratch/unapproved-attestation.json" "$uuid" "$serial" "$model" 0 0

receipt_time="$(/bin/date -u '+%Y-%m-%dT%H:%M:%SZ')"
receipt_expiry_epoch=$(( $(/bin/date +%s) + 3600 ))
receipt_expiry="$(/bin/date -u -r "$receipt_expiry_epoch" '+%Y-%m-%dT%H:%M:%SZ')"
receipt_attestation="$scratch/receipt-attestation.json"
sed "s/2026-12-03T00:00:00Z/$receipt_time/" "$attestation" > "$receipt_attestation"
attestation_sha="$(kga_sha256 "$receipt_attestation")"
host_fp='aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa'
receipt_nonce='11111111-2222-4333-8444-555555555555'
receipt_body="$scratch/receipt-body.json"
receipt_body_plist="$scratch/receipt-body.plist"
/usr/bin/plutil -create xml1 "$receipt_body_plist"
/usr/bin/plutil -insert schema -string 'kshift-external-host-approval/v1' "$receipt_body_plist"
/usr/bin/plutil -insert issue -integer 184 "$receipt_body_plist"
/usr/bin/plutil -insert action -string approve "$receipt_body_plist"
/usr/bin/plutil -insert decision -string approve_physical_external "$receipt_body_plist"
/usr/bin/plutil -insert approved_by -string '@wyz541' "$receipt_body_plist"
/usr/bin/plutil -insert attestation_sha256 -string "$attestation_sha" "$receipt_body_plist"
/usr/bin/plutil -insert host_fingerprint_sha256 -string "$host_fp" "$receipt_body_plist"
/usr/bin/plutil -insert receipt_nonce -string "$receipt_nonce" "$receipt_body_plist"
/usr/bin/plutil -insert issued_at -string "$receipt_time" "$receipt_body_plist"
/usr/bin/plutil -insert expires_at -string "$receipt_expiry" "$receipt_body_plist"
/usr/bin/plutil -convert json -o "$receipt_body" "$receipt_body_plist"
receipt_api="$scratch/receipt.json"
/usr/bin/plutil -create xml1 "$receipt_api"
/usr/bin/plutil -insert id -integer 123456 "$receipt_api"
/usr/bin/plutil -insert user -json '{"login":"wyz541"}' "$receipt_api"
/usr/bin/plutil -insert created_at -string "$receipt_time" "$receipt_api"
/usr/bin/plutil -insert updated_at -string "$receipt_time" "$receipt_api"
/usr/bin/plutil -insert issue_url -string 'https://api.github.com/repos/wyz541/Kshift/issues/184' "$receipt_api"
/usr/bin/plutil -insert body -string "$(cat "$receipt_body")" "$receipt_api"
/usr/bin/plutil -convert json -o "$receipt_api" "$receipt_api"
kga_validate_external_receipt "$receipt_api" "$receipt_body" 123456 "$attestation_sha" "$host_fp" "$receipt_time" "$receipt_nonce" 184 86400 || fail "valid external receipt failed: $KGA_RECEIPT_ERROR"
sed 's/"login":"wyz541"/"login":"other"/' "$receipt_api" > "$scratch/receipt-wrong-user.json"
expect_failure 'external receipt by non-owner' kga_validate_external_receipt "$scratch/receipt-wrong-user.json" "$receipt_body" 123456 "$attestation_sha" "$host_fp" "$receipt_time" "$receipt_nonce" 184 86400
cp "$receipt_api" "$scratch/receipt-edited.json"
/usr/bin/plutil -replace updated_at -string '2026-12-03T00:00:01Z' "$scratch/receipt-edited.json"
expect_failure 'edited external receipt' kga_validate_external_receipt "$scratch/receipt-edited.json" "$receipt_body" 123456 "$attestation_sha" "$host_fp" "$receipt_time" "$receipt_nonce" 184 86400
sed "s/$attestation_sha/deadbeef/" "$receipt_body" > "$scratch/receipt-wrong-hash-body.json"
expect_failure 'external receipt with wrong attestation hash' kga_validate_external_receipt "$receipt_api" "$scratch/receipt-wrong-hash-body.json" 123456 "$attestation_sha" "$host_fp" "$receipt_time" "$receipt_nonce" 184 86400
denial_body="$scratch/receipt-denial.json"
cat > "$denial_body" <<JSON
{"schema":"kshift-external-host-approval/v1","issue":184,"action":"deny","decision":"approve_physical_external","approved_by":"@wyz541","attestation_sha256":"$attestation_sha","host_fingerprint_sha256":"$host_fp","receipt_nonce":"$receipt_nonce","issued_at":"$receipt_time","expires_at":"$receipt_expiry","reason":"I deny; quoted tokens issue=184 attestation_sha256=$attestation_sha host_fingerprint_sha256=$host_fp approved_by=@wyz541 external_host=physical_external"}
JSON
expect_failure 'explicit denial that quotes approval tokens' kga_validate_external_receipt "$receipt_api" "$denial_body" 123456 "$attestation_sha" "$host_fp" "$receipt_time" "$receipt_nonce" 184 86400
sed 's/}$/,"reason":"I deny; approved_by=@wyz541 issue=184 external_host=physical_external"}/' "$receipt_body" > "$scratch/receipt-approve-plus-denial.json"
expect_failure 'approval-shaped body with extra denial field' kga_validate_external_receipt "$receipt_api" "$scratch/receipt-approve-plus-denial.json" 123456 "$attestation_sha" "$host_fp" "$receipt_time" "$receipt_nonce" 184 86400
sed 's/^{/{"action":"deny",/' "$receipt_body" > "$scratch/receipt-duplicate-deny-first.json"
expect_failure 'duplicate action deny-first/approve-last JSON' kga_validate_external_receipt "$receipt_api" "$scratch/receipt-duplicate-deny-first.json" 123456 "$attestation_sha" "$host_fp" "$receipt_time" "$receipt_nonce" 184 86400
sed 's/"action":"approve"/"action":"deny","action":"approve"/' "$receipt_body" > "$scratch/receipt-duplicate-deny-last.json"
expect_failure 'duplicate action approve-last JSON' kga_validate_external_receipt "$receipt_api" "$scratch/receipt-duplicate-deny-last.json" 123456 "$attestation_sha" "$host_fp" "$receipt_time" "$receipt_nonce" 184 86400
stale_time="$(/bin/date -u -r $(( $(/bin/date +%s) - 172800 )) '+%Y-%m-%dT%H:%M:%SZ')"
sed "s/$receipt_time/$stale_time/g" "$receipt_body" > "$scratch/receipt-stale-body.json"
expect_failure 'stale external receipt' kga_validate_external_receipt "$receipt_api" "$scratch/receipt-stale-body.json" 123456 "$attestation_sha" "$host_fp" "$stale_time" "$receipt_nonce" 184 86400
pass 'external-owner structured receipt binds immutable comment, approval action, hashes, nonce, issue, author, and freshness'

identity_file="$scratch/identities.log"
printf '  0 valid identities found\n' > "$identity_file"
if kga_identity_inventory_ok 0 "$identity_file"; then
  pass 'successful security inventory with zero identities passes'
else
  fail "zero-identity inventory failed: $KGA_INVENTORY_ERROR"
fi
expect_failure 'security inventory command failure' kga_identity_inventory_ok 1 "$identity_file"
printf '  1) ABCDEF0123456789ABCDEF0123456789ABCDEF01  "Apple Development: person@example.invalid"\n' > "$identity_file"
expect_failure 'security inventory with a development identity' kga_identity_inventory_ok 0 "$identity_file"

empty_file="$scratch/empty.txt"
: > "$empty_file"
if kga_empty_inventory_ok 0 "$empty_file"; then
  pass 'successful empty process inventory passes'
else
  fail "empty process inventory failed: $KGA_INVENTORY_ERROR"
fi
expect_failure 'lsappinfo/process inventory command failure' kga_empty_inventory_ok 1 "$empty_file"
printf 'Kshift app residue\n' > "$identity_file"
expect_failure 'nonempty process inventory' kga_empty_inventory_ok 0 "$identity_file"

expected_exec='/Applications/Kshift.app/Contents/MacOS/Kshift-macOS'
mount_artifact="$scratch/mounted.dmg"
printf 'dmg fixture\n' > "$mount_artifact"
natural_mount_dir="$scratch/natural-mount"
natural_app="$mount_artifact.app"
mkdir -p "$natural_mount_dir/Kshift.app"
natural_app="$natural_mount_dir/Kshift.app"
cat > "$scratch/hdiutil-info.json" <<JSON
{"images":[{"image-path":"$mount_artifact","system-entities":[{"mount-point":"$natural_mount_dir"}]}]}
JSON
canonical_mount_artifact="$(kga_canonical_path "$mount_artifact")"
canonical_natural_app="$(kga_canonical_path "$natural_app")"
canonical_natural_mount="$(kga_canonical_path "$natural_mount_dir")"
[[ "$(kga_mount_point_for_image "$scratch/hdiutil-info.json" "$canonical_mount_artifact" "$canonical_natural_app")" == "$canonical_natural_mount" ]] || fail 'natural DMG mount correlation failed'
cat > "$scratch/hdiutil-info-wrong.json" <<JSON
{"images":[{"image-path":"$mount_artifact","system-entities":[{"mount-point":"/Volumes/Other"}]}]}
JSON
expect_failure 'DMG app outside the artifact mount point' kga_mount_point_for_image "$scratch/hdiutil-info-wrong.json" "$canonical_mount_artifact" "$canonical_natural_app"
pass 'DMG mount correlation binds the app to the exact artifact mount point'

if kga_process_command_matches_exact "$expected_exec" "$expected_exec --fixture" &&
   kga_process_command_matches_translocated 'Kshift.app' 'Kshift-macOS' '/private/var/folders/xx/yy/T/AppTranslocation/ABC-123/Kshift.app/Contents/MacOS/Kshift-macOS' &&
   ! kga_process_command_matches_translocated 'Kshift.app' 'Kshift-macOS' '/tmp/Other/Kshift.app/Contents/MacOS/Kshift-macOS' &&
   ! kga_process_command_matches_exact "$expected_exec" '/Applications/Other.app/Contents/MacOS/Kshift-macOS'; then
  pass 'process correlation accepts only exact or strict AppTranslocation paths with matching app/executable'
else
  fail 'process correlation returned an unexpected result'
fi
cat > "$scratch/window-info.json" <<'JSON'
[{"pid":1234,"bundleIdentifier":"com.wyz541.kshift.mac","windowCount":1,"windows":[{"position":[1,2],"size":[300,200]}]}]
JSON
kga_window_info_matches "$scratch/window-info.json" 1234 'com.wyz541.kshift.mac' || fail 'PID-bound window info was rejected'
expect_failure 'window info bound to another PID' kga_window_info_matches "$scratch/window-info.json" 5678 'com.wyz541.kshift.mac'
expect_failure 'window info bound to another bundle' kga_window_info_matches "$scratch/window-info.json" 1234 'com.example.other'
pass 'window evidence is bound to exact PID and bundle'

if kga_first_open_classification_matches ad-hoc 1 blocked &&
   ! kga_first_open_classification_matches ad-hoc 0 no_prompt_observed &&
   ! kga_first_open_classification_matches ad-hoc 1 allowed &&
   kga_first_open_classification_matches signed 0 no_prompt_observed &&
   kga_first_open_classification_matches notarized 1 allowed &&
   ! kga_first_open_classification_matches signed 1 blocked; then
  pass 'first-open classification matches explicit signing-status expectations'
else
  fail 'first-open classification expectation returned an unexpected result'
fi
adhoc_expected="$(kga_expected_spctl_result ad-hoc)"
signed_expected="$(kga_expected_spctl_result signed)"
if [[ "$adhoc_expected" == 'reject' && "$signed_expected" == 'allow' ]] &&
   kga_spctl_result_matches ad-hoc 3 &&
   ! kga_spctl_result_matches ad-hoc 0 &&
   ! kga_spctl_result_matches ad-hoc 127 &&
   kga_spctl_result_matches signed 0; then
  pass 'spctl expectations distinguish policy reject from tool failure'
else
  fail 'spctl expectation mapping returned an unexpected result'
fi

syspolicy_start=$(( $(/bin/date +%s) - 5 ))
syspolicy_time="$(/bin/date '+%Y-%m-%d %H:%M:%S%z')"
correlated="$scratch/syspolicy-event.json"
cat > "$correlated" <<JSON
[{"eventType":"logEvent","subsystem":"com.apple.syspolicy","processImagePath":"/usr/libexec/syspolicyd","processID":503,"timestamp":"$syspolicy_time","eventMessage":"bundleID=com.wyz541.kshift.mac rejected"}]
JSON
count="$(kga_validate_syspolicy_events "$correlated" "$scratch/syspolicy-evidence.log" "$syspolicy_start" 'com.wyz541.kshift.mac' 'fixture.zip' 'Kshift-macOS')" || fail 'valid syspolicy logEvent was rejected'
[[ "$count" == '1' ]] || fail "expected one correlated syspolicy event, got $count"
/usr/bin/grep -Fq 'eventType' "$scratch/syspolicy-evidence.log" && fail 'syspolicy evidence repeated raw event fields unexpectedly' || true
non_event="$scratch/syspolicy-non-event.json"
cat > "$non_event" <<JSON
[{"eventType":"logEvent","subsystem":"com.apple.syspolicy","processImagePath":"/usr/bin/other","processID":99,"timestamp":"$syspolicy_time","eventMessage":"bundleID=com.wyz541.kshift.mac","note":"bundleID=com.wyz541.kshift.mac"}]
JSON
expect_failure 'syspolicy record with bundle only on a non-event identity' kga_validate_syspolicy_events "$non_event" "$scratch/no-syspolicy.log" "$syspolicy_start" 'com.wyz541.kshift.mac' 'fixture.zip' 'Kshift-macOS'
bundle_only="$scratch/syspolicy-bundle-only.json"
cat > "$bundle_only" <<JSON
[{"eventType":"logEvent","subsystem":"com.apple.syspolicy","processImagePath":"/usr/libexec/syspolicyd","processID":503,"timestamp":"$syspolicy_time","eventMessage":"started","note":"com.wyz541.kshift.mac"}]
JSON
expect_failure 'syspolicy unrelated event with bundle on a non-message field' kga_validate_syspolicy_events "$bundle_only" "$scratch/no-syspolicy2.log" "$syspolicy_start" 'com.wyz541.kshift.mac' 'fixture.zip' 'Kshift-macOS'
pass 'syspolicy requires timestamped syspolicyd logEvent with bundle/artifact/executable identity in the event message'

macho="$scratch/arm64-macho"
/usr/bin/printf '\317\372\355\376\014\000\000\001\000\000\000\000\002\000\000\000' > "$macho"
/bin/dd if=/dev/zero bs=1 count=16 >> "$macho" 2>/dev/null
kga_is_thin_arm64_macho "$macho" || fail 'valid thin arm64 Mach-O header was rejected'
bad_macho="$scratch/x86_64-macho"
/usr/bin/printf '\317\372\355\376\007\000\000\001\000\000\000\000\002\000\000\000' > "$bad_macho"
/bin/dd if=/dev/zero bs=1 count=16 >> "$bad_macho" 2>/dev/null
expect_failure 'x86_64 Mach-O header' kga_is_thin_arm64_macho "$bad_macho"
pass 'strict Mach-O parser requires thin 64-bit arm64 execute header'

image="$scratch/screenshot.png"
printf 'image fixture\n' > "$image"
interrupted_evidence="$scratch/interrupted-evidence"
mkdir -p "$interrupted_evidence/logs" "$interrupted_evidence/screenshots"
printf 'secret-home-/Users/example token
' > "$interrupted_evidence/logs/partial.log"
printf 'raw screenshot bytes
' > "$interrupted_evidence/screenshots/partial.png"
printf 'raw prompt text
' > "$interrupted_evidence/prompt-text.txt"
kga_finalize_interrupted_evidence "$interrupted_evidence" '2026-12-03T00:00:00Z'
[[ "$(/usr/bin/plutil -extract status raw -o - "$interrupted_evidence/report.json")" == 'interrupted_or_failed' ]] || fail 'interrupted evidence report status is wrong'
[[ ! -e "$interrupted_evidence/screenshots" && ! -e "$interrupted_evidence/logs" && ! -e "$interrupted_evidence/prompt-text.txt" ]] || fail 'interrupted evidence retained partial sensitive output'
/usr/bin/grep -RFq 'secret-home' "$interrupted_evidence" && fail 'interrupted evidence leaked partial log content' || true
(
  cd "$interrupted_evidence"
  /usr/bin/shasum -a 256 -c SHA256SUMS >/dev/null
) || fail 'interrupted evidence checksums failed'
pass 'interrupted capture cleanup preserves only a safe report and removes partial logs/screenshots/free text'
signal_evidence="$scratch/signal-evidence"
KSHIFT_GATEKEEPER_SIGNAL_TEST=1 "$ROOT/scripts/run-macos-gatekeeper-acceptance.sh"   --preflight-only --policy "$ROOT/release/policy.json"   --host-attestation /dev/null --evidence-dir "$signal_evidence"   > "$scratch/signal.stdout" 2> "$scratch/signal.stderr" &
signal_pid=$!
signal_ready=0
for _ in {1..100}; do
  if [[ -e "$signal_evidence/.signal-test-ready" ]]; then signal_ready=1; break; fi
  /bin/sleep 0.1
done
if (( signal_ready == 0 )); then
  /bin/kill -TERM "$signal_pid" >/dev/null 2>&1 || true
  wait "$signal_pid" 2>/dev/null || true
  fail 'signal-test runner did not reach ready state'
fi
/bin/kill -TERM "$signal_pid"
set +e
wait "$signal_pid"
signal_rc=$?
set -e
[[ "$signal_rc" == '143' ]] || fail "SIGTERM regression returned $signal_rc instead of 143"
[[ "$(/usr/bin/plutil -extract status raw -o - "$signal_evidence/report.json")" == 'interrupted_or_failed' ]] || fail 'SIGTERM did not preserve safe interrupted report'
[[ ! -e "$signal_evidence/logs" && ! -e "$signal_evidence/screenshots" && ! -e "$signal_evidence/prompt-text.txt" ]] || fail 'SIGTERM left partial private output in evidence'
/usr/bin/grep -RFq 'partial secret' "$signal_evidence" && fail 'SIGTERM safe evidence leaked partial secret' || true
pass 'SIGTERM handler scrubs private staging and preserves only safe interrupted diagnostics'

if kga_screenshot_confirmation_ok 1 "$image" &&
   ! kga_screenshot_confirmation_ok 0 "$image" &&
   ! kga_screenshot_confirmation_ok 1 "$scratch/missing.png"; then
  pass 'screenshots require both a nonempty file and explicit operator confirmation'
else
  fail 'screenshot confirmation validation returned an unexpected result'
fi
if kga_clean_exit_ok 1 apple-event &&
   ! kga_clean_exit_ok 1 sigterm &&
   ! kga_clean_exit_ok 0 apple-event; then
  pass 'only clean AppleEvent exit is accepted; forced termination fails'
printf '%s\n' '<app>: main executable failed strict validation' > "$scratch/codesign-tamper.log"
kga_tamper_codesign_rejection_ok "$scratch/codesign-tamper.log" || fail 'expected codesign integrity failure reason was rejected'
printf '%s\n' 'codesign: command not found' > "$scratch/codesign-tool-failure.log"
expect_failure 'codesign tool failure as tamper proof' kga_tamper_codesign_rejection_ok "$scratch/codesign-tool-failure.log"
pass 'tamper proof requires expected hash/signature failure reason'
else
  fail 'clean-exit validation returned an unexpected result'
fi

artifact="$scratch/fixture-macos-arm64.zip"
printf 'fixture stable asset\n' > "$artifact"
artifact_sha="$(kga_sha256 "$artifact")"
artifact_size="$(kga_size_bytes "$artifact")"
manifest="$scratch/release-manifest.json"
cat > "$manifest" <<JSON
{
  "schema_version": 1,
  "product": "Kshift",
  "version": "0.2.0",
  "channel": "stable",
  "tag": "v0.2.0",
  "source_commit": "0123456789abcdef0123456789abcdef01234567",
  "minimum_os": {"macos": "26.0"},
  "assets": [
    {
      "name": "fixture-macos-arm64.zip",
      "platform": "macos",
      "architecture": "arm64",
      "role": "application",
      "signing_status": "ad-hoc",
      "size_bytes": $artifact_size,
      "sha256": "$artifact_sha"
    }
  ],
  "signing": {
    "status": "ad-hoc",
    "identity": null,
    "notarization": "not-requested"
  },
  "release_status": "promoted"
}
JSON
manifest_sha="$(kga_sha256 "$manifest")"
sums="$scratch/SHA256SUMS"
printf '%s  %s\n%s  %s\n' "$artifact_sha" "${artifact:t}" "$manifest_sha" "${manifest:t}" > "$sums"
kga_validate_release "$artifact" "$manifest" "$sums" "$ROOT/release/policy.json" 'v0.2.0' || fail "valid fixture failed: $KGA_ERROR"
pass 'valid fixture passes manifest, policy, size, and SHA-256 validation'
policy_sha="$(kga_sha256 "$ROOT/release/policy.json")"
trust_anchor="$scratch/trust-anchor.json"
cat > "$trust_anchor" <<JSON
{"schema_version":1,"issue":184,"purpose":"gatekeeper-acceptance-input","approval_status":"approved","approved_by":"@wyz541","approved_at":"2026-12-03T00:00:00Z","tag":"v0.2.0","manifest_sha256":"$manifest_sha","policy_sha256":"$policy_sha","assets":[{"name":"${artifact:t}","sha256":"$artifact_sha","size_bytes":$artifact_size}]}
JSON
kga_validate_release_trust_anchor "$trust_anchor" "$manifest_sha" "${artifact:t}" "$artifact_sha" "$artifact_size" 'v0.2.0' "$policy_sha" || fail "valid trust anchor failed: $KGA_TRUST_ERROR"
sed "s/$artifact_sha/deadbeef/" "$trust_anchor" > "$scratch/trust-anchor-wrong.json"
expect_failure 'release trust anchor with wrong asset digest' kga_validate_release_trust_anchor "$scratch/trust-anchor-wrong.json" "$manifest_sha" "${artifact:t}" "$artifact_sha" "$artifact_size" 'v0.2.0' "$policy_sha"
pass 'release trust anchor pins tag, manifest, policy, artifact digest, and size'
mkdir -p "$scratch/baseline-copy" "$scratch/baseline-copy-corrupt"
baseline_copy="$scratch/baseline-copy/${artifact:t}"
cp "$artifact" "$baseline_copy"
kga_validate_tamper_artifact_baseline "$baseline_copy" "$manifest" "$sums" "$ROOT/release/policy.json" "$trust_anchor" 'v0.2.0' || fail "valid copied artifact baseline failed: $KGA_TAMPER_BASELINE_ERROR"
corrupt_baseline_copy="$scratch/baseline-copy-corrupt/${artifact:t}"
cp "$baseline_copy" "$corrupt_baseline_copy"
printf 'pre-mutation-corruption\n' >> "$corrupt_baseline_copy"
tamper_outcome='not_started'
if ! kga_validate_tamper_artifact_baseline "$corrupt_baseline_copy" "$manifest" "$sums" "$ROOT/release/policy.json" "$trust_anchor" 'v0.2.0'; then
  tamper_outcome='tamper_baseline_failed'
fi
[[ "$tamper_outcome" == 'tamper_baseline_failed' ]] || fail 'pre-mutated copied artifact was credited as tamper rejection'
baseline_line="$(/usr/bin/grep -n 'kga_validate_tamper_artifact_baseline' "$ROOT/scripts/run-macos-gatekeeper-acceptance.sh" | /usr/bin/head -1 | /usr/bin/cut -d: -f1)"
mutation_line="$(/usr/bin/grep -n "printf 'tampered-by-issue-184-runner" "$ROOT/scripts/run-macos-gatekeeper-acceptance.sh" | /usr/bin/head -1 | /usr/bin/cut -d: -f1)"
[[ -n "$baseline_line" && -n "$mutation_line" && "$baseline_line" -lt "$mutation_line" ]] || fail 'artifact mutation is not gated after copied baseline verification'
pass 'copied tamper baselines must pass before mutation; pre-corrupted copies are gate errors'
original_fake_app="$scratch/original-fake.app"
copied_fake_app="$scratch/copied-fake.app"
mkdir -p "$original_fake_app/Contents/MacOS"
printf 'fixture binary\n' > "$original_fake_app/Contents/MacOS/fixture"
/usr/bin/ditto "$original_fake_app" "$copied_fake_app"
kga_tamper_app_tree_baseline_ok "$original_fake_app" "$copied_fake_app" || fail "valid copied app baseline failed: $KGA_TAMPER_APP_BASELINE_ERROR"
printf 'pre-mutation-corruption\n' >> "$copied_fake_app/Contents/MacOS/fixture"
app_tamper_outcome='not_started'
if ! kga_tamper_app_tree_baseline_ok "$original_fake_app" "$copied_fake_app"; then
  app_tamper_outcome='tamper_baseline_failed'
fi
[[ "$app_tamper_outcome" == 'tamper_baseline_failed' ]] || fail 'pre-mutated copied app was credited as tamper rejection'
app_baseline_line="$(/usr/bin/grep -n 'run_capture "$EVIDENCE_DIR/logs/codesign-tamper-baseline.log"' "$ROOT/scripts/run-macos-gatekeeper-acceptance.sh" | /usr/bin/head -1 | /usr/bin/cut -d: -f1)"
app_mutation_line="$(/usr/bin/grep -n "printf 'tampered-by-issue-184-runner" "$ROOT/scripts/run-macos-gatekeeper-acceptance.sh" | /usr/bin/tail -1 | /usr/bin/cut -d: -f1)"
[[ -n "$app_baseline_line" && -n "$app_mutation_line" && "$app_baseline_line" -lt "$app_mutation_line" ]] || fail 'app mutation is not gated after copied codesign baseline'
pass 'copied app tree/codesign baseline must pass before mutation; pre-corrupted app is a gate error'
mkdir -p "$scratch/tampered"
cp "$artifact" "$scratch/tampered/${artifact:t}"
printf 'tamper\n' >> "$scratch/tampered/${artifact:t}"
expect_failure 'tampered temporary artifact' kga_validate_release "$scratch/tampered/${artifact:t}" "$manifest" "$sums" "$ROOT/release/policy.json" 'v0.2.0'
expect_failure 'missing SHA256SUMS' kga_validate_release "$artifact" "$manifest" "$scratch/missing-SHA256SUMS" "$ROOT/release/policy.json" 'v0.2.0'
expect_failure 'wrong expected release tag' kga_validate_release "$artifact" "$manifest" "$sums" "$ROOT/release/policy.json" 'v9.9.9'

host_uuid="$(/usr/sbin/ioreg -rd1 -c IOPlatformExpertDevice | /usr/bin/sed -n 's/.*"IOPlatformUUID" = "\([^"]*\)".*/\1/p' | /usr/bin/head -1)"
host_serial="$(/usr/sbin/ioreg -rd1 -c IOPlatformExpertDevice | /usr/bin/sed -n 's/.*"IOPlatformSerialNumber" = "\([^"]*\)".*/\1/p' | /usr/bin/head -1)"
host_model="$(/usr/sbin/sysctl -n hw.model)"
preflight_attestation="$scratch/preflight-attestation.json"
cat > "$preflight_attestation" <<JSON
{
  "schema_version": 1,
  "issue": 184,
  "environment_kind": "physical_external",
  "development_host": false,
  "ci": false,
  "virtual_machine": false,
  "screen_clean": true,
  "no_sensitive_content": true,
  "artifact_download_method": "browser",
  "artifact_open_method": "finder",
  "manual_quarantine_modification": false,
  "host_uuid": "$host_uuid",
  "hardware_serial": "$host_serial",
  "machine_model": "$host_model",
  "attested_by": "@test-fixture",
  "approved_by": "@wyz541",
  "attested_at": "2026-12-03T00:00:00Z",
  "receipt_nonce": "11111111-2222-4333-8444-555555555555",
  "notes": "test fixture; expectations still independently fail on developer tooling/identities/residue"
}
JSON
evidence="$scratch/preflight-evidence"
set +e
"$ROOT/scripts/run-macos-gatekeeper-acceptance.sh" \
  --preflight-only --policy "$ROOT/release/policy.json" \
  --host-attestation "$preflight_attestation" --evidence-dir "$evidence" \
  > "$scratch/preflight.stdout" 2> "$scratch/preflight.stderr"
preflight_rc=$?
set -e
[[ -f "$evidence/report.json" ]] || fail 'preflight-only did not write report.json'
[[ -f "$evidence/SHA256SUMS" ]] || fail 'preflight-only did not write SHA256SUMS'
report_status="$(/usr/bin/plutil -extract status raw -o - "$evidence/report.json")"
case "$report_status" in
  blocked_by_preflight) [[ "$preflight_rc" == '3' ]] || fail "blocked preflight returned $preflight_rc instead of 3" ;;
  preflight_passed_native_not_run) [[ "$preflight_rc" == '0' ]] || fail "passing preflight returned $preflight_rc instead of 0" ;;
  *) fail "unexpected preflight report status: $report_status" ;;
esac
(
  cd "$evidence"
  /usr/bin/shasum -a 256 -c SHA256SUMS >/dev/null
) || fail 'preflight evidence checksums did not verify'
local_hostname="$(/usr/sbin/scutil --get LocalHostName 2>/dev/null || true)"
for secret in "$host_uuid" "$host_serial" "$HOME" "$local_hostname"; do
  [[ -n "$secret" ]] || continue
  if /usr/bin/grep -RFq -- "$secret" "$evidence"; then
    fail "preflight evidence leaked sensitive host/account value"
  fi
done
[[ "$(/usr/bin/plutil -extract console_user raw -o - "$evidence/report.json")" == '<redacted>' ]] || fail 'report did not redact console user'
if /usr/bin/plutil -convert json -o - "$evidence/report.json" | /usr/bin/grep -Eq '"status":"passed"[^}]*"name":"host_attestation_local"'; then
  [[ -f "$evidence/external-receipt.request.json" ]] || fail 'preflight did not emit structured receipt request'
  /usr/bin/plutil -extract attestation_sha256 raw -o - "$evidence/external-receipt.request.json" >/dev/null || fail 'receipt request lacks attestation hash'
  /usr/bin/plutil -extract host_fingerprint_sha256 raw -o - "$evidence/external-receipt.request.json" >/dev/null || fail 'receipt request lacks host fingerprint'
fi
pass 'preflight evidence excludes raw host UUID, serial, home path, hostname, and username'
pass "preflight-only writes auditable fail-closed evidence with status=$report_status"

printf '%s Gatekeeper readiness tests passed\n' "$passed"
