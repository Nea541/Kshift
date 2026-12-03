#!/bin/zsh
emulate -LR zsh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd -P)"
source "$ROOT/scripts/macos-gatekeeper-acceptance-lib.sh"

usage() {
  cat <<'USAGE'
Usage:
  sudo is not required.
  scripts/run-macos-gatekeeper-acceptance.sh \
    --artifact <stable-macos.dmg|stable-macos.zip> \
    --app <naturally-extracted-or-mounted-Kshift.app> \
    --manifest <release-manifest.json> \
    --sha256sums <SHA256SUMS> \
    --host-attestation <external-host-attestation.json> \
    --receipt-comment-id <github-comment-id> \
    --evidence-dir <absent-directory> \
    [--policy release/policy.json] [--expected-tag v0.2.0] \
    [--operator-timeout SECONDS]

Preflight-only (real native run remains NOT RUN):
  scripts/run-macos-gatekeeper-acceptance.sh \
    --preflight-only --policy release/policy.json \
    --host-attestation <external-host-attestation.json> \
    --evidence-dir <absent-directory>

The runner never changes Gatekeeper settings, never bypasses a system prompt, and
never modifies release assets. The host attestation must be machine-bound to this
Mac, declare a physical external non-development host, deny CI/VM execution, and
attest that the screen has no unrelated sensitive content. The artifact must retain
browser-download quarantine; the app must come from the normal Finder DMG-mount or
ZIP-extraction flow. Runner-applied quarantine and runner-staged app launches are
not accepted as clean-host evidence. A completed run is for review, not automatic
Gatekeeper acceptance.
USAGE
}

artifact_input=''
app_input=''
manifest_input=''
sums_input=''
host_attestation_input=''
receipt_comment_id=''
evidence_input=''
policy_input="$ROOT/release/policy.json"
release_trust_anchor_input="$ROOT/release/gatekeeper-approved-release.json"
EXPECTED_RELEASE_TRUST_ANCHOR_SHA256="a26c70e1201fb8c94c122bbab334188c20edb7d64eb7b6a805e78212fc5b9d1b"
expected_tag=''
preflight_only=0
operator_timeout=900

while (( $# > 0 )); do
  case "$1" in
    --artifact) artifact_input="${2:-}"; shift 2 ;;
    --app) app_input="${2:-}"; shift 2 ;;
    --manifest) manifest_input="${2:-}"; shift 2 ;;
    --sha256sums) sums_input="${2:-}"; shift 2 ;;
    --host-attestation) host_attestation_input="${2:-}"; shift 2 ;;
    --receipt-comment-id) receipt_comment_id="${2:-}"; shift 2 ;;
    --evidence-dir) evidence_input="${2:-}"; shift 2 ;;
    --policy) policy_input="${2:-}"; shift 2 ;;
    --expected-tag) expected_tag="${2:-}"; shift 2 ;;
    --operator-timeout) operator_timeout="${2:-}"; shift 2 ;;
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
if [[ -z "$host_attestation_input" ]]; then
  printf 'missing --host-attestation; use docs/r4-r5/gatekeeper-host-attestation.example.json as the template\n' >&2
  exit 2
fi
if [[ "$operator_timeout" != <-> ]]; then
  printf -- '--operator-timeout must be an integer number of seconds\n' >&2
  exit 2
fi
if (( ! preflight_only )) && [[ "$receipt_comment_id" != <-> ]]; then
  printf -- '--receipt-comment-id must be a numeric GitHub issue comment id for a full run
' >&2
  exit 2
fi
if (( ! preflight_only )); then
  [[ -n "$artifact_input" && -n "$app_input" && -n "$manifest_input" && -n "$sums_input" ]] || {
    printf 'artifact, naturally extracted/mounted app, manifest, and SHA256SUMS are required unless --preflight-only is used\n' >&2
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
FINISHED=0
REASON='runner in progress'
ACCEPTANCE_RESULT='not_decided'
HOST_OS='unknown'
HOST_ARCH='unknown'
HOST_MODEL='unknown'
HOST_UUID=''
HOST_SERIAL=''
HOST_FINGERPRINT_SHA256=''
RUNNER_USER='$(/usr/bin/id -un)'
LOCAL_HOSTNAME=''
CI_ENV_PRESENT=0
VMM_PRESENT='unknown'
CONSOLE_USER_MATCHES=0
HOST_ATTESTATION_PATH=''
HOST_ATTESTATION_FINGERPRINT=''
HOST_ATTESTATION_SHA256=''
RECEIPT_CREATED_AT=''
RECEIPT_BODY_SHA256=''
EXTERNAL_HOST_ATTESTATION='not_checked'
SCREEN_CLEAN_ATTESTED=0
ARTIFACT_PATH=''
ARTIFACT_NAME=''
ARTIFACT_SHA256=''
MANIFEST_PATH=''
MANIFEST_SHA256=''
POLICY_PATH=''
TRUST_ANCHOR_PATH=''
POLICY_SHA256=''
TRUST_ANCHOR_SHA256=''
RELEASE_TAG=''
RELEASE_VERSION=''
SIGNING_STATUS=''
QUARANTINE_STATE='not_checked'
QUARANTINE_VALUE_HASH=''
APP_QUARANTINE_VALUE_HASH=''
ARTIFACT_QUARANTINE_TIMESTAMP=''
APP_QUARANTINE_TIMESTAMP=''
QUARANTINE_SOURCE='not_checked'
RUNNER_APPLIED_QUARANTINE=0
BUNDLE_IDENTIFIER=''
BUNDLE_SHORT_VERSION=''
SPCTL_ASSESS_EXIT_CODE=''
SPCTL_EXPECTED_RESULT='not_checked'
SPCTL_ACTUAL_RESULT='not_checked'
PROMPT_OBSERVED=0
OPERATOR_PROMPT_CLASSIFICATION='not_collected'
FIRST_OPEN_LAUNCHED=0
FIRST_OPEN_PID=''
FIRST_OPEN_PROCESS_PATH=''
SCREENSHOT_FIRST_PROMPT_CONFIRMED=0
SCREENSHOT_EXPLICIT_ACTION_CONFIRMED=0
SCREENSHOT_FIRST_RUNNING_CONFIRMED=0
SCREENSHOT_INSTALLED_CONFIRMED=0
INSTALLED_BY_RUNNER=0
INSTALLED_LAUNCHED=0
INSTALLED_PID=''
INSTALLED_PROCESS_PATH=''
APP_EXITED=0
EXIT_METHOD='not_started'
UNINSTALLED=0
TAMPER_HASH_REJECTED=0
TAMPER_SIGNATURE_REJECTED=0
TAMPER_ARTIFACT_BASELINE_SHA256=''
TAMPER_ARTIFACT_MUTATED_SHA256=''
TAMPER_APP_BASELINE_TREE_SHA256=''
TAMPER_APP_MUTATED_TREE_SHA256=''
SYSPOLICY_LOG_CAPTURED=0
SYSPOLICY_EVENT_COUNT=0
SYSPOLICY_CORRELATION='not_checked'
RUN_START_LOCAL=''
RUN_START_EPOCH=0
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
  if (( FINISHED == 0 )) && [[ -n "${EVIDENCE_DIR:-}" && -d "$EVIDENCE_DIR" ]]; then
    kga_finalize_interrupted_evidence "$EVIDENCE_DIR" "${STARTED_AT:-unknown}" >/dev/null 2>&1 || true
  fi
  if [[ -n "${STAGE:-}" && -d "$STAGE" ]]; then
    /bin/rm -rf -- "$STAGE" >/dev/null 2>&1 || true
  fi
  return $rc
}
on_signal() {
  local signal_name="$1"
  local exit_code="$2"
  trap - EXIT INT TERM
  printf 'interrupted by %s\n' "$signal_name" >&2
  cleanup
  exit "$exit_code"
}
trap 'on_signal INT 130' INT
trap 'on_signal TERM 143' TERM
trap cleanup EXIT

if [[ "${KSHIFT_GATEKEEPER_SIGNAL_TEST:-0}" == '1' ]]; then
  /bin/mkdir -p "$EVIDENCE_DIR/logs" "$EVIDENCE_DIR/screenshots" "$STAGE/screenshots"
  printf 'partial secret log\n' > "$EVIDENCE_DIR/logs/partial-signal.log"
  printf 'partial screenshot\n' > "$EVIDENCE_DIR/screenshots/partial-signal.png"
  printf 'partial prompt text\n' > "$EVIDENCE_DIR/prompt-text.txt"
  : > "$EVIDENCE_DIR/.signal-test-ready"
  while :; do /bin/sleep 1; done
fi

log_command() {
  local line="$*"
  line="${line//$HOME/<home>}"
  line="${line//$EVIDENCE_DIR/<evidence>}"
  line="${line//$STAGE/<staging>}"
  printf '%s\n' "$line" >> "$COMMANDS_LOG"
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
  local info='' rc=0
  set +e
  info="$(/usr/bin/lsappinfo info -only bundleID -only pid "$EXPECTED_BUNDLE_ID" 2>/dev/null)"
  rc=$?
  set -e
  (( rc == 0 )) || return 2
  [[ -n "$info" ]] || return 1
  local -a pids
  pids=("${(@f)$(printf '%s\n' "$info" | /usr/bin/awk '/pid =/ { print $3 }')}")
  pids=(${pids:#})
  (( ${#pids[@]} == 1 )) || return 2
  [[ "${pids[1]}" == <-> ]] || return 2
  printf '%s\n' "${pids[1]}"
}

wait_for_app_pid() {
  local timeout="$1"
  local elapsed=0 pid='' rc=0
  while (( elapsed <= timeout )); do
    if pid="$(find_app_pid)"; then
      printf '%s\n' "$pid"
      return 0
    else
      rc=$?
    fi
    (( rc == 1 )) || return 2
    /bin/sleep 1
    (( elapsed += 1 ))
  done
  return 1
}

wait_for_app_exit() {
  local timeout="$1"
  local elapsed=0 rc=0
  while (( elapsed <= timeout )); do
    if find_app_pid >/dev/null; then
      rc=0
    else
      rc=$?
      (( rc == 1 )) && return 0
      (( rc == 2 )) && return 2
    fi
    /bin/sleep 1
    (( elapsed += 1 ))
  done
  return 1
}

quit_app() {
  local timeout="$1"
  local event_rc=0
  set +e
  /usr/bin/osascript -e "tell application id \"$EXPECTED_BUNDLE_ID\" to quit" \
    > "$STAGE/quit-apple-event.log" 2>&1
  event_rc=$?
  set -e
  log_command "COMMAND osascript quit bundle=$EXPECTED_BUNDLE_ID EXIT $event_rc"
  if (( event_rc != 0 )); then
    EXIT_METHOD='apple-event-failed'
    return 2
  fi
  local exit_rc=0
  if wait_for_app_exit "$timeout"; then
    EXIT_METHOD='apple-event'
    return 0
  else
    exit_rc=$?
  fi
  EXIT_METHOD='not-clean'
  (( exit_rc == 2 )) && return 2
  return 1
}

verify_process_path() {
  local pid="$1"
  local expected_path="$2"
  local expected_app_name="$3"
  local expected_executable="$4"
  local allow_translocation="$5"
  local label="$6"
  local output="$EVIDENCE_DIR/logs/process-${label}.log"
  local process_rc=0 command_line=''
  if run_capture "$output" /bin/ps -p "$pid" -o pid=,ppid=,etime=,command=; then
    process_rc=0
  else
    process_rc=$?
  fi
  (( process_rc == 0 )) || return 2
  command_line="$(/usr/bin/awk '{$1=$2=$3=""; sub(/^[[:space:]]+/, ""); print}' "$output")"
  if kga_process_command_matches_exact "$expected_path" "$command_line"; then
    printf '%s\n' "$command_line"
    return 0
  fi
  if [[ "$allow_translocation" == '1' ]] &&
     kga_process_command_matches_translocated "$expected_app_name" "$expected_executable" "$command_line"; then
    printf '%s\n' "$command_line"
    return 0
  fi
  return 1
}

confirm_screenshot() {
  local image="$1"
  local label="$2"
  local answer=''
  [[ -s "$image" ]] || return 1
  if ! answer="$(operator_read "Does ${label} show Kshift or the expected system prompt with no unrelated sensitive content? [y/N]: ")"; then
    return 1
  fi
  [[ "$answer" == [Yy]* ]]
}

capture_window_info() {
  local label="$1"
  local expected_pid="$2"
  local output="$EVIDENCE_DIR/logs/window-${label}.log"
  [[ "$expected_pid" == <-> ]] || return 1
  /usr/bin/osascript -l JavaScript > "$output" 2>&1 <<JXA || return 1
const expectedPid = $expected_pid;
const expectedBundle = '$EXPECTED_BUNDLE_ID';
const se = Application('System Events');
const matches = se.applicationProcesses.whose({ unixId: expectedPid })();
const rows = [];
for (const app of matches) {
  const windows = app.windows();
  rows.push({
    pid: app.unixId(),
    bundleIdentifier: app.bundleIdentifier(),
    frontmost: app.frontmost(),
    windowCount: windows.length,
    windows: windows.map((w) => ({ position: w.position(), size: w.size() }))
  });
}
JSON.stringify(rows, null, 2);
JXA
  log_command "WINDOW_INFO ${output#$EVIDENCE_DIR/}"
  kga_window_info_matches "$output" "$expected_pid" "$EXPECTED_BUNDLE_ID"
}

exclude_unconfirmed_screenshots() {
  local image
  if (( SCREENSHOT_FIRST_PROMPT_CONFIRMED == 0 )); then
    image="$EVIDENCE_DIR/screenshots/first-open-prompt.png"
    if [[ -e "$image" ]]; then /bin/rm -- "$image"; fi
  fi
  if (( SCREENSHOT_EXPLICIT_ACTION_CONFIRMED == 0 )); then
    image="$EVIDENCE_DIR/screenshots/first-open-after-explicit-action.png"
    if [[ -e "$image" ]]; then /bin/rm -- "$image"; fi
  fi
  if (( SCREENSHOT_FIRST_RUNNING_CONFIRMED == 0 )); then
    image="$EVIDENCE_DIR/screenshots/first-open-running.png"
    if [[ -e "$image" ]]; then /bin/rm -- "$image"; fi
  fi
  if (( SCREENSHOT_INSTALLED_CONFIRMED == 0 )); then
    image="$EVIDENCE_DIR/screenshots/installed-running.png"
    if [[ -e "$image" ]]; then /bin/rm -- "$image"; fi
  fi
}

sanitize_evidence_text() {
  local file sanitized
  for file in "$EVIDENCE_DIR"/logs/*.log(N) "$EVIDENCE_DIR"/logs/*.txt(N) "$COMMANDS_LOG"; do
    [[ -f "$file" ]] || continue
    sanitized="$STAGE/sanitize-${file:t}"
    kga_sanitize_text_file "$file" "$RUNNER_USER" "$LOCAL_HOSTNAME" "$HOME" "$sanitized"
    /bin/mv "$sanitized" "$file"
  done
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
  /usr/bin/plutil -insert console_user -string "<redacted>" "$plist"
  /usr/bin/plutil -insert console_user_matches -bool "$([[ "$CONSOLE_USER_MATCHES" == 1 ]] && echo true || echo false)" "$plist"
  /usr/bin/plutil -insert host_fingerprint_sha256 -string "$HOST_FINGERPRINT_SHA256" "$plist"
  /usr/bin/plutil -insert external_host_attestation -string "$EXTERNAL_HOST_ATTESTATION" "$plist"
  /usr/bin/plutil -insert host_attestation_fingerprint_sha256 -string "$HOST_ATTESTATION_FINGERPRINT" "$plist"
  /usr/bin/plutil -insert host_attestation_sha256 -string "$HOST_ATTESTATION_SHA256" "$plist"
  /usr/bin/plutil -insert external_receipt_comment_id -string "$receipt_comment_id" "$plist"
  /usr/bin/plutil -insert external_receipt_created_at -string "$RECEIPT_CREATED_AT" "$plist"
  /usr/bin/plutil -insert external_receipt_body_sha256 -string "$RECEIPT_BODY_SHA256" "$plist"
  /usr/bin/plutil -insert ci_environment_present -bool "$([[ "$CI_ENV_PRESENT" == 1 ]] && echo true || echo false)" "$plist"
  /usr/bin/plutil -insert vmm_present -string "$VMM_PRESENT" "$plist"
  /usr/bin/plutil -insert screen_clean_attested -bool "$([[ "$SCREEN_CLEAN_ATTESTED" == 1 ]] && echo true || echo false)" "$plist"
  /usr/bin/plutil -insert artifact_name -string "$ARTIFACT_NAME" "$plist"
  /usr/bin/plutil -insert artifact_sha256 -string "$ARTIFACT_SHA256" "$plist"
  /usr/bin/plutil -insert manifest_sha256 -string "$MANIFEST_SHA256" "$plist"
  /usr/bin/plutil -insert policy_sha256 -string "$POLICY_SHA256" "$plist"
  /usr/bin/plutil -insert trust_anchor_sha256 -string "$TRUST_ANCHOR_SHA256" "$plist"
  /usr/bin/plutil -insert expected_trust_anchor_sha256 -string "$EXPECTED_RELEASE_TRUST_ANCHOR_SHA256" "$plist"
  /usr/bin/plutil -insert release_tag -string "$RELEASE_TAG" "$plist"
  /usr/bin/plutil -insert release_version -string "$RELEASE_VERSION" "$plist"
  /usr/bin/plutil -insert signing_status -string "$SIGNING_STATUS" "$plist"
  /usr/bin/plutil -insert quarantine_state -string "$QUARANTINE_STATE" "$plist"
  /usr/bin/plutil -insert quarantine_value_sha256 -string "$QUARANTINE_VALUE_HASH" "$plist"
  /usr/bin/plutil -insert app_quarantine_value_sha256 -string "$APP_QUARANTINE_VALUE_HASH" "$plist"
  /usr/bin/plutil -insert artifact_quarantine_timestamp -string "$ARTIFACT_QUARANTINE_TIMESTAMP" "$plist"
  /usr/bin/plutil -insert app_quarantine_timestamp -string "$APP_QUARANTINE_TIMESTAMP" "$plist"
  /usr/bin/plutil -insert quarantine_source -string "$QUARANTINE_SOURCE" "$plist"
  /usr/bin/plutil -insert runner_applied_quarantine -bool "$([[ "$RUNNER_APPLIED_QUARANTINE" == 1 ]] && echo true || echo false)" "$plist"
  /usr/bin/plutil -insert bundle_identifier -string "$BUNDLE_IDENTIFIER" "$plist"
  /usr/bin/plutil -insert bundle_short_version -string "$BUNDLE_SHORT_VERSION" "$plist"
  /usr/bin/plutil -insert spctl_assess_exit_code -string "$SPCTL_ASSESS_EXIT_CODE" "$plist"
  /usr/bin/plutil -insert spctl_expected_result -string "$SPCTL_EXPECTED_RESULT" "$plist"
  /usr/bin/plutil -insert spctl_actual_result -string "$SPCTL_ACTUAL_RESULT" "$plist"
  /usr/bin/plutil -insert prompt_observed -bool "$([[ "$PROMPT_OBSERVED" == 1 ]] && echo true || echo false)" "$plist"
  /usr/bin/plutil -insert operator_prompt_classification -string "$OPERATOR_PROMPT_CLASSIFICATION" "$plist"
  /usr/bin/plutil -insert first_open_launched -bool "$([[ "$FIRST_OPEN_LAUNCHED" == 1 ]] && echo true || echo false)" "$plist"
  /usr/bin/plutil -insert first_open_pid -string "$FIRST_OPEN_PID" "$plist"
  /usr/bin/plutil -insert first_open_process_path -string "$FIRST_OPEN_PROCESS_PATH" "$plist"
  /usr/bin/plutil -insert screenshot_first_prompt_confirmed -bool "$([[ "$SCREENSHOT_FIRST_PROMPT_CONFIRMED" == 1 ]] && echo true || echo false)" "$plist"
  /usr/bin/plutil -insert screenshot_explicit_action_confirmed -bool "$([[ "$SCREENSHOT_EXPLICIT_ACTION_CONFIRMED" == 1 ]] && echo true || echo false)" "$plist"
  /usr/bin/plutil -insert screenshot_first_running_confirmed -bool "$([[ "$SCREENSHOT_FIRST_RUNNING_CONFIRMED" == 1 ]] && echo true || echo false)" "$plist"
  /usr/bin/plutil -insert installed_by_runner -bool "$([[ "$INSTALLED_BY_RUNNER" == 1 ]] && echo true || echo false)" "$plist"
  /usr/bin/plutil -insert installed_launched -bool "$([[ "$INSTALLED_LAUNCHED" == 1 ]] && echo true || echo false)" "$plist"
  /usr/bin/plutil -insert installed_pid -string "$INSTALLED_PID" "$plist"
  /usr/bin/plutil -insert installed_process_path -string "$INSTALLED_PROCESS_PATH" "$plist"
  /usr/bin/plutil -insert screenshot_installed_confirmed -bool "$([[ "$SCREENSHOT_INSTALLED_CONFIRMED" == 1 ]] && echo true || echo false)" "$plist"
  /usr/bin/plutil -insert app_exited -bool "$([[ "$APP_EXITED" == 1 ]] && echo true || echo false)" "$plist"
  /usr/bin/plutil -insert exit_method -string "$EXIT_METHOD" "$plist"
  /usr/bin/plutil -insert uninstalled -bool "$([[ "$UNINSTALLED" == 1 ]] && echo true || echo false)" "$plist"
  /usr/bin/plutil -insert tamper_hash_rejected -bool "$([[ "$TAMPER_HASH_REJECTED" == 1 ]] && echo true || echo false)" "$plist"
  /usr/bin/plutil -insert tamper_artifact_baseline_sha256 -string "$TAMPER_ARTIFACT_BASELINE_SHA256" "$plist"
  /usr/bin/plutil -insert tamper_artifact_mutated_sha256 -string "$TAMPER_ARTIFACT_MUTATED_SHA256" "$plist"
  /usr/bin/plutil -insert tamper_app_baseline_tree_sha256 -string "$TAMPER_APP_BASELINE_TREE_SHA256" "$plist"
  /usr/bin/plutil -insert tamper_app_mutated_tree_sha256 -string "$TAMPER_APP_MUTATED_TREE_SHA256" "$plist"
  /usr/bin/plutil -insert tamper_signature_rejected -bool "$([[ "$TAMPER_SIGNATURE_REJECTED" == 1 ]] && echo true || echo false)" "$plist"
  /usr/bin/plutil -insert syspolicy_log_captured -bool "$([[ "$SYSPOLICY_LOG_CAPTURED" == 1 ]] && echo true || echo false)" "$plist"
  /usr/bin/plutil -insert syspolicy_event_count -integer "$SYSPOLICY_EVENT_COUNT" "$plist"
  /usr/bin/plutil -insert syspolicy_run_start_epoch -integer "$RUN_START_EPOCH" "$plist"
  /usr/bin/plutil -insert syspolicy_correlation -string "$SYSPOLICY_CORRELATION" "$plist"
  /usr/bin/plutil -insert screenshots_require_sensitive_content_review -bool true "$plist"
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
    printf -- '- Host fingerprint SHA-256: `%s`\n' "$HOST_FINGERPRINT_SHA256"
    printf -- '- External-host attestation: `%s`\n' "$EXTERNAL_HOST_ATTESTATION"
    printf -- '- CI environment detected: `%s`; VMM present: `%s`\n' "$CI_ENV_PRESENT" "$VMM_PRESENT"
    printf -- '- Release: `%s` (`%s`)\n' "$RELEASE_TAG" "$RELEASE_VERSION"
    printf -- '- Artifact: `%s`\n' "$ARTIFACT_NAME"
    printf -- '- Artifact SHA-256: `%s`\n' "$ARTIFACT_SHA256"
    printf -- '- Manifest SHA-256: `%s`\n' "$MANIFEST_SHA256"
    printf -- '- Signing status: `%s`\n' "$SIGNING_STATUS"
    printf -- '- Quarantine: `%s` (`source=%s`, `runner-applied=%s`, `value-sha256=%s`)\n\n' "$QUARANTINE_STATE" "$QUARANTINE_SOURCE" "$RUNNER_APPLIED_QUARANTINE" "$QUARANTINE_VALUE_HASH"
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
    printf -- '- First open launched: `%s` (pid=%s, process=%s)\n' "$FIRST_OPEN_LAUNCHED" "$FIRST_OPEN_PID" "$FIRST_OPEN_PROCESS_PATH"
    printf -- '- Installed app launched: `%s` (pid=%s, process=%s)\n' "$INSTALLED_LAUNCHED" "$INSTALLED_PID" "$INSTALLED_PROCESS_PATH"
    printf -- '- Screenshot confirmations: prompt=%s explicit-action=%s first-running=%s installed=%s\n' "$SCREENSHOT_FIRST_PROMPT_CONFIRMED" "$SCREENSHOT_EXPLICIT_ACTION_CONFIRMED" "$SCREENSHOT_FIRST_RUNNING_CONFIRMED" "$SCREENSHOT_INSTALLED_CONFIRMED"
    printf -- '- App exited: `%s`\n' "$APP_EXITED"
    printf -- '- App uninstalled: `%s`\n' "$UNINSTALLED"
    printf -- '- Tampered artifact hash rejected: `%s`\n' "$TAMPER_HASH_REJECTED"
    printf -- '- Tampered app signature rejected: `%s`\n' "$TAMPER_SIGNATURE_REJECTED"
    printf -- '- syspolicy log captured: `%s` (events=%s, correlation=%s)\n' "$SYSPOLICY_LOG_CAPTURED" "$SYSPOLICY_EVENT_COUNT" "$SYSPOLICY_CORRELATION"
    printf -- '- Screenshots require sensitive-content review before sharing: `true`\n\n'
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
  local raw="$STAGE/syspolicy.raw.json"
  local output="$EVIDENCE_DIR/logs/syspolicy-events.log"
  local log_rc=0
  /bin/sleep 2
  if [[ -n "$RUN_START_LOCAL" ]]; then
    if run_capture "$raw" /usr/bin/log show --start "$RUN_START_LOCAL" --info --debug --style json \
      --predicate 'subsystem == "com.apple.syspolicy"'; then
      log_rc=0
    else
      log_rc=$?
    fi
  else
    if run_capture "$raw" /usr/bin/log show --last 30m --info --debug --style json \
      --predicate 'subsystem == "com.apple.syspolicy"'; then
      log_rc=0
    else
      log_rc=$?
    fi
  fi
  SYSPOLICY_EVENT_COUNT=0
  if (( log_rc == 0 )) && [[ -s "$raw" ]]; then
    SYSPOLICY_EVENT_COUNT="$(kga_validate_syspolicy_events "$raw" "$output" "$RUN_START_EPOCH" "$EXPECTED_BUNDLE_ID" "$ARTIFACT_NAME" "$BUNDLE_EXECUTABLE" || true)"
  fi
  [[ "$SYSPOLICY_EVENT_COUNT" == <-> ]] || SYSPOLICY_EVENT_COUNT=0
  if (( SYSPOLICY_EVENT_COUNT > 0 )); then
    SYSPOLICY_LOG_CAPTURED=1
    SYSPOLICY_CORRELATION='machine_correlated'
    return 0
  fi
  SYSPOLICY_LOG_CAPTURED=0
  SYSPOLICY_CORRELATION='no_correlated_policy_event'
  return 2
}

finish() {
  STATUS="$1"
  REASON="$2"
  local exit_code="$3"
  if (( SYSPOLICY_LOG_CAPTURED == 0 )) && [[ "$STATUS" != 'blocked_by_preflight' && "$STATUS" != 'preflight_passed_native_not_run' ]]; then
    if capture_syspolicy_log; then
      record_check syspolicy_log passed "events=$SYSPOLICY_EVENT_COUNT correlation=machine_correlated" logs/syspolicy-events.log
    else
      record_check syspolicy_log failed "events=$SYSPOLICY_EVENT_COUNT; no correlated syspolicy logEvent for bundle/artifact/executable" logs/syspolicy-events.log
      if [[ "$STATUS" == 'completed_pending_review' ]]; then
        STATUS='native_evidence_incomplete'
        REASON='Native interactions completed, but no concrete correlated Gatekeeper policy event was captured.'
        exit_code=1
      fi
    fi
  fi
  exclude_unconfirmed_screenshots
  sanitize_evidence_text
  write_report
  render_readme
  generate_checksums
  FINISHED=1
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

# Collect host identity and positive external-host attestation before any product action.
RUNNER_USER="$(/usr/bin/id -un)"
LOCAL_HOSTNAME="$(/usr/sbin/scutil --get LocalHostName 2>/dev/null || true)"
run_capture "$EVIDENCE_DIR/logs/sw_vers.log" /usr/bin/sw_vers || true
{
  printf 'system=%s\n' "$(/usr/bin/uname -s)"
  printf 'arch=%s\n' "$(/usr/bin/uname -m)"
} > "$EVIDENCE_DIR/logs/os-arch.log"
HOST_OS="$(/usr/bin/sw_vers -productVersion 2>/dev/null || printf 'unknown')"
HOST_ARCH="$(/usr/bin/uname -m 2>/dev/null || printf 'unknown')"
HOST_MODEL="$(/usr/sbin/sysctl -n hw.model 2>/dev/null || printf 'unknown')"
LOCAL_CONSOLE_USER="$(/usr/bin/stat -f '%Su' /dev/console 2>/dev/null || printf 'unknown')"
if [[ "$LOCAL_CONSOLE_USER" == "$RUNNER_USER" ]]; then
  CONSOLE_USER_MATCHES=1
fi

host_uuid=''
host_serial=''
host_model_ioreg=''
if run_capture "$STAGE/ioreg-platform.log" /usr/sbin/ioreg -rd1 -c IOPlatformExpertDevice; then
  host_uuid="$(/usr/bin/sed -n 's/.*"IOPlatformUUID" = "\([^"]*\)".*/\1/p' "$STAGE/ioreg-platform.log" | /usr/bin/head -1)"
  host_serial="$(/usr/bin/sed -n 's/.*"IOPlatformSerialNumber" = "\([^"]*\)".*/\1/p' "$STAGE/ioreg-platform.log" | /usr/bin/head -1)"
  host_model_ioreg="$(/usr/bin/sed -n 's/.*"model" = <"\([^"]*\)">.*/\1/p' "$STAGE/ioreg-platform.log" | /usr/bin/head -1)"
fi
HOST_UUID="$host_uuid"
HOST_SERIAL="$host_serial"
if [[ -n "$HOST_UUID" && -n "$HOST_SERIAL" && "$host_model_ioreg" == "$HOST_MODEL" ]]; then
  HOST_FINGERPRINT_SHA256="$(printf '%s\n%s\n%s\n' "$HOST_UUID" "$HOST_SERIAL" "$HOST_MODEL" | /usr/bin/shasum -a 256 | /usr/bin/awk '{ print $1 }')"
  record_preflight_result host_identity 1 "model=$HOST_MODEL os=$HOST_OS arch=$HOST_ARCH fingerprint=$HOST_FINGERPRINT_SHA256" logs/os-arch.log
else
  record_preflight_result host_identity 0 'could not positively identify IOPlatformUUID, hardware serial, and model' logs/os-arch.log
fi

if run_capture "$STAGE/hardware-profile.json" /usr/sbin/system_profiler SPHardwareDataType -json -detailLevel mini &&
   profile_model="$(/usr/bin/plutil -extract SPHardwareDataType.0.machine_model raw -o - "$STAGE/hardware-profile.json" 2>/dev/null)" &&
   [[ "$profile_model" == "$HOST_MODEL" ]]; then
  record_preflight_result hardware_profile 1 "system_profiler model matches $HOST_MODEL" logs/os-arch.log
else
  record_preflight_result hardware_profile 0 'system_profiler hardware identity is unavailable or inconsistent' logs/os-arch.log
fi

ci_names=()
for env_name in CI GITHUB_ACTIONS BUILDKITE JENKINS_URL CIRCLECI TEAMCITY_VERSION TF_BUILD RUNNER_OS; do
  if [[ -n "${(P)env_name:-}" ]]; then
    ci_names+=("$env_name")
  fi
done
if (( ${#ci_names[@]} > 0 )); then
  CI_ENV_PRESENT=1
  record_preflight_result no_ci_environment 0 "CI variables detected: ${(j:,:)ci_names}" ''
else
  record_preflight_result no_ci_environment 1 'no known CI environment variables detected' ''
fi

if run_capture "$STAGE/vmm-present.log" /usr/sbin/sysctl -n kern.hv_vmm_present; then
  VMM_PRESENT="$(/usr/bin/tr -d '[:space:]' < "$STAGE/vmm-present.log")"
else
  VMM_PRESENT='unavailable'
fi
if [[ "$VMM_PRESENT" == '0' ]]; then
  record_preflight_result non_virtual_machine 1 'kern.hv_vmm_present=0' ''
else
  record_preflight_result non_virtual_machine 0 "kern.hv_vmm_present=${VMM_PRESENT}; physical-host proof unavailable" ''
fi

HOST_ATTESTATION_PATH="$host_attestation_input"
if [[ -f "$host_attestation_input" ]]; then
  HOST_ATTESTATION_PATH="$(cd "$(dirname "$host_attestation_input")" && pwd -P)/$(basename "$host_attestation_input")"
fi
if kga_validate_host_attestation "$HOST_ATTESTATION_PATH" "$HOST_UUID" "$HOST_SERIAL" "$HOST_MODEL" "$CI_ENV_PRESENT" "$VMM_PRESENT"; then
  HOST_ATTESTATION_FINGERPRINT="$KGA_ATTESTATION_FINGERPRINT"
  HOST_ATTESTATION_SHA256="$KGA_ATTESTATION_SHA256"
  record_preflight_result host_attestation_local 1 "machine-bound physical_external attestation sha256=$HOST_ATTESTATION_SHA256 fingerprint=$HOST_ATTESTATION_FINGERPRINT" ''
  attestation_nonce="$(/usr/bin/plutil -extract receipt_nonce raw -o - "$HOST_ATTESTATION_PATH" 2>/dev/null || true)"
  request_issued_at="$(/bin/date -u '+%Y-%m-%dT%H:%M:%SZ')"
  request_expires_epoch=$(( $(/bin/date +%s) + 86400 ))
  request_expires_at="$(/bin/date -u -r "$request_expires_epoch" '+%Y-%m-%dT%H:%M:%SZ')"
  request_plist="$STAGE/external-receipt-request.plist"
  /usr/bin/plutil -create xml1 "$request_plist"
  /usr/bin/plutil -insert schema -string 'kshift-external-host-approval/v1' "$request_plist"
  /usr/bin/plutil -insert issue -integer 184 "$request_plist"
  /usr/bin/plutil -insert action -string approve "$request_plist"
  /usr/bin/plutil -insert decision -string approve_physical_external "$request_plist"
  /usr/bin/plutil -insert approved_by -string '@wyz541' "$request_plist"
  /usr/bin/plutil -insert attestation_sha256 -string "$HOST_ATTESTATION_SHA256" "$request_plist"
  /usr/bin/plutil -insert host_fingerprint_sha256 -string "$HOST_FINGERPRINT_SHA256" "$request_plist"
  /usr/bin/plutil -insert receipt_nonce -string "$attestation_nonce" "$request_plist"
  /usr/bin/plutil -insert issued_at -string "$request_issued_at" "$request_plist"
  /usr/bin/plutil -insert expires_at -string "$request_expires_at" "$request_plist"
  /usr/bin/plutil -convert json -o "$EVIDENCE_DIR/external-receipt.request.json" "$request_plist"
  if [[ "$receipt_comment_id" != <-> ]]; then
    EXTERNAL_HOST_ATTESTATION='receipt_required'
    record_preflight_result external_host_attestation 0 "external-owner receipt missing; attestation_sha256=$HOST_ATTESTATION_SHA256 host_fingerprint_sha256=$HOST_FINGERPRINT_SHA256" ''
  else
    receipt_url="https://api.github.com/repos/wyz541/Kshift/issues/comments/$receipt_comment_id"
    receipt_rc=0
    if run_capture "$STAGE/external-receipt.json" /usr/bin/curl -q --disable --fail --silent --show-error --location \
      --proto '=https' --connect-timeout 10 --max-time 20 --retry 2 --retry-delay 1 \
      -H 'Accept: application/vnd.github+json' -H 'X-GitHub-Api-Version: 2022-11-28' "$receipt_url"; then
      receipt_rc=0
    else
      receipt_rc=$?
    fi
    attested_at="$(/usr/bin/plutil -extract attested_at raw -o - "$HOST_ATTESTATION_PATH" 2>/dev/null || true)"
    if (( receipt_rc == 0 )) &&
       /usr/bin/plutil -extract body raw -o "$STAGE/external-receipt-body.json" "$STAGE/external-receipt.json" >/dev/null 2>&1 &&
       kga_validate_external_receipt "$STAGE/external-receipt.json" "$STAGE/external-receipt-body.json" "$receipt_comment_id" "$HOST_ATTESTATION_SHA256" "$HOST_FINGERPRINT_SHA256" "$attested_at" "$attestation_nonce" 184 86400; then
      EXTERNAL_HOST_ATTESTATION='passed'
      RECEIPT_CREATED_AT="$KGA_RECEIPT_CREATED_AT"
      RECEIPT_BODY_SHA256="$KGA_RECEIPT_BODY_SHA256"
      SCREEN_CLEAN_ATTESTED=1
      record_preflight_result external_host_attestation 1 "machine-bound attestation plus immutable @wyz541 GitHub receipt sha256=$RECEIPT_BODY_SHA256" ''
      /usr/bin/plutil -create xml1 "$STAGE/attestation-summary.plist"
      /usr/bin/plutil -insert schema_version -integer 1 "$STAGE/attestation-summary.plist"
      /usr/bin/plutil -insert issue -integer 184 "$STAGE/attestation-summary.plist"
      /usr/bin/plutil -insert environment_kind -string physical_external "$STAGE/attestation-summary.plist"
      /usr/bin/plutil -insert machine_identity_matched -bool true "$STAGE/attestation-summary.plist"
      /usr/bin/plutil -insert attestation_sha256 -string "$HOST_ATTESTATION_SHA256" "$STAGE/attestation-summary.plist"
      /usr/bin/plutil -insert host_fingerprint_sha256 -string "$HOST_FINGERPRINT_SHA256" "$STAGE/attestation-summary.plist"
      /usr/bin/plutil -insert receipt_comment_id -integer "$receipt_comment_id" "$STAGE/attestation-summary.plist"
      /usr/bin/plutil -insert receipt_created_at -string "$RECEIPT_CREATED_AT" "$STAGE/attestation-summary.plist"
      /usr/bin/plutil -insert receipt_body_sha256 -string "$RECEIPT_BODY_SHA256" "$STAGE/attestation-summary.plist"
      /usr/bin/plutil -insert development_host -bool false "$STAGE/attestation-summary.plist"
      /usr/bin/plutil -insert ci -bool false "$STAGE/attestation-summary.plist"
      /usr/bin/plutil -insert virtual_machine -bool false "$STAGE/attestation-summary.plist"
      /usr/bin/plutil -insert screen_clean -bool true "$STAGE/attestation-summary.plist"
      /usr/bin/plutil -insert no_sensitive_content -bool true "$STAGE/attestation-summary.plist"
      /usr/bin/plutil -convert json -o "$EVIDENCE_DIR/external-host-attestation.summary.json" "$STAGE/attestation-summary.plist"
    else
      EXTERNAL_HOST_ATTESTATION='failed'
      receipt_error="${KGA_RECEIPT_ERROR:-curl exit $receipt_rc}"
      record_preflight_result external_host_attestation 0 "$receipt_error" ''
    fi
  fi
else
  EXTERNAL_HOST_ATTESTATION='failed'
  record_preflight_result host_attestation_local 0 "$KGA_ATTESTATION_ERROR" ''
  record_preflight_result external_host_attestation 0 'local machine-bound attestation failed before receipt validation' ''
fi

if [[ "$(/usr/bin/uname -s)" == 'Darwin' ]]; then
  record_preflight_result darwin 1 'running on Darwin' logs/os-arch.log
else
  record_preflight_result darwin 0 "uname=$(/usr/bin/uname -s); runner requires macOS" logs/os-arch.log
fi

if [[ "$(/usr/bin/id -u)" != '0' ]]; then
  record_preflight_result non_root 1 'runner is not executing as root' ''
else
  record_preflight_result non_root 0 'runner must not execute as root; use the logged-in GUI user' ''
fi

if [[ "$HOST_ARCH" == 'arm64' ]]; then
  record_preflight_result arm64 1 'host architecture is arm64' logs/os-arch.log
else
  record_preflight_result arm64 0 "host architecture is $HOST_ARCH; current Stable asset is arm64" logs/os-arch.log
fi

if (( CONSOLE_USER_MATCHES == 1 )) && run_capture "$STAGE/launchctl-gui.log" /bin/launchctl print "gui/$(/usr/bin/id -u)"; then
  record_preflight_result gui_session 1 'console user matches the active runner user' ''
else
  record_preflight_result gui_session 0 'runner is not the active console user or gui launchd context is unavailable' ''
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
  printf 'xcode-select succeeded=%s\n' "$xcode_select_worked"
  printf 'xcode-select path=%s\n' "$xcode_path"
  printf 'Xcode.app=%s\n' "$([[ -e /Applications/Xcode.app ]] && echo present || echo absent)"
  printf 'CommandLineTools=%s\n' "$([[ -e /Library/Developer/CommandLineTools ]] && echo present || echo absent)"
} > "$EVIDENCE_DIR/logs/developer-tools.log"
if (( xcode_select_worked == 0 )) && [[ ! -e /Applications/Xcode.app && ! -e /Library/Developer/CommandLineTools ]]; then
  record_preflight_result no_developer_tools 1 'no Xcode or Command Line Tools installation detected' logs/developer-tools.log
else
  record_preflight_result no_developer_tools 0 "developer tooling detected (xcode-select path=${xcode_path:-none})" logs/developer-tools.log
fi

identity_rc=0
if run_capture "$STAGE/codesigning-identities.log" /usr/bin/security find-identity -v -p codesigning; then
  identity_rc=0
else
  identity_rc=$?
fi
if kga_identity_inventory_ok "$identity_rc" "$STAGE/codesigning-identities.log"; then
  record_preflight_result no_codesigning_identity 1 'security inventory succeeded with 0 valid code-signing identities' ''
else
  record_preflight_result no_codesigning_identity 0 "$KGA_INVENTORY_ERROR" ''
fi

lsapp_rc=0
ps_rc=0
if run_capture "$STAGE/lsappinfo-residue.log" /usr/bin/lsappinfo info -only bundleID -only pid "$EXPECTED_BUNDLE_ID"; then
  lsapp_rc=0
else
  lsapp_rc=$?
fi
if run_capture "$STAGE/process-residue.log" /bin/ps -axo command=; then
  ps_rc=0
else
  ps_rc=$?
fi
ps_app_lines="$(/usr/bin/grep -E 'Kshift(-macOS)?\.app/Contents/MacOS/' "$STAGE/process-residue.log" 2>/dev/null || true)"
if kga_empty_inventory_ok "$lsapp_rc" "$STAGE/lsappinfo-residue.log" &&
   kga_empty_inventory_ok "$ps_rc" "$STAGE/process-residue.log" &&
   [[ -z "$ps_app_lines" ]]; then
  record_preflight_result no_kiosk_residue 1 'bundle and process inventories succeeded and contained no Kshift app' ''
else
  record_preflight_result no_kiosk_residue 0 "Kshift residue or inventory failure: ${KGA_INVENTORY_ERROR:-app process found}" ''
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

for input_kind input_path in artifact "$artifact_input" manifest "$manifest_input" sums "$sums_input" policy "$policy_input" trust_anchor "$release_trust_anchor_input"; do
  if [[ ! -f "$input_path" ]]; then
    record_check "${input_kind}_input" failed "not a readable regular file: $input_path" ''
    finish 'input_validation_failed' "Required ${input_kind} input is missing." 1
  fi
done
if [[ ! -d "$app_input" ]]; then
  record_check app_input failed "not a readable app directory: $app_input" ''
  finish 'input_validation_failed' 'The natural Finder-extracted or DMG-mounted app directory is missing.' 1
fi
ARTIFACT_PATH="$(kga_canonical_path "$artifact_input")"
MANIFEST_PATH="$(kga_canonical_path "$manifest_input")"
POLICY_PATH="$(kga_canonical_path "$policy_input")"
TRUST_ANCHOR_PATH="$(kga_canonical_path "$release_trust_anchor_input")"
SUMS_PATH="$(kga_canonical_path "$sums_input")"
NATURAL_APP_PATH="$(kga_canonical_path "$app_input")"
ARTIFACT_NAME="$(basename "$ARTIFACT_PATH")"
MANIFEST_NAME="$(basename "$MANIFEST_PATH")"
if [[ "$NATURAL_APP_PATH" != *.app || -L "$NATURAL_APP_PATH" || "$NATURAL_APP_PATH" == "$STAGE"/* || "$NATURAL_APP_PATH" == "$EVIDENCE_DIR"/* ]]; then
  record_check natural_app_provenance failed 'app must be a .app outside runner staging/evidence directories' ''
  finish 'input_validation_failed' 'The app path is not a natural Finder-created application bundle.' 1
fi
cp "$MANIFEST_PATH" "$EVIDENCE_DIR/$MANIFEST_NAME"
cp "$SUMS_PATH" "$EVIDENCE_DIR/SHA256SUMS.release"
cp "$POLICY_PATH" "$EVIDENCE_DIR/policy.json"
cp "$TRUST_ANCHOR_PATH" "$EVIDENCE_DIR/gatekeeper-approved-release.json"

if kga_validate_release "$ARTIFACT_PATH" "$MANIFEST_PATH" "$SUMS_PATH" "$POLICY_PATH" "$expected_tag"; then
  ARTIFACT_SHA256="$KGA_ACTUAL_SHA256"
  MANIFEST_SHA256="$KGA_MANIFEST_SHA256"
  RELEASE_TAG="$KGA_TAG"
  RELEASE_VERSION="$KGA_VERSION"
  SIGNING_STATUS="$KGA_SIGNING_STATUS"
  record_check release_validation passed "tag=$RELEASE_TAG version=$RELEASE_VERSION signing=$SIGNING_STATUS" 'logs/release-validation.log'
  {
    printf 'manifest=%s\n' "$MANIFEST_NAME"
    printf 'artifact=%s\n' "$ARTIFACT_NAME"
    printf 'source_commit=%s\n' "$KGA_SOURCE_COMMIT"
    printf 'asset_sha256=%s\n' "$KGA_ASSET_SHA256"
    printf 'asset_size_bytes=%s\n' "$KGA_ASSET_SIZE_BYTES"
  } > "$EVIDENCE_DIR/logs/release-validation.log"
else
  record_check release_validation failed "$KGA_ERROR" 'logs/release-validation.log'
  printf '%s\n' "$KGA_ERROR" > "$EVIDENCE_DIR/logs/release-validation.log"
  finish 'release_validation_failed' "$KGA_ERROR" 1
fi

POLICY_SHA256="$(kga_sha256 "$POLICY_PATH")"
if kga_validate_release_trust_anchor "$TRUST_ANCHOR_PATH" "$MANIFEST_SHA256" "$ARTIFACT_NAME" "$ARTIFACT_SHA256" "$KGA_ASSET_SIZE_BYTES" "$RELEASE_TAG" "$POLICY_SHA256"; then
  TRUST_ANCHOR_SHA256="$KGA_TRUST_ANCHOR_SHA256"
  if [[ "$TRUST_ANCHOR_SHA256" != "$EXPECTED_RELEASE_TRUST_ANCHOR_SHA256" ]]; then
    record_check release_trust_anchor failed "repo-pinned digest mismatch: expected=$EXPECTED_RELEASE_TRUST_ANCHOR_SHA256 actual=$TRUST_ANCHOR_SHA256" ''
    finish 'release_validation_failed' 'Release trust anchor does not match the digest pinned in reviewed runner code.' 1
  fi
  record_check release_trust_anchor passed "sha256=$TRUST_ANCHOR_SHA256 tag=$RELEASE_TAG asset=$ARTIFACT_NAME" ''
else
  record_check release_trust_anchor failed "$KGA_TRUST_ERROR" ''
  finish 'release_validation_failed' "$KGA_TRUST_ERROR" 1
fi

minimum_macos="$(/usr/bin/plutil -extract minimum_os.macos raw -o - "$MANIFEST_PATH" 2>/dev/null || true)"
if [[ -n "$minimum_macos" ]] && kga_version_ge "$HOST_OS" "$minimum_macos"; then
  record_check minimum_macos passed "host=$HOST_OS minimum=$minimum_macos" logs/release-validation.log
else
  record_check minimum_macos failed "host=$HOST_OS minimum=${minimum_macos:-<missing>}" logs/release-validation.log
  finish 'release_validation_failed' 'Host macOS version does not satisfy the Stable manifest minimum.' 1
fi

OPEN_ARTIFACT="$ARTIFACT_PATH"
quarantine_raw="$(/usr/bin/xattr -p com.apple.quarantine "$OPEN_ARTIFACT" 2>/dev/null || true)"
if [[ -z "$quarantine_raw" ]]; then
  record_check natural_artifact_quarantine failed 'artifact has no browser-download com.apple.quarantine xattr' 'logs/quarantine.log'
  printf 'missing com.apple.quarantine\n' > "$EVIDENCE_DIR/logs/quarantine.log"
  finish 'natural_quarantine_required' 'The artifact must retain browser-download quarantine; runner-applied quarantine is not accepted.' 1
fi
if ! kga_natural_quarantine_ok "$quarantine_raw"; then
  record_check natural_artifact_quarantine failed 'quarantine marker is malformed or has runner-applied provenance' 'logs/quarantine.log'
  printf 'rejected quarantine marker\n' > "$EVIDENCE_DIR/logs/quarantine.log"
  finish 'natural_quarantine_required' 'Quarantine provenance is malformed or runner-generated.' 1
fi
QUARANTINE_STATE='present'
QUARANTINE_SOURCE='natural_browser_artifact_preserved'
RUNNER_APPLIED_QUARANTINE=0
QUARANTINE_VALUE_HASH="$(printf '%s' "$quarantine_raw" | /usr/bin/shasum -a 256 | /usr/bin/awk '{ print $1 }')"
ARTIFACT_QUARANTINE_TIMESTAMP="$(kga_quarantine_timestamp "$quarantine_raw")"
if ! kga_quarantine_fresh "$quarantine_raw" 86400; then
  record_check natural_artifact_quarantine failed 'artifact quarantine timestamp is stale or from the future' 'logs/quarantine.log'
  finish 'natural_quarantine_required' 'Browser-download quarantine is not fresh enough for this receipt window.' 1
fi
record_check natural_artifact_quarantine passed "source=$QUARANTINE_SOURCE value_sha256=$QUARANTINE_VALUE_HASH" 'logs/quarantine.log'
{
  printf 'state=%s\n' "$QUARANTINE_STATE"
  printf 'runner_applied=%s\n' "$RUNNER_APPLIED_QUARANTINE"
  printf 'source=%s\n' "$QUARANTINE_SOURCE"
  printf 'value_sha256=%s\n' "$QUARANTINE_VALUE_HASH"
  printf 'artifact_sha256_before=%s\n' "$(kga_sha256 "$OPEN_ARTIFACT")"
} > "$EVIDENCE_DIR/logs/quarantine.log"

STAGED_APP="$NATURAL_APP_PATH"
case "${OPEN_ARTIFACT:e:l}" in
  zip)
    natural_app_quarantine="$(/usr/bin/xattr -p com.apple.quarantine "$NATURAL_APP_PATH" 2>/dev/null || true)"
    if ! kga_natural_quarantine_ok "$natural_app_quarantine" zip_app; then
      record_check natural_app_quarantine failed 'Finder-extracted app lacks trusted browser/Archive Utility quarantine or has runner provenance' ''
      finish 'natural_quarantine_required' 'The naturally extracted ZIP app must retain trusted non-runner quarantine.' 1
    fi
    APP_QUARANTINE_TIMESTAMP="$(kga_quarantine_timestamp "$natural_app_quarantine")"
    quarantine_time_delta=$(( APP_QUARANTINE_TIMESTAMP - ARTIFACT_QUARANTINE_TIMESTAMP ))
    (( quarantine_time_delta < 0 )) && quarantine_time_delta=$(( -quarantine_time_delta ))
    if (( quarantine_time_delta > 86400 )); then
      record_check natural_app_quarantine failed 'ZIP app quarantine timestamp is not close to the browser-downloaded artifact' ''
      finish 'natural_quarantine_required' 'ZIP app quarantine provenance is temporally unrelated to the artifact.' 1
    fi
    /bin/mkdir -p "$STAGE/verification-extract"
    if ! run_capture "$EVIDENCE_DIR/logs/zip-verification-extract.log" /usr/bin/ditto -x -k --extattr "$OPEN_ARTIFACT" "$STAGE/verification-extract"; then
      record_check zip_verification failed 'could not extract ZIP for byte comparison' logs/zip-verification-extract.log
      finish 'artifact_inspection_failed' 'ZIP verification extraction failed.' 1
    fi
    verify_app="$(kga_find_single_app "$STAGE/verification-extract" || true)"
    if [[ -z "$verify_app" ]]; then
      record_check zip_verification failed 'ZIP did not contain exactly one app bundle' logs/zip-verification-extract.log
      finish 'artifact_inspection_failed' 'ZIP verification did not find exactly one app.' 1
    fi
    natural_tree_digest="$(kga_tree_digest "$NATURAL_APP_PATH" || true)"
    verify_tree_digest="$(kga_tree_digest "$verify_app" || true)"
    if [[ -z "$natural_tree_digest" || "$natural_tree_digest" != "$verify_tree_digest" ]]; then
      record_check zip_verification failed 'natural Finder-extracted app bytes differ from the verified ZIP content' logs/zip-verification-extract.log
      finish 'artifact_inspection_failed' 'Natural app bytes do not match the verified ZIP.' 1
    fi
    QUARANTINE_SOURCE='browser_artifact_and_trusted_zip_app_marker'
    APP_QUARANTINE_VALUE_HASH="$(printf '%s' "$natural_app_quarantine" | /usr/bin/shasum -a 256 | /usr/bin/awk '{ print $1 }')"
    record_check natural_app_quarantine passed "source=$QUARANTINE_SOURCE quarantine_sha256=$APP_QUARANTINE_VALUE_HASH app_tree_sha256=$natural_tree_digest" ''
    ;;
  dmg)
    if run_capture "$EVIDENCE_DIR/logs/hdiutil-verify.log" /usr/bin/hdiutil verify "$OPEN_ARTIFACT"; then
      record_check dmg_verify passed 'hdiutil verify passed' logs/hdiutil-verify.log
    else
      record_check dmg_verify failed 'hdiutil verify failed' logs/hdiutil-verify.log
      finish 'artifact_inspection_failed' 'DMG verification failed.' 1
    fi
    if ! run_capture "$STAGE/hdiutil-info.plist" /usr/bin/hdiutil info -plist ||
       ! /usr/bin/plutil -convert json -o "$STAGE/hdiutil-info.json" "$STAGE/hdiutil-info.plist"; then
      record_check natural_dmg_mount failed 'could not inspect mounted disk images' logs/hdiutil-verify.log
      finish 'natural_mount_required' 'Mounted-image inventory failed.' 1
    fi
    natural_mount="$(kga_mount_point_for_image "$STAGE/hdiutil-info.json" "$ARTIFACT_PATH" "$NATURAL_APP_PATH" || true)"
    if [[ -z "$natural_mount" ]]; then
      record_check natural_dmg_mount failed 'DMG is not mounted through Finder or app is outside its mounted volume' logs/hdiutil-verify.log
      finish 'natural_mount_required' 'Open the quarantined DMG through Finder and pass its mounted app.' 1
    fi
    MOUNT_POINT="$natural_mount"
    DMG_MOUNTED=0
    QUARANTINE_SOURCE='browser_artifact_receipt_attested_finder_mount'
    record_check natural_dmg_mount passed 'artifact is mounted and app is inside its natural mount point' logs/hdiutil-verify.log
    ;;
  *)
    record_check artifact_type failed "unsupported artifact extension: ${ARTIFACT_NAME:e}" ''
    finish 'artifact_inspection_failed' 'Only Stable macOS DMG and ZIP assets are supported.' 1
    ;;
esac

INFO_PLIST="$STAGED_APP/Contents/Info.plist"
if [[ ! -f "$INFO_PLIST" ]]; then
  record_check app_bundle failed 'natural app has no Contents/Info.plist' ''
  finish 'artifact_inspection_failed' 'Natural app bundle has no Info.plist.' 1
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
  finish 'artifact_inspection_failed' 'Natural app bundle identity or version is not the expected Kshift Stable macOS app.' 1
fi

/usr/bin/xattr "$OPEN_ARTIFACT" 2>/dev/null | LC_ALL=C /usr/bin/sort > "$EVIDENCE_DIR/logs/artifact-xattr-names.log" || true
/usr/bin/xattr "$STAGED_APP" 2>/dev/null | LC_ALL=C /usr/bin/sort > "$EVIDENCE_DIR/logs/app-xattr-names.log" || true

APP_EXECUTABLE="$STAGED_APP/Contents/MacOS/$BUNDLE_EXECUTABLE"
if run_capture "$EVIDENCE_DIR/logs/file-app.log" /usr/bin/file "$APP_EXECUTABLE" &&
   kga_is_thin_arm64_macho "$APP_EXECUTABLE"; then
  record_check executable_architecture passed "$BUNDLE_EXECUTABLE is a thin 64-bit arm64 Mach-O executable" logs/file-app.log
else
  record_check executable_architecture failed "$BUNDLE_EXECUTABLE is not a thin 64-bit arm64 Mach-O executable" logs/file-app.log
  finish 'artifact_inspection_failed' 'Natural app executable is not a thin arm64 Mach-O executable.' 1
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
SPCTL_EXPECTED_RESULT="$(kga_expected_spctl_result "$SIGNING_STATUS" || true)"
if [[ -z "$SPCTL_EXPECTED_RESULT" ]]; then
  record_check spctl_expectation failed "no explicit Gatekeeper expectation for signing status $SIGNING_STATUS" ''
  finish 'gatekeeper_behavior_unexpected' 'No explicit Gatekeeper expectation is defined for this signing status.' 1
fi
log_command "COMMAND /usr/sbin/spctl --assess --type execute --verbose=4 $STAGED_APP"
if /usr/sbin/spctl --assess --type execute --verbose=4 "$STAGED_APP" \
    > "$EVIDENCE_DIR/logs/spctl-assess-original.log" 2>&1; then
  SPCTL_ASSESS_EXIT_CODE=0
else
  SPCTL_ASSESS_EXIT_CODE=$?
fi
log_command "EXIT $SPCTL_ASSESS_EXIT_CODE OUTPUT logs/spctl-assess-original.log"
SPCTL_ACTUAL_RESULT="$(kga_spctl_actual_result "$SPCTL_ASSESS_EXIT_CODE")"
if [[ "$SPCTL_ACTUAL_RESULT" == 'tool-failure' ]]; then
  record_check spctl_assess failed "spctl tool failure exit=$SPCTL_ASSESS_EXIT_CODE" logs/spctl-assess-original.log
  finish 'native_evidence_incomplete' 'spctl failed as a tool rather than returning a policy decision.' 1
fi
if kga_spctl_result_matches "$SIGNING_STATUS" "$SPCTL_ASSESS_EXIT_CODE"; then
  record_check spctl_assess passed "expected=$SPCTL_EXPECTED_RESULT actual=$SPCTL_ACTUAL_RESULT exit=$SPCTL_ASSESS_EXIT_CODE" logs/spctl-assess-original.log
else
  record_check spctl_assess failed "expected=$SPCTL_EXPECTED_RESULT actual=$SPCTL_ACTUAL_RESULT exit=$SPCTL_ASSESS_EXIT_CODE" logs/spctl-assess-original.log
  finish 'gatekeeper_behavior_unexpected' "spctl result $SPCTL_ACTUAL_RESULT does not match expected $SPCTL_EXPECTED_RESULT." 1
fi

record_check tamper_baseline passed 'original manifest/hash/size, trust anchor, and app codesign validation passed before temporary-copy mutation' ''
TAMPER_DIR="$STAGE/tampered-artifact"
/bin/mkdir -p "$TAMPER_DIR"
TAMPER_ARTIFACT="$TAMPER_DIR/$ARTIFACT_NAME"
/bin/cp "$ARTIFACT_PATH" "$TAMPER_ARTIFACT"
if ! kga_validate_tamper_artifact_baseline "$TAMPER_ARTIFACT" "$MANIFEST_PATH" "$SUMS_PATH" "$POLICY_PATH" "$TRUST_ANCHOR_PATH" "$expected_tag"; then
  record_check tamper_copy_baseline failed "$KGA_TAMPER_BASELINE_ERROR" ''
  finish 'tamper_baseline_failed' "$KGA_TAMPER_BASELINE_ERROR" 1
fi
TAMPER_ARTIFACT_BASELINE_SHA256="$KGA_TAMPER_BASELINE_SHA256"
record_check tamper_copy_baseline passed "copied artifact matched original manifest/policy/trust anchor before mutation: sha256=$TAMPER_ARTIFACT_BASELINE_SHA256" ''
printf 'tampered-by-issue-184-runner\n' >> "$TAMPER_ARTIFACT"
TAMPER_ARTIFACT_MUTATED_SHA256="$(kga_sha256 "$TAMPER_ARTIFACT")"
if kga_validate_release "$TAMPER_ARTIFACT" "$MANIFEST_PATH" "$SUMS_PATH" "$POLICY_PATH" "$expected_tag"; then
  TAMPER_HASH_REJECTED=0
  record_check tampered_artifact failed 'tampered artifact unexpectedly passed hash/manifest validation' ''
elif kga_tamper_hash_rejection_ok "$KGA_ERROR"; then
  TAMPER_HASH_REJECTED=1
  record_check tampered_artifact passed "$KGA_ERROR" ''
else
  TAMPER_HASH_REJECTED=0
  record_check tampered_artifact failed "unexpected tamper rejection reason: $KGA_ERROR" ''
fi

TAMPER_APP="$STAGE/tampered-app/Kshift.app"
/bin/mkdir -p "$STAGE/tampered-app"
if ! /usr/bin/ditto "$STAGED_APP" "$TAMPER_APP"; then
  record_check tamper_copy_baseline failed 'could not create temporary app copy for baseline verification' ''
  finish 'tamper_baseline_failed' 'Temporary app copy could not be created for baseline verification.' 1
fi
if ! kga_tamper_app_tree_baseline_ok "$STAGED_APP" "$TAMPER_APP"; then
  record_check tamper_app_copy_baseline failed "$KGA_TAMPER_APP_BASELINE_ERROR" ''
  finish 'tamper_baseline_failed' "$KGA_TAMPER_APP_BASELINE_ERROR" 1
fi
TAMPER_APP_BASELINE_TREE_SHA256="$KGA_TAMPER_APP_BASELINE_TREE_SHA256"
copy_info="$TAMPER_APP/Contents/Info.plist"
copy_bundle="$(/usr/bin/plutil -extract CFBundleIdentifier raw -o - "$copy_info" 2>/dev/null || true)"
if [[ "$copy_bundle" != "$BUNDLE_IDENTIFIER" ]] ||
   ! run_capture "$EVIDENCE_DIR/logs/codesign-tamper-baseline.log" /usr/bin/codesign --verify --deep --strict --verbose=4 "$TAMPER_APP"; then
  record_check tamper_app_copy_baseline failed 'temporary app copy failed bundle/codesign baseline before mutation' logs/codesign-tamper-baseline.log
  finish 'tamper_baseline_failed' 'Temporary app copy failed its pre-mutation codesign baseline.' 1
fi
record_check tamper_app_copy_baseline passed "copied app matched original tree and codesign before mutation: tree_sha256=$TAMPER_APP_BASELINE_TREE_SHA256" logs/codesign-tamper-baseline.log
TAMPER_BINARY="$TAMPER_APP/Contents/MacOS/$BUNDLE_EXECUTABLE"
printf 'tampered-by-issue-184-runner\n' >> "$TAMPER_BINARY"
TAMPER_APP_MUTATED_TREE_SHA256="$(kga_tree_digest "$TAMPER_APP" || true)"
if /usr/bin/codesign --verify --deep --strict --verbose=4 "$TAMPER_APP" \
    > "$EVIDENCE_DIR/logs/codesign-tampered.log" 2>&1; then
  TAMPER_SIGNATURE_REJECTED=0
  record_check tampered_signature failed 'tampered app unexpectedly passed codesign verification' logs/codesign-tampered.log
elif kga_tamper_codesign_rejection_ok "$EVIDENCE_DIR/logs/codesign-tampered.log"; then
  TAMPER_SIGNATURE_REJECTED=1
  record_check tampered_signature passed 'codesign returned a signature-integrity failure for the modified temporary app copy' logs/codesign-tampered.log
else
  TAMPER_SIGNATURE_REJECTED=0
  record_check tampered_signature failed 'codesign failed without a signature-integrity reason' logs/codesign-tampered.log
fi

if (( ! TAMPER_HASH_REJECTED || ! TAMPER_SIGNATURE_REJECTED )); then
  finish 'tamper_rejection_failed' 'At least one temporary-copy tamper check was not rejected.' 1
fi

RUN_START_LOCAL="$(/bin/date '+%Y-%m-%d %H:%M:%S')"
RUN_START_EPOCH="$(/bin/date +%s)"
/bin/mkdir -p "$STAGE/screenshots"
FIRST_SCREENSHOT_STAGE="$STAGE/screenshots/first-open-prompt.png"
FIRST_SCREENSHOT="$EVIDENCE_DIR/screenshots/first-open-prompt.png"
log_command "COMMAND /usr/bin/open -n $STAGED_APP"
set +e
/usr/bin/open -n "$STAGED_APP" > "$EVIDENCE_DIR/logs/first-open.log" 2>&1
OPEN_RC=$?
set -e
log_command "EXIT $OPEN_RC OUTPUT logs/first-open.log"
/bin/sleep 3
if ! capture_screen "$FIRST_SCREENSHOT_STAGE"; then
  record_check first_open_screenshot failed 'screencapture failed while the first-open prompt should be visible' screenshots/first-open-prompt.png
  finish 'native_interaction_failed' 'The required first-open screenshot could not be captured.' 1
fi

if ! answer="$(operator_read 'Was a Gatekeeper/system-security prompt visible in first-open-prompt.png? [y/N]: ')"; then
  record_check operator_checkpoint failed 'no interactive TTY available for prompt observation' screenshots/first-open-prompt.png
  finish 'operator_input_unavailable' 'The first-open prompt requires an interactive operator and screenshot review.' 1
fi
if ! confirm_screenshot "$FIRST_SCREENSHOT_STAGE" 'the first-open screenshot'; then
  record_check first_open_screenshot failed 'operator did not confirm the first-open screenshot contains only approved content' screenshots/first-open-prompt.png
  finish 'screenshot_review_failed' 'The first-open screenshot was not approved for evidence.' 1
fi
/bin/mv "$FIRST_SCREENSHOT_STAGE" "$FIRST_SCREENSHOT"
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
  prompt_text="${prompt_text//$HOME/<home>}"
  prompt_text="${prompt_text//$LOCAL_HOSTNAME/<host>}"
  prompt_text_stage="$STAGE/prompt-text.txt"
  printf '%s\n' "$prompt_text" > "$prompt_text_stage"
  classification=''
  while [[ "$classification" != (blocked|allowed|unexpected) ]]; do
    if ! classification="$(operator_read 'Classify observed first-open behavior [blocked/allowed/unexpected]: ')"; then
      classification='unexpected'
      break
    fi
  done
  OPERATOR_PROMPT_CLASSIFICATION="${classification:-unexpected}"
  SCREENSHOT_FIRST_PROMPT_CONFIRMED=1
  kga_screenshot_confirmation_ok "$SCREENSHOT_FIRST_PROMPT_CONFIRMED" "$FIRST_SCREENSHOT" || finish 'screenshot_review_failed' 'Prompt screenshot confirmation state is invalid.' 1
else
  PROMPT_OBSERVED=0
  OPERATOR_PROMPT_CLASSIFICATION='no_prompt_observed'
  SCREENSHOT_FIRST_PROMPT_CONFIRMED=1
  kga_screenshot_confirmation_ok "$SCREENSHOT_FIRST_PROMPT_CONFIRMED" "$FIRST_SCREENSHOT" || finish 'screenshot_review_failed' 'First-open screenshot confirmation state is invalid.' 1
fi
if ! kga_first_open_classification_matches "$SIGNING_STATUS" "$PROMPT_OBSERVED" "$OPERATOR_PROMPT_CLASSIFICATION"; then
  record_check system_prompt failed "signing=$SIGNING_STATUS observed=$PROMPT_OBSERVED classification=$OPERATOR_PROMPT_CLASSIFICATION" screenshots/first-open-prompt.png
  finish 'gatekeeper_behavior_unexpected' 'First-open behavior did not match the explicit signing-status expectation.' 1
fi
if [[ -n "${prompt_text_stage:-}" && -f "$prompt_text_stage" ]]; then
  /bin/mv "$prompt_text_stage" "$EVIDENCE_DIR/prompt-text.txt"
fi
record_check system_prompt passed "signing=$SIGNING_STATUS observed=$PROMPT_OBSERVED classification=$OPERATOR_PROMPT_CLASSIFICATION" screenshots/first-open-prompt.png

pid_rc=0
if wait_for_app_pid 20 > "$STAGE/pid"; then
  pid_rc=0
else
  pid_rc=$?
fi
if (( pid_rc == 2 )); then
  record_check first_open failed 'lsappinfo process inventory failed or returned ambiguous PIDs' ''
  finish 'native_evidence_incomplete' 'Exact process inventory failed during first open.' 1
fi
if (( pid_rc == 1 )); then
  if ! operator_read 'Kshift is not running. In Finder, explicitly open Kshift with the normal system flow if appropriate, then press Return after the system decision: '; then
    record_check first_open failed 'no interactive TTY available for the explicit-open checkpoint' screenshots/first-open-prompt.png
    finish 'operator_input_unavailable' 'The expected explicit-open checkpoint was unavailable.' 1
  fi
  explicit_screenshot_stage="$STAGE/screenshots/first-open-after-explicit-action.png"
  explicit_screenshot="$EVIDENCE_DIR/screenshots/first-open-after-explicit-action.png"
  if ! capture_screen "$explicit_screenshot_stage"; then
    record_check first_open failed 'could not capture the explicit-action screenshot' ''
    finish 'native_interaction_failed' 'The explicit-action screenshot could not be captured.' 1
  fi
  if ! confirm_screenshot "$explicit_screenshot_stage" 'the explicit-action screenshot'; then
    record_check first_open failed 'operator did not confirm the explicit-action screenshot contains only approved content' screenshots/first-open-after-explicit-action.png
    finish 'screenshot_review_failed' 'The explicit-action screenshot was not approved for evidence.' 1
  fi
  /bin/mv "$explicit_screenshot_stage" "$explicit_screenshot"
  SCREENSHOT_EXPLICIT_ACTION_CONFIRMED=1
  if wait_for_app_pid "$operator_timeout" > "$STAGE/pid"; then
    pid_rc=0
  else
    pid_rc=$?
  fi
fi
if (( pid_rc != 0 )); then
  record_check first_open failed 'Kshift did not launch after the normal system flow' screenshots/first-open-prompt.png
  finish 'native_interaction_failed' 'The app did not launch after the first-open system flow.' 1
fi
FIRST_OPEN_LAUNCHED=1
FIRST_OPEN_PID="$(<"$STAGE/pid")"
LAUNCHED_PID="$FIRST_OPEN_PID"
expected_first_executable="$NATURAL_APP_PATH/Contents/MacOS/$BUNDLE_EXECUTABLE"
if FIRST_OPEN_PROCESS_PATH="$(verify_process_path "$FIRST_OPEN_PID" "$expected_first_executable" "${NATURAL_APP_PATH:t}" "$BUNDLE_EXECUTABLE" 1 first-open)"; then
  safe_first_open_process_path="${FIRST_OPEN_PROCESS_PATH//$HOME/<home>}"
  record_check first_open_process passed "pid=$FIRST_OPEN_PID path=$safe_first_open_process_path" logs/process-first-open.log
  FIRST_OPEN_PROCESS_PATH="$safe_first_open_process_path"
else
  record_check first_open_process failed "pid=$FIRST_OPEN_PID did not correlate to expected app path" logs/process-first-open.log
  finish 'native_evidence_incomplete' 'First-open PID did not correlate to the expected app executable.' 1
fi
record_check first_open passed "pid=$FIRST_OPEN_PID" screenshots/first-open-prompt.png
run_capture "$EVIDENCE_DIR/logs/lsappinfo-first-open.log" /usr/bin/lsappinfo info -only bundleID -only pid "$EXPECTED_BUNDLE_ID" || true
/bin/sleep 2
if capture_window_info first-open "$FIRST_OPEN_PID"; then
  record_check first_open_window passed 'System Events reported at least one Kshift window' logs/window-first-open.log
else
  record_check first_open_window failed 'no accessible Kshift window; grant Automation/Accessibility if macOS requested it' logs/window-first-open.log
  finish 'native_evidence_incomplete' 'First-open window information was not captured.' 1
fi
first_running_stage="$STAGE/screenshots/first-open-running.png"
if ! capture_screen "$first_running_stage"; then
  record_check first_open_running_screenshot failed 'could not capture the running app screenshot' ''
  finish 'native_interaction_failed' 'The running-app screenshot could not be captured.' 1
fi
if ! confirm_screenshot "$first_running_stage" 'the first-open running screenshot'; then
  record_check first_open_running_screenshot failed 'operator did not confirm the running screenshot contains only approved content' screenshots/first-open-running.png
  finish 'screenshot_review_failed' 'The first-open running screenshot was not approved for evidence.' 1
fi
/bin/mv "$first_running_stage" "$EVIDENCE_DIR/screenshots/first-open-running.png"
SCREENSHOT_FIRST_RUNNING_CONFIRMED=1
kga_screenshot_confirmation_ok "$SCREENSHOT_FIRST_RUNNING_CONFIRMED" "$EVIDENCE_DIR/screenshots/first-open-running.png" || finish 'screenshot_review_failed' 'First-open running screenshot confirmation state is invalid.' 1
if quit_app 30; then
  APP_EXITED=1
  LAUNCHED_PID=''
  kga_clean_exit_ok "$APP_EXITED" "$EXIT_METHOD" || finish 'native_interaction_failed' 'First-open exit was not a confirmed clean AppleEvent exit.' 1
  record_check first_open_exit passed 'app exited cleanly via AppleEvent' ''
else
  record_check first_open_exit failed "app did not exit cleanly (method=$EXIT_METHOD)" ''
  finish 'native_interaction_failed' 'First-open app did not exit cleanly; forced termination is not accepted.' 1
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
set +e
/usr/bin/open -n "$INSTALL_PATH" > "$EVIDENCE_DIR/logs/installed-open.log" 2>&1
installed_open_rc=$?
set -e
log_command "EXIT $installed_open_rc OUTPUT logs/installed-open.log"
if (( installed_open_rc != 0 )); then
  record_check installed_launch failed 'open returned nonzero for installed app' logs/installed-open.log
  finish 'native_interaction_failed' 'open failed for the installed app.' 1
fi
pid_rc=0
if wait_for_app_pid 30 > "$STAGE/installed-pid"; then
  pid_rc=0
else
  pid_rc=$?
fi
if (( pid_rc != 0 )); then
  record_check installed_launch failed "installed app process inventory did not resolve a unique PID (rc=$pid_rc)" logs/installed-open.log
  finish 'native_evidence_incomplete' 'Installed-app PID could not be correlated exactly.' 1
fi
INSTALLED_LAUNCHED=1
INSTALLED_PID="$(<"$STAGE/installed-pid")"
LAUNCHED_PID="$INSTALLED_PID"
expected_installed_executable="$INSTALL_PATH/Contents/MacOS/$BUNDLE_EXECUTABLE"
if INSTALLED_PROCESS_PATH="$(verify_process_path "$INSTALLED_PID" "$expected_installed_executable" "${INSTALL_PATH:t}" "$BUNDLE_EXECUTABLE" 0 installed)"; then
  safe_installed_process_path="${INSTALLED_PROCESS_PATH//$HOME/<home>}"
  record_check installed_process passed "pid=$INSTALLED_PID path=$safe_installed_process_path" logs/process-installed.log
  INSTALLED_PROCESS_PATH="$safe_installed_process_path"
else
  record_check installed_process failed "pid=$INSTALLED_PID did not correlate to $expected_installed_executable" logs/process-installed.log
  finish 'native_evidence_incomplete' 'Installed-app PID did not correlate to the exact installed executable path.' 1
fi
record_check installed_launch passed "pid=$INSTALLED_PID" logs/installed-open.log
run_capture "$EVIDENCE_DIR/logs/lsappinfo-installed.log" /usr/bin/lsappinfo info -only bundleID -only pid "$EXPECTED_BUNDLE_ID" || true
/bin/sleep 2
if capture_window_info installed "$INSTALLED_PID"; then
  record_check installed_window passed 'System Events reported at least one installed Kshift window' logs/window-installed.log
else
  record_check installed_window failed 'no accessible installed Kshift window' logs/window-installed.log
  finish 'native_evidence_incomplete' 'Installed-app window information was not captured.' 1
fi
installed_screenshot_stage="$STAGE/screenshots/installed-running.png"
if ! capture_screen "$installed_screenshot_stage"; then
  record_check installed_screenshot failed 'could not capture the installed running screenshot' ''
  finish 'native_interaction_failed' 'The installed running screenshot could not be captured.' 1
fi
if ! confirm_screenshot "$installed_screenshot_stage" 'the installed running screenshot'; then
  record_check installed_screenshot failed 'operator did not confirm the installed screenshot contains only approved content' screenshots/installed-running.png
  finish 'screenshot_review_failed' 'The installed running screenshot was not approved for evidence.' 1
fi
/bin/mv "$installed_screenshot_stage" "$EVIDENCE_DIR/screenshots/installed-running.png"
SCREENSHOT_INSTALLED_CONFIRMED=1
kga_screenshot_confirmation_ok "$SCREENSHOT_INSTALLED_CONFIRMED" "$EVIDENCE_DIR/screenshots/installed-running.png" || finish 'screenshot_review_failed' 'Installed screenshot confirmation state is invalid.' 1
if quit_app 30; then
  APP_EXITED=1
  LAUNCHED_PID=''
  kga_clean_exit_ok "$APP_EXITED" "$EXIT_METHOD" || finish 'native_interaction_failed' 'Installed-app exit was not a confirmed clean AppleEvent exit.' 1
  record_check installed_exit passed 'installed app exited cleanly via AppleEvent' ''
else
  record_check installed_exit failed "installed app did not exit cleanly (method=$EXIT_METHOD)" ''
  finish 'native_interaction_failed' 'Installed app did not exit cleanly; forced termination is not accepted.' 1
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
