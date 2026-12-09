#!/bin/bash

TRANSIENT_ERROR_PATTERN='Unavailable|error sending request|timed out|timeout|connection reset|connection refused|connection closed|temporarily unavailable|temporary failure|network is unreachable|bad gateway|service unavailable|gateway timeout|HTTP (502|503|504)|unexpected EOF|EOF while reading'

retry_transient_command() {
  local label="$1" output="$2" max_attempts="${3:-3}"
  shift 3
  [[ -n "$label" && -n "$output" && "$max_attempts" =~ ^[1-9][0-9]*$ ]] || {
    echo "invalid retry command arguments" >&2
    return 2
  }
  local log_dir="${RETRY_LOG_DIR:?RETRY_LOG_DIR is required}"
  mkdir -p "$log_dir"
  local attempts_jsonl="$log_dir/$label.attempts.jsonl"
  local summary="$log_dir/$label.summary.json"
  local attempt stdout_file stderr_file exit_file rc transient=false
  local final_status="" delay_seconds=2
  local restore_errexit=false
  [[ "$-" == *e* ]] && restore_errexit=true
  [[ ! -e "$attempts_jsonl" && ! -e "$summary" ]] || {
    echo "retry logs already exist for $label" >&2
    return 2
  }
  : >"$attempts_jsonl"

  for ((attempt = 1; attempt <= max_attempts; attempt++)); do
    stdout_file="$log_dir/$label.attempt-$attempt.stdout"
    stderr_file="$log_dir/$label.attempt-$attempt.stderr"
    exit_file="$log_dir/$label.attempt-$attempt.exit-code.txt"
    set +e
    "$@" >"$stdout_file" 2>"$stderr_file"
    rc=$?
    [[ "$restore_errexit" == true ]] && set -e
    printf '%s\n' "$rc" >"$exit_file"
    transient=false
    if (( rc != 0 )) && grep -Eiq "$TRANSIENT_ERROR_PATTERN" "$stderr_file"; then
      transient=true
    fi
    python3 - "$attempts_jsonl" "$label" "$attempt" "$rc" "$transient" \
      "$(basename "$stdout_file")" "$(basename "$stderr_file")" "$(basename "$exit_file")" <<'PY'
import json, sys
path, label, attempt, exit_code, transient, stdout_name, stderr_name, exit_name = sys.argv[1:]
with open(path, 'a', encoding='utf-8') as handle:
    handle.write(json.dumps({
        'attempt': int(attempt),
        'exit_code': int(exit_code),
        'transient': transient == 'true',
        'stdout': stdout_name,
        'stderr': stderr_name,
        'exit_code_file': exit_name,
    }, sort_keys=True) + '\n')
PY
    if (( rc == 0 )); then
      final_status="success"
      cp "$stdout_file" "$output.tmp"
      mv "$output.tmp" "$output"
      break
    fi
    if [[ "$transient" == true && "$attempt" -lt "$max_attempts" ]]; then
      sleep "$delay_seconds"
      delay_seconds=$((delay_seconds * 2))
      continue
    fi
    if [[ "$transient" == true ]]; then
      final_status="transient_exhausted"
    else
      final_status="semantic_failure"
    fi
    cp "$stdout_file" "$log_dir/$label.final.stdout"
    cp "$stderr_file" "$log_dir/$label.final.stderr"
    break
  done

  python3 - "$attempts_jsonl" "$summary" "$label" "$max_attempts" "$final_status" "$output" <<'PY'
import json, sys
attempts_path, summary_path, label, max_attempts, status, output = sys.argv[1:]
attempts = [json.loads(line) for line in open(attempts_path, encoding='utf-8') if line.strip()]
json.dump({
    'schema': 'kshift.acceptance-334.fixture-retry.v1',
    'label': label,
    'max_attempts': int(max_attempts),
    'attempts': attempts,
    'status': status,
    'success': status == 'success',
    'output': output,
}, open(summary_path, 'w', encoding='utf-8'), indent=2, sort_keys=True)
PY
  if [[ "$final_status" != success ]]; then
    echo "fixture command $label failed with $final_status after $attempt attempt(s)" >&2
    case "$final_status" in
      semantic_failure) return 1 ;;
      transient_exhausted) return 75 ;;
      *) return 1 ;;
    esac
  fi
}

fixture_retry_self_test() {
  local tmp state
  tmp=$(mktemp -d "${TMPDIR:-/tmp}/kshift-fixture-retry-selftest.XXXXXX")
  tmp=$(cd "$tmp" && pwd -P)
  trap 'rm -rf -- "$tmp"' EXIT
  RETRY_LOG_DIR="$tmp/logs"

  state="$tmp/transient.count"
  retry_transient_command transient "$tmp/transient.out" 3 \
    bash -c 'n=$(cat "$1" 2>/dev/null || echo 0); n=$((n+1)); echo "$n" >"$1"; if (( n < 2 )); then echo "Error: Unavailable(network down)" >&2; exit 1; fi; echo recovered' _ "$state"
  [[ "$(cat "$tmp/transient.out")" == recovered ]]
  python3 - "$RETRY_LOG_DIR/transient.summary.json" <<'PY'
import json, sys
value=json.load(open(sys.argv[1])); assert value['status']=='success'; assert len(value['attempts'])==2; assert value['attempts'][0]['transient'] is True
PY

  state="$tmp/semantic.count"
  set +e
  retry_transient_command semantic "$tmp/semantic.out" 3 \
    bash -c 'n=$(cat "$1" 2>/dev/null || echo 0); n=$((n+1)); echo "$n" >"$1"; echo "Error: FailedPrecondition(semantic)" >&2; exit 1' _ "$state" >/dev/null 2>&1
  [[ $? -ne 0 ]]
  set -e
  [[ "$(cat "$state")" == 1 ]]
  python3 - "$RETRY_LOG_DIR/semantic.summary.json" <<'PY'
import json, sys
value=json.load(open(sys.argv[1])); assert value['status']=='semantic_failure'; assert len(value['attempts'])==1
PY

  state="$tmp/exhausted.count"
  set +e
  retry_transient_command exhausted "$tmp/exhausted.out" 3 \
    bash -c 'n=$(cat "$1" 2>/dev/null || echo 0); n=$((n+1)); echo "$n" >"$1"; echo "Error: Unavailable(network down)" >&2; exit 1' _ "$state" >/dev/null 2>&1
  [[ $? -ne 0 ]]
  set -e
  [[ "$(cat "$state")" == 3 ]]
  python3 - "$RETRY_LOG_DIR/exhausted.summary.json" <<'PY'
import json, sys
value=json.load(open(sys.argv[1])); assert value['status']=='transient_exhausted'; assert len(value['attempts'])==3; assert all(item['transient'] for item in value['attempts'])
PY
  echo "fixture_retry.sh self-test: PASS"
}

if [[ "${1:-}" == "--self-test" ]]; then
  fixture_retry_self_test
fi
