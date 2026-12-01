# Sourced by run-live-ui-e2e.sh after starting the real server and seeding its DB.

wait_for_log() {
  local pattern="$1" log="$2" pid="$3"
  for _ in {1..150}; do
    if grep -Fq -- "$pattern" "$log"; then return 0; fi
    if ! kill -0 "$pid" 2>/dev/null; then break; fi
    sleep 0.2
  done
  # The process may have written its last line just before exiting.
  if grep -Fq -- "$pattern" "$log"; then return 0; fi
  echo "Timed out waiting for $pattern in $log" >&2
  return 1
}

watch_before_write() {
  local out="$1" offset
  offset=$(wc -l <"$server_log")
  env "${p0_env[@]}" KSHIFT_E2E_WATCH_PROJECT="${r3_project:-11111111-2222-4333-8444-555555555555}" \
    "$root/target/debug/examples/live_ui_fixture" --watch \
    >"$out/watch.jsonl" 2>"$out/watch.stderr" &
  watch_pid=$!
  wait_for_log '"event":"initial_snapshot"' "$out/watch.jsonl" "$watch_pid"
  # Ensure it was connected to the real stream before deliberately interrupting it.
  local connected=0
  for _ in {1..150}; do
    if tail -n "+$((offset + 1))" "$server_log" | grep -F 'event stream opened' >/dev/null; then
      connected=1
      break
    fi
    sleep 0.2
  done
  if [[ "$connected" != 1 ]]; then
    echo 'Watch never opened a stream on the fixture server' >&2
    return 1
  fi
  # Only our disposable server is killed. A graceful drain can wait on the very
  # stream we are testing. PostgreSQL (including the outbox) stays up.
  kill -KILL "$server_pid"
  wait "$server_pid" 2>/dev/null || true
  server_pid=""
  wait_for_log '"event":"reconnecting"' "$out/watch.jsonl" "$watch_pid"
  kill -STOP "$watch_pid"
  start_server
}

watch_and_mcp_after_write() {
  local out="$1" title="$2"
  kill -CONT "$watch_pid"
  wait_for_log '"event":"change"' "$out/watch.jsonl" "$watch_pid"
  wait "$watch_pid"
  watch_pid=""
  env "${p0_env[@]}" KSHIFT_TLS_DOMAIN=localhost KSHIFT_E2E_OUTSIDER_TOKEN="$outsider_token" \
    python3 "$root/scripts/check-live-mcp.py" "$root/target/debug/kshift-mcp" \
    "$scratch/fixture.json" "$out" "$title" --platform "${out##*/}" | tee "$out/result.json"
}

# Ask the existing app-owned window capture helper to read the live fixture.
# This does not depend on granting Screen Recording access to the test driver.
capture_macos_fixture() {
  local output="$1" scheme="$2" size="$3"
  env "${p0_env[@]}" KSHIFT_DEMO_MODE=0 KSHIFT_TLS_DOMAIN=localhost \
    KSHIFT_RESET_PLANNER_VIEW_STATE=1 KSHIFT_INITIAL_VIEW_MODE=board \
    KSHIFT_FORCE_COLOR_SCHEME="$scheme" KSHIFT_FORCE_DYNAMIC_TYPE="$size" \
    KSHIFT_CAPTURE_PNG="$output" "$mac_binary" >"$output.log" 2>&1 &
  gui_pid=$!
  local failed=0
  if ! wait_for_log KSHIFT_RELEASE_EVIDENCE_READY "$output.log" "$gui_pid"; then
    failed=1
    kill "$gui_pid" 2>/dev/null || true
  fi
  wait "$gui_pid" || failed=1
  gui_pid=""
  if [[ "$failed" == 1 || ! -s "$output" ]]; then
    echo "Screenshot not captured: $output (see $output.log)" >&2
    return 1
  fi
}

run_live_mcp_scenario() {
  local ios_device="${KSHIFT_LIVE_UI_IOS_DEVICE:-iPhone 18 Pro}"
  local platforms="${KSHIFT_LIVE_UI_MCP_PLATFORM:-both}"
  if [[ "$platforms" != both && "$platforms" != macos && "$platforms" != ios ]]; then
    echo 'KSHIFT_LIVE_UI_MCP_PLATFORM must be both, macos, or ios' >&2
    return 2
  fi
  local derived="$root/build/DerivedData" out title mac_binary
  mac_binary="$derived/Build/Products/Debug/Kshift-macOS.app/Contents/MacOS/Kshift-macOS"
  {
    git rev-parse HEAD
    git status --porcelain
    sw_vers
    xcodebuild -version
    printf 'platforms=%s\nendpoint=%s\nserver=target/debug/kshift-server serve\n' "$platforms" "$endpoint"
    printf 'gui=Debug app with real Rust FFI\nmcp=target/debug/kshift-mcp (separate stdio processes)\n'
  } >"$scratch/run.txt"

  if [[ "$platforms" != ios ]]; then
    out="$scratch/macos"
    title="$shared_task"
    mkdir "$out"
    xcodebuild -project Kshift.xcodeproj -scheme Kshift-macOS -configuration Debug \
      -destination 'platform=macOS' -derivedDataPath "$derived" build >"$out/build.log" 2>&1
    swiftc "$root/scripts/drive-macos-live-write.swift" -o "$out/drive-gui"
    capture_macos_fixture "$out/macos-before.png" light large
    watch_before_write "$out"
    env "${p0_env[@]}" KSHIFT_DEMO_MODE=0 KSHIFT_TLS_DOMAIN=localhost \
      KSHIFT_RESET_PLANNER_VIEW_STATE=1 KSHIFT_INITIAL_VIEW_MODE=board \
      KSHIFT_E2E_GUI_TASK="$title" KSHIFT_E2E_GUI_RECEIPT="$out/gui.json" \
      "$mac_binary" \
      >"$out/gui.log" 2>&1 &
    gui_pid=$!
    "$out/drive-gui" "$gui_pid" "$title" "$out/gui.json" 2>&1 | tee "$out/drive.log"
    kill "$gui_pid"
    wait "$gui_pid" 2>/dev/null || true
    gui_pid=""
    watch_and_mcp_after_write "$out" "$title"
    capture_macos_fixture "$out/macos-after.png" light large
    capture_macos_fixture "$out/macos-dark.png" dark large
    capture_macos_fixture "$out/macos-large-text.png" light accessibility5
    python3 "$root/scripts/check-live-ui-artifacts.py" macos "$out" | tee "$out/artifacts-check.json"
  fi

  if [[ "$platforms" != macos ]]; then
    out="$scratch/ios"
    title='iOS live MCP task'
    mkdir "$out"
    local udid container result="$out/live.xcresult"
    local receipt="kshift-live-$(basename "$scratch").json"
    udid="$(xcrun simctl list devices available --json | python3 -c '
import json, sys
name = sys.argv[1]
matches = [d for devices in json.load(sys.stdin)["devices"].values() for d in devices
           if name in (d["name"], d["udid"])]
booted = [d for d in matches if d["state"] == "Booted"]
selected = booted or matches
if len(selected) != 1:
    sys.exit("Select a unique simulator via KSHIFT_LIVE_UI_IOS_DEVICE=<UDID>")
print(selected[0]["udid"])
' "$ios_device")"
    xcrun simctl bootstatus "$udid" -b >"$out/simulator.log" 2>&1
    watch_before_write "$out"
    env "${test_runner_env[@]}" TEST_RUNNER_KSHIFT_E2E_GUI_TASK="$title" \
      TEST_RUNNER_KSHIFT_E2E_GUI_RECEIPT="$receipt" \
      xcodebuild -project Kshift.xcodeproj -scheme Kshift-iOS -configuration Debug \
      -destination "id=$udid" -derivedDataPath "$derived" -parallel-testing-enabled NO \
      -only-testing:Kshift-iOS-PlannerUITests/KshiftIOSUITests/testLiveMCPGuiWrite \
      -resultBundlePath "$result" test >"$out/test.log" 2>&1
    container="$(xcrun simctl get_app_container "$udid" com.wyz541.kshift.ios data)"
    cp "$container/tmp/$receipt" "$out/gui.json"
    rm "$container/tmp/$receipt"
    xcrun xcresulttool export attachments --path "$result" --output-path "$out/attachments" \
      >"$out/attachments.log" 2>&1
    python3 "$root/scripts/check-live-ui-artifacts.py" ios "$out" | tee "$out/artifacts-check.json"
    watch_and_mcp_after_write "$out" "$title"
  fi
  printf 'Live MCP baseline passed. Evidence: %s\n' "$scratch"
}
