# Sourced only by the mcp-r3 entry, using the same disposable server as mcp.

r3_ios_step() {
  local step="$1" phase="$2" delay="$3" large="${4:-0}"
  local out="$scratch/$step" receipt="r3-$step-$(basename "$scratch").json" container
  mkdir -p "$out"
  env "${test_runner_env[@]}" TEST_RUNNER_KSHIFT_R3_EVIDENCE_ENDPOINT="$endpoint" \
    TEST_RUNNER_KSHIFT_CA_PEM="$r3_ca" TEST_RUNNER_KSHIFT_R3_ROOT_TASK_ID="$r3_root_task" \
    TEST_RUNNER_KSHIFT_R3_LIVE_PHASE="$phase" TEST_RUNNER_KSHIFT_R3_LIVE_REASON="Live R3 $step" \
    TEST_RUNNER_KSHIFT_R3_LIVE_RECEIPT="$receipt" TEST_RUNNER_KSHIFT_R3_LIVE_FACTUAL_DELAY="$delay" \
    TEST_RUNNER_KSHIFT_R3_LIVE_LARGE_TEXT="$large" TEST_RUNNER_KSHIFT_R3_LIVE_UNKNOWN_ID="$r3_unknown" \
    TEST_RUNNER_KSHIFT_R3_LIVE_RENDEZVOUS="${r3_rendezvous:-}" \
    TEST_RUNNER_KSHIFT_R3_LIVE_CONTROL_ID="$r3_control" TEST_RUNNER_KSHIFT_E2E_GUI_TASK="D Ordinary control" \
    TEST_RUNNER_KSHIFT_E2E_GUI_RECEIPT="$receipt" TEST_RUNNER_KSHIFT_NOW="${r3_control_day}T12:00:00Z" \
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
  local step="$1" phase="$2" as_dir="$scratch/$1" color=light size=large
  if [[ "$step" == dark ]]; then color=dark; fi
  if [[ "$step" == large ]]; then size=accessibility3; fi
  mkdir -p "$as_dir"
  env "${p0_env[@]}" KSHIFT_DEMO_MODE=0 KSHIFT_TLS_DOMAIN=localhost \
    KSHIFT_RESET_PLANNER_VIEW_STATE=1 KSHIFT_INITIAL_VIEW_MODE=board \
    KSHIFT_R3_LIVE_REASON="Live R3 $step" KSHIFT_R3_LIVE_RECEIPT="$as_dir/gui.json" \
    KSHIFT_FORCE_COLOR_SCHEME="$color" KSHIFT_FORCE_DYNAMIC_TYPE="$size" \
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

r3_ordinary_step() {
  local step="$1" expected="$2" out="$scratch/$1" ordinary_pid
  if [[ "$r3_platform" == ios ]]; then
    r3_ios_step "$step" ordinary 0
    return
  fi
  mkdir -p "$out"
  env "${p0_env[@]}" KSHIFT_NOW="${r3_control_day}T12:00:00Z" KSHIFT_DEMO_MODE=0 KSHIFT_TLS_DOMAIN=localhost \
    KSHIFT_RESET_PLANNER_VIEW_STATE=1 KSHIFT_INITIAL_VIEW_MODE=board \
    KSHIFT_E2E_GUI_TASK="D Ordinary control" KSHIFT_E2E_GUI_RECEIPT="$out/gui.json" \
    "$r3_mac_binary" >"$out/gui.log" 2>&1 &
  ordinary_pid=$!
  if ! "$scratch/drive-ordinary" "$ordinary_pid" "D Ordinary control" "$out/gui.json" "$expected" 2>&1 | tee "$out/drive.log"; then
    kill "$ordinary_pid" 2>/dev/null || true
    wait "$ordinary_pid" 2>/dev/null || true
    return 1
  fi
  kill "$ordinary_pid"
  wait "$ordinary_pid" 2>/dev/null || true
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
  local r3_project r3_root_task r3_control r3_control_day r3_unknown r3_ca stale_ids
  r3_project="$(python3 -c 'import json,sys; print(json.load(sys.stdin)["project_id"])' <"$scratch/r3-fixture.json")"
  r3_root_task="$(python3 -c 'import json,sys; print(json.load(sys.stdin)["root"])' <"$scratch/r3-fixture.json")"
  r3_control="$(python3 -c 'import json,sys; print(json.load(sys.stdin)["control"])' <"$scratch/r3-fixture.json")"
  r3_control_day="$(python3 -c 'import json,sys; print(json.load(sys.stdin)["control_date"])' <"$scratch/r3-fixture.json")"
  r3_unknown="$(python3 -c 'import json,sys; print(json.load(sys.stdin)["unknown"])' <"$scratch/r3-fixture.json")"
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
      swiftc "$root/scripts/drive-macos-live-write.swift" -o "$scratch/drive-ordinary"
      ;;
    *) echo 'KSHIFT_LIVE_R3_PLATFORM must be ios or macos' >&2; return 2 ;;
  esac
  r3_checkpoint seed
  r3_gui_step single single 1
  r3_checkpoint single
  if [[ "$r3_platform" == macos ]]; then
    local stale_out="$scratch/stale" stale_driver
    mkdir -p "$stale_out"
    env "${p0_env[@]}" KSHIFT_DEMO_MODE=0 KSHIFT_TLS_DOMAIN=localhost \
      KSHIFT_RESET_PLANNER_VIEW_STATE=1 KSHIFT_INITIAL_VIEW_MODE=board \
      KSHIFT_R3_LIVE_REASON="Live R3 stale" KSHIFT_R3_LIVE_RECEIPT="$stale_out/gui.json" \
      "$r3_mac_binary" >"$stale_out/gui.log" 2>&1 &
    gui_pid=$!
    "$scratch/drive-macos-r3" "$gui_pid" "$r3_root_task" "$stale_out/gui.json" stale "Live R3 stale" \
      >"$stale_out/drive.log" 2>&1 &
    stale_driver=$!
    for _ in {1..150}; do
      if [[ -f "$stale_out/gui.json.ready" ]]; then break; fi
      if ! kill -0 "$stale_driver" 2>/dev/null; then break; fi
      sleep 0.2
    done
    test -f "$stale_out/gui.json.ready"
    r3_ordinary_step between done
    r3_checkpoint between
    touch "$stale_out/gui.json.continue"
    wait "$stale_driver"
    kill "$gui_pid"
    wait "$gui_pid" 2>/dev/null || true
    gui_pid=""
    env "${p0_env[@]}" KSHIFT_R3_STAGE=stale "$root/target/debug/examples/live_ui_fixture" \
      --r3-probe "$scratch/r3-fixture.json" >"$stale_out/checkpoint.json"
    python3 "$root/scripts/check-live-r3.py" --gui-stale "$scratch"
  else
    r3_ordinary_step between done
    r3_checkpoint between
  fi
  mkdir -p "$scratch/linked"
  watch_before_write "$scratch/linked"
  r3_gui_step linked linked 2
  kill -CONT "$watch_pid"
  wait_for_log '"event":"change"' "$scratch/linked/watch.jsonl" "$watch_pid"
  wait "$watch_pid"
  watch_pid=""
  r3_checkpoint linked
  r3_ordinary_step after todo
  r3_checkpoint after
  if [[ "$r3_platform" == ios ]]; then
    xcrun simctl ui "$r3_sim" appearance dark
    r3_ios_step dark observe 2
    xcrun simctl ui "$r3_sim" appearance light
    r3_ios_step xxxl observe 2 1
    python3 "$root/scripts/check-live-r3.py" --observations "$scratch"
    local ios_stale="$scratch/stale" r3_rendezvous
    mkdir -p "$ios_stale"
    env "${p0_env[@]}" KSHIFT_R3_STAGE=ios-competing python3 "$root/scripts/live-r3-rendezvous.py" \
      "$ios_stale" "$scratch/r3-fixture.json" "$root/target/debug/examples/live_ui_fixture" \
      >"$ios_stale/rendezvous.log" 2>&1 &
    rendezvous_pid=$!
    for _ in {1..50}; do
      if [[ -s "$ios_stale/rendezvous.url" ]]; then break; fi
      sleep 0.1
    done
    r3_rendezvous="$(cat "$ios_stale/rendezvous.url")"
    r3_ios_step stale stale 2
    wait "$rendezvous_pid"
    rendezvous_pid=""
    rm "$ios_stale/rendezvous.url"
    env "${p0_env[@]}" KSHIFT_R3_STAGE=stale "$root/target/debug/examples/live_ui_fixture" \
      --r3-probe "$scratch/r3-fixture.json" >"$ios_stale/checkpoint.json"
    python3 "$root/scripts/check-live-r3.py" --gui-stale "$scratch"
  else
    r3_macos_step dark observe
    r3_macos_step large observe
    python3 "$root/scripts/check-live-r3.py" --macos-observations "$scratch"
  fi
  stale_ids="$(python3 - "$scratch" <<'PY_STALE'
import json, pathlib, sys
out = pathlib.Path(sys.argv[1])
ids = [x["command_id"] for x in json.loads((out / "between/checkpoint.json").read_text())["stale"]["rejected"]]
stale = out / "stale/gui.json"
if stale.exists():
    ids.append(json.loads(stale.read_text())["command_id"])
print("{" + ",".join(ids) + "}")
PY_STALE
)"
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
