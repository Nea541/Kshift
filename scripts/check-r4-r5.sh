#!/bin/zsh
set -euo pipefail

root="$(cd "$(dirname "$0")/.." && pwd)"
cd "$root"
mkdir -p "$TMPDIR/codex-kshift"
scratch="$(mktemp -d "$TMPDIR/codex-kshift/r4-r5-check.XXXXXX")"
trap 'python3 -c "import shutil,sys; shutil.rmtree(sys.argv[1], ignore_errors=True)" "$scratch"' EXIT

python3 scripts/check_docs.py
PYTHONPATH=ops python3 -m unittest discover -s ops/tests -p 'test_*.py' -v
node --test release/test/release.test.mjs
node --check release/tools/runtime-evidence.mjs
node release/tools/runtime-evidence.mjs source-digest --root . --platform server >/dev/null
node release/tools/runtime-evidence.mjs source-digest --root . --platform macos >/dev/null

for note in release/notes/v*.md; do
  [[ -s "$note" ]] || {
    echo "release note is empty: $note" >&2
    exit 1
  }
done

for script in deploy/*.sh release/platform/*.sh scripts/test-server-launchd-restart.sh \
  scripts/run-server-release-gates.sh scripts/run-macos-release-gates.sh; do
  zsh -n "$script"
done

grep -Fq 'exec "$home/bin/kshift-server" serve' release/platform/build-server.sh || {
  echo 'kshift-server-run must start the serve command' >&2
  exit 1
}

if [[ "${KSHIFT_RUN_LAUNCHD_TEST:-0}" == "1" ]]; then
  ./scripts/test-launchd-restart.sh
fi

if [[ "${KSHIFT_RUN_SERVER_LAUNCHD_TEST:-0}" == "1" ]]; then
  ./scripts/test-server-launchd-restart.sh
fi

if [[ "${KSHIFT_RUN_PREVIEW_LIFECYCLE:-0}" == "1" ]]; then
  ./scripts/test-preview-lifecycle.sh
fi

if [[ -n "${TEST_DATABASE_URL:-}" ]]; then
  ./scripts/rust-toolchain.sh run cargo test --locked -p kshift-server \
    --test load_integration --test restart_integration
fi

for template in ops/launchd/*.plist.template; do
  rendered="$scratch/$(basename "$template" .template)"
  sed \
    -e 's|__KSHIFT_HOME__|/Library/Application Support/Kshift|g' \
    -e 's|__KSHIFT_LOG_DIR__|/Library/Logs/Kshift|g' \
    -e 's|__KSHIFT_BACKUP_DIR__|/Library/Application Support/Kshift/backups|g' \
    -e 's|__KSHIFT_DATA_DIR__|/Library/Application Support/Kshift|g' \
    -e 's|__KSHIFT_SERVICE_USER__|_kshift|g' \
    -e 's|__KSHIFT_AGE_RECIPIENT_FILE__|/Library/Application Support/Kshift/etc/age-recipient.txt|g' \
    -e 's|__KSHIFT_SOURCE_COMMIT__|aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa|g' \
    -e 's|__KSHIFT_HEALTH_URL__|http://127.0.0.1:8080/healthz|g' \
    -e 's|__KSHIFT_MIN_FREE_GIB__|10|g' \
    "$template" > "$rendered"
  if command -v plutil >/dev/null 2>&1; then
    plutil -lint "$rendered"
  fi
done

if command -v actionlint >/dev/null 2>&1; then
  actionlint .github/workflows/*.yml
else
  echo 'actionlint not installed; skipped workflow lint' >&2
fi

echo 'R4/R5 checks passed'
