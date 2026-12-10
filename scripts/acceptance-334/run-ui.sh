#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
OWNER_TOKEN=acceptance-334-owner
VIEWER_TOKEN=acceptance-334-viewer
OWNER_ID=11111111-1111-4111-8111-111111111111
VIEWER_ID=44444444-4444-4444-8444-444444444444

SERVER_PID=""
GUI_PID=""
GUI_SOURCE_PID=""
SWIFT_PID=""
CHILD_ACCEPTANCE_GUI_PID=""
CHILD_DEFAULT_GUI_PID=""
APP_PROCESS_NAME="${DEBUG_APP_PROCESS_NAME:-Kshift-macOS}"
GUI_PID_POLL_ATTEMPTS="${GUI_PID_POLL_ATTEMPTS:-100}"
GUI_PID_POLL_INTERVAL_SECONDS="${GUI_PID_POLL_INTERVAL_SECONDS:-0.1}"
ACCEPTANCE_SERVER_POLL_INTERVAL_SECONDS=3600
stop_process() {
  local pid="$1"
  [[ -n "$pid" ]] || return 0
  kill "$pid" 2>/dev/null || true
  for _ in {1..50}; do
    kill -0 "$pid" 2>/dev/null || { wait "$pid" 2>/dev/null || true; return 0; }
    sleep 0.1
  done
  kill -9 "$pid" 2>/dev/null || true
  wait "$pid" 2>/dev/null || true
}
debug_app_pid_matches() {
  local pid="${1:-}" command
  [[ -n "$pid" && -n "${BIN:-}" ]] || return 1
  command=$(ps -p "$pid" -o command= 2>/dev/null || true)
  [[ "${command%% *}" == "$BIN" ]]
}
process_is_live() {
  local pid="${1:-}" state
  [[ -n "$pid" ]] || return 1
  state=$(ps -p "$pid" -o stat= 2>/dev/null || true)
  [[ -n "$state" && "$state" != Z* ]]
}
debug_app_pids() {
  local pid
  while read -r pid; do
    if debug_app_pid_matches "$pid"; then
      printf '%s\n' "$pid"
    fi
  done < <(pgrep -x "$APP_PROCESS_NAME" 2>/dev/null || true)
  return 0
}
debug_app_pid_list() {
  debug_app_pids | tr '\n' ' ' | sed 's/ $//'
}
terminate_existing_debug_apps() {
  local pids pid remaining terminated=""
  pids=$(debug_app_pids)
  for pid in $pids; do
    kill "$pid" 2>/dev/null || true
    terminated="$terminated $pid"
  done
  for _ in {1..50}; do
    [[ -z "$(debug_app_pids)" ]] && break
    sleep 0.1
  done
  for pid in $(debug_app_pids); do
    kill -9 "$pid" 2>/dev/null || true
  done
  sleep 0.2
  remaining=$(debug_app_pids | tr '\n' ' ' | sed 's/ $//')
  python3 - "$SCRATCH/gui-preflight.json" "$BIN" "$terminated" "$remaining" <<'PY'
import json,sys
json.dump({'binary':sys.argv[2],'terminated_pids':[int(value) for value in sys.argv[3].split()],'remaining_pids':[int(value) for value in sys.argv[4].split()]},open(sys.argv[1],'w'),indent=2,sort_keys=True)
PY
  [[ -z "$remaining" ]]
}
assert_no_debug_apps_prelaunch() {
  local mode="$1" pids
  pids=$(debug_app_pid_list)
  if [[ -n "$pids" ]]; then
    echo "GUI $mode preflight requires 0 matching Debug App PIDs; found: $pids" >&2
    return 1
  fi
  python3 - "$SCRATCH/gui-preflight.json" "$mode" "$BIN" <<'PY'
import json, sys
from datetime import datetime, timezone

path, mode, binary = sys.argv[1:]
try:
    value = json.load(open(path))
except Exception:
    value = {}
phases = value.setdefault("phases", {})
phases[mode] = {
    "before_launch_pids": [],
    "binary": binary,
    "checked_at": datetime.now(timezone.utc).isoformat(),
    "passed": True,
}
json.dump(value, open(path, "w"), indent=2, sort_keys=True)
PY
}
record_gui_pid() {
  local source_pid="$1" mode="$2" launch_method="${3:-direct-exec}" adopted_pid="" command="" attempts=0
  local source_exited=false observed="" candidate_count=0 start_ns end_ns elapsed_ms=0 error=""
  start_ns=$(python3 -c 'import time; print(time.time_ns())')
  while (( attempts < GUI_PID_POLL_ATTEMPTS )); do
    attempts=$((attempts + 1))
    observed=$(debug_app_pid_list)
    if debug_app_pid_matches "$source_pid"; then
      adopted_pid="$source_pid"
      break
    fi
    if ! process_is_live "$source_pid"; then
      source_exited=true
      candidate_count=$(printf '%s\n' "$observed" | wc -w | tr -d ' ')
      if (( candidate_count == 1 )); then
        adopted_pid=$(printf '%s\n' "$observed" | awk '{print $1; exit}')
        break
      fi
      if (( candidate_count > 1 )); then
        error="source PID exited and multiple new matching Debug App PIDs appeared: $observed"
        break
      fi
    fi
    sleep "$GUI_PID_POLL_INTERVAL_SECONDS"
  done
  if [[ -z "$adopted_pid" && -z "$error" ]]; then
    if [[ -n "$observed" ]]; then
      error="source PID remained ambiguous while matching Debug App PIDs appeared: $observed"
    else
      error="no matching Debug App PID appeared within ${GUI_PID_POLL_ATTEMPTS} attempts"
    fi
  fi
  if [[ -n "$adopted_pid" ]] && ! debug_app_pid_matches "$adopted_pid"; then
    error="adopted PID $adopted_pid does not match exact binary $BIN"
    adopted_pid=""
  fi
  end_ns=$(python3 -c 'import time; print(time.time_ns())')
  elapsed_ms=$(( (end_ns - start_ns) / 1000000 ))
  command=$(ps -p "${adopted_pid:-$source_pid}" -o command= 2>/dev/null || true)
  python3 - "$SCRATCH/gui-pid-$mode.json" "$source_pid" "$adopted_pid" "$BIN" "$mode" \
    "$command" "$elapsed_ms" "$attempts" "$source_exited" "$observed" "$error" "$launch_method" <<'PY'
import json, sys

path, source_pid, adopted_pid, binary, mode, command, elapsed_ms, attempts, source_exited, observed, error, launch_method = sys.argv[1:]
json.dump({
    "adopted_pid": int(adopted_pid) if adopted_pid else None,
    "attempts": int(attempts),
    "binary": binary,
    "command": command,
    "elapsed_ms": int(elapsed_ms),
    "mode": mode,
    "launch_method": launch_method,
    "observed_matching_pids": [int(value) for value in observed.split()],
    "source_exited": source_exited == "true",
    "source_pid": int(source_pid),
    "status": "pass" if adopted_pid else "fail",
    "error": error or None,
}, open(path, "w"), indent=2, sort_keys=True)
PY
  if [[ -n "$error" ]]; then
    echo "GUI $mode PID binding failed: $error" >&2
    return 1
  fi
  GUI_PID="$adopted_pid"
  if [[ "$source_exited" == true ]]; then
    wait "$source_pid" 2>/dev/null || true
  fi
}
launch_debug_app_via_launchservices() {
  local mode="$1" log="$2" assignment
  shift 2
  local run_activation=true
  if [[ "${1:-}" == "--skip-activation" ]]; then
    run_activation=false
    shift
  fi
  local env_args=()
  for assignment in "$@"; do
    env_args+=(--env "$assignment")
  done
  : >"$log"
  env -u KSHIFT_ACCEPTANCE_MODE -u KSHIFT_PIPELINE_FIXTURE_PATH -u KSHIFT_PIPELINE_FIXTURE_JSON \
    open -n "$APP" --stdout "$log" --stderr "$log" "${env_args[@]}" --args &
  GUI_SOURCE_PID=$!
  GUI_PID=$GUI_SOURCE_PID
  record_gui_pid "$GUI_SOURCE_PID" "$mode" "open -n LaunchServices"
  GUI_SOURCE_PID=""
  if [[ "$run_activation" == true ]]; then
    activate_bound_gui "$mode"
  fi
}
activate_bound_gui() {
  local mode="$1" pids
  open -a "$APP"
  for _ in {1..20}; do
    sleep 0.1
    pids=$(debug_app_pid_list)
    if [[ "$pids" != "$GUI_PID" ]]; then
      echo "GUI $mode activation changed the bound Debug App PID set; expected $GUI_PID, found: ${pids:-none}" >&2
      return 1
    fi
  done
  python3 - "$SCRATCH/gui-pid-$mode.json" <<'PY'
import json, sys
path = sys.argv[1]
value = json.load(open(path))
value["activation_bound"] = True
value["activation_method"] = "open -a LaunchServices"
json.dump(value, open(path, "w"), indent=2, sort_keys=True)
PY
}
stop_gui_pid() {
  local pid="${1:-}" leftover
  if debug_app_pid_matches "$pid"; then
    stop_process "$pid"
  fi
  for leftover in $(debug_app_pids); do
    stop_process "$leftover"
  done
}
cleanup() {
  [[ -n "$SWIFT_PID" ]] && kill -CONT "$SWIFT_PID" 2>/dev/null || true
  stop_process "$SWIFT_PID"; SWIFT_PID=""
  stop_gui_pid "$GUI_PID"; GUI_PID=""
  if [[ -n "$GUI_SOURCE_PID" ]] && process_is_live "$GUI_SOURCE_PID"; then
    stop_process "$GUI_SOURCE_PID"
  fi
  GUI_SOURCE_PID=""
  stop_process "$SERVER_PID"; SERVER_PID=""
}

run_gui_pid_self_test() {
  (
    set -euo pipefail
    local tmp source_pid rc
    tmp=$(mktemp -d "${TMPDIR:-/tmp}/kshift-ui-pid-selftest.XXXXXX")
    tmp=$(cd "$tmp" && pwd -P)
    selftest_cleanup() {
      APP_PROCESS_NAME=KshiftUIProbe
      APP="$tmp/KshiftUIProbe.app"
      BIN="$APP/Contents/MacOS/KshiftUIProbe"
      for pid in $(debug_app_pids); do
        stop_process "$pid"
      done
      [[ -n "${source_pid:-}" ]] && process_is_live "$source_pid" && stop_process "$source_pid" || true
      rm -rf -- "$tmp"
    }
    trap selftest_cleanup EXIT
    APP="$tmp/KshiftUIProbe.app"
    BIN="$APP/Contents/MacOS/KshiftUIProbe"
    SELFTEST_BUNDLE_ID="com.kshift.acceptance.selftest.$(uuidgen | tr '[:upper:]' '[:lower:]')"
    mkdir -p "$APP/Contents/MacOS"
    cat >"$tmp/KshiftUIProbe.c" <<'C'
#include <stdio.h>
#include <stdlib.h>
#include <signal.h>
#include <unistd.h>
static volatile sig_atomic_t stop = 0;
static void handle_term(int signal_number) {
  (void)signal_number;
  stop = 1;
}
int main(void) {
  const char *out = getenv("KSHIFT_SELFTEST_OUT");
  const char *value = getenv("KSHIFT_SELFTEST_VALUE");
  signal(SIGTERM, handle_term);
  if (out && value) {
    FILE *file = fopen(out, "w");
    if (file) {
      fprintf(file, "%s\n", value);
      fclose(file);
    }
  }
  while (!stop) {
    sleep(1);
  }
  return 0;
}
C
    cc -O0 -o "$BIN" "$tmp/KshiftUIProbe.c"
    cat >"$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleExecutable</key><string>KshiftUIProbe</string>
<key>CFBundleIdentifier</key><string>$SELFTEST_BUNDLE_ID</string>
<key>CFBundleName</key><string>Kshift UI Probe</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>LSUIElement</key><string>false</string>
</dict></plist>
PLIST
    SCRATCH="$tmp"
    APP_PROCESS_NAME=KshiftUIProbe
    GUI_PID_POLL_ATTEMPTS=100
    GUI_PID_POLL_INTERVAL_SECONDS=0.01

    assert_no_debug_apps_prelaunch direct
    "$BIN" &
    source_pid=$!
    GUI_PID="$source_pid"
    GUI_SOURCE_PID="$source_pid"
    record_gui_pid "$source_pid" direct
    python3 - "$SCRATCH/gui-pid-direct.json" "$BIN" <<'PY'
import json, sys
value = json.load(open(sys.argv[1]))
assert value["status"] == "pass"
assert value["source_pid"] == value["adopted_pid"]
assert value["command"].startswith(sys.argv[2])
assert value["elapsed_ms"] >= 0 and value["attempts"] >= 1
PY
    stop_gui_pid "$GUI_PID"
    GUI_PID=""
    GUI_SOURCE_PID=""

    assert_no_debug_apps_prelaunch launchservices
    launch_debug_app_via_launchservices launchservices "$tmp/launchservices.log" --skip-activation \
      "KSHIFT_SELFTEST_OUT=$tmp/launchservices-env.txt" \
      "KSHIFT_SELFTEST_VALUE=launchservices-ok"
    for _ in {1..500}; do
      [[ -s "$tmp/launchservices-env.txt" ]] && break
      sleep 0.01
    done
    grep -Fx 'launchservices-ok' "$tmp/launchservices-env.txt" >/dev/null
    source_pid=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["source_pid"])' "$SCRATCH/gui-pid-launchservices.json")
    python3 - "$SCRATCH/gui-pid-launchservices.json" "$source_pid" <<'PY'
import json, sys
value = json.load(open(sys.argv[1]))
assert value["status"] == "pass"
assert value["source_exited"] is True
assert value["adopted_pid"] != int(sys.argv[2])
PY
    set +e
    KSHIFT_AX_WINDOW_TIMEOUT_SECONDS=1 KSHIFT_AX_OPENER_TIMEOUT_SECONDS=1 \
      swift "$ROOT/scripts/audit-pipeline-accessibility.swift" "$GUI_PID" "$tmp/windowless.json" \
      project anchor >"$tmp/windowless.log" 2>&1
    rc=$?
    set -e
    [[ "$rc" -ne 0 ]]
    grep -F 'application exposed no AXWindow' "$tmp/windowless.log" >/dev/null
    python3 - "$tmp/windowless.json" <<'PY'
import json, sys
value = json.load(open(sys.argv[1]))
assert "application exposed no AXWindow" in value.get("error", "")
PY
    stop_gui_pid "$GUI_PID"
    GUI_PID=""
    GUI_SOURCE_PID=""

    assert_no_debug_apps_prelaunch handoff
    python3 - "$BIN" <<'PY' &
import subprocess, sys, time
subprocess.Popen([sys.argv[1]], close_fds=True)
time.sleep(0.10)
PY
    source_pid=$!
    GUI_PID="$source_pid"
    GUI_SOURCE_PID="$source_pid"
    record_gui_pid "$source_pid" handoff
    python3 - "$SCRATCH/gui-pid-handoff.json" "$source_pid" <<'PY'
import json, sys
value = json.load(open(sys.argv[1]))
assert value["status"] == "pass"
assert value["source_exited"] is True
assert value["adopted_pid"] != int(sys.argv[2])
assert value["elapsed_ms"] >= 0 and value["attempts"] >= 1
PY
    stop_gui_pid "$GUI_PID"
    GUI_PID=""
    GUI_SOURCE_PID=""

    assert_no_debug_apps_prelaunch multiple
    python3 - "$BIN" <<'PY' &
import subprocess, sys, time
subprocess.Popen([sys.argv[1]], close_fds=True)
subprocess.Popen([sys.argv[1]], close_fds=True)
time.sleep(1.0)
PY
    source_pid=$!
    GUI_PID="$source_pid"
    set +e
    record_gui_pid "$source_pid" multiple >/dev/null 2>"$tmp/multiple.stderr"
    rc=$?
    set -e
    [[ "$rc" -ne 0 ]]
    python3 - "$SCRATCH/gui-pid-multiple.json" <<'PY'
import json, sys
value = json.load(open(sys.argv[1]))
assert value["status"] == "fail"
assert value["adopted_pid"] is None
assert "multiple" in value["error"], value
PY
    stop_gui_pid "$GUI_PID"
    GUI_PID=""
    GUI_SOURCE_PID=""

    assert_no_debug_apps_prelaunch zero
    GUI_PID_POLL_ATTEMPTS=5
    GUI_PID_POLL_INTERVAL_SECONDS=0.01
    python3 -c 'raise SystemExit(0)' &
    source_pid=$!
    GUI_PID="$source_pid"
    set +e
    record_gui_pid "$source_pid" zero >/dev/null 2>"$tmp/zero.stderr"
    rc=$?
    set -e
    [[ "$rc" -ne 0 ]]
    python3 - "$SCRATCH/gui-pid-zero.json" <<'PY'
import json, sys
value = json.load(open(sys.argv[1]))
assert value["status"] == "fail"
assert value["adopted_pid"] is None
assert "no matching" in value["error"]
PY
    GUI_PID=""
    GUI_SOURCE_PID=""

    "$BIN" &
    source_pid=$!
    for _ in {1..100}; do
      [[ -n "$(debug_app_pid_list)" ]] && break
      sleep 0.01
    done
    set +e
    assert_no_debug_apps_prelaunch occupied >/dev/null 2>"$tmp/occupied.stderr"
    rc=$?
    set -e
    [[ "$rc" -ne 0 ]]
    stop_process "$source_pid"
    source_pid=""
    printf '%s\n' 'run-ui.sh PID binding self-test: PASS'
  )
}

if [[ "${1:-}" == "--self-test" ]]; then
  run_gui_pid_self_test
  exit 0
fi

EVIDENCE="${KSHIFT_ACCEPTANCE_334_EVIDENCE:?}"
SCRATCH="${KSHIFT_ACCEPTANCE_334_SCRATCH:?}"
: "${KSHIFT_DATABASE_URL:?}"
: "${GRPC_PORT:?}"
: "${WEBHOOK_PORT:?}"
: "${KEK:?}"
: "${KSHIFT_ACCEPTANCE_PROJECT_ID:?}"
: "${KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID:?}"
ENDPOINT="https://localhost:$GRPC_PORT"
trap cleanup EXIT INT TERM

if (( ACCEPTANCE_SERVER_POLL_INTERVAL_SECONDS < 3600 )); then
  echo "acceptance UI server requires at least 3600s polling/reconcile" >&2
  exit 1
fi
python3 - "$SCRATCH/server-polling.json" "$ACCEPTANCE_SERVER_POLL_INTERVAL_SECONDS" <<'PY'
import json, sys
path, interval = sys.argv[1:]
try:
    value = json.load(open(path))
except Exception:
    value = {"schema": "kshift.acceptance-334.server-polling.v1", "servers": {}}
value["servers"]["ui"] = {
    "poll_interval_seconds": int(interval),
    "reconcile_interval_seconds": int(interval),
}
json.dump(value, open(path, "w"), indent=2, sort_keys=True)
PY

KSHIFT_DATABASE_URL="$KSHIFT_DATABASE_URL" \
KSHIFT_BIND_ADDR="127.0.0.1:$GRPC_PORT" \
KSHIFT_TLS_CERT_PATH="$ROOT/fixtures/tls/server.pem" \
KSHIFT_TLS_KEY_PATH="$ROOT/fixtures/tls/server-key.pem" \
KSHIFT_AUTH_FILE="$SCRATCH/auth.json" \
KSHIFT_GITHUB_ENABLED=true \
KSHIFT_GITHUB_WRITE_ENABLED=false \
KSHIFT_GITHUB_WEBHOOK_RELAY_ENABLED=true \
KSHIFT_GITHUB_WEBHOOK_BIND_ADDR="127.0.0.1:$WEBHOOK_PORT" \
KSHIFT_GITHUB_SECRET_KEK_FILE="$KEK" \
  KSHIFT_GITHUB_POLL_INTERVAL_SECONDS="$ACCEPTANCE_SERVER_POLL_INTERVAL_SECONDS" \
  KSHIFT_GITHUB_RECONCILE_INTERVAL_SECONDS="$ACCEPTANCE_SERVER_POLL_INTERVAL_SECONDS" \
KSHIFT_GITHUB_FRESHNESS_BUDGET_SECONDS=900 \
RUST_LOG="kshift_server=info" \
  "$ROOT/target/debug/kshift-server" serve >"$SCRATCH/server-ui.log" 2>&1 &
SERVER_PID=$!
for _ in {1..120}; do
  nc -z 127.0.0.1 "$GRPC_PORT" >/dev/null 2>&1 && nc -z 127.0.0.1 "$WEBHOOK_PORT" >/dev/null 2>&1 && break
  sleep 0.25
done
nc -z 127.0.0.1 "$GRPC_PORT" >/dev/null
nc -z 127.0.0.1 "$WEBHOOK_PORT" >/dev/null

psql "$KSHIFT_DATABASE_URL" -v ON_ERROR_STOP=1 -q -c "INSERT INTO kshift.project_member(project_id,user_id,role,created_at,updated_at) VALUES('$KSHIFT_ACCEPTANCE_PROJECT_ID','$VIEWER_ID','viewer',now(),now()) ON CONFLICT DO NOTHING"

./scripts/build-ffi.sh macos >"$SCRATCH/build-ffi-ui.log" 2>&1
swift test --filter DeliveryPipelineTests.testAcceptanceIdentityAccessibilityIsOptInOnly \
  >"$SCRATCH/swift-identity-mode.log" 2>&1
xcodebuild -project Kshift.xcodeproj -scheme Kshift-macOS -configuration Debug \
  -destination "platform=macOS" -derivedDataPath "$ROOT/build/DerivedData" build \
  >"$SCRATCH/macos-build-ui.log" 2>&1
APP="$ROOT/build/DerivedData/Build/Products/Debug/Kshift-macOS.app"
BIN="$APP/Contents/MacOS/Kshift-macOS"
terminate_existing_debug_apps
assert_no_debug_apps_prelaunch acceptance

ACCEPTANCE_APP_ENV=(
  "KSHIFT_ENDPOINT=$ENDPOINT"
  "KSHIFT_CA_PATH=$ROOT/fixtures/tls/ca.pem"
  "KSHIFT_TLS_DOMAIN=localhost"
  "KSHIFT_TOKEN=$OWNER_TOKEN"
  "KSHIFT_ACTOR_ID=$OWNER_ID"
  "KSHIFT_DEMO_MODE=0"
  "KSHIFT_USE_FFI=1"
  "KSHIFT_ACCEPTANCE_MODE=1"
  "KSHIFT_INITIAL_VIEW_MODE=work_list"
  "KSHIFT_RESET_PLANNER_VIEW_STATE=1"
  "KSHIFT_UI_TEST_DEFAULTS_SUITE=kshift.acceptance334.$(date +%s)"
  "KSHIFT_WORK_LIST_INITIAL_ITEM=$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID"
)
launch_debug_app_via_launchservices acceptance "$SCRATCH/macos-app.log" "${ACCEPTANCE_APP_ENV[@]}"
kill -0 "$GUI_PID"

swift "$ROOT/scripts/audit-pipeline-accessibility.swift" "$GUI_PID" "$SCRATCH/pipeline-ax-live.json" \
  "$KSHIFT_ACCEPTANCE_PROJECT_ID" "$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID" \
  >"$SCRATCH/pipeline-ax-live.log" 2>&1
swiftc "$ROOT/scripts/acceptance-334/capture-macos-window.swift" -o "$SCRATCH/capture-window"
"$SCRATCH/capture-window" "$GUI_PID" "$SCRATCH/pipeline-regular.png" 1280 800 >"$SCRATCH/capture-regular.json"
"$SCRATCH/capture-window" "$GUI_PID" "$SCRATCH/pipeline-narrow.png" 860 580 >"$SCRATCH/capture-narrow.json"
python3 - "$SCRATCH/capture-regular.json" "$SCRATCH/capture-narrow.json" "$SCRATCH/screenshots.json" "$KSHIFT_ACCEPTANCE_334_RUN_ID" \
  >"$SCRATCH/screenshots.json" <<'PY'
import json,sys
print(json.dumps({
  'run_id':sys.argv[4],
  'regular':json.load(open(sys.argv[1])),
  'narrow':json.load(open(sys.argv[2])),
  'targets': {
    'regular_outer_window': {'width':1280,'height':800},
    'narrow_outer_window': {'width':940,'height':660},
    'narrow_pipeline_sheet_min': {'width':860,'height':580},
    'narrow_reason':'The App root enforces a 940x620 content minimum; the actual narrow AX window includes a 40pt title bar (940x660), and the production pipeline sheet enforces 860x580.'
  }
},indent=2))
PY
printf '%s\n' "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":\"get_delivery_pipeline\",\"arguments\":{\"project_id\":\"$KSHIFT_ACCEPTANCE_PROJECT_ID\",\"anchor_object_id\":\"$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID\"}}}" | \
  env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
  "$ROOT/target/debug/kshift-mcp" >"$SCRATCH/mcp-response.json"
python3 "$ROOT/scripts/compare_pipeline_ui_mcp_parity.py" \
  "$SCRATCH/pipeline-ax-live.json" "$SCRATCH/mcp-response.json" "$SCRATCH/ui-mcp-parity.json"
CHILD_ACCEPTANCE_GUI_PID="$GUI_PID"
stop_gui_pid "$GUI_PID"; GUI_PID=""
assert_no_debug_apps_prelaunch default

# A second real Debug App run leaves KSHIFT_ACCEPTANCE_MODE unset. This proves the
# default visible/AX behavior is unchanged while still using live FFI/TLS/Postgres.
DEFAULT_APP_ENV=(
  "KSHIFT_ENDPOINT=$ENDPOINT"
  "KSHIFT_CA_PATH=$ROOT/fixtures/tls/ca.pem"
  "KSHIFT_TLS_DOMAIN=localhost"
  "KSHIFT_TOKEN=$OWNER_TOKEN"
  "KSHIFT_ACTOR_ID=$OWNER_ID"
  "KSHIFT_DEMO_MODE=0"
  "KSHIFT_USE_FFI=1"
  "KSHIFT_INITIAL_VIEW_MODE=work_list"
  "KSHIFT_RESET_PLANNER_VIEW_STATE=1"
  "KSHIFT_UI_TEST_DEFAULTS_SUITE=kshift.acceptance334.default.$(date +%s)"
  "KSHIFT_WORK_LIST_INITIAL_ITEM=$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID"
)
launch_debug_app_via_launchservices default "$SCRATCH/macos-app-default.log" "${DEFAULT_APP_ENV[@]}"
kill -0 "$GUI_PID"
swift "$ROOT/scripts/audit-pipeline-accessibility.swift" "$GUI_PID" "$SCRATCH/pipeline-ax-default.json" \
  "$KSHIFT_ACCEPTANCE_PROJECT_ID" "$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID" --default-mode \
  >"$SCRATCH/pipeline-ax-default.log" 2>&1
"$SCRATCH/capture-window" "$GUI_PID" "$SCRATCH/default-pipeline.png" 1280 800 >"$SCRATCH/capture-default.json"
python3 - "$SCRATCH/pipeline-ax-default.json" "$SCRATCH/capture-default.json" "$SCRATCH/default-app-evidence.json" "$KSHIFT_ACCEPTANCE_334_RUN_ID" "$SCRATCH/pipeline-ax-live.json" <<'PY'
import json,sys
ax=json.load(open(sys.argv[1])); capture=json.load(open(sys.argv[2]))
acceptance=json.load(open(sys.argv[5]))
stable_tokens = ['统一交付工单流水线', '字段裁决矩阵', '重新检测', '关闭流水线', '有效阶段', '有效节点', 'facts revision']
default_text = '\n'.join(str(value) for value in (ax.get('visible_texts') or [])).casefold()
acceptance_text = '\n'.join(str(value) for value in (acceptance.get('visible_texts') or [])).casefold()
payload={
  'run_id': sys.argv[4],
  'acceptance_mode_unset': True,
  'demo_mode': 0,
  'use_ffi': 1,
  'pipeline_fixture_env_unset': True,
  'acceptance_identifier_present': ax.get('acceptance_identifier_present'),
  'visible_text_comparison': {
    'same': all(token.casefold() in default_text and token.casefold() in acceptance_text for token in stable_tokens),
    'stable_tokens': {token: token.casefold() in default_text and token.casefold() in acceptance_text for token in stable_tokens},
    'excluded': 'acceptance-only technical identity, optional footer text, platform menus, and window-management differences',
  },
  'ax': ax,
  'screenshot': capture,
}
with open(sys.argv[3],'w') as handle: json.dump(payload,handle,indent=2,sort_keys=True)
PY
CHILD_DEFAULT_GUI_PID="$GUI_PID"
stop_gui_pid "$GUI_PID"; GUI_PID=""

mkdir -p "$ROOT/target/debug"
ln -sf ../../.build/ffi/macos/libkshift_ffi.a "$ROOT/target/debug/libkshift_ffi.a" 2>/dev/null || true
READY="$SCRATCH/ui-live-ready"
REVOKE="$SCRATCH/ui-live-revoke"
DONE="$SCRATCH/ui-live-done"
env \
  KSHIFT_ENDPOINT="$ENDPOINT" \
  KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" \
  KSHIFT_TLS_DOMAIN=localhost \
  KSHIFT_TOKEN="$VIEWER_TOKEN" \
  KSHIFT_ACTOR_ID="$VIEWER_ID" \
  KSHIFT_DEMO_MODE=0 \
  KSHIFT_USE_FFI=1 \
  KSHIFT_FFI_PATH="$ROOT/.build/ffi/macos/libkshift_ffi.a" \
  KSHIFT_PIPELINE_LIVE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" \
  KSHIFT_PIPELINE_LIVE_ANCHOR_ID="$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID" \
  KSHIFT_PIPELINE_LIVE_READY_FILE="$READY" \
  KSHIFT_PIPELINE_LIVE_REVOKE_FILE="$REVOKE" \
  KSHIFT_PIPELINE_LIVE_DONE_FILE="$DONE" \
  KSHIFT_PIPELINE_LIVE_ERROR_PNG="$SCRATCH/pipeline-permission-denied-live.png" \
  KSHIFT_PIPELINE_LIVE_SNAPSHOT_JSON="$SCRATCH/ui-snapshot.json" \
  swift test --filter DeliveryPipelineLiveTests >"$SCRATCH/swift-live.log" 2>&1 &
SWIFT_PID=$!
for _ in {1..900}; do
  [[ -f "$READY" ]] && break
  if ! kill -0 "$SWIFT_PID" 2>/dev/null; then cat "$SCRATCH/swift-live.log" >&2; exit 1; fi
  sleep 0.2
done
[[ -f "$READY" ]]

psql "$KSHIFT_DATABASE_URL" -v ON_ERROR_STOP=1 -q -c "DELETE FROM kshift.project_member WHERE project_id='$KSHIFT_ACCEPTANCE_PROJECT_ID' AND user_id='$VIEWER_ID'"
printf 'revoked\n' >"$REVOKE"
for _ in {1..300}; do
  [[ -f "$DONE" ]] && break
  if ! kill -0 "$SWIFT_PID" 2>/dev/null; then break; fi
  sleep 0.2
done
if [[ ! -f "$DONE" ]]; then
  cat "$SCRATCH/swift-live.log" >&2 || true
  stop_process "$SWIFT_PID"
  SWIFT_PID=""
  exit 1
fi
CHILD_SWIFT_PID="$SWIFT_PID"
for _ in {1..300}; do
  kill -0 "$SWIFT_PID" 2>/dev/null || break
  sleep 0.2
done
if kill -0 "$SWIFT_PID" 2>/dev/null; then
  cat "$SCRATCH/swift-live.log" >&2 || true
  stop_process "$SWIFT_PID"
  SWIFT_PID=""
  exit 1
fi
set +e
wait "$SWIFT_PID"
SWIFT_RC=$?
set -e
SWIFT_PID=""
[[ "$SWIFT_RC" == 0 ]] || exit "$SWIFT_RC"
[[ -f "$DONE" && -s "$SCRATCH/pipeline-permission-denied-live.png" ]]

cp "$SCRATCH/pipeline-ax-live.json" "$SCRATCH/pipeline-ax-live.log" \
  "$SCRATCH/pipeline-regular.png" "$SCRATCH/pipeline-narrow.png" \
  "$SCRATCH/capture-regular.json" "$SCRATCH/capture-narrow.json" \
  "$SCRATCH/screenshots.json" "$SCRATCH/ui-snapshot.json" "$SCRATCH/mcp-response.json" \
  "$SCRATCH/ui-mcp-parity.json" "$SCRATCH/pipeline-permission-denied-live.png" \
  "$SCRATCH/pipeline-ax-default.json" "$SCRATCH/pipeline-ax-default.log" \
  "$SCRATCH/default-pipeline.png" "$SCRATCH/capture-default.json" "$SCRATCH/default-app-evidence.json" \
  "$SCRATCH/gui-preflight.json" "$SCRATCH/gui-pid-acceptance.json" "$SCRATCH/gui-pid-default.json" \
  "$SCRATCH/macos-app.log" "$SCRATCH/macos-app-default.log" "$SCRATCH/macos-build-ui.log" "$SCRATCH/build-ffi-ui.log" "$SCRATCH/swift-identity-mode.log" \
  "$SCRATCH/swift-live.log" "$EVIDENCE/"
CHILD_SERVER_PID="$SERVER_PID"
CHILD_SWIFT_PID="${CHILD_SWIFT_PID:-}"
stop_process "$SERVER_PID"; SERVER_PID=""
python3 - "$SCRATCH/ui-process-cleanup.json" "$CHILD_SERVER_PID" "$CHILD_ACCEPTANCE_GUI_PID" "$CHILD_DEFAULT_GUI_PID" "$CHILD_SWIFT_PID" <<'PY'
import json,sys
def alive(pid):
  return bool(pid) and __import__('subprocess').run(['kill','-0',str(pid)],stdout=__import__('subprocess').DEVNULL,stderr=__import__('subprocess').DEVNULL).returncode == 0
server_pid, acceptance_gui_pid, default_gui_pid, swift_pid = sys.argv[2:]
with open(sys.argv[1],'w') as handle:
    json.dump({
        'child_server_pid': server_pid,
        'acceptance_gui_pid': acceptance_gui_pid,
        'default_gui_pid': default_gui_pid,
        'swift_test_pid': swift_pid,
        'child_server_alive': alive(server_pid),
        'acceptance_gui_alive': alive(acceptance_gui_pid),
        'default_gui_alive': alive(default_gui_pid),
        'swift_test_alive': alive(swift_pid),
        'checked_pids': [server_pid, acceptance_gui_pid, default_gui_pid, swift_pid],
    },handle,indent=2,sort_keys=True)
PY
cp "$SCRATCH/ui-process-cleanup.json" "$EVIDENCE/"
printf 'acceptance_334_ui=PASS\n'
