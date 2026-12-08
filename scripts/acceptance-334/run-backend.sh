#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
umask 077

EXPECTED_MAIN="${KSHIFT_ACCEPTANCE_334_EXPECTED_MAIN:?set KSHIFT_ACCEPTANCE_334_EXPECTED_MAIN to the merged main SHA}"
EXPECTED_EFFECT_DIGEST="10a75fd45266cb2f3b311b059387f2833ea336b54e9e347d9d0925378bf5e9bf"
EXPECTED_BRANCH="${KSHIFT_ACCEPTANCE_334_BRANCH:-issue/334-acceptance}"
RUN_ID="${KSHIFT_ACCEPTANCE_334_RUN_ID:-$(date -u +%Y%m%dT%H%M%SZ)-$$}"
EVIDENCE="${KSHIFT_ACCEPTANCE_334_EVIDENCE:-$ROOT/build/acceptance-334/$RUN_ID/evidence}"
SCRATCH="${KSHIFT_ACCEPTANCE_334_SCRATCH:-$ROOT/build/acceptance-334/$RUN_ID}"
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
origin_main = git("rev-parse", "origin/main")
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
expected = json.load(open(expected_path))
prerequisites = {
    336: 336,
    337: 337,
    338: 338,
    339: 340,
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
if [[ "${KSHIFT_ACCEPTANCE_334_PREFLIGHT_ONLY:-0}" == 1 ]]; then
  echo "acceptance_334_preflight=PASS"
  exit 0
fi
cp "$ROOT/docs/evidence/acceptance-334/README.md" \
  "$ROOT/docs/evidence/acceptance-334/expected-effect.json" \
  "$ROOT/scripts/acceptance-334/expected-effect.sha256" "$EVIDENCE/"

SERVER_PID=""
BRIDGE_PID=""
FWD_PID=""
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
cleanup() {
  [[ -n "$FWD_PID" ]] && kill "$FWD_PID" 2>/dev/null || true
  [[ -n "$BRIDGE_PID" ]] && kill "$BRIDGE_PID" 2>/dev/null || true
  [[ -n "$SERVER_PID" ]] && kill "$SERVER_PID" 2>/dev/null || true
  [[ -n "$FWD_PID" ]] && wait "$FWD_PID" 2>/dev/null || true
  [[ -n "$BRIDGE_PID" ]] && wait "$BRIDGE_PID" 2>/dev/null || true
  [[ -n "$SERVER_PID" ]] && wait "$SERVER_PID" 2>/dev/null || true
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
print(json.dumps({'query':'mutation($id:ID!,$body:String!){updateDiscussion(input:{discussionId:$id,body:$body}){discussion{id}}}','variables':{'id':sys.argv[1],'body':sys.argv[2]}}))
PY
    gh api graphql --input "$SCRATCH/cleanup-discussion.json" >/dev/null 2>&1 || true
  fi
  if [[ -n "$FIXTURE_ACTIONS_BEFORE" ]]; then
    printf '%s\n' "$FIXTURE_ACTIONS_BEFORE" >"$SCRATCH/cleanup-actions.json"
    gh api --method PUT "repos/$SANDBOX_REPO/actions/permissions/workflow" --input "$SCRATCH/cleanup-actions.json" >/dev/null 2>&1 || true
  fi
  if [[ "$ACCEPTANCE_SUCCEEDED" != 1 ]]; then
    if [[ -n "$FIXTURE_PR_NUMBER" ]]; then
      gh api --method PATCH "repos/$SANDBOX_REPO/pulls/$FIXTURE_PR_NUMBER" -f state=closed >/dev/null 2>&1 || true
    fi
    if [[ -n "$FIXTURE_MAIN_ISSUE_NUMBER" ]]; then
      gh api --method PATCH "repos/$SANDBOX_REPO/issues/$FIXTURE_MAIN_ISSUE_NUMBER" -f state=closed >/dev/null 2>&1 || true
    fi
    if [[ -n "$FIXTURE_DISCUSSION_ID" ]]; then
      printf '%s\n' "{\"query\":\"mutation($id:ID!){closeDiscussion(input:{discussionId:$id}){discussion{id}}}\",\"variables\":{\"id\":\"$FIXTURE_DISCUSSION_ID\"}}" >"$SCRATCH/cleanup-close-discussion.json"
      gh api graphql --input "$SCRATCH/cleanup-close-discussion.json" >/dev/null 2>&1 || true
    fi
  fi
  if [[ "$DB_CREATED" == 1 && "${KSHIFT_ACCEPTANCE_334_KEEP_DB:-0}" != 1 ]]; then
    psql "$ADMIN_URL" -v ON_ERROR_STOP=1 -q -c "DROP DATABASE \"$DATABASE\" WITH (FORCE)" >/dev/null || true
  fi
}
trap cleanup EXIT INT TERM

copy_common_evidence() {
  cp "$SCRATCH/preflight.json" "$SCRATCH/github-fixture.json" "$SCRATCH/github-fixture.stdout" \
    "$SCRATCH/github-fixture.stderr" "$SCRATCH/bootstrap.json" \
    "$SCRATCH/source-docs.json" "$SCRATCH/source-docs-after-tombstone.json" \
    "$SCRATCH/source-docs-fail.json" "$SCRATCH/source-docs-restored.json" \
    "$SCRATCH/snapshot-fail.json" "$SCRATCH/snapshot-stale.json" "$SCRATCH/snapshot-truncated.json" \
    "$SCRATCH/snapshot-cycle.json" "$SCRATCH/snapshot-multi.json" "$SCRATCH/snapshot-final-backend.json" \
    "$SCRATCH/mcp-response.json" "$SCRATCH/ui-snapshot.json" "$SCRATCH/screenshots.json" \
    "$SCRATCH/capture-regular.json" "$SCRATCH/capture-narrow.json" \
    "$SCRATCH/pipeline-ax-live.json" "$SCRATCH/pipeline-ax-live.log" \
    "$SCRATCH/pipeline-regular.png" "$SCRATCH/pipeline-narrow.png" \
    "$SCRATCH/ui-mcp-parity.json" "$SCRATCH/isolation.json" "$SCRATCH/write-probe.json" \
    "$SCRATCH/postgres-summary.json" "$SCRATCH/webhook-deliveries.json" "$SCRATCH/webhook-audit.json" \
    "$SCRATCH/webhook-summary.json" "$SCRATCH/webhook-bridge-audit.jsonl" \
    "$SCRATCH/replay-stale.json" "$SCRATCH/replay-duplicate.json" "$SCRATCH/replay-invalid-hmac.json" \
    "$SCRATCH/webhook-control-hold.json" "$SCRATCH/webhook-control-drop.json" \
    "$SCRATCH/webhook-bridge-health.json" "$SCRATCH/check-run-probe.json" "$SCRATCH/check-run-probe.stderr" \
    "$SCRATCH/pull-review-probe.json" \
    "$SCRATCH/webhook-bridge.log" "$SCRATCH/webhook-forward.log" \
    "$SCRATCH/server-bootstrap.log" "$SCRATCH/server-evidence.log" "$SCRATCH/server-ui.log" "$SCRATCH/migrate.json" \
    "$SCRATCH/build.log" "$SCRATCH/macos-app.log" "$SCRATCH/build-ffi-ui.log" \
    "$SCRATCH/macos-build-ui.log" "$SCRATCH/swift-live.log" \
    "$SCRATCH/swift-identity-mode.log" \
    "$SCRATCH/environment.txt" "$SCRATCH/git-head.txt" "$SCRATCH/git-status.txt" \
    "$SCRATCH/sw_vers.txt" "$SCRATCH/xcodebuild-version.txt" "$SCRATCH/postgres-version.txt" \
    "$EVIDENCE/"
}

write_sha256_manifest() {
  python3 - "$EVIDENCE" <<'PY'
import hashlib
import sys
from pathlib import Path

root = Path(sys.argv[1])
manifest = root / "SHA256SUMS"
rows = []
for path in sorted(root.iterdir()):
    if not path.is_file() or path == manifest:
        continue
    rows.append(f"{hashlib.sha256(path.read_bytes()).hexdigest()}  {path.name}")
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

wait_tcp() {
  local port="$1"
  for _ in {1..120}; do
    nc -z 127.0.0.1 "$port" >/dev/null 2>&1 && return 0
    sleep 0.25
  done
  return 1
}

start_server() {
  local log="$1"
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
  KSHIFT_GITHUB_POLL_INTERVAL_SECONDS=5 \
  KSHIFT_GITHUB_RECONCILE_INTERVAL_SECONDS=60 \
  KSHIFT_GITHUB_FRESHNESS_BUDGET_SECONDS=900 \
  RUST_LOG="kshift_server=info" \
    "$ROOT/target/debug/kshift-server" serve >"$log" 2>&1 &
  SERVER_PID=$!
  if ! wait_tcp "$GRPC_PORT" || ! kill -0 "$SERVER_PID" 2>/dev/null; then
    cat "$log" >&2
    return 1
  fi
}

env | sort | sed -E 's/(TOKEN|SECRET|KEY|PASSWORD)=.*/\1=<redacted>/' >"$SCRATCH/environment.txt"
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
./scripts/rust-toolchain.sh run cargo build -p kshift-server -p kshift-mcp --example pipeline_acceptance_fixture >"$SCRATCH/build.log" 2>&1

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

python3 scripts/acceptance-334/github_fixture.py --repo "$SANDBOX_REPO" --run-id "$RUN_ID" --output "$SCRATCH/github-fixture.json" --timeout 900 >"$SCRATCH/github-fixture.stdout" 2>"$SCRATCH/github-fixture.stderr"
FIXTURE_MAIN_ISSUE_NUMBER=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["main_issue"]["number"])' "$SCRATCH/github-fixture.json")
FIXTURE_PR_NUMBER=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["pull_request"]["number"])' "$SCRATCH/github-fixture.json")
FIXTURE_DISCUSSION_ID=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["discussion"]["id"])' "$SCRATCH/github-fixture.json")
FIXTURE_ACTIONS_BEFORE=$(python3 -c 'import json,sys;print(json.dumps(json.load(open(sys.argv[1]))["actions_permissions_before"],sort_keys=True))' "$SCRATCH/github-fixture.json")

start_server "$SCRATCH/server-bootstrap.log"
PROJECT_ID=$(python3 -c 'import uuid; print(uuid.uuid4())')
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
  "$ROOT/target/debug/examples/pipeline_acceptance_fixture" bootstrap >"$SCRATCH/bootstrap.json"
kill "$SERVER_PID" 2>/dev/null || true
wait "$SERVER_PID" 2>/dev/null || true
SERVER_PID=""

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
"$ROOT/target/debug/examples/pipeline_acceptance_fixture" seed-local >"$SCRATCH/seed-local.json"

start_server "$SCRATCH/server-evidence.log"
env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
  KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_BINDING_ID="$KSHIFT_ACCEPTANCE_BINDING_ID" \
  "$ROOT/target/debug/examples/pipeline_acceptance_fixture" write-disabled-probe >"$SCRATCH/write-probe.json"
env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
  KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_BINDING_ID="$KSHIFT_ACCEPTANCE_BINDING_ID" \
  KSHIFT_ACCEPTANCE_COMMENT_PAGE_SIZE=1 \
  "$ROOT/target/debug/examples/pipeline_acceptance_fixture" source-docs >"$SCRATCH/source-docs.json"
TOMBSTONE_COMMENT_ID=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["main_issue_tombstone_comment"]["id"])' "$SCRATCH/github-fixture.json")
gh api --method DELETE "repos/$SANDBOX_REPO/issues/comments/$TOMBSTONE_COMMENT_ID" >/dev/null
sleep 1
env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
  KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_BINDING_ID="$KSHIFT_ACCEPTANCE_BINDING_ID" \
  KSHIFT_ACCEPTANCE_COMMENT_PAGE_SIZE=1 \
  "$ROOT/target/debug/examples/pipeline_acceptance_fixture" source-docs >"$SCRATCH/source-docs-after-tombstone.json"
env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
  KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_ANCHOR_ID="$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID" \
  "$ROOT/target/debug/examples/pipeline_acceptance_fixture" pipeline >"$SCRATCH/snapshot-base.json"

# Real repository webhook through cli/gh-webhook to a local HMAC bridge.
# This is deliberately not presented as the original GitHub App webhook path.
CONNECTION_ID=$(psql "$DATABASE_URL" -Atc 'select id from kshift.github_connection limit 1')
mkdir -p "$SCRATCH/webhook-events"
python3 scripts/acceptance-334/webhook_bridge.py \
  --listen "127.0.0.1:$BRIDGE_PORT" \
  --target-url "https://localhost:$WEBHOOK_PORT" \
  --ca-file "$ROOT/fixtures/tls/ca.pem" \
  --forward-secret-file "$SCRATCH/forward.secret" \
  --kshift-secret-file "$SCRATCH/kshift-webhook.secret" \
  --installation-id "$INSTALLATION_ID" \
  --repository-id 1487824413 \
  --connection-id "$CONNECTION_ID" \
  --run-id "$RUN_ID" \
  --audit-file "$SCRATCH/webhook-bridge-audit.jsonl" \
  --events-dir "$SCRATCH/webhook-events" \
  >"$SCRATCH/webhook-bridge.log" 2>&1 &
BRIDGE_PID=$!
BRIDGE_READY=0
for _ in {1..60}; do
  if curl -fsS "http://127.0.0.1:$BRIDGE_PORT/health" >"$SCRATCH/webhook-bridge-health.json" 2>/dev/null; then
    if python3 - "$SCRATCH/webhook-bridge-health.json" "$RUN_ID" <<'PY'
import json,sys
raise SystemExit(0 if json.load(open(sys.argv[1])).get('run_id') == sys.argv[2] else 1)
PY
    then
      BRIDGE_READY=1
      break
    fi
  fi
  sleep 0.2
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
PR_NUMBER=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["pull_request"]["number"])' "$SCRATCH/github-fixture.json")
DISCUSSION_ID=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["discussion"]["id"])' "$SCRATCH/github-fixture.json")
PR_HEAD_SHA=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["pull_request"]["head_sha"])' "$SCRATCH/github-fixture.json")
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
wait_event_count() {
  local event="$1" want="$2" count
  for _ in {1..120}; do
    count=$(python3 - "$SCRATCH/webhook-events" "$event" <<'PY'
import json,sys
from pathlib import Path
print(sum(1 for path in Path(sys.argv[1]).glob('*.json') if json.loads(path.read_text()).get('event') == sys.argv[2]))
PY
)
    [[ "$count" -ge "$want" ]] && return 0
    sleep 0.25
  done
  return 1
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
print(json.dumps({'query':'mutation($id:ID!,$body:String!){updateDiscussion(input:{discussionId:$id,body:$body}){discussion{id}}}','variables':{'id':fixture['discussion']['id'],'body':sys.argv[2]}}))
PY
  gh api graphql --input "$SCRATCH/discussion-edit.json" >/dev/null
}
edit_pr_title "$ORIGINAL_PR_TITLE"
edit_pr_title "$ORIGINAL_PR_TITLE acceptance-webhook-probe"
gh api --method POST "repos/$SANDBOX_REPO/issues/$MAIN_ISSUE_NUMBER/comments" --input - >/dev/null <<JSON
{"body":"Kshift #334 webhook issue_comment probe"}
JSON
wait_event_count pull_request 1
wait_event_count issue_comment 1
edit_discussion_body "$ORIGINAL_DISCUSSION_BODY"$'\n\nacceptance-discussion-webhook-probe'
wait_event_count discussion 1
edit_discussion_body "$ORIGINAL_DISCUSSION_BODY"
gh api --method POST "repos/$SANDBOX_REPO/pulls/$PR_NUMBER/reviews" \
  -f commit_id="$PR_HEAD_SHA" -f event=COMMENT -f body='Kshift #334 real pull_request_review delivery probe' \
  >"$SCRATCH/pull-review-probe.json"
wait_event_count pull_request_review 1
set +e
gh api --method POST "repos/$SANDBOX_REPO/check-runs" \
  -f name='Kshift #334 webhook check_run probe' -f head_sha="$PR_HEAD_SHA" \
  -f status=completed -f conclusion=success >"$SCRATCH/check-run-probe.json" 2>"$SCRATCH/check-run-probe.stderr"
CHECK_RUN_PROBE_RC=$?
set -e
if [[ "$CHECK_RUN_PROBE_RC" == 0 ]]; then
  wait_event_count check_run 1
fi
curl -fsS -X POST "http://127.0.0.1:$BRIDGE_PORT/control" -H 'Content-Type: application/json' -d '{"hold_next":true}' >"$SCRATCH/webhook-control-hold.json"
edit_main_issue "$ORIGINAL_MAIN_BODY"$'\n\nacceptance-ordering=A'
wait_event_count issues 1
sleep 0.5
edit_main_issue "$ORIGINAL_MAIN_BODY"$'\n\nacceptance-ordering=B'
wait_event_count issues 2
OLD_EVENT=$(python3 - "$SCRATCH/webhook-events" <<'PY'
import json,sys
from pathlib import Path
rows=[]
for path in Path(sys.argv[1]).glob('*.json'):
    data=json.loads(path.read_text())
    if data.get('event') == 'issues':
        rows.append((data['captured_at'],path))
print(sorted(rows)[0][1])
PY
)
NEW_EVENT=$(python3 - "$SCRATCH/webhook-events" <<'PY'
import json,sys
from pathlib import Path
rows=[]
for path in Path(sys.argv[1]).glob('*.json'):
    data=json.loads(path.read_text())
    if data.get('event') == 'issues':
        rows.append((data['captured_at'],path))
print(sorted(rows)[-1][1])
PY
)
python3 scripts/acceptance-334/replay_event.py "$OLD_EVENT" --bridge-url "http://127.0.0.1:$BRIDGE_PORT" --new-delivery >"$SCRATCH/replay-stale.json"
python3 scripts/acceptance-334/replay_event.py "$NEW_EVENT" --bridge-url "http://127.0.0.1:$BRIDGE_PORT" >"$SCRATCH/replay-duplicate.json"
python3 scripts/acceptance-334/replay_event.py "$NEW_EVENT" --bridge-url "http://127.0.0.1:$BRIDGE_PORT" --tamper-signature >"$SCRATCH/replay-invalid-hmac.json"
BEFORE_SOURCE_VERSION=$(psql "$DATABASE_URL" -Atc "select source_version from kshift.github_external_object where id='$KSHIFT_ACCEPTANCE_MAIN_ISSUE_OBJECT_ID'")
BEFORE_PROJECTION_REVISION=$(psql "$DATABASE_URL" -Atc 'select projection_revision from kshift.github_project_binding limit 1')
curl -fsS -X POST "http://127.0.0.1:$BRIDGE_PORT/control" -H 'Content-Type: application/json' -d '{"drop_next":true}' >"$SCRATCH/webhook-control-drop.json"
edit_main_issue "$ORIGINAL_MAIN_BODY"$'\n\nacceptance-delivery=missed'
wait_event_count issues 3
env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
  KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_BINDING_ID="$KSHIFT_ACCEPTANCE_BINDING_ID" \
  "$ROOT/target/debug/examples/pipeline_acceptance_fixture" reconcile >"$SCRATCH/reconcile.json"
for _ in {1..180}; do
  AFTER_SOURCE_VERSION=$(psql "$DATABASE_URL" -Atc "select source_version from kshift.github_external_object where id='$KSHIFT_ACCEPTANCE_MAIN_ISSUE_OBJECT_ID'")
  [[ "$AFTER_SOURCE_VERSION" != "$BEFORE_SOURCE_VERSION" ]] && break
  sleep 1
done
AFTER_PROJECTION_REVISION=$(psql "$DATABASE_URL" -Atc 'select projection_revision from kshift.github_project_binding limit 1')
gh api --method PATCH "repos/$SANDBOX_REPO/issues/$MAIN_ISSUE_NUMBER" --input - >/dev/null <<JSON
{"body":$(python3 -c 'import json,sys; print(json.dumps(sys.argv[1]))' "$ORIGINAL_MAIN_BODY")}
JSON
python3 - "$DATABASE_URL" "$SCRATCH/reconcile.json" "$BEFORE_PROJECTION_REVISION" "$AFTER_PROJECTION_REVISION" "$BEFORE_SOURCE_VERSION" "$AFTER_SOURCE_VERSION" "$SCRATCH/webhook-bridge-audit.jsonl" "$SCRATCH/replay-stale.json" "$SCRATCH/replay-duplicate.json" "$SCRATCH/replay-invalid-hmac.json" "$SCRATCH/check-run-probe.json" "$SCRATCH/webhook-events" "$RUN_ID" "$INSTALLATION_ID" 1487824413 "$SCRATCH/webhook-summary.json" <<'PY'
import json
import subprocess
import sys
from pathlib import Path

(url, reconcile, before_rev, after_rev, before_ver, after_ver, bridge_audit,
 stale_path, duplicate_path, invalid_hmac_path, check_run_path, events_dir, run_id,
 installation_id, repository_id, out) = sys.argv[1:]
installation_id = int(installation_id)
repository_id = int(repository_id)

def load(path):
    try:
        return json.load(open(path))
    except (OSError, json.JSONDecodeError):
        return {}

def rows(sql):
    raw = subprocess.check_output(["psql", url, "-Atc", sql], text=True).strip()
    return json.loads(raw) if raw else []

def payload_for(record):
    body = (record or {}).get("body") or {}
    if isinstance(body, dict) and "body" in body:
        body = body["body"]
    return body if isinstance(body, dict) else {}

captured = {}
for path in Path(events_dir).glob("*.json"):
    record = load(path)
    if record.get("delivery_id"):
        captured[record["delivery_id"]] = record

def fields(delivery_id):
    record = captured.get(delivery_id, {})
    body = payload_for(record)
    event_object = body.get("issue") or body.get("pull_request") or body.get("discussion") or body.get("review") or body.get("check_run") or {}
    return {
        "event": record.get("event"),
        "action": body.get("action"),
        "source_version": event_object.get("updated_at") or event_object.get("updatedAt"),
        "installation_id": (body.get("installation") or {}).get("id") or installation_id,
        "repository_id": (body.get("repository") or {}).get("id") or repository_id,
    }

deliveries = rows("select coalesce(json_agg(row_to_json(x)),'[]'::json) from (select delivery_id,event_name,disposition,projection_revision,received_at from kshift.github_delivery order by received_at) x")
bridge_rows = [json.loads(line) for line in open(bridge_audit) if line.strip()]
bridge_by_id = {row.get("delivery_id"): row for row in bridge_rows}
delivery_by_id = {row.get("delivery_id"): row for row in deliveries}
event_types = sorted({row.get("event") for row in bridge_rows if row.get("event")})
stale_id = str(load(stale_path).get("delivery_id", ""))
duplicate_id = str(load(duplicate_path).get("delivery_id", ""))
invalid_hmac = load(invalid_hmac_path)
check_run_probe = load(check_run_path)
check_run_created = bool(check_run_probe.get("id"))
dropped = next((row for row in bridge_rows if row.get("disposition") == "dropped_for_reconcile_test"), None)
applied = next((row for row in bridge_rows if row.get("disposition") == "accepted_by_kshift" and row.get("event") == "issues"), None)

def binding(label, delivery_id, expected_bridge, expected_kshift):
    bridge = bridge_by_id.get(delivery_id, {})
    delivery = delivery_by_id.get(delivery_id)
    expected = fields(delivery_id)
    return {
        "label": label,
        "delivery_id": delivery_id,
        "event": bridge.get("event") or expected.get("event"),
        "action": bridge.get("action") or expected.get("action"),
        "source_version": bridge.get("source_version") or expected.get("source_version"),
        "installation_id": bridge.get("installation_id") or expected.get("installation_id"),
        "repository_id": bridge.get("repository_id") or expected.get("repository_id"),
        "forwarder_hmac_valid": bridge.get("forwarder_signature_valid") is True,
        "bridge_disposition": bridge.get("disposition"),
        "kshift_disposition": (delivery or {}).get("disposition"),
        "delivery_present": delivery is not None,
        "expected_event": expected.get("event"),
        "expected_action": expected.get("action"),
        "expected_source_version": expected.get("source_version"),
        "expected_installation_id": expected.get("installation_id"),
        "expected_repository_id": expected.get("repository_id"),
        "expected_bridge_disposition": expected_bridge,
        "expected_kshift_disposition": expected_kshift,
    }

bindings = {
    "applied": binding("applied", (applied or {}).get("delivery_id", ""), "accepted_by_kshift", "applied"),
    "stale": binding("stale", stale_id, "accepted_by_kshift", "stale"),
    "duplicate": binding("duplicate", duplicate_id, "accepted_by_kshift", "duplicate"),
    "dropped": binding("dropped", (dropped or {}).get("delivery_id", ""), "dropped_for_reconcile_test", None),
}
checks = {
    "applied": bindings["applied"]["delivery_present"] and bindings["applied"]["bridge_disposition"] == "accepted_by_kshift" and bindings["applied"]["kshift_disposition"] == "applied" and bindings["applied"]["event"] == bindings["applied"]["expected_event"] and bindings["applied"]["action"] == bindings["applied"]["expected_action"] and bindings["applied"]["source_version"] == bindings["applied"]["expected_source_version"] and bindings["applied"]["installation_id"] == bindings["applied"]["expected_installation_id"] and bindings["applied"]["repository_id"] == bindings["applied"]["expected_repository_id"],
    "duplicate": bindings["duplicate"]["delivery_present"] and bindings["duplicate"]["kshift_disposition"] == "duplicate" and bindings["duplicate"]["forwarder_hmac_valid"],
    "stale": bindings["stale"]["delivery_present"] and bindings["stale"]["kshift_disposition"] == "stale" and bindings["stale"]["forwarder_hmac_valid"],
    "dropped": bool(dropped and not bindings["dropped"]["delivery_present"] and bindings["dropped"]["bridge_disposition"] == "dropped_for_reconcile_test"),
    "invalid_hmac_rejected": invalid_hmac.get("status") == 401 and invalid_hmac.get("accepted") is False,
    "forwarder_hmac_valid": all(row.get("forwarder_signature_valid") is True and row.get("run_id") == run_id for row in bridge_rows),
    "reconcile_caught_up": before_ver != after_ver and int(after_rev) > int(before_rev),
    "event_discussion": "discussion" in event_types,
    "event_pull_request_review": "pull_request_review" in event_types,
    "event_check_run": ("check_run" in event_types) if check_run_created else True,
}
summary = {
    "schema": "kshift.acceptance-334.webhook-summary.v1",
    "run_id": run_id,
    "bridge_classification": "repository_webhook_bridge",
    "event_types": event_types,
    "check_run_probe_created": check_run_created,
    "delivery_bindings": bindings,
    "checks": checks,
    "deliveries": deliveries,
    "reconcile_response": load(reconcile),
    "projection_before_reconcile": int(before_rev),
    "projection_after_reconcile": int(after_rev),
    "source_version_before": before_ver,
    "source_version_after": after_ver,
    "reconcile_caught_up": checks["reconcile_caught_up"],
}
with open(out, "w") as handle:
    json.dump(summary, handle, indent=2, sort_keys=True)
if not all(checks.values()):
    raise SystemExit(f"webhook checks incomplete: {checks}; bindings={bindings}; event_types={event_types}")
PY
edit_pr_title "$ORIGINAL_PR_TITLE"
kill "$FWD_PID" 2>/dev/null || true
wait "$FWD_PID" 2>/dev/null || true
FWD_PID=""
kill "$BRIDGE_PID" 2>/dev/null || true
wait "$BRIDGE_PID" 2>/dev/null || true
BRIDGE_PID=""

# FAIL: mutate the real Discussion body, re-read the provider, then restore it.
ORIGINAL_DISCUSSION_BODY=$(psql "$DATABASE_URL" -Atc "select body_markdown from kshift.github_source_document where object_id='$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID'")
python3 - "$SCRATCH/github-fixture.json" "$SCRATCH/discussion-fail.json" <<'PY'
import json,sys
fixture=json.load(open(sys.argv[1]))
with open(sys.argv[2],'w') as f:
    json.dump({'query':'mutation($id:ID!,$body:String!){updateDiscussion(input:{discussionId:$id,body:$body}){discussion{id}}}','variables':{'id':fixture['discussion']['id'],'body':'## 缺少契约字段\nThis body intentionally omits the required problem, impact, and reproduction fields.'}},f)
PY
gh api graphql --input "$SCRATCH/discussion-fail.json" >"$SCRATCH/discussion-fail-response.json"
sleep 2
env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
  KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_BINDING_ID="$KSHIFT_ACCEPTANCE_BINDING_ID" \
  KSHIFT_ACCEPTANCE_COMMENT_PAGE_SIZE=1 \
  "$ROOT/target/debug/examples/pipeline_acceptance_fixture" source-docs >"$SCRATCH/source-docs-fail.json"
env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
  KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_ANCHOR_ID="$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID" \
  "$ROOT/target/debug/examples/pipeline_acceptance_fixture" pipeline >"$SCRATCH/snapshot-fail.json"
python3 - "$SCRATCH/github-fixture.json" "$ORIGINAL_DISCUSSION_BODY" "$SCRATCH/discussion-restore.json" <<'PY'
import json,sys
fixture=json.load(open(sys.argv[1]))
with open(sys.argv[3],'w') as f:
    json.dump({'query':'mutation($id:ID!,$body:String!){updateDiscussion(input:{discussionId:$id,body:$body}){discussion{id}}}','variables':{'id':fixture['discussion']['id'],'body':sys.argv[2]}},f)
PY
gh api graphql --input "$SCRATCH/discussion-restore.json" >"$SCRATCH/discussion-restore-response.json"
sleep 2
env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
  KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_BINDING_ID="$KSHIFT_ACCEPTANCE_BINDING_ID" \
  KSHIFT_ACCEPTANCE_COMMENT_PAGE_SIZE=1 \
  "$ROOT/target/debug/examples/pipeline_acceptance_fixture" source-docs >"$SCRATCH/source-docs-restored.json"

# STALE and truncation fault injection.
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q -c "UPDATE kshift.github_source_document SET fetched_at=now()-interval '2 hours' WHERE object_id='$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID'"
env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
  KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_ANCHOR_ID="$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID" \
  "$ROOT/target/debug/examples/pipeline_acceptance_fixture" pipeline >"$SCRATCH/snapshot-stale.json"
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q -c "UPDATE kshift.github_source_document SET fetched_at=now(),is_truncated=true WHERE object_id='$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID'"
env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
  KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_ANCHOR_ID="$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID" \
  "$ROOT/target/debug/examples/pipeline_acceptance_fixture" pipeline >"$SCRATCH/snapshot-truncated.json"
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q -c "UPDATE kshift.github_source_document SET is_truncated=false WHERE object_id='$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID'"

# Cycle injection: child -> main reverse parent edge.
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q -c "INSERT INTO kshift.github_object_relation(id,binding_id,source_object_id,target_external_object_id,target_object_id,relation_kind,authority,created_at) VALUES(gen_random_uuid(),'$KSHIFT_ACCEPTANCE_BINDING_ID','$KSHIFT_ACCEPTANCE_CHILD_ISSUE_OBJECT_ID','$KSHIFT_ACCEPTANCE_MAIN_ISSUE_EXTERNAL_ID','$KSHIFT_ACCEPTANCE_MAIN_ISSUE_OBJECT_ID','parent_of','kshift_local',now())"
env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
  KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_ANCHOR_ID="$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID" \
  "$ROOT/target/debug/examples/pipeline_acceptance_fixture" pipeline >"$SCRATCH/snapshot-cycle.json"
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q -c "DELETE FROM kshift.github_object_relation WHERE source_object_id='$KSHIFT_ACCEPTANCE_CHILD_ISSUE_OBJECT_ID' AND target_object_id='$KSHIFT_ACCEPTANCE_MAIN_ISSUE_OBJECT_ID' AND relation_kind='parent_of' AND authority='kshift_local'"

# Multi-anchor injection: a second current PR linked to the child issue.
OTHER_PR=$(psql "$DATABASE_URL" -Atc "select id from kshift.github_external_object where kind='pull_request' and id<>'$KSHIFT_ACCEPTANCE_PR_OBJECT_ID' and workflow_state='open' order by id limit 1")
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q -c "INSERT INTO kshift.github_object_relation(id,binding_id,source_object_id,target_external_object_id,target_object_id,relation_kind,authority,created_at) VALUES(gen_random_uuid(),'$KSHIFT_ACCEPTANCE_BINDING_ID','$OTHER_PR','$KSHIFT_ACCEPTANCE_CHILD_ISSUE_EXTERNAL_ID','$KSHIFT_ACCEPTANCE_CHILD_ISSUE_OBJECT_ID','linked_issue','kshift_local',now())"
env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
  KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_ANCHOR_ID="$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID" \
  "$ROOT/target/debug/examples/pipeline_acceptance_fixture" pipeline >"$SCRATCH/snapshot-multi.json"
psql "$DATABASE_URL" -v ON_ERROR_STOP=1 -q -c "DELETE FROM kshift.github_object_relation WHERE source_object_id='$OTHER_PR' AND target_object_id='$KSHIFT_ACCEPTANCE_CHILD_ISSUE_OBJECT_ID' AND relation_kind='linked_issue' AND authority='kshift_local'"

# Live project permission and wrong-project isolation.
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
python3 - "$OUTSIDER_RC" "$WRONG_RC" <<'PY' >"$SCRATCH/isolation.json.tmp"
import json,sys
print(json.dumps({'permission_denied':int(sys.argv[1])!=0,'permission_exit':int(sys.argv[1]),'wrong_project_not_found':int(sys.argv[2])!=0,'wrong_project_exit':int(sys.argv[2])},indent=2))
PY
mv "$SCRATCH/isolation.json.tmp" "$SCRATCH/isolation.json"

# MCP reads the same selected anchor.
printf '%s\n' "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":\"get_delivery_pipeline\",\"arguments\":{\"project_id\":\"$KSHIFT_ACCEPTANCE_PROJECT_ID\",\"anchor_object_id\":\"$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID\"}}}" | \
  env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
  "$ROOT/target/debug/kshift-mcp" >"$SCRATCH/mcp-response.json"
env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
  KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_ANCHOR_ID="$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID" \
  "$ROOT/target/debug/examples/pipeline_acceptance_fixture" pipeline >"$SCRATCH/snapshot-final-backend.json"

# PostgreSQL evidence snapshot. The validator consumes the selected fixture
# comment identities and relations, not just aggregate counts.
python3 - "$DATABASE_URL" "$SCRATCH/github-fixture.json" "$KSHIFT_ACCEPTANCE_BINDING_ID" "$KSHIFT_ACCEPTANCE_MAIN_ISSUE_OBJECT_ID" "$KSHIFT_ACCEPTANCE_PROJECT_ID" "$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID" "$KSHIFT_ACCEPTANCE_CHILD_ISSUE_OBJECT_ID" "$KSHIFT_ACCEPTANCE_PR_OBJECT_ID" "$SCRATCH/postgres-summary.json" <<'PY'
import json
import subprocess
import sys

url, fixture_path, binding_id, main_object_id, project_id, discussion_object_id, child_object_id, pr_object_id, output = sys.argv[1:]
fixture = json.load(open(fixture_path))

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

kill "$SERVER_PID" 2>/dev/null || true
wait "$SERVER_PID" 2>/dev/null || true
SERVER_PID=""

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

VALIDATION_ARGS=(
  --expected "$ROOT/docs/evidence/acceptance-334/expected-effect.json"
  --evidence "$EVIDENCE"
  --expected-main "$EXPECTED_MAIN"
  --run-id "$RUN_ID"
  --expected-digest "$EXPECTED_EFFECT_DIGEST"
  --preflight "$SCRATCH/preflight.json"
  --provider "$SCRATCH/github-fixture.json"
  --bootstrap "$SCRATCH/bootstrap.json"
  --source-docs "$SCRATCH/source-docs-after-tombstone.json"
  --final "$SCRATCH/snapshot-final-backend.json"
  --fail "$SCRATCH/snapshot-fail.json"
  --stale "$SCRATCH/snapshot-stale.json"
  --truncated "$SCRATCH/snapshot-truncated.json"
  --cycle "$SCRATCH/snapshot-cycle.json"
  --multi "$SCRATCH/snapshot-multi.json"
  --mcp "$SCRATCH/mcp-response.json"
  --webhook "$SCRATCH/webhook-summary.json"
  --postgres "$SCRATCH/postgres-summary.json"
  --write-probe "$SCRATCH/write-probe.json"
  --isolation "$SCRATCH/isolation.json"
  --orphan-unit "$SCRATCH/orphan-unit.log"
  --parity "$SCRATCH/ui-mcp-parity.json" --ax "$SCRATCH/pipeline-ax-live.json" --screenshots "$SCRATCH/screenshots.json"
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
