#!/usr/bin/env python3
"""Run and compare Kshift capability benchmarks with fail-closed evidence."""

from __future__ import annotations

import argparse
import hashlib
import json
import math
import os
import platform
import statistics
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path
from typing import Any


def load_json(path: Path) -> dict[str, Any]:
    value = json.loads(path.read_text(encoding="utf-8"))
    if not isinstance(value, dict):
        raise ValueError(f"{path} must contain a JSON object")
    return value


def percentile_ns(samples: list[int], percentile: float) -> int:
    if not samples:
        raise ValueError("cannot compute a percentile without samples")
    ordered = sorted(samples)
    index = max(0, min(len(ordered) - 1, math.ceil(percentile * len(ordered)) - 1))
    return ordered[index]


def invocation_digest(workload: dict[str, Any]) -> str:
    comparable = {
        "command": workload.get("command"),
        "cwd": workload.get("cwd", "."),
        "env_keys": sorted(workload.get("env", {}).keys()),
        "input_sha256": hashlib.sha256(str(workload.get("input", "")).encode()).hexdigest(),
    }
    return hashlib.sha256(
        json.dumps(comparable, sort_keys=True, separators=(",", ":")).encode()
    ).hexdigest()


def summarize(
    workload: dict[str, Any],
    samples: list[int],
    failures: list[dict[str, Any]],
) -> dict[str, Any]:
    if not samples:
        raise ValueError(f"workload {workload['id']} produced no successful samples")
    p50 = percentile_ns(samples, 0.50)
    p95 = percentile_ns(samples, 0.95)
    return {
        "workload_id": workload["id"],
        "capability_id": workload["capability_id"],
        "surface": workload["surface"],
        "metric": workload.get("metric", "self_owned_wall_clock"),
        "samples": len(samples),
        "failure_count": len(failures),
        "p50_ns": p50,
        "p95_ns": p95,
        "min_ns": min(samples),
        "max_ns": max(samples),
        "mean_ns": round(statistics.fmean(samples)),
        "throughput_per_second": round(1_000_000_000 / p50, 6),
        "correctness_passed": not failures,
        "invocation_digest": invocation_digest(workload),
        "failures": failures,
    }


def run_workload(workload: dict[str, Any], root: Path) -> dict[str, Any]:
    command = workload.get("command")
    if not isinstance(command, list) or not command or not all(isinstance(x, str) for x in command):
        raise ValueError(f"workload {workload.get('id')} command must be a non-empty string array")
    samples = int(workload.get("samples", 30))
    warmup = int(workload.get("warmup_samples", 5))
    if samples < 3 or warmup < 1:
        raise ValueError(f"workload {workload.get('id')} requires >=3 samples and >=1 warm-up")
    timeout = float(workload.get("timeout_seconds", 60))
    expected_codes = set(workload.get("expected_exit_codes", [0]))
    cwd = (root / str(workload.get("cwd", "."))).resolve()
    if not cwd.is_dir():
        raise ValueError(f"workload {workload['id']} cwd is not a directory: {cwd}")
    environment = os.environ.copy()
    for key, value in workload.get("env", {}).items():
        environment[str(key)] = str(value)
    input_text = workload.get("input")
    if input_text is not None and not isinstance(input_text, str):
        raise ValueError(f"workload {workload['id']} input must be a string or null")

    for _ in range(warmup):
        completed = subprocess.run(
            command,
            cwd=cwd,
            env=environment,
            input=input_text,
            text=True,
            capture_output=True,
            timeout=timeout,
            check=False,
        )
        if completed.returncode not in expected_codes:
            raise RuntimeError(
                f"workload {workload['id']} failed during warm-up with exit {completed.returncode}: "
                f"{completed.stderr[-1000:]}"
            )

    durations: list[int] = []
    failures: list[dict[str, Any]] = []
    for _ in range(samples):
        started = time.perf_counter_ns()
        completed = subprocess.run(
            command,
            cwd=cwd,
            env=environment,
            input=input_text,
            text=True,
            capture_output=True,
            timeout=timeout,
            check=False,
        )
        elapsed = time.perf_counter_ns() - started
        if completed.returncode in expected_codes:
            durations.append(elapsed)
        else:
            failures.append(
                {
                    "exit_code": completed.returncode,
                    "stderr_tail": completed.stderr[-1000:],
                    "stdout_tail": completed.stdout[-1000:],
                }
            )
    if not durations:
        raise RuntimeError(f"workload {workload['id']} had no successful samples")
    result = summarize(workload, durations, failures)
    result["successful_sample_count"] = len(durations)
    return result


def run_plan(plan_path: Path, output_path: Path, root: Path) -> None:
    plan = load_json(plan_path)
    workloads = plan.get("workloads")
    if not isinstance(workloads, list):
        raise ValueError("plan.workloads must be a list")
    ids = [workload.get("id") for workload in workloads]
    if len(ids) != len(set(ids)):
        raise ValueError("workload ids must be unique")
    catalog = load_json(root / "capabilities/catalog.v1.json")
    known_capabilities = {item["id"] for item in catalog["capabilities"]}
    unknown = sorted(
        {
            str(workload.get("capability_id"))
            for workload in workloads
            if workload.get("capability_id") not in known_capabilities
        }
    )
    if unknown:
        raise ValueError(f"unknown capability ids in benchmark plan: {unknown}")
    results = [run_workload(workload, root) for workload in workloads]
    payload = {
        "schema_version": 1,
        "suite_id": plan.get("suite_id"),
        "created_at": datetime.now(timezone.utc).isoformat(),
        "git_sha": subprocess.check_output(
            ["git", "rev-parse", "HEAD"], cwd=root, text=True
        ).strip(),
        "machine": {
            "system": platform.system(),
            "release": platform.release(),
            "machine": platform.machine(),
            "processor": platform.processor(),
            "python": platform.python_version(),
        },
        "plan_sha256": hashlib.sha256(plan_path.read_bytes()).hexdigest(),
        "workloads": results,
    }
    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_text(json.dumps(payload, ensure_ascii=False, indent=2, sort_keys=True) + "\n")
    print(f"wrote benchmark result: {output_path} ({len(results)} workloads)")


def index_results(path: Path) -> dict[str, dict[str, Any]]:
    payload = load_json(path)
    workloads = payload.get("workloads")
    if not isinstance(workloads, list):
        raise ValueError(f"{path}: workloads must be a list")
    return {row["workload_id"]: row for row in workloads}


def compare_results(baseline_path: Path, after_path: Path, output_path: Path) -> None:
    baseline_payload = load_json(baseline_path)
    after_payload = load_json(after_path)
    if baseline_payload.get("suite_id") != after_payload.get("suite_id"):
        raise ValueError("baseline and after suite_id differ")
    if baseline_payload.get("machine") != after_payload.get("machine"):
        raise ValueError("baseline and after machine identity differ")
    baseline = index_results(baseline_path)
    after = index_results(after_path)
    if set(baseline) != set(after):
        raise ValueError("baseline and after workloads differ")

    comparisons = []
    for workload_id in sorted(baseline):
        before = baseline[workload_id]
        later = after[workload_id]
        comparable = (
            before.get("invocation_digest") == later.get("invocation_digest")
            and before.get("samples") == later.get("samples")
            and before.get("correctness_passed") is True
            and later.get("correctness_passed") is True
        )
        if comparable:
            p50_speedup = before["p50_ns"] / later["p50_ns"]
            p95_speedup = before["p95_ns"] / later["p95_ns"]
            status = "achieved" if p50_speedup >= 100 and p95_speedup >= 100 else "missed"
        else:
            p50_speedup = None
            p95_speedup = None
            status = "incomparable"
        comparisons.append(
            {
                "workload_id": workload_id,
                "capability_id": later["capability_id"],
                "surface": later["surface"],
                "status": status,
                "p50_speedup": p50_speedup,
                "p95_speedup": p95_speedup,
                "baseline_p50_ns": before["p50_ns"],
                "after_p50_ns": later["p50_ns"],
                "baseline_p95_ns": before["p95_ns"],
                "after_p95_ns": later["p95_ns"],
            }
        )
    payload = {
        "schema_version": 1,
        "suite_id": after_payload.get("suite_id"),
        "baseline_path": str(baseline_path),
        "after_path": str(after_path),
        "comparisons": comparisons,
        "achieved_count": sum(row["status"] == "achieved" for row in comparisons),
        "missed_count": sum(row["status"] == "missed" for row in comparisons),
        "incomparable_count": sum(row["status"] == "incomparable" for row in comparisons),
    }
    output_path.parent.mkdir(parents=True, exist_ok=True)
    output_path.write_text(json.dumps(payload, ensure_ascii=False, indent=2, sort_keys=True) + "\n")
    print(f"wrote benchmark comparison: {output_path}")


def main(argv: list[str] | None = None) -> int:
    parser = argparse.ArgumentParser()
    subparsers = parser.add_subparsers(dest="command", required=True)
    run_parser = subparsers.add_parser("run")
    run_parser.add_argument("--plan", type=Path, required=True)
    run_parser.add_argument("--output", type=Path, required=True)
    run_parser.add_argument("--root", type=Path, default=Path.cwd())
    compare_parser = subparsers.add_parser("compare")
    compare_parser.add_argument("--baseline", type=Path, required=True)
    compare_parser.add_argument("--after", type=Path, required=True)
    compare_parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args(argv)
    try:
        if args.command == "run":
            run_plan(args.plan.resolve(), args.output.resolve(), args.root.resolve())
        else:
            compare_results(args.baseline.resolve(), args.after.resolve(), args.output.resolve())
    except (OSError, ValueError, RuntimeError, subprocess.TimeoutExpired) as error:
        print(f"runtime benchmark failed: {error}", file=sys.stderr)
        return 1
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
