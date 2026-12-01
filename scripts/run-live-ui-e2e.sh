#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

scenario="${1:-p0}"
if [[ "$#" -gt 1 || ( "$scenario" != p0 && "$scenario" != mcp && "$scenario" != mcp-r3 ) ]]; then
  echo "Usage: $0 [p0|mcp|mcp-r3]" >&2
  exit 2
fi
umask 077

scratch_root="${KSHIFT_LIVE_UI_SCRATCH_ROOT:-$HOME/workspace/scratch/kshift-live-ui-e2e}"
scratch="$scratch_root/$(date +%Y%m%d-%H%M%S)-$$"
mkdir -p "$scratch"
scratch="$(cd "$scratch" && pwd -P)"
printf 'scratch=%s\n' "$scratch"

admin_url="${KSHIFT_LIVE_UI_ADMIN_URL:-postgres://postgres:postgres@127.0.0.1:54329/postgres}"
database_name="kshift_live_ui_$(date +%s)_$$"
database_url="${admin_url%/*}/$database_name"
user_id="11111111-1111-4111-8111-111111111111"
second_user_id="22222222-2222-4222-8222-222222222222"
token="live-ui-e2e-token"
outsider_id="33333333-3333-4333-8333-333333333333"
outsider_token="live-ui-e2e-outsider-token"
now="2026-11-14T10:30:00Z"
user_time_zone="America/Los_Angeles"
primary_date="2026-11-15"
secondary_date="2026-11-14"
primary_project="Alpha Project"
secondary_project="Beta Project"
primary_time_zone="Pacific/Kiritimati"
secondary_time_zone="America/Los_Angeles"
search_term="roadmap"
shared_task="Shared roadmap task"
ca_path="$root/fixtures/tls/ca.pem"
cert_path="$root/fixtures/tls/server.pem"
key_path="$root/fixtures/tls/server-key.pem"
auth_path="$scratch/auth.json"
server_log="$scratch/server.log"
server_pid=""
watch_pid=""
gui_pid=""
rendezvous_pid=""
database_created=0
port="${KSHIFT_LIVE_UI_PORT:-$(python3 - <<'PY'
import socket
with socket.socket() as sock:
    sock.bind(("127.0.0.1", 0))
    print(sock.getsockname()[1])
PY
)}"
endpoint="https://localhost:$port"

cleanup() {
  if [[ -n "$rendezvous_pid" ]]; then
    kill "$rendezvous_pid" 2>/dev/null || true
    wait "$rendezvous_pid" 2>/dev/null || true
  fi
  if [[ -n "$watch_pid" ]]; then
    kill -CONT "$watch_pid" 2>/dev/null || true
    kill "$watch_pid" 2>/dev/null || true
    wait "$watch_pid" 2>/dev/null || true
  fi
  if [[ -n "$gui_pid" ]]; then
    kill "$gui_pid" 2>/dev/null || true
    wait "$gui_pid" 2>/dev/null || true
  fi
  if [[ -n "$server_pid" ]]; then
    kill "$server_pid" 2>/dev/null || true
    wait "$server_pid" 2>/dev/null || true
  fi
  if [[ "$database_created" == 1 ]]; then
    psql "$admin_url" -v ON_ERROR_STOP=1 -q \
      -c "DROP DATABASE \"$database_name\" WITH (FORCE)" \
      >/dev/null || echo "Could not remove this run's database: $database_name" >&2
  fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

export CARGO_HOME="$root/.build/cargo-home"
mkdir -p "$CARGO_HOME"
if [[ ! -e "$CARGO_HOME/registry" && -d "$HOME/.cargo/registry" ]]; then
  ln -s "$HOME/.cargo/registry" "$CARGO_HOME/registry"
fi
cargo_flags=(--locked)
if [[ "${KSHIFT_CARGO_OFFLINE:-1}" == "1" ]]; then
  cargo_flags+=(--offline)
fi

if [[ -z "${KSHIFT_LIVE_UI_ADMIN_URL:-}" ]]; then
  docker compose up -d --wait postgres >/dev/null
fi
for _ in {1..30}; do
  if psql "$admin_url" -Atc 'SELECT 1' >/dev/null 2>&1; then
    break
  fi
  sleep 1
done
psql "$admin_url" -Atc 'SELECT 1' >/dev/null

psql "$admin_url" -v ON_ERROR_STOP=1 -q -c "CREATE DATABASE \"$database_name\""
database_created=1
packages=(-p kshift-server)
if [[ "$scenario" != p0 ]]; then
  packages+=(-p kshift-mcp)
fi
./scripts/rust-toolchain.sh run cargo build "${cargo_flags[@]}" "${packages[@]}" >/dev/null
./scripts/rust-toolchain.sh run cargo build "${cargo_flags[@]}" -p kshift-client --example live_ui_fixture >/dev/null

export KSHIFT_DATABASE_URL="$database_url"
export KSHIFT_DB_MIN_CONNECTIONS=1
export KSHIFT_DB_MAX_CONNECTIONS=8
"$root/target/debug/kshift-server" migrate >"$scratch/migrate.json"
printf '{"id":"%s","display_name":"Mia Chen","is_admin":true}\n' "$user_id" |
  "$root/target/debug/kshift-server" bootstrap-user
printf '{"id":"%s","display_name":"Noah Li","is_admin":false}\n' "$second_user_id" |
  "$root/target/debug/kshift-server" bootstrap-user

token_hash="$(printf '%s' "$token" | shasum -a 256 | awk '{print $1}')"
fixture_env=(-u KSHIFT_E2E_OUTSIDER_ID)
if [[ "$scenario" == mcp ]]; then
  printf '{"id":"%s","display_name":"MCP outsider","is_admin":false}\n' "$outsider_id" |
    "$root/target/debug/kshift-server" bootstrap-user
  outsider_hash="$(printf '%s' "$outsider_token" | shasum -a 256 | awk '{print $1}')"
  printf '{"tokens":[{"sha256":"%s","user_id":"%s"},{"sha256":"%s","user_id":"%s"}]}\n' \
    "$token_hash" "$user_id" "$outsider_hash" "$outsider_id" >"$auth_path"
  fixture_env=("KSHIFT_E2E_OUTSIDER_ID=$outsider_id")
else
  printf '{"tokens":[{"sha256":"%s","user_id":"%s"}]}\n' "$token_hash" "$user_id" >"$auth_path"
fi

start_server() {
  KSHIFT_BIND_ADDR="127.0.0.1:$port" \
  KSHIFT_TLS_CERT_PATH="$cert_path" \
  KSHIFT_TLS_KEY_PATH="$key_path" \
  KSHIFT_AUTH_FILE="$auth_path" \
  RUST_LOG="kshift_server=info" \
    "$root/target/debug/kshift-server" serve >>"$server_log" 2>&1 &
  server_pid=$!
  for _ in {1..60}; do
    if ! kill -0 "$server_pid" 2>/dev/null; then
      cat "$server_log" >&2
      return 1
    fi
    if nc -z 127.0.0.1 "$port" >/dev/null 2>&1; then
      return 0
    fi
    sleep 1
  done
  echo "Fixture server did not open port $port" >&2
  return 1
}

start_server

fixture_command=(--summary-file "$scratch/fixture.json")
if [[ "$scenario" == mcp-r3 ]]; then
  fixture_command=(--r3-seed "$scratch/r3-fixture.json")
fi
env "${fixture_env[@]}" \
  KSHIFT_ENDPOINT="$endpoint" \
  KSHIFT_CA_PATH="$ca_path" \
  KSHIFT_TOKEN="$token" \
  KSHIFT_ACTOR_ID="$user_id" \
  KSHIFT_E2E_SECOND_USER_ID="$second_user_id" \
  KSHIFT_E2E_PRIMARY_DATE="$primary_date" \
  KSHIFT_E2E_SECONDARY_DATE="$secondary_date" \
  "$root/target/debug/examples/live_ui_fixture" "${fixture_command[@]}"

p0_env=(
  "KSHIFT_ENDPOINT=$endpoint"
  "KSHIFT_CA_PATH=$ca_path"
  "KSHIFT_TOKEN=$token"
  "KSHIFT_ACTOR_ID=$user_id"
  "KSHIFT_E2E_SECOND_USER_ID=$second_user_id"
  "KSHIFT_E2E_PRIMARY_PROJECT=$primary_project"
  "KSHIFT_E2E_SECONDARY_PROJECT=$secondary_project"
  "KSHIFT_E2E_PRIMARY_TIME_ZONE=$primary_time_zone"
  "KSHIFT_E2E_SECONDARY_TIME_ZONE=$secondary_time_zone"
  "KSHIFT_E2E_PRIMARY_DATE=$primary_date"
  "KSHIFT_E2E_SECONDARY_DATE=$secondary_date"
  "KSHIFT_E2E_SEARCH_TERM=$search_term"
  "KSHIFT_E2E_SHARED_TASK=$shared_task"
  "KSHIFT_USER_TIME_ZONE=$user_time_zone"
  "KSHIFT_NOW=$now"
)
test_runner_env=()
for assignment in "${p0_env[@]}"; do
  test_runner_env+=("TEST_RUNNER_$assignment")
done

if [[ "$scenario" == mcp ]]; then
  source "$root/scripts/live-ui-mcp-scenario.sh"
  run_live_mcp_scenario
  exit 0
fi

if [[ "$scenario" == mcp-r3 ]]; then
  source "$root/scripts/live-ui-mcp-scenario.sh"
  source "$root/scripts/live-ui-r3-scenario.sh"
  run_live_r3_scenario
  exit 0
fi

KSHIFT_CARGO_OFFLINE=1 ./scripts/build-ffi.sh macos >/dev/null
env "${p0_env[@]}" \
  KSHIFT_FFI_PATH="$root/.build/ffi/macos/libkshift_ffi.a" \
  KSHIFT_P0_E2E_REPORT="$scratch/macos-p0-report.json" \
  swift test --filter LiveP0E2ETests \
  >"$scratch/macos-p0-test.log" 2>&1
xcodegen generate >/dev/null
ios_result="$scratch/ios-live.xcresult"
ios_derived="$root/build/DerivedData"

env "${test_runner_env[@]}" \
  xcodebuild \
    -project Kshift.xcodeproj \
    -scheme Kshift-iOS \
    -configuration Debug \
    -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
    -derivedDataPath "$ios_derived" \
    -only-testing:Kshift-iOS-PlannerTests/KshiftIOSTests/testIOSLiveP0Scenario \
    -only-testing:Kshift-iOS-PlannerUITests/KshiftIOSUITests/testDefaultClientOpensRemoteProject \
    -only-testing:Kshift-iOS-PlannerUITests/KshiftIOSUITests/testBothProjectTimeZonesAndLiveUIWriteE2E \
    -resultBundlePath "$ios_result" \
    test >"$scratch/ios-test.log" 2>&1

primary_project_id="$(python3 -c 'import json, sys; print(json.load(sys.stdin)["alpha_project_id"])' < "$scratch/fixture.json")"
persisted_task_count="$(psql "$database_url" -v ON_ERROR_STOP=1 \
  -v primary_project_id="$primary_project_id" -v primary_date="$primary_date" -At <<'SQL'
  SELECT count(*)
    FROM kshift.task AS task
    JOIN kshift.project AS project ON project.id = task.project_id
    JOIN kshift.audit_log AS audit
      ON audit.project_id = project.id AND audit.entity_id = task.id
    JOIN kshift.change_event AS event
      ON event.project_id = project.id AND event.command_id = audit.command_id
   WHERE project.id = :'primary_project_id'::uuid
     AND task.title = 'Live UI created task'
     AND task.planned_on = :'primary_date'::date
     AND task.deleted_at IS NULL
     AND audit.command_name = 'create_task';
SQL
)"
if [[ "$persisted_task_count" != 1 ]]; then
  echo 'Expected one iOS UI task with a matching audit record and change event.' >&2
  exit 1
fi

for command in create_project add_project_member create_task update_task batch_update_tasks delete_task; do
  if ! rg -q "\"command\":\"$command\"" "$server_log"; then
    echo "Expected live E2E command $command in server log." >&2
    exit 1
  fi
done
if [[ ! -s "$scratch/macos-p0-report.json" ]]; then
  echo "macOS P0 report is missing." >&2
  exit 1
fi

if [[ "${KSHIFT_LIVE_UI_SKIP_CAPTURE:-0}" != "1" ]]; then

macos_derived="$root/build/DerivedData"
xcodebuild \
  -project Kshift.xcodeproj \
  -scheme Kshift-macOS \
  -configuration Debug \
  -destination 'platform=macOS' \
  -derivedDataPath "$macos_derived" \
  build >"$scratch/macos-build.log" 2>&1
macos_app="$macos_derived/Build/Products/Debug/Kshift-macOS.app"

run_macos_capture() {
  local output="$1"
  shift
  local log="$scratch/macos-capture-$(basename "$output").log"
  local open_args=(--env "KSHIFT_CAPTURE_PNG=$output")
  local assignment
  for assignment in "$@"; do
    open_args+=(--env "$assignment")
  done
  open -n -W -o "$log" --stderr "$log" "${open_args[@]}" "$macos_app" &
  local open_pid=$!
  local captured=false
  for _ in {1..120}; do
    if [[ -s "$output" ]]; then
      captured=true
      break
    fi
    if ! kill -0 "$open_pid" 2>/dev/null; then
      break
    fi
    sleep 0.5
  done
  if [[ "$captured" != true ]]; then
    pkill -f "$macos_app/Contents/MacOS/Kshift-macOS" >/dev/null 2>&1 || true
    kill "$open_pid" >/dev/null 2>&1 || true
    cat "$log" >&2
    return 1
  fi
  wait "$open_pid" 2>/dev/null || true
}

run_macos_capture "$scratch/macos-board.png" KSHIFT_DEMO_MODE=1
run_macos_capture \
  "$scratch/macos-live-server.png" \
  KSHIFT_ENDPOINT="$endpoint" \
  KSHIFT_CA_PATH="$ca_path" \
  KSHIFT_TOKEN="$token" \
  KSHIFT_ACTOR_ID="$user_id" \
  KSHIFT_TLS_DOMAIN=localhost \
  KSHIFT_USER_TIME_ZONE="$user_time_zone" \
  KSHIFT_NOW="$now"

mkdir -p "$scratch/ios-attachments"
xcrun xcresulttool export attachments \
  --path "$ios_result" \
  --output-path "$scratch/ios-attachments" >/dev/null

python3 - "$scratch/ios-attachments/manifest.json" "$scratch/ios-live-server.png" <<'PY'
import json
import pathlib
import shutil
import sys

manifest_path = pathlib.Path(sys.argv[1])
destination = pathlib.Path(sys.argv[2])
manifest = json.loads(manifest_path.read_text())
for suite in manifest:
    for attachment in suite.get("attachments", []):
        name = attachment.get("suggestedHumanReadableName", "")
        if name.startswith("ios-live-server"):
            source = manifest_path.parent / attachment["exportedFileName"]
            shutil.copyfile(source, destination)
            raise SystemExit(0)
raise SystemExit("ios-live-server attachment not found")
PY

cp "$scratch/macos-board.png" "$root/docs/evidence/macos-board.png"
cp "$scratch/macos-live-server.png" "$root/docs/evidence/macos-live-server.png"
cp "$scratch/ios-live-server.png" "$root/docs/evidence/ios-live-server.png"
fi

printf 'scratch=%s\n' "$scratch"
printf 'ios_result=%s\n' "$ios_result"
if [[ "${KSHIFT_LIVE_UI_SKIP_CAPTURE:-0}" == "1" ]]; then
  printf 'captures=skipped\n'
else
  printf 'macos_board=%s\n' "$root/docs/evidence/macos-board.png"
  printf 'macos_live_server=%s\n' "$root/docs/evidence/macos-live-server.png"
  printf 'ios_live_server=%s\n' "$root/docs/evidence/ios-live-server.png"
fi
