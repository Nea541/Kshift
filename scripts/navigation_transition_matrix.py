#!/usr/bin/env python3
"""Validate the Issue #393 UI navigation-transition performance matrix."""

from __future__ import annotations

import argparse
import hashlib
import json
import math
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parent.parent
DEFAULT_MATRIX = Path(
    "docs/evidence/runtime-performance/issue-393-navigation/navigation-transition-matrix.json"
)
CATALOG_PATH = Path("capabilities/catalog.v1.json")

REQUIRED_ROWS = {
    "ui.page_switch.enter_people_schedule",
    "ui.page_switch.enter_work_list",
    "ui.page_switch.enter_board",
    "ui.page_switch.enter_calendar",
    "ui.page_switch.enter_table",
    "ui.work_list.layout_switch.list",
    "ui.work_list.layout_switch.board",
    "ui.work_list.layout_switch.timeline",
    "ui.people_schedule.presentation_switch",
    "ui.people_schedule.period_switch",
    "ui.mixed.action_to_layout",
}
OWNERSHIPS = {"kshift_owned", "mixed", "os_render_bound"}
CLASSIFICATIONS = {
    "narrow_path_achieved",
    "missed",
    "not_measured",
    "diagnostic_only",
}
MEASURED_FIELDS = ("fixture_id", "environment_id", "metric", "cache_state")


class MatrixError(ValueError):
    """Raised when matrix evidence is incomplete or overclaims results."""


def _load(path: Path) -> dict[str, Any]:
    try:
        value = json.loads(path.read_text(encoding="utf-8"))
    except (OSError, json.JSONDecodeError) as error:
        raise MatrixError(f"cannot read {path}: {error}") from error
    if not isinstance(value, dict):
        raise MatrixError(f"{path} must contain a JSON object")
    return value


def _positive_number(value: Any, label: str) -> float:
    if not isinstance(value, (int, float)) or isinstance(value, bool) or value <= 0:
        raise MatrixError(f"{label} must be a positive number")
    return float(value)


def _positive_int(value: Any, label: str) -> int:
    if not isinstance(value, int) or isinstance(value, bool) or value <= 0:
        raise MatrixError(f"{label} must be a positive integer")
    return value


def _ratios(row: dict[str, Any]) -> tuple[float, float]:
    baseline = row.get("baseline")
    after = row.get("after")
    if not isinstance(baseline, dict) or not isinstance(after, dict):
        raise MatrixError(f"{row.get('row_id')}: measured rows require baseline and after objects")
    before_p50 = _positive_number(baseline.get("p50_ns"), f"{row['row_id']}.baseline.p50_ns")
    before_p95 = _positive_number(baseline.get("p95_ns"), f"{row['row_id']}.baseline.p95_ns")
    after_p50 = _positive_number(after.get("p50_ns"), f"{row['row_id']}.after.p50_ns")
    after_p95 = _positive_number(after.get("p95_ns"), f"{row['row_id']}.after.p95_ns")
    return before_p50 / after_p50, before_p95 / after_p95


def _validate_comparability(row_id: str, row: dict[str, Any]) -> None:
    baseline = row["baseline"]
    after = row["after"]
    for field in MEASURED_FIELDS:
        row_value = row.get(field)
        left = baseline.get(field)
        right = after.get(field)
        if (
            not isinstance(left, str)
            or not left
            or left != right
            or left != row_value
        ):
            raise MatrixError(
                f"{row_id}: row/baseline/after {field} must match and be non-empty"
            )


def validate_matrix(root: Path, matrix: dict[str, Any]) -> dict[str, Any]:
    root = root.resolve()
    if matrix.get("schema_version") != 1:
        raise MatrixError("schema_version must be 1")
    if matrix.get("matrix_kind") != "ui_transition":
        raise MatrixError("matrix_kind must be ui_transition")

    policy = matrix.get("policy")
    if not isinstance(policy, dict):
        raise MatrixError("policy must be an object")
    if policy.get("owned_gate_factor") != 100:
        raise MatrixError("owned_gate_factor must be 100")
    if policy.get("owned_samples_min", 0) < 30:
        raise MatrixError("owned_samples_min must be at least 30")
    if policy.get("owned_warmup_min", 0) < 5:
        raise MatrixError("owned_warmup_min must be at least 5")
    if policy.get("mixed_metrics_cannot_satisfy_owned_gate") is not True:
        raise MatrixError("mixed metrics must be excluded from the owned gate")

    catalog = _load(root / CATALOG_PATH)
    catalog_hash = hashlib.sha256((root / CATALOG_PATH).read_bytes()).hexdigest()
    if matrix.get("catalog_snapshot_sha256") != catalog_hash:
        raise MatrixError("catalog_snapshot_sha256 does not match capabilities/catalog.v1.json")

    capability_ids = {
        item.get("id") for item in catalog.get("capabilities", []) if isinstance(item, dict)
    }
    fixtures = matrix.get("fixtures")
    environments = matrix.get("environment_profiles")
    rows = matrix.get("rows")
    if not isinstance(fixtures, dict) or not fixtures:
        raise MatrixError("fixtures must be a non-empty object")
    for fixture_id, fixture in fixtures.items():
        if not isinstance(fixture, dict):
            raise MatrixError(f"fixture {fixture_id!r} must be an object")
        digest = fixture.get("fixture_sha256")
        if not isinstance(digest, str) or len(digest) != 64:
            raise MatrixError(f"fixture {fixture_id!r} requires a 64-character fixture_sha256")
        int(digest, 16)
    if not isinstance(environments, dict) or not environments:
        raise MatrixError("environment_profiles must be a non-empty object")
    for environment_id, environment in environments.items():
        if not isinstance(environment, dict) or not environment.get("platform"):
            raise MatrixError(f"environment {environment_id!r} requires a platform")
    if not isinstance(rows, list):
        raise MatrixError("rows must be a list")

    seen: set[str] = set()
    counts = {
        "narrow_path_achieved": 0,
        "missed": 0,
        "not_measured": 0,
        "diagnostic_only": 0,
    }
    for row in rows:
        if not isinstance(row, dict):
            raise MatrixError("every row must be an object")
        row_id = row.get("row_id")
        if not isinstance(row_id, str) or not row_id:
            raise MatrixError("every row requires a non-empty row_id")
        if row_id in seen:
            raise MatrixError(f"duplicate row_id: {row_id}")
        seen.add(row_id)

        capabilities = row.get("related_capability_ids")
        if not isinstance(capabilities, list) or not capabilities:
            raise MatrixError(f"{row_id}: related_capability_ids must be a non-empty list")
        unknown_capabilities = set(capabilities) - capability_ids
        if unknown_capabilities:
            raise MatrixError(f"{row_id}: unknown capabilities {sorted(unknown_capabilities)}")

        fixture_id = row.get("fixture_id")
        environment_id = row.get("environment_id")
        if fixture_id not in fixtures:
            raise MatrixError(f"{row_id}: unknown fixture_id {fixture_id!r}")
        if environment_id not in environments:
            raise MatrixError(f"{row_id}: unknown environment_id {environment_id!r}")

        ownership = row.get("ownership")
        classification = row.get("classification")
        if ownership not in OWNERSHIPS:
            raise MatrixError(f"{row_id}: invalid ownership {ownership!r}")
        if classification not in CLASSIFICATIONS:
            raise MatrixError(f"{row_id}: invalid classification {classification!r}")
        counts[classification] += 1

        evidence = row.get("evidence")
        if not isinstance(evidence, list) or not evidence:
            raise MatrixError(f"{row_id}: evidence must list at least one repository path")
        for raw_path in evidence:
            if not isinstance(raw_path, str) or not raw_path:
                raise MatrixError(f"{row_id}: evidence paths must be non-empty strings")
            if not (root / raw_path).is_file():
                raise MatrixError(f"{row_id}: missing evidence file {raw_path}")

        if classification == "diagnostic_only":
            if row.get("gate_metric"):
                raise MatrixError(f"{row_id}: diagnostic rows cannot be gate metrics")
            if row.get("baseline") is not None or row.get("after") is not None:
                raise MatrixError(f"{row_id}: diagnostic-only rows must not be compared to the owned gate")
            continue

        if classification == "not_measured":
            if row.get("baseline") is not None or row.get("after") is not None:
                raise MatrixError(f"{row_id}: not_measured rows cannot include comparable measurements")
            continue

        _validate_comparability(row_id, row)
        if row.get("correctness_passed") is not True:
            raise MatrixError(f"{row_id}: correctness_passed must be true for measured rows")
        p50_ratio, p95_ratio = _ratios(row)
        recorded = row.get("speedup")
        if not isinstance(recorded, dict):
            raise MatrixError(f"{row_id}: speedup object is required")
        for key, actual in (("p50", p50_ratio), ("p95", p95_ratio)):
            reported = _positive_number(recorded.get(key), f"{row_id}.speedup.{key}")
            if not math.isclose(reported, actual, rel_tol=0.01, abs_tol=0.01):
                raise MatrixError(f"{row_id}: speedup.{key} does not match raw measurements")

        if classification == "narrow_path_achieved":
            if ownership != "kshift_owned" or row.get("gate_metric") is not True:
                raise MatrixError(f"{row_id}: only Kshift-owned gate metrics may claim 100x")
            _positive_int(row.get("warmup_samples"), f"{row_id}.warmup_samples")
            _positive_int(row.get("samples"), f"{row_id}.samples")
            if row["warmup_samples"] < policy["owned_warmup_min"]:
                raise MatrixError(f"{row_id}: insufficient warmups")
            if row["samples"] < policy["owned_samples_min"]:
                raise MatrixError(f"{row_id}: insufficient samples")
            if p50_ratio < 100 or p95_ratio < 100:
                raise MatrixError(f"{row_id}: narrow_path_achieved requires p50 and p95 >= 100x")
            if row.get("cache_state") != "warm":
                raise MatrixError(f"{row_id}: 100x transition rows must state cache_state=warm")
            counters = row.get("cache_build_counters")
            if not isinstance(counters, dict) or not counters:
                raise MatrixError(f"{row_id}: 100x transition rows require cache build counters")
        elif classification == "missed" and p50_ratio >= 100 and p95_ratio >= 100:
            raise MatrixError(f"{row_id}: a >=100x row must be classified narrow_path_achieved")

    missing = sorted(REQUIRED_ROWS - seen)
    if missing:
        raise MatrixError(f"matrix is missing required rows: {missing}")
    unknown = sorted(seen - REQUIRED_ROWS)
    if unknown:
        raise MatrixError(f"matrix has unregistered rows: {unknown}")

    return {
        "checked": True,
        "catalog_sha256": catalog_hash,
        "requirements_count": len(REQUIRED_ROWS),
        "row_count": len(rows),
        "counts": counts,
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--matrix", type=Path, default=DEFAULT_MATRIX)
    parser.add_argument("--root", type=Path, default=ROOT)
    args = parser.parse_args()
    try:
        payload = validate_matrix(args.root, _load(args.root / args.matrix))
    except MatrixError as error:
        print(f"navigation transition matrix check failed: {error}")
        return 1
    print(json.dumps(payload, ensure_ascii=False, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
