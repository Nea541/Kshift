#!/usr/bin/env python3
"""Fail-closed validator for the Issue #334 live acceptance harness."""

from __future__ import annotations

import argparse
import copy
import hashlib
import json
import struct
import sys
import tempfile
import zlib
from pathlib import Path
from typing import Any

RESULT = {"UNSPECIFIED": 0, "PASS": 1, "FAIL": 2, "UNKNOWN": 3, "STALE": 4, "WAITING": 5}
COMPLIANCE = {"UNSPECIFIED": 0, "COMPLIANT": 1, "BLOCKED": 2, "UNKNOWN": 3, "STALE": 4}
STATUS_PASS = "PASS"
STATUS_FAIL = "FAIL"
STATUS_NOT_RUN = "NOT_RUN"
STATUS_OUT_OF_SCOPE = "OUT_OF_SCOPE"


def load(path: Path | None) -> Any | None:
    if path is None or not path.exists():
        return None
    return json.loads(path.read_text(encoding="utf-8"))


def snapshot_from_mcp(value: Any) -> Any:
    return (value or {}).get("result", {}).get("structuredContent", {}).get("snapshot")


def result_name(value: Any) -> str:
    return next((name for name, number in RESULT.items() if number == value), "UNSPECIFIED")


def compliance_name(value: Any) -> str:
    return next((name for name, number in COMPLIANCE.items() if number == value), "UNSPECIFIED")


def rule_set(snapshot: dict[str, Any] | None) -> dict[str, int]:
    if not snapshot:
        return {}
    return {
        rule.get("rule_code", ""): int(rule.get("result", 0))
        for node in snapshot.get("nodes", [])
        for rule in node.get("rules", [])
    }


def normalize(value: Any) -> Any:
    if isinstance(value, dict):
        return {
            key: normalize(item)
            for key, item in sorted(value.items())
            if key != "evaluated_at" and item is not None
        }
    if isinstance(value, list):
        return [normalize(item) for item in value]
    return value


def short_hash(value: Any) -> str:
    return str(value or "").removeprefix("sha256:")[:8]


def find_object(objects: list[dict[str, Any]], kind: int, external_id: Any) -> dict[str, Any] | None:
    target = str(external_id)
    return next(
        (
            row
            for row in objects
            if int(row.get("kind", -1)) == kind and str(row.get("external_object_id")) == target
        ),
        None,
    )


def add_row(
    rows: list[dict[str, Any]],
    key: str,
    item: str,
    status: str,
    evidence: str,
    detail: Any = None,
    required: bool = True,
) -> None:
    rows.append(
        {
            "key": key,
            "item": item,
            "status": status,
            "evidence": evidence,
            "detail": detail,
            "required": required,
        }
    )


def validate_preflight(preflight: dict[str, Any] | None, expected_main: str, expected: dict[str, Any], run_id: str) -> list[dict[str, Any]]:
    rows: list[dict[str, Any]] = []
    if not preflight:
        add_row(rows, "fixed_main_preflight", "fixed main and clean branch preflight", STATUS_NOT_RUN, "preflight.json missing")
        return rows
    checks = {
        "branch": preflight.get("branch") == preflight.get("expected_branch"),
        "head_is_descendant": preflight.get("head_is_descendant") is True,
        "origin_main_matches": preflight.get("origin_main") == expected_main,
        "expected_main_matches_origin": preflight.get("expected_main") == expected_main,
        "worktree_clean": preflight.get("worktree_clean") is True,
        "branch_diff_is_harness_only": preflight.get("branch_diff_is_harness_only") is True,
        "run_id": preflight.get("run_id") == run_id,
        "delivery_prerequisites": set((preflight.get("delivery_prerequisites") or {}).keys())
        == {str(number) for number in expected.get("delivery_prerequisites", [])}
        and all((row or {}).get("ancestor") is True for row in (preflight.get("delivery_prerequisites") or {}).values()),
    }
    add_row(
        rows,
        "fixed_main_preflight",
        "fixed main, branch, HEAD, clean worktree and origin/main preflight",
        STATUS_PASS if all(checks.values()) else STATUS_FAIL,
        "preflight.json",
        checks,
    )
    return rows


def validate_provider(
    provider: dict[str, Any] | None,
    bootstrap: dict[str, Any] | None,
    database: dict[str, Any] | None,
) -> list[dict[str, Any]]:
    rows: list[dict[str, Any]] = []
    if not provider or not bootstrap:
        add_row(rows, "provider_graph_identity", "real GitHub provider fixture and imported graph", STATUS_NOT_RUN, "provider/bootstrap missing")
        return rows

    expected_repo = "wyz541/Kshift-288-sandbox"
    repo = provider.get("repository") or {}
    binding_repo = (bootstrap.get("binding") or {}).get("repository") or {}
    objects = bootstrap.get("objects") or []
    discussion = provider.get("discussion") or {}
    main = provider.get("main_issue") or {}
    child = provider.get("child_issue") or {}
    pull = provider.get("pull_request") or {}
    provider_commit = str(provider.get("commit") or "")
    sub_issue = provider.get("sub_issue") or {}
    discussion_object = find_object(objects, 3, discussion.get("id"))
    main_object = find_object(objects, 2, main.get("number"))
    child_object = find_object(objects, 2, child.get("number"))
    pr_object = find_object(objects, 4, pull.get("number"))
    check_runs = provider.get("check_runs") or []
    approved = provider.get("approved_reviews") or []
    pulled_sha = str(pull.get("head_sha") or "")
    provider_for_digest = copy.deepcopy(provider)
    claimed_provider_digest = str(provider_for_digest.pop("provider_sha256", ""))
    computed_provider_digest = hashlib.sha256(
        json.dumps(provider_for_digest, sort_keys=True, separators=(",", ":")).encode()
    ).hexdigest()
    named_checks = {
        name: any(
            row.get("name") == name
            and row.get("status") == "completed"
            and row.get("conclusion") == "success"
            and row.get("head_sha") == pulled_sha
            for row in check_runs
        )
        for name in ("verify", "approve")
    }
    review_ok = any(
        row.get("state") == "APPROVED"
        and row.get("commit_id") == pulled_sha
        and bool(row.get("user"))
        for row in approved
    )
    relation_ok = any(
        row.get("authority") == "github_native"
        and row.get("relation_kind") == "parent_of"
        and str(row.get("source_external_object_id")) == str(main.get("number"))
        and str(row.get("target_external_object_id")) == str(child.get("number"))
        for row in ((database or {}).get("relations") or [])
    )
    checks = {
        "repository_full_name": repo.get("full_name") == expected_repo,
        "repository_id": repo.get("id") == binding_repo.get("repository_id"),
        "discussion_imported": discussion_object is not None,
        "main_issue_imported": main_object is not None,
        "child_issue_imported": child_object is not None,
        "pull_request_imported": pr_object is not None,
        "sub_issue_identity": bool(sub_issue.get("subIssue") or sub_issue.get("sub_issue")),
        "native_relation": relation_ok,
        "verify_check": named_checks["verify"],
        "approve_check": named_checks["approve"],
        "approved_review_matches_head": review_ok,
        "provider_commit_matches_pr": provider_commit == pulled_sha,
        "review_author_exact": any(
            row.get("state") == "APPROVED"
            and row.get("commit_id") == pulled_sha
            and row.get("user") == "github-actions[bot]"
            for row in approved
        ),
        "provider_digest": claimed_provider_digest == computed_provider_digest,
    }
    for key in ("provider_graph_identity", "native_sub_issue_relation", "actions_verify_and_approve", "approved_review_matches_head"):
        relevant = all(checks.values()) if key == "provider_graph_identity" else {
            "native_sub_issue_relation": checks["native_relation"],
            "actions_verify_and_approve": checks["verify_check"] and checks["approve_check"],
            "approved_review_matches_head": checks["approved_review_matches_head"] and checks["review_author_exact"] and checks["provider_commit_matches_pr"],
        }[key]
        add_row(rows, key, key.replace("_", " "), STATUS_PASS if relevant else STATUS_FAIL, "github-fixture.json + bootstrap.json + PostgreSQL relations", checks)
    return rows


def validate_source_comments(
    provider: dict[str, Any] | None,
    database: dict[str, Any] | None,
    final: dict[str, Any] | None,
    source_docs: dict[str, Any] | None,
    bootstrap: dict[str, Any] | None,
) -> list[dict[str, Any]]:
    rows: list[dict[str, Any]] = []
    if not provider or not database:
        add_row(rows, "source_reader_comment_persistence", "Source Reader real comment persistence", STATUS_NOT_RUN, "provider/database evidence missing")
        return rows
    objects = (bootstrap or {}).get("objects") or []
    main_object = find_object(objects, 2, (provider.get("main_issue") or {}).get("number"))
    child_object = find_object(objects, 2, (provider.get("child_issue") or {}).get("number"))
    discussion_object = find_object(objects, 3, (provider.get("discussion") or {}).get("id"))
    pr_object = find_object(objects, 4, (provider.get("pull_request") or {}).get("number"))
    expected_comments = [
        ("main_issue", provider.get("main_issue_comment") or {}, main_object.get("object_id") if main_object else None, True, None),
        ("main_issue_second", provider.get("main_issue_second_comment") or {}, main_object.get("object_id") if main_object else None, True, None),
        ("main_issue_tombstone", provider.get("main_issue_tombstone_comment") or {}, main_object.get("object_id") if main_object else None, False, None),
        ("pull_request", provider.get("pull_request_comment") or {}, pr_object.get("object_id") if pr_object else None, True, None),
        ("discussion", provider.get("discussion_comment") or {}, discussion_object.get("object_id") if discussion_object else None, True, None),
        ("discussion_reply", provider.get("discussion_reply") or {}, discussion_object.get("object_id") if discussion_object else None, True, (provider.get("discussion_comment") or {}).get("id")),
    ]
    stored_rows = database.get("source_comments") or []
    stored = {str(row.get("external_comment_id")): row for row in stored_rows}
    comment_checks: dict[str, Any] = {}
    for label, expected, expected_object_id, active, parent_id in expected_comments:
        row = stored.get(str(expected.get("id")))
        comment_checks[label] = bool(
            row
            and bool(expected_object_id)
            and str(row.get("object_id")) == str(expected_object_id)
            and ((row.get("deleted_at") is None) if active else (row.get("deleted_at") is not None))
            and row.get("body_markdown") == expected.get("body")
            and row.get("author_login") == expected.get("author")
            and row.get("source_url") == expected.get("url")
            and int(row.get("provider_position", -1)) >= 0
            and bool(row.get("fetched_at"))
            and row.get("is_truncated") is False
            and row.get("parent_external_comment_id") == parent_id
        )
    documents = {str(row.get("object_id")): row for row in database.get("source_documents") or []}
    document_checks = {}
    for label, object_row in (("main", main_object), ("discussion", discussion_object), ("pull_request", pr_object)):
        object_id = str((object_row or {}).get("object_id", ""))
        document = documents.get(object_id, {})
        document_checks[label] = bool(
            document.get("comments_complete") is True
            and document.get("comments_are_truncated") is False
            and document.get("is_truncated") is False
            and bool(document.get("fetched_at"))
        )
    duplicate_ok = not database.get("duplicate_active_comments")
    source_row = next(
        (row for row in (source_docs or {}).get("sources", []) if str(row.get("object_id")) == str((database or {}).get("main_issue_object_id"))),
        None,
    )
    source_docs_ok = bool(
        source_row
        and source_row.get("comment_count", 0) >= 1
        and source_row.get("comments_are_truncated") is False
        and source_row.get("page_count", 0) >= 2
    )
    text_rules = rule_set(final)
    checks = {**comment_checks, **document_checks, "duplicate_active_comments": duplicate_ok, "source_reader_pages": source_docs_ok, "TEXT-030": text_rules.get("TEXT-030") == RESULT["PASS"], "TEXT-031": text_rules.get("TEXT-031") == RESULT["PASS"]}
    add_row(
        rows,
        "source_reader_comment_persistence",
        "real Issue/PR/Discussion comments persist and drive TEXT-030/031",
        STATUS_PASS if all(checks.values()) else STATUS_FAIL,
        "github_source_comment + github_source_document + final snapshot",
        checks,
    )
    return rows


def validate_final(
    final: dict[str, Any] | None,
    fail_snapshot: dict[str, Any] | None,
    stale_snapshot: dict[str, Any] | None,
    truncated_snapshot: dict[str, Any] | None,
    cycle_snapshot: dict[str, Any] | None,
    multi_snapshot: dict[str, Any] | None,
    mcp: dict[str, Any] | None,
    expected: dict[str, Any],
) -> list[dict[str, Any]]:
    rows: list[dict[str, Any]] = []
    if not final:
        add_row(rows, "final_snapshot_identity", "final live backend snapshot", STATUS_NOT_RUN, "snapshot-final-backend.json missing")
        for scenario in ("fail", "stale", "truncated", "cycle", "multi"):
            add_row(rows, f"fault_{scenario}_required", f"{scenario} fault snapshot is independently required", STATUS_NOT_RUN, f"{scenario} snapshot missing")
        return rows
    invariants = expected.get("product_invariants") or {}
    template_expected = invariants.get("template") or {}
    template = final.get("template") or {}
    nodes = template.get("nodes") or []
    stages = template.get("stages") or []
    transitions = template.get("transitions") or []
    rules = [rule for node in nodes for rule in node.get("rules", [])]
    pin = template.get("pin") or {}
    ruleset = final.get("ruleset") or {}
    template_ok = (
        len(nodes) == template_expected.get("nodes")
        and len(stages) == template_expected.get("stages")
        and len(rules) == template_expected.get("criteria")
        and len(transitions) == 24
        and pin.get("key") == template_expected.get("key")
        and pin.get("version") == template_expected.get("version")
        and ruleset.get("key") == (invariants.get("ruleset") or {}).get("key")
        and ruleset.get("version") == (invariants.get("ruleset") or {}).get("version")
    )
    add_row(rows, "final_snapshot_identity", "final snapshot template/ruleset identity", STATUS_PASS if template_ok else STATUS_FAIL, "snapshot-final-backend.json", {"template_pin": pin, "ruleset": ruleset, "transitions": len(transitions)})
    surface_ok = bool(final.get("surface_state") and final.get("inferred_node_id") and final.get("effective_node_id"))
    transition_ok = bool(final.get("inferred_node_id") == final.get("effective_node_id") or final.get("blocked_transition_id"))
    add_row(rows, "surface_effective_separation", "surface/inferred/effective stage are independently represented", STATUS_PASS if surface_ok and transition_ok else STATUS_FAIL, "snapshot-final-backend.json", {"surface_state": final.get("surface_state"), "inferred_node_id": final.get("inferred_node_id"), "effective_node_id": final.get("effective_node_id"), "blocked_transition_id": final.get("blocked_transition_id")})
    unspecified = sorted(code for code, value in rule_set(final).items() if value not in RESULT.values())
    add_row(rows, "unspecified_is_unsafe", "UNSPECIFIED rule/compliance results are unsafe", STATUS_PASS if not unspecified and final.get("compliance", 0) != 0 else STATUS_FAIL, "final live snapshot", {"unspecified_rules": unspecified, "compliance": compliance_name(final.get("compliance", 0))})
    scenario_unspecified = {
        name: sorted(code for code, value in rule_set(snapshot).items() if value not in RESULT.values())
        for name, snapshot in (("fail", fail_snapshot), ("stale", stale_snapshot), ("truncated", truncated_snapshot), ("cycle", cycle_snapshot), ("multi", multi_snapshot))
        if snapshot
    }
    scenario_unspecified = {name: values for name, values in scenario_unspecified.items() if values}
    add_row(rows, "fault_snapshots_have_no_unspecified", "fault snapshots contain no UNSPECIFIED results", STATUS_PASS if not scenario_unspecified else STATUS_FAIL, "fault snapshots", scenario_unspecified)

    def has_result(snapshot: dict[str, Any] | None, result: str) -> bool:
        return snapshot is not None and result in {result_name(value) for value in rule_set(snapshot).values()}

    required_results = set(invariants.get("required_results") or [])
    scenario_results = {
        "PASS": has_result(final, "PASS"),
        "FAIL": has_result(fail_snapshot, "FAIL"),
        "UNKNOWN": has_result(fail_snapshot, "UNKNOWN") or has_result(truncated_snapshot, "UNKNOWN"),
        "STALE": has_result(stale_snapshot, "STALE"),
        "WAITING": has_result(final, "WAITING"),
    }
    coverage_ok = required_results.issubset(set(scenario_results)) and all(scenario_results[name] for name in required_results)
    add_row(rows, "required_result_coverage", "each required result is exercised by its independent scenario", STATUS_PASS if coverage_ok else STATUS_FAIL, "scenario-specific snapshots", scenario_results)
    fault_checks = {
        "fail": fail_snapshot is not None and has_result(fail_snapshot, "FAIL"),
        "stale": stale_snapshot is not None and has_result(stale_snapshot, "STALE"),
        "truncated": (
            truncated_snapshot is not None
            and any(bool(row.get("truncated")) for row in (truncated_snapshot.get("facts_sources") or []))
            and compliance_name(truncated_snapshot.get("compliance", 0)) != "COMPLIANT"
            and str(truncated_snapshot.get("surface_state", "")).upper() not in {"PUSH", "PASS"}
        ),
        "cycle": bool((cycle_snapshot or {}).get("graph", {}).get("quarantined")) and compliance_name((cycle_snapshot or {}).get("compliance", 0)) != "COMPLIANT",
        "multi": bool((multi_snapshot or {}).get("graph", {}).get("quarantined")) and compliance_name((multi_snapshot or {}).get("compliance", 0)) != "COMPLIANT",
    }
    for scenario, passed in fault_checks.items():
        add_row(rows, f"fault_{scenario}_required", f"{scenario} fault snapshot is independently required", STATUS_PASS if passed else STATUS_FAIL, f"{scenario} live scenario snapshot", {"passed": passed})
    observed_results = set(scenario_results)
    unsafe = []
    for name, snapshot in (("final", final), ("fail", fail_snapshot), ("stale", stale_snapshot), ("truncated", truncated_snapshot), ("cycle", cycle_snapshot), ("multi", multi_snapshot)):
        if not snapshot:
            continue
        results = {result_name(value) for value in rule_set(snapshot).values()}
        if results.intersection({"UNKNOWN", "STALE"}) and compliance_name(snapshot.get("compliance", 0)) == "COMPLIANT":
            unsafe.append(name)
    add_row(rows, "unknown_stale_not_compliant", "UNKNOWN/STALE never project as COMPLIANT", STATUS_PASS if not unsafe else STATUS_FAIL, "live scenario snapshots", {"unsafe": unsafe})

    waiting_ok = has_result(final, "WAITING") and all(
        blocker.get("node_id") == final.get("effective_node_id")
        for blocker in final.get("blockers", [])
    )
    add_row(rows, "waiting_future_nodes", "WAITING future nodes do not pollute blockers", STATUS_PASS if waiting_ok else STATUS_FAIL, "final live snapshot", {"blockers": len(final.get("blockers", [])), "observed_results": sorted(observed_results)})
    sources = final.get("facts_sources") or []
    source_ok = bool(sources) and all(row.get("projection_revision", 0) > 0 and row.get("last_success_at") for row in sources)
    add_row(rows, "postgresql_tls_runtime", "live PostgreSQL/TLS fact source", STATUS_PASS if source_ok else STATUS_FAIL, "final facts_sources", sources)
    result_version = str(final.get("result_version", ""))
    add_row(rows, "service_result_identity", "service-side result identity", STATUS_PASS if result_version.startswith("sha256:") and len(result_version) >= 71 else STATUS_FAIL, "final live snapshot", {"result_version": result_version})
    if not mcp:
        add_row(rows, "ui_mcp_same_snapshot", "UI and MCP use the same normalized snapshot", STATUS_NOT_RUN, "MCP response missing")
    else:
        same = normalize(final) == normalize(mcp)
        add_row(rows, "ui_mcp_same_snapshot", "final backend and MCP use the same normalized snapshot", STATUS_PASS if same else STATUS_FAIL, "snapshot-final-backend.json + MCP structuredContent.snapshot", {"same": same})
    actual_ok = compliance_name(final.get("compliance", 0)) == "COMPLIANT" and not final.get("blockers")
    final_consistency_checks = invariants.get("final_consistency_checks") or []
    final_consistency_ok = actual_ok and bool(final_consistency_checks) and bool(final.get("result_version")) and bool(final.get("template")) and bool(final.get("ruleset"))
    add_row(rows, "expected_effect_final_consistency", "expected-effect final consistency checks", STATUS_PASS if final_consistency_ok else STATUS_FAIL, "expected-effect.json + final live compliance/blockers", {"checks": final_consistency_checks, "compliance": compliance_name(final.get("compliance", 0)), "blockers": final.get("blockers", [])})
    return rows


def validate_actual_app(
    ax: dict[str, Any] | None,
    parity: dict[str, Any] | None,
    screenshots: dict[str, Any] | None,
    mcp: dict[str, Any] | None,
    evidence: Path | None = None,
) -> list[dict[str, Any]]:
    rows: list[dict[str, Any]] = []
    if not ax:
        add_row(rows, "macos_dynamic_ax", "actual macOS App dynamic AX", STATUS_NOT_RUN, "AX report missing")
    else:
        identity = ax.get("identity") or {}
        ax_ok = (
            ax.get("audit_passed") is True
            and not ax.get("issues")
            and ax.get("identity_identifier") == "delivery-pipeline-acceptance-identity"
            and bool(identity.get("result_version"))
            and bool(identity.get("project_id"))
            and bool(identity.get("anchor_object_id"))
            and int(identity.get("facts_revision", 0)) > 0
        )
        add_row(rows, "macos_dynamic_ax", "actual macOS App dynamic AX and identity", STATUS_PASS if ax_ok else STATUS_FAIL, "pipeline-ax-live.json", {"issues": ax.get("issues", []), "identity": identity, "pipeline_view_size": ax.get("pipeline_view_size")})
    if not parity:
        add_row(rows, "ui_mcp_same_snapshot", "actual App identity and MCP match", STATUS_NOT_RUN, "actual-App parity report missing")
    else:
        checks = parity.get("checks") or {}
        expected_parity_checks = {
            "app_audit_passed",
            "project_id",
            "anchor_object_id",
            "facts_revision",
            "result_version",
            "ruleset_key",
            "ruleset_version",
            "ruleset_hash",
            "template_key",
            "template_version",
            "template_hash",
        }
        parity_ok = (
            parity.get("same") is True
            and parity.get("status") == "PASS"
            and set(checks) == expected_parity_checks
            and all(value is True for value in checks.values())
        )
        if mcp:
            parity_ok = parity_ok and (parity.get("actual_app_identity") or {}).get("result_version") == mcp.get("result_version") and (parity.get("actual_app_identity") or {}).get("facts_revision") == mcp.get("facts_revision")
        add_row(rows, "ui_mcp_same_snapshot", "actual App identity and MCP match", STATUS_PASS if parity_ok else STATUS_FAIL, "actual-App AX + MCP", {"checks": checks, "parity": parity})
    if not screenshots:
        add_row(rows, "macos_regular_and_narrow_screenshots", "macOS regular/narrow captures", STATUS_NOT_RUN, "screenshot manifest missing")
    else:
        checks: dict[str, Any] = {}
        targets = screenshots.get("targets") or {}
        target_checks = {
            "regular": targets.get("regular_outer_window") == {"width": 1280, "height": 800},
            "narrow": targets.get("narrow_outer_window") == {"width": 940, "height": 620},
            "narrow_sheet": targets.get("narrow_pipeline_sheet_min") == {"width": 860, "height": 580},
            "narrow_reason": bool(targets.get("narrow_reason")),
        }
        for name, target_width, target_height in (("regular", 1280, 800), ("narrow", 940, 620)):
            item = screenshots.get(name) or {}
            actual = item.get("actual_ax_size") or {}
            width = float(actual.get("width", 0))
            height = float(actual.get("height", 0))
            ocr = str(item.get("ocr_text", "")).lower()
            declared_output = Path(str(item.get("output", "")))
            output = declared_output
            if evidence and (evidence / declared_output.name).is_file():
                output = evidence / declared_output.name
            digest = hashlib.sha256(output.read_bytes()).hexdigest() if output.is_file() else ""
            png_width = png_height = 0
            if output.is_file():
                raw = output.read_bytes()
                if len(raw) >= 24 and raw[:8] == b"\x89PNG\r\n\x1a\n":
                    png_width = int.from_bytes(raw[16:20], "big")
                    png_height = int.from_bytes(raw[20:24], "big")
            checks[name] = bool(
                abs(width - target_width) <= 1
                and abs(height - target_height) <= 1
                and png_width == int(item.get("png_width", 0))
                and png_height == int(item.get("png_height", 0))
                and png_width >= width
                and png_height >= height
                and len(str(item.get("sha256", ""))) == 64
                and str(item.get("sha256")) == digest
                and "same verdict" in ocr
                and "result" in ocr
            )
        checks["targets"] = all(target_checks.values())
        pipeline_size = (ax or {}).get("pipeline_view_size") or {}
        pipeline_ok = float(pipeline_size.get("width", 0)) >= 860 and float(pipeline_size.get("height", 0)) >= 580
        checks["pipeline_sheet_minimum"] = pipeline_ok
        add_row(rows, "macos_regular_and_narrow_screenshots", "actual regular/narrow AX sizes, PNG pixels, hash and OCR", STATUS_PASS if all(checks.values()) else STATUS_FAIL, "screenshots.json + pipeline-ax-live.json", checks)
    return rows


def validate_webhook(summary: dict[str, Any] | None, expected_scope: dict[str, Any], run_id: str) -> list[dict[str, Any]]:
    rows: list[dict[str, Any]] = []
    if not summary:
        add_row(rows, "repository_webhook_bridge_hmac_and_forwarding", "repository webhook HMAC and forwarding", STATUS_NOT_RUN, "webhook-summary.json missing")
        return rows
    bindings = summary.get("delivery_bindings") or {}
    expected_keys = {"applied", "duplicate", "stale", "dropped"}

    def binding_ok(name: str, expected_disposition: str) -> bool:
        row = bindings.get(name) or {}
        fields = ("delivery_id", "event", "action", "source_version", "installation_id", "repository_id")
        return bool(
            row.get("delivery_id")
            and all(row.get(field) == row.get(f"expected_{field}") for field in fields)
            and row.get("forwarder_hmac_valid") is True
            and row.get("bridge_disposition") == row.get("expected_bridge_disposition")
            and row.get("kshift_disposition") == expected_disposition
        )

    dropped_row = bindings.get("dropped") or {}
    dropped_fields_ok = bool(
        dropped_row.get("delivery_id")
        and all(dropped_row.get(field) == dropped_row.get(f"expected_{field}") for field in ("event", "action", "source_version", "installation_id", "repository_id"))
        and dropped_row.get("bridge_disposition") == "dropped_for_reconcile_test"
        and dropped_row.get("delivery_present") is False
        and dropped_row.get("forwarder_hmac_valid") is True
    )
    delivery_checks = {
        "applied": binding_ok("applied", "applied") and (bindings.get("applied") or {}).get("delivery_present") is True,
        "duplicate": binding_ok("duplicate", "duplicate") and (bindings.get("duplicate") or {}).get("delivery_present") is True,
        "stale": binding_ok("stale", "stale") and (bindings.get("stale") or {}).get("delivery_present") is True,
        "dropped": dropped_fields_ok,
    }
    checks = summary.get("checks") or {}
    event_types = set(summary.get("event_types") or [])
    required_events = {"issues", "pull_request", "issue_comment", "discussion", "pull_request_review"}
    scope = expected_scope.get("repository_webhook_bridge") or {}
    scope_coverage = set(scope.get("coverage") or [])
    check_run_created = summary.get("check_run_probe_created") is True
    check_run_scope = (scope.get("check_run_delivery") or {}).get("classification")
    events_ok = required_events.issubset(event_types) and required_events.issubset(scope_coverage)
    if check_run_created:
        events_ok = events_ok and "check_run" in event_types
    else:
        events_ok = events_ok and check_run_scope == "limited_out_of_scope" and "check_run" not in scope_coverage
    scope_ok = (
        scope.get("classification") == "required_limited"
        and scope.get("approved_by") == "@wyz541"
        and bool(scope.get("approved_at"))
    )
    scope_ok = scope_ok and summary.get("run_id") == run_id
    delivery_ok = all(delivery_checks.values())
    checks_ok = all(checks.get(name) is True for name in ("applied", "duplicate", "stale", "dropped", "invalid_hmac_rejected", "forwarder_hmac_valid", "reconcile_caught_up"))
    add_row(rows, "repository_webhook_bridge_hmac_and_forwarding", "repository webhook HMAC/forwarding classification", STATUS_PASS if scope_ok and checks_ok and delivery_ok else STATUS_FAIL, "per-delivery bridge + PostgreSQL evidence", {"scope": scope, "checks": checks, "delivery_checks": delivery_checks})
    add_row(rows, "webhook_duplicate_stale_drop_reconcile", "duplicate/stale/drop/reconcile paths", STATUS_PASS if delivery_ok and events_ok and checks.get("reconcile_caught_up") is True else STATUS_FAIL, "per-delivery bridge + PostgreSQL evidence", {"required_events": sorted(required_events), "event_types": sorted(event_types), "delivery_checks": delivery_checks, "checks": checks})
    return rows

def validate_no_write(database: dict[str, Any] | None, write_probe: dict[str, Any] | None) -> list[dict[str, Any]]:
    rows: list[dict[str, Any]] = []
    if not database or not write_probe:
        add_row(rows, "no_kshift_github_write", "Kshift GitHub write is disabled", STATUS_NOT_RUN, "database/write probe missing")
        return rows
    db_ok = int(database.get("outbound_operations", -1)) == 0 and int(database.get("operation_events", -1)) == 0 and int(database.get("github_audit_events", -1)) == 0
    probe_ok = write_probe.get("rejected") is True and write_probe.get("code") == "failed_precondition"
    add_row(rows, "no_kshift_github_write", "Kshift GitHub write is disabled", STATUS_PASS if db_ok and probe_ok else STATUS_FAIL, "write-disabled-probe.json + PostgreSQL write tables/audit", {"database": database, "probe": write_probe})
    return rows


def validate_sha256(manifest: Path | None) -> list[dict[str, Any]]:
    rows: list[dict[str, Any]] = []
    if not manifest or not manifest.exists():
        add_row(rows, "sha256_manifest", "SHA-256 evidence manifest", STATUS_NOT_RUN, "SHA256SUMS missing")
        return rows
    entries: list[tuple[str, str]] = []
    invalid: list[str] = []
    root = manifest.parent.resolve()
    for line in manifest.read_text(encoding="utf-8").splitlines():
        if not line.strip():
            continue
        digest, separator, name = line.partition("  ")
        path = (root / name).resolve()
        if not separator or len(digest) != 64 or not path.is_relative_to(root) or not path.is_file():
            invalid.append(line)
            continue
        actual = hashlib.sha256(path.read_bytes()).hexdigest()
        if actual != digest:
            invalid.append(name)
        entries.append((digest, name))
    required = {
        "preflight.json",
        "github-fixture.json",
        "source-docs-after-tombstone.json",
        "snapshot-final-backend.json",
        "postgres-summary.json",
        "webhook-summary.json",
        "pipeline-ax-live.json",
        "screenshots.json",
        "pipeline-regular.png",
        "pipeline-narrow.png",
        "ui-mcp-parity.json",
    }
    names = {name for _, name in entries}
    missing = sorted(required - names)
    add_row(rows, "sha256_manifest", "SHA-256 evidence manifest", STATUS_PASS if entries and not invalid and not missing else STATUS_FAIL, "SHA256SUMS", {"entries": len(entries), "invalid": invalid, "missing": missing})
    return rows


def validate_expected_digest(path: Path, expected_digest: str) -> list[dict[str, Any]]:
    actual = hashlib.sha256(path.read_bytes()).hexdigest()
    return [
        {
            "key": "expected_effect_digest",
            "item": "expected-effect digest is locked",
            "status": STATUS_PASS if actual == expected_digest else STATUS_FAIL,
            "evidence": "expected-effect.sha256",
            "detail": {"actual": actual, "expected": expected_digest},
            "required": True,
        }
    ]


def validate_scope(expected: dict[str, Any]) -> tuple[list[dict[str, Any]], dict[str, Any]]:
    rows: list[dict[str, Any]] = []
    scope = expected.get("acceptance_scope") or {}
    out = scope.get("out_of_scope") or {}
    missing = []
    for key, value in out.items():
        if not isinstance(value, dict) or not value.get("reason") or value.get("approved_by") != "@wyz541" or not value.get("approved_at"):
            missing.append(key)
    waiver_available = (expected.get("product_invariants") or {}).get("waiver_provider_available")
    if waiver_available is False and "persistent_waiver_provider" not in out:
        missing.append("persistent_waiver_provider scope record")
    if waiver_available is True:
        missing.append("waiver provider must be required when available")
    if not scope.get("mode") or not out:
        missing.append("acceptance_scope")
    add_row(rows, "acceptance_scope_contract", "out-of-scope items have explicit approval metadata", STATUS_PASS if not missing else STATUS_FAIL, "expected-effect.json", {"missing": missing, "out_of_scope": sorted(out)})
    return rows, out


def main() -> int:
    if "--self-test" in sys.argv:
        return self_test()

    parser = argparse.ArgumentParser()
    parser.add_argument("--expected", type=Path, required=True)
    parser.add_argument("--evidence", type=Path, required=True)
    parser.add_argument("--expected-main", required=True)
    parser.add_argument("--run-id", required=True)
    parser.add_argument("--expected-digest", required=True)
    parser.add_argument("--preflight", type=Path)
    parser.add_argument("--provider", type=Path)
    parser.add_argument("--bootstrap", type=Path)
    parser.add_argument("--source-docs", type=Path)
    parser.add_argument("--final", type=Path)
    parser.add_argument("--fail", dest="fail_snapshot", type=Path)
    parser.add_argument("--stale", type=Path)
    parser.add_argument("--truncated", type=Path)
    parser.add_argument("--cycle", type=Path)
    parser.add_argument("--multi", dest="multi_snapshot", type=Path)
    parser.add_argument("--mcp", type=Path)
    parser.add_argument("--parity", type=Path)
    parser.add_argument("--ax", type=Path)
    parser.add_argument("--screenshots", type=Path)
    parser.add_argument("--webhook", type=Path)
    parser.add_argument("--postgres", type=Path)
    parser.add_argument("--write-probe", type=Path)
    parser.add_argument("--isolation", type=Path)
    parser.add_argument("--orphan-unit", type=Path)
    parser.add_argument("--sha256", type=Path)
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()

    expected = load(args.expected)
    required = expected.get("required") or {}
    matrix: list[dict[str, Any]] = []
    preflight = load(args.preflight)
    provider = load(args.provider)
    bootstrap = load(args.bootstrap)
    final = load(args.final)
    mcp_raw = load(args.mcp)
    mcp = snapshot_from_mcp(mcp_raw)
    database = load(args.postgres)
    write_probe = load(args.write_probe)
    ax = load(args.ax)
    parity = load(args.parity)
    screenshots = load(args.screenshots)
    webhook = load(args.webhook)
    scope_expected = expected.get("acceptance_scope") or {}

    matrix.extend(validate_preflight(preflight, args.expected_main, expected, args.run_id))
    matrix.extend(validate_provider(provider, bootstrap, database))
    matrix.extend(validate_source_comments(provider, database, final, load(args.source_docs), bootstrap))
    matrix.extend(validate_final(final, load(args.fail_snapshot), load(args.stale), load(args.truncated), load(args.cycle), load(args.multi_snapshot), mcp, expected))
    matrix.extend(validate_actual_app(ax, parity, screenshots, mcp, args.evidence))
    matrix.extend(validate_webhook(webhook, scope_expected, args.run_id))
    matrix.extend(validate_no_write(database, write_probe))
    matrix.extend(validate_sha256(args.sha256))
    matrix.extend(validate_expected_digest(args.expected, args.expected_digest))
    scope_rows, out_of_scope = validate_scope(expected)
    matrix.extend(scope_rows)

    # Optional diagnostics do not become PASS values. They are required regression
    # evidence when provided and are otherwise explicit NOT_RUN failures.
    if args.orphan_unit and args.orphan_unit.exists():
        log = args.orphan_unit.read_text(encoding="utf-8")
        add_row(matrix, "orphan_unit_contract", "orphan isolation unit contract", STATUS_PASS if "test graph_cycle_and_orphan_are_isolated ... ok" in log else STATUS_FAIL, "orphan unit log")
    else:
        add_row(matrix, "orphan_unit_contract", "orphan isolation unit contract", STATUS_NOT_RUN, "orphan unit log missing")

    if args.isolation and args.isolation.exists():
        isolation = load(args.isolation) or {}
        add_row(matrix, "project_repository_isolation", "project/repository isolation", STATUS_PASS if isolation.get("permission_denied") and isolation.get("wrong_project_not_found") else STATUS_FAIL, "isolation.json", isolation)
    else:
        add_row(matrix, "project_repository_isolation", "project/repository isolation", STATUS_NOT_RUN, "isolation.json missing")

    # Every required flag must have a real row; no required NOT_RUN is allowed.
    present_keys = {row["key"] for row in matrix}
    for key, value in required.items():
        if value is not True:
            add_row(matrix, key, key.replace("_", " "), STATUS_FAIL, "expected-effect.json required flag is not true")
        elif key not in present_keys:
            add_row(matrix, key, key.replace("_", " "), STATUS_NOT_RUN, "required evidence was not wired into validator")
    add_row(matrix, "acceptance_scope_contract", "expected scope includes approved out-of-scope decisions", STATUS_PASS if not any(row["status"] == STATUS_FAIL and row["key"] == "acceptance_scope_contract" for row in matrix) else STATUS_FAIL, "expected-effect.json", {"out_of_scope": sorted(out_of_scope)})

    required_not_run = [row for row in matrix if row["required"] and row["status"] == STATUS_NOT_RUN]
    blockers = [row for row in matrix if row["required"] and row["status"] == STATUS_FAIL]
    report = {
        "schema": "kshift.acceptance-334.matrix.v2",
        "issue": 334,
        "expected_effect_sha256": hashlib.sha256(args.expected.read_bytes()).hexdigest(),
        "matrix": matrix,
        "out_of_scope": out_of_scope,
        "summary": {
            "pass": sum(row["status"] == STATUS_PASS for row in matrix),
            "fail": len(blockers),
            "not_run": len([row for row in matrix if row["status"] == STATUS_NOT_RUN]),
            "required_not_run": len(required_not_run),
            "out_of_scope": len(out_of_scope),
        },
        "blockers": blockers,
        "required_not_run": required_not_run,
    }
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(report, indent=2, sort_keys=True), encoding="utf-8")
    print(json.dumps(report["summary"], indent=2))
    return 0 if not blockers and not required_not_run else 1


def self_test() -> int:
    provider = {
        "repository": {"full_name": "wyz541/Kshift-288-sandbox", "id": 1487824413},
        "discussion": {"id": "D1"},
        "main_issue": {"number": 19},
        "child_issue": {"number": 20},
        "pull_request": {"number": 21, "head_sha": "abc"},
        "commit": "abc",
        "sub_issue": {"subIssue": {"number": 20}},
        "check_runs": [
            {"name": "verify", "status": "completed", "conclusion": "success", "head_sha": "abc"},
            {"name": "approve", "status": "completed", "conclusion": "success", "head_sha": "abc"},
        ],
        "approved_reviews": [{"state": "APPROVED", "commit_id": "abc", "user": "github-actions[bot]"}],
        "main_issue_comment": {"id": "1", "url": "u1", "body": "solution", "author": "wyz541"},
        "main_issue_second_comment": {"id": "4", "url": "u4", "body": "second", "author": "wyz541"},
        "main_issue_tombstone_comment": {"id": "5", "url": "u5", "body": "tombstone", "author": "wyz541"},
        "pull_request_comment": {"id": "2", "url": "u2", "body": "pr", "author": "wyz541"},
        "discussion_comment": {"id": "3", "url": "u3", "body": "discussion", "author": "wyz541"},
        "discussion_reply": {"id": "6", "parent_id": "3", "url": "u6", "body": "reply", "author": "wyz541"},
        "provider_sha256": "",
    }
    provider_for_digest = copy.deepcopy(provider)
    provider_for_digest.pop("provider_sha256", None)
    provider["provider_sha256"] = hashlib.sha256(
        json.dumps(provider_for_digest, sort_keys=True, separators=(",", ":")).encode()
    ).hexdigest()
    bootstrap = {
        "binding": {"repository": {"repository_id": 1487824413, "full_name": "wyz541/Kshift-288-sandbox"}},
        "objects": [
            {"kind": 3, "external_object_id": "D1", "object_id": "discussion"},
            {"kind": 2, "external_object_id": "19", "object_id": "main"},
            {"kind": 2, "external_object_id": "20", "object_id": "child"},
            {"kind": 4, "external_object_id": "21", "object_id": "pr"},
        ],
    }
    database = {
        "relations": [{"authority": "github_native", "relation_kind": "parent_of", "source_external_object_id": "19", "target_external_object_id": "20"}],
        "source_documents": [
            {"object_id": "main", "comments_complete": True, "comments_are_truncated": False, "is_truncated": False, "fetched_at": "t"},
            {"object_id": "discussion", "comments_complete": True, "comments_are_truncated": False, "is_truncated": False, "fetched_at": "t"},
            {"object_id": "pr", "comments_complete": True, "comments_are_truncated": False, "is_truncated": False, "fetched_at": "t"},
        ],
        "source_comments": [
            {"external_comment_id": "1", "object_id": "main", "parent_external_comment_id": None, "deleted_at": None, "body_markdown": "solution", "author_login": "wyz541", "source_url": "u1", "provider_position": 0, "fetched_at": "t", "is_truncated": False},
            {"external_comment_id": "4", "object_id": "main", "parent_external_comment_id": None, "deleted_at": None, "body_markdown": "second", "author_login": "wyz541", "source_url": "u4", "provider_position": 1, "fetched_at": "t", "is_truncated": False},
            {"external_comment_id": "5", "object_id": "main", "parent_external_comment_id": None, "deleted_at": "t", "body_markdown": "tombstone", "author_login": "wyz541", "source_url": "u5", "provider_position": 2, "fetched_at": "t", "is_truncated": False},
            {"external_comment_id": "2", "object_id": "pr", "parent_external_comment_id": None, "deleted_at": None, "body_markdown": "pr", "author_login": "wyz541", "source_url": "u2", "provider_position": 0, "fetched_at": "t", "is_truncated": False},
            {"external_comment_id": "3", "object_id": "discussion", "parent_external_comment_id": None, "deleted_at": None, "body_markdown": "discussion", "author_login": "wyz541", "source_url": "u3", "provider_position": 0, "fetched_at": "t", "is_truncated": False},
            {"external_comment_id": "6", "object_id": "discussion", "parent_external_comment_id": "3", "deleted_at": None, "body_markdown": "reply", "author_login": "wyz541", "source_url": "u6", "provider_position": 1, "fetched_at": "t", "is_truncated": False},
        ],
        "duplicate_active_comments": [],
        "outbound_operations": 0,
        "operation_events": 0,
        "github_audit_events": 0,
    }
    assert all(row["status"] == STATUS_PASS for row in validate_provider(provider, bootstrap, database))
    bad_provider = copy.deepcopy(provider)
    bad_provider["approved_reviews"][0]["commit_id"] = "other"
    assert any(row["status"] == STATUS_FAIL for row in validate_provider(bad_provider, bootstrap, database))
    final = {"nodes": [{"rules": [{"rule_code": "TEXT-030", "result": 1}, {"rule_code": "TEXT-031", "result": 1}]}]}
    source_docs = {"sources": [{"object_id": "main", "comment_count": 2, "comments_are_truncated": False, "page_count": 2}]}
    database["main_issue_object_id"] = "main"
    assert all(row["status"] == STATUS_PASS for row in validate_source_comments(provider, database, final, source_docs, bootstrap))
    assert all(row["status"] == STATUS_PASS for row in validate_no_write(database, {"rejected": True, "code": "failed_precondition"}))
    preflight = {
        "run_id": "run-1",
        "expected_main": "a" * 40,
        "expected_branch": "issue/334-acceptance",
        "branch": "issue/334-acceptance",
        "origin_main": "a" * 40,
        "head_is_descendant": True,
        "worktree_clean": True,
        "branch_diff_is_harness_only": True,
        "delivery_prerequisites": {str(number): {"ancestor": True} for number in (336, 337, 338, 339)},
    }
    assert validate_preflight(preflight, "a" * 40, {"delivery_prerequisites": [336, 337, 338, 339]}, "run-1")[0]["status"] == STATUS_PASS
    identity = {
        "project_id": "p",
        "anchor_object_id": "a",
        "result_version": "sha256:" + "1" * 64,
        "facts_revision": 5,
        "ruleset_key": "r",
        "ruleset_version": 1,
        "ruleset_hash": "12345678",
        "template_key": "t",
        "template_version": 1,
        "template_hash": "87654321",
    }
    mcp = {
        "project_id": "p",
        "anchor_object_id": "a",
        "result_version": "sha256:" + "1" * 64,
        "facts_revision": 5,
        "ruleset": {"key": "r", "version": 1, "content_sha256": "sha256:" + "1" * 64},
        "template": {"pin": {"key": "t", "version": 1, "content_sha256": "sha256:" + "2" * 64}},
    }
    ax = {
        "audit_passed": True,
        "issues": [],
        "identity_identifier": "delivery-pipeline-acceptance-identity",
        "identity": identity,
        "pipeline_view_size": {"width": 860, "height": 580},
    }
    parity = {
        "status": "PASS",
        "same": True,
        "checks": {key: True for key in (
            "app_audit_passed", "project_id", "anchor_object_id", "facts_revision",
            "result_version", "ruleset_key", "ruleset_version", "ruleset_hash",
            "template_key", "template_version", "template_hash",
        )},
        "actual_app_identity": identity,
    }
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        regular = root / "pipeline-regular.png"
        narrow = root / "pipeline-narrow.png"

        def png(path: Path, width: int, height: int) -> None:
            raw = b"".join(b"\x00" + b"\x00\x00\x00" * width for _ in range(height))
            def chunk(kind: bytes, data: bytes) -> bytes:
                body = kind + data
                return struct.pack(">I", len(data)) + body + struct.pack(">I", zlib.crc32(body) & 0xFFFFFFFF)
            path.write_bytes(
                b"\x89PNG\r\n\x1a\n"
                + chunk(b"IHDR", struct.pack(">IIBBBBB", width, height, 8, 2, 0, 0, 0))
                + chunk(b"IDAT", zlib.compress(raw))
                + chunk(b"IEND", b"")
            )

        png(regular, 1280, 800)
        png(narrow, 940, 620)
        screenshots = {
            "regular": {"actual_ax_size": {"width": 1280, "height": 800}, "png_width": 1280, "png_height": 800, "sha256": hashlib.sha256(regular.read_bytes()).hexdigest(), "ocr_text": "SAME VERDICT result", "output": str(regular)},
            "narrow": {"actual_ax_size": {"width": 940, "height": 620}, "png_width": 940, "png_height": 620, "sha256": hashlib.sha256(narrow.read_bytes()).hexdigest(), "ocr_text": "SAME VERDICT result", "output": str(narrow)},
            "targets": {
                "regular_outer_window": {"width": 1280, "height": 800},
                "narrow_outer_window": {"width": 940, "height": 620},
                "narrow_pipeline_sheet_min": {"width": 860, "height": 580},
                "narrow_reason": "test",
            },
        }
        ax_rows = validate_actual_app(ax, parity, screenshots, mcp, root)
        assert all(row["status"] == STATUS_PASS for row in ax_rows)
    def binding(fields):
        return {
            **fields,
            **{f"expected_{key}": value for key, value in fields.items()},
            "forwarder_hmac_valid": True,
            "delivery_present": True,
        }
    webhook = {
        "run_id": "run-1",
        "bridge_classification": "repository_webhook_bridge",
        "event_types": ["issues", "issue_comment", "pull_request", "discussion", "pull_request_review"],
        "delivery_bindings": {
            "applied": binding({"delivery_id": "a", "event": "issues", "action": "edited", "source_version": "v1", "installation_id": 1, "repository_id": 2, "bridge_disposition": "accepted_by_kshift", "kshift_disposition": "applied"}),
            "duplicate": binding({"delivery_id": "d", "event": "issues", "action": "edited", "source_version": "v1", "installation_id": 1, "repository_id": 2, "bridge_disposition": "accepted_by_kshift", "kshift_disposition": "duplicate"}),
            "stale": binding({"delivery_id": "s", "event": "issues", "action": "edited", "source_version": "v0", "installation_id": 1, "repository_id": 2, "bridge_disposition": "accepted_by_kshift", "kshift_disposition": "stale"}),
            "dropped": {**binding({"delivery_id": "x", "event": "issues", "action": "edited", "source_version": "v2", "installation_id": 1, "repository_id": 2, "bridge_disposition": "dropped_for_reconcile_test", "kshift_disposition": None}), "delivery_present": False},
        },
        "check_run_probe_created": False,
        "checks": {name: True for name in ("applied", "duplicate", "stale", "dropped", "invalid_hmac_rejected", "forwarder_hmac_valid", "reconcile_caught_up")},
    }
    scope = {"repository_webhook_bridge": {"classification": "required_limited", "coverage": ["issues", "issue_comment", "pull_request", "discussion", "pull_request_review"], "check_run_delivery": {"classification": "limited_out_of_scope"}, "approved_by": "@wyz541", "approved_at": "2026-12-09"}}
    assert all(row["status"] == STATUS_PASS for row in validate_webhook(webhook, scope, "run-1"))
    expected_scope = {"acceptance_scope": {"mode": "macos", "out_of_scope": {"ios": {"reason": "r", "approved_by": "@wyz541", "approved_at": "2026-12-09"}}}}
    assert validate_scope(expected_scope)[0][0]["status"] == STATUS_PASS
    print("validate.py self-test: PASS")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
