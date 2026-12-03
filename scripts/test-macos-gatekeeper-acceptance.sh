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

if kga_version_ge '27.0.1' '26.0' && ! kga_version_ge '25.9.9' '26.0'; then
  pass 'macOS version comparison enforces the manifest minimum'
else
  fail 'macOS version comparison returned an unexpected result'
fi

fixture_app="$scratch/fixture.app"
mkdir -p "$fixture_app/Contents/MacOS"
printf 'fixture executable\n' > "$fixture_app/Contents/MacOS/fixture"
staged_fixture_app="$(kga_stage_app_with_quarantine "$fixture_app" "$scratch/staged" '0081;0;KshiftGatekeeperTest;fixture')"
[[ -n "$staged_fixture_app" && -n "$(/usr/bin/xattr -p com.apple.quarantine "$staged_fixture_app" 2>/dev/null || true)" ]] || fail 'app staging did not preserve the explicit quarantine marker'
pass 'app staging copy carries the explicit quarantine marker'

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

if kga_validate_release "$artifact" "$manifest" "$sums" "$ROOT/release/policy.json" 'v0.2.0'; then
  pass 'valid fixture passes manifest, policy, size, and SHA-256 validation'
else
  fail "valid fixture unexpectedly failed: $KGA_ERROR"
fi

mkdir -p "$scratch/tampered"
cp "$artifact" "$scratch/tampered/${artifact:t}"
printf 'tamper\n' >> "$scratch/tampered/${artifact:t}"
if kga_validate_release "$scratch/tampered/${artifact:t}" "$manifest" "$sums" "$ROOT/release/policy.json" 'v0.2.0'; then
  fail 'tampered copy unexpectedly passed validation'
else
  [[ "$KGA_ERROR" == *'SHA-256 mismatch'* ]] || fail "unexpected tamper error: $KGA_ERROR"
  pass 'tampered temporary copy fails SHA-256 validation'
fi

if kga_validate_release "$artifact" "$manifest" "$scratch/missing-SHA256SUMS" "$ROOT/release/policy.json" 'v0.2.0'; then
  fail 'missing SHA256SUMS unexpectedly passed validation'
else
  pass 'missing SHA256SUMS fails closed'
fi

if kga_validate_release "$artifact" "$manifest" "$sums" "$ROOT/release/policy.json" 'v9.9.9'; then
  fail 'wrong expected tag unexpectedly passed validation'
else
  [[ "$KGA_ERROR" == *'tag mismatch'* ]] || fail "unexpected tag error: $KGA_ERROR"
  pass 'wrong expected release tag fails closed'
fi

printf 'tampered app bytes\n' > "$scratch/tampered-app-copy"
tampered_app_sha="$(kga_sha256 "$scratch/tampered-app-copy")"
if [[ "$tampered_app_sha" == "$artifact_sha" ]]; then
  fail 'tampered app fixture hash unexpectedly matched'
else
  pass 'temporary app-copy tamper changes the measurable content hash'
fi

evidence="$scratch/preflight-evidence"
set +e
"$ROOT/scripts/run-macos-gatekeeper-acceptance.sh" \
  --preflight-only --policy "$ROOT/release/policy.json" --evidence-dir "$evidence" \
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
pass "preflight-only fails closed or stops before native actions with status=$report_status"

printf '%s Gatekeeper readiness tests passed\n' "$passed"
