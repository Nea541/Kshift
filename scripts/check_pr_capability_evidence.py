#!/usr/bin/env python3
"""Validate capability evidence in a GitHub pull-request body."""

from __future__ import annotations

import argparse
import hashlib
import json
import re
import sys
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parent.parent
CATALOG_PATH = Path("capabilities/catalog.v1.json")
UI_MAP_PATH = Path("capabilities/ui-map.v1.json")
UI_EXCEPTIONS_PATH = Path("capabilities/ui-exceptions.v1.json")
CAPABILITY_RE = re.compile(r"\b[a-z][a-z0-9_]*(?:\.[a-z][a-z0-9_]*)+\b")
MAPPING_RE = re.compile(r"\b(?:swiftui|windows)\.[a-z0-9_.-]+\b")
EXCEPTION_RE = re.compile(r"\bui\.[a-z0-9_.-]+\b")
SHA256_RE = re.compile(r"\b[0-9a-f]{64}\b")
EVIDENCE_ROWS = (
    ("R0", ("check-r0.sh",)),
    ("capability catalog", ("check_capability_catalog.py",)),
    ("UI boundary", ("check-platform-boundaries.sh", "check_ui_capability_boundaries.py")),
    ("cross-adapter", ("cross-adapter", "跨适配器")),
    ("CLI contract", ("cli contract", "cli adapter contract", "cli 契约")),
    ("reverse coverage", ("check_reverse_coverage.py", "反向覆盖")),
)
NEGATIVE_RESULT_RE = re.compile(r"(\bnot\s+pass\b|\bfail(?:ed)?\b|未通过|失败)", re.IGNORECASE)


class ValidationError(ValueError):
    """Raised when PR capability evidence is incomplete."""


def _require(condition: bool, message: str) -> None:
    if not condition:
        raise ValidationError(message)


def _load_json(path: Path) -> dict[str, Any]:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise ValidationError(f"cannot read {path}: {error}") from error
    _require(isinstance(value, dict), f"{path}: expected a JSON object")
    return value


def _field(section: str, label: str) -> str:
    pattern = re.compile(rf"^-\s*{re.escape(label)}\s*[:：]\s*(.+)$", re.MULTILINE)
    matches = pattern.findall(section)
    _require(len(matches) == 1, f"Capability 合同 must contain exactly one '{label}' field")
    return matches[0].strip()


def _is_not_applicable_with_reason(value: str) -> bool:
    lowered = value.lower()
    if "n/a" not in lowered and "不适用" not in value:
        return False
    parts = re.split(r"[；;]", value, maxsplit=1)
    return len(parts) == 2 and len(parts[1].strip()) >= 8


def _extract_unique(pattern: re.Pattern[str], value: str) -> set[str]:
    return {match.rstrip(".,;，。；") for match in pattern.findall(value)}


def _evidence_rows(section: str) -> list[tuple[str, str, str]]:
    rows: list[tuple[str, str, str]] = []
    for raw_line in section.splitlines():
        line = raw_line.strip()
        if not line.startswith("|"):
            continue
        cells = [cell.strip() for cell in line.strip("|").split("|")]
        if len(cells) < 3:
            continue
        if cells[0] in {"检查", "Check"} or set(cells[0]) <= {"-", ":", " "}:
            continue
        rows.append((cells[0], cells[1], cells[2]))
    return rows


def _acceptable_result(result: str) -> bool:
    if NEGATIVE_RESULT_RE.search(result):
        return False
    for segment in re.split(r"[;；]", result):
        normalized = re.sub(r"^[\s*`_#>~✅✓-]+", "", segment).lower()
        if normalized.startswith("pass") or normalized.startswith("通过"):
            return True
    return _is_not_applicable_with_reason(result)


def _validate_evidence_table(body: str) -> None:
    start = body.index("## 验收证据")
    next_heading = body.find("\n## ", start + len("## 验收证据"))
    section = body[start : next_heading if next_heading >= 0 else len(body)]
    rows = _evidence_rows(section)
    _require(bool(rows), "验收证据 must contain a Markdown result table")
    for label, check_tokens in EVIDENCE_ROWS:
        matches = [
            result
            for check, source, result in rows
            if any(token in f"{check} {source}".lower() for token in check_tokens)
        ]
        _require(bool(matches), f"验收证据 is missing the {label} row")
        _require(
            all(_acceptable_result(result) for result in matches),
            f"验收证据 {label} row must be PASS/通过 or 不适用 with a reason",
        )


def validate_body(root: Path, body: str) -> None:
    root = root.resolve()
    _require(bool(body.strip()), "PR body is empty")
    _require(re.search(r"\b(?:Part of|Closes)\s+#\d+\b", body) is not None, "PR must link an Issue")
    _require("## Capability 合同" in body, "PR body must contain '## Capability 合同'")
    _require("## 验收证据" in body, "PR body must contain '## 验收证据'")
    _validate_evidence_table(body)

    start = body.index("## Capability 合同")
    next_heading = body.find("\n## ", start + len("## Capability 合同"))
    section = body[start : next_heading if next_heading >= 0 else len(body)]

    capability_value = _field(section, "Capability ID")
    snapshot_value = _field(section, "Catalog snapshot")
    cli_value = _field(section, "CLI 成功路径")
    adapter_value = _field(section, "跨适配器测试")
    mapping_value = _field(section, "UI mapping")
    exception_value = _field(section, "UI-only 例外")

    catalog = _load_json(root / CATALOG_PATH)
    ui_map = _load_json(root / UI_MAP_PATH)
    ui_exceptions = _load_json(root / UI_EXCEPTIONS_PATH)
    catalog_by_id = {
        item["id"]: item
        for item in catalog.get("capabilities", [])
        if isinstance(item, dict) and isinstance(item.get("id"), str)
    }
    catalog_ids = {item["id"] for item in catalog.get("capabilities", []) if isinstance(item, dict)}
    mapping_ids = {item["id"] for item in ui_map.get("mappings", []) if isinstance(item, dict)}
    exception_ids = {item["id"] for item in ui_exceptions.get("items", []) if isinstance(item, dict)}

    capability_is_na = _is_not_applicable_with_reason(capability_value)
    if not capability_is_na:
        referenced = _extract_unique(CAPABILITY_RE, capability_value)
        _require(bool(referenced), "Capability ID must list registered ids or '不适用；原因'")
        unknown = sorted(referenced - catalog_ids)
        _require(not unknown, f"unknown capability ids in PR body: {unknown}")
        _require(
            not _is_not_applicable_with_reason(snapshot_value),
            "Catalog snapshot cannot be 不适用 when Capability ID is applicable",
        )
        _require(
            not _is_not_applicable_with_reason(adapter_value),
            "cross-adapter evidence cannot be 不适用 when Capability ID is applicable",
        )
        if _is_not_applicable_with_reason(cli_value):
            unsupported_cli = sorted(
                capability_id
                for capability_id in referenced
                if catalog_by_id[capability_id].get("exposure", {}).get("cli")
                not in {"not_applicable", "forbidden"}
            )
            _require(
                not unsupported_cli,
                f"CLI N/A is not supported by capability metadata for: {unsupported_cli}",
            )

    if not _is_not_applicable_with_reason(snapshot_value):
        digest = hashlib.sha256((root / CATALOG_PATH).read_bytes()).hexdigest()
        _require("capabilities/catalog.v1.json" in snapshot_value, "catalog snapshot must name catalog.v1.json")
        hashes = set(SHA256_RE.findall(snapshot_value.lower()))
        _require(digest in hashes, f"catalog snapshot hash must match current SHA-256 {digest}")

    if not _is_not_applicable_with_reason(cli_value):
        _require(
            "kshift-cli" in cli_value or "test-cli-contract.sh" in cli_value,
            "CLI evidence must name kshift-cli or test-cli-contract.sh, or use '不适用；原因'",
        )

    if not _is_not_applicable_with_reason(adapter_value):
        _require(
            _acceptable_result(adapter_value),
            "cross-adapter evidence must start with PASS/通过 after an explicit separator, or use '不适用；原因'",
        )

    if _is_not_applicable_with_reason(mapping_value):
        if not capability_is_na:
            unsupported_ui = sorted(
                capability_id
                for capability_id in referenced
                if catalog_by_id[capability_id].get("exposure", {}).get("ui")
                in {"active", "derived"}
            )
            _require(
                not unsupported_ui,
                f"UI mapping N/A is not supported by capability metadata for: {unsupported_ui}",
            )
    else:
        referenced_mappings = _extract_unique(MAPPING_RE, mapping_value)
        _require(bool(referenced_mappings), "UI mapping must list mapping ids or '不适用；原因'")
        unknown_mappings = sorted(referenced_mappings - mapping_ids)
        _require(not unknown_mappings, f"unknown UI mapping ids in PR body: {unknown_mappings}")

    if exception_value.strip() not in {"无", "none", "None"} and not _is_not_applicable_with_reason(exception_value):
        referenced_exceptions = _extract_unique(EXCEPTION_RE, exception_value)
        _require(bool(referenced_exceptions), "UI-only exceptions must list ids or '无'/'不适用；原因'")
        unknown_exceptions = sorted(referenced_exceptions - exception_ids)
        _require(not unknown_exceptions, f"unknown UI-only exception ids in PR body: {unknown_exceptions}")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    source = parser.add_mutually_exclusive_group(required=True)
    source.add_argument("--body")
    source.add_argument("--body-file", type=Path)
    parser.add_argument("--root", type=Path, default=ROOT)
    args = parser.parse_args(argv)
    try:
        body = args.body if args.body is not None else args.body_file.read_text(encoding="utf-8")
        validate_body(args.root, body)
    except (ValidationError, OSError) as error:
        print(f"PR capability evidence check failed: {error}", file=sys.stderr)
        return 1
    print("PR capability evidence check passed.")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
