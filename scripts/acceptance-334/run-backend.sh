#!/bin/bash
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/../.." && pwd)"
cd "$ROOT"
umask 077

EVIDENCE="${KSHIFT_ACCEPTANCE_334_EVIDENCE:-$ROOT/docs/evidence/acceptance-334}"
SCRATCH="${KSHIFT_ACCEPTANCE_334_SCRATCH:-$ROOT/build/acceptance-334}"
SANDBOX_REPO="${KSHIFT_334_SANDBOX_REPO:-wyz541/Kshift-288-sandbox}"
ADMIN_URL="${KSHIFT_ACCEPTANCE_334_ADMIN_URL:-postgres://postgres:postgres@127.0.0.1:54329/postgres}"
APP_STATE="${KSHIFT_GITHUB_APP_STATE_FILE:-$HOME/Library/Application Support/Kshift/live-319/state.json}"
SECRET_ROOT="${KSHIFT_GITHUB_SECRET_ROOT:-$HOME/Library/Application Support/Kshift/live-319/secrets}"
mkdir -p "$SCRATCH" "$EVIDENCE"
chmod 700 "$SCRATCH"
SCRATCH="$(cd "$SCRATCH" && pwd -P)"
EVIDENCE="$(cd "$EVIDENCE" && pwd -P)"

SERVER_PID=""
BRIDGE_PID=""
FWD_PID=""
DB_CREATED=0
DATABASE=""
DATABASE_URL=""
cleanup() {
  [[ -n "$FWD_PID" ]] && kill "$FWD_PID" 2>/dev/null || true
  [[ -n "$BRIDGE_PID" ]] && kill "$BRIDGE_PID" 2>/dev/null || true
  [[ -n "$SERVER_PID" ]] && kill "$SERVER_PID" 2>/dev/null || true
  [[ -n "$FWD_PID" ]] && wait "$FWD_PID" 2>/dev/null || true
  [[ -n "$BRIDGE_PID" ]] && wait "$BRIDGE_PID" 2>/dev/null || true
  [[ -n "$SERVER_PID" ]] && wait "$SERVER_PID" 2>/dev/null || true
  if [[ "$DB_CREATED" == 1 && "${KSHIFT_ACCEPTANCE_334_KEEP_DB:-0}" != 1 ]]; then
    psql "$ADMIN_URL" -v ON_ERROR_STOP=1 -q -c "DROP DATABASE \"$DATABASE\" WITH (FORCE)" >/dev/null || true
  fi
}
trap cleanup EXIT INT TERM

free_port() {
  python3 - <<'PY'
import socket
s=socket.socket(); s.bind(("127.0.0.1",0)); print(s.getsockname()[1]); s.close()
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
  wait_tcp "$GRPC_PORT"
}

env | sort | sed -E 's/(TOKEN|SECRET|KEY|PASSWORD)=.*/\1=<redacted>/' >"$SCRATCH/environment.txt"
git rev-parse HEAD >"$SCRATCH/git-head.txt"
git status --short >"$SCRATCH/git-status.txt"
sw_vers >"$SCRATCH/sw_vers.txt"
xcodebuild -version >"$SCRATCH/xcodebuild-version.txt"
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

GRPC_PORT=$(free_port)
WEBHOOK_PORT=$(free_port)
BRIDGE_PORT=$(free_port)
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

python3 scripts/acceptance-334/github_fixture.py --repo "$SANDBOX_REPO" --output "$SCRATCH/github-fixture.json" --timeout 900 >"$SCRATCH/github-fixture.stdout" 2>"$SCRATCH/github-fixture.stderr"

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
  "$ROOT/target/debug/examples/pipeline_acceptance_fixture" source-docs >"$SCRATCH/source-docs.json"
env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
  KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_ANCHOR_ID="$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID" \
  "$ROOT/target/debug/examples/pipeline_acceptance_fixture" pipeline >"$SCRATCH/snapshot-base.json"

# Real App webhook through cli/gh-webhook to a local HMAC bridge.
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
  --audit-file "$SCRATCH/webhook-bridge-audit.jsonl" \
  --events-dir "$SCRATCH/webhook-events" \
  >"$SCRATCH/webhook-bridge.log" 2>&1 &
BRIDGE_PID=$!
for _ in {1..60}; do
  curl -fsS "http://127.0.0.1:$BRIDGE_PORT/health" >/dev/null 2>&1 && break
  sleep 0.2
done
gh webhook forward -E issues -R "$SANDBOX_REPO" \
  -U "http://127.0.0.1:$BRIDGE_PORT/hooks" -S "$(cat "$SCRATCH/forward.secret")" \
  >"$SCRATCH/webhook-forward.log" 2>&1 &
FWD_PID=$!
for _ in {1..80}; do
  grep -Fq 'Forwarding Webhook events from GitHub' "$SCRATCH/webhook-forward.log" && break
  sleep 0.25
done
MAIN_ISSUE_NUMBER=$(python3 -c 'import json,sys;print(json.load(open(sys.argv[1]))["main_issue"]["number"])' "$SCRATCH/github-fixture.json")
ORIGINAL_MAIN_BODY=$(gh api "repos/$SANDBOX_REPO/issues/$MAIN_ISSUE_NUMBER" --jq .body)
edit_main_issue() {
  python3 - "$1" >"$SCRATCH/main-edit.json" <<'PY'
import json,sys
print(json.dumps({'body':sys.argv[1]}))
PY
  gh api --method PATCH "repos/$SANDBOX_REPO/issues/$MAIN_ISSUE_NUMBER" --input "$SCRATCH/main-edit.json" >/dev/null
}
wait_webhook_count() {
  local want="$1" count
  for _ in {1..120}; do
    count=$(find "$SCRATCH/webhook-events" -type f | wc -l | tr -d ' ')
    [[ "$count" -ge "$want" ]] && return 0
    sleep 0.25
  done
  return 1
}
curl -fsS -X POST "http://127.0.0.1:$BRIDGE_PORT/control" -H 'Content-Type: application/json' -d '{"hold_next":true}' >"$SCRATCH/webhook-control-hold.json"
edit_main_issue "$ORIGINAL_MAIN_BODY"$'\n\nacceptance-ordering=A'
wait_webhook_count 1
edit_main_issue "$ORIGINAL_MAIN_BODY"$'\n\nacceptance-ordering=B'
wait_webhook_count 2
OLD_EVENT=$(python3 - "$SCRATCH/webhook-events" <<'PY'
import json,sys
from pathlib import Path
rows=[]
for path in Path(sys.argv[1]).glob('*.json'):
    data=json.loads(path.read_text())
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
    rows.append((data['captured_at'],path))
print(sorted(rows)[-1][1])
PY
)
python3 scripts/acceptance-334/replay_event.py "$OLD_EVENT" --bridge-url "http://127.0.0.1:$BRIDGE_PORT" --new-delivery >"$SCRATCH/replay-stale.json"
python3 scripts/acceptance-334/replay_event.py "$NEW_EVENT" --bridge-url "http://127.0.0.1:$BRIDGE_PORT" >"$SCRATCH/replay-duplicate.json"
BEFORE_SOURCE_VERSION=$(psql "$DATABASE_URL" -Atc "select source_version from kshift.github_external_object where id='$KSHIFT_ACCEPTANCE_MAIN_ISSUE_OBJECT_ID'")
BEFORE_PROJECTION_REVISION=$(psql "$DATABASE_URL" -Atc 'select projection_revision from kshift.github_project_binding limit 1')
curl -fsS -X POST "http://127.0.0.1:$BRIDGE_PORT/control" -H 'Content-Type: application/json' -d '{"drop_next":true}' >"$SCRATCH/webhook-control-drop.json"
edit_main_issue "$ORIGINAL_MAIN_BODY"$'\n\nacceptance-delivery=missed'
wait_webhook_count 3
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
python3 - "$DATABASE_URL" "$SCRATCH/reconcile.json" "$BEFORE_PROJECTION_REVISION" "$AFTER_PROJECTION_REVISION" "$BEFORE_SOURCE_VERSION" "$AFTER_SOURCE_VERSION" "$SCRATCH/webhook-bridge-audit.jsonl" "$SCRATCH/webhook-summary.json" <<'PY'
import json,subprocess,sys
url,reconcile,before_rev,after_rev,before_ver,after_ver,bridge_audit,out=sys.argv[1:]
def rows(sql):
    raw=subprocess.check_output(['psql',url,'-Atc',sql],text=True).strip()
    return json.loads(raw) if raw else []
deliveries=rows("select coalesce(json_agg(row_to_json(x)),'[]'::json) from (select delivery_id,disposition,projection_revision,received_at from kshift.github_delivery order by received_at) x")
bridge_rows=[json.loads(line) for line in open(bridge_audit) if line.strip()]
result_dispositions=[]
for row in bridge_rows:
    if row.get('response'):
        result_dispositions.append(json.loads(row['response'])['disposition'])
dispositions=list(dict.fromkeys([row['disposition'] for row in deliveries]+result_dispositions))
summary={
 'dispositions':dispositions,
 'bridge_dispositions':[row['disposition'] for row in bridge_rows],
 'kshift_dispositions':result_dispositions,
 'deliveries':deliveries,
 'reconcile_response':json.load(open(reconcile)),
 'projection_before_reconcile':int(before_rev),
 'projection_after_reconcile':int(after_rev),
 'source_version_before':before_ver,
 'source_version_after':after_ver,
 'reconcile_caught_up':before_ver!=after_ver and int(after_rev)>int(before_rev),
}
with open(out,'w') as f: json.dump(summary,f,indent=2,sort_keys=True)
if not {'applied','duplicate','stale'}.issubset(set(summary['dispositions'])):
    raise SystemExit(f"webhook dispositions incomplete: {summary['dispositions']}")
if not summary['reconcile_caught_up']:
    raise SystemExit('reconcile did not catch up after dropped delivery')
PY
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
OTHER_PR_EXT=$(psql "$DATABASE_URL" -Atc "select external_object_id from kshift.github_external_object where id='$OTHER_PR'")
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
python3 - "$OUTSIDER_RC" "$WRONG_RC" "$SCRATCH/isolation.json" <<'PY' >"$SCRATCH/isolation.json"
import json,sys
print(json.dumps({'permission_denied':int(sys.argv[1])!=0,'permission_exit':int(sys.argv[1]),'wrong_project_not_found':int(sys.argv[2])!=0,'wrong_project_exit':int(sys.argv[2])},indent=2))
PY

# MCP reads the same selected anchor.
printf '%s\n' "{\"jsonrpc\":\"2.0\",\"id\":1,\"method\":\"tools/call\",\"params\":{\"name\":\"get_delivery_pipeline\",\"arguments\":{\"project_id\":\"$KSHIFT_ACCEPTANCE_PROJECT_ID\",\"anchor_object_id\":\"$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID\"}}}" | \
  env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
  "$ROOT/target/debug/kshift-mcp" >"$SCRATCH/mcp-response.json"
env KSHIFT_ENDPOINT="$ENDPOINT" KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem" KSHIFT_TOKEN="$OWNER_TOKEN" \
  KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID" KSHIFT_ACCEPTANCE_ANCHOR_ID="$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID" \
  "$ROOT/target/debug/examples/pipeline_acceptance_fixture" pipeline >"$SCRATCH/snapshot-final-backend.json"

# PostgreSQL evidence snapshot.
psql "$DATABASE_URL" -Atc "select json_build_object('bindings',(select count(*) from kshift.github_project_binding),'objects',(select count(*) from kshift.github_external_object),'source_documents',(select count(*) from kshift.github_source_document),'source_comments',(select count(*) from kshift.github_source_comment),'relations',(select count(*) from kshift.github_object_relation),'webhook_deliveries',(select count(*) from kshift.github_delivery),'workflow_instances',(select count(*) from kshift.workflow_instance),'workflow_attestations',(select count(*) from kshift.workflow_attestation))" >"$SCRATCH/postgres-summary.json"
psql "$DATABASE_URL" -Atc "select json_agg(row_to_json(x)) from (select delivery_id,event_name,disposition,projection_revision,received_at from kshift.github_delivery order by received_at) x" >"$SCRATCH/webhook-deliveries.json"
psql "$DATABASE_URL" -Atc "select json_agg(row_to_json(x)) from (select * from kshift.github_webhook_audit order by batch_start) x" >"$SCRATCH/webhook-audit.json"

kill "$SERVER_PID" 2>/dev/null || true
wait "$SERVER_PID" 2>/dev/null || true
SERVER_PID=""

./scripts/rust-toolchain.sh run cargo test -p kshift-server workflow::pipeline::tests::graph_cycle_and_orphan_are_isolated -- --exact --nocapture >"$SCRATCH/orphan-unit.log" 2>&1

if [[ "${KSHIFT_ACCEPTANCE_334_SKIP_UI:-0}" != 1 ]]; then
  KSHIFT_ACCEPTANCE_334_EVIDENCE="$EVIDENCE" KSHIFT_ACCEPTANCE_334_SCRATCH="$SCRATCH"   KSHIFT_DATABASE_URL="$DATABASE_URL" GRPC_PORT="$GRPC_PORT" WEBHOOK_PORT="$WEBHOOK_PORT" KEK="$KEK"   KSHIFT_ACCEPTANCE_PROJECT_ID="$KSHIFT_ACCEPTANCE_PROJECT_ID"   KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID="$KSHIFT_ACCEPTANCE_DISCUSSION_OBJECT_ID"     scripts/acceptance-334/run-ui.sh
fi

VALIDATION_ARGS=(
  --expected "$ROOT/docs/evidence/acceptance-334/expected-effect.json"
  --bootstrap "$SCRATCH/bootstrap.json"
  --source-docs "$SCRATCH/source-docs.json"
  --base "$SCRATCH/snapshot-base.json"
  --fail "$SCRATCH/snapshot-fail.json"
  --stale "$SCRATCH/snapshot-stale.json"
  --truncated "$SCRATCH/snapshot-truncated.json"
  --cycle "$SCRATCH/snapshot-cycle.json"
  --multi "$SCRATCH/snapshot-multi.json"
  --mcp "$SCRATCH/mcp-response.json"
  --webhook-audit "$SCRATCH/webhook-summary.json"
  --webhook-db "$SCRATCH/webhook-summary.json"
  --isolation "$SCRATCH/isolation.json"
  --orphan-unit "$SCRATCH/orphan-unit.log"
  --output "$SCRATCH/matrix.json"
)
if [[ "${KSHIFT_ACCEPTANCE_334_SKIP_UI:-0}" != 1 ]]; then
  VALIDATION_ARGS+=(--parity "$SCRATCH/ui-mcp-parity.json" --ax "$SCRATCH/pipeline-ax-live.json" --screenshots "$SCRATCH/screenshots.json")
fi
set +e
python3 scripts/acceptance-334/validate.py "${VALIDATION_ARGS[@]}" >"$SCRATCH/validator.stdout" 2>"$SCRATCH/validator.stderr"
VALIDATION_RC=$?
set -e
printf '%s\n' "$VALIDATION_RC" >"$SCRATCH/validator-exit-code.txt"

cp "$SCRATCH/bootstrap.json" "$SCRATCH/source-docs.json" "$SCRATCH/snapshot-base.json" "$SCRATCH/snapshot-fail.json" "$SCRATCH/snapshot-stale.json" "$SCRATCH/snapshot-truncated.json" "$SCRATCH/snapshot-cycle.json" "$SCRATCH/snapshot-multi.json" "$SCRATCH/mcp-response.json" "$SCRATCH/snapshot-final-backend.json" "$SCRATCH/isolation.json" "$SCRATCH/postgres-summary.json" "$SCRATCH/webhook-deliveries.json" "$SCRATCH/webhook-audit.json" "$SCRATCH/webhook-summary.json" "$SCRATCH/webhook-bridge-audit.jsonl" "$SCRATCH/replay-stale.json" "$SCRATCH/replay-duplicate.json" "$SCRATCH/github-fixture.json" "$SCRATCH/matrix.json" "$SCRATCH/validator.stdout" "$SCRATCH/validator.stderr" "$SCRATCH/validator-exit-code.txt" "$SCRATCH/orphan-unit.log" "$EVIDENCE/"
printf 'acceptance_334_backend_complete=1\nvalidation_exit=%s\nscratch=%s\n' "$VALIDATION_RC" "$SCRATCH"
exit "$VALIDATION_RC"
