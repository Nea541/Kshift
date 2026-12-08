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
cleanup() {
  [[ -n "$SWIFT_PID" ]] && kill -CONT "$SWIFT_PID" 2>/dev/null || true
  [[ -n "$SWIFT_PID" ]] && kill "$SWIFT_PID" 2>/dev/null || true
  [[ -n "$GUI_PID" ]] && kill "$GUI_PID" 2>/dev/null || true
  [[ -n "$SERVER_PID" ]] && kill "$SERVER_PID" 2>/dev/null || true
  [[ -n "$SWIFT_PID" ]] && wait "$SWIFT_PID" 2>/dev/null || true
  [[ -n "$GUI_PID" ]] && wait "$GUI_PID" 2>/dev/null || true
  [[ -n "$SERVER_PID" ]] && wait "$SERVER_PID" 2>/dev/null || true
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
KSHIFT_GITHUB_POLL_INTERVAL_SECONDS=5 \
KSHIFT_GITHUB_RECONCILE_INTERVAL_SECONDS=60 \
KSHIFT_GITHUB_FRESHNESS_BUDGET_SECONDS=900 \
RUST_LOG="kshift_server=info" \
  "$ROOT/target/debug/kshift-server" serve >"$SCRATCH/server-ui.log" 2>&1 &
SERVER_PID=$!
for _ in {1..120}; do nc -z 127.0.0.1 "$GRPC_PORT" >/dev/null 2>&1 && break; sleep 0.25; done
nc -z 127.0.0.1 "$GRPC_PORT" >/dev/null

psql "$KSHIFT_DATABASE_URL" -v ON_ERROR_STOP=1 -q -c "INSERT INTO kshift.project_member(project_id,user_id,role,created_at,updated_at) VALUES('$KSHIFT_ACCEPTANCE_PROJECT_ID','$VIEWER_ID','viewer',now(),now()) ON CONFLICT DO NOTHING"

./scripts/build-ffi.sh macos >"$SCRATCH/build-ffi-ui.log" 2>&1
swift test --filter DeliveryPipelineTests.testAcceptanceIdentityAccessibilityIsOptInOnly \
  >"$SCRATCH/swift-identity-mode.log" 2>&1
xcodebuild -project Kshift.xcodeproj -scheme Kshift-macOS -configuration Debug \
  -destination "platform=macOS" -derivedDataPath "$ROOT/build/DerivedData" build \
  >"$SCRATCH/macos-build-ui.log" 2>&1
APP="$ROOT/build/DerivedData/Build/Products/Debug/Kshift-macOS.app"
BIN="$APP/Contents/MacOS/Kshift-macOS"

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
python3 - "$SCRATCH/capture-regular.json" "$SCRATCH/capture-narrow.json" "$SCRATCH/screenshots.json" "$KSHIFT_ACCEPTANCE_334_RUN_ID" <<'PY'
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
kill "$GUI_PID" 2>/dev/null || true
wait "$GUI_PID" 2>/dev/null || true
GUI_PID=""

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
wait "$SWIFT_PID"
SWIFT_PID=""
[[ -f "$DONE" && -s "$SCRATCH/pipeline-permission-denied-live.png" ]]

cp "$SCRATCH/pipeline-ax-live.json" "$SCRATCH/pipeline-ax-live.log" \
  "$SCRATCH/pipeline-regular.png" "$SCRATCH/pipeline-narrow.png" \
  "$SCRATCH/capture-regular.json" "$SCRATCH/capture-narrow.json" \
  "$SCRATCH/screenshots.json" "$SCRATCH/ui-snapshot.json" "$SCRATCH/mcp-response.json" \
  "$SCRATCH/ui-mcp-parity.json" "$SCRATCH/pipeline-permission-denied-live.png" \
  "$SCRATCH/macos-app.log" "$SCRATCH/macos-build-ui.log" "$SCRATCH/build-ffi-ui.log" "$SCRATCH/swift-identity-mode.log" \
  "$SCRATCH/swift-live.log" "$EVIDENCE/"
printf 'acceptance_334_ui=PASS\n'
