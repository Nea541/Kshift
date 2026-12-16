#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
READY_FILE="$TMP_DIR/server-ready.txt"
SERVER_LOG="$TMP_DIR/mock-server.log"
OUTPUT="${1:-$ROOT/docs/evidence/runtime-performance/baseline.json}"

cleanup() {
  if [[ -n "${SERVER_PID:-}" ]]; then
    kill "$SERVER_PID" 2>/dev/null || true
    wait "$SERVER_PID" 2>/dev/null || true
  fi
  python3 -c 'import shutil,sys; shutil.rmtree(sys.argv[1], ignore_errors=True)' "$TMP_DIR"
}
trap cleanup EXIT

cd "$ROOT"
export CARGO_HOME="$ROOT/.build/cargo-home"
mkdir -p "$CARGO_HOME"
if [[ ! -e "$CARGO_HOME/registry" && -d "$HOME/.cargo/registry" ]]; then
  ln -s "$HOME/.cargo/registry" "$CARGO_HOME/registry"
fi
"$ROOT/scripts/rust-toolchain.sh" run cargo build --locked --offline -p kshift-client --example mock_server
"$ROOT/scripts/rust-toolchain.sh" run cargo build --locked --offline -p kshift-cli

"$ROOT/target/debug/examples/mock_server" \
  --cert "$ROOT/fixtures/tls/server.pem" \
  --key "$ROOT/fixtures/tls/server-key.pem" \
  --ready-file "$READY_FILE" \
  --delay-ms 0 \
  >"$SERVER_LOG" 2>&1 &
SERVER_PID=$!

for _ in $(seq 1 100); do
  [[ -s "$READY_FILE" ]] && break
  if ! kill -0 "$SERVER_PID" 2>/dev/null; then
    cat "$SERVER_LOG" >&2
    exit 1
  fi
  sleep 0.1
done
[[ -s "$READY_FILE" ]] || { cat "$SERVER_LOG" >&2; exit 1; }

export KSHIFT_ENDPOINT
KSHIFT_ENDPOINT="$(head -n 1 "$READY_FILE")"
export KSHIFT_CA_PATH="$ROOT/fixtures/tls/ca.pem"
export KSHIFT_TOKEN="smoke-token"
python3 "$ROOT/scripts/runtime_benchmark.py" run \
  --plan "$ROOT/docs/evidence/runtime-performance/benchmark-plan.v1.json" \
  --output "$OUTPUT" \
  --root "$ROOT"
printf 'baseline=%s\n' "$OUTPUT"
