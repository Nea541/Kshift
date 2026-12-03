#!/bin/zsh
set -euo pipefail
emulate -LR zsh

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
  if "$@"; then
    fail "$description unexpectedly passed"
  fi
  pass "$description fails closed"
}

if kga_version_ge '27.0.1' '26.0' && ! kga_version_ge '25.9.9' '26.0'; then
  pass 'macOS version comparison enforces the manifest minimum'
else
  fail 'macOS version comparison returned an unexpected result'
fi
for malformed in '14.hello' '14..2' '14.0.0.0.1' '14' '14.0.'; do
  expect_failure "malformed version $malformed" kga_version_ge "$malformed" '14.0'
done

if kga_natural_quarantine_ok '0081;1700000000;Safari;ABC-123' &&
   ! kga_natural_quarantine_ok '0081;1700000000;KshiftGatekeeperAcceptance;ABC-123'; then
  pass 'natural quarantine requires browser-shaped provenance and rejects runner markers'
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

if kga_process_command_matches_app "$expected_exec" 'Kshift.app' "$expected_exec --fixture" &&
   kga_process_command_matches_app "$expected_exec" 'Kshift.app' '/private/var/folders/AppTranslocation/Kshift.app/Contents/MacOS/Kshift-macOS' &&
   ! kga_process_command_matches_app "$expected_exec" 'Kshift.app' '/tmp/Other.app/Contents/MacOS/Kshift-macOS'; then
  pass 'process correlation accepts exact/AppTranslocation app paths and rejects another app'
else
  fail 'process correlation returned an unexpected result'
fi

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
   kga_spctl_result_matches signed 0; then
  pass 'spctl expectations are explicit by signing status'
else
  fail 'spctl expectation mapping returned an unexpected result'
fi

header_only="$scratch/syspolicy-header.log"
cat > "$header_only" <<'LOG'
Timestamp               Filtering the log data using "subsystem == "com.apple.syspolicy""
LOG
[[ "$(kga_syspolicy_event_count "$header_only")" == '0' ]] || fail 'header-only syspolicy log produced an event'
correlated="$scratch/syspolicy-event.log"
cat > "$correlated" <<'LOG'
2026-12-03 10:00:00.000000+0800 localhost syspolicyd[123]: bundleID=com.wyz541.kshift.mac rejected
LOG
[[ "$(kga_syspolicy_event_count "$correlated")" == '1' ]] || fail 'nonempty syspolicy event was not counted'
kga_syspolicy_is_correlated "$correlated" 'com.wyz541.kshift.mac' 'fixture.zip' 'Kshift-macOS' || fail 'syspolicy bundle correlation failed'
expect_failure 'syspolicy log-show failure with zero events' kga_syspolicy_evidence_ok 1 0
expect_failure 'syspolicy success with zero events' kga_syspolicy_evidence_ok 0 0
kga_syspolicy_evidence_ok 0 1 || fail 'nonempty successful syspolicy evidence was rejected'
pass 'syspolicy parsing rejects header-only/failed logs and requires nonempty correlated events'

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
pass 'preflight evidence excludes raw host UUID, serial, home path, hostname, and username'
pass "preflight-only writes auditable fail-closed evidence with status=$report_status"

printf '%s Gatekeeper readiness tests passed\n' "$passed"
