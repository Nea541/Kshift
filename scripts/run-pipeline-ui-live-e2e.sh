#!/bin/bash
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
umask 077

scratch_root="${KSHIFT_PIPELINE_LIVE_SCRATCH_ROOT:-$HOME/workspace/scratch/kshift-pipeline-ui-live}"
scratch="$scratch_root/$(date +%Y%m%d-%H%M%S)-$$"
mkdir -p "$scratch"
scratch="$(cd "$scratch" && pwd -P)"
printf 'scratch=%s\n' "$scratch"

admin_url="${KSHIFT_LIVE_UI_ADMIN_URL:-postgres://postgres:postgres@127.0.0.1:54329/postgres}"
database_name="kshift_pipeline_ui_$(date +%s)_$$"
database_url="${admin_url%/*}/$database_name"
owner_id="11111111-1111-4111-8111-111111111111"
viewer_id="22222222-2222-4222-8222-222222222222"
project_id="33333333-3333-4333-8333-333333333333"
connection_id="44444444-4444-4444-8444-444444444444"
repository_id="55555555-5555-4555-8555-555555555555"
binding_id="66666666-6666-4666-8666-666666666666"
discussion_id="77777777-7777-4777-8777-777777777777"
issue_id="88888888-8888-4888-8888-888888888888"
relation_id="99999999-9999-4999-8999-999999999999"
token="pipeline-ui-live-viewer"
auth_path="$scratch/auth.json"
server_log="$scratch/server.log"
server_pid=""
swift_pid=""
database_created=0
port="${KSHIFT_PIPELINE_LIVE_PORT:-$(python3 - <<'PY'
import socket
with socket.socket() as sock:
    sock.bind(("127.0.0.1", 0))
    print(sock.getsockname()[1])
PY
)}"
endpoint="https://localhost:$port"
ca_path="$root/fixtures/tls/ca.pem"
cert_path="$root/fixtures/tls/server.pem"
key_path="$root/fixtures/tls/server-key.pem"

cleanup() {
  if [[ -n "$swift_pid" ]]; then
    kill "$swift_pid" 2>/dev/null || true
    wait "$swift_pid" 2>/dev/null || true
  fi
  if [[ -n "$server_pid" ]]; then
    kill "$server_pid" 2>/dev/null || true
    wait "$server_pid" 2>/dev/null || true
  fi
  if [[ "$database_created" == 1 ]]; then
    psql "$admin_url" -v ON_ERROR_STOP=1 -q \
      -c "DROP DATABASE \"$database_name\" WITH (FORCE)" >/dev/null || true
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

./scripts/rust-toolchain.sh run cargo build -p kshift-server >/dev/null
export KSHIFT_DATABASE_URL="$database_url"
"$root/target/debug/kshift-server" migrate >"$scratch/migrate.json"
printf '{"id":"%s","display_name":"Pipeline Owner","is_admin":false}\n' "$owner_id" |
  "$root/target/debug/kshift-server" bootstrap-user
printf '{"id":"%s","display_name":"Pipeline Viewer","is_admin":false}\n' "$viewer_id" |
  "$root/target/debug/kshift-server" bootstrap-user
token_hash="$(printf '%s' "$token" | shasum -a 256 | awk '{print $1}')"
printf '{"tokens":[{"sha256":"%s","user_id":"%s"}]}\n' "$token_hash" "$viewer_id" >"$auth_path"

psql "$database_url" -v ON_ERROR_STOP=1 -q \
  -v owner_id="$owner_id" -v viewer_id="$viewer_id" -v project_id="$project_id" \
  -v connection_id="$connection_id" -v repository_id="$repository_id" -v binding_id="$binding_id" \
  -v discussion_id="$discussion_id" -v issue_id="$issue_id" -v relation_id="$relation_id" <<'SQL'
INSERT INTO kshift.project(id,name,time_zone,current_revision,created_by,created_at,updated_at)
VALUES(:'project_id','Pipeline UI Live','UTC',1,:'owner_id',now(),now());

INSERT INTO kshift.project_member(project_id,user_id,role,created_at,updated_at)
VALUES
  (:'project_id',:'owner_id','admin',now(),now()),
  (:'project_id',:'viewer_id','viewer',now(),now());

INSERT INTO kshift.github_connection(
  id,host,web_base,rest_base,graphql_url,provider_version,capability_profile,app_id,
  client_id,installation_id,app_private_key_ref,client_secret_ref,state,created_by,created_at,updated_at
) VALUES(
  :'connection_id','github.com','https://github.com','https://api.github.com',
  'https://api.github.com/graphql','v1','test',1,'client',1,'ref','ref','active',:'owner_id',now(),now()
);

INSERT INTO kshift.github_repository(
  id,connection_id,repository_id,full_name,visibility,default_branch,archived,allowlisted,
  source_url,last_synced_at,created_at,updated_at
) VALUES(
  :'repository_id',:'connection_id',42,'wyz541/Kshift','private','main',false,true,
  'https://github.com/wyz541/Kshift',now(),now(),now()
);

INSERT INTO kshift.github_project_binding(
  id,project_id,connection_id,repository_uuid,role,is_primary,state,freshness,
  projection_revision,last_success_at,version,created_by,created_at,updated_at
) VALUES(
  :'binding_id',:'project_id',:'connection_id',:'repository_id','read',true,'enabled','fresh',
  7,now(),1,:'owner_id',now(),now()
);

INSERT INTO kshift.github_sync_state(
  binding_id,backfill_complete,last_full_scan_at,last_success_at,last_attempt_at,updated_at
) VALUES(:'binding_id',true,now(),now(),now(),now());

INSERT INTO kshift.github_external_object(
  id,binding_id,kind,external_object_id,source_version,payload_digest,title,workflow_state,
  author_login,source_url,last_synced_at,freshness,metadata,is_truncated,visibility,created_at,updated_at
) VALUES
  (:'discussion_id',:'binding_id','discussion','D_pipeline_live','v1',decode(repeat('00',32),'hex'),
   'Pipeline UI live discussion','open','Pipeline Owner',
   'https://github.com/wyz541/Kshift/discussions/321',now(),'fresh',
   '{"body":"现象 触发条件 影响范围 环境 复现步骤"}'::jsonb,false,'visible',now(),now()),
  (:'issue_id',:'binding_id','issue','1','v1',decode(repeat('00',32),'hex'),
   'Pipeline UI live issue','open','Pipeline Owner',
   'https://github.com/wyz541/Kshift/issues/329',now(),'fresh',
   '{"body":"目标 Goal\n非目标 non-goal\n验收 acceptance Given When Then\n权限 permission"}'::jsonb,
   false,'visible',now(),now());

INSERT INTO kshift.github_source_document(object_id,body_markdown,body_sha256,is_truncated,fetched_at)
VALUES(:'issue_id','目标 Goal
非目标 non-goal
验收 acceptance Given When Then
权限 permission',decode(repeat('11',32),'hex'),false,now());

INSERT INTO kshift.github_object_relation(
  id,binding_id,source_object_id,target_external_object_id,target_object_id,relation_kind,authority,created_at
) VALUES(
  :'relation_id',:'binding_id',:'discussion_id','1',:'issue_id','linked_issue','kshift_local',now()
);
SQL

KSHIFT_BIND_ADDR="127.0.0.1:$port" \
KSHIFT_TLS_CERT_PATH="$cert_path" \
KSHIFT_TLS_KEY_PATH="$key_path" \
KSHIFT_AUTH_FILE="$auth_path" \
RUST_LOG="kshift_server=warn" \
  "$root/target/debug/kshift-server" serve >>"$server_log" 2>&1 &
server_pid=$!
for _ in {1..60}; do
  if ! kill -0 "$server_pid" 2>/dev/null; then
    cat "$server_log" >&2
    exit 1
  fi
  if nc -z 127.0.0.1 "$port" >/dev/null 2>&1; then
    break
  fi
  sleep 1
done
nc -z 127.0.0.1 "$port" >/dev/null

./scripts/build-ffi.sh macos >/dev/null
mkdir -p target/debug
ln -sf ../../.build/ffi/macos/libkshift_ffi.a target/debug/libkshift_ffi.a
ready_file="$scratch/live-ready"
revoke_file="$scratch/live-revoke"
done_file="$scratch/live-done"
error_png="$scratch/pipeline-permission-denied-live.png"
env \
  KSHIFT_ENDPOINT="$endpoint" \
  KSHIFT_CA_PATH="$ca_path" \
  KSHIFT_TLS_DOMAIN="localhost" \
  KSHIFT_TOKEN="$token" \
  KSHIFT_ACTOR_ID="$viewer_id" \
  KSHIFT_PIPELINE_LIVE_PROJECT_ID="$project_id" \
  KSHIFT_PIPELINE_LIVE_ANCHOR_ID="$discussion_id" \
  KSHIFT_PIPELINE_LIVE_READY_FILE="$ready_file" \
  KSHIFT_PIPELINE_LIVE_REVOKE_FILE="$revoke_file" \
  KSHIFT_PIPELINE_LIVE_DONE_FILE="$done_file" \
  KSHIFT_PIPELINE_LIVE_ERROR_PNG="$error_png" \
  swift test --filter DeliveryPipelineLiveTests >"$scratch/swift-live.log" 2>&1 &
swift_pid=$!

for _ in {1..900}; do
  if [[ -f "$ready_file" ]]; then
    break
  fi
  if ! kill -0 "$swift_pid" 2>/dev/null; then
    cat "$scratch/swift-live.log" >&2
    exit 1
  fi
  sleep 0.2
done
if [[ ! -f "$ready_file" ]]; then
  cat "$scratch/swift-live.log" >&2
  echo "Swift live test did not reach the initial successful snapshot." >&2
  exit 1
fi

psql "$database_url" -v ON_ERROR_STOP=1 -q \
  -v project_id="$project_id" -v viewer_id="$viewer_id" <<'SQL'
DELETE FROM kshift.project_member
 WHERE project_id = :'project_id'::uuid
   AND user_id = :'viewer_id'::uuid;
SQL
printf 'revoked\n' >"$revoke_file"

for _ in {1..300}; do
  if [[ -f "$done_file" ]]; then
    break
  fi
  if ! kill -0 "$swift_pid" 2>/dev/null; then
    break
  fi
  sleep 0.2
done
if ! wait "$swift_pid"; then
  cat "$scratch/swift-live.log" >&2
  exit 1
fi
if [[ ! -f "$done_file" ]]; then
  cat "$scratch/swift-live.log" >&2
  echo "Swift live test did not finish its revocation assertion." >&2
  exit 1
fi
if [[ ! -s "$error_png" ]]; then
  echo "Production HostView permission-denied screenshot is missing." >&2
  exit 1
fi
cp "$error_png" "$root/docs/evidence/issue-332-pipeline-ui/pipeline-permission-denied-live.png"
cat "$scratch/swift-live.log"

printf 'pipeline_live=PASS\npermission_revocation=PASS\nscratch=%s\n' "$scratch"
