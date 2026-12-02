#!/usr/bin/env python3
"""Positive and negative tests for PR capability evidence governance."""

from __future__ import annotations

import hashlib
import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SPEC = importlib.util.spec_from_file_location(
    "check_pr_capability_evidence",
    ROOT / "scripts" / "check_pr_capability_evidence.py",
)
assert SPEC and SPEC.loader
MODULE = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(MODULE)


def valid_body() -> str:
    digest = hashlib.sha256((ROOT / "capabilities/catalog.v1.json").read_bytes()).hexdigest()
    return f"""## 结论

Test PR.

Part of #219

## Capability 合同

- Capability ID：`task.update`
- Catalog snapshot：`capabilities/catalog.v1.json @ {digest}`
- CLI 成功路径：PASS；`bash scripts/test-cli-contract.sh`
- 跨适配器测试：PASS；client、FFI、UI mapping tests
- UI mapping：`swiftui.task.update.editor`、`windows.task.update.editor`
- UI-only 例外：`ui.shared.filter-popover`

## 验收证据

| 检查 | 结果 |
| --- | --- |
| R0 | `./scripts/check-r0.sh` | PASS |
| Capability catalog | `python3 scripts/check_capability_catalog.py` | PASS |
| UI boundary | `./scripts/check-platform-boundaries.sh` | PASS |
| Cross-adapter | `cargo test --locked --workspace` | PASS |
| CLI contract | `bash scripts/test-cli-contract.sh` | PASS |
| Reverse coverage | `python3 scripts/check_reverse_coverage.py` | PASS |
"""


class PrCapabilityEvidenceTests(unittest.TestCase):
    def validate(self, body: str) -> None:
        MODULE.validate_body(ROOT, body)

    def test_valid_body(self) -> None:
        self.validate(valid_body())

    def test_missing_capability_section_fails(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "Capability 合同"):
            self.validate("Part of #219\n\n## 验收证据\n")

    def test_missing_required_evidence_row_fails(self) -> None:
        body = valid_body().replace(
            "| UI boundary | `./scripts/check-platform-boundaries.sh` | PASS |\n",
            "",
        )
        with self.assertRaisesRegex(MODULE.ValidationError, "UI boundary row"):
            self.validate(body)

    def test_missing_reverse_coverage_row_fails(self) -> None:
        body = valid_body().replace(
            "| Reverse coverage | `python3 scripts/check_reverse_coverage.py` | PASS |\n",
            "",
        )
        with self.assertRaisesRegex(MODULE.ValidationError, "reverse coverage row"):
            self.validate(body)

    def test_missing_r0_row_fails(self) -> None:
        body = valid_body().replace(
            "| R0 | `./scripts/check-r0.sh` | PASS |\n",
            "",
        )
        with self.assertRaisesRegex(MODULE.ValidationError, "R0 row"):
            self.validate(body)

    def test_non_deterministic_evidence_result_fails(self) -> None:
        body = valid_body().replace(
            "| Cross-adapter | `cargo test --locked --workspace` | PASS |",
            "| Cross-adapter | `cargo test --locked --workspace` | 已检查 |",
        )
        with self.assertRaisesRegex(MODULE.ValidationError, "must be PASS/通过"):
            self.validate(body)

    def test_negative_evidence_results_fail(self) -> None:
        for negative in ("NOT PASS", "FAIL", "FAILED", "未通过", "失败"):
            with self.subTest(negative=negative):
                body = valid_body().replace(
                    "| Cross-adapter | `cargo test --locked --workspace` | PASS |",
                    f"| Cross-adapter | `cargo test --locked --workspace` | {negative} |",
                )
                with self.assertRaisesRegex(MODULE.ValidationError, "must be PASS/通过"):
                    self.validate(body)

    def test_negative_cross_adapter_field_fails(self) -> None:
        body = valid_body().replace(
            "- 跨适配器测试：PASS；client、FFI、UI mapping tests",
            "- 跨适配器测试：NOT PASS；client、FFI、UI mapping tests",
        )
        with self.assertRaisesRegex(MODULE.ValidationError, "cross-adapter evidence"):
            self.validate(body)

    def test_snapshot_cannot_be_not_applicable_for_applicable_capability(self) -> None:
        body = valid_body().replace(
            f"- Catalog snapshot：`capabilities/catalog.v1.json @ {hashlib.sha256((ROOT / 'capabilities/catalog.v1.json').read_bytes()).hexdigest()}`",
            "- Catalog snapshot：不适用；本 PR 不适用",
        )
        with self.assertRaisesRegex(MODULE.ValidationError, "Catalog snapshot cannot be 不适用"):
            self.validate(body)

    def test_mapping_cannot_be_not_applicable_for_ui_active_capability(self) -> None:
        body = valid_body().replace(
            "- UI mapping：`swiftui.task.update.editor`、`windows.task.update.editor`",
            "- UI mapping：不适用；本 PR 不适用",
        )
        with self.assertRaisesRegex(MODULE.ValidationError, "UI mapping N/A is not supported"):
            self.validate(body)

    def test_mapping_not_applicable_allowed_when_catalog_ui_is_not_active(self) -> None:
        body = valid_body().replace("`task.update`", "`event.watch`", 1)
        body = body.replace(
            "- CLI 成功路径：PASS；`bash scripts/test-cli-contract.sh`",
            "- CLI 成功路径：不适用；该能力没有 CLI exposure",
        )
        body = body.replace(
            "- UI mapping：`swiftui.task.update.editor`、`windows.task.update.editor`",
            "- UI mapping：不适用；该能力只有 server/client projection，没有 UI surface",
        )
        body = body.replace(
            "| CLI contract | `bash scripts/test-cli-contract.sh` | PASS |",
            "| CLI contract | capability metadata | 不适用；该能力没有 CLI exposure |",
        )
        self.validate(body)

    def test_adapter_cannot_be_not_applicable_for_applicable_capability(self) -> None:
        body = valid_body().replace(
            "- 跨适配器测试：PASS；client、FFI、UI mapping tests",
            "- 跨适配器测试：不适用；本 PR 不适用",
        )
        with self.assertRaisesRegex(MODULE.ValidationError, "cross-adapter evidence cannot be 不适用"):
            self.validate(body)

    def test_cli_not_applicable_requires_catalog_support(self) -> None:
        body = valid_body().replace(
            "- CLI 成功路径：PASS；`bash scripts/test-cli-contract.sh`",
            "- CLI 成功路径：不适用；该能力没有 CLI exposure",
        )
        with self.assertRaisesRegex(MODULE.ValidationError, "CLI N/A is not supported"):
            self.validate(body)

    def test_cli_not_applicable_allowed_when_catalog_has_no_cli_exposure(self) -> None:
        digest = hashlib.sha256((ROOT / "capabilities/catalog.v1.json").read_bytes()).hexdigest()
        body = valid_body().replace("`task.update`", "`project.snapshot`", 1)
        body = body.replace(
            "`swiftui.task.update.editor`、`windows.task.update.editor`",
            "`swiftui.project.snapshot`",
        )
        body = body.replace(
            "- CLI 成功路径：PASS；`bash scripts/test-cli-contract.sh`",
            "- CLI 成功路径：不适用；该能力没有 CLI exposure",
        )
        body = body.replace(
            "| CLI contract | `bash scripts/test-cli-contract.sh` | PASS |",
            "| CLI contract | capability metadata | 不适用；该能力没有 CLI exposure |",
        )
        self.validate(body)

    def test_not_applicable_result_without_reason_fails(self) -> None:
        body = valid_body().replace(
            "| CLI contract | `bash scripts/test-cli-contract.sh` | PASS |",
            "| CLI contract | `r1-service` conditional step | 不适用 |",
        )
        with self.assertRaisesRegex(MODULE.ValidationError, "不适用 with a reason"):
            self.validate(body)

    def test_unknown_capability_fails(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "unknown capability ids"):
            self.validate(valid_body().replace("`task.update`", "`task.unknown`", 1))

    def test_not_applicable_without_reason_fails(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "Capability ID"):
            self.validate(valid_body().replace("`task.update`", "`不适用`", 1))

    def test_catalog_hash_mismatch_fails(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "catalog snapshot hash"):
            self.validate(valid_body().replace(hashlib.sha256((ROOT / "capabilities/catalog.v1.json").read_bytes()).hexdigest(), "0" * 64))

    def test_unknown_mapping_fails(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "unknown UI mapping ids"):
            self.validate(valid_body().replace("swiftui.task.update.editor", "swiftui.not-registered"))

    def test_cli_claim_without_command_fails(self) -> None:
        with self.assertRaisesRegex(MODULE.ValidationError, "CLI evidence"):
            self.validate(valid_body().replace("PASS；`bash scripts/test-cli-contract.sh`", "`已手工验证`", 1))


if __name__ == "__main__":
    unittest.main()
