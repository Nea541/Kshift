#!/bin/zsh
set -euo pipefail
emulate -LR zsh

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
source "$ROOT/scripts/macos-gatekeeper-acceptance-lib.sh"

usage() {
  cat <<'USAGE'
Usage:
  sudo is not required.
  scripts/run-macos-gatekeeper-acceptance.sh \
    --artifact <stable-macos.dmg|stable-macos.zip> \
    --manifest <release-manifest.json> \
    --sha256sums <SHA256SUMS> \
    --evidence-dir <absent-directory> \
    [--policy release/policy.json] [--expected-tag v0.2.0] \
    [--apply-quarantine] [--operator-timeout SECONDS]

Preflight-only (real native run remains NOT RUN):
  scripts/run-macos-gatekeeper-acceptance.sh \
    --preflight-only --policy release/policy.json \
    --evidence-dir <absent-directory>

The runner never changes Gatekeeper settings, never bypasses a system prompt, and
never modifies release assets. If the input artifact lacks com.apple.quarantine,
--apply-quarantine attaches the marker to a temporary copy after recording the
original hash. A completed run is evidence for review, not automatic Gatekeeper
acceptance.
USAGE
}

artifact_input=''
manifest_input=''
sums_input=''
evidence_input=''
policy_input="$ROOT/release/policy.json"
expected_tag=''
preflight_only=0
apply_quarantine=0
operator_timeout=900

while (( $# > 0 )); do
  case "$1" in
    --artifact) artifact_input="${2:-}"; shift 2 ;;
    --manifest) manifest_input="${2:-}"; shift 2 ;;
    --sha256sums) sums_input="${2:-}"; shift 2 ;;
    --evidence-dir) evidence_input="${2:-}"; shift 2 ;;
    --policy) policy_input="${2:-}"; shift 2 ;;
    --expected-tag) expected_tag="${2:-}"; shift 2 ;;
    --operator-timeout) operator_timeout="${2:-}"; shift 2 ;;
    --apply-quarantine) apply_quarantine=1; shift ;;
    --preflight-only) preflight_only=1; shift ;;
    -h|--help) usage; exit 0 ;;
    *) printf 'unknown argument: %s\n\n' "$1" >&2; usage >&2; exit 2 ;;
  esac
done

if [[ -z "$evidence_input" ]]; then
  printf 'missing --evidence-dir\n\n' >&2
  usage >&2
  exit 2
fi
if [[ "$operator_timeout" != <-> ]]; then
  printf -- '--operator-timeout must be an integer number of seconds\n' >&2
  exit 2
fi
if (( ! preflight_only )); then
  [[ -n "$artifact_input" && -n "$manifest_input" && -n "$sums_input" ]] || {
    printf 'artifact, manifest, and SHA256SUMS are required unless --preflight-only is used\n' >&2
    exit 2
  }
fi

if [[ -e "$evidence_input" || -L "$evidence_input" ]]; then
  printf 'evidence directory must not already exist: %s\n' "$evidence_input" >&2
  exit 2
fi
evidence_parent="${evidence_input:h}"
/bin/mkdir -p "$evidence_parent"
evidence_parent="$(cd "$evidence_parent" && pwd -P)"
EVIDENCE_DIR="$evidence_parent/${evidence_input:t}"
/bin/mkdir -m 700 "$EVIDENCE_DIR"
/bin/mkdir -p "$EVIDENCE_DIR/logs" "$EVIDENCE_DIR/screenshots"

STAGE="$(/usr/bin/mktemp -d "${TMPDIR:-/tmp}/kshift-gatekeeper-acceptance.XXXXXX")"
COMMANDS_LOG="$EVIDENCE_DIR/commands.log"
CHECKS_TSV="$STAGE/checks.tsv"
: > "$COMMANDS_LOG"
: > "$CHECKS_TSV"

STARTED_AT="$(/bin/date -u '+%Y-%m-%dT%H:%M:%SZ')"
STATUS='running'
REASON='runner in progress'
ACCEPTANCE_RESULT='not_decided'
HOST_OS='unknown'
HOST_ARCH='unknown'
HOST_MODEL='unknown'
CONSOLE_USER='unknown'
ARTIFACT_PATH=''
ARTIFACT_NAME=''
ARTIFACT_SHA256=''
MANIFEST_PATH=''
MANIFEST_SHA256=''
POLICY_PATH=''
RELEASE_TAG=''
RELEASE_VERSION=''
SIGNING_STATUS=''
QUARANTINE_STATE='not_checked'
QUARANTINE_VALUE=''
QUARANTINE_SOURCE='not_checked'
RUNNER_APPLIED_QUARANTINE=0
BUNDLE_IDENTIFIER=''
BUNDLE_SHORT_VERSION=''
SPCTL_ASSESS_EXIT_CODE=''
PROMPT_OBSERVED=0
OPERATOR_PROMPT_CLASSIFICATION='not_collected'
FIRST_OPEN_LAUNCHED=0
INSTALLED_BY_RUNNER=0
INSTALLED_LAUNCHED=0
APP_EXITED=0
UNINSTALLED=0
TAMPER_HASH_REJECTED=0
TAMPER_SIGNATURE_REJECTED=0
SYSPOLICY_LOG_CAPTURED=0
MOUNT_POINT=''
DMG_MOUNTED=0
LAUNCHED_PID=''
INSTALL_PATH='/Applications/Kshift.app'
EXPECTED_BUNDLE_ID='com.wyz541.kshift.mac'

cleanup() {
  local rc=$?
  if (( DMG_MOUNTED )) && [[ -n "$MOUNT_POINT" ]]; then
    /usr/bin/hdiutil detach "$MOUNT_POINT" -quiet >/dev/null 2>&1 || true
  fi
  if (( INSTALLED_BY_RUNNER )) && [[ -e "$INSTALL_PATH" ]]; then
    if [[ "$INSTALL_PATH" == '/Applications/Kshift.app' ]]; then
      /bin/rm -rf -- "$INSTALL_PATH" >/dev/null 2>&1 || true
    fi
  fi
  if [[ -n "${LAUNCHED_PID:-}" ]] && /bin/kill -0 "$LAUNCHED_PID" 2>/dev/null; then
    /bin/kill -TERM "$LAUNCHED_PID" >/dev/null 2>&1 || true
  fi
  if [[ -n "${STAGE:-}" && -d "$STAGE" ]]; then
    /bin/rm -rf -- "$STAGE" >/dev/null 2>&1 || true
  fi
  return $rc
}
trap cleanup EXIT

log_command() {
  printf '%s\n' "$*" >> "$COMMANDS_LOG"
}

run_capture() {
  local output="$1"
  shift
  log_command "COMMAND $*"
  local rc=0
  set +e
  "$@" > "$output" 2>&1
  rc=$?
  set -e
  log_command "EXIT $rc OUTPUT ${output#$EVIDENCE_DIR/}"
  return $rc
}

record_check() {
  local name="$1"
  local check_status="$2"
  local detail="$3"
  local evidence="${4:-}"
  detail="${detail//$'\t'/ /}"
  detail="${detail//$'\n'/ /}"
  evidence="${evidence//$'\t'/ /}"
  evidence="${evidence//$'\n'/ /}"
  printf '%s\t%s\t%s\t%s\n' "$name" "$check_status" "$detail" "$evidence" >> "$CHECKS_TSV"
}

operator_read() {
  local prompt="$1"
  local answer=''
  if [[ ! -r /dev/tty || ! -w /dev/tty ]]; then
    return 1
  fi
  printf '%s' "$prompt" > /dev/tty
  IFS= read -r answer < /dev/tty || return 1
  printf '%s\n' "$answer"
}

operator_read_block() {
  local prompt="$1"
  local line=''
  if [[ ! -r /dev/tty || ! -w /dev/tty ]]; then
    return 1
  fi
  printf '%s' "$prompt" > /dev/tty
  while IFS= read -r line < /dev/tty; do
    [[ -n "$line" ]] || break
    printf '%s\n' "$line"
  done
}

capture_screen() {
  local output="$1"
  local rc=0
  run_capture "$EVIDENCE_DIR/logs/screencapture-${output:t}.log" \
    /usr/sbin/screencapture -x "$output" || rc=$?
  if (( rc == 0 )) && [[ -s "$output" ]] && (( $(kga_size_bytes "$output") > 1024 )); then
    return 0
  fi
  return 1
}

find_app_pid() {
  local info=''
  info="$(/usr/bin/lsappinfo info -only bundleID -only pid "$EXPECTED_BUNDLE_ID" 2>/dev/null || true)"
  [[ -n "$info" ]] || return 1
  local pid
  pid="$(printf '%s\n' "$info" | /usr/bin/awk '/pid =/ { print $3; exit }')"
  [[ "$pid" == <-> ]] || return 1
  printf '%s\n' "$pid"
}

wait_for_app_pid() {
  local timeout="$1"
  local elapsed=0 pid=''
  while (( elapsed <= timeout )); do
    if pid="$(find_app_pid)"; then
      printf '%s\n' "$pid"
      return 0
    fi
    /bin/sleep 1
    (( elapsed += 1 ))
  done
  return 1
}

wait_for_app_exit() {
  local timeout="$1"
  local elapsed=0
  while (( elapsed <= timeout )); do
    if ! find_app_pid >/dev/null; then
      return 0
    fi
    /bin/sleep 1
    (( elapsed += 1 ))
  done
  return 1
}

quit_app() {
  local timeout="$1"
  /usr/bin/osascript -e "tell application id \"$EXPECTED_BUNDLE_ID\" to quit" \
    > "$EVIDENCE_DIR/logs/quit-apple-event.log" 2>&1 || true
  if wait_for_app_exit "$timeout"; then
    return 0
  fi
  local pid=''
  if pid="$(find_app_pid)"; then
    /bin/kill -TERM "$pid" >/dev/null 2>&1 || true
  fi
  wait_for_app_exit 15
}

capture_window_info() {
  local label="$1"
  local output="$EVIDENCE_DIR/logs/window-${label}.log"
  /usr/bin/osascript -l JavaScript > "$output" 2>&1 <<'JXA' || return 1
const se = Application('System Events');
const matches = se.applicationProcesses.whose({ bundleIdentifier: 'com.wyz541.kshift.mac' })();
const rows = [];
for (const app of matches) {
  const windows = app.windows();
  rows.push({
    name: app.name(),
    frontmost: app.frontmost(),
    windowCount: windows.length,
    windows: windows.map((w) => ({ name: w.name(), position: w.position(), size: w.size() }))
  });
}
JSON.stringify(rows, null, 2);
JXA
  log_command "WINDOW_INFO ${output#$EVIDENCE_DIR/}"
  /usr/bin/grep -Eq '"windowCount": [1-9][0-9]*' "$output"
}

write_report() {
  local plist="$STAGE/report.plist"
  /usr/bin/plutil -create xml1 "$plist"
  /usr/bin/plutil -insert schema_version -integer 1 "$plist"
  /usr/bin/plutil -insert issue -integer 184 "$plist"
  /usr/bin/plutil -insert status -string "$STATUS" "$plist"
  /usr/bin/plutil -insert acceptance_result -string "$ACCEPTANCE_RESULT" "$plist"
  /usr/bin/plutil -insert reason -string "$REASON" "$plist"
  /usr/bin/plutil -insert started_at -string "$STARTED_AT" "$plist"
  /usr/bin/plutil -insert completed_at -string "$(/bin/date -u '+%Y-%m-%dT%H:%M:%SZ')" "$plist"
  /usr/bin/plutil -insert host_os -string "$HOST_OS" "$plist"
  /usr/bin/plutil -insert host_arch -string "$HOST_ARCH" "$plist"
  /usr/bin/plutil -insert host_model -string "$HOST_MODEL" "$plist"
  /usr/bin/plutil -insert console_user -string "$CONSOLE_USER" "$plist"
  /usr/bin/plutil -insert artifact_name -string "$ARTIFACT_NAME" "$plist"
  /usr/bin/plutil -insert artifact_sha256 -string "$ARTIFACT_SHA256" "$plist"
  /usr/bin/plutil -insert manifest_sha256 -string "$MANIFEST_SHA256" "$plist"
  /usr/bin/plutil -insert release_tag -string "$RELEASE_TAG" "$plist"
  /usr/bin/plutil -insert release_version -string "$RELEASE_VERSION" "$plist"
  /usr/bin/plutil -insert signing_status -string "$SIGNING_STATUS" "$plist"
  /usr/bin/plutil -insert quarantine_state -string "$QUARANTINE_STATE" "$plist"
  /usr/bin/plutil -insert quarantine_value -string "$QUARANTINE_VALUE" "$plist"
  /usr/bin/plutil -insert quarantine_source -string "$QUARANTINE_SOURCE" "$plist"
  /usr/bin/plutil -insert runner_applied_quarantine -bool "$([[ "$RUNNER_APPLIED_QUARANTINE" == 1 ]] && echo true || echo false)" "$plist"
  /usr/bin/plutil -insert bundle_identifier -string "$BUNDLE_IDENTIFIER" "$plist"
  /usr/bin/plutil -insert bundle_short_version -string "$BUNDLE_SHORT_VERSION" "$plist"
  /usr/bin/plutil -insert spctl_assess_exit_code -string "$SPCTL_ASSESS_EXIT_CODE" "$plist"
  /usr/bin/plutil -insert prompt_observed -bool "$([[ "$PROMPT_OBSERVED" == 1 ]] && echo true || echo false)" "$plist"
  /usr/bin/plutil -insert operator_prompt_classification -string "$OPERATOR_PROMPT_CLASSIFICATION" "$plist"
  /usr/bin/plutil -insert first_open_launched -bool "$([[ "$FIRST_OPEN_LAUNCHED" == 1 ]] && echo true || echo false)" "$plist"
  /usr/bin/plutil -insert installed_by_runner -bool "$([[ "$INSTALLED_BY_RUNNER" == 1 ]] && echo true || echo false)" "$plist"
  /usr/bin/plutil -insert installed_launched -bool "$([[ "$INSTALLED_LAUNCHED" == 1 ]] && echo true || echo false)" "$plist"
  /usr/bin/plutil -insert app_exited -bool "$([[ "$APP_EXITED" == 1 ]] && echo true || echo false)" "$plist"
  /usr/bin/plutil -insert uninstalled -bool "$([[ "$UNINSTALLED" == 1 ]] && echo true || echo false)" "$plist"
  /usr/bin/plutil -insert tamper_hash_rejected -bool "$([[ "$TAMPER_HASH_REJECTED" == 1 ]] && echo true || echo false)" "$plist"
  /usr/bin/plutil -insert tamper_signature_rejected -bool "$([[ "$TAMPER_SIGNATURE_REJECTED" == 1 ]] && echo true || echo false)" "$plist"
  /usr/bin/plutil -insert syspolicy_log_captured -bool "$([[ "$SYSPOLICY_LOG_CAPTURED" == 1 ]] && echo true || echo false)" "$plist"
  /usr/bin/plutil -insert evidence_directory -string "." "$plist"
  /usr/bin/plutil -insert checks -json '[]' "$plist"

  local name check_status detail evidence index=0
  while IFS=$'\t' read -r name check_status detail evidence; do
    [[ -n "$name" ]] || continue
    /usr/bin/plutil -insert "checks.$index" -json '{"name":"","status":"","detail":"","evidence":""}' "$plist"
    /usr/bin/plutil -replace "checks.$index.name" -string "$name" "$plist"
    /usr/bin/plutil -replace "checks.$index.status" -string "$check_status" "$plist"
    /usr/bin/plutil -replace "checks.$index.detail" -string "$detail" "$plist"
    /usr/bin/plutil -replace "checks.$index.evidence" -string "$evidence" "$plist"
    (( index += 1 ))
  done < "$CHECKS_TSV"
  /usr/bin/plutil -convert json -o "$EVIDENCE_DIR/report.json" "$plist"
}

render_readme() {
  local readme="$EVIDENCE_DIR/README.md"
  {
    printf '# macOS Gatekeeper acceptance run\n\n'
    printf -- '- Issue: #184\n'
    printf -- '- Status: `%s`\n' "$STATUS"
    printf -- '- Acceptance result: `%s` (human review required)\n' "$ACCEPTANCE_RESULT"
    printf -- '- Reason: %s\n' "$REASON"
    printf -- '- Started: `%s`\n' "$STARTED_AT"
    printf -- '- Host: `%s` / `%s` / `%s`\n' "$HOST_MODEL" "$HOST_OS" "$HOST_ARCH"
    printf -- '- Release: `%s` (`%s`)\n' "$RELEASE_TAG" "$RELEASE_VERSION"
    printf -- '- Artifact: `%s`\n' "$ARTIFACT_NAME"
    printf -- '- Artifact SHA-256: `%s`\n' "$ARTIFACT_SHA256"
    printf -- '- Manifest SHA-256: `%s`\n' "$MANIFEST_SHA256"
    printf -- '- Signing status: `%s`\n' "$SIGNING_STATUS"
    printf -- '- Quarantine: `%s` (`source=%s`, `runner-applied=%s`)\n\n' "$QUARANTINE_STATE" "$QUARANTINE_SOURCE" "$RUNNER_APPLIED_QUARANTINE"
    printf 'This report records observed behavior. It does not declare #184 PASS; the Issue owner must review the screenshots, prompt text, codesign/spctl output, system log, and uninstall result. This runner does not configure a database.\n\n'
    printf '## Checks\n\n| Check | Status | Detail | Evidence |\n| --- | --- | --- | --- |\n'
    local name check_status detail evidence
    while IFS=$'\t' read -r name check_status detail evidence; do
      [[ -n "$name" ]] || continue
      detail="${detail//|/\\|}"
      evidence="${evidence//|/\\|}"
      printf '| `%s` | `%s` | %s | %s |\n' "$name" "$check_status" "$detail" "$evidence"
    done < "$CHECKS_TSV"
    printf '\n## Native result fields\n\n'
    printf -- '- Gatekeeper/system prompt observed: `%s`\n' "$PROMPT_OBSERVED"
    printf -- '- Operator prompt classification: `%s`\n' "$OPERATOR_PROMPT_CLASSIFICATION"
    printf -- '- First open launched: `%s`\n' "$FIRST_OPEN_LAUNCHED"
    printf -- '- Installed app launched: `%s`\n' "$INSTALLED_LAUNCHED"
    printf -- '- App exited: `%s`\n' "$APP_EXITED"
    printf -- '- App uninstalled: `%s`\n' "$UNINSTALLED"
    printf -- '- Tampered artifact hash rejected: `%s`\n' "$TAMPER_HASH_REJECTED"
    printf -- '- Tampered app signature rejected: `%s`\n' "$TAMPER_SIGNATURE_REJECTED"
    printf -- '- syspolicy log captured: `%s`\n\n' "$SYSPOLICY_LOG_CAPTURED"
    printf '## Not performed by this runner\n\n'
    printf -- '- Gatekeeper setting changes or bypass commands.\n'
    printf -- '- Modification of GitHub Release assets or tags.\n'
    printf -- '- Automatic approval of #184.\n'
    printf -- '- Stable or Windows acceptance decisions.\n'
  } > "$readme"
}

generate_checksums() {
  local output="$EVIDENCE_DIR/SHA256SUMS"
  (
    cd "$EVIDENCE_DIR"
    /usr/bin/find . -type f ! -name SHA256SUMS -print | LC_ALL=C /usr/bin/sort |
      while IFS= read -r file; do
        /usr/bin/shasum -a 256 "$file"
      done > "$output"
  )
}

capture_syspolicy_log() {
  local output="$EVIDENCE_DIR/logs/syspolicy.log"
  /bin/sleep 2
  if run_capture "$output" /usr/bin/log show --last 30m --info --debug --style syslog \
    --predicate 'subsystem == "com.apple.syspolicy"'; then
    SYSPOLICY_LOG_CAPTURED=1
  else
    SYSPOLICY_LOG_CAPTURED=0
  fi
}

finish() {
  STATUS="$1"
  REASON="$2"
  local exit_code="$3"
  if (( SYSPOLICY_LOG_CAPTURED == 0 )) && [[ "$STATUS" != 'blocked_by_preflight' ]]; then
    if capture_syspolicy_log; then
      record_check syspolicy_log passed 'captured 30-minute com.apple.syspolicy log window' logs/syspolicy.log
    else
      record_check syspolicy_log failed 'log show failed; required Gatekeeper log evidence is incomplete' logs/syspolicy.log
      if [[ "$STATUS" == 'completed_pending_review' ]]; then
        STATUS='native_evidence_incomplete'
        REASON='Native interactions completed, but the required syspolicy log could not be captured.'
        exit_code=1
      fi
    fi
  fi
  write_report
  render_readme
  generate_checksums
  printf 'evidence: %s\n' "$EVIDENCE_DIR"
  printf 'status: %s\n' "$STATUS"
  printf 'acceptance_result: %s\n' "$ACCEPTANCE_RESULT"
  exit "$exit_code"
}

preflight_failed=0
record_preflight_result() {
  local name="$1" ok="$2" detail="$3" evidence="${4:-}"
  if (( ok )); then
    record_check "$name" passed "$detail" "$evidence"
  else
    record_check "$name" failed "$detail" "$evidence"
    preflight_failed=1
  fi
}

# Collect host identity before any product action.
run_capture "$EVIDENCE_DIR/logs/sw_vers.log" /usr/bin/sw_vers || true
run_capture "$EVIDENCE_DIR/logs/uname.log" /usr/bin/uname -a || true
HOST_OS="$(/usr/bin/sw_vers -productVersion 2>/dev/null || printf 'unknown')"
HOST_ARCH="$(/usr/bin/uname -m 2>/dev/null || printf 'unknown')"
HOST_MODEL="$(/usr/sbin/sysctl -n hw.model 2>/dev/null || printf 'unknown')"
CONSOLE_USER="$(/usr/bin/stat -f '%Su' /dev/console 2>/dev/null || printf 'unknown')"
record_check host_identity passed "model=$HOST_MODEL os=$HOST_OS arch=$HOST_ARCH console_user=$CONSOLE_USER" logs/sw_vers.log

if [[ "$(/usr/bin/uname -s)" == 'Darwin' ]]; then
  record_preflight_result darwin 1 'running on Darwin' logs/uname.log
else
  record_preflight_result darwin 0 "uname=$(/usr/bin/uname -s); runner requires macOS" logs/uname.log
fi

if [[ "$(/usr/bin/id -u)" != '0' ]]; then
  record_preflight_result non_root 1 'runner is not executing as root' ''
else
  record_preflight_result non_root 0 'runner must not execute as root; use the logged-in GUI user' ''
fi

if [[ "$HOST_ARCH" == 'arm64' ]]; then
  record_preflight_result arm64 1 'host architecture is arm64' logs/uname.log
else
  record_preflight_result arm64 0 "host architecture is $HOST_ARCH; current Stable asset is arm64" logs/uname.log
fi

if [[ "$CONSOLE_USER" == "$(/usr/bin/id -un)" ]] && run_capture "$EVIDENCE_DIR/logs/launchctl-gui.log" /bin/launchctl print "gui/$(/usr/bin/id -u)"; then
  record_preflight_result gui_session 1 "console user matches runner user: $CONSOLE_USER" logs/launchctl-gui.log
else
  record_preflight_result gui_session 0 "runner user $(/usr/bin/id -un), console user $CONSOLE_USER; run from the active GUI Terminal session" logs/launchctl-gui.log
fi

if run_capture "$EVIDENCE_DIR/logs/spctl-status.log" /usr/sbin/spctl --status &&
   /usr/bin/grep -Fq 'assessments enabled' "$EVIDENCE_DIR/logs/spctl-status.log"; then
  record_preflight_result gatekeeper_enabled 1 'spctl reports assessments enabled' logs/spctl-status.log
else
  record_preflight_result gatekeeper_enabled 0 'spctl did not report assessments enabled; do not alter the setting in this runner' logs/spctl-status.log
fi

xcode_path=''
xcode_select_worked=0
if xcode_path="$(/usr/bin/xcode-select -p 2>/dev/null)"; then
  xcode_select_worked=1
fi
{
  printf 'xcode-select exit=%s\n' "$xcode_select_worked"
  printf 'xcode-select path=%s\n' "$xcode_path"
  printf 'Xcode.app=%s\n' "$([[ -e /Applications/Xcode.app ]] && echo present || echo absent)"
  printf 'CommandLineTools=%s\n' "$([[ -e /Library/Developer/CommandLineTools ]] && echo present || echo absent)"
} > "$EVIDENCE_DIR/logs/developer-tools.log"
if (( xcode_select_worked == 0 )) && [[ ! -e /Applications/Xcode.app && ! -e /Library/Developer/CommandLineTools ]]; then
  record_preflight_result no_developer_tools 1 'no Xcode or Command Line Tools installation detected' logs/developer-tools.log
else
  record_preflight_result no_developer_tools 0 "developer tooling detected (xcode-select path=${xcode_path:-none})" logs/developer-tools.log
fi

identity_count=0
if run_capture "$EVIDENCE_DIR/logs/codesigning-identities.log" /usr/bin/security find-identity -v -p codesigning; then
  identity_count="$(/usr/bin/grep -Ec '[0-9A-Fa-f]{40}' "$EVIDENCE_DIR/logs/codesigning-identities.log" || true)"
fi
if [[ "$identity_count" == '0' ]]; then
  record_preflight_result no_codesigning_identity 1 '0 valid code-signing identities' logs/codesigning-identities.log
else
  record_preflight_result no_codesigning_identity 0 "$identity_count valid code-signing identities detected" logs/codesigning-identities.log
fi

residual_paths=()
[[ -e /Applications/Kshift.app ]] && residual_paths+=('/Applications/Kshift.app')
[[ -e "$HOME/Applications/Kshift.app" ]] && residual_paths+=("$HOME/Applications/Kshift.app")
running_kiosk="$(/usr/bin/lsappinfo info -only bundleID -only pid "$EXPECTED_BUNDLE_ID" 2>/dev/null || true)"
{
  printf 'paths=%s\n' "${(j:,:)residual_paths}"
  printf 'lsappinfo=%s\n' "$running_kiosk"
} > "$EVIDENCE_DIR/logs/kiosk-residue.log"
if (( ${#residual_paths[@]} == 0 )) && [[ -z "$running_kiosk" ]]; then
  record_preflight_result no_kiosk_residue 1 'no Kshift application or running bundle process detected' logs/kiosk-residue.log
else
  record_preflight_result no_kiosk_residue 0 "Kshift residue found: ${(j:,:)residual_paths} ${running_kiosk}" logs/kiosk-residue.log
fi

if capture_screen "$STAGE/preflight-screen.png"; then
  record_preflight_result screen_capture 1 'screencapture produced a non-empty image' logs/screencapture-preflight-screen.png.log
else
  record_preflight_result screen_capture 0 'screencapture failed; grant Screen Recording access to the terminal and rerun' logs/screencapture-preflight-screen.png.log
fi

if (( preflight_failed )); then
  finish 'blocked_by_preflight' 'One or more clean-external-Mac preflight checks failed; no product action was attempted.' 3
fi

if (( preflight_only )); then
  finish 'preflight_passed_native_not_run' 'Preflight passed. This mode intentionally stopped before downloading, launching, installing, tampering, or uninstalling the product.' 0
fi

for input_kind input_path in artifact "$artifact_input" manifest "$manifest_input" sums "$sums_input" policy "$policy_input"; do
  if [[ ! -f "$input_path" ]]; then
    record_check "${input_kind}_input" failed "not a readable regular file: $input_path" ''
    finish 'input_validation_failed' "Required ${input_kind} input is missing." 1
  fi
done
ARTIFACT_PATH="$(cd "$(dirname "$artifact_input")" && pwd -P)/$(basename "$artifact_input")"
MANIFEST_PATH="$(cd "$(dirname "$manifest_input")" && pwd -P)/$(basename "$manifest_input")"
POLICY_PATH="$(cd "$(dirname "$policy_input")" && pwd -P)/$(basename "$policy_input")"
SUMS_PATH="$(cd "$(dirname "$sums_input")" && pwd -P)/$(basename "$sums_input")"
ARTIFACT_NAME="$(basename "$ARTIFACT_PATH")"
MANIFEST_NAME="$(basename "$MANIFEST_PATH")"
cp "$MANIFEST_PATH" "$EVIDENCE_DIR/$MANIFEST_NAME"
cp "$SUMS_PATH" "$EVIDENCE_DIR/SHA256SUMS.release"
cp "$POLICY_PATH" "$EVIDENCE_DIR/policy.json"

if kga_validate_release "$ARTIFACT_PATH" "$MANIFEST_PATH" "$SUMS_PATH" "$POLICY_PATH" "$expected_tag"; then
  ARTIFACT_SHA256="$KGA_ACTUAL_SHA256"
  MANIFEST_SHA256="$KGA_MANIFEST_SHA256"
  RELEASE_TAG="$KGA_TAG"
  RELEASE_VERSION="$KGA_VERSION"
  SIGNING_STATUS="$KGA_SIGNING_STATUS"
  record_check release_validation passed "tag=$RELEASE_TAG version=$RELEASE_VERSION signing=$SIGNING_STATUS" 'logs/release-validation.log'
  {
    printf 'manifest=%s\n' "$MANIFEST_PATH"
    printf 'artifact=%s\n' "$ARTIFACT_PATH"
    printf 'source_commit=%s\n' "$KGA_SOURCE_COMMIT"
    printf 'asset_sha256=%s\n' "$KGA_ASSET_SHA256"
    printf 'asset_size_bytes=%s\n' "$KGA_ASSET_SIZE_BYTES"
  } > "$EVIDENCE_DIR/logs/release-validation.log"
else
  record_check release_validation failed "$KGA_ERROR" 'logs/release-validation.log'
  printf '%s\n' "$KGA_ERROR" > "$EVIDENCE_DIR/logs/release-validation.log"
  finish 'release_validation_failed' "$KGA_ERROR" 1
fi

minimum_macos="$(/usr/bin/plutil -extract minimum_os.macos raw -o - "$MANIFEST_PATH" 2>/dev/null || true)"
if [[ -n "$minimum_macos" ]] && kga_version_ge "$HOST_OS" "$minimum_macos"; then
  record_check minimum_macos passed "host=$HOST_OS minimum=$minimum_macos" logs/release-validation.log
else
  record_check minimum_macos failed "host=$HOST_OS minimum=${minimum_macos:-<missing>}" logs/release-validation.log
  finish 'release_validation_failed' 'Host macOS version does not satisfy the Stable manifest minimum.' 1
fi

quarantine_raw="$(/usr/bin/xattr -p com.apple.quarantine "$ARTIFACT_PATH" 2>/dev/null || true)"
if [[ -z "$quarantine_raw" && "$apply_quarantine" == 1 ]]; then
  OPEN_ARTIFACT="$STAGE/$ARTIFACT_NAME"
  /bin/cp "$ARTIFACT_PATH" "$OPEN_ARTIFACT"
  quarantine_value="0081;$(/bin/date +%s);KshiftGatekeeperAcceptance;$(/usr/bin/uuidgen)"
  /usr/bin/xattr -w com.apple.quarantine "$quarantine_value" "$OPEN_ARTIFACT"
  quarantine_raw="$(/usr/bin/xattr -p com.apple.quarantine "$OPEN_ARTIFACT" 2>/dev/null || true)"
  RUNNER_APPLIED_QUARANTINE=1
  QUARANTINE_SOURCE='artifact_runner_applied'
elif [[ -n "$quarantine_raw" ]]; then
  OPEN_ARTIFACT="$ARTIFACT_PATH"
  QUARANTINE_SOURCE='artifact_preserved'
else
  record_check quarantine failed 'artifact has no com.apple.quarantine xattr; download it in a browser or rerun with --apply-quarantine' 'logs/quarantine.log'
  printf 'missing com.apple.quarantine\n' > "$EVIDENCE_DIR/logs/quarantine.log"
  finish 'release_validation_failed' 'Artifact is not quarantined; Gatekeeper would not assess normal downloaded-file behavior.' 1
fi
QUARANTINE_VALUE="$quarantine_raw"
if [[ -n "$quarantine_raw" ]]; then
  QUARANTINE_STATE='present'
  record_check quarantine passed "runner_applied=$RUNNER_APPLIED_QUARANTINE value=$quarantine_raw" 'logs/quarantine.log'
else
  QUARANTINE_STATE='missing'
  record_check quarantine failed 'quarantine could not be established' 'logs/quarantine.log'
  finish 'release_validation_failed' 'Quarantine state could not be established.' 1
fi
{
  printf 'state=%s\n' "$QUARANTINE_STATE"
  printf 'runner_applied=%s\n' "$RUNNER_APPLIED_QUARANTINE"
  printf 'source=%s\n' "$QUARANTINE_SOURCE"
  printf 'value=%s\n' "$QUARANTINE_VALUE"
  printf 'artifact_sha256_before=%s\n' "$(kga_sha256 "$OPEN_ARTIFACT")"
} > "$EVIDENCE_DIR/logs/quarantine.log"

STAGED_APP=''
case "${OPEN_ARTIFACT:e:l}" in
  zip)
    /bin/mkdir -p "$STAGE/extracted"
    if run_capture "$EVIDENCE_DIR/logs/unzip.log" /usr/bin/ditto -x -k --extattr "$OPEN_ARTIFACT" "$STAGE/extracted"; then
      STAGED_APP="$(kga_find_single_app "$STAGE/extracted" || true)"
      if [[ -n "$STAGED_APP" ]]; then
        record_check zip_extraction passed 'ZIP extracted to an isolated staging directory' logs/unzip.log
      else
        record_check zip_extraction failed 'ZIP did not contain exactly one top-level app bundle' logs/unzip.log
        finish 'artifact_inspection_failed' 'ZIP did not contain exactly one app bundle.' 1
      fi
    else
      record_check zip_extraction failed 'ditto failed to extract ZIP' logs/unzip.log
      finish 'artifact_inspection_failed' 'ZIP extraction failed.' 1
    fi
    ;;
  dmg)
    if run_capture "$EVIDENCE_DIR/logs/hdiutil-verify.log" /usr/bin/hdiutil verify "$OPEN_ARTIFACT"; then
      record_check dmg_verify passed 'hdiutil verify passed' logs/hdiutil-verify.log
    else
      record_check dmg_verify failed 'hdiutil verify failed' logs/hdiutil-verify.log
      finish 'artifact_inspection_failed' 'DMG verification failed.' 1
    fi
    MOUNT_POINT="$STAGE/mount"
    /bin/mkdir -p "$MOUNT_POINT"
    if run_capture "$EVIDENCE_DIR/logs/hdiutil-attach.log" /usr/bin/hdiutil attach -readonly -nobrowse -noautoopen -mountpoint "$MOUNT_POINT" "$OPEN_ARTIFACT"; then
      DMG_MOUNTED=1
      STAGED_APP="$(kga_find_single_app "$MOUNT_POINT" || true)"
      if [[ -n "$STAGED_APP" ]]; then
        record_check dmg_attach passed 'DMG mounted read-only with exactly one app bundle' logs/hdiutil-attach.log
      else
        record_check dmg_attach failed 'DMG did not contain exactly one top-level app bundle' logs/hdiutil-attach.log
        finish 'artifact_inspection_failed' 'DMG did not contain exactly one app bundle.' 1
      fi
    else
      record_check dmg_attach failed 'hdiutil attach failed' logs/hdiutil-attach.log
      finish 'artifact_inspection_failed' 'DMG mount failed.' 1
    fi
    ;;
  *)
    record_check artifact_type failed "unsupported artifact extension: ${ARTIFACT_NAME:e}" ''
    finish 'artifact_inspection_failed' 'Only Stable macOS DMG and ZIP assets are supported.' 1
    ;;
esac

if [[ "${OPEN_ARTIFACT:e:l}" == 'dmg' ]]; then
  DMG_APP_QUARANTINE="$(/usr/bin/xattr -p com.apple.quarantine "$STAGED_APP" 2>/dev/null || true)"
  if [[ -z "$DMG_APP_QUARANTINE" ]]; then
    DMG_APP_COPY="$(kga_stage_app_with_quarantine "$STAGED_APP" "$STAGE/dmg-app" "$QUARANTINE_VALUE" || true)"
    if [[ -z "$DMG_APP_COPY" ]]; then
      record_check dmg_app_staging failed 'failed to stage the DMG app with quarantine' logs/hdiutil-attach.log
      finish 'artifact_inspection_failed' 'DMG app staging or quarantine failed.' 1
    fi
    STAGED_APP="$DMG_APP_COPY"
    RUNNER_APPLIED_QUARANTINE=1
    QUARANTINE_SOURCE='dmg_artifact_marker_copied_to_staged_app'
    record_check dmg_app_quarantine passed 'copied the quarantined DMG app to staging and applied the same marker' logs/hdiutil-attach.log
  else
    QUARANTINE_SOURCE='dmg_app_preserved'
    record_check dmg_app_quarantine passed 'mounted DMG app already carried quarantine' logs/app-xattrs.log
  fi
fi

INFO_PLIST="$STAGED_APP/Contents/Info.plist"
if [[ ! -f "$INFO_PLIST" ]]; then
  record_check app_bundle failed 'staged app has no Contents/Info.plist' ''
  finish 'artifact_inspection_failed' 'Staged app bundle has no Info.plist.' 1
fi
BUNDLE_IDENTIFIER="$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$INFO_PLIST" 2>/dev/null || true)"
BUNDLE_SHORT_VERSION="$(/usr/bin/plutil -extract CFBundleShortVersionString raw -o - "$INFO_PLIST" 2>/dev/null || true)"
BUNDLE_EXECUTABLE="$(/usr/bin/plutil -extract CFBundleExecutable raw -o - "$INFO_PLIST" 2>/dev/null || true)"
if [[ "$BUNDLE_IDENTIFIER" == "$EXPECTED_BUNDLE_ID" &&
      "$BUNDLE_SHORT_VERSION" == "$RELEASE_VERSION" &&
      -n "$BUNDLE_EXECUTABLE" ]]; then
  record_check bundle_identity passed "bundle_id=$BUNDLE_IDENTIFIER version=$BUNDLE_SHORT_VERSION executable=$BUNDLE_EXECUTABLE" ''
else
  record_check bundle_identity failed "unexpected bundle_id=$BUNDLE_IDENTIFIER version=$BUNDLE_SHORT_VERSION manifest_version=$RELEASE_VERSION executable=$BUNDLE_EXECUTABLE" ''
  finish 'artifact_inspection_failed' 'Staged app bundle identity or version is not the expected Kshift Stable macOS app.' 1
fi

/usr/bin/xattr -l "$OPEN_ARTIFACT" > "$EVIDENCE_DIR/logs/artifact-xattrs.log" 2>&1 || true
/usr/bin/xattr -l "$STAGED_APP" > "$EVIDENCE_DIR/logs/app-xattrs.log" 2>&1 || true
APP_QUARANTINE="$(/usr/bin/xattr -p com.apple.quarantine "$STAGED_APP" 2>/dev/null || true)"
if [[ "${OPEN_ARTIFACT:e:l}" == 'zip' && -z "$APP_QUARANTINE" ]]; then
  record_check app_quarantine failed 'ZIP extraction did not preserve quarantine on the app bundle' logs/app-xattrs.log
  finish 'artifact_inspection_failed' 'ZIP quarantine was not preserved on the extracted app.' 1
elif [[ "${OPEN_ARTIFACT:e:l}" == 'zip' && -n "$APP_QUARANTINE" ]]; then
  QUARANTINE_SOURCE='zip_extraction_preserved'
  record_check app_quarantine passed "source=$QUARANTINE_SOURCE value=$APP_QUARANTINE" logs/app-xattrs.log
elif [[ "${OPEN_ARTIFACT:e:l}" == 'dmg' && -n "$APP_QUARANTINE" ]]; then
  record_check app_quarantine passed "source=$QUARANTINE_SOURCE value=$APP_QUARANTINE" logs/app-xattrs.log
else
  record_check app_quarantine failed 'staged app has no quarantine marker' logs/app-xattrs.log
  finish 'artifact_inspection_failed' 'Staged app quarantine could not be verified.' 1
fi

APP_EXECUTABLE="$STAGED_APP/Contents/MacOS/$BUNDLE_EXECUTABLE"
if run_capture "$EVIDENCE_DIR/logs/file-app.log" /usr/bin/file "$APP_EXECUTABLE" &&
   run_capture "$EVIDENCE_DIR/logs/lipo-app.log" /usr/bin/lipo -archs "$APP_EXECUTABLE" &&
   /usr/bin/grep -Fq 'arm64' "$EVIDENCE_DIR/logs/lipo-app.log"; then
  record_check executable_architecture passed "$BUNDLE_EXECUTABLE contains arm64" logs/lipo-app.log
else
  record_check executable_architecture failed "$BUNDLE_EXECUTABLE is not a readable arm64 executable" logs/file-app.log
  finish 'artifact_inspection_failed' 'Staged app executable is not arm64.' 1
fi

if run_capture "$EVIDENCE_DIR/logs/codesign-verify.log" /usr/bin/codesign --verify --deep --strict --verbose=4 "$STAGED_APP"; then
  record_check codesign_verify passed 'codesign deep/strict verification passed' logs/codesign-verify.log
else
  record_check codesign_verify failed 'codesign deep/strict verification failed' logs/codesign-verify.log
  finish 'signature_validation_failed' 'Staged app signature verification failed.' 1
fi
if run_capture "$EVIDENCE_DIR/logs/codesign-display.log" /usr/bin/codesign -dv --verbose=4 "$STAGED_APP" &&
   /usr/bin/grep -Fq "Identifier=$BUNDLE_IDENTIFIER" "$EVIDENCE_DIR/logs/codesign-display.log"; then
  if [[ "$SIGNING_STATUS" == 'ad-hoc' ]] &&
     ! /usr/bin/grep -Fq 'Signature=adhoc' "$EVIDENCE_DIR/logs/codesign-display.log"; then
    record_check codesign_identity failed 'manifest says ad-hoc but codesign display does not' logs/codesign-display.log
    finish 'signature_validation_failed' 'Code-signing identity does not match the manifest.' 1
  fi
  if [[ "$SIGNING_STATUS" == (signed|notarized) ]] &&
     /usr/bin/grep -Fq 'Signature=adhoc' "$EVIDENCE_DIR/logs/codesign-display.log"; then
    record_check codesign_identity failed 'manifest says signed/notarized but codesign display is ad-hoc' logs/codesign-display.log
    finish 'signature_validation_failed' 'Code-signing identity does not match the manifest.' 1
  fi
  record_check codesign_identity passed "identifier=$BUNDLE_IDENTIFIER signing_status=$SIGNING_STATUS" logs/codesign-display.log
else
  record_check codesign_identity failed 'codesign display failed or identifier differs' logs/codesign-display.log
  finish 'signature_validation_failed' 'Code-signing identity or bundle identifier could not be verified.' 1
fi
log_command "COMMAND /usr/sbin/spctl --assess --type execute --verbose=4 $STAGED_APP"
if /usr/sbin/spctl --assess --type execute --verbose=4 "$STAGED_APP" \
    > "$EVIDENCE_DIR/logs/spctl-assess-original.log" 2>&1; then
  SPCTL_ASSESS_EXIT_CODE=0
else
  SPCTL_ASSESS_EXIT_CODE=$?
fi
log_command "EXIT $SPCTL_ASSESS_EXIT_CODE OUTPUT logs/spctl-assess-original.log"
record_check spctl_assess observed "exit=$SPCTL_ASSESS_EXIT_CODE; outcome is evidence, not a runner pass/fail decision" logs/spctl-assess-original.log

TAMPER_DIR="$STAGE/tampered-artifact"
/bin/mkdir -p "$TAMPER_DIR"
TAMPER_ARTIFACT="$TAMPER_DIR/$ARTIFACT_NAME"
/bin/cp "$ARTIFACT_PATH" "$TAMPER_ARTIFACT"
printf 'tampered-by-issue-184-runner\n' >> "$TAMPER_ARTIFACT"
if kga_validate_release "$TAMPER_ARTIFACT" "$MANIFEST_PATH" "$SUMS_PATH" "$POLICY_PATH" "$expected_tag"; then
  TAMPER_HASH_REJECTED=0
  record_check tampered_artifact failed 'tampered artifact unexpectedly passed hash/manifest validation' ''
else
  TAMPER_HASH_REJECTED=1
  record_check tampered_artifact passed "$KGA_ERROR" ''
fi

TAMPER_APP="$STAGE/tampered-app/Kshift.app"
/bin/mkdir -p "$STAGE/tampered-app"
if /usr/bin/ditto "$STAGED_APP" "$TAMPER_APP"; then
  TAMPER_BINARY="$TAMPER_APP/Contents/MacOS/$BUNDLE_EXECUTABLE"
  printf 'tampered-by-issue-184-runner\n' >> "$TAMPER_BINARY"
  if /usr/bin/codesign --verify --deep --strict --verbose=4 "$TAMPER_APP" \
      > "$EVIDENCE_DIR/logs/codesign-tampered.log" 2>&1; then
    TAMPER_SIGNATURE_REJECTED=0
    record_check tampered_signature failed 'tampered app unexpectedly passed codesign verification' logs/codesign-tampered.log
  else
    TAMPER_SIGNATURE_REJECTED=1
    record_check tampered_signature passed 'codesign rejected the modified temporary app copy' logs/codesign-tampered.log
  fi
else
  record_check tampered_signature failed 'could not create a temporary app copy for tamper testing' logs/codesign-tampered.log
fi

if (( ! TAMPER_HASH_REJECTED || ! TAMPER_SIGNATURE_REJECTED )); then
  finish 'tamper_rejection_failed' 'At least one temporary-copy tamper check was not rejected.' 1
fi

FIRST_SCREENSHOT="$EVIDENCE_DIR/screenshots/first-open-prompt.png"
log_command "COMMAND /usr/bin/open -n $STAGED_APP"
set +e
/usr/bin/open -n "$STAGED_APP" > "$EVIDENCE_DIR/logs/first-open.log" 2>&1
OPEN_RC=$?
set -e
log_command "EXIT $OPEN_RC OUTPUT logs/first-open.log"
/bin/sleep 3
if ! capture_screen "$FIRST_SCREENSHOT"; then
  record_check first_open_screenshot failed 'screencapture failed while the first-open prompt should be visible' screenshots/first-open-prompt.png
  finish 'native_interaction_failed' 'The required first-open screenshot could not be captured.' 1
fi

if ! answer="$(operator_read 'Was a Gatekeeper/system-security prompt visible in first-open-prompt.png? [y/N]: ')"; then
  record_check operator_checkpoint failed 'no interactive TTY available for prompt observation' screenshots/first-open-prompt.png
  finish 'operator_input_unavailable' 'The first-open prompt requires an interactive operator and screenshot review.' 1
fi
if [[ "$answer" == [Yy]* ]]; then
  PROMPT_OBSERVED=1
  if ! prompt_text="$(operator_read_block 'Enter the exact visible prompt text; finish with a blank line: ')"; then
    record_check operator_checkpoint failed 'could not read the visible prompt text' screenshots/first-open-prompt.png
    finish 'operator_input_unavailable' 'The exact prompt text was not captured.' 1
  fi
  if [[ -z "$prompt_text" ]]; then
    record_check operator_checkpoint failed 'visible prompt text was empty' screenshots/first-open-prompt.png
    finish 'operator_input_unavailable' 'The visible prompt text was empty.' 1
  fi
  printf '%s\n' "$prompt_text" > "$EVIDENCE_DIR/prompt-text.txt"
  classification=''
  while [[ "$classification" != (blocked|allowed|unexpected) ]]; do
    if ! classification="$(operator_read 'Classify observed first-open behavior [blocked/allowed/unexpected]: ')"; then
      classification='unexpected'
      break
    fi
  done
  OPERATOR_PROMPT_CLASSIFICATION="${classification:-unexpected}"
  record_check system_prompt observed "classification=$OPERATOR_PROMPT_CLASSIFICATION" prompt-text.txt
else
  PROMPT_OBSERVED=0
  OPERATOR_PROMPT_CLASSIFICATION='no_prompt_observed'
  record_check system_prompt observed 'operator reported no visible Gatekeeper/system-security prompt' screenshots/first-open-prompt.png
fi

if wait_for_app_pid 20 > "$STAGE/pid"; then
  FIRST_OPEN_LAUNCHED=1
  LAUNCHED_PID="$(<"$STAGE/pid")"
else
  FIRST_OPEN_LAUNCHED=0
  if ! operator_read 'Kshift is not running. In Finder, explicitly open Kshift with the normal system flow if appropriate, then press Return after the system decision: '; then
    record_check first_open failed 'no interactive TTY available for the explicit-open checkpoint' screenshots/first-open-prompt.png
    finish 'operator_input_unavailable' 'The expected explicit-open checkpoint was unavailable.' 1
  fi
  capture_screen "$EVIDENCE_DIR/screenshots/first-open-after-explicit-action.png" || true
  if wait_for_app_pid "$operator_timeout" > "$STAGE/pid"; then
    FIRST_OPEN_LAUNCHED=1
    LAUNCHED_PID="$(<"$STAGE/pid")"
  fi
fi

if (( FIRST_OPEN_LAUNCHED )); then
  record_check first_open passed "pid=$LAUNCHED_PID" screenshots/first-open-prompt.png
  run_capture "$EVIDENCE_DIR/logs/process-first-open.log" /bin/ps -p "$LAUNCHED_PID" -o pid=,ppid=,user=,etime=,command= || true
  /usr/bin/lsappinfo info -only bundleID -only pid "$EXPECTED_BUNDLE_ID" > "$EVIDENCE_DIR/logs/lsappinfo-first-open.log" 2>&1 || true
  /bin/sleep 2
  if capture_window_info first-open; then
    record_check first_open_window passed 'System Events reported at least one Kshift window' logs/window-first-open.log
  else
    record_check first_open_window failed 'no accessible Kshift window; grant Automation/Accessibility if macOS requested it' logs/window-first-open.log
    finish 'native_evidence_incomplete' 'First-open window information was not captured.' 1
  fi
  capture_screen "$EVIDENCE_DIR/screenshots/first-open-running.png" || true
  if quit_app 30; then
    APP_EXITED=1
    LAUNCHED_PID=''
    record_check first_open_exit passed 'app exited before installation' ''
  else
    record_check first_open_exit failed 'app did not exit within 30 seconds' ''
    finish 'native_interaction_failed' 'First-open app did not exit cleanly.' 1
  fi
else
  record_check first_open failed 'app did not launch after the operator completed the normal system flow' screenshots/first-open-prompt.png
  finish 'native_interaction_failed' 'The app did not launch after the first-open system flow.' 1
fi

if [[ -e "$INSTALL_PATH" ]]; then
  record_check install failed "$INSTALL_PATH appeared before installation" ''
  finish 'native_interaction_failed' 'Install target already exists.' 1
fi
if run_capture "$EVIDENCE_DIR/logs/install-copy.log" /usr/bin/ditto "$STAGED_APP" "$INSTALL_PATH"; then
  INSTALLED_BY_RUNNER=1
  record_check install passed "copied staged app to $INSTALL_PATH" logs/install-copy.log
else
  record_check install failed "ditto failed to copy into $INSTALL_PATH" logs/install-copy.log
  finish 'native_interaction_failed' 'Installation copy failed.' 1
fi

log_command "COMMAND /usr/bin/open -n $INSTALL_PATH"
if /usr/bin/open -n "$INSTALL_PATH" > "$EVIDENCE_DIR/logs/installed-open.log" 2>&1; then
  if wait_for_app_pid 30 > "$STAGE/installed-pid"; then
    INSTALLED_LAUNCHED=1
    LAUNCHED_PID="$(<"$STAGE/installed-pid")"
    record_check installed_launch passed "pid=$LAUNCHED_PID" logs/installed-open.log
    run_capture "$EVIDENCE_DIR/logs/process-installed.log" /bin/ps -p "$LAUNCHED_PID" -o pid=,ppid=,user=,etime=,command= || true
    /usr/bin/lsappinfo info -only bundleID -only pid "$EXPECTED_BUNDLE_ID" > "$EVIDENCE_DIR/logs/lsappinfo-installed.log" 2>&1 || true
    /bin/sleep 2
    if capture_window_info installed; then
      record_check installed_window passed 'System Events reported at least one installed Kshift window' logs/window-installed.log
    else
      record_check installed_window failed 'no accessible installed Kshift window' logs/window-installed.log
      finish 'native_evidence_incomplete' 'Installed-app window information was not captured.' 1
    fi
    capture_screen "$EVIDENCE_DIR/screenshots/installed-running.png" || true
  else
    record_check installed_launch failed 'installed app did not launch' logs/installed-open.log
    finish 'native_interaction_failed' 'Installed app did not launch.' 1
  fi
else
  log_command "EXIT nonzero OUTPUT logs/installed-open.log"
  record_check installed_launch failed 'open returned nonzero for installed app' logs/installed-open.log
  finish 'native_interaction_failed' 'open failed for the installed app.' 1
fi

if quit_app 30; then
  APP_EXITED=1
  LAUNCHED_PID=''
  record_check installed_exit passed 'installed app exited before uninstall' ''
else
  record_check installed_exit failed 'installed app did not exit within 30 seconds' ''
  finish 'native_interaction_failed' 'Installed app did not exit cleanly.' 1
fi

if [[ "$INSTALL_PATH" == '/Applications/Kshift.app' ]]; then
  /bin/rm -rf -- "$INSTALL_PATH"
fi
if [[ ! -e "$INSTALL_PATH" ]]; then
  UNINSTALLED=1
  record_check uninstall passed 'removed /Applications/Kshift.app; user-data directories were not part of this uninstall check' ''
else
  record_check uninstall failed 'install path still exists' ''
  finish 'native_interaction_failed' 'Uninstall verification failed.' 1
fi

if [[ "$(kga_sha256 "$ARTIFACT_PATH")" != "$ARTIFACT_SHA256" ]]; then
  record_check release_asset_unchanged failed 'input artifact hash changed during the run' ''
  finish 'release_asset_modified' 'The original input artifact changed during the run.' 1
fi
record_check release_asset_unchanged passed "original artifact remains $ARTIFACT_SHA256" ''

finish 'completed_pending_review' 'All scripted native steps completed. Human review must inspect prompt screenshots/text, window/process logs, release identity, and the uninstall result before deciding #184. This runner did not configure a database.' 0
