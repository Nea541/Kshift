#!/bin/zsh
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

port="${KSHIFT_PIPELINE_CACHE_DB_PORT:-55440}"
cluster_root="$(mktemp -d "${TMPDIR:-/tmp}/kshift-pipeline-cache-pg.XXXXXX")"
data_dir="$cluster_root/data"
socket_dir="$cluster_root/socket"
result="$cluster_root/result.json"
tests_output="$cluster_root/tests.txt"
benchmark_output="${KSHIFT_PIPELINE_CACHE_BENCHMARK_OUTPUT:-docs/evidence/issue-394-workflow-sync-performance/pipeline-cache-benchmark.json}"
tests_evidence="${KSHIFT_PIPELINE_CACHE_TESTS_OUTPUT:-docs/evidence/issue-394-workflow-sync-performance/pipeline-cache-tests.txt}"
mkdir -p "$socket_dir"

cleanup() {
  if [[ -f "$data_dir/postmaster.pid" ]]; then
    pg_ctl -D "$data_dir" -m fast stop >/dev/null 2>&1 || true
  fi
  rm -rf "$cluster_root"
}
trap cleanup EXIT INT TERM

for command in initdb pg_ctl pg_isready psql; do
  command -v "$command" >/dev/null || {
    echo "missing PostgreSQL command: $command" >&2
    exit 1
  }
done

if pg_isready -h 127.0.0.1 -p "$port" >/dev/null 2>&1; then
  echo "PostgreSQL benchmark port $port is already in use" >&2
  exit 1
fi

initdb -D "$data_dir" -A trust -U postgres --no-locale --encoding=UTF8 >/dev/null
pg_ctl -D "$data_dir" \
  -l "$cluster_root/postgres.log" \
  -o "-p $port -k $socket_dir -c listen_addresses=127.0.0.1 -c shared_preload_libraries=pg_stat_statements -c fsync=off -c synchronous_commit=off -c full_page_writes=off -c autovacuum=off -c jit=off -c checkpoint_timeout=1h -c max_wal_size=4GB" \
  start >/dev/null

for _ in {1..60}; do
  if pg_isready -h 127.0.0.1 -p "$port" >/dev/null 2>&1; then
    break
  fi
  sleep 0.2
done
pg_isready -h 127.0.0.1 -p "$port" >/dev/null

database_url="postgresql://postgres@127.0.0.1:${port}/postgres"

TEST_DATABASE_URL="$database_url" \
  ./scripts/rust-toolchain.sh run cargo test --release \
    -p kshift-server \
    --test pipeline_cache_integration \
    pipeline_snapshot_cache_invalidates_on_source_workflow_project_and_scope_changes \
    -- --nocapture 2>&1 | tee "$tests_output"

TEST_DATABASE_URL="$database_url" \
  ./scripts/rust-toolchain.sh run cargo test --release \
    -p kshift-server \
    --test pipeline_cache_integration \
    pipeline_cache_deadline_uses_source_fetched_at \
    -- --nocapture 2>&1 | tee -a "$tests_output"

TEST_DATABASE_URL="$database_url" \
  ./scripts/rust-toolchain.sh run cargo test --release \
    -p kshift-server \
    --test pipeline_cache_integration \
    pipeline_cache_revision_triggers_cover_all_fact_tables \
    -- --nocapture 2>&1 | tee -a "$tests_output"

taskpolicy -l 0 env \
  KSHIFT_PIPELINE_CACHE_BENCHMARK_OUTPUT="$result" \
  TEST_DATABASE_URL="$database_url" \
  ./scripts/rust-toolchain.sh run cargo test --release \
    -p kshift-server \
    --test pipeline_cache_integration \
    pipeline_p256_w64_immutable_cache_benchmark \
    -- --ignored --nocapture 2>&1 | tee -a "$tests_output"

mkdir -p "$(dirname "$benchmark_output")" "$(dirname "$tests_evidence")"
python3 - "$result" "$benchmark_output" "$(git rev-parse HEAD)" "$(psql "$database_url" -Atc 'SHOW server_version')" <<'PY'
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
print(
    f"workflow.pipeline.get cold p50={result['cold_build']['p50_ns']}ns -> "
    f"warm {result['warm_cache_path']['p50_ns']}ns ({result['p50_speedup']:.2f}x); "
    f"p95={result['cold_build']['p95_ns']}ns -> {result['warm_cache_path']['p95_ns']}ns "
    f"({result['p95_speedup']:.2f}x); status={result['status']}"
)
print(f"wrote {destination}")
PY
cp "$tests_output" "$tests_evidence"
python3 - "$tests_evidence" <<'PY'
from pathlib import Path
import sys

path = Path(sys.argv[1])
path.write_text(path.read_text().rstrip("\n") + "\n")
PY
