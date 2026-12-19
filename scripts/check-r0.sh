#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

python3 scripts/check_docs.py
python3 sandbox/layout-check/verify.py
python3 scripts/check_ux_signoff.py
python3 scripts/test_check_ux_signoff.py
python3 scripts/test_audit_issue_relations.py
python3 scripts/test_audit_worktrees.py
python3 scripts/test_close_issue.py
python3 scripts/check_spec_governance.py
python3 scripts/test_rust_toolchain.py
python3 scripts/check_rust_toolchain.py

if command -v buf >/dev/null 2>&1; then
  buf lint
else
  npx --yes @bufbuild/buf lint
fi

npx --yes --package ajv-cli@5 --package ajv-formats@3 \
  ajv validate --spec=draft2019 --strict=false -c ajv-formats \
  -s schemas/capability-catalog.schema.json \
  -d capabilities/catalog.v1.json

python3 scripts/test_check_capability_catalog.py
python3 scripts/check_capability_catalog.py
python3 scripts/test_workflow_transition_draft_schema.py
python3 scripts/test_workflow_automation_command_schema.py
python3 scripts/test_workflow_automation_recovery_schema.py

npx --yes --package ajv-cli@5 --package ajv-formats@3 \
  ajv validate --spec=draft2019 --strict=false -c ajv-formats \
  -s schemas/ui-capability-map.schema.json \
  -d capabilities/ui-map.v1.json

npx --yes --package ajv-cli@5 --package ajv-formats@3 \
  ajv validate --spec=draft2019 --strict=false -c ajv-formats \
  -s schemas/ui-exceptions.schema.json \
  -d capabilities/ui-exceptions.v1.json

python3 scripts/test_check_ui_capability_boundaries.py
python3 scripts/check_ui_capability_boundaries.py
npx --yes --package ajv-cli@5 --package ajv-formats@3 \
  ajv validate --spec=draft2019 --strict=false -c ajv-formats \
  -s schemas/platform-capabilities.schema.json \
  -d capabilities/platform-capabilities.v1.json

npx --yes --package ajv-cli@5 --package ajv-formats@3 \
  ajv validate --spec=draft2019 --strict=false -c ajv-formats \
  -s schemas/adapter-utilities.schema.json \
  -d capabilities/adapter-utilities.v1.json

npx --yes --package ajv-cli@5 --package ajv-formats@3 \
  ajv validate --spec=draft2019 --strict=false -c ajv-formats \
  -s schemas/reverse-coverage.schema.json \
  -d capabilities/reverse-coverage.v1.json

python3 scripts/test_check_platform_capabilities.py -v
python3 scripts/check_platform_capabilities.py
python3 scripts/test_check_reverse_coverage.py
python3 scripts/check_reverse_coverage.py

python3 scripts/test_check_pr_capability_evidence.py
python3 scripts/test_navigation_transition_matrix.py
python3 scripts/navigation_transition_matrix.py

npx --yes --package ajv-cli@5 --package ajv-formats@3 \
  ajv validate --spec=draft2019 --strict=false -c ajv-formats \
  -s schemas/release-manifest.schema.json \
  -d schemas/examples/release-manifest.example.json

npx --yes --package ajv-cli@5 --package ajv-formats@3 \
  ajv validate --spec=draft2019 --strict=false -c ajv-formats \
  -s schemas/release-fragment.schema.json \
  -r schemas/release-manifest.schema.json \
  -d schemas/examples/release-fragment.example.json

if [[ -n "${MERMAID_EXTRACTOR:-}" && -f "${MERMAID_EXTRACTOR}" ]]; then
  find . -name '*.md' -not -path './.git/*' -print0 |
    while IFS= read -r -d '' file; do
      if grep -q '^```mermaid$' "$file"; then
        python3 "$MERMAID_EXTRACTOR" "$file" --diagram all >/dev/null
        printf 'mermaid: %s ok\n' "$file"
      fi
    done
else
  printf 'mermaid: skipped; set MERMAID_EXTRACTOR to enable parsing\n'
fi

printf 'R0 checks passed\n'
