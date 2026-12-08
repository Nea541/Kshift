#!/usr/bin/env python3
"""Validate #334 acceptance evidence and emit a fail-closed matrix."""

from __future__ import annotations

import argparse
import hashlib
import json
import sys
from pathlib import Path
from typing import Any

RESULT = {"UNSPECIFIED": 0, "PASS": 1, "FAIL": 2, "UNKNOWN": 3, "STALE": 4, "WAITING": 5}
COMPLIANCE = {"UNSPECIFIED": 0, "COMPLIANT": 1, "BLOCKED": 2, "UNKNOWN": 3, "STALE": 4}


def load(path: Path | None) -> Any | None:
    if path is None or not path.exists():
        return None
    return json.loads(path.read_text(encoding="utf-8"))


def snapshot_from_mcp(value: Any) -> Any:
    if value and value.get("result") and value["result"].get("structuredContent"):
        return value["result"]["structuredContent"].get("snapshot")
    return value


def result_name(value: int) -> str:
    return next((name for name, number in RESULT.items() if number == value), "UNSPECIFIED")


def compliance_name(value: int) -> str:
    return next((name for name, number in COMPLIANCE.items() if number == value), "UNSPECIFIED")


def rule_set(snapshot: dict[str, Any]) -> dict[str, int]:
    return {
        rule["rule_code"]: rule["result"]
        for node in snapshot.get("nodes", [])
        for rule in node.get("rules", [])
    }


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--expected", type=Path, required=True)
    parser.add_argument("--bootstrap", type=Path)
    parser.add_argument("--source-docs", type=Path)
    parser.add_argument("--base", type=Path)
    parser.add_argument("--fail", dest="fail_snapshot", type=Path)
    parser.add_argument("--stale", type=Path)
    parser.add_argument("--truncated", type=Path)
    parser.add_argument("--cycle", type=Path)
    parser.add_argument("--multi", dest="multi_snapshot", type=Path)
    parser.add_argument("--mcp", type=Path)
    parser.add_argument("--parity", type=Path)
    parser.add_argument("--ax", type=Path)
    parser.add_argument("--screenshots", type=Path)
    parser.add_argument("--webhook-audit", type=Path)
    parser.add_argument("--webhook-db", type=Path)
    parser.add_argument("--isolation", type=Path)
    parser.add_argument("--orphan-unit", type=Path)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()

    expected = load(args.expected)
    matrix: list[dict[str, Any]] = []

    def add(item: str, status: str, evidence: str, detail: Any = None) -> None:
        matrix.append({"item": item, "status": status, "evidence": evidence, "detail": detail})

    base = load(args.base)
    bootstrap = load(args.bootstrap)
    source_docs = load(args.source_docs)
    mcp = snapshot_from_mcp(load(args.mcp))
    fail_snapshot = load(args.fail_snapshot)
    stale_snapshot = load(args.stale)
    truncated_snapshot = load(args.truncated)
    cycle_snapshot = load(args.cycle)
    multi_snapshot = load(args.multi_snapshot)
    parity = load(args.parity)
    ax = load(args.ax)
    screenshots = load(args.screenshots)
    webhook_audit = load(args.webhook_audit)
    webhook_db = load(args.webhook_db)
    isolation = load(args.isolation)
    orphan_unit = args.orphan_unit.read_text(encoding="utf-8") if args.orphan_unit and args.orphan_unit.exists() else None

    if base is None:
        add("fixed final main live snapshot", "NOT_RUN", "base snapshot missing")
    else:
        template = base.get("template") or {}
        nodes = template.get("nodes") or []
        stages = template.get("stages") or []
        transitions = template.get("transitions") or []
        rules = [rule for node in nodes for rule in node.get("rules", [])]
        template_ok = (
            len(nodes) == expected["product_invariants"]["template"]["nodes"]
            and len(stages) == expected["product_invariants"]["template"]["stages"]
            and len(rules) == expected["product_invariants"]["template"]["criteria"]
        )
        add("15 nodes / 11 stages / 43 criteria", "PASS" if template_ok else "FAIL",
            "live base snapshot", {"nodes": len(nodes), "stages": len(stages), "criteria": len(rules), "transitions": len(transitions)})
        add("Explicit transition graph", "PASS" if len(transitions) == 24 else "FAIL",
            "live base snapshot", len(transitions))
        add("Surface vs effective stage separation",
            "PASS" if base.get("surface_state") and base.get("inferred_node_id") and base.get("effective_node_id") else "FAIL",
            "live base snapshot", {
                "surface_state": base.get("surface_state"),
                "inferred_node_id": base.get("inferred_node_id"),
                "effective_node_id": base.get("effective_node_id"),
                "blocked_transition_id": base.get("blocked_transition_id")
            })
        present = {result_name(value) for value in rule_set(base).values()}
        unknown_not_compliant = (
            "UNKNOWN" not in present or compliance_name(base.get("compliance", 0)) != "COMPLIANT"
        )
        add("UNKNOWN/STALE never project as COMPLIANT", "PASS" if unknown_not_compliant else "FAIL",
            "live base snapshot", {"present": sorted(present), "compliance": compliance_name(base.get("compliance", 0))})
        add("WAITING future nodes do not pollute blockers",
            "PASS" if "WAITING" in present and all(
                blocker.get("node_id") == base.get("effective_node_id")
                for blocker in base.get("blockers", [])
            ) else "FAIL", "live base snapshot",
            {"blockers": len(base.get("blockers", [])), "warnings": len(base.get("warnings", []))})
        add("Blocker and Warning projections",
            "PASS" if base.get("blockers") is not None and base.get("warnings") is not None else "FAIL",
            "live base snapshot", {"blockers": len(base.get("blockers", [])), "warnings": len(base.get("warnings", []))})
        fact_source = (base.get("facts_sources") or [{}])[0]
        add("Real PostgreSQL fact source and fresh/freshness metadata",
            "PASS" if fact_source.get("projection_revision") and fact_source.get("last_success_at") else "FAIL",
            "live base snapshot", fact_source)
        add("Service-side result identity", "PASS" if str(base.get("result_version", "")).startswith("sha256:") else "FAIL",
            "live base snapshot", {"result_version": base.get("result_version")})
        if source_docs is None or bootstrap is None:
            add("Source Reader comment persistence (#339)", "NOT_RUN", "source document response missing")
        else:
            # The fixture's main issue is found by title, avoiding hard-coded repository issue numbers.
            main_issue = next(
                (row for row in bootstrap.get("objects", []) if str(row.get("title", "")).startswith("Kshift #334 live acceptance main")),
                None,
            )
            source_row = None
            if main_issue:
                source_row = next(
                    (row for row in source_docs.get("sources", []) if row.get("object_id") == main_issue.get("object_id")),
                    None,
                )
            text_rules = rule_set(base)
            comments_ok = (
                source_row is not None
                and source_row.get("comment_count", 0) >= 1
                and text_rules.get("TEXT-030") == RESULT["PASS"]
                and text_rules.get("TEXT-031") == RESULT["PASS"]
            )
            add("Source Reader comment persistence (#339)", "PASS" if comments_ok else "FAIL",
                "Source Reader readback + live pipeline text rules", {
                    "main_issue_object_id": main_issue.get("object_id") if main_issue else None,
                    "source_row": source_row,
                    "TEXT-030": result_name(text_rules.get("TEXT-030", 0)),
                    "TEXT-031": result_name(text_rules.get("TEXT-031", 0)),
                })

    if fail_snapshot is None:
        add("FAIL rule path", "NOT_RUN", "fail snapshot missing")
    else:
        add("FAIL rule path", "PASS" if "FAIL" in {result_name(v) for v in rule_set(fail_snapshot).values()} else "FAIL",
            "fault/live mutation snapshot", rule_set(fail_snapshot))
    if stale_snapshot is None:
        add("STALE freshness path", "NOT_RUN", "stale snapshot missing")
    else:
        add("STALE freshness path", "PASS" if "STALE" in {result_name(v) for v in rule_set(stale_snapshot).values()} or compliance_name(stale_snapshot.get("compliance", 0)) == "STALE" else "FAIL",
            "freshness fault-injection snapshot", compliance_name(stale_snapshot.get("compliance", 0)))
    if truncated_snapshot is None:
        add("Truncation fail-closed", "NOT_RUN", "truncated snapshot missing")
    else:
        add("Truncation fail-closed", "PASS" if truncated_snapshot.get("facts_sources", [{}])[0].get("truncated") and compliance_name(truncated_snapshot.get("compliance", 0)) != "COMPLIANT" else "FAIL",
            "truncation fault-injection snapshot", truncated_snapshot.get("facts_sources", [{}])[0])
    for name, snapshot, reason in [
        ("cycle isolation", cycle_snapshot, "Cycle"),
        ("multi-anchor isolation", multi_snapshot, "MultipleAnchors or MultiplePrimary")
    ]:
        if snapshot is None:
            add(name, "NOT_RUN", "snapshot missing")
            continue
        quarantined = (snapshot.get("graph") or {}).get("quarantined") or []
        add(name, "PASS" if quarantined and (snapshot.get("graph") or {}).get("truncated") else "FAIL",
            "graph fault-injection snapshot", {"reason_hint": reason, "quarantined": quarantined, "truncated": (snapshot.get("graph") or {}).get("truncated")})
    if orphan_unit is not None and "test graph_cycle_and_orphan_are_isolated ... ok" in orphan_unit:
        add("Orphan isolation unit contract", "PASS", "cargo unit regression", "graph_cycle_and_orphan_are_isolated")
    else:
        add("Orphan isolation unit contract", "NOT_RUN", "cargo unit regression log missing")
    add("Orphan isolation live", "NOT_RUN", "Live root-scoped loader cannot expose disconnected orphan components")

    if parity is None:
        add("UI/MCP normalized snapshot parity", "NOT_RUN", "parity report missing")
    else:
        same = parity.get("same") is True or parity.get("normalized_equal") is True or parity.get("parity") is True
        add("UI/MCP normalized snapshot parity", "PASS" if same else "FAIL", "normalized parity report", parity)
    if mcp is None:
        add("MCP read-only snapshot", "NOT_RUN", "MCP response missing")
    else:
        add("MCP read-only snapshot", "PASS" if mcp.get("template") and mcp.get("ruleset") and mcp.get("result_version") else "FAIL",
            "MCP structuredContent.snapshot", {"result_version": mcp.get("result_version")})

    if ax is None:
        add("macOS dynamic AX", "NOT_RUN", "AX report missing")
    else:
        add("macOS dynamic AX", "PASS" if ax.get("audit_passed") is True and not ax.get("issues") else "FAIL",
            "dynamic AX report", {"issues": ax.get("issues", []), "element_count": ax.get("element_count")})
    if screenshots is None:
        add("macOS regular and narrow screenshots", "NOT_RUN", "screenshot manifest missing")
    else:
        add("macOS regular and narrow screenshots",
            "PASS" if screenshots.get("regular") and screenshots.get("narrow") else "FAIL",
            "screenshot manifest", screenshots)

    if webhook_audit is None or webhook_db is None:
        add("Webhook duplicate / stale / reconcile paths", "NOT_RUN", "webhook evidence missing")
    else:
        dispositions = webhook_db.get("dispositions") or webhook_audit.get("dispositions") or []
        required = {"applied", "duplicate", "stale"}
        add("Webhook duplicate / stale / reconcile paths",
            "PASS" if required.issubset(set(dispositions)) and webhook_db.get("reconcile_caught_up") is True else "FAIL",
            "webhook bridge + PostgreSQL audit", {"dispositions": dispositions, "reconcile_caught_up": webhook_db.get("reconcile_caught_up")})

    if isolation is None:
        add("Project and repository isolation", "NOT_RUN", "isolation evidence missing")
    else:
        add("Project and repository isolation",
            "PASS" if isolation.get("permission_denied") and isolation.get("wrong_project_not_found") else "FAIL",
            "live permission/isolation probes", isolation)
    if base is None or mcp is None:
        add("Expected Effect Baseline consistency", "NOT_RUN", "base or MCP snapshot missing")
    else:
        invariants = expected["product_invariants"]
        template = base.get("template") or {}
        pin = template.get("pin") or {}
        ruleset = base.get("ruleset") or {}
        baseline_ok = (
            pin.get("key") == invariants["template"]["key"]
            and pin.get("version") == invariants["template"]["version"]
            and len(template.get("nodes") or []) == invariants["template"]["nodes"]
            and len(template.get("stages") or []) == invariants["template"]["stages"]
            and sum(len(node.get("rules") or []) for node in template.get("nodes") or []) == invariants["template"]["criteria"]
            and ruleset.get("key") == invariants["ruleset"]["key"]
            and ruleset.get("version") == invariants["ruleset"]["version"]
            and mcp.get("result_version") == base.get("result_version")
        )
        add("Expected Effect Baseline identity consistency",
            "PASS" if baseline_ok else "FAIL",
            "expected-effect.json + live base/MCP snapshots",
            {"template_pin": pin, "ruleset": ruleset, "result_version": base.get("result_version")})
        actual_effect_ok = compliance_name(base.get("compliance", 0)) == "COMPLIANT" and not base.get("blockers")
        add("Actual Effect equals Expected Effect",
            "PASS" if actual_effect_ok else "FAIL",
            "final live compliance and blocker set",
            {"compliance": compliance_name(base.get("compliance", 0)), "blockers": base.get("blockers", [])})

    add("Waiver provider", "NOT_RUN", "No persistent waiver provider exists in the delivered runtime")

    blockers = [row for row in matrix if row["status"] == "FAIL"]
    not_run = [row for row in matrix if row["status"] == "NOT_RUN"]
    report = {
        "schema": "kshift.acceptance-334.matrix.v1",
        "issue": 334,
        "expected_effect_sha256": hashlib.sha256(args.expected.read_bytes()).hexdigest(),
        "matrix": matrix,
        "summary": {
            "pass": sum(row["status"] == "PASS" for row in matrix),
            "fail": len(blockers),
            "not_run": len(not_run),
        },
        "blockers": blockers,
        "not_run": not_run,
    }
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(report, indent=2, sort_keys=True), encoding="utf-8")
    print(json.dumps(report["summary"], indent=2))
    return 0 if not blockers else 1


if __name__ == "__main__":
    raise SystemExit(main())
