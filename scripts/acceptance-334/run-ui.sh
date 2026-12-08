#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
EVIDENCE="${KSHIFT_ACCEPTANCE_334_EVIDENCE:?}"
SCRATCH="${KSHIFT_ACCEPTANCE_334_SCRATCH:?}"
: "${KSHIFT_DATABASE_URL:?}"
: "${GRPC_PORT:?}"
: "${WEBHOOK_PORT:?}"
: "${KEK:?}"
: "${KSHIFT_ACCEPTANCE_PROJECT_ID:?}"
: "${KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID:?}"
OWNER_TOKEN=acceptance-334-owner
VIEWER_TOKEN=acceptance-334-viewer
OWNER_ID=11111111-1111-4111-8111-111111111111
VIEWER_ID=44444444-4444-4444-8444-444444444444
ENDPOINT="https://localhost:$GRPC_PORT"

SERVER_PID=""
GUI_PID=""
SWIFT_PID=""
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
debug_app_pids() {
  local pid command
  while read -r pid; do
    if debug_app_pid_matches "$pid"; then
      printf '%s\n' "$pid"
    fi
  done < <(pgrep -x Kshift-macOS 2>/dev/null || true)
  return 0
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
record_gui_pid() {
  local pid="$1" mode="$2"
  debug_app_pid_matches "$pid" || { echo "launched GUI PID $pid does not match $BIN" >&2; return 1; }
  python3 - "$SCRATCH/gui-pid-$mode.json" "$pid" "$BIN" "$mode" <<'PY'
import json,sys
json.dump({'pid':int(sys.argv[2]),'binary':sys.argv[3],'mode':sys.argv[4]},open(sys.argv[1],'w'),indent=2,sort_keys=True)
PY
}
stop_gui_pid() {
  local pid="${1:-}"
  if debug_app_pid_matches "$pid"; then
    stop_process "$pid"
  fi
}
cleanup() {
  [[ -n "$SWIFT_PID" ]] && kill -CONT "$SWIFT_PID" 2>/dev/null || true
  stop_process "$SWIFT_PID"; SWIFT_PID=""
  stop_gui_pid "$GUI_PID"; GUI_PID=""
  stop_process "$SERVER_PID"; SERVER_PID=""
}
trap cleanup EXIT INT TERM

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
  KSHIFT_GITHUB_POLL_INTERVAL_SECONDS=3600 \
  KSHIFT_GITHUB_RECONCILE_INTERVAL_SECONDS=3600 \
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

env -u KSHIFT_PIPELINE_FIXTURE_PATH -u KSHIFT_PIPELINE_FIXTURE_JSON \
  KSHIFT_ENDPOINT="$ENDPOINT" \
  KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" \
  KSHIFT_TLS_DOMAIN=localhost \
  KSHIFT_TOKEN="$OWNER_TOKEN" \
  KSHIFT_ACTOR_ID="$OWNER_ID" \
  KSHIFT_DEMO_MODE=0 \
  KSHIFT_USE_FFI=1 \
  KSHIFT_ACCEPTANCE_MODE=1 \
  KSHIFT_INITIAL_VIEW_MODE=work_list \
  KSHIFT_RESET_PLANNER_VIEW_STATE=1 \
  KSHIFT_UI_TEST_DEFAULTS_SUITE="kshift.acceptance334.$(date +%s)" \
  KSHIFT_WORK_LIST_INITIAL_ITEM="$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID" \
  "$BIN" >"$SCRATCH/macos-app.log" 2>&1 &
GUI_PID=$!
record_gui_pid "$GUI_PID" acceptance
osascript -e 'tell application "Kshift Dev" to activate' >/dev/null 2>&1 || true
for _ in {1..100}; do
  if ! kill -0 "$GUI_PID" 2>/dev/null; then
    cat "$SCRATCH/macos-app.log" >&2
    exit 1
  fi
  [[ -d "$APP" ]] && break
  sleep 0.1
done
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
    'narrow_outer_window': {'width':940,'height':620},
    'narrow_pipeline_sheet_min': {'width':860,'height':580},
    'narrow_reason':'The App root enforces a 940x620 minimum; the production pipeline sheet enforces 860x580.'
  }
},indent=2))
PY
printf '%s\n' "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":\"get_delivery_pipeline\",\"arguments\":{\"project_id\":\"$KSHIFT_ACCEPTANCE_PROJECT_ID\",\"anchor_object_id\":\"$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID\"}}}" | \
  env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
  "$ROOT/target/debug/kshift-mcp" >"$SCRATCH/mcp-response.json"
python3 "$ROOT/scripts/compare_pipeline_ui_mcp_parity.py" \
  "$SCRATCH/pipeline-ax-live.json" "$SCRATCH/mcp-response.json" "$SCRATCH/ui-mcp-parity.json"
stop_gui_pid "$GUI_PID"; GUI_PID=""

# A second real Debug App run leaves KSHIFT_ACCEPTANCE_MODE unset. This proves the
# default visible/AX behavior is unchanged while still using live FFI/TLS/Postgres.
env -u KSHIFT_ACCEPTANCE_MODE -u KSHIFT_PIPELINE_FIXTURE_PATH -u KSHIFT_PIPELINE_FIXTURE_JSON \
  KSHIFT_ENDPOINT="$ENDPOINT" \
  KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" \
  KSHIFT_TLS_DOMAIN=localhost \
  KSHIFT_TOKEN="$OWNER_TOKEN" \
  KSHIFT_ACTOR_ID="$OWNER_ID" \
  KSHIFT_DEMO_MODE=0 \
  KSHIFT_USE_FFI=1 \
  KSHIFT_INITIAL_VIEW_MODE=work_list \
  KSHIFT_RESET_PLANNER_VIEW_STATE=1 \
  KSHIFT_UI_TEST_DEFAULTS_SUITE="kshift.acceptance334.default.$(date +%s)" \
  KSHIFT_WORK_LIST_INITIAL_ITEM="$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID" \
  "$BIN" >"$SCRATCH/macos-app-default.log" 2>&1 &
GUI_PID=$!
record_gui_pid "$GUI_PID" default
osascript -e 'tell application "Kshift Dev" to activate' >/dev/null 2>&1 || true
for _ in {1..100}; do
  if ! kill -0 "$GUI_PID" 2>/dev/null; then
    cat "$SCRATCH/macos-app-default.log" >&2
    exit 1
  fi
  sleep 0.1
done
swift "$ROOT/scripts/audit-pipeline-accessibility.swift" "$GUI_PID" "$SCRATCH/pipeline-ax-default.json" \
  "$KSHIFT_ACCEPTANCE_PROJECT_ID" "$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID" --default-mode \
  >"$SCRATCH/pipeline-ax-default.log" 2>&1
"$SCRATCH/capture-window" "$GUI_PID" "$SCRATCH/default-pipeline.png" 1280 800 >"$SCRATCH/capture-default.json"
python3 - "$SCRATCH/pipeline-ax-default.json" "$SCRATCH/capture-default.json" "$SCRATCH/default-app-evidence.json" "$KSHIFT_ACCEPTANCE_334_RUN_ID" "$SCRATCH/pipeline-ax-live.json" <<'PY'
import json,sys
ax=json.load(open(sys.argv[1])); capture=json.load(open(sys.argv[2]))
acceptance=json.load(open(sys.argv[5]))
def normalized(values):
  return sorted({value for value in values if 'project_id=' not in value and 'anchor_object_id=' not in value and not value.startswith('evaluated_at ') and 'same verdict' not in value.lower() and not value.startswith(('result ', 'ruleset ', 'template '))})
default_text=normalized(ax.get('visible_texts') or [])
acceptance_text=normalized(acceptance.get('visible_texts') or [])
payload={
  'run_id': sys.argv[4],
  'acceptance_mode_unset': True,
  'demo_mode': 0,
  'use_ffi': 1,
  'pipeline_fixture_env_unset': True,
  'acceptance_identifier_present': ax.get('acceptance_identifier_present'),
  'visible_text_comparison': {
    'same': default_text == acceptance_text,
    'default_count': len(default_text),
    'acceptance_count': len(acceptance_text),
    'default_only': sorted(set(default_text) - set(acceptance_text)),
    'acceptance_only': sorted(set(acceptance_text) - set(default_text)),
  },
  'ax': ax,
  'screenshot': capture,
}
with open(sys.argv[3],'w') as handle: json.dump(payload,handle,indent=2,sort_keys=True)
PY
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
CHILD_GUI_PID="$GUI_PID"
CHILD_SWIFT_PID="${CHILD_SWIFT_PID:-}"
stop_process "$GUI_PID"; GUI_PID=""
stop_process "$SERVER_PID"; SERVER_PID=""
python3 - "$SCRATCH/ui-process-cleanup.json" "$CHILD_SERVER_PID" "$CHILD_GUI_PID" "$CHILD_SWIFT_PID" <<'PY'
import json,sys
def alive(pid):
  return bool(pid) and __import__('subprocess').run(['kill','-0',str(pid)],stdout=__import__('subprocess').DEVNULL,stderr=__import__('subprocess').DEVNULL).returncode == 0
with open(sys.argv[1],'w') as handle:
    json.dump({'child_server_alive': alive(sys.argv[2]), 'gui_alive': alive(sys.argv[3]), 'swift_test_alive': alive(sys.argv[4]), 'checked_pids': sys.argv[2:]},handle,indent=2,sort_keys=True)
PY
cp "$SCRATCH/ui-process-cleanup.json" "$EVIDENCE/"
printf 'acceptance_334_ui=PASS\n'
