#!/bin/zsh
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"

port="${KSHIFT_BENCH_DB_PORT:-55439}"
cluster_root="$(mktemp -d "${TMPDIR:-/tmp}/kshift-apply-page-pg.XXXXXX")"
data_dir="$cluster_root/data"
socket_dir="$cluster_root/socket"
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
    echo "missing PostgreSQL 18 command: $command" >&2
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
  -o "-p $port -k $socket_dir -c listen_addresses=127.0.0.1 -c shared_preload_libraries=pg_stat_statements -c fsync=off -c synchronous_commit=off -c full_page_writes=off" \
  start >/dev/null

for _ in {1..60}; do
  if pg_isready -h 127.0.0.1 -p "$port" >/dev/null 2>&1; then
    break
  fi
  sleep 0.2
done
pg_isready -h 127.0.0.1 -p "$port" >/dev/null

TEST_DATABASE_URL="postgresql://postgres@127.0.0.1:${port}/postgres" \
  ./scripts/rust-toolchain.sh run cargo test \
    -p kshift-server \
    --test github_sync_integration \
    apply_page_set_based_performance_benchmark \
    -- --ignored --nocapture
