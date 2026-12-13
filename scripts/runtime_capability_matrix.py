#!/usr/bin/env python3
"""Generate the complete runtime capability performance matrix.

The matrix is deliberately honest: catalog coverage is generated automatically,
while a capability remains `not_measured` until a workload has raw evidence.
"""

from __future__ import annotations

import argparse
import hashlib
import json
from collections import Counter
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parent.parent
CATALOG_PATH = Path("capabilities/catalog.v1.json")
OVERRIDES_PATH = Path("docs/evidence/runtime-performance/overrides.v1.json")
OUTPUT_DIR = Path("docs/evidence/runtime-performance")
EXPECTED_COUNT = 69

OWNER_RULES = (
    ("workflow.", 394),
    ("github.", 394),
    ("event.watch", 391),
    ("project.", 391),
    ("task.", 391),
    ("attachment.", 391),
    ("plan.", 391),
    ("mindmap.", 391),
)
SURFACES = ("grpc", "core", "client", "ffi", "cli", "mcp", "ui")


def _load(path: Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise ValueError(f"{path} must contain a JSON object")
    return value


def _owners(capability_id: str, active_surfaces: list[str], override: dict[str, Any]) -> tuple[int, list[int]]:
    explicit = override.get("owner_overrides", {}).get(capability_id)
    primary = 390
    if isinstance(explicit, int):
        primary = explicit
    else:
        for prefix, task in OWNER_RULES:
            if capability_id == prefix or capability_id.startswith(prefix):
                primary = task
                break
    owners = {primary}
    if set(active_surfaces).intersection({"client", "ffi", "cli", "mcp"}):
        owners.add(392)
    if "ui" in active_surfaces:
        owners.add(393)
    return primary, sorted(owners)


def _active_surfaces(capability: dict[str, Any]) -> list[str]:
    exposure = capability.get("exposure", {})
    return [
        surface
        for surface in SURFACES
        if exposure.get(surface) in {"active", "derived"}
    ]


def _workload(capability: dict[str, Any], override: dict[str, Any]) -> dict[str, Any]:
    explicit = override.get("workloads", {}).get(capability["id"])
    if isinstance(explicit, dict):
        return explicit
    effect = capability.get("effect")
    if capability["id"] == "event.watch":
        operation = "Publish N ordered changes and measure delivery latency from source revision to observed revision."
    elif effect == "write":
        operation = "Run one deterministic typed command on a warmed fixture; measure end-to-end command round-trip and verify the resulting revision/evidence."
    elif effect == "read":
        operation = "Run the capability repeatedly against a fixed warm snapshot and measure end-to-end response time."
    else:
        operation = "Measure the capability at its narrowest stable local boundary using a deterministic fixture."
    return {
        "id": f"default-{capability['id']}",
        "operation": operation,
        "fixture": "capability-specific deterministic fixture required",
        "concurrency": 1,
        "samples": 30,
        "warmup_samples": 5,
        "metric": "self_owned_p50_latency_ms",
        "status": "not_measured",
        "baseline": None,
        "after": None,
        "evidence": [],
    }


def build_matrix(catalog_path: Path, overrides_path: Path) -> dict[str, Any]:
    catalog = _load(catalog_path)
    overrides = _load(overrides_path)
    capabilities = catalog.get("capabilities")
    if not isinstance(capabilities, list):
        raise ValueError("catalog.capabilities must be a list")
    if len(capabilities) != EXPECTED_COUNT:
        raise ValueError(f"expected {EXPECTED_COUNT} capabilities, found {len(capabilities)}")

    external = set(overrides.get("external_bound_ids", []))
    rows = []
    for capability in capabilities:
        capability_id = capability.get("id")
        if not isinstance(capability_id, str) or not capability_id:
            raise ValueError("every capability must have a non-empty id")
        exposure = capability.get("exposure", {})
        active_surfaces = _active_surfaces(capability)
        primary_owner, owners = _owners(capability_id, active_surfaces, overrides)
        rows.append(
            {
                "capability_id": capability_id,
                "summary": capability.get("summary", ""),
                "effect": capability.get("effect"),
                "auth": capability.get("auth"),
                "status": capability.get("status"),
                "measurement_owner_issue": primary_owner,
                "performance_owner_issues": owners,
                "active_surfaces": active_surfaces,
                "exposure": {surface: exposure.get(surface) for surface in SURFACES},
                "target": {
                    "factor": overrides["targets"]["default_factor"],
                    "metric": overrides["targets"]["default_metric"],
                    "scope": "kshift_self_owned_overhead",
                    "external_bound": capability_id in external,
                    "target_p50_ns": None,
                    "target_p95_ns": None,
                },
                "workload": _workload(capability, overrides),
            }
        )

    ids = [row["capability_id"] for row in rows]
    if len(ids) != len(set(ids)):
        raise ValueError("duplicate capability ids found")

    catalog_digest = hashlib.sha256(catalog_path.read_bytes()).hexdigest()
    status_counts = Counter(row["workload"]["status"] for row in rows)
    owner_counts = Counter(
        owner
        for row in rows
        for owner in row["performance_owner_issues"]
    )
    external_count = sum(1 for row in rows if row["target"]["external_bound"])
    return {
        "schema_version": 1,
        "catalog_path": str(catalog_path),
        "catalog_sha256": catalog_digest,
        "capability_count": len(rows),
        "external_bound_count": external_count,
        "status_counts": dict(sorted(status_counts.items())),
        "owner_counts": {str(key): value for key, value in sorted(owner_counts.items())},
        "measurement_policy": {
            "default_factor": overrides["targets"]["default_factor"],
            "default_metric": overrides["targets"]["default_metric"],
            "baseline_required": True,
            "after_required": True,
            "correctness_required": True,
            "external_network_excluded_from_self_overhead": True,
        },
        "capabilities": rows,
    }


def render_markdown(matrix: dict[str, Any]) -> str:
    lines = [
        "---",
        "slug: /evidence/runtime-performance/capability-matrix",
        "title: Kshift Runtime Capability Performance Matrix",
        "type: report",
        "status: in_progress",
        'updated: "2026-12-13"',
        "keywords:",
        "  - performance",
        "  - capability matrix",
        "  - benchmark",
        "  - 100x",
        "description: Generated matrix for all runtime capabilities, baselines, owner tasks and 100x measurement state.",
        "---",
        "",
        "# Kshift Runtime Capability Performance Matrix",
        "",
        "> Generated from `capabilities/catalog.v1.json`. `not_measured` means no trustworthy capability-specific baseline exists yet; it is not zero.",
        "",
        "## Summary",
        "",
        f"- Catalog SHA-256: `{matrix['catalog_sha256']}`",
        f"- Capabilities: **{matrix['capability_count']}**",
        f"- External-bound capabilities: **{matrix['external_bound_count']}**",
        f"- Status: `{json.dumps(matrix['status_counts'], sort_keys=True)}`",
        f"- Owner participation: `{json.dumps(matrix['owner_counts'], sort_keys=True)}`",
        "",
        "## Measurement policy",
        "",
        "- Target is **100× Kshift self-owned overhead**, not external provider/network RTT.",
        "- A capability is `achieved` only when raw before/after evidence exists for the same fixture, environment, concurrency, warm-up and Git SHA.",
        "- Correctness, permission, freshness, idempotency and evidence semantics are mandatory guards.",
        "- Low-latency operations must be batch-amplified; a single timer sample cannot establish 100×.",
        "",
        "## Capability matrix",
        "",
        "| Capability | Effect | Surfaces | Primary owner | All owners | External-bound | Baseline | Target | Status / evidence |",
        "| --- | --- | --- | ---: | --- | --- | --- | --- | --- |",
    ]
    for row in matrix["capabilities"]:
        surfaces = ", ".join(row["active_surfaces"]) or "—"
        baseline = row["workload"].get("baseline")
        if isinstance(baseline, dict) and "p50_ns" in baseline and "p95_ns" in baseline:
            baseline_text = f"p50 {baseline['p50_ns'] / 1_000_000:.3f} ms / p95 {baseline['p95_ns'] / 1_000_000:.3f} ms"
        elif baseline is None:
            baseline_text = "not measured"
        else:
            baseline_text = str(baseline)
        target = row["target"]
        if isinstance(baseline, dict) and {"p50_ns", "p95_ns"}.issubset(baseline):
            target_p50 = round(baseline["p50_ns"] / target["factor"])
            target_p95 = round(baseline["p95_ns"] / target["factor"])
            target["target_p50_ns"] = target_p50
            target["target_p95_ns"] = target_p95
            target_text = f"{target['factor']}×: p50 {target_p50 / 1_000_000:.6f} ms / p95 {target_p95 / 1_000_000:.6f} ms"
        else:
            target_text = f"{target['factor']}× {target['metric']}"
        evidence = row["workload"].get("evidence", [])
        evidence_text = ", ".join(evidence) if evidence else "—"
        lines.append(
            "| `{id}` | {effect} | {surfaces} | #{owner} | {owners} | {external} | {baseline} | {target} | {status}; {evidence} |".format(
                id=row["capability_id"],
                effect=row["effect"] or "—",
                surfaces=surfaces,
                owner=row["measurement_owner_issue"],
                owners=", ".join(f"#{owner}" for owner in row["performance_owner_issues"]),
                external="yes" if target["external_bound"] else "no",
                baseline=baseline_text,
                target=target_text,
                status=row["workload"]["status"],
                evidence=evidence_text,
            )
        )
    lines.extend(
        [
            "",
            "## Initial conclusions",
            "",
            "- The catalog inventory is complete at 69/69.",
            "- No capability currently has a capability-specific 100× baseline in this matrix.",
            "- Existing global evidence remains useful but is not silently promoted to per-capability evidence:",
            "  - `docs/r4-r5/evidence/2026-11-16-network-capacity.md`",
            "  - `docs/evidence/performance.md`",
            "- Each owner task must replace `not_measured` with raw baseline and optimized evidence before an achievement claim can be made.",
            "",
        ]
    )
    return "\n".join(lines)


def write_outputs(matrix: dict[str, Any], output_dir: Path) -> None:
    output_dir.mkdir(parents=True, exist_ok=True)
    (output_dir / "capability-matrix.json").write_text(
        json.dumps(matrix, ensure_ascii=False, indent=2, sort_keys=True) + "\n",
        encoding="utf-8",
    )
    (output_dir / "capability-matrix.md").write_text(
        render_markdown(matrix),
        encoding="utf-8",
    )


def validate_existing(matrix: dict[str, Any], output_dir: Path) -> None:
    expected_json = json.dumps(matrix, ensure_ascii=False, indent=2, sort_keys=True) + "\n"
    expected_md = render_markdown(matrix)
    actual_json = (output_dir / "capability-matrix.json").read_text(encoding="utf-8")
    actual_md = (output_dir / "capability-matrix.md").read_text(encoding="utf-8")
    if actual_json != expected_json:
        raise ValueError("capability-matrix.json is stale; rerun without --check")
    if actual_md != expected_md:
        raise ValueError("capability-matrix.md is stale; rerun without --check")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--catalog", type=Path, default=CATALOG_PATH)
    parser.add_argument("--overrides", type=Path, default=OVERRIDES_PATH)
    parser.add_argument("--output-dir", type=Path, default=OUTPUT_DIR)
    parser.add_argument("--check", action="store_true")
    args = parser.parse_args(argv)
    matrix = build_matrix(args.catalog, args.overrides)
    if args.check:
        validate_existing(matrix, args.output_dir)
        print(f"runtime performance matrix is current: {matrix['capability_count']} capabilities")
    else:
        write_outputs(matrix, args.output_dir)
        print(f"wrote runtime performance matrix: {matrix['capability_count']} capabilities")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
