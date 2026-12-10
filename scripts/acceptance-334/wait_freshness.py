#!/usr/bin/env python3
"""Wait for the fixture's expected GitHub objects to become genuinely fresh."""

from __future__ import annotations

import argparse
import json
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path
from typing import Any


def evaluate(
    rows: list[dict[str, Any]],
    expected_ids: list[str],
    bindings: list[dict[str, Any]],
) -> dict[str, Any]:
    by_id = {str(row.get("object_id")): row for row in rows}
    objects: dict[str, Any] = {}
    for object_id in expected_ids:
        row = by_id.get(object_id)
        objects[object_id] = bool(
            row
            and row.get("freshness") == "fresh"
            and row.get("tombstoned_at") is None
            and row.get("is_truncated") is False
        )
    binding_checks = {
        str(row.get("binding_id")): bool(
            row.get("binding_id")
            and row.get("backfill_complete") is True
            and row.get("reconcile_requested") is False
            and row.get("freshness") == "fresh"
        )
        for row in bindings
    }
    return {
        "objects": objects,
        "bindings": binding_checks,
        "passed": bool(expected_ids)
        and bool(binding_checks)
        and all(objects.values())
        and all(binding_checks.values()),
    }


def selftest() -> int:
    ids = ["a", "b"]
    fresh = [
        {"object_id": "a", "freshness": "fresh", "tombstoned_at": None, "is_truncated": False},
        {"object_id": "b", "freshness": "fresh", "tombstoned_at": None, "is_truncated": False},
    ]
    bindings = [{
        "binding_id": "binding",
        "backfill_complete": True,
        "reconcile_requested": False,
        "freshness": "fresh",
    }]
    assert evaluate(fresh, ids, bindings)["passed"] is True
    assert evaluate([fresh[0], {**fresh[1], "freshness": "backfilling"}], ids, bindings)["passed"] is False
    assert evaluate([fresh[0], {**fresh[1], "is_truncated": True}], ids, bindings)["passed"] is False
    assert evaluate([fresh[0], {**fresh[1], "tombstoned_at": "2026-12-09T00:00:00Z"}], ids, bindings)["passed"] is False
    assert evaluate(fresh[:1], ids, bindings)["passed"] is False
    assert evaluate(fresh, ids, [])["passed"] is False
    assert evaluate(fresh, ids, [{**bindings[0], "backfill_complete": False}])["passed"] is False
    assert evaluate(fresh, ids, [{**bindings[0], "reconcile_requested": True}])["passed"] is False
    assert evaluate(fresh, ids, [{**bindings[0], "freshness": "backfilling"}])["passed"] is False
    print("wait_freshness.py self-test: PASS")
    return 0


def main() -> int:
    if "--self-test" in sys.argv:
        return selftest()
    parser = argparse.ArgumentParser()
    parser.add_argument("--database-url", required=True)
    parser.add_argument("--object-id", action="append", required=True)
    parser.add_argument("--label", required=True)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--timeout-seconds", type=int, default=300)
    parser.add_argument("--interval-seconds", type=float, default=2.0)
    args = parser.parse_args()

    expected_ids = [str(value) for value in args.object_id]
    if len(expected_ids) != len(set(expected_ids)) or any(not value for value in expected_ids):
        raise SystemExit("expected object IDs must be non-empty and unique")
    query_ids = ",".join(f"'{value}'::uuid" for value in expected_ids)
    sql = (
        "SELECT json_build_object("
        "'objects',(SELECT COALESCE(json_agg(json_build_object("
        "'object_id',id::text,'freshness',freshness,'tombstoned_at',tombstoned_at,'is_truncated',is_truncated"
        ")), '[]'::json) FROM kshift.github_external_object "
        f"WHERE id IN ({query_ids})),"
        "'bindings',(SELECT COALESCE(json_agg(json_build_object("
        "'binding_id',b.id::text,'backfill_complete',COALESCE(s.backfill_complete,false),"
        "'reconcile_requested',COALESCE(s.reconcile_requested,false),"
        "'freshness',b.freshness)), '[]'::json) "
        "FROM kshift.github_project_binding b "
        "LEFT JOIN kshift.github_sync_state s ON s.binding_id=b.id "
        f"WHERE b.id IN (SELECT DISTINCT binding_id FROM kshift.github_external_object WHERE id IN ({query_ids})))"
        ")::text"
    )
    started = time.monotonic()
    deadline = started + max(0, args.timeout_seconds)
    attempts: list[dict[str, Any]] = []
    final = {
        "objects": {value: False for value in expected_ids},
        "bindings": {},
        "passed": False,
    }
    error = None
    while True:
        try:
            raw = subprocess.check_output(["psql", args.database_url, "-Atc", sql], text=True).strip()
            payload = json.loads(raw or "{}")
            final = evaluate(
                payload.get("objects") or [],
                expected_ids,
                payload.get("bindings") or [],
            )
        except Exception as exception:  # fail closed and preserve timeout/database evidence
            error = str(exception)
            final = {
                "objects": {value: False for value in expected_ids},
                "bindings": {},
                "passed": False,
            }
        elapsed = round(time.monotonic() - started, 3)
        attempts.append({
            "attempt": len(attempts) + 1,
            "at": datetime.now(timezone.utc).isoformat(),
            "elapsed_seconds": elapsed,
            **final,
        })
        if final["passed"] or time.monotonic() >= deadline:
            break
        time.sleep(max(0, args.interval_seconds))

    result = {
        "schema": "kshift.acceptance-334.freshness-wait.v1",
        "label": args.label,
        "timeout_seconds": args.timeout_seconds,
        "interval_seconds": args.interval_seconds,
        "attempts": attempts,
        "passed": final["passed"],
        "error": error,
    }
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(result, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    if not result["passed"]:
        print(f"freshness gate {args.label} failed after {len(attempts)} attempts", file=sys.stderr)
        return 1
    print(f"freshness gate {args.label}: PASS after {len(attempts)} attempt(s)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
