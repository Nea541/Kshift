#!/bin/zsh
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

admin_url="${BENCH_DATABASE_URL:-postgresql:///postgres}"
duration_secs="${BENCH_DURATION_SECS:-5}"
database="kshift_audit_bench_$(date +%Y%m%d%H%M%S)_$$"
scratch="$(mktemp -d "${TMPDIR:-/tmp}/kshift-audit-bench.XXXXXX")"

bench_url="$(
  python3 - "$admin_url" "$database" <<'PY'
import sys
from urllib.parse import urlsplit

url, database = sys.argv[1:3]
parts = urlsplit(url)
if parts.scheme not in {"postgres", "postgresql"}:
    raise SystemExit("BENCH_DATABASE_URL must be a postgres:// or postgresql:// URL")
url = f"{parts.scheme}://{parts.netloc}/{database}"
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
trap cleanup EXIT

psql "$admin_url" -v ON_ERROR_STOP=1 -c "CREATE DATABASE \"$database\"" >/dev/null

for migration in migrations/0*.sql; do
  [[ "$migration" == *0016_audit_performance_indexes.sql ]] && continue
  psql "$bench_url" -v ON_ERROR_STOP=1 -1 -q -f "$migration"
done

project_id="00000000-0000-4000-8000-000000000391"
actor_id="00000000-0000-4000-8000-000000000392"

psql "$bench_url" -v ON_ERROR_STOP=1 -q <<SQL
INSERT INTO kshift.app_user(id, display_name, is_admin, is_active)
VALUES ('$actor_id', 'Audit Benchmark', true, true);

INSERT INTO kshift.project(
    id, name, time_zone, current_revision, created_by, created_at, updated_at
) VALUES (
    '$project_id', 'Audit Benchmark', 'UTC', 50000, '$actor_id',
    TIMESTAMPTZ '2026-01-01 00:00:00+00', TIMESTAMPTZ '2026-01-01 00:00:00+00'
);

INSERT INTO kshift.audit_log(
    id, project_id, actor_id, client_id, command_id, command_name,
    entity_type, entity_id, before_data, after_data, occurred_at, project_revision
)
SELECT
    md5('audit-' || value)::uuid,
    '$project_id',
    '$actor_id',
    md5('client-' || value)::uuid,
    md5('event-' || value)::uuid,
    'update_task',
    'task',
    md5('task-' || value)::uuid,
    jsonb_build_object(
        'title', 'before-title-' || value,
        'description_markdown', repeat('b', 8192)
    ),
    jsonb_build_object(
        'title', 'after-title-' || value,
        'description_markdown', repeat('a', 8192)
    ),
    TIMESTAMPTZ '2026-01-01 00:00:00+00' + value * INTERVAL '1 second',
    NULL
FROM generate_series(1, 5000) AS value;

INSERT INTO kshift.change_event(
    project_id, revision, schema_version, command_id, payload, created_at, expires_at
)
SELECT
    '$project_id',
    value,
    3,
    md5('event-' || value)::uuid,
    decode(repeat('00', 32), 'hex'),
    TIMESTAMPTZ '2026-01-01 00:00:00+00' + value * INTERVAL '1 second',
    TIMESTAMPTZ '2030-01-01 00:00:00+00'
FROM generate_series(1, 50000) AS value;

ANALYZE kshift.audit_log;
ANALYZE kshift.change_event;
SQL

cat >"$scratch/old.sql" <<SQL
SELECT a.id, COALESCE(a.project_revision, e.revision) AS revision,
       a.actor_id, a.command_name, a.entity_type, a.entity_id,
       a.before_data, a.after_data, a.occurred_at
FROM kshift.audit_log a
LEFT JOIN kshift.change_event e
  ON a.project_revision IS NULL AND e.project_id = a.project_id AND e.command_id = a.command_id
WHERE a.project_id = '$project_id'
ORDER BY a.occurred_at DESC, a.id DESC
LIMIT 100;
SQL

cat >"$scratch/new.sql" <<SQL
SELECT a.id, COALESCE(a.project_revision, e.revision) AS revision,
       a.actor_id, a.command_name, a.entity_type, a.entity_id,
       COALESCE(
           CASE WHEN jsonb_typeof(a.after_data->'title') = 'string'
                THEN a.after_data->>'title' END,
           CASE WHEN jsonb_typeof(a.after_data->'name') = 'string'
                THEN a.after_data->>'name' END,
           CASE WHEN jsonb_typeof(a.after_data->'display_name') = 'string'
                THEN a.after_data->>'display_name' END,
           CASE WHEN jsonb_typeof(a.before_data->'title') = 'string'
                THEN a.before_data->>'title' END,
           CASE WHEN jsonb_typeof(a.before_data->'name') = 'string'
                THEN a.before_data->>'name' END,
           CASE WHEN jsonb_typeof(a.before_data->'display_name') = 'string'
                THEN a.before_data->>'display_name' END
       ) AS label,
       a.occurred_at
FROM kshift.audit_log a
LEFT JOIN kshift.change_event e
  ON a.project_revision IS NULL AND e.project_id = a.project_id AND e.command_id = a.command_id
WHERE a.project_id = '$project_id'
ORDER BY a.occurred_at DESC, a.id DESC
LIMIT 100;
SQL

run_benchmark() {
  local label="$1"
  local query_file="$2"
  local output latency tps

  pgbench -n -c 1 -j 1 -T 2 -f "$query_file" "$bench_url" >/dev/null
  output="$(pgbench -n -c 1 -j 1 -T "$duration_secs" -f "$query_file" "$bench_url")"
  latency="$(printf '%s\n' "$output" | awk -F'= ' '/latency average =/ {print $2}')"
  tps="$(printf '%s\n' "$output" | awk -F'= ' '/tps =/ {print $2}')"
  printf '%s\tlatency=%s\ttps=%s\n' "$label" "$latency" "$tps"
}

print_plan() {
  local label="$1"
  local query_file="$2"
  local query
  query="$(cat "$query_file")"
  printf '\nPLAN %s\n' "$label"
  psql "$bench_url" -v ON_ERROR_STOP=1 -X -q -c "EXPLAIN (ANALYZE, BUFFERS) $query"
}

print_plan pre-index-old "$scratch/old.sql"
run_benchmark pre-index-old "$scratch/old.sql"

psql "$bench_url" -v ON_ERROR_STOP=1 -1 -q -f migrations/0016_audit_performance_indexes.sql
psql "$bench_url" -v ON_ERROR_STOP=1 -q -c "ANALYZE kshift.audit_log; ANALYZE kshift.change_event;"

print_plan post-index-old "$scratch/old.sql"
run_benchmark post-index-old "$scratch/old.sql"
print_plan post-index-new "$scratch/new.sql"
run_benchmark post-index-new "$scratch/new.sql"
