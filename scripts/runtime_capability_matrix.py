#!/usr/bin/env python3
"""Generate the complete runtime capability performance matrix.

Catalog coverage is generated automatically. A capability only receives a
performance classification from a comparable before/after measurement; narrow
adapter, cache, SQL-slice and statement-count evidence is retained separately
and cannot be promoted to catalog capability-level 100x.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import re
from collections import Counter
from pathlib import Path
from typing import Any

ROOT = Path(__file__).resolve().parent.parent
CATALOG_PATH = Path("capabilities/catalog.v1.json")
PROTO_ROOT = Path("proto")
OVERRIDES_PATH = Path("docs/evidence/runtime-performance/overrides.v1.json")
BASELINE_PATH = Path("docs/evidence/runtime-performance/baseline-2026-12-13.json")
OUTPUT_DIR = Path("docs/evidence/runtime-performance")
EXPECTED_COUNT = 69
SCHEMA_VERSION = 2
RUNTIME_INDEX_CAPABILITY = "task.search"
RUNTIME_INDEX_EVIDENCE_PREFIX = "docs/evidence/runtime-performance/issue-393-runtime-index/"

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
CLASSIFICATIONS = (
    "capability_achieved",
    "narrow_path_achieved",
    "missed",
    "not_measured",
)
SCOPE_CLASSES = ("catalog_capability", "narrow_path")
COMPARABILITY_FIELDS = (
    "fixture_id",
    "environment_id",
    "concurrency",
    "samples",
    "warmup_samples",
    "metric",
)


def _load(path: Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise ValueError(f"{path} must contain a JSON object")
    return value


def _owners(
    capability_id: str,
    active_surfaces: list[str],
    override: dict[str, Any],
) -> tuple[int, list[int]]:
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


def _default_workload(capability: dict[str, Any]) -> dict[str, Any]:
    effect = capability.get("effect")
    if capability["id"] == "event.watch":
        operation = (
            "Publish N ordered changes and measure delivery latency from source "
            "revision to observed revision."
        )
    elif effect == "write":
        operation = (
            "Run one deterministic typed command on a warmed fixture; measure "
            "end-to-end command round-trip and verify the resulting revision/evidence."
        )
    elif effect == "read":
        operation = (
            "Run the capability repeatedly against a fixed warm snapshot and measure "
            "end-to-end response time."
        )
    else:
        operation = (
            "Measure the capability at its narrowest stable local boundary using a "
            "deterministic fixture."
        )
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


def _require_positive_int(value: Any, label: str) -> int:
    if not isinstance(value, int) or isinstance(value, bool) or value <= 0:
        raise ValueError(f"{label} must be a positive integer")
    return value


def _require_positive_number(value: Any, label: str) -> float:
    if not isinstance(value, (int, float)) or isinstance(value, bool) or value <= 0:
        raise ValueError(f"{label} must be a positive number")
    return float(value)


def _validate_measurement(
    capability_id: str,
    measurement: dict[str, Any],
    targets: dict[str, Any],
) -> dict[str, Any]:
    if not isinstance(measurement, dict):
        raise ValueError(f"{capability_id}: every measurement must be an object")
    measurement_id = measurement.get("id")
    if not isinstance(measurement_id, str) or not measurement_id:
        raise ValueError(f"{capability_id}: measurement id must be a non-empty string")
    label = f"{capability_id}/{measurement_id}"
    scope_class = measurement.get("scope_class")
    if scope_class not in SCOPE_CLASSES:
        raise ValueError(f"{label}: invalid scope_class {scope_class!r}")
    if not isinstance(measurement.get("scope"), str) or not measurement["scope"]:
        raise ValueError(f"{label}: scope must be a non-empty string")
    if not isinstance(measurement.get("operation"), str) or not measurement["operation"]:
        raise ValueError(f"{label}: operation must be a non-empty string")
    if measurement.get("correctness_passed") is not True:
        raise ValueError(f"{label}: correctness must pass")

    baseline = measurement.get("baseline")
    after = measurement.get("after")
    if not isinstance(baseline, dict) or not isinstance(after, dict):
        raise ValueError(f"{label}: baseline and after must be objects")
    for field in COMPARABILITY_FIELDS:
        if field not in baseline or field not in after:
            raise ValueError(f"{label}: baseline/after must both include {field}")
        if baseline[field] != after[field]:
            raise ValueError(f"{label}: baseline/after {field} differ")
    samples = _require_positive_int(baseline["samples"], f"{label}: samples")
    warmup_samples = _require_positive_int(
        baseline["warmup_samples"], f"{label}: warmup_samples"
    )
    baseline_p50 = _require_positive_number(baseline.get("p50_ns"), f"{label}: baseline p50_ns")
    baseline_p95 = _require_positive_number(baseline.get("p95_ns"), f"{label}: baseline p95_ns")
    after_p50 = _require_positive_number(after.get("p50_ns"), f"{label}: after p50_ns")
    after_p95 = _require_positive_number(after.get("p95_ns"), f"{label}: after p95_ns")
    evidence = measurement.get("evidence")
    if not isinstance(evidence, list) or not evidence or not all(
        isinstance(path, str) and path for path in evidence
    ):
        raise ValueError(f"{label}: evidence must be a non-empty string array")
    if any(path.startswith(RUNTIME_INDEX_EVIDENCE_PREFIX) for path in evidence):
        if capability_id != RUNTIME_INDEX_CAPABILITY:
            raise ValueError(
                f"{label}: RuntimeIndex evidence belongs to {RUNTIME_INDEX_CAPABILITY}, "
                "not snapshot transport"
            )

    p50_speedup = baseline_p50 / after_p50
    p95_speedup = baseline_p95 / after_p95
    gate_eligible = (
        samples >= int(targets["default_samples"])
        and warmup_samples >= int(targets["warmup_samples"])
        and measurement["correctness_passed"] is True
    )
    result = dict(measurement)
    result["p50_speedup"] = round(p50_speedup, 6)
    result["p95_speedup"] = round(p95_speedup, 6)
    result["gate_eligible"] = gate_eligible
    return result


def _validate_classification(
    capability_id: str,
    classification: str,
    measurements: list[dict[str, Any]],
    factor: int,
) -> None:
    if classification not in CLASSIFICATIONS:
        raise ValueError(f"{capability_id}: invalid classification {classification!r}")
    if classification == "not_measured":
        if measurements:
            raise ValueError(f"{capability_id}: not_measured cannot have before/after measurements")
        return
    if classification == "missed":
        if not measurements:
            raise ValueError(f"{capability_id}: missed requires a before/after measurement")
        return

    if not measurements:
        raise ValueError(f"{capability_id}: {classification} requires measurements")
    qualifying = [
        measurement
        for measurement in measurements
        if measurement["gate_eligible"]
        and measurement["p50_speedup"] >= factor
        and measurement["p95_speedup"] >= factor
    ]
    if classification == "capability_achieved":
        if any(measurement["scope_class"] != "catalog_capability" for measurement in measurements):
            raise ValueError(
                f"{capability_id}: capability_achieved requires only catalog_capability measurements; "
                "narrow-path results cannot be promoted"
            )
        if len(qualifying) != len(measurements):
            raise ValueError(
                f"{capability_id}: capability_achieved requires every measurement at >= {factor}x"
            )
        return

    if classification == "narrow_path_achieved":
        if any(measurement["scope_class"] == "catalog_capability" for measurement in measurements):
            raise ValueError(
                f"{capability_id}: narrow_path_achieved cannot coexist with catalog_capability measurements"
            )
        if not qualifying:
            raise ValueError(
                f"{capability_id}: narrow_path_achieved requires a gate-eligible narrow result at >= {factor}x"
            )


def _baseline_observations(
    baseline_payload: dict[str, Any],
    capability_ids: set[str],
) -> dict[str, list[dict[str, Any]]]:
    workloads = baseline_payload.get("workloads")
    if not isinstance(workloads, list):
        raise ValueError("benchmark baseline workloads must be a list")
    observations: dict[str, list[dict[str, Any]]] = {capability_id: [] for capability_id in capability_ids}
    for row in workloads:
        capability_id = row.get("capability_id")
        if capability_id not in capability_ids:
            raise ValueError(f"baseline workload references unknown capability {capability_id!r}")
        observations[capability_id].append(
            {
                "workload_id": row["workload_id"],
                "surface": row["surface"],
                "metric": row["metric"],
                "samples": row["samples"],
                "p50_ns": row["p50_ns"],
                "p95_ns": row["p95_ns"],
                "throughput_per_second": row["throughput_per_second"],
                "correctness_passed": row["correctness_passed"],
                "reason": "baseline only; no comparable optimized after result exists",
                "evidence": [str(BASELINE_PATH)],
            }
        )
    return observations


def _proto_rpc_count(proto_root: Path = PROTO_ROOT) -> int:
    names: set[str] = set()
    for path in proto_root.rglob("*.proto"):
        names.update(re.findall(r"\brpc\s+([A-Za-z_][A-Za-z0-9_]*)\s*\(", path.read_text()))
    if not names:
        raise ValueError("no gRPC RPCs found in proto sources")
    return len(names)


def build_matrix(catalog_path: Path, overrides_path: Path) -> dict[str, Any]:
    catalog = _load(catalog_path)
    overrides = _load(overrides_path)
    baseline_payload = _load(BASELINE_PATH)
    capabilities = catalog.get("capabilities")
    if not isinstance(capabilities, list):
        raise ValueError("catalog.capabilities must be a list")
    if len(capabilities) != EXPECTED_COUNT:
        raise ValueError(f"expected {EXPECTED_COUNT} capabilities, found {len(capabilities)}")

    targets = overrides.get("targets")
    if not isinstance(targets, dict):
        raise ValueError("targets must be an object")
    factor = int(targets.get("default_factor", 0))
    if factor != 100:
        raise ValueError("the runtime performance target factor must be 100")

    capability_id_list = [capability.get("id") for capability in capabilities]
    if any(not isinstance(value, str) or not value for value in capability_id_list):
        raise ValueError("every capability must have a non-empty id")
    if len(capability_id_list) != len(set(capability_id_list)):
        raise ValueError("catalog contains duplicate capability ids")
    capability_ids = set(capability_id_list)
    external = set(overrides.get("external_bound_ids", []))
    unknown_external = external - capability_ids
    if unknown_external:
        raise ValueError(f"external_bound_ids contains unknown capabilities: {sorted(unknown_external)}")

    classifications = overrides.get("classifications", {})
    if not isinstance(classifications, dict):
        raise ValueError("classifications must be an object")
    unknown_classifications = set(classifications) - capability_ids
    if unknown_classifications:
        raise ValueError(
            f"classifications contains unknown capabilities: {sorted(unknown_classifications)}"
        )

    measurements_by_capability = overrides.get("measurements", {})
    if not isinstance(measurements_by_capability, dict):
        raise ValueError("measurements must be an object")
    unknown_measurements = set(measurements_by_capability) - capability_ids
    if unknown_measurements:
        raise ValueError(f"measurements contains unknown capabilities: {sorted(unknown_measurements)}")

    baseline_by_capability = _baseline_observations(baseline_payload, capability_ids)
    rows = []
    classification_counts: Counter[str] = Counter({name: 0 for name in CLASSIFICATIONS})
    measurement_state_counts: Counter[str] = Counter(
        {"before_after_measured": 0, "baseline_only": 0, "unmeasured": 0}
    )
    raw_measurement_count = 0

    for capability in capabilities:
        capability_id = capability["id"]
        exposure = capability.get("exposure", {})
        active_surfaces = _active_surfaces(capability)
        primary_owner, owners = _owners(capability_id, active_surfaces, overrides)
        raw_measurements = measurements_by_capability.get(capability_id, [])
        if not isinstance(raw_measurements, list):
            raise ValueError(f"{capability_id}: measurements must be a list")
        measurements = [
            _validate_measurement(capability_id, measurement, targets)
            for measurement in raw_measurements
        ]
        classification = classifications.get(capability_id, "not_measured")
        _validate_classification(capability_id, classification, measurements, factor)
        baseline_observations = baseline_by_capability[capability_id]
        if measurements:
            state = "before_after_measured"
        elif baseline_observations:
            state = "baseline_only"
        else:
            state = "unmeasured"
        classification_counts[classification] += 1
        measurement_state_counts[state] += 1
        raw_measurement_count += len(measurements)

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
                    "factor": factor,
                    "metric": targets["default_metric"],
                    "scope": "kshift_self_owned_overhead",
                    "external_bound": capability_id in external,
                },
                "classification": classification,
                "measurement_state": state,
                "measurements": measurements,
                "baseline_observations": baseline_observations,
                "narrow_observations": [
                    observation
                    for observation in overrides.get("narrow_observations", [])
                    if observation.get("catalog_capability_id") == capability_id
                ],
                "workload": _default_workload(capability),
            }
        )

    catalog_digest = hashlib.sha256(catalog_path.read_bytes()).hexdigest()
    catalog_rpc_count = _proto_rpc_count()
    return {
        "schema_version": SCHEMA_VERSION,
        "catalog_path": str(catalog_path),
        "catalog_sha256": catalog_digest,
        "catalog_rpc_count": catalog_rpc_count,
        "capability_count": len(rows),
        "external_bound_count": len(external),
        "classification_counts": dict(sorted(classification_counts.items())),
        "measurement_state_counts": dict(sorted(measurement_state_counts.items())),
        "raw_measurement_count": raw_measurement_count,
        "baseline_observation_count": sum(len(value) for value in baseline_by_capability.values()),
        "narrow_observation_count": len(overrides.get("narrow_observations", [])),
        "owner_counts": {
            str(key): value
            for key, value in sorted(
                Counter(owner for row in rows for owner in row["performance_owner_issues"]).items()
            )
        },
        "measurement_policy": {
            "default_factor": factor,
            "default_metric": targets["default_metric"],
            "minimum_samples": targets["default_samples"],
            "minimum_warmup_samples": targets["warmup_samples"],
            "baseline_after_comparability_required": True,
            "correctness_required": True,
            "external_network_excluded_from_self_overhead": True,
            "narrow_paths_cannot_satisfy_capability_achieved": True,
        },
        "evidence_inputs": overrides.get("evidence_inputs", []),
        "narrow_observations": overrides.get("narrow_observations", []),
        "pending_inputs": overrides.get("pending_inputs", []),
        "capabilities": rows,
    }


def _format_latency(value: float) -> str:
    if value >= 1_000_000:
        return f"{value / 1_000_000:.6f} ms"
    if value >= 1_000:
        return f"{value / 1_000:.3f} µs"
    return f"{value} ns"


def _format_measurement_latencies(measurement: dict[str, Any]) -> str:
    baseline = measurement["baseline"]
    after = measurement["after"]
    return (
        f"{_format_latency(baseline['p50_ns'])} / {_format_latency(baseline['p95_ns'])}"
        f" → {_format_latency(after['p50_ns'])} / {_format_latency(after['p95_ns'])}"
    )


def render_markdown(matrix: dict[str, Any]) -> str:
    lines = [
        "---",
        "slug: /evidence/runtime-performance/capability-matrix",
        "title: Kshift Runtime Capability Performance Matrix",
        "type: report",
        "status: in_progress",
        'updated: "2026-12-14"',
        "keywords:",
        "  - performance",
        "  - capability matrix",
        "  - benchmark",
        "  - 100x",
        "description: Generated matrix for all runtime capabilities, comparable before/after measurements, narrow-path evidence and 100x classification.",
        "---",
        "",
        "# Kshift Runtime Capability Performance Matrix",
        "",
        "> Generated from `capabilities/catalog.v1.json` and reviewed evidence. `not_measured` means no comparable before/after p50/p95 exists; it is not zero.",
        "",
        "## Summary",
        "",
        f"- Catalog SHA-256: `{matrix['catalog_sha256']}`",
        f"- Catalog RPCs: **{matrix['catalog_rpc_count']}**",
        f"- Capabilities: **{matrix['capability_count']}**",
        f"- External-bound capabilities: **{matrix['external_bound_count']}**",
        f"- Classification: `{json.dumps(matrix['classification_counts'], sort_keys=True)}`",
        f"- Measurement state: `{json.dumps(matrix['measurement_state_counts'], sort_keys=True)}`",
        f"- Comparable measurements: **{matrix['raw_measurement_count']}**",
        f"- Baseline observations: **{matrix['baseline_observation_count']}**",
        f"- Narrow/non-capability observations: **{matrix['narrow_observation_count']}**",
        f"- Owner participation: `{json.dumps(matrix['owner_counts'], sort_keys=True)}`",
        "",
        "## Classification policy",
        "",
        "- `capability_achieved`: a gate-eligible, comparable `catalog_capability` workload has both p50 and p95 at least 100× faster.",
        "- `narrow_path_achieved`: a gate-eligible narrow path reaches 100×, but the capability-level boundary remains unmeasured.",
        "- `missed`: a comparable before/after measurement exists and does not meet the capability-level gate.",
        "- `not_measured`: no comparable before/after p50/p95 exists. Baseline-only data remains visible below.",
        "- Adapter, cache-counter, warm UI, SQL-slice and statement-count evidence is never promoted to capability-level 100×.",
        "",
        "## Comparable before/after measurements",
        "",
        "| Capability | Measurement | Scope class | Before p50 / p95 | After p50 / p95 | Speedup p50 / p95 | Gate eligible | Correctness | Caveat |",
        "| --- | --- | --- | ---: | ---: | ---: | --- | --- | --- |",
    ]
    for row in matrix["capabilities"]:
        for measurement in row["measurements"]:
            lines.append(
                "| `{cap}` | `{mid}` | {scope_class} | {latencies} | {p50}× / {p95}× | {gate} | PASS | {note} |".format(
                    cap=row["capability_id"],
                    mid=measurement["id"],
                    scope_class=measurement["scope_class"],
                    latencies=_format_measurement_latencies(measurement),
                    p50=measurement["p50_speedup"],
                    p95=measurement["p95_speedup"],
                    gate="yes" if measurement["gate_eligible"] else "no",
                    note=measurement.get("note", "—"),
                )
            )
    if matrix["raw_measurement_count"] == 0:
        lines.append("| — | — | — | — | — | — | — | — | — |")

    lines.extend(
        [
            "",
            "## Capability matrix",
            "",
            "| Capability | Effect | Surfaces | Primary owner | All owners | External-bound | Classification | Measurement scope | Evidence |",
            "| --- | --- | --- | ---: | --- | --- | --- | --- | --- |",
        ]
    )
    for row in matrix["capabilities"]:
        surfaces = ", ".join(row["active_surfaces"]) or "—"
        scopes = ", ".join(
            sorted({measurement["scope"] for measurement in row["measurements"]})
        ) or (
            ", ".join(
                sorted({observation["scope"] for observation in row["narrow_observations"]})
            )
            or "—"
        )
        evidence: list[str] = []
        for measurement in row["measurements"]:
            evidence.extend(measurement["evidence"])
        for observation in row["narrow_observations"]:
            evidence.extend(observation.get("evidence", []))
        for observation in row["baseline_observations"]:
            evidence.extend(observation.get("evidence", []))
        evidence_text = ", ".join(dict.fromkeys(evidence)) or "—"
        lines.append(
            "| `{cap}` | {effect} | {surfaces} | #{owner} | {owners} | {external} | **{classification}** | {scope} | {evidence} |".format(
                cap=row["capability_id"],
                effect=row["effect"] or "—",
                surfaces=surfaces,
                owner=row["measurement_owner_issue"],
                owners=", ".join(f"#{owner}" for owner in row["performance_owner_issues"]),
                external="yes" if row["target"]["external_bound"] else "no",
                classification=row["classification"],
                scope=scopes,
                evidence=evidence_text,
            )
        )

    lines.extend(
        [
            "",
            "## Narrow and non-capability observations",
            "",
            "| Observation | Related capability | Result | Metric | Before → after | Correctness | Gate limit | Evidence |",
            "| --- | --- | --- | --- | ---: | --- | --- | --- |",
        ]
    )
    for observation in matrix["narrow_observations"]:
        before = observation.get("before", "—")
        after = observation.get("after", "—")
        speedup = observation.get("speedup")
        change = f"{before} → {after}"
        if speedup is not None:
            change += f" ({speedup}×)"
        lines.append(
            "| `{id}` | {cap} | **{status}** | {metric} | {change} | {correctness} | {limit} | {evidence} |".format(
                id=observation["id"],
                cap=(
                    f"`{observation['catalog_capability_id']}`"
                    if observation.get("catalog_capability_id")
                    else "not a catalog capability"
                ),
                status=observation["status"],
                metric=observation["metric"],
                change=change,
                correctness="PASS" if observation.get("correctness_passed") else "—",
                limit=observation.get("gate_limit", "—"),
                evidence=", ".join(observation.get("evidence", [])) or "—",
            )
        )
    if not matrix["narrow_observations"]:
        lines.append("| — | — | — | — | — | — | — | — | — |")

    lines.extend(
        [
            "",
            "## Baseline-only observations",
            "",
            "| Capability | Workload | Surface | p50 / p95 | Samples | Reason | Evidence |",
            "| --- | --- | --- | ---: | ---: | --- | --- |",
        ]
    )
    baseline_count = 0
    for row in matrix["capabilities"]:
        for observation in row["baseline_observations"]:
            baseline_count += 1
            lines.append(
                "| `{cap}` | `{workload}` | {surface} | {p50} / {p95} | {samples} | {reason} | {evidence} |".format(
                    cap=row["capability_id"],
                    workload=observation["workload_id"],
                    surface=observation["surface"],
                    p50=_format_latency(observation["p50_ns"]),
                    p95=_format_latency(observation["p95_ns"]),
                    samples=observation["samples"],
                    reason=observation["reason"],
                    evidence=", ".join(observation["evidence"]),
                )
            )
    if baseline_count == 0:
        lines.append("| — | — | — | — | — | — | — |")

    lines.extend(["", "## Pending inputs", ""])
    if matrix["pending_inputs"]:
        for pending in matrix["pending_inputs"]:
            lines.append(
                f"- {pending.get('label', pending.get('id', 'pending'))}: {pending.get('reason', '')}"
            )
    else:
        lines.append("- None.")

    lines.extend(
        [
            "",
            "## Evidence inputs",
            "",
        ]
    )
    for source in matrix["evidence_inputs"]:
        lines.append(
            "- #{pr} `{commit}`: {title}".format(
                pr=source.get("pr", "—"),
                commit=source.get("commit", "—"),
                title=source.get("title", source.get("id", "")),
            )
        )
    lines.append("")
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
