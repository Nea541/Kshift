# Sourced only by the mcp-r3 entry, using the same disposable server as mcp.

r3_ios_step() {
  local step="$1" phase="$2" delay="$3" large="${4:-0}"
  local out="$scratch/$step" receipt="r3-$step-$(basename "$scratch").json" container
  mkdir -p "$out"
  env "${test_runner_env[@]}" TEST_RUNNER_KSHIFT_R3_EVIDENCE_ENDPOINT="$endpoint" \
    TEST_RUNNER_KSHIFT_CA_PEM="$r3_ca" TEST_RUNNER_KSHIFT_R3_ROOT_TASK_ID="$r3_root_task" \
    TEST_RUNNER_KSHIFT_R3_LIVE_PHASE="$phase" TEST_RUNNER_KSHIFT_R3_LIVE_REASON="Live R3 $step" \
    TEST_RUNNER_KSHIFT_R3_LIVE_RECEIPT="$receipt" TEST_RUNNER_KSHIFT_R3_LIVE_FACTUAL_DELAY="$delay" \
    TEST_RUNNER_KSHIFT_R3_LIVE_LARGE_TEXT="$large" \
    xcodebuild -project Kshift.xcodeproj -scheme Kshift-iOS -configuration Debug \
      -destination "id=$r3_sim" -derivedDataPath "$root/build/DerivedData" -parallel-testing-enabled NO \
      -only-testing:Kshift-iOS-PlannerUITests/KshiftPlanDepthUITests/testLiveLinkedPreviewAndPredictionLabels \
      -resultBundlePath "$out/live.xcresult" test >"$out/test.log" 2>&1
  xcrun xcresulttool export attachments --path "$out/live.xcresult" --output-path "$out/attachments" \
    >"$out/attachments.log" 2>&1
  if [[ "$phase" != observe ]]; then
    container="$(xcrun simctl get_app_container "$r3_sim" com.wyz541.kshift.ios data)"
    cp "$container/tmp/$receipt" "$out/gui.json"
    rm "$container/tmp/$receipt"
  fi
}

r3_macos_step() {
  local step="$1" phase="$2" as_dir="$scratch/$1"
  mkdir -p "$as_dir"
  env "${p0_env[@]}" KSHIFT_DEMO_MODE=0 KSHIFT_TLS_DOMAIN=localhost \
    KSHIFT_RESET_PLANNER_VIEW_STATE=1 KSHIFT_INITIAL_VIEW_MODE=board \
    KSHIFT_R3_LIVE_REASON="Live R3 $step" KSHIFT_R3_LIVE_RECEIPT="$as_dir/gui.json" \
    "$r3_mac_binary" >"$as_dir/gui.log" 2>&1 &
  gui_pid=$!
  "$scratch/drive-macos-r3" "$gui_pid" "$r3_root_task" "$as_dir/gui.json" "$phase" "Live R3 $step" \
    2>&1 | tee "$as_dir/drive.log"
  kill "$gui_pid"
  wait "$gui_pid" 2>/dev/null || true
  gui_pid=""
}

r3_gui_step() {
  if [[ "$r3_platform" == macos ]]; then
    r3_macos_step "$@"
  else
    r3_ios_step "$@"
  fi
}

r3_checkpoint() {
  local step="$1"
  mkdir -p "$scratch/$step"
  env "${p0_env[@]}" KSHIFT_R3_STAGE="$step" "$root/target/debug/examples/live_ui_fixture" \
    --r3-probe "$scratch/r3-fixture.json" >"$scratch/$step/checkpoint.json"
  env "${p0_env[@]}" KSHIFT_TLS_DOMAIN=localhost python3 "$root/scripts/check-live-r3.py" \
    "$root/target/debug/kshift-mcp" "$scratch/r3-fixture.json" "$scratch/$step" | tee "$scratch/$step/result.json"
}

run_live_r3_scenario() {
  local r3_platform="${KSHIFT_LIVE_R3_PLATFORM:-ios}"
  local r3_sim="${KSHIFT_LIVE_UI_IOS_DEVICE:-}" r3_mac_binary
  local r3_project r3_root_task r3_ca stale_ids
  r3_project="$(python3 -c 'import json,sys; print(json.load(sys.stdin)["project_id"])' <"$scratch/r3-fixture.json")"
  r3_root_task="$(python3 -c 'import json,sys; print(json.load(sys.stdin)["root"])' <"$scratch/r3-fixture.json")"
  r3_ca="$(cat "$ca_path")"
  { git rev-parse HEAD; git status --porcelain; sw_vers; xcodebuild -version; } >"$scratch/run.txt"
  case "$r3_platform" in
    ios)
      : "${r3_sim:?Use a dedicated iOS simulator UDID for mcp-r3}"
      xcrun simctl bootstatus "$r3_sim" -b >"$scratch/simulator.log" 2>&1
      xcrun simctl ui "$r3_sim" appearance light
      ;;
    macos)
      xcodebuild -project Kshift.xcodeproj -scheme Kshift-macOS -configuration Debug \
        -destination 'platform=macOS' -derivedDataPath "$root/build/DerivedData" build >"$scratch/macos-build.log" 2>&1
      r3_mac_binary="$root/build/DerivedData/Build/Products/Debug/Kshift-macOS.app/Contents/MacOS/Kshift-macOS"
      swiftc "$root/scripts/drive-macos-live-r3.swift" -o "$scratch/drive-macos-r3"
      ;;
    *) echo 'KSHIFT_LIVE_R3_PLATFORM must be ios or macos' >&2; return 2 ;;
  esac
  r3_checkpoint seed
  r3_gui_step single single 1
  r3_checkpoint single
  r3_checkpoint between
  mkdir -p "$scratch/linked"
  watch_before_write "$scratch/linked"
  r3_gui_step linked linked 2
  kill -CONT "$watch_pid"
  wait_for_log '"event":"change"' "$scratch/linked/watch.jsonl" "$watch_pid"
  wait "$watch_pid"
  watch_pid=""
  r3_checkpoint linked
  r3_checkpoint after
  if [[ "$r3_platform" == ios ]]; then
    xcrun simctl ui "$r3_sim" appearance dark
    r3_ios_step dark observe 2
    xcrun simctl ui "$r3_sim" appearance light
    r3_ios_step xxxl observe 2 1
    python3 "$root/scripts/check-live-r3.py" --observations "$scratch"
  else
    python3 "$root/scripts/check-live-r3.py" --macos-observations "$scratch"
  fi
  stale_ids="$(python3 -c 'import json,sys; print("{"+",".join(x["command_id"] for x in json.load(sys.stdin)["stale"]["rejected"])+"}")' <"$scratch/between/checkpoint.json")"
  psql "$database_url" -v ON_ERROR_STOP=1 -v project="$r3_project" -v stale_ids="$stale_ids" -At >"$scratch/outbox.json" <<'SQL'
SELECT json_build_object(
    'stale_audit', (SELECT count(*) FROM kshift.audit_log WHERE command_id = ANY(:'stale_ids'::uuid[])),
    'stale_result', (SELECT count(*) FROM kshift.command_result WHERE command_id = ANY(:'stale_ids'::uuid[])),
    'stale_outbox', (SELECT count(*) FROM kshift.change_event WHERE command_id = ANY(:'stale_ids'::uuid[])),
    'outbox', (SELECT json_agg(json_build_object('revision', revision, 'command_id', command_id) ORDER BY revision)
               FROM kshift.change_event WHERE project_id = :'project'::uuid));
SQL
  python3 "$root/scripts/check-live-r3.py" --outbox "$scratch"
  printf '%s R3 live checkpoints passed. Evidence: %s\n' "$r3_platform" "$scratch"
}
