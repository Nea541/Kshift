#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
source "$ROOT/scripts/acceptance-334/fixture_retry.sh"
umask 077

EXPECTED_MAIN="7f3226630efa361388ab40fb7dd9e8f078d2313f"
EXPECTED_EFFECT_DIGEST="ce896972b327ea51403cc8456aa99953b97fe180f2cfec2c038f7c6ec8e386ec"
EXPECTED_BRANCH="${KSHIFT_ACCEPTANCE_334_BRANCH:-issue/334-acceptance}"
ACCEPTANCE_SERVER_POLL_INTERVAL_SECONDS=3600
MIN_INSTALLATION_RATE_REMAINING="${KSHIFT_ACCEPTANCE_334_MIN_RATE_REMAINING:-1000}"
RUN_ID="${KSHIFT_ACCEPTANCE_334_RUN_ID:-$(date -u +%Y%m%dT%H%M%SZ)-$$}"
if [[ ! "$RUN_ID" =~ ^[A-Za-z0-9._-]{1,128}$ || "$RUN_ID" == "." || "$RUN_ID" == ".." || "$RUN_ID" == *..* || "$RUN_ID" == *. ]]; then
  echo "run id must match ^[A-Za-z0-9._-]{1,128}$ and must not contain '..'" >&2
  exit 1
fi
EVIDENCE="${KSHIFT_ACCEPTANCE_334_EVIDENCE:-$ROOT/build/acceptance-334/$RUN_ID/evidence}"
SCRATCH="${KSHIFT_ACCEPTANCE_334_SCRATCH:-$ROOT/build/acceptance-334/$RUN_ID}"
RETRY_LOG_DIR="$SCRATCH/retry-logs"
SANDBOX_REPO="${KSHIFT_334_SANDBOX_REPO:-wyz541/Kshift-288-sandbox}"
ADMIN_URL="${KSHIFT_ACCEPTANCE_334_ADMIN_URL:-postgres://postgres:postgres@127.0.0.1:54329/postgres}"
APP_STATE="${KSHIFT_GITHUB_APP_STATE_FILE:-$HOME/Library/Application Support/Kshift/live-319/state.json}"
SECRET_ROOT="${KSHIFT_GITHUB_SECRET_ROOT:-$HOME/Library/Application Support/Kshift/live-319/secrets}"
python3 - "$ADMIN_URL" <<'PY'
import sys
from urllib.parse import urlparse

parsed = urlparse(sys.argv[1])
if parsed.scheme not in {"postgres", "postgresql"} or parsed.hostname not in {"127.0.0.1", "localhost"}:
    raise SystemExit("KSHIFT_ACCEPTANCE_334_ADMIN_URL must be an explicit loopback PostgreSQL URL")
PY
if [[ -e "$SCRATCH" && -n "$(find "$SCRATCH" -mindepth 1 -maxdepth 1 -print -quit 2>/dev/null)" ]]; then
  echo "scratch directory must be fresh and empty: $SCRATCH" >&2
  exit 1
fi
if [[ -e "$EVIDENCE" && -n "$(find "$EVIDENCE" -mindepth 1 -maxdepth 1 -print -quit 2>/dev/null)" ]]; then
  echo "evidence directory must be fresh and empty: $EVIDENCE" >&2
  exit 1
fi
mkdir -p "$SCRATCH" "$EVIDENCE"
chmod 700 "$SCRATCH"
SCRATCH="$(cd "$SCRATCH" && pwd -P)"
EVIDENCE="$(cd "$EVIDENCE" && pwd -P)"
git fetch origin +refs/heads/main:refs/remotes/origin/main >/dev/null

# This is intentionally checked before any sandbox fixture or provider call.
python3 - "$SCRATCH/preflight.json" "$EXPECTED_MAIN" "$EXPECTED_BRANCH" "$RUN_ID" "$ROOT/docs/evidence/acceptance-334/expected-effect.json" <<'PY'
import json
import re
import subprocess
import sys
from pathlib import Path

output, expected_main, expected_branch, run_id, expected_path = sys.argv[1:]
if not re.fullmatch(r"[0-9a-f]{40}", expected_main):
    raise SystemExit("expected main must be a lowercase 40-character SHA")

def git(*args: str) -> str:
    return subprocess.check_output(["git", *args], text=True).strip()

head = git("rev-parse", "HEAD")
origin_main = git("rev-parse", "refs/remotes/origin/main")
try:
    branch = git("symbolic-ref", "--short", "-q", "HEAD")
except subprocess.CalledProcessError:
    branch = "DETACHED"
status = git("status", "--porcelain=v1", "--untracked-files=all")
head_is_descendant = subprocess.run(
    ["git", "merge-base", "--is-ancestor", expected_main, head],
    stdout=subprocess.DEVNULL,
    stderr=subprocess.DEVNULL,
).returncode == 0
diff = subprocess.run(
    ["git", "diff", "--name-only", f"{expected_main}...{head}"],
    text=True,
    capture_output=True,
)
changed = [line for line in diff.stdout.splitlines() if line]
allowed_prefixes = (
    "scripts/acceptance-334/",
    "docs/evidence/acceptance-334/",
)
allowed_exact = {
    "crates/kshift-server/examples/pipeline_acceptance_fixture.rs",
    "scripts/compare_pipeline_ui_mcp_parity.py",
    "scripts/audit-pipeline-accessibility.swift",
    "Sources/KshiftUI/Pipeline/DeliveryPipelineView.swift",
    "scripts/run-pipeline-ui-live-e2e.sh",
    "Tests/KshiftCoreTests/DeliveryPipelineTests.swift",
    ".github/workflows/r1-client-ffi.yml",
    ".github/workflows/windows-client.yml",
}
allowed = diff.returncode == 0 and all(
    path in allowed_exact or path.startswith(allowed_prefixes) for path in changed
)
protected_manifest = Path("scripts/acceptance-334/protected-files.sha256")
protected_rows = []
if protected_manifest.is_file():
    protected_lines = [line for line in protected_manifest.read_text(encoding="utf-8").splitlines() if line]
    for line in protected_lines:
        digest, separator, relative = line.partition("  ")
        if separator and len(digest) == 64 and relative in allowed_exact and Path(relative).is_file():
            actual = __import__("hashlib").sha256(Path(relative).read_bytes()).hexdigest()
            protected_rows.append((actual == digest, relative))
        else:
            protected_rows.append((False, relative or line))
else:
    protected_lines = []
protected_ok = (
    len(protected_rows) == len(protected_lines) == len(allowed_exact)
    and {relative for _, relative in protected_rows} == allowed_exact
    and all(ok for ok, _ in protected_rows)
)
delivery_view = Path("Sources/KshiftUI/Pipeline/DeliveryPipelineView.swift").read_text(encoding="utf-8")
delivery_tests = Path("Tests/KshiftCoreTests/DeliveryPipelineTests.swift").read_text(encoding="utf-8")
r1_workflow = Path(".github/workflows/r1-client-ffi.yml").read_text(encoding="utf-8")
windows_workflow = Path(".github/workflows/windows-client.yml").read_text(encoding="utf-8")
semantic_checks = {
    "acceptance_mode_exact": 'environment["KSHIFT_ACCEPTANCE_MODE"] == "1"' in delivery_view,
    "acceptance_identifier_opt_in": 'if acceptanceMode {' in delivery_view and '.accessibilityIdentifier("delivery-pipeline-acceptance-identity")' in delivery_view,
    "default_identifier_preserved": 'content.accessibilityIdentifier("delivery-pipeline-identity")' in delivery_view,
    "opt_in_test_locked": 'testAcceptanceIdentityAccessibilityIsOptInOnly' in delivery_tests,
    "r1_harness_paths": 'scripts/acceptance-334/**' in r1_workflow and 'crates/kshift-server/examples/pipeline_acceptance_fixture.rs' in r1_workflow,
    "windows_harness_paths": 'scripts/acceptance-334/**' in windows_workflow and 'crates/kshift-server/examples/pipeline_acceptance_fixture.rs' in windows_workflow,
}
semantic_ok = all(semantic_checks.values())
expected = json.load(open(expected_path))
prerequisites = {
    336: 336,
    337: 337,
    338: 338,
    339: 340,
    342: 343,
    344: 345,
    346: 347,
}
expected_prerequisites = {str(number) for number in expected.get("delivery_prerequisites", [])}
prerequisite_checks = {}
for issue_number, pr_number in prerequisites.items():
    try:
        value = json.loads(
            subprocess.check_output(
                ["gh", "pr", "view", str(pr_number), "--repo", "wyz541/Kshift", "--json", "state,mergeCommit"],
                text=True,
            )
        )
        merge_commit = (value.get("mergeCommit") or {}).get("oid", "")
        merged = value.get("state") == "MERGED" and bool(merge_commit)
        prerequisite_ancestor = merged and subprocess.run(
            ["git", "merge-base", "--is-ancestor", merge_commit, expected_main],
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
        ).returncode == 0
    except Exception:
        merge_commit = ""
        prerequisite_ancestor = False
    prerequisite_checks[str(issue_number)] = {"pr": pr_number, "merge_commit": merge_commit, "ancestor": prerequisite_ancestor}
preflight = {
    "schema": "kshift.acceptance-334.preflight.v1",
    "run_id": run_id,
    "expected_main": expected_main,
    "expected_branch": expected_branch,
    "head": head,
    "branch": branch,
    "origin_main": origin_main,
    "worktree_clean": not bool(status),
    "status": status,
    "head_is_descendant": head_is_descendant,
    "branch_diff_is_harness_only": allowed,
    "protected_files_match": protected_ok,
    "semantic_locks": semantic_checks,
    "changed_paths": changed,
    "delivery_prerequisites": prerequisite_checks,
}
Path(output).write_text(json.dumps(preflight, indent=2, sort_keys=True) + "\n", encoding="utf-8")
checks = [
    branch == expected_branch,
    origin_main == expected_main,
    head_is_descendant,
    not bool(status),
    allowed,
    protected_ok,
    semantic_ok,
    all(item["ancestor"] for item in prerequisite_checks.values()),
    expected_prerequisites == set(prerequisite_checks),
]
if not all(checks):
    raise SystemExit(
        "preflight failed: expected_main={} origin_main={} branch={} head_descendant={} clean={} harness_only_diff={}".format(
            expected_main, origin_main, branch, head_is_descendant, not bool(status), allowed
        )
    )
PY
ACTUAL_EFFECT_DIGEST=$(shasum -a 256 "$ROOT/docs/evidence/acceptance-334/expected-effect.json" | awk '{print $1}')
if [[ "$ACTUAL_EFFECT_DIGEST" != "$EXPECTED_EFFECT_DIGEST" ]]; then
  echo "expected-effect digest changed; review expected-effect.sha256" >&2
  exit 1
fi
bash scripts/acceptance-334/run-ui.sh --self-test >"$SCRATCH/run-ui-self-test.log" 2>&1
bash scripts/acceptance-334/fixture_retry.sh --self-test >"$SCRATCH/fixture-retry-self-test.log" 2>&1
python3 scripts/acceptance-334/wait_freshness.py --self-test >"$SCRATCH/wait-freshness-self-test.log" 2>&1
if [[ "${KSHIFT_ACCEPTANCE_334_PREFLIGHT_ONLY:-0}" == 1 ]]; then
  echo "acceptance_334_preflight=PASS"
  exit 0
fi
cp "$ROOT/docs/evidence/acceptance-334/README.md" \
  "$ROOT/docs/evidence/acceptance-334/expected-effect.json" \
  "$ROOT/scripts/acceptance-334/expected-effect.sha256" \
  "$ROOT/scripts/acceptance-334/protected-files.sha256" "$EVIDENCE/"

SERVER_PID=""
BRIDGE_PID=""
FWD_PID=""
OWNED_PROCESS_PIDS=""
DB_CREATED=0
DATABASE=""
DATABASE_URL=""
FIXTURE_MAIN_ISSUE_NUMBER=""
FIXTURE_PR_NUMBER=""
FIXTURE_DISCUSSION_ID=""
FIXTURE_ORIGINAL_MAIN_BODY=""
FIXTURE_ORIGINAL_PR_TITLE=""
FIXTURE_ORIGINAL_DISCUSSION_BODY=""
FIXTURE_ACTIONS_BEFORE=""
ACCEPTANCE_SUCCEEDED=0
PROVIDER_CLEANUP_DONE=0
PROVIDER_CLEANUP_PATH="$SCRATCH/provider-cleanup.json"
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
cleanup_provider() {
  [[ "$PROVIDER_CLEANUP_DONE" == 0 && -s "$SCRATCH/github-fixture.json" ]] || return 0
  local extra_comment="" extra_review=""
  [[ -s "$SCRATCH/webhook-issue-comment.json" ]] && extra_comment=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("id", ""))' "$SCRATCH/webhook-issue-comment.json")
  [[ -s "$SCRATCH/pull-review-probe.json" ]] && extra_review=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("id", ""))' "$SCRATCH/pull-review-probe.json")
  for _ in 1 2; do
    if python3 scripts/acceptance-334/cleanup_github_fixture.py \
      --fixture "$SCRATCH/github-fixture.json" \
      --output "$PROVIDER_CLEANUP_PATH" \
      --run-id "$RUN_ID" \
      --extra-issue-comment-id "$extra_comment" \
      --extra-review-id "$extra_review" \
      --original-main-body "$FIXTURE_ORIGINAL_MAIN_BODY" \
      --original-pr-title "$FIXTURE_ORIGINAL_PR_TITLE" \
      >"$SCRATCH/provider-cleanup.stdout" 2>"$SCRATCH/provider-cleanup.stderr"
    then
      PROVIDER_CLEANUP_DONE=1
      break
    fi
    sleep 1
  done
}
cleanup() {
  stop_process "$FWD_PID"; FWD_PID=""
  stop_process "$BRIDGE_PID"; BRIDGE_PID=""
  stop_process "$SERVER_PID"; SERVER_PID=""
  cleanup_provider
  if [[ -s "$PROVIDER_CLEANUP_PATH" ]]; then
    python3 - "$PROVIDER_CLEANUP_PATH" "$SCRATCH/ui-process-cleanup.json" "$OWNED_PROCESS_PIDS" <<'PY'
import json,os,sys
path=sys.argv[1]; value=json.load(open(path))
try: ui=json.load(open(sys.argv[2]))
except Exception: ui=None
def alive(pid):
    try: os.kill(int(pid),0); return True
    except (OSError,ValueError): return False
parent_alive=[pid for pid in sys.argv[3].split() if alive(pid)]
value['parent_processes_alive']=parent_alive
value['parent_process_pids_checked']=sys.argv[3].split()
alive=[] if ui and not any(value for key,value in ui.items() if key.endswith('_alive')) and not parent_alive else ['parent or UI process cleanup missing or alive']
value['live_processes_remaining']=alive
value['process_termination']='SIGTERM with bounded wait and local escalation if required'
with open(path,'w') as handle: json.dump(value,handle,indent=2,sort_keys=True)
PY
  fi
  if [[ -n "$FIXTURE_MAIN_ISSUE_NUMBER" && -n "$FIXTURE_ORIGINAL_MAIN_BODY" ]]; then
    python3 - "$FIXTURE_ORIGINAL_MAIN_BODY" >"$SCRATCH/cleanup-main.json" <<'PY'
import json,sys
print(json.dumps({'body':sys.argv[1]}))
PY
    gh api --method PATCH "repos/$SANDBOX_REPO/issues/$FIXTURE_MAIN_ISSUE_NUMBER" --input "$SCRATCH/cleanup-main.json" >/dev/null 2>&1 || true
  fi
  if [[ -n "$FIXTURE_PR_NUMBER" && -n "$FIXTURE_ORIGINAL_PR_TITLE" ]]; then
    python3 - "$FIXTURE_ORIGINAL_PR_TITLE" >"$SCRATCH/cleanup-pr.json" <<'PY'
import json,sys
print(json.dumps({'title':sys.argv[1]}))
PY
    gh api --method PATCH "repos/$SANDBOX_REPO/pulls/$FIXTURE_PR_NUMBER" --input "$SCRATCH/cleanup-pr.json" >/dev/null 2>&1 || true
  fi
  if [[ -n "$FIXTURE_DISCUSSION_ID" && -n "$FIXTURE_ORIGINAL_DISCUSSION_BODY" ]]; then
    python3 - "$FIXTURE_DISCUSSION_ID" "$FIXTURE_ORIGINAL_DISCUSSION_BODY" >"$SCRATCH/cleanup-discussion.json" <<'PY'
import json,sys
print(json.dumps({'query':'mutation($id:ID!,$body:String!){updateDiscussion(input:{discussionId:$id,body:$body}){discussion{id body updatedAt}}}','variables':{'id':sys.argv[1],'body':sys.argv[2]}}))
PY
    gh api graphql --input "$SCRATCH/cleanup-discussion.json" >/dev/null 2>&1 || true
  fi
  if [[ -n "$FIXTURE_ACTIONS_BEFORE" ]]; then
    printf '%s\n' "$FIXTURE_ACTIONS_BEFORE" >"$SCRATCH/cleanup-actions.json"
    gh api --method PUT "repos/$SANDBOX_REPO/actions/permissions/workflow" --input "$SCRATCH/cleanup-actions.json" >/dev/null 2>&1 || true
  fi
  if [[ "$DB_CREATED" == 1 && "${KSHIFT_ACCEPTANCE_334_KEEP_DB:-0}" != 1 ]]; then
    psql "$ADMIN_URL" -v ON_ERROR_STOP=1 -q -c "DROP DATABASE \"$DATABASE\" WITH (FORCE)" >/dev/null || true
  fi
}
trap cleanup EXIT INT TERM

copy_common_evidence() {
  cp "$SCRATCH/preflight.json" "$SCRATCH/github-fixture.json" "$SCRATCH/provider-readback.json" \
    "$SCRATCH/github-fixture.stdout" "$SCRATCH/github-fixture.stderr" \
    "$SCRATCH/provider-readback.stdout" "$SCRATCH/provider-readback.stderr" "$SCRATCH/bootstrap.json" "$SCRATCH/seed-local.json" \
    "$SCRATCH/source-docs.json" "$SCRATCH/source-docs-after-tombstone.json" "$SCRATCH/source-docs-after-webhook.json" \
    "$SCRATCH/source-docs-fail.json" "$SCRATCH/source-docs-restored.json" \
    "$SCRATCH/snapshot-fail.json" "$SCRATCH/snapshot-stale.json" "$SCRATCH/snapshot-truncated.json" \
    "$SCRATCH/snapshot-cycle.json" "$SCRATCH/snapshot-multi.json" "$SCRATCH/snapshot-final-backend.json" \
    "$SCRATCH/mcp-response.json" "$SCRATCH/ui-snapshot.json" "$SCRATCH/screenshots.json" \
    "$SCRATCH/capture-regular.json" "$SCRATCH/capture-narrow.json" \
    "$SCRATCH/pipeline-ax-live.json" "$SCRATCH/pipeline-ax-live.log" \
    "$SCRATCH/pipeline-regular.png" "$SCRATCH/pipeline-narrow.png" \
    "$SCRATCH/ui-mcp-parity.json" "$SCRATCH/isolation.json" "$SCRATCH/write-probe.json" \
    "$SCRATCH/postgres-summary.json" "$SCRATCH/workflow-consistency.json" "$SCRATCH/provider-cleanup.json" \
    "$SCRATCH/default-app-evidence.json" "$SCRATCH/pipeline-ax-default.json" "$SCRATCH/pipeline-ax-default.log" \
    "$SCRATCH/default-pipeline.png" "$SCRATCH/capture-default.json" \
    "$SCRATCH/gui-preflight.json" "$SCRATCH/gui-pid-acceptance.json" "$SCRATCH/gui-pid-default.json" \
    "$SCRATCH/run-ui-self-test.log" "$SCRATCH/fixture-retry-self-test.log" \
    "$SCRATCH/wait-freshness-self-test.log" "$SCRATCH/freshness-bootstrap.json" "$SCRATCH/freshness-baseline.json" "$SCRATCH/freshness-fail-fault.json" "$SCRATCH/freshness-restored.json" "$SCRATCH/freshness-final.json" \
    "$SCRATCH/server-polling.json" \
    "$SCRATCH/rate-before-fixture.json" \
    "$SCRATCH/rate-before-bootstrap-server.json" "$SCRATCH/rate-after-bootstrap.json" \
    "$SCRATCH/rate-before-evidence-server.json" "$SCRATCH/rate-after-source-docs.json" \
    "$SCRATCH/rate-after-webhook.json" "$SCRATCH/rate-before-ui.json" "$SCRATCH/rate-after-ui.json" \
    "$SCRATCH/webhook-deliveries.json" "$SCRATCH/webhook-audit.json" \
    "$SCRATCH/reconcile.json" "$SCRATCH/reconcile-baseline.json" "$SCRATCH/reconcile-fail-fault.json" "$SCRATCH/reconcile-restored.json" "$SCRATCH/reconcile-final-freshness.json" \
    "$SCRATCH/webhook-summary.json" "$SCRATCH/webhook-expectations.json" "$SCRATCH/webhook-bridge-audit.jsonl" \
    "$SCRATCH/provider-cleanup.stdout" "$SCRATCH/provider-cleanup.stderr" "$SCRATCH/webhook-issue-comment.json" \
    "$SCRATCH/replay-stale.json" "$SCRATCH/replay-duplicate.json" "$SCRATCH/replay-invalid-hmac.json" \
    "$SCRATCH/webhook-bridge-health.json" "$SCRATCH/check-run-probe.json" "$SCRATCH/check-run-probe.stderr" \
    "$SCRATCH/pull-review-probe.json" \
    "$SCRATCH/webhook-bridge.log" "$SCRATCH/webhook-forward.log" \
    "$SCRATCH/server-bootstrap.log" "$SCRATCH/server-evidence.log" "$SCRATCH/server-ui.log" "$SCRATCH/migrate.json" \
    "$SCRATCH/build.log" "$SCRATCH/macos-app.log" "$SCRATCH/macos-app-default.log" "$SCRATCH/build-ffi-ui.log" \
    "$SCRATCH/macos-build-ui.log" "$SCRATCH/swift-live.log" "$SCRATCH/ui-process-cleanup.json" \
    "$SCRATCH/swift-identity-mode.log" \
    "$SCRATCH/environment.txt" "$SCRATCH/git-head.txt" "$SCRATCH/git-status.txt" \
    "$SCRATCH/sw_vers.txt" "$SCRATCH/xcodebuild-version.txt" "$SCRATCH/postgres-version.txt" \
    "$EVIDENCE/"
  cp -R "$RETRY_LOG_DIR" "$EVIDENCE/"
}

write_sha256_manifest() {
  python3 - "$EVIDENCE" <<'PY'
import hashlib
import sys
from pathlib import Path

root = Path(sys.argv[1])
manifest = root / "SHA256SUMS"
rows = []
for path in sorted(root.rglob("*")):
    if not path.is_file() or path == manifest:
        continue
    rows.append(f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {path.relative_to(root)}")
manifest.write_text("\n".join(rows) + "\n", encoding="utf-8")
print(f"wrote {manifest} with {len(rows)} entries")
PY
  (cd "$EVIDENCE" && shasum -a 256 -c SHA256SUMS >/dev/null)
}

allocate_ports() {
  python3 - <<'PY'
import socket
sockets = []
try:
    for _ in range(3):
        sock = socket.socket()
        sock.bind(("127.0.0.1", 0))
        sockets.append(sock)
    print(*(sock.getsockname()[1] for sock in sockets))
finally:
    for sock in sockets:
        sock.close()
PY
}

allocate_port() {
  python3 - <<'PY'
import socket
with socket.socket() as sock:
    sock.bind(("127.0.0.1", 0))
    print(sock.getsockname()[1])
PY
}

wait_tcp() {
  local port="$1"
  for _ in {1..120}; do
    nc -z 127.0.0.1 "$port" >/dev/null 2>&1 && return 0
    sleep 0.25
  done
  return 1
}

record_installation_rate() {
  local stage="$1"
  python3 scripts/acceptance-334/installation_rate.py \
    --state "$APP_STATE" \
    --stage "$stage" \
    --output "$SCRATCH/rate-$stage.json" \
    --minimum "$MIN_INSTALLATION_RATE_REMAINING"
}

start_server() {
  local log="$1" poll_interval="${2:-$ACCEPTANCE_SERVER_POLL_INTERVAL_SECONDS}" stage="${3:-server}" attempt
  if (( poll_interval < ACCEPTANCE_SERVER_POLL_INTERVAL_SECONDS )); then
    echo "acceptance servers require ${ACCEPTANCE_SERVER_POLL_INTERVAL_SECONDS}s polling/reconcile; got ${poll_interval}s for $stage" >&2
    return 1
  fi
  record_installation_rate "before-$stage-server"
  python3 - "$SCRATCH/server-polling.json" "$stage" "$poll_interval" "$MIN_INSTALLATION_RATE_REMAINING" <<'PY'
import json, sys
path, stage, interval, minimum = sys.argv[1:]
try:
    value = json.load(open(path))
except Exception:
    value = {"schema": "kshift.acceptance-334.server-polling.v1", "servers": {}}
value["servers"][stage] = {
    "poll_interval_seconds": int(interval),
    "reconcile_interval_seconds": int(interval),
    "minimum_installation_rate_remaining": int(minimum),
}
json.dump(value, open(path, "w"), indent=2, sort_keys=True)
PY
  for attempt in 1 2 3; do
    KSHIFT_DATABASE_URL="$DATABASE_URL" \
    KSHIFT_BIND_ADDR="127.0.0.1:$GRPC_PORT" \
    KSHIFT_TLS_CERT_PATH="$ROOT/fixtures/tls/server.pem" \
    KSHIFT_TLS_KEY_PATH="$ROOT/fixtures/tls/server-key.pem" \
    KSHIFT_AUTH_FILE="$SCRATCH/auth.json" \
    KSHIFT_GITHUB_ENABLED=true \
    KSHIFT_GITHUB_WRITE_ENABLED=false \
    KSHIFT_GITHUB_WEBHOOK_RELAY_ENABLED=true \
    KSHIFT_GITHUB_WEBHOOK_BIND_ADDR="127.0.0.1:$WEBHOOK_PORT" \
    KSHIFT_GITHUB_SECRET_KEK_FILE="$KEK" \
    KSHIFT_GITHUB_POLL_INTERVAL_SECONDS="$poll_interval" \
    KSHIFT_GITHUB_RECONCILE_INTERVAL_SECONDS="$poll_interval" \
    KSHIFT_GITHUB_FRESHNESS_BUDGET_SECONDS=900 \
    RUST_LOG="kshift_server=info" \
      "$ROOT/target/debug/kshift-server" serve >"$log" 2>&1 &
    SERVER_PID=$!
    OWNED_PROCESS_PIDS="$OWNED_PROCESS_PIDS $SERVER_PID"
    if wait_tcp "$GRPC_PORT" && wait_tcp "$WEBHOOK_PORT" && kill -0 "$SERVER_PID" 2>/dev/null; then
      return 0
    fi
    stop_process "$SERVER_PID"
    SERVER_PID=""
    if [[ "$attempt" == 3 ]]; then
      cat "$log" >&2
      return 1
    fi
    read -r GRPC_PORT WEBHOOK_PORT BRIDGE_PORT < <(allocate_ports)
    ENDPOINT="https://localhost:$GRPC_PORT"
  done
}

wait_for_fixture_freshness() {
  local label="$1"
  local timeout_seconds="${KSHIFT_ACCEPTANCE_334_FRESHNESS_TIMEOUT_SECONDS:-300}"
  python3 scripts/acceptance-334/wait_freshness.py \
    --database-url "$DATABASE_URL" \
    --object-id "$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID" \
    --object-id "$KSHIFT_ACCEPTANCE_MAIN_ISSUE_OBJECT_ID" \
    --object-id "$KSHIFT_ACCEPTANCE_CHILD_ISSUE_OBJECT_ID" \
    --object-id "$KSHIFT_ACCEPTANCE_PR_OBJECT_ID" \
    --label "$label" \
    --output "$SCRATCH/freshness-$label.json" \
    --timeout-seconds "$timeout_seconds"
}

env | sort | sed -E 's/(TOKEN|SECRET|KEY|PASSWORD|ADMIN_URL|DATABASE_URL)=.*/\1=<redacted>/' >"$SCRATCH/environment.txt"
git rev-parse HEAD >"$SCRATCH/git-head.txt"
git status --short >"$SCRATCH/git-status.txt"
sw_vers >"$SCRATCH/sw_vers.txt"
xcodebuild -version >"$SCRATCH/xcodebuild-version.txt"
if ! psql "$ADMIN_URL" -Atc 'SELECT 1' >/dev/null 2>&1; then
  if [[ -z "${KSHIFT_ACCEPTANCE_334_ADMIN_URL:-}" ]]; then
    docker compose up -d --wait postgres >"$SCRATCH/docker-compose.log" 2>&1
  fi
fi
POSTGRES_READY=0
for _ in {1..60}; do
  if psql "$ADMIN_URL" -Atc 'SELECT 1' >/dev/null 2>&1; then
    POSTGRES_READY=1
    break
  fi
  sleep 1
done
if [[ "$POSTGRES_READY" != 1 ]]; then
  echo "PostgreSQL is not ready at the configured admin URL" >&2
  exit 1
fi
psql "$ADMIN_URL" -Atc 'select version()' >"$SCRATCH/postgres-version.txt"

export CARGO_HOME="$ROOT/.build/cargo-home"
mkdir -p "$CARGO_HOME"
[[ -e "$CARGO_HOME/registry" ]] || ln -s "$HOME/.cargo/registry" "$CARGO_HOME/registry"
./scripts/rust-toolchain.sh run cargo build -p kshift-server -p kshift-mcp \
  --bins --example pipeline_acceptance_fixture >"$SCRATCH/build.log" 2>&1

DATABASE="kshift_acceptance334_$(date +%s)_$$"
psql "$ADMIN_URL" -v ON_ERROR_STOP=1 -qc "CREATE DATABASE \"$DATABASE\""
DB_CREATED=1
DATABASE_URL="${ADMIN_URL%/*}/$DATABASE"
export KSHIFT_DATABASE_URL="$DATABASE_URL"
"$ROOT/target/debug/kshift-server" migrate >"$SCRATCH/migrate.json"

OWNER_ID=11111111-1111-4111-8111-111111111111
APPROVER_ID=22222222-2222-4222-8222-222222222222
OUTSIDER_ID=33333333-3333-4333-8333-333333333333
VIEWER_ID=44444444-4444-4444-8444-444444444444
OWNER_TOKEN=acceptance-334-owner
OUTSIDER_TOKEN=acceptance-334-outsider
VIEWER_TOKEN=acceptance-334-viewer
printf '{"id":"%s","display_name":"Acceptance Owner","is_admin":true}\n' "$OWNER_ID" | "$ROOT/target/debug/kshift-server" bootstrap-user >/dev/null
printf '{"id":"%s","display_name":"Acceptance Approver","is_admin":false}\n' "$APPROVER_ID" | "$ROOT/target/debug/kshift-server" bootstrap-user >/dev/null
printf '{"id":"%s","display_name":"Acceptance Outsider","is_admin":false}\n' "$OUTSIDER_ID" | "$ROOT/target/debug/kshift-server" bootstrap-user >/dev/null
printf '{"id":"%s","display_name":"Acceptance Viewer","is_admin":false}\n' "$VIEWER_ID" | "$ROOT/target/debug/kshift-server" bootstrap-user >/dev/null
OWNER_HASH=$(printf '%s' "$OWNER_TOKEN" | shasum -a 256 | awk '{print $1}')
OUTSIDER_HASH=$(printf '%s' "$OUTSIDER_TOKEN" | shasum -a 256 | awk '{print $1}')
VIEWER_HASH=$(printf '%s' "$VIEWER_TOKEN" | shasum -a 256 | awk '{print $1}')
printf '{"tokens":[{"sha256":"%s","user_id":"%s"},{"sha256":"%s","user_id":"%s"},{"sha256":"%s","user_id":"%s"}]}\n' \
  "$OWNER_HASH" "$OWNER_ID" "$OUTSIDER_HASH" "$OUTSIDER_ID" "$VIEWER_HASH" "$VIEWER_ID" >"$SCRATCH/auth.json"
chmod 600 "$SCRATCH/auth.json"
openssl rand -hex 32 >"$SCRATCH/kshift-webhook.secret"
openssl rand -hex 32 >"$SCRATCH/forward.secret"
chmod 600 "$SCRATCH/kshift-webhook.secret" "$SCRATCH/forward.secret"

read -r GRPC_PORT WEBHOOK_PORT BRIDGE_PORT < <(allocate_ports)
ENDPOINT="https://localhost:$GRPC_PORT"
APP_ID=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["app_id"])' "$APP_STATE")
INSTALLATION_ID=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["installation_id"])' "$APP_STATE")
CLIENT_ID=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["client_id"])' "$APP_STATE")
PRIVATE_KEY=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["private_key_path"])' "$APP_STATE")
CLIENT_SECRET=$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["client_secret_path"])' "$APP_STATE")
KEK="$SECRET_ROOT/user-token-kek.hex"
USER_ACCESS="$SECRET_ROOT/user-access-token"
USER_REFRESH="$SECRET_ROOT/user-refresh-token"
GH_USER_TOKEN=$(gh auth token)
record_installation_rate before-fixture

python3 scripts/acceptance-334/github_fixture.py --repo "$SANDBOX_REPO" --run-id "$RUN_ID" --output "$SCRATCH/github-fixture.json" --timeout 900 >"$SCRATCH/github-fixture.stdout" 2>"$SCRATCH/github-fixture.stderr"
FIXTURE_MAIN_ISSUE_NUMBER=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["main_issue"]["number"])' "$SCRATCH/github-fixture.json")
FIXTURE_PR_NUMBER=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["pull_request"]["number"])' "$SCRATCH/github-fixture.json")
FIXTURE_DISCUSSION_ID=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["discussion"]["id"])' "$SCRATCH/github-fixture.json")
FIXTURE_ACTIONS_BEFORE=$(python3 -c 'import json,sys;print(json.dumps(json.load(open(sys.argv[1]))["actions_permissions_before"],sort_keys=True))' "$SCRATCH/github-fixture.json")
python3 scripts/acceptance-334/provider_readback.py --fixture "$SCRATCH/github-fixture.json" --output "$SCRATCH/provider-readback.json" \
  >"$SCRATCH/provider-readback.stdout" 2>"$SCRATCH/provider-readback.stderr"

start_server "$SCRATCH/server-bootstrap.log" "$ACCEPTANCE_SERVER_POLL_INTERVAL_SECONDS" bootstrap
PROJECT_ID=$(python3 -c 'import uuid; print(uuid.uuid4())')
BOOTSTRAP_CONNECTION_ID=$(python3 -c 'import uuid; print(uuid.uuid4())')
BOOTSTRAP_CLIENT_ID=$(python3 -c 'import uuid; print(uuid.uuid4())')
BOOTSTRAP_COMMAND_ID=$(python3 -c 'import uuid; print(uuid.uuid4())')
retry_transient_command bootstrap "$SCRATCH/bootstrap.json" 3 \
  env \
    KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" \
    KSHIFT_TOKEN="$OWNER_TOKEN" KSHIFT_ACTOR_ID="$OWNER_ID" \
    KSHIFT_GITHUB_APP_ID="$APP_ID" KSHIFT_GITHUB_INSTALLATION_ID="$INSTALLATION_ID" \
    KSHIFT_GITHUB_CLIENT_ID="$CLIENT_ID" KSHIFT_GITHUB_PRIVATE_KEY_PATH="$PRIVATE_KEY" \
    KSHIFT_GITHUB_CLIENT_SECRET_PATH="$CLIENT_SECRET" KSHIFT_GITHUB_SECRET_KEK_FILE="$KEK" \
    KSHIFT_GITHUB_USER_ACCESS_TOKEN="$GH_USER_TOKEN" \
    KSHIFT_GITHUB_USER_ACCESS_TOKEN_PATH="$USER_ACCESS" KSHIFT_GITHUB_USER_REFRESH_TOKEN_PATH="$USER_REFRESH" \
    KSHIFT_GITHUB_USER_ID=194566164 KSHIFT_GITHUB_LOGIN=wyz541 \
    KSHIFT_WEBHOOK_SECRET_PATH="$SCRATCH/kshift-webhook.secret" \
    KSHIFT_ACCEPTANCE_SCRATCH="$SCRATCH/secrets" KSHIFT_ACCEPTANCE_PROJECT_ID="$PROJECT_ID" \
    KSHIFT_ACCEPTANCE_PROJECT_NAME="Kshift Acceptance 334" KSHIFT_ACCEPTANCE_REPOSITORY_ID=1487824413 \
    KSHIFT_ACCEPTANCE_CONNECTION_ID="$BOOTSTRAP_CONNECTION_ID" \
    KSHIFT_ACCEPTANCE_CLIENT_ID="$BOOTSTRAP_CLIENT_ID" \
    KSHIFT_ACCEPTANCE_COMMAND_ID="$BOOTSTRAP_COMMAND_ID" \
    "$ROOT/target/debug/examples/pipeline_acceptance_fixture" bootstrap

python3 - "$SCRATCH/github-fixture.json" "$SCRATCH/bootstrap.json" "$SCRATCH/local.env" <<'PY'
import json,sys
fixture=json.load(open(sys.argv[1])); bootstrap=json.load(open(sys.argv[2]))
def find(kind, ext):
    return next(o for o in bootstrap['objects'] if o['kind']==kind and str(o['external_object_id'])==str(ext))
discussion=find(3, fixture['discussion']['id'])
main=find(2, fixture['main_issue']['number'])
child=find(2, fixture['child_issue']['number'])
pr=find(4, fixture['pull_request']['number'])
env={
 'KSHIFT_ACCEPTANCE_PROJECT_ID':bootstrap['project']['id'],
 'KSHIFT_ACCEPTANCE_BINDING_ID':bootstrap['binding']['binding_id'],
 'KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID':discussion['object_id'],
 'KSHIFT_ACCEPTANCE_DISCUSSION_EXTERNAL_ID':discussion['external_object_id'],
 'KSHIFT_ACCEPTANCE_MAIN_ISSUE_OBJECT_ID':main['object_id'],
 'KSHIFT_ACCEPTANCE_MAIN_ISSUE_EXTERNAL_ID':main['external_object_id'],
 'KSHIFT_ACCEPTANCE_CHILD_ISSUE_OBJECT_ID':child['object_id'],
 'KSHIFT_ACCEPTANCE_CHILD_ISSUE_EXTERNAL_ID':child['external_object_id'],
 'KSHIFT_ACCEPTANCE_PR_OBJECT_ID':pr['object_id'],
 'KSHIFT_ACCEPTANCE_OWNER_ID':'11111111-1111-4111-8111-111111111111',
 'KSHIFT_ACCEPTANCE_APPROVER_ID':'22222222-2222-4222-8222-222222222222',
}
with open(sys.argv[3],'w') as f:
  for key,value in env.items(): f.write(f'{key}={value}\n')
PY
set -a
source "$SCRATCH/local.env"
set +a
# seed-local creates a fresh local workflow; it has no remote transient boundary and is intentionally run once.
"$ROOT/target/debug/examples/pipeline_acceptance_fixture" seed-local >"$SCRATCH/seed-local.json"
wait_for_fixture_freshness bootstrap
stop_process "$SERVER_PID"; SERVER_PID=""
record_installation_rate after-bootstrap

start_server "$SCRATCH/server-evidence.log" "$ACCEPTANCE_SERVER_POLL_INTERVAL_SECONDS" evidence
env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
  KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_BINDING_ID="$KSHIFT_ACCEPTANCE_BINDING_ID" \
  "$ROOT/target/debug/examples/pipeline_acceptance_fixture" write-disabled-probe >"$SCRATCH/write-probe.json"
retry_transient_command source-docs-primary "$SCRATCH/source-docs.json" 3 \
  env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
    KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_BINDING_ID="$KSHIFT_ACCEPTANCE_BINDING_ID" \
    KSHIFT_ACCEPTANCE_COMMENT_PAGE_SIZE=1 \
    "$ROOT/target/debug/examples/pipeline_acceptance_fixture" source-docs
record_installation_rate after-source-docs
TOMBSTONE_COMMENT_ID=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["main_issue_tombstone_comment"]["id"])' "$SCRATCH/github-fixture.json")
gh api --method DELETE "repos/$SANDBOX_REPO/issues/comments/$TOMBSTONE_COMMENT_ID" >/dev/null
sleep 1
retry_transient_command source-docs-tombstone "$SCRATCH/source-docs-after-tombstone.json" 3 \
  env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
    KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_BINDING_ID="$KSHIFT_ACCEPTANCE_BINDING_ID" \
    KSHIFT_ACCEPTANCE_COMMENT_PAGE_SIZE=1 \
    "$ROOT/target/debug/examples/pipeline_acceptance_fixture" source-docs
retry_transient_command snapshot-base "$SCRATCH/snapshot-base.json" 3 \
  env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
    KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_ANCHOR_ID="$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID" \
    "$ROOT/target/debug/examples/pipeline_acceptance_fixture" pipeline

# Real repository webhook through cli/gh-webhook to a local HMAC bridge.
# This is deliberately not presented as the original GitHub App webhook path.
# The bridge only accepts a delivery that exactly matches an armed expectation.
CONNECTION_ID=$(psql "$DATABASE_URL" -Atc 'select id from kshift.github_connection limit 1')
mkdir -p "$SCRATCH/webhook-events"
BRIDGE_READY=0
for attempt in 1 2 3; do
  python3 scripts/acceptance-334/webhook_bridge.py \
    --listen "127.0.0.1:$BRIDGE_PORT" \
    --target-url "https://localhost:$WEBHOOK_PORT" \
    --ca-file "$ROOT/fixtures/tls/ca.pem" \
    --forward-secret-file "$SCRATCH/forward.secret" \
    --kshift-secret-file "$SCRATCH/kshift-webhook.secret" \
    --installation-id "$INSTALLATION_ID" \
    --installation-source local-verified-app-config \
    --repository-id 1487824413 \
    --connection-id "$CONNECTION_ID" \
    --run-id "$RUN_ID" \
    --audit-file "$SCRATCH/webhook-bridge-audit.jsonl" \
    --events-dir "$SCRATCH/webhook-events" \
    >"$SCRATCH/webhook-bridge.log" 2>&1 &
  BRIDGE_PID=$!
  OWNED_PROCESS_PIDS="$OWNED_PROCESS_PIDS $BRIDGE_PID"
  for _ in {1..60}; do
    if curl -fsS "http://127.0.0.1:$BRIDGE_PORT/health" >"$SCRATCH/webhook-bridge-health.json" 2>/dev/null; then
      if python3 - "$SCRATCH/webhook-bridge-health.json" "$RUN_ID" <<'PY'
import json,sys
value=json.load(open(sys.argv[1]))
raise SystemExit(0 if value.get('run_id') == sys.argv[2] and value.get('installation_identity_source') == 'local-verified-app-config' else 1)
PY
      then
        BRIDGE_READY=1
        break
      fi
    fi
    sleep 0.2
  done
  [[ "$BRIDGE_READY" == 1 ]] && break
  stop_process "$BRIDGE_PID"
  BRIDGE_PID=""
  [[ "$attempt" == 3 ]] && break
  BRIDGE_PORT=$(allocate_port)
done
if [[ "$BRIDGE_READY" != 1 ]]; then
  cat "$SCRATCH/webhook-bridge.log" >&2
  exit 1
fi
WEBHOOK_EVENTS="${KSHIFT_ACCEPTANCE_334_WEBHOOK_EVENTS:-*}"
gh webhook forward -E "$WEBHOOK_EVENTS" -R "$SANDBOX_REPO" \
  -U "http://127.0.0.1:$BRIDGE_PORT/hooks" -S "$(cat "$SCRATCH/forward.secret")" \
  >"$SCRATCH/webhook-forward.log" 2>&1 &
FWD_PID=$!
OWNED_PROCESS_PIDS="$OWNED_PROCESS_PIDS $FWD_PID"
FWD_READY=0
for _ in {1..80}; do
  if grep -Fq 'Forwarding Webhook events from GitHub' "$SCRATCH/webhook-forward.log"; then
    FWD_READY=1
    break
  fi
  sleep 0.25
done
if [[ "$FWD_READY" != 1 ]] || ! kill -0 "$FWD_PID" 2>/dev/null; then
  cat "$SCRATCH/webhook-forward.log" >&2
  exit 1
fi
MAIN_ISSUE_NUMBER=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["main_issue"]["number"])' "$SCRATCH/github-fixture.json")
CHILD_ISSUE_NUMBER=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["child_issue"]["number"])' "$SCRATCH/github-fixture.json")
PR_NUMBER=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["pull_request"]["number"])' "$SCRATCH/github-fixture.json")
DISCUSSION_ID=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["discussion"]["id"])' "$SCRATCH/github-fixture.json")
DISCUSSION_NUMBER=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["discussion"]["number"])' "$SCRATCH/github-fixture.json")
PR_HEAD_SHA=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["pull_request"]["head_sha"])' "$SCRATCH/github-fixture.json")
ISSUE_COMMENT_DELIVERY_ID=$(python3 -c 'import uuid;print(uuid.uuid4())')
PULL_REQUEST_DELIVERY_ID=$(python3 -c 'import uuid;print(uuid.uuid4())')
DISCUSSION_DELIVERY_ID=$(python3 -c 'import uuid;print(uuid.uuid4())')
REVIEW_DELIVERY_ID=$(python3 -c 'import uuid;print(uuid.uuid4())')
CHECK_RUN_DELIVERY_ID=$(python3 -c 'import uuid;print(uuid.uuid4())')
SOURCE_A_DELIVERY_ID=$(python3 -c 'import uuid;print(uuid.uuid4())')
APPLIED_DELIVERY_ID=$(python3 -c 'import uuid;print(uuid.uuid4())')
STALE_DELIVERY_ID=$(python3 -c 'import uuid;print(uuid.uuid4())')
DUPLICATE_DELIVERY_ID=$(python3 -c 'import uuid;print(uuid.uuid4())')
DROPPED_DELIVERY_ID=$(python3 -c 'import uuid;print(uuid.uuid4())')
INVALID_HMAC_DELIVERY_ID=$(python3 -c 'import uuid;print(uuid.uuid4())')
ORIGINAL_MAIN_BODY=$(gh api "repos/$SANDBOX_REPO/issues/$MAIN_ISSUE_NUMBER" --jq .body)
ORIGINAL_PR_TITLE=$(gh api "repos/$SANDBOX_REPO/pulls/$PR_NUMBER" --jq .title)
ORIGINAL_DISCUSSION_BODY=$(gh api graphql -f query='query($id:ID!){node(id:$id){... on Discussion{body}}}' -F id="$DISCUSSION_ID" --jq '.data.node.body')
FIXTURE_ORIGINAL_MAIN_BODY="$ORIGINAL_MAIN_BODY"
FIXTURE_ORIGINAL_PR_TITLE="$ORIGINAL_PR_TITLE"
FIXTURE_ORIGINAL_DISCUSSION_BODY="$ORIGINAL_DISCUSSION_BODY"
edit_main_issue() {
  python3 - "$1" >"$SCRATCH/main-edit.json" <<'PY'
import json,sys
print(json.dumps({'body':sys.argv[1]}))
PY
  gh api --method PATCH "repos/$SANDBOX_REPO/issues/$MAIN_ISSUE_NUMBER" --input "$SCRATCH/main-edit.json" >/dev/null
}
wait_delivery() {
  local delivery="$1" want_run="$2" want_disposition="${3:-}"
  for _ in {1..120}; do
    if [[ -f "$SCRATCH/webhook-events/$delivery.json" ]] && python3 - "$SCRATCH/webhook-events/$delivery.json" "$SCRATCH/webhook-bridge-audit.jsonl" "$delivery" "$want_run" "$want_disposition" <<'PY'
import json,sys
record=json.load(open(sys.argv[1]))
try:
    audit=[json.loads(line) for line in open(sys.argv[2]) if line.strip()]
except OSError:
    audit=[]
bridged=any(row.get('delivery_id') == sys.argv[3] and row.get('run_id') == sys.argv[4] and (not sys.argv[5] or row.get('disposition') == sys.argv[5]) for row in audit)
raise SystemExit(0 if record.get('delivery_id') == sys.argv[3] and record.get('run_id') == sys.argv[4] and bridged else 1)
PY
    then
      return 0
    fi
    sleep 0.25
  done
  return 1
}
arm_bridge() {
  local scenario="$1" delivery="$2" event="$3" issue_number="$4" action="$5" drop="$6" hold="${7:-0}" marker="${8:-$RUN_ID}"
  python3 - "$scenario" "$delivery" "$event" "$issue_number" "$action" "$drop" "$hold" "$RUN_ID" "$marker" >"$SCRATCH/bridge-arm.json" <<'PY'
import json,sys
print(json.dumps({'arm': {
    'scenario': sys.argv[1],
    'delivery_id': sys.argv[2],
    'event': sys.argv[3],
    'issue_number': int(sys.argv[4]),
    'action': sys.argv[5],
    'drop': sys.argv[6] == '1',
    'hold': sys.argv[7] == '1',
    'marker': sys.argv[9],
}}))
PY
  curl -fsS --connect-timeout 5 --max-time 10 -X POST "http://127.0.0.1:$BRIDGE_PORT/control" -H 'Content-Type: application/json' --data-binary "@$SCRATCH/bridge-arm.json" >/dev/null
}
edit_pr_title() {
  python3 - "$1" >"$SCRATCH/pr-edit.json" <<'PY'
import json,sys
print(json.dumps({'title':sys.argv[1]}))
PY
  gh api --method PATCH "repos/$SANDBOX_REPO/pulls/$PR_NUMBER" --input "$SCRATCH/pr-edit.json" >/dev/null
}
edit_discussion_body() {
  python3 - "$SCRATCH/github-fixture.json" "$1" >"$SCRATCH/discussion-edit.json" <<'PY'
import json,sys
fixture=json.load(open(sys.argv[1]))
print(json.dumps({'query':'mutation($id:ID!,$body:String!){updateDiscussion(input:{discussionId:$id,body:$body}){discussion{id body updatedAt}}}','variables':{'id':fixture['discussion']['id'],'body':sys.argv[2]}}))
PY
  gh api graphql --input "$SCRATCH/discussion-edit.json" >/dev/null
}

# Each probe is armed with its exact delivery, event, issue/PR number and action.
arm_bridge issue_comment "$ISSUE_COMMENT_DELIVERY_ID" issue_comment "$MAIN_ISSUE_NUMBER" created 0 0 "Kshift #334 webhook issue_comment probe $RUN_ID"
gh api --method POST "repos/$SANDBOX_REPO/issues/$MAIN_ISSUE_NUMBER/comments" --input - >"$SCRATCH/webhook-issue-comment.json" <<JSON
{"body":"Kshift #334 webhook issue_comment probe $RUN_ID"}
JSON
wait_delivery "$ISSUE_COMMENT_DELIVERY_ID" "$RUN_ID" accepted_by_kshift
SOURCE_VERSION_ISSUE_COMMENT=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["updated_at"])' "$SCRATCH/webhook-issue-comment.json")

arm_bridge pull_request "$PULL_REQUEST_DELIVERY_ID" pull_request "$PR_NUMBER" edited 0 0 "acceptance-webhook-probe-$RUN_ID"
edit_pr_title "$ORIGINAL_PR_TITLE acceptance-webhook-probe-$RUN_ID"
wait_delivery "$PULL_REQUEST_DELIVERY_ID" "$RUN_ID" accepted_by_kshift
SOURCE_VERSION_PULL_REQUEST=$(gh api "repos/$SANDBOX_REPO/pulls/$PR_NUMBER" --jq .updated_at)

arm_bridge discussion "$DISCUSSION_DELIVERY_ID" discussion "$DISCUSSION_NUMBER" edited 0 0 "acceptance-discussion-webhook-probe=$RUN_ID"
edit_discussion_body "$ORIGINAL_DISCUSSION_BODY"$'\n\nacceptance-discussion-webhook-probe='"$RUN_ID"
wait_delivery "$DISCUSSION_DELIVERY_ID" "$RUN_ID" accepted_by_kshift
SOURCE_VERSION_DISCUSSION=$(gh api graphql -f query='query($id:ID!){node(id:$id){... on Discussion{updatedAt}}}' -F id="$DISCUSSION_ID" --jq '.data.node.updatedAt')

arm_bridge pull_request_review "$REVIEW_DELIVERY_ID" pull_request_review "$PR_NUMBER" submitted 0 0 "Kshift #334 real pull_request_review delivery probe $RUN_ID"
gh api --method POST "repos/$SANDBOX_REPO/pulls/$PR_NUMBER/reviews" \
  -f commit_id="$PR_HEAD_SHA" -f event=COMMENT -f body="Kshift #334 real pull_request_review delivery probe $RUN_ID" \
  >"$SCRATCH/pull-review-probe.json"
wait_delivery "$REVIEW_DELIVERY_ID" "$RUN_ID" accepted_by_kshift
SOURCE_VERSION_REVIEW=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["submitted_at"])' "$SCRATCH/pull-review-probe.json")

CHECK_RUN_PROBE_RC=1
SOURCE_VERSION_CHECK_RUN=""
arm_bridge check_run "$CHECK_RUN_DELIVERY_ID" check_run "$PR_NUMBER" completed 0 0 "Kshift #334 webhook check_run probe $RUN_ID"
set +e
gh api --method POST "repos/$SANDBOX_REPO/check-runs" \
  -f name="Kshift #334 webhook check_run probe $RUN_ID" -f head_sha="$PR_HEAD_SHA" \
  -f status=completed -f conclusion=success >"$SCRATCH/check-run-probe.json" 2>"$SCRATCH/check-run-probe.stderr"
CHECK_RUN_PROBE_RC=$?
set -e
if [[ "$CHECK_RUN_PROBE_RC" == 0 ]]; then
  if ! wait_delivery "$CHECK_RUN_DELIVERY_ID" "$RUN_ID" accepted_by_kshift; then
    CHECK_RUN_PROBE_RC=2
  fi
fi
if [[ "$CHECK_RUN_PROBE_RC" == 0 ]]; then
  SOURCE_VERSION_CHECK_RUN=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1])).get("completed_at") or "")' "$SCRATCH/check-run-probe.json")
fi

# Create source A, then source B. Replaying A after B exercises the exact stale path.
arm_bridge source_a "$SOURCE_A_DELIVERY_ID" issues "$MAIN_ISSUE_NUMBER" edited 0 1 "acceptance-ordering=A-$RUN_ID"
edit_main_issue "$ORIGINAL_MAIN_BODY"$'\n\nacceptance-ordering=A-'"$RUN_ID"
wait_delivery "$SOURCE_A_DELIVERY_ID" "$RUN_ID" held_for_ordering_test
SOURCE_VERSION_A=$(gh api "repos/$SANDBOX_REPO/issues/$MAIN_ISSUE_NUMBER" --jq .updated_at)
sleep 1.2

arm_bridge applied "$APPLIED_DELIVERY_ID" issues "$MAIN_ISSUE_NUMBER" edited 0 0 "acceptance-ordering=B-$RUN_ID"
edit_main_issue "$ORIGINAL_MAIN_BODY"$'\n\nacceptance-ordering=B-'"$RUN_ID"
wait_delivery "$APPLIED_DELIVERY_ID" "$RUN_ID" accepted_by_kshift
SOURCE_VERSION_B=$(gh api "repos/$SANDBOX_REPO/issues/$MAIN_ISSUE_NUMBER" --jq .updated_at)
python3 - "$SOURCE_VERSION_A" "$SOURCE_VERSION_B" <<'PY'
import sys
from datetime import datetime
a=datetime.fromisoformat(sys.argv[1].replace('Z','+00:00'))
b=datetime.fromisoformat(sys.argv[2].replace('Z','+00:00'))
raise SystemExit(0 if b > a else 1)
PY

arm_bridge stale "$STALE_DELIVERY_ID" issues "$MAIN_ISSUE_NUMBER" edited 0 0 "acceptance-ordering=A-$RUN_ID"
python3 scripts/acceptance-334/replay_event.py "$SCRATCH/webhook-events/$SOURCE_A_DELIVERY_ID.json" --bridge-url "http://127.0.0.1:$BRIDGE_PORT" --delivery-id "$STALE_DELIVERY_ID" >"$SCRATCH/replay-stale.json"
wait_delivery "$STALE_DELIVERY_ID" "$RUN_ID" accepted_by_kshift

arm_bridge duplicate "$DUPLICATE_DELIVERY_ID" issues "$MAIN_ISSUE_NUMBER" edited 0 0 "acceptance-ordering=B-$RUN_ID"
python3 scripts/acceptance-334/replay_event.py "$SCRATCH/webhook-events/$APPLIED_DELIVERY_ID.json" --bridge-url "http://127.0.0.1:$BRIDGE_PORT" --delivery-id "$DUPLICATE_DELIVERY_ID" >"$SCRATCH/replay-duplicate.json"
wait_delivery "$DUPLICATE_DELIVERY_ID" "$RUN_ID" accepted_by_kshift

# Invalid HMAC is intentionally rejected before it can consume an armed target.
python3 scripts/acceptance-334/replay_event.py "$SCRATCH/webhook-events/$APPLIED_DELIVERY_ID.json" --bridge-url "http://127.0.0.1:$BRIDGE_PORT" --delivery-id "$INVALID_HMAC_DELIVERY_ID" --tamper-signature >"$SCRATCH/replay-invalid-hmac.json"

arm_bridge dropped "$DROPPED_DELIVERY_ID" issues "$MAIN_ISSUE_NUMBER" edited 1 0 "acceptance-delivery=missed-$RUN_ID"
edit_main_issue "$ORIGINAL_MAIN_BODY"$'\n\nacceptance-delivery=missed-'"$RUN_ID"
wait_delivery "$DROPPED_DELIVERY_ID" "$RUN_ID" dropped_for_reconcile_test
SOURCE_VERSION_DROPPED=$(gh api "repos/$SANDBOX_REPO/issues/$MAIN_ISSUE_NUMBER" --jq .updated_at)
BEFORE_SOURCE_VERSION=$(psql "$DATABASE_URL" -Atc "select source_version from kshift.github_external_object where id='$KSHIFT_ACCEPTANCE_MAIN_ISSUE_OBJECT_ID'")
BEFORE_PROJECTION_REVISION=$(psql "$DATABASE_URL" -Atc 'select projection_revision from kshift.github_project_binding limit 1')
BEFORE_SCAN_GENERATION=$(psql "$DATABASE_URL" -Atc "select scan_generation from kshift.github_sync_state where binding_id='$KSHIFT_ACCEPTANCE_BINDING_ID'")
[[ "$BEFORE_SOURCE_VERSION" != "$SOURCE_VERSION_DROPPED" ]]

python3 - "$SCRATCH/webhook-expectations.json" "$RUN_ID" "$MAIN_ISSUE_NUMBER" "$PR_NUMBER" "$DISCUSSION_NUMBER" "$INSTALLATION_ID" 1487824413 \
  "$ISSUE_COMMENT_DELIVERY_ID" "$SOURCE_VERSION_ISSUE_COMMENT" \
  "$PULL_REQUEST_DELIVERY_ID" "$SOURCE_VERSION_PULL_REQUEST" \
  "$DISCUSSION_DELIVERY_ID" "$SOURCE_VERSION_DISCUSSION" \
  "$REVIEW_DELIVERY_ID" "$SOURCE_VERSION_REVIEW" \
  "$CHECK_RUN_DELIVERY_ID" "$SOURCE_VERSION_CHECK_RUN" "$CHECK_RUN_PROBE_RC" \
  "$SOURCE_A_DELIVERY_ID" "$SOURCE_VERSION_A" \
  "$APPLIED_DELIVERY_ID" "$SOURCE_VERSION_B" \
  "$STALE_DELIVERY_ID" "$SOURCE_VERSION_A" \
  "$DUPLICATE_DELIVERY_ID" "$SOURCE_VERSION_B" \
  "$DROPPED_DELIVERY_ID" "$SOURCE_VERSION_DROPPED" \
  "$INVALID_HMAC_DELIVERY_ID" "$SOURCE_VERSION_B" "$BEFORE_SOURCE_VERSION" <<'PY'
import json,sys
(out, run_id, issue_number, pr_number, discussion_number, installation_id, repository_id,
 issue_comment_id, issue_comment_version, pull_request_id, pull_request_version,
 discussion_id, discussion_version, review_id, review_version, check_id, check_version,
 check_rc, source_a_id, source_a_version, applied_id, applied_version, stale_id, stale_version, duplicate_id,
 duplicate_version, dropped_id, dropped_version, invalid_id, invalid_version,
 source_before) = sys.argv[1:]
common = {
    'repository_id': int(repository_id),
    'installation_id': int(installation_id),
    'forwarder_hmac_valid': True,
    'delivery_present': True,
}
def row(delivery_id, event, number, action, source_version, bridge, kshift, **extra):
    return {**common, 'delivery_id': delivery_id, 'event': event, 'issue_number': int(number), 'action': action,
            'source_version': source_version, 'expected_bridge_disposition': bridge,
            'expected_kshift_disposition': kshift, **extra}
deliveries = {
    'issue_comment': row(issue_comment_id, 'issue_comment', issue_number, 'created', issue_comment_version, 'accepted_by_kshift', 'reconcile_required'),
    'pull_request': row(pull_request_id, 'pull_request', pr_number, 'edited', pull_request_version, 'accepted_by_kshift', 'applied'),
    'discussion': row(discussion_id, 'discussion', discussion_number, 'edited', discussion_version, 'accepted_by_kshift', 'applied'),
    'pull_request_review': row(review_id, 'pull_request_review', pr_number, 'submitted', review_version, 'accepted_by_kshift', 'applied'),
    'source_a': row(source_a_id, 'issues', issue_number, 'edited', source_a_version, 'held_for_ordering_test', None, delivery_present=False),
    'applied': row(applied_id, 'issues', issue_number, 'edited', applied_version, 'accepted_by_kshift', 'applied'),
    'stale': row(stale_id, 'issues', issue_number, 'edited', stale_version, 'accepted_by_kshift', 'stale'),
    'duplicate': row(duplicate_id, 'issues', issue_number, 'edited', duplicate_version, 'accepted_by_kshift', 'duplicate'),
    'dropped': row(dropped_id, 'issues', issue_number, 'edited', dropped_version, 'dropped_for_reconcile_test', None, delivery_present=False),
    'invalid_hmac': row(invalid_id, 'issues', issue_number, 'edited', invalid_version, 'rejected', None, forwarder_hmac_valid=False, delivery_present=False, expected_http_status=401),
    'check_run': row(check_id, 'check_run', pr_number, 'completed', check_version or '', 'accepted_by_kshift', 'applied', required=False),
}
if int(check_rc) != 0:
    deliveries['check_run'].update({'delivery_present': False, 'expected_bridge_disposition': 'limited_out_of_scope', 'expected_kshift_disposition': None})
deliveries['source_a']['installation_id'] = None
deliveries['dropped']['installation_id'] = None
if int(check_rc) != 0:
    deliveries['check_run']['installation_id'] = None
payload = {
    'schema': 'kshift.acceptance-334.webhook-expectations.v1',
    'run_id': run_id,
    'installation_identity_source': 'local-verified-app-config',
    'deliveries': deliveries,
    'expected_reconcile_required_delivery_ids': sorted(str(item.get('delivery_id')) for item in deliveries.values() if item.get('expected_kshift_disposition') == 'reconcile_required'),
    'reconcile': {'delivery_id': dropped_id, 'source_version_before': source_before, 'source_version_after': dropped_version},
}
with open(out, 'w') as handle:
    json.dump(payload, handle, indent=2, sort_keys=True)
PY
retry_transient_command reconcile "$SCRATCH/reconcile.json" 3 \
  env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
    KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_BINDING_ID="$KSHIFT_ACCEPTANCE_BINDING_ID" \
    "$ROOT/target/debug/examples/pipeline_acceptance_fixture" reconcile
for _ in {1..180}; do
  AFTER_SOURCE_VERSION=$(psql "$DATABASE_URL" -Atc "select source_version from kshift.github_external_object where id='$KSHIFT_ACCEPTANCE_MAIN_ISSUE_OBJECT_ID'")
  [[ "$AFTER_SOURCE_VERSION" == "$SOURCE_VERSION_DROPPED" ]] && break
  sleep 1
done
AFTER_PROJECTION_REVISION=$(psql "$DATABASE_URL" -Atc 'select projection_revision from kshift.github_project_binding limit 1')
AFTER_SCAN_GENERATION=$(psql "$DATABASE_URL" -Atc "select scan_generation from kshift.github_sync_state where binding_id='$KSHIFT_ACCEPTANCE_BINDING_ID'")

# Build the actual result strictly by joining immutable expectations to audit and PostgreSQL rows.
python3 - "$DATABASE_URL" "$SCRATCH/reconcile.json" "$BEFORE_PROJECTION_REVISION" "$AFTER_PROJECTION_REVISION" "$BEFORE_SOURCE_VERSION" "$AFTER_SOURCE_VERSION" \
  "$BEFORE_SCAN_GENERATION" "$AFTER_SCAN_GENERATION" \
  "$SCRATCH/webhook-bridge-audit.jsonl" "$SCRATCH/replay-invalid-hmac.json" "$SCRATCH/webhook-expectations.json" \
  "$SCRATCH/check-run-probe.json" "$SCRATCH/bootstrap.json" "$RUN_ID" "$SCRATCH/webhook-summary.json" <<'PY'
import json,subprocess,sys
(url, reconcile, before_rev, after_rev, before_ver, after_ver, before_scan, after_scan, bridge_audit, invalid_hmac_path, expectations_path,
 check_run_path, bootstrap_path, run_id, out) = sys.argv[1:]
expectations = json.load(open(expectations_path))
bootstrap = json.load(open(bootstrap_path))
def optional_json(path):
    try:
        return json.load(open(path))
    except (OSError, json.JSONDecodeError):
        return {}
bridge_rows = [json.loads(line) for line in open(bridge_audit) if line.strip()]
deliveries = json.loads(subprocess.check_output([
    'psql', url, '-Atc',
    "select coalesce(json_agg(row_to_json(x)),'[]'::json) from (select delivery_id,event_name,disposition,projection_revision,received_at from kshift.github_delivery order by received_at) x"
], text=True).strip() or '[]')
delivery_by_id = {str(row.get('delivery_id')): row for row in deliveries}
bridge_by_id = {}
for row in bridge_rows:
    bridge_by_id.setdefault(str(row.get('delivery_id')), []).append(row)
invalid_hmac = json.load(open(invalid_hmac_path))
actual_by_name = {}
checks = {}
for name, expected in expectations['deliveries'].items():
    if name == 'invalid_hmac':
        actual = {
            'delivery_id': expected['delivery_id'], 'event': expected['event'],
            'issue_number': expected['issue_number'], 'action': expected['action'],
            'source_version': expected['source_version'], 'repository_id': expected['repository_id'],
            'installation_id': expected['installation_id'], 'forwarder_hmac_valid': False,
            'bridge_disposition': 'rejected', 'kshift_disposition': None,
            'delivery_present': False, 'status': invalid_hmac.get('status'),
            'bridge_audit_present': bool(bridge_by_id.get(expected['delivery_id'])),
            'delivery_ledger_present': expected['delivery_id'] in delivery_by_id,
        }
        checks[name] = (
            invalid_hmac.get('status') == 401
            and invalid_hmac.get('accepted') is False
            and not actual['bridge_audit_present']
            and not actual['delivery_ledger_present']
        )
    else:
        matches = [row for row in bridge_by_id.get(expected['delivery_id'], []) if row.get('run_id') == run_id]
        bridge = matches[0] if len(matches) == 1 else {}
        delivery = delivery_by_id.get(expected['delivery_id'])
        actual = {
            'delivery_id': expected['delivery_id'], 'event': bridge.get('event'),
            'issue_number': bridge.get('issue_number'), 'action': bridge.get('action'),
            'source_version': bridge.get('source_version'), 'repository_id': bridge.get('repository_id'),
            'installation_id': bridge.get('installation_id'),
            'forwarder_hmac_valid': bridge.get('forwarder_signature_valid') is True,
            'bridge_disposition': bridge.get('disposition'),
            'kshift_disposition': (delivery or {}).get('disposition'),
            'delivery_present': delivery is not None,
            'installation_identity_source': bridge.get('installation_identity_source'),
            'status': bridge.get('status'),
        }
        fields = ('delivery_id','event','issue_number','action','source_version','repository_id','installation_id','forwarder_hmac_valid','delivery_present')
        checks[name] = bool(
            len(matches) == 1
            and all(actual.get(field) == expected.get(field) for field in fields)
            and actual['bridge_disposition'] == expected['expected_bridge_disposition']
            and actual['kshift_disposition'] == expected['expected_kshift_disposition']
            and actual['installation_identity_source'] == 'local-verified-app-config'
        )
        if expected.get('required') is False and not matches:
            checks[name] = True
            continue
    actual_by_name[name] = actual
reconcile_expected = expectations['reconcile']
reconcile_response = json.load(open(reconcile))
reconcile_ok = (
    before_ver == reconcile_expected['source_version_before']
    and after_ver == reconcile_expected['source_version_after']
    and int(after_rev) > int(before_rev)
    and reconcile_response.get('binding_id') == (bootstrap.get('binding') or {}).get('binding_id')
    and int(after_scan) > int(before_scan)
    and int(reconcile_response.get('scan_generation', -1)) == int(before_scan)
)
required_events = sorted({item['event'] for name,item in expectations['deliveries'].items() if item.get('required', True) and name != 'invalid_hmac'})
summary = {
    'schema': 'kshift.acceptance-334.webhook-summary.v2',
    'run_id': run_id,
    'installation_identity_source': 'local-verified-app-config' if all(
        row.get('installation_identity_source') == 'local-verified-app-config'
        for row in bridge_rows if row.get('disposition') != 'ignored_ping'
    ) else 'unknown',
    'bridge_classification': 'repository_webhook_bridge',
    'delivery_bindings': actual_by_name,
    'event_types': required_events,
    'check_run_probe_created': bool(optional_json(check_run_path).get('id')),
    'checks': {
        'applied': checks.get('applied', False),
        'duplicate': checks.get('duplicate', False),
        'stale': checks.get('stale', False),
        'dropped': checks.get('dropped', False),
        'invalid_hmac_rejected': checks.get('invalid_hmac', False),
        'forwarder_hmac_valid': all(row.get('forwarder_signature_valid') is True for row in bridge_rows if row.get('disposition') not in {'ignored_ping', 'rejected_unmatched_delivery'}),
        'reconcile_caught_up': reconcile_ok,
    },
    'reconcile_delivery_id': reconcile_expected['delivery_id'],
    'source_version_before': reconcile_expected['source_version_before'],
    'source_version_after': reconcile_expected['source_version_after'],
    'actual_source_version_before': before_ver,
    'actual_source_version_after': after_ver,
    'deliveries': deliveries,
    'observed_reconcile_required_delivery_ids': sorted(str(row.get('delivery_id')) for row in deliveries if row.get('disposition') == 'reconcile_required'),
    'reconcile_response': reconcile_response,
    'bootstrap_installation_id': (bootstrap.get('connection') or {}).get('installation_id'),
    'bootstrap_app_id': (bootstrap.get('connection') or {}).get('app_id'),
    'bootstrap_connection_id': (bootstrap.get('connection') or {}).get('connection_id'),
    'bootstrap_repository_id': ((bootstrap.get('binding') or {}).get('repository') or {}).get('repository_id'),
    'projection_before_reconcile': int(before_rev),
    'projection_after_reconcile': int(after_rev),
    'scan_generation_before': int(before_scan),
    'scan_generation_after': int(after_scan),
}
with open(out, 'w') as handle:
    json.dump(summary, handle, indent=2, sort_keys=True)
if not all(summary['checks'].values()) or not all(checks.values()):
    raise SystemExit(f"webhook expectations failed: checks={summary['checks']} per_delivery={checks}")
PY

stop_process "$FWD_PID"; FWD_PID=""
stop_process "$BRIDGE_PID"; BRIDGE_PID=""
record_installation_rate after-webhook

# Prove the issue_comment reconciliation request was followed by a readable
# Source Reader refresh rather than only accepting the delivery disposition.
retry_transient_command source-docs-after-webhook "$SCRATCH/source-docs-after-webhook.json" 3 \
  env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
    KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_BINDING_ID="$KSHIFT_ACCEPTANCE_BINDING_ID" \
    KSHIFT_ACCEPTANCE_COMMENT_PAGE_SIZE=1 \
    "$ROOT/target/debug/examples/pipeline_acceptance_fixture" source-docs

# Establish a complete, untruncated baseline before injecting independent faults.
retry_transient_command reconcile-baseline "$SCRATCH/reconcile-baseline.json" 3 \
  env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
    KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_BINDING_ID="$KSHIFT_ACCEPTANCE_BINDING_ID" \
    "$ROOT/target/debug/examples/pipeline_acceptance_fixture" reconcile
wait_for_fixture_freshness baseline

# FAIL: mutate the real Discussion body, re-read the provider, then restore it.
ORIGINAL_DISCUSSION_BODY=$(psql "$DATABASE_URL" -Atc "select body_markdown from kshift.github_source_document where object_id='$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID'")
FAIL_DISCUSSION_BODY=$'## 缺少契约字段\nThis body intentionally omits the required problem, impact, and reproduction fields.'
python3 - "$SCRATCH/github-fixture.json" "$SCRATCH/discussion-fail.json" "$FAIL_DISCUSSION_BODY" <<'PY'
import json,sys
fixture=json.load(open(sys.argv[1]))
with open(sys.argv[2],'w') as handle:
    json.dump({'query':'mutation($id:ID!,$body:String!){updateDiscussion(input:{discussionId:$id,body:$body}){discussion{id body updatedAt}}}','variables':{'id':fixture['discussion']['id'],'body':sys.argv[3]}},handle)
PY
gh api graphql --input "$SCRATCH/discussion-fail.json" >"$SCRATCH/discussion-fail-response.json"
python3 - "$SCRATCH/discussion-fail-response.json" <<'PY'
import json,sys
body=(json.load(open(sys.argv[1])).get('data') or {}).get('updateDiscussion',{}).get('discussion',{}).get('body')
raise SystemExit(0 if body and 'intentionally omits the required problem' in body else 1)
PY
sleep 2
retry_transient_command source-docs-fail "$SCRATCH/source-docs-fail.json" 3 \
  env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
    KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_BINDING_ID="$KSHIFT_ACCEPTANCE_BINDING_ID" \
    KSHIFT_ACCEPTANCE_COMMENT_PAGE_SIZE=1 \
    "$ROOT/target/debug/examples/pipeline_acceptance_fixture" source-docs
python3 - "$SCRATCH/source-docs-fail.json" "$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID" "$FAIL_DISCUSSION_BODY" <<'PY'
import hashlib,json,sys
rows=(json.load(open(sys.argv[1])).get('sources') or [])
expected=hashlib.sha256(sys.argv[3].encode()).hexdigest()
raise SystemExit(0 if any(row.get('object_id') == sys.argv[2] and row.get('body_sha256') == expected for row in rows) else 1)
PY
# Keep the FAIL body in the provider while settling the Source Reader's queued
# reconcile; otherwise backfill truncation would mask the independent FAIL fault.
retry_transient_command reconcile-fail-fault "$SCRATCH/reconcile-fail-fault.json" 3 \
  env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
    KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_BINDING_ID="$KSHIFT_ACCEPTANCE_BINDING_ID" \
    "$ROOT/target/debug/examples/pipeline_acceptance_fixture" reconcile
wait_for_fixture_freshness fail-fault
retry_transient_command snapshot-fail "$SCRATCH/snapshot-fail.json" 3 \
  env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
    KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_ANCHOR_ID="$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID" \
    "$ROOT/target/debug/examples/pipeline_acceptance_fixture" pipeline
python3 - "$SCRATCH/github-fixture.json" "$ORIGINAL_DISCUSSION_BODY" "$SCRATCH/discussion-restore.json" <<'PY'
import json,sys
fixture=json.load(open(sys.argv[1]))
with open(sys.argv[3],'w') as handle:
    json.dump({'query':'mutation($id:ID!,$body:String!){updateDiscussion(input:{discussionId:$id,body:$body}){discussion{id body updatedAt}}}','variables':{'id':fixture['discussion']['id'],'body':sys.argv[2]}},handle)
PY
gh api graphql --input "$SCRATCH/discussion-restore.json" >"$SCRATCH/discussion-restore-response.json"
python3 - "$SCRATCH/discussion-restore-response.json" "$ORIGINAL_DISCUSSION_BODY" <<'PY'
import json,sys
body=(json.load(open(sys.argv[1])).get('data') or {}).get('updateDiscussion',{}).get('discussion',{}).get('body')
raise SystemExit(0 if body == sys.argv[2] else 1)
PY
sleep 2
retry_transient_command source-docs-restored "$SCRATCH/source-docs-restored.json" 3 \
  env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
    KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_BINDING_ID="$KSHIFT_ACCEPTANCE_BINDING_ID" \
    KSHIFT_ACCEPTANCE_COMMENT_PAGE_SIZE=1 \
    "$ROOT/target/debug/examples/pipeline_acceptance_fixture" source-docs
python3 - "$SCRATCH/source-docs-restored.json" "$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID" "$ORIGINAL_DISCUSSION_BODY" <<'PY'
import hashlib,json,sys
rows=(json.load(open(sys.argv[1])).get('sources') or [])
expected=hashlib.sha256(sys.argv[3].encode()).hexdigest()
raise SystemExit(0 if any(row.get('object_id') == sys.argv[2] and row.get('body_sha256') == expected for row in rows) else 1)
PY

# Source Reader can queue reconcile when the provider version changed. Settle it
# before injecting source-freshness faults so backfill truncation cannot mask them.
retry_transient_command reconcile-restored "$SCRATCH/reconcile-restored.json" 3 \
  env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
    KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_BINDING_ID="$KSHIFT_ACCEPTANCE_BINDING_ID" \
    "$ROOT/target/debug/examples/pipeline_acceptance_fixture" reconcile
wait_for_fixture_freshness restored

# STALE and truncation fault injection, each captured from a fresh RPC read.
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q -c "UPDATE kshift.github_source_document SET fetched_at=now()-interval '2 hours' WHERE object_id='$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID'"
retry_transient_command snapshot-stale "$SCRATCH/snapshot-stale.json" 3 \
  env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
    KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_ANCHOR_ID="$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID" \
    "$ROOT/target/debug/examples/pipeline_acceptance_fixture" pipeline
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q -c "UPDATE kshift.github_source_document SET fetched_at=now(),is_truncated=true WHERE object_id='$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID'"
retry_transient_command snapshot-truncated "$SCRATCH/snapshot-truncated.json" 3 \
  env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
    KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_ANCHOR_ID="$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID" \
    "$ROOT/target/debug/examples/pipeline_acceptance_fixture" pipeline
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q -c "UPDATE kshift.github_source_document SET is_truncated=false,fetched_at=now() WHERE object_id='$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID'"

# Cycle injection: child -> main reverse parent edge.
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q -c "INSERT INTO kshift.github_object_relation(id,binding_id,source_object_id,target_external_object_id,target_object_id,relation_kind,authority,created_at) VALUES(gen_random_uuid(),'$KSHIFT_ACCEPTANCE_BINDING_ID','$KSHIFT_ACCEPTANCE_CHILD_ISSUE_OBJECT_ID','$KSHIFT_ACCEPTANCE_MAIN_ISSUE_EXTERNAL_ID','$KSHIFT_ACCEPTANCE_MAIN_ISSUE_OBJECT_ID','parent_of','kshift_local',now())"
retry_transient_command snapshot-cycle "$SCRATCH/snapshot-cycle.json" 3 \
  env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
    KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_ANCHOR_ID="$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID" \
    "$ROOT/target/debug/examples/pipeline_acceptance_fixture" pipeline
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q -c "DELETE FROM kshift.github_object_relation WHERE source_object_id='$KSHIFT_ACCEPTANCE_CHILD_ISSUE_OBJECT_ID' AND target_object_id='$KSHIFT_ACCEPTANCE_MAIN_ISSUE_OBJECT_ID' AND relation_kind='parent_of' AND authority='kshift_local'"

# Multi-anchor injection uses one synthetic, clearly labeled DB-only PR object so
# the fault is deterministic even when the sandbox has no other open PR.
MULTI_PR_ID=$(python3 -c 'import uuid;print(uuid.uuid4())')
MULTI_PR_DIGEST=$(printf '%s' "$RUN_ID-multi-pr" | shasum -a 256 | awk '{print $1}')
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q -c "INSERT INTO kshift.github_external_object(id,binding_id,kind,external_object_id,source_version,payload_digest,title,workflow_state,author_login,source_url,external_updated_at,last_synced_at,freshness,metadata,is_truncated,visibility,created_at,updated_at) VALUES('$MULTI_PR_ID','$KSHIFT_ACCEPTANCE_BINDING_ID','pull_request','synthetic-multi-pr-$RUN_ID','$RUN_ID',decode('$MULTI_PR_DIGEST','hex'),'Synthetic multiple-PR fault','open','wyz541','https://github.com/wyz541/Kshift-288-sandbox/pull/0',now(),now(),'fresh','{\"number\":999,\"head_sha\":\"synthetic\",\"draft\":false,\"body\":\"synthetic fault\"}',false,'visible',now(),now())"
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q -c "INSERT INTO kshift.github_object_relation(id,binding_id,source_object_id,target_external_object_id,target_object_id,relation_kind,authority,created_at) VALUES(gen_random_uuid(),'$KSHIFT_ACCEPTANCE_BINDING_ID','$MULTI_PR_ID','$KSHIFT_ACCEPTANCE_CHILD_ISSUE_EXTERNAL_ID','$KSHIFT_ACCEPTANCE_CHILD_ISSUE_OBJECT_ID','linked_issue','kshift_local',now())"
retry_transient_command snapshot-multi "$SCRATCH/snapshot-multi.json" 3 \
  env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
    KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_ANCHOR_ID="$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID" \
    "$ROOT/target/debug/examples/pipeline_acceptance_fixture" pipeline
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q -c "DELETE FROM kshift.github_external_object WHERE id='$MULTI_PR_ID'"

# Live project permission and wrong-project isolation.
# These commands are intentionally expected to fail semantically; they are not retried.
set +e
env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OUTSIDER_TOKEN" \
  KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_ANCHOR_ID="$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID" \
  "$ROOT/target/debug/examples/pipeline_acceptance_fixture" pipeline >"$SCRATCH/isolation-outsider.json" 2>"$SCRATCH/isolation-outsider.stderr"
OUTSIDER_RC=$?
set -e
WRONG_PROJECT=$(python3 -c 'import uuid; print(uuid.uuid4())')
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q -c "INSERT INTO kshift.project(id,name,time_zone,current_revision,created_by,created_at,updated_at) VALUES('$WRONG_PROJECT','Wrong Project','UTC',1,'$OWNER_ID',now(),now())"
set +e
env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
  KSHIFT_ACCEPTANCE_PROJECT_ID="$WRONG_PROJECT" KSHIFT_ACCEPTANCE_ANCHOR_ID="$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID" \
  "$ROOT/target/debug/examples/pipeline_acceptance_fixture" pipeline >"$SCRATCH/isolation-wrong-project.json" 2>"$SCRATCH/isolation-wrong-project.stderr"
WRONG_RC=$?
set -e
python3 - "$OUTSIDER_RC" "$WRONG_RC" "$SCRATCH/isolation-outsider.stderr" "$SCRATCH/isolation-wrong-project.stderr" "$SCRATCH/isolation-outsider.json" "$SCRATCH/isolation-wrong-project.json" <<'PY' >"$SCRATCH/isolation.json"
import json,os,sys
outsider=open(sys.argv[3]).read().lower(); wrong=open(sys.argv[4]).read().lower()
permission='permission denied' in outsider or 'permission_denied' in outsider or 'permissiondenied' in outsider
not_found='not found' in wrong or 'not_found' in wrong or 'notfound' in wrong
wrong_permission='permission denied' in wrong or 'permission_denied' in wrong or 'permissiondenied' in wrong
outsider_data_absent=os.path.getsize(sys.argv[5]) == 0
wrong_data_absent=os.path.getsize(sys.argv[6]) == 0
wrong_blocked=int(sys.argv[2])!=0 and (not_found or wrong_permission) and wrong_data_absent
print(json.dumps({
  'permission_denied': int(sys.argv[1])!=0 and permission and outsider_data_absent,
  'permission_exit': int(sys.argv[1]),
  'permission_error_observed': permission,
  'permission_data_absent': outsider_data_absent,
  'wrong_project_blocked': wrong_blocked,
  'wrong_project_not_found': not_found,
  'wrong_project_permission_denied': wrong_permission,
  'wrong_project_exit': int(sys.argv[2]),
  'wrong_project_data_absent': wrong_data_absent,
  'not_found_error_observed': not_found,
},indent=2))
PY

retry_transient_command reconcile-final-freshness "$SCRATCH/reconcile-final-freshness.json" 3 \
  env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
    KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_BINDING_ID="$KSHIFT_ACCEPTANCE_BINDING_ID" \
    "$ROOT/target/debug/examples/pipeline_acceptance_fixture" reconcile
wait_for_fixture_freshness final

# MCP reads the same selected anchor.
printf '%s\n' "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":\"get_delivery_pipeline\",\"arguments\":{\"project_id\":\"$KSHIFT_ACCEPTANCE_PROJECT_ID\",\"anchor_object_id\":\"$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID\"}}}" | \
  env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
  "$ROOT/target/debug/kshift-mcp" >"$SCRATCH/mcp-response.json"
retry_transient_command snapshot-final-backend "$SCRATCH/snapshot-final-backend.json" 3 \
  env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
    KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_ANCHOR_ID="$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID" \
    "$ROOT/target/debug/examples/pipeline_acceptance_fixture" pipeline
retry_transient_command workflow-consistency "$SCRATCH/workflow-consistency.json" 3 \
  env KSHIFT_DATABASE_URL="$DATABASE_URL" \
    KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" \
    KSHIFT_ACCEPTANCE_BINDING_ID="$KSHIFT_ACCEPTANCE_BINDING_ID" \
    KSHIFT_ACCEPTANCE_DISCUSSION_EXTERNAL_ID="$KSHIFT_ACCEPTANCE_DISCUSSION_EXTERNAL_ID" \
    "$ROOT/target/debug/examples/pipeline_acceptance_fixture" workflow-consistency

# PostgreSQL evidence snapshot. The validator consumes the selected fixture
# comment identities and relations, not just aggregate counts.
python3 - "$DATABASE_URL" "$SCRATCH/github-fixture.json" "$SCRATCH/webhook-issue-comment.json" "$KSHIFT_ACCEPTANCE_BINDING_ID" "$KSHIFT_ACCEPTANCE_MAIN_ISSUE_OBJECT_ID" "$KSHIFT_ACCEPTANCE_PROJECT_ID" "$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID" "$KSHIFT_ACCEPTANCE_CHILD_ISSUE_OBJECT_ID" "$KSHIFT_ACCEPTANCE_PR_OBJECT_ID" "$SCRATCH/postgres-summary.json" <<'PY'
import json
import subprocess
import sys

url, fixture_path, webhook_comment_path, binding_id, main_object_id, project_id, discussion_object_id, child_object_id, pr_object_id, output = sys.argv[1:]
fixture = json.load(open(fixture_path))
webhook_comment = json.load(open(webhook_comment_path))

def query(sql: str):
    raw = subprocess.check_output(["psql", url, "-Atc", sql], text=True).strip()
    return json.loads(raw) if raw else None

comment_ids = [
    str(fixture["main_issue_comment"]["id"]),
    str(fixture["main_issue_second_comment"]["id"]),
    str(fixture["main_issue_tombstone_comment"]["id"]),
    str(fixture["pull_request_comment"]["id"]),
    str(fixture["discussion_comment"]["id"]),
    str(fixture["discussion_reply"]["id"]),
    str(webhook_comment["id"]),
]
comments = query(
    "select coalesce(json_agg(row_to_json(x)),'[]'::json) from ("
    "select object_id,external_comment_id,parent_external_comment_id,author_login,body_markdown,"
    "is_truncated,provider_position,source_url,fetched_at,deleted_at "
    "from kshift.github_source_comment where external_comment_id = any(array[%s]::text[]) "
    "order by external_comment_id) x" % ",".join("'"+item.replace("'", "''")+"'" for item in comment_ids)
)
object_ids = [main_object_id, discussion_object_id, child_object_id, pr_object_id]
documents = query(
    "select coalesce(json_agg(row_to_json(x)),'[]'::json) from ("
    "select object_id,comments_complete,comments_are_truncated,is_truncated,fetched_at "
    "from kshift.github_source_document where object_id = any(array[%s]::uuid[])) x"
    % ",".join("'"+item.replace("'", "''")+"'" for item in object_ids)
)
duplicate_active = query(
    "select coalesce(json_agg(row_to_json(x)),'[]'::json) from ("
    "select external_comment_id,count(*) as active_count from kshift.github_source_comment "
    "where external_comment_id = any(array[%s]::text[]) and deleted_at is null "
    "group by external_comment_id having count(*) > 1) x"
    % ",".join("'"+item.replace("'", "''")+"'" for item in comment_ids)
)
relations = query(
    "select coalesce(json_agg(row_to_json(x)),'[]'::json) from ("
    "select r.relation_kind,r.authority,s.external_object_id source_external_object_id,"
    "t.external_object_id target_external_object_id,r.target_external_object_id "
    "from kshift.github_object_relation r "
    "join kshift.github_external_object s on s.id=r.source_object_id "
    "left join kshift.github_external_object t on t.id=r.target_object_id "
    "where r.binding_id='%s'::uuid order by r.created_at) x" % binding_id
)
counts = query(
    "select json_build_object('bindings',(select count(*) from kshift.github_project_binding),"
    "'objects',(select count(*) from kshift.github_external_object),"
    "'source_documents',(select count(*) from kshift.github_source_document),"
    "'source_comments',(select count(*) from kshift.github_source_comment),"
    "'relations',(select count(*) from kshift.github_object_relation),"
    "'webhook_deliveries',(select count(*) from kshift.github_delivery),"
    "'workflow_instances',(select count(*) from kshift.workflow_instance),"
    "'workflow_attestations',(select count(*) from kshift.workflow_attestation))"
)
outbound = query(
    "select json_build_object('outbound_operations',count(*),'operation_events',"
    "(select count(*) from kshift.github_operation_event e join kshift.github_outbound_operation o on o.id=e.operation_id where o.project_id='%s'::uuid),"
    "'github_audit_events',(select count(*) from kshift.audit_log where project_id='%s'::uuid and command_name like 'github.%%')) "
    "from kshift.github_outbound_operation where project_id='%s'::uuid" % (project_id, project_id, project_id)
) or {}
result = {
    "binding_id": binding_id,
    "main_issue_object_id": main_object_id,
    "source_comments": comments or [],
    "source_documents": documents or [],
    "duplicate_active_comments": duplicate_active or [],
    "relations": relations or [],
    "counts": counts or {},
    **outbound,
}
with open(output, "w") as handle:
    json.dump(result, handle, indent=2, sort_keys=True)
PY
psql "$DATABASE_URL" -Atc "select json_agg(row_to_json(x)) from (select delivery_id,event_name,disposition,projection_revision,received_at from kshift.github_delivery order by received_at) x" >"$SCRATCH/webhook-deliveries.json"
psql "$DATABASE_URL" -Atc "select json_agg(row_to_json(x)) from (select * from kshift.github_webhook_audit order by batch_start) x" >"$SCRATCH/webhook-audit.json"

stop_process "$SERVER_PID"; SERVER_PID=""
record_installation_rate before-ui

./scripts/rust-toolchain.sh run cargo test -p kshift-server workflow::pipeline::tests::graph_cycle_and_orphan_are_isolated -- --exact --nocapture >"$SCRATCH/orphan-unit.log" 2>&1

if [[ "${KSHIFT_ACCEPTANCE_334_SKIP_UI:-0}" == 1 ]]; then
  echo "KSHIFT_ACCEPTANCE_334_SKIP_UI is not allowed: actual macOS App evidence is required" >&2
  exit 1
fi
KSHIFT_ACCEPTANCE_334_EVIDENCE="$EVIDENCE" \
KSHIFT_ACCEPTANCE_334_SCRATCH="$SCRATCH" \
KSHIFT_DATABASE_URL="$DATABASE_URL" \
GRPC_PORT="$GRPC_PORT" WEBHOOK_PORT="$WEBHOOK_PORT" KEK="$KEK" \
KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" \
KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID="$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID" \
  KSHIFT_ACCEPTANCE_334_RUN_ID="$RUN_ID" \
  scripts/acceptance-334/run-ui.sh
record_installation_rate after-ui

# Provider and local process cleanup is part of the acceptance result, not a
# postscript: the validator consumes its readback before the matrix can pass.
cleanup_provider
stop_process "$SERVER_PID"
SERVER_PID=""
psql "$DATABASE_URL" -Atc 'SELECT 1' >/dev/null
if [[ -s "$PROVIDER_CLEANUP_PATH" ]]; then
  python3 - "$PROVIDER_CLEANUP_PATH" "$SCRATCH/ui-process-cleanup.json" "$OWNED_PROCESS_PIDS" <<'PY'
import json,os,sys
path=sys.argv[1]; value=json.load(open(path))
try: ui=json.load(open(sys.argv[2]))
except Exception: ui=None
def alive(pid):
    try: os.kill(int(pid),0); return True
    except (OSError,ValueError): return False
parent_alive=[pid for pid in sys.argv[3].split() if alive(pid)]
value['parent_processes_alive']=parent_alive
value['parent_process_pids_checked']=sys.argv[3].split()
alive=[] if ui and not any(value for key,value in ui.items() if key.endswith('_alive')) and not parent_alive else ['parent or UI process cleanup missing or alive']
value['live_processes_remaining']=alive
value['process_termination']='SIGTERM with bounded wait and local escalation if required'
with open(path,'w') as handle: json.dump(value,handle,indent=2,sort_keys=True)
PY
fi

VALIDATION_ARGS=(
  --expected "$ROOT/docs/evidence/acceptance-334/expected-effect.json"
  --evidence "$EVIDENCE"
  --expected-main "$EXPECTED_MAIN"
  --run-id "$RUN_ID"
  --expected-digest "$EXPECTED_EFFECT_DIGEST"
  --preflight "$SCRATCH/preflight.json"
  --provider "$SCRATCH/github-fixture.json"
  --provider-readback "$SCRATCH/provider-readback.json"
  --bootstrap "$SCRATCH/bootstrap.json"
  --source-docs "$SCRATCH/source-docs-after-tombstone.json"
  --source-docs-webhook "$SCRATCH/source-docs-after-webhook.json"
  --webhook-comment "$SCRATCH/webhook-issue-comment.json"
  --final "$SCRATCH/snapshot-final-backend.json"
  --fail "$SCRATCH/snapshot-fail.json"
  --stale "$SCRATCH/snapshot-stale.json"
  --truncated "$SCRATCH/snapshot-truncated.json"
  --cycle "$SCRATCH/snapshot-cycle.json"
  --multi "$SCRATCH/snapshot-multi.json"
  --mcp "$SCRATCH/mcp-response.json"
  --webhook "$SCRATCH/webhook-summary.json"
  --webhook-expectations "$SCRATCH/webhook-expectations.json"
  --postgres "$SCRATCH/postgres-summary.json"
  --workflow-consistency "$SCRATCH/workflow-consistency.json"
  --seed-local "$SCRATCH/seed-local.json"
  --provider-cleanup "$SCRATCH/provider-cleanup.json"
  --ui-process-cleanup "$SCRATCH/ui-process-cleanup.json"
  --write-probe "$SCRATCH/write-probe.json"
  --isolation "$SCRATCH/isolation.json"
  --orphan-unit "$SCRATCH/orphan-unit.log"
  --parity "$SCRATCH/ui-mcp-parity.json" --ax "$SCRATCH/pipeline-ax-live.json" --screenshots "$SCRATCH/screenshots.json"
  --default-app "$SCRATCH/default-app-evidence.json"
  --sha256 "$EVIDENCE/SHA256SUMS"
  --output "$SCRATCH/matrix.json"
)
copy_common_evidence
write_sha256_manifest
set +e
python3 scripts/acceptance-334/validate.py "${VALIDATION_ARGS[@]}" >"$SCRATCH/validator.stdout" 2>"$SCRATCH/validator.stderr"
VALIDATION_RC=$?
set -e
printf '%s\n' "$VALIDATION_RC" >"$SCRATCH/validator-exit-code.txt"

cp "$SCRATCH/matrix.json" "$SCRATCH/validator.stdout" "$SCRATCH/validator.stderr" \
  "$SCRATCH/validator-exit-code.txt" "$SCRATCH/orphan-unit.log" "$EVIDENCE/"
git status --porcelain=v1 --untracked-files=all >"$SCRATCH/worktree-status-after.txt"
cp "$SCRATCH/worktree-status-after.txt" "$EVIDENCE/"
manifest_entries=$(find "$EVIDENCE" -type f ! -name SHA256SUMS | wc -l | tr -d ' ')
python3 - "$EVIDENCE/matrix.json" "$manifest_entries" <<'PY'
import json
import sys
path, entries = sys.argv[1:]
value = json.load(open(path))
matrix = value.get("matrix") or []
summary = value.setdefault("summary", {})
summary["checks"] = len(matrix)
summary["unique_keys"] = len({row.get("key") for row in matrix})
for row in matrix:
    if row.get("key") == "sha256_manifest":
        row.setdefault("detail", {})["entries"] = int(entries)
with open(path, "w", encoding="utf-8") as handle:
    json.dump(value, handle, indent=2, sort_keys=True)
    handle.write("\n")
PY
write_sha256_manifest
if [[ -s "$SCRATCH/worktree-status-after.txt" ]]; then
  echo "worktree is not clean after acceptance run" >&2
  exit 1
fi
if [[ "$VALIDATION_RC" == 0 ]]; then
  ACCEPTANCE_SUCCEEDED=1
fi
printf 'acceptance_334_backend_complete=1\nvalidation_exit=%s\nscratch=%s\n' "$VALIDATION_RC" "$SCRATCH"
exit "$VALIDATION_RC"
