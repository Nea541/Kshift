#!/bin/zsh
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

admin_url="${BENCH_DATABASE_URL:-postgresql:///postgres}"
samples="${BENCH_SAMPLES:-30}"
warmup="${BENCH_WARMUP:-5}"
output="${BENCH_OUTPUT:-docs/evidence/issue-391-task-reads/benchmark.json}"
database="kshift_task_reads_bench_$(date +%Y%m%d%H%M%S)_$$"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/kshift-task-reads-bench.XXXXXX")"
project_id="00000000-0000-4000-8000-000000000391"
actor_id="00000000-0000-4000-8000-000000000392"
task_id="$(python3 - <<'PY'
import hashlib
import uuid
print(uuid.UUID(bytes=hashlib.md5(b'task-read-task-2500').digest()))
PY
)"

bench_url="$(
  python3 - "$admin_url" "$database" <<'PY'
import sys
from urllib.parse import urlsplit

url, database = sys.argv[1:3]
parts = urlsplit(url)
if parts.scheme not in {"postgres", "postgresql"}:
    raise SystemExit("BENCH_DATABASE_URL must be a postgres:// or postgresql:// URL")
netloc = parts.netloc or "127.0.0.1:5432"
url = f"{parts.scheme}://{netloc}/{database}"
if parts.query:
    url += f"?{parts.query}"
if parts.fragment:
    url += f"#{parts.fragment}"
print(url)
PY
)"

cleanup() {
  psql "$admin_url" -v ON_ERROR_STOP=1 -Atc \
    "SELECT pg_terminate_backend(pid) FROM pg_stat_activity WHERE datname = '$database' AND pid <> pg_backend_pid()" \
    >/dev/null 2>&1 || true
  psql "$admin_url" -v ON_ERROR_STOP=1 -c "DROP DATABASE IF EXISTS \"$database\"" \
    >/dev/null 2>&1 || true
  rm -rf "$scratch"
}
if [[ "${BENCH_KEEP_DATABASE:-0}" == "1" ]]; then
  trap - EXIT
  echo "kept benchmark database: $database" >&2
  echo "kept benchmark scratch: $scratch" >&2
else
  trap cleanup EXIT
fi

psql "$admin_url" -v ON_ERROR_STOP=1 -c "CREATE DATABASE \"$database\"" >/dev/null
for migration in migrations/0*.sql; do
  psql "$bench_url" -v ON_ERROR_STOP=1 -1 -q -f "$migration"
done

psql "$bench_url" -v ON_ERROR_STOP=1 -q <<SQL
INSERT INTO kshift.app_user(id, display_name, is_admin, is_active, created_at)
VALUES ('$actor_id', 'P5K Task Reader', false, true, TIMESTAMPTZ '2026-01-01 00:00:00+00');

INSERT INTO kshift.app_user(id, display_name, is_admin, is_active, created_at)
SELECT md5('task-read-member-' || value)::uuid,
       'P5K Member ' || value,
       false,
       true,
       TIMESTAMPTZ '2026-01-01 00:00:00+00'
FROM generate_series(1, 99) AS value;

INSERT INTO kshift.project(
    id, name, time_zone, current_revision, created_by, created_at, updated_at
) VALUES (
    '$project_id', 'P5K Task Reads', 'UTC', 5101, '$actor_id',
    TIMESTAMPTZ '2026-01-01 00:00:00+00', TIMESTAMPTZ '2026-01-01 00:00:00+00'
);

INSERT INTO kshift.project_member(project_id, user_id, role, created_at, updated_at)
VALUES ('$project_id', '$actor_id', 'admin', TIMESTAMPTZ '2026-01-01 00:00:00+00', TIMESTAMPTZ '2026-01-01 00:00:00+00');

INSERT INTO kshift.project_member(project_id, user_id, role, created_at, updated_at)
SELECT '$project_id', md5('task-read-member-' || value)::uuid, 'editor',
       TIMESTAMPTZ '2026-01-01 00:00:00+00', TIMESTAMPTZ '2026-01-01 00:00:00+00'
FROM generate_series(1, 99) AS value;

INSERT INTO kshift.task(
    id, project_id, title, description_markdown, status, priority, planned_on,
    starts_on, due_on, tags, parent_task_id, version,
    created_by, updated_by, created_at, updated_at
)
SELECT
    md5('task-read-task-' || value)::uuid,
    '$project_id',
    'P5K task ' || value,
    repeat('x', 2048),
    (ARRAY['todo', 'in_progress', 'blocked', 'done'])[1 + ((value - 1) % 4)],
    1 + ((value - 1) % 5),
    DATE '2026-01-01' + ((value - 1) % 365),
    DATE '2026-01-01' + ((value - 1) % 365) - 1,
    DATE '2026-01-01' + ((value - 1) % 365) + 1,
    ARRAY['p5k', 'task-read'],
    CASE WHEN value > 1 THEN md5('task-read-task-' || (value - 1))::uuid END,
    1 + (value % 7),
    '$actor_id',
    '$actor_id',
    TIMESTAMPTZ '2026-01-01 00:00:00+00' + value * INTERVAL '1 second',
    TIMESTAMPTZ '2026-01-01 00:00:00+00' + value * INTERVAL '1 second'
FROM generate_series(1, 5000) AS value;

INSERT INTO kshift.task_assignee(task_id, user_id)
SELECT md5('task-read-task-' || value)::uuid,
       md5('task-read-member-' || (1 + ((value - 1) % 99)))::uuid
FROM generate_series(1, 5000) AS value;

INSERT INTO kshift.task_dependency(task_id, depends_on_task_id)
SELECT md5('task-read-task-' || value)::uuid,
       md5('task-read-task-' || (value - 1))::uuid
FROM generate_series(2, 5000) AS value;

INSERT INTO kshift.audit_log(
    id, project_id, actor_id, client_id, command_id, command_name,
    entity_type, entity_id, before_data, after_data, occurred_at, project_revision
)
SELECT
    md5('task-read-audit-' || value)::uuid,
    '$project_id',
    '$actor_id',
    md5('task-read-client-' || value)::uuid,
    md5('task-read-command-' || value)::uuid,
    (ARRAY['create_task', 'update_task', 'status_changed'])[1 + ((value - 1) % 3)],
    'task',
    '$task_id',
    jsonb_build_object('title', 'before-' || value, 'description_markdown', repeat('b', 1024)),
    jsonb_build_object('title', 'after-' || value, 'description_markdown', repeat('a', 1024)),
    TIMESTAMPTZ '2026-01-01 00:00:00+00' + value * INTERVAL '1 second',
    5001 + value
FROM generate_series(1, 100) AS value;

ANALYZE kshift.project;
ANALYZE kshift.project_member;
ANALYZE kshift.task;
ANALYZE kshift.task_assignee;
ANALYZE kshift.task_dependency;
ANALYZE kshift.audit_log;
VACUUM (ANALYZE) kshift.project;
VACUUM (ANALYZE) kshift.project_member;
VACUUM (ANALYZE) kshift.task;
VACUUM (ANALYZE) kshift.task_assignee;
VACUUM (ANALYZE) kshift.task_dependency;
VACUUM (ANALYZE) kshift.audit_log;
SQL

./scripts/rust-toolchain.sh run cargo build --locked --release \
  -p kshift-server --example task_read_benchmark

result="$scratch/result.json"
env \
  KSHIFT_BENCH_DATABASE_URL="$bench_url" \
  KSHIFT_BENCH_PROJECT_ID="$project_id" \
  KSHIFT_BENCH_ACTOR_ID="$actor_id" \
  KSHIFT_BENCH_TASK_ID="$task_id" \
  KSHIFT_BENCH_SAMPLES="$samples" \
  KSHIFT_BENCH_WARMUP="$warmup" \
  ./target/release/examples/task_read_benchmark >"$result"

mkdir -p "$(dirname "$output")"
python3 - "$result" "$output" "$(git rev-parse HEAD)" "$(psql "$bench_url" -Atc 'SHOW server_version')" <<'PY'
import json
import platform
import sys
from pathlib import Path

source, destination, git_sha, postgres_version = sys.argv[1:5]
result = json.loads(Path(source).read_text())
result["git_sha"] = git_sha
result["environment"] = {
    "system": platform.system(),
    "release": platform.release(),
    "machine": platform.machine(),
    "processor": platform.processor(),
    "postgresql_version": postgres_version,
    "rust_profile": "release",
}
Path(destination).write_text(json.dumps(result, ensure_ascii=False, indent=2, sort_keys=True) + "\n")
for capability in result["capabilities"]:
    print(
        f"{capability['capability_id']} "
        f"p50={capability['before']['p50_ns']}ns -> {capability['after']['p50_ns']}ns "
        f"({capability['p50_speedup']:.2f}x); "
        f"p95={capability['before']['p95_ns']}ns -> {capability['after']['p95_ns']}ns "
        f"({capability['p95_speedup']:.2f}x); status={capability['status']}"
    )
print(f"wrote {destination}")
PY
