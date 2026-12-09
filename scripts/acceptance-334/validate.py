#!/usr/bin/env python3
"""Fail-closed validator for the Issue #334 live acceptance harness."""

from __future__ import annotations

import argparse
import copy
import hashlib
import json
import re
import struct
import sys
import tempfile
import zlib
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

RESULT = {"UNSPECIFIED": 0, "PASS": 1, "FAIL": 2, "UNKNOWN": 3, "STALE": 4, "WAITING": 5}
COMPLIANCE = {"UNSPECIFIED": 0, "COMPLIANT": 1, "BLOCKED": 2, "UNKNOWN": 3, "STALE": 4}
STATUS_PASS = "PASS"
STATUS_FAIL = "FAIL"
STATUS_NOT_RUN = "NOT_RUN"
STATUS_OUT_OF_SCOPE = "OUT_OF_SCOPE"
SAFE_RULE_RESULTS = {RESULT[name] for name in ("PASS", "FAIL", "UNKNOWN", "STALE", "WAITING")}
UNSAFE_COMPLIANCE = {"UNKNOWN", "STALE", "UNSPECIFIED"}
FRESHNESS_FRESH = 2
VISIBILITY_VISIBLE = 1
FRESHNESS_BUDGET_SECONDS = 900
FINAL_MAIN = "7f3226630efa361388ab40fb7dd9e8f078d2313f"
UINT64_MAX = (1 << 64) - 1


def parse_uint64(value: Any) -> int | None:
    if isinstance(value, bool):
        return None
    if isinstance(value, int):
        parsed = value
    elif isinstance(value, str) and value.isdecimal():
        parsed = int(value)
    else:
        return None
    return parsed if 0 <= parsed <= UINT64_MAX else None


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


def rule_instances(snapshot: dict[str, Any] | None) -> list[tuple[str, str, Any]]:
    return [
        (str(node.get("node_id") or "<missing-node>"), str(rule.get("rule_code") or ""), rule.get("result"))
        for node in (snapshot or {}).get("nodes", [])
        for rule in node.get("rules", [])
    ]


def exact_rule_result(value: Any) -> bool:
    return isinstance(value, int) and not isinstance(value, bool) and value in SAFE_RULE_RESULTS


def rule_values(snapshot: dict[str, Any] | None, code: str) -> list[Any]:
    return [value for _, rule_code, value in rule_instances(snapshot) if rule_code == code]


def unsafe_rule_codes(snapshot: dict[str, Any] | None) -> list[str]:
    return sorted(
        f"{node_id}:{code or '<missing-code>'}"
        for node_id, code, value in rule_instances(snapshot)
        if not code or not exact_rule_result(value) or value == RESULT["UNSPECIFIED"]
    )


def snapshot_compliance_is_safe(snapshot: dict[str, Any] | None) -> bool:
    if not snapshot:
        return False
    compliance = snapshot.get("compliance", RESULT["UNSPECIFIED"])
    if compliance not in COMPLIANCE.values() or compliance == COMPLIANCE["UNSPECIFIED"]:
        return False
    results = {result_name(value) for _, _, value in rule_instances(snapshot)}
    if results.intersection({"UNKNOWN", "STALE", "UNSPECIFIED"}) or unsafe_rule_codes(snapshot):
        return compliance_name(compliance) != "COMPLIANT"
    return True


def timestamp_seconds(value: Any) -> float | None:
    if isinstance(value, dict):
        if "seconds" not in value or "nanos" not in value:
            return None
        seconds = value["seconds"]
        nanos = value["nanos"]
        if (
            isinstance(seconds, bool)
            or not isinstance(seconds, int)
            or seconds < 0
            or isinstance(nanos, bool)
            or not isinstance(nanos, int)
            or not 0 <= nanos <= 999_999_999
        ):
            return None
        return seconds + nanos / 1_000_000_000
    if not isinstance(value, str) or not value:
        return None
    try:
        parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return None
    if parsed.tzinfo is None:
        parsed = parsed.replace(tzinfo=timezone.utc)
    return parsed.timestamp()


def within_budget(observed: Any, evaluated: Any, seconds: int = FRESHNESS_BUDGET_SECONDS) -> bool:
    observed_at = timestamp_seconds(observed)
    evaluated_at = timestamp_seconds(evaluated)
    return bool(observed_at is not None and evaluated_at is not None and 0 <= evaluated_at - observed_at <= seconds)


def evidence_refs(snapshot: dict[str, Any] | None) -> list[dict[str, Any]]:
    return [
        evidence
        for node in (snapshot or {}).get("nodes", [])
        for rule in node.get("rules", [])
        for evidence in rule.get("evidence", [])
        if isinstance(evidence, dict)
    ]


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
        "fixed_final_main": expected_main == FINAL_MAIN,
        "branch": preflight.get("branch") == preflight.get("expected_branch"),
        "head_is_descendant": preflight.get("head_is_descendant") is True,
        "origin_main_matches": preflight.get("origin_main") == expected_main,
        "expected_main_matches_origin": preflight.get("expected_main") == expected_main,
        "worktree_clean": preflight.get("worktree_clean") is True,
        "branch_diff_is_harness_only": preflight.get("branch_diff_is_harness_only") is True,
        "protected_files_match": preflight.get("protected_files_match") is True,
        "semantic_locks": bool(preflight.get("semantic_locks")) and all(preflight.get("semantic_locks", {}).values()),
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
        and row.get("user") == "github-actions[bot]"
        for row in approved
    )
    sub_issue_main_number = (sub_issue.get("issue") or {}).get("number")
    sub_issue_child_number = (sub_issue.get("subIssue") or {}).get("number")
    main_issue_number = main.get("number")
    child_issue_number = child.get("number")
    relation_ok = any(
        row.get("authority") == "github_native"
        and row.get("relation_kind") == "parent_of"
        and str(row.get("source_external_object_id")) == str(main_issue_number)
        and str(row.get("target_external_object_id")) == str(child_issue_number)
        for row in ((database or {}).get("relations") or [])
    )
    checks = {
        "repository_full_name": repo.get("full_name") == expected_repo,
        "repository_id": repo.get("id") == binding_repo.get("repository_id"),
        "discussion_imported": discussion_object is not None,
        "main_issue_imported": main_object is not None,
        "child_issue_imported": child_object is not None,
        "pull_request_imported": pr_object is not None,
        "sub_issue_identity": bool(
            main_issue_number is not None
            and child_issue_number is not None
            and main_issue_number == sub_issue_main_number
            and child_issue_number == sub_issue_child_number
        ),
        "native_relation": relation_ok,
        "verify_check": named_checks["verify"],
        "approve_check": named_checks["approve"],
        "approved_review_matches_head": review_ok,
        "provider_commit_matches_pr": provider_commit == pulled_sha,
        "review_author_exact": review_ok,
        "provider_digest": claimed_provider_digest == computed_provider_digest,
        "provider_digest_bound": bool(
            claimed_provider_digest
            and repo.get("full_name") == expected_repo
            and repo.get("id") == binding_repo.get("repository_id")
            and provider_commit == pulled_sha
            and named_checks["verify"]
            and named_checks["approve"]
            and review_ok
        ),
    }
    for key in ("provider_graph_identity", "native_sub_issue_relation", "actions_verify_and_approve", "approved_review_matches_head"):
        relevant = all(checks.values()) if key == "provider_graph_identity" else {
            "native_sub_issue_relation": checks["native_relation"] and checks["sub_issue_identity"],
            "actions_verify_and_approve": checks["verify_check"] and checks["approve_check"],
            "approved_review_matches_head": checks["approved_review_matches_head"] and checks["review_author_exact"] and checks["provider_commit_matches_pr"],
        }[key]
        add_row(rows, key, key.replace("_", " "), STATUS_PASS if relevant else STATUS_FAIL, "github-fixture.json + bootstrap.json + PostgreSQL relations", checks)
    return rows


def validate_provider_readback(provider: dict[str, Any] | None, readback: dict[str, Any] | None, run_id: str = "") -> list[dict[str, Any]]:
    if not provider or not readback:
        return [{
            "key": "provider_live_readback", "item": "fixture is independently bound to live GitHub readback",
            "status": STATUS_NOT_RUN, "evidence": "github-fixture.json or provider-readback.json missing",
            "detail": None, "required": True,
        }]
    claimed = str(readback.get("readback_sha256") or "")
    for_digest = copy.deepcopy(readback)
    for_digest.pop("readback_sha256", None)
    computed = hashlib.sha256(json.dumps(for_digest, sort_keys=True, separators=(",", ":")).encode()).hexdigest()
    main = provider.get("main_issue") or {}
    child = provider.get("child_issue") or {}
    pull = provider.get("pull_request") or {}
    discussion = provider.get("discussion") or {}
    sub = provider.get("sub_issue") or {}
    read_repo = readback.get("repository") or {}
    read_main = readback.get("main_issue") or {}
    read_child = readback.get("child_issue") or {}
    read_pull = readback.get("pull_request") or {}
    read_sub = readback.get("sub_issue") or {}
    read_checks = readback.get("check_runs") or []
    fixture_checks = provider.get("check_runs") or []
    read_reviews = readback.get("approved_reviews") or []
    fixture_reviews = provider.get("approved_reviews") or []
    checks = {
        "run_id": bool(run_id) and provider.get("run_id") == run_id and readback.get("run_id") == run_id,
        "provider_fixture_digest": readback.get("provider_fixture_sha256") == provider.get("provider_sha256"),
        "readback_digest": claimed == computed,
        "repository": read_repo.get("full_name") == "wyz541/Kshift-288-sandbox" and read_repo.get("id") == (provider.get("repository") or {}).get("id") and read_repo.get("private") is True,
        "discussion": bool(discussion.get("id")) and (readback.get("discussion") or {}).get("id") == discussion.get("id") and (readback.get("discussion") or {}).get("number") == discussion.get("number"),
        "main_issue": bool(main.get("node_id")) and read_main.get("number") == main.get("number") and read_main.get("node_id") == main.get("node_id"),
        "child_issue": bool(child.get("node_id")) and read_child.get("number") == child.get("number") and read_child.get("node_id") == child.get("node_id"),
        "sub_issue": bool(main.get("number")) and bool(child.get("number")) and (read_sub.get("issue") or {}).get("number") == main.get("number") and (read_sub.get("subIssue") or {}).get("number") == child.get("number"),
        "pull_request": read_pull.get("number") == pull.get("number") and read_pull.get("head_sha") == pull.get("head_sha"),
        "commit": readback.get("commit") == provider.get("commit") == pull.get("head_sha"),
        "checks": all(
            any(all(item.get(field) == fixture.get(field) for field in ("id", "name", "status", "conclusion", "head_sha")) for item in read_checks)
            for fixture in fixture_checks
        ),
        "reviews": all(
            any(all(item.get(field) == fixture.get(field) for field in ("id", "state", "commit_id", "user")) for item in read_reviews)
            for fixture in fixture_reviews
        ),
    }
    return [{
        "key": "provider_live_readback", "item": "fixture is independently bound to live GitHub readback",
        "status": STATUS_PASS if all(checks.values()) else STATUS_FAIL,
        "evidence": "provider-readback.json + github-fixture.json", "detail": checks, "required": True,
    }]


def validate_source_comments(
    provider: dict[str, Any] | None,
    database: dict[str, Any] | None,
    final: dict[str, Any] | None,
    source_docs: dict[str, Any] | None,
    bootstrap: dict[str, Any] | None,
    source_docs_webhook: dict[str, Any] | None = None,
    webhook_comment: dict[str, Any] | None = None,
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
    active_main_comment_ids = {
        str(row.get("external_comment_id"))
        for row in stored_rows
        if str(row.get("object_id")) == str((database or {}).get("main_issue_object_id"))
        and row.get("deleted_at") is None
    }
    source_ids = [str(value) for value in (source_row or {}).get("comment_external_ids") or []]
    source_identity_unique = len(source_ids) == len(set(source_ids))
    webhook_comment_id = str((webhook_comment or {}).get("id") or "")
    primary_expected_ids = active_main_comment_ids - ({webhook_comment_id} if webhook_comment_id else set())
    source_docs_ok = bool(
        source_row
        and source_row.get("comment_count", 0) >= 1
        and source_identity_unique
        and set(source_ids) == primary_expected_ids
        and source_row.get("comments_are_truncated") is False
        and source_row.get("page_count", 0) >= 2
    )
    webhook_source_row = next(
        (row for row in (source_docs_webhook or {}).get("sources", []) if str(row.get("object_id")) == str((database or {}).get("main_issue_object_id"))),
        None,
    )
    webhook_ids = [str(value) for value in (webhook_source_row or {}).get("comment_external_ids") or []]
    webhook_identity_unique = len(webhook_ids) == len(set(webhook_ids))
    webhook_refresh_ok = bool(
        webhook_source_row
        and webhook_source_row.get("comment_count", 0) >= 2
        and webhook_identity_unique
        and set(webhook_ids) == active_main_comment_ids
        and webhook_source_row.get("comments_are_truncated") is False
        and webhook_source_row.get("page_count", 0) >= 2
        and str((webhook_comment or {}).get("id")) in set(webhook_ids)
    )
    text_030 = rule_values(final, "TEXT-030")
    text_031 = rule_values(final, "TEXT-031")
    template_nodes = ((final or {}).get("template") or {}).get("nodes") or []
    ordinals = {str(node.get("node_id")): int(node.get("ordinal", 0)) for node in template_nodes}
    effective_node = str((final or {}).get("effective_node_id") or "")
    solution_ordinal = ordinals.get("solution_confirm")
    effective_ordinal = ordinals.get(effective_node)
    downstream_reached = bool(solution_ordinal and effective_ordinal and effective_ordinal >= solution_ordinal)

    def text_projection(values: list[Any]) -> bool:
        if not values:
            return False
        if downstream_reached:
            return all(value != RESULT["WAITING"] for value in values)
        return all(value == RESULT["WAITING"] for value in values)

    checks = {
        **comment_checks,
        **document_checks,
        "duplicate_active_comments": duplicate_ok,
        "source_reader_pages": source_docs_ok,
        "source_reader_identity_unique": source_identity_unique,
        "webhook_reconcile_refresh": webhook_refresh_ok,
        "webhook_reconcile_identity_unique": webhook_identity_unique,
        "TEXT-030": text_projection(text_030),
        "TEXT-031": text_projection(text_031),
    }
    add_row(
        rows,
        "source_reader_comment_persistence",
        "real comments persist and TEXT-030/031 project safely for the effective node",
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
    unspecified = unsafe_rule_codes(final)
    final_compliance_safe = snapshot_compliance_is_safe(final)
    add_row(rows, "unspecified_is_unsafe", "UNSPECIFIED, UNKNOWN and unknown rule/compliance values are unsafe", STATUS_PASS if not unspecified and final_compliance_safe else STATUS_FAIL, "final live snapshot", {"unsafe_rules": unspecified, "compliance": compliance_name(final.get("compliance", 0))})
    scenario_unspecified = {
        name: unsafe_rule_codes(snapshot)
        + (
            ["compliance=UNSPECIFIED"]
            if snapshot.get("compliance", RESULT["UNSPECIFIED"]) not in COMPLIANCE.values()
            or snapshot.get("compliance", RESULT["UNSPECIFIED"]) == COMPLIANCE["UNSPECIFIED"]
            else []
        )
        for name, snapshot in (("fail", fail_snapshot), ("stale", stale_snapshot), ("truncated", truncated_snapshot), ("cycle", cycle_snapshot), ("multi", multi_snapshot))
        if snapshot
    }
    scenario_unspecified = {name: values for name, values in scenario_unspecified.items() if values}
    add_row(rows, "fault_snapshots_have_no_unspecified", "fault snapshots contain no UNSPECIFIED or unknown results", STATUS_PASS if not scenario_unspecified else STATUS_FAIL, "fault snapshots", scenario_unspecified)

    def has_result(snapshot: dict[str, Any] | None, result: str) -> bool:
        return snapshot is not None and any(exact_rule_result(value) and value == RESULT[result] for _, _, value in rule_instances(snapshot))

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
        "fail": bool(fail_snapshot and has_result(fail_snapshot, "FAIL") and compliance_name(fail_snapshot.get("compliance", 0)) != "COMPLIANT"),
        "stale": bool(
            stale_snapshot
            and has_result(stale_snapshot, "STALE")
            and (
                any(row.get("freshness") != FRESHNESS_FRESH for row in (stale_snapshot.get("facts_sources") or []))
                or any(row.get("freshness") != FRESHNESS_FRESH for object_row in (stale_snapshot.get("graph", {}).get("objects") or []) for row in [object_row])
            )
        ),
        "truncated": (
            truncated_snapshot is not None
            and (
                any(bool(row.get("truncated")) for row in (truncated_snapshot.get("facts_sources") or []))
                or any(bool(row.get("is_truncated")) for row in ((truncated_snapshot.get("graph") or {}).get("objects") or []))
            )
            and compliance_name(truncated_snapshot.get("compliance", 0)) != "COMPLIANT"
            and str(truncated_snapshot.get("surface_state", "")).upper() not in {"PUSH", "PASS"}
        ),
        "cycle": bool(
            (cycle_snapshot or {}).get("graph", {}).get("quarantined")
            and any(
                int(row.get("reason_kind", 0)) == 6 or "cycle" in str(row.get("reason", "")).lower()
                for row in ((cycle_snapshot or {}).get("graph", {}).get("quarantined") or [])
            )
            and compliance_name((cycle_snapshot or {}).get("compliance", 0)) != "COMPLIANT"
        ),
        "multi": bool(
            (multi_snapshot or {}).get("graph", {}).get("quarantined")
            and any(
                int(row.get("reason_kind", 0)) == 2
                or "multiple" in str(row.get("reason", "")).lower()
                or "anchor" in str(row.get("reason", "")).lower()
                for row in ((multi_snapshot or {}).get("graph", {}).get("quarantined") or [])
            )
            and compliance_name((multi_snapshot or {}).get("compliance", 0)) != "COMPLIANT"
        ),
    }
    for scenario, passed in fault_checks.items():
        add_row(rows, f"fault_{scenario}_required", f"{scenario} fault snapshot is independently required", STATUS_PASS if passed else STATUS_FAIL, f"{scenario} live scenario snapshot", {"passed": passed})
    observed_results = set(scenario_results)
    unsafe = []
    for name, snapshot in (("final", final), ("fail", fail_snapshot), ("stale", stale_snapshot), ("truncated", truncated_snapshot), ("cycle", cycle_snapshot), ("multi", multi_snapshot)):
        if not snapshot:
            continue
        results = {result_name(value) for _, _, value in rule_instances(snapshot)}
        if (
            results.intersection({"UNKNOWN", "STALE", "UNSPECIFIED"})
            or unsafe_rule_codes(snapshot)
            or compliance_name(snapshot.get("compliance", 0)) == "UNSPECIFIED"
        ) and compliance_name(snapshot.get("compliance", 0)) == "COMPLIANT":
            unsafe.append(name)
    add_row(rows, "unknown_stale_not_compliant", "UNKNOWN/STALE/UNSPECIFIED never project as COMPLIANT", STATUS_PASS if not unsafe else STATUS_FAIL, "live scenario snapshots", {"unsafe": unsafe})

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
    return rows


def validate_final_binding_and_freshness(
    final: dict[str, Any] | None,
    provider: dict[str, Any] | None,
    bootstrap: dict[str, Any] | None,
    database: dict[str, Any] | None,
    mcp: dict[str, Any] | None,
    ax: dict[str, Any] | None,
) -> list[dict[str, Any]]:
    rows: list[dict[str, Any]] = []
    if not final or not provider or not bootstrap:
        add_row(rows, "final_project_anchor_binding", "final project/anchor independently bind to the fixture", STATUS_NOT_RUN, "final/provider/bootstrap missing")
        add_row(rows, "final_source_freshness", "final source freshness and truncation gate", STATUS_NOT_RUN, "final/provider/bootstrap missing")
        return rows

    objects = bootstrap.get("objects") or []
    project_id = str((bootstrap.get("project") or {}).get("id") or "")
    discussion = provider.get("discussion") or {}
    main = provider.get("main_issue") or {}
    child = provider.get("child_issue") or {}
    pull = provider.get("pull_request") or {}
    expected_objects = [
        ("discussion", 3, discussion.get("id")),
        ("main_issue", 2, main.get("number")),
        ("child_issue", 2, child.get("number")),
        ("pull_request", 4, pull.get("number")),
    ]
    expected_rows = [(label, kind, external_id, find_object(objects, kind, external_id)) for label, kind, external_id in expected_objects]
    anchor_row = expected_rows[0][3]
    graph_objects = {str(row.get("object_id")): row for row in ((final.get("graph") or {}).get("objects") or [])}
    mcp_project = (mcp or {}).get("project_id")
    mcp_anchor = (mcp or {}).get("anchor_object_id")
    ax_project = ((ax or {}).get("identity") or {}).get("project_id")
    ax_anchor = ((ax or {}).get("identity") or {}).get("anchor_object_id")
    binding_checks = {
        "bootstrap_project_id": bool(project_id),
        "fixture_discussion_external_id": bool(discussion.get("id")),
        "fixture_discussion_object": anchor_row is not None,
        "final_project_matches_bootstrap": str(final.get("project_id")) == project_id,
        "final_anchor_matches_fixture": bool(anchor_row) and str(final.get("anchor_object_id")) == str(anchor_row.get("object_id")),
        "mcp_project_matches_final": str(mcp_project) == str(final.get("project_id")),
        "mcp_anchor_matches_final": str(mcp_anchor) == str(final.get("anchor_object_id")),
        "ax_project_matches_final": str(ax_project) == str(final.get("project_id")),
        "ax_anchor_matches_final": str(ax_anchor) == str(final.get("anchor_object_id")),
        "all_expected_object_ids_present": all(
            object_row is not None and str(object_row.get("object_id")) in graph_objects
            for _, _, _, object_row in expected_rows
        ),
    }
    add_row(rows, "final_project_anchor_binding", "expected bootstrap project and fixture Discussion equal final/MCP/AX identities", STATUS_PASS if all(binding_checks.values()) else STATUS_FAIL, "bootstrap.json + github-fixture.json + final snapshot + MCP + AX", binding_checks)

    evaluated_at = final.get("evaluated_at")
    object_checks: dict[str, Any] = {}
    for label, kind, external_id, object_row in expected_rows:
        if not object_row:
            object_checks[label] = False
            continue
        object_id = str(object_row.get("object_id"))
        graph_object = graph_objects.get(object_id, {})
        object_checks[label] = bool(
            int(graph_object.get("kind", -1)) == kind
            and str(graph_object.get("external_object_id")) == str(external_id)
            and int(graph_object.get("freshness", 0)) == FRESHNESS_FRESH
            and int(graph_object.get("visibility", 0)) == VISIBILITY_VISIBLE
            and graph_object.get("is_truncated") is False
            and not graph_object.get("tombstoned_at")
            and within_budget(graph_object.get("last_synced_at"), evaluated_at)
        )
    facts_sources = final.get("facts_sources") or []
    binding_id = str((bootstrap.get("binding") or {}).get("binding_id") or "")
    source_checks = {
        "facts_sources_present": bool(facts_sources),
        "all_sources_fresh": bool(facts_sources) and all(int(row.get("freshness", 0)) == FRESHNESS_FRESH for row in facts_sources),
        "all_sources_untruncated": bool(facts_sources) and all(row.get("truncated") is False for row in facts_sources),
        "all_sources_within_budget": bool(facts_sources) and all(within_budget(row.get("last_success_at"), evaluated_at) for row in facts_sources),
        "expected_binding": bool(binding_id) and all(str(row.get("binding_id")) == binding_id for row in facts_sources),
        "graph_untruncated": (final.get("graph") or {}).get("truncated") is False,
        "no_compliant_with_freshness_failure": not (
            not all(object_checks.values())
            and compliance_name(final.get("compliance", 0)) == "COMPLIANT"
        ),
    }
    freshness_checks = {"objects": object_checks, **source_checks}
    add_row(rows, "final_source_freshness", "fresh, untruncated and identity-bound final graph/source evidence", STATUS_PASS if all(object_checks.values()) and all(source_checks.values()) else STATUS_FAIL, "final graph + facts_sources", freshness_checks)
    return rows


def validate_final_consistency(
    final: dict[str, Any] | None,
    consistency: dict[str, Any] | None,
    provider: dict[str, Any] | None,
    database: dict[str, Any] | None,
    preflight: dict[str, Any] | None,
    expected: dict[str, Any] | None,
    seed_local: dict[str, Any] | None = None,
) -> list[dict[str, Any]]:
    row_key = "expected_effect_final_consistency"
    if not final or not consistency or not provider or not expected:
        return [{
            "key": row_key,
            "item": "Expected Effect Baseline, E1/Activity, Actual/Expected and prerequisite consistency",
            "status": STATUS_NOT_RUN,
            "evidence": "final snapshot/workflow consistency/provider/preflight missing",
            "detail": None,
            "required": True,
        }]
    invariants = expected.get("product_invariants") or {}
    expected_checks = invariants.get("final_consistency_checks") or []
    contract = invariants.get("final_consistency_contract") or {}
    expected_final = invariants.get("expected_final_effect") or {}
    baseline_expected = contract.get("baseline") or {}
    baseline = consistency.get("baseline") or {}
    content = baseline.get("content") or {}
    baseline_evidence_ids = {str(value) for value in baseline.get("evidence_ids") or []}
    baseline_evidence_ids.update(str(value.get("evidence_id")) for value in consistency.get("baseline_evidence") or [])
    active_evidence_ids = {str(value.get("evidence_id")) for value in consistency.get("active_attempt_evidence") or []}
    required_baseline_evidence = {str(value) for value in baseline_expected.get("evidence_ids") or []}
    e1_id = str(baseline_expected.get("e1_evidence_id") or "")
    activity_id = str(baseline_expected.get("activity_evidence_id") or "")
    locked_checks = {
        "status_locked": baseline.get("status") == 2,
        "version_locked": int(baseline.get("version", 0)) == 1,
        "target_metrics": content.get("target_metrics") == baseline_expected.get("target_metrics"),
        "experience_boundaries": content.get("experience_boundaries") == baseline_expected.get("experience_boundaries"),
        "acceptance_criteria": content.get("acceptance_criteria") == baseline_expected.get("acceptance_criteria"),
        "required_evidence": required_baseline_evidence.issubset(baseline_evidence_ids),
        "discussion_bound": consistency.get("discussion_external_id") == (provider.get("discussion") or {}).get("id"),
    }
    attestations = consistency.get("attestations") or []
    attestation_checks = {
        "acceptance_gate": any(item.get("gate_key") == "acceptance-334" for item in attestations),
        "artifact_chain": any(
            item.get("gate_key") == "acceptance-334"
            and e1_id in (item.get("artifact_refs") or [])
            and activity_id in (item.get("artifact_refs") or [])
            for item in attestations
        ),
        "source_fact_chain": any(
            item.get("gate_key") == "acceptance-334"
            and any(
                int(fact.get("kind", 0)) == 2
                and str(fact.get("external_object_id")) == str((provider.get("main_issue") or {}).get("number"))
                and str(fact.get("binding_id")) == str(consistency.get("binding_id"))
                for fact in (item.get("source_facts") or [])
            )
            for item in attestations
        ),
    }

    graph = final.get("graph") or {}
    object_ids = {str(row.get("object_id")): row for row in graph.get("objects") or []}
    edges = graph.get("edges") or []
    relations = (database or {}).get("relations") or []
    discussion = provider.get("discussion") or {}
    main = provider.get("main_issue") or {}
    child = provider.get("child_issue") or {}
    pull = provider.get("pull_request") or {}
    bootstrap_objects = (consistency.get("objects") or {})
    def internal(kind: int, external: Any) -> str:
        return str((bootstrap_objects.get(f"{kind}:{external}") or ""))
    discussion_id = internal(3, discussion.get("id"))
    main_id = internal(2, main.get("number"))
    child_id = internal(2, child.get("number"))
    pr_id = internal(4, pull.get("number"))
    seed_source_version = str((seed_local or {}).get("main_issue_source_version") or "")
    attestation_checks.update({
        "exact_attempt": any(
            item.get("gate_key") == "acceptance-334"
            and int(item.get("stage", 0)) == 1
            and int(item.get("attempt", 0)) == 1
            and item.get("platform_key") == "macos"
            for item in attestations
        ),
        "same_attestation_chain": any(
            item.get("gate_key") == "acceptance-334"
            and int(item.get("stage", 0)) == 1
            and int(item.get("attempt", 0)) == 1
            and e1_id in (item.get("artifact_refs") or [])
            and activity_id in (item.get("artifact_refs") or [])
            and any(
                int(fact.get("kind", 0)) == 2
                and str(fact.get("external_object_id")) == str(main.get("number"))
                and str(fact.get("binding_id")) == str(consistency.get("binding_id"))
                and str(fact.get("source_version")) == seed_source_version
                for fact in (item.get("source_facts") or [])
            )
            for item in attestations
        ),
    })
    def has_edge(source: str, target: str, relation: str) -> bool:
        return bool(source and target) and any(
            str(edge.get("source_object_id")) == source
            and str(edge.get("target_object_id")) == target
            and edge.get("relation_kind") == relation
            for edge in edges
        )
    evidence_chain_checks = {
        "e1_declared": bool(e1_id and e1_id in baseline_evidence_ids),
        "activity_declared": bool(activity_id and activity_id in baseline_evidence_ids),
        "e1_in_baseline_evidence": e1_id in baseline_evidence_ids,
        "activity_in_active_attempt": activity_id in active_evidence_ids,
        "discussion_to_main": has_edge(discussion_id, main_id, "linked_issue"),
        "pr_to_child": has_edge(pr_id, child_id, "linked_issue"),
        "native_parent_to_child": any(
            row.get("authority") == "github_native"
            and row.get("relation_kind") == "parent_of"
            and str(row.get("source_external_object_id")) == str(main.get("number"))
            and str(row.get("target_external_object_id")) == str(child.get("number"))
            for row in relations
        ),
        "object_identity_bound": set(object_ids) >= {value for value in (discussion_id, main_id, child_id, pr_id) if value},
    }
    evidence_chain_checks.update(attestation_checks)

    checks = provider.get("check_runs") or []
    reviews = provider.get("approved_reviews") or []
    head = str(pull.get("head_sha") or "")
    actual_blockers = sorted(
        (str(row.get("node_id") or ""), str(row.get("rule_code") or ""))
        for row in final.get("blockers") or []
    )
    expected_blockers = sorted(
        (str(row.get("node_id") or ""), str(row.get("rule_code") or ""))
        for row in expected_final.get("blockers") or []
    )
    expected_compliance = str(expected_final.get("compliance") or "")
    actual_checks = {
        "compliance_matches_expected": compliance_name(final.get("compliance", 0)) == expected_compliance,
        "effective_node_matches_expected": str(final.get("effective_node_id") or "") == str(expected_final.get("effective_node_id") or ""),
        "blockers_match_expected": actual_blockers == expected_blockers,
        "compliance_safe": snapshot_compliance_is_safe(final),
        "no_unspecified_or_invalid_rules": not unsafe_rule_codes(final),
        "provider_head_matches_commit": str(provider.get("commit") or "") == head,
        "verify_success": any(row.get("name") == "verify" and row.get("status") == "completed" and row.get("conclusion") == "success" and row.get("head_sha") == head for row in checks),
        "approve_success": any(row.get("name") == "approve" and row.get("status") == "completed" and row.get("conclusion") == "success" and row.get("head_sha") == head for row in checks),
        "approved_review_at_head": any(row.get("state") == "APPROVED" and row.get("commit_id") == head and row.get("user") == "github-actions[bot]" for row in reviews),
        "expected_template": ((final.get("template") or {}).get("pin") or {}).get("key") == (invariants.get("template") or {}).get("key"),
        "expected_ruleset": (final.get("ruleset") or {}).get("key") == (invariants.get("ruleset") or {}).get("key"),
    }
    prerequisites = preflight.get("delivery_prerequisites") if preflight else None
    expected_prerequisites = {str(value) for value in expected.get("delivery_prerequisites") or []}
    prerequisite_checks = {
        "entries_present": bool(prerequisites),
        "exact_set": set((prerequisites or {}).keys()) == expected_prerequisites,
        "all_merged_and_ancestors": bool(prerequisites) and all(row.get("ancestor") is True and bool(row.get("merge_commit")) for row in prerequisites.values()),
    }
    known_checks = {
        "locked Expected Effect Baseline fields equal the final delivery evidence": locked_checks,
        "E1 evidence chain resolves to Activity chain": evidence_chain_checks,
        "Actual Effect equals locked Expected Effect including declared blockers": actual_checks,
        "delivery prerequisites chain is complete": prerequisite_checks,
    }
    consumed = all(str(check) in known_checks and all(known_checks[str(check)].values()) for check in expected_checks)
    complete_set = set(map(str, expected_checks)) == set(known_checks)
    detail = {
        "declared_checks": expected_checks,
        "consumed_checks": {name: checks for name, checks in known_checks.items()},
        "complete_set": complete_set,
    }
    return [{
        "key": row_key,
        "item": "Expected Effect Baseline, E1/Activity, Actual/Expected and prerequisite consistency",
        "status": STATUS_PASS if consumed and complete_set else STATUS_FAIL,
        "evidence": "workflow-consistency.json + final snapshot + provider + PostgreSQL + preflight",
        "detail": detail,
        "required": True,
    }]


def validate_default_app(default: dict[str, Any] | None, acceptance_ax: dict[str, Any] | None, acceptance_screenshots: dict[str, Any] | None, evidence: Path | None = None, run_id: str = "", final: dict[str, Any] | None = None, mcp: dict[str, Any] | None = None) -> list[dict[str, Any]]:
    if not default:
        return [{
            "key": "default_app_ux", "item": "default Debug App remains acceptance-hook-free", "status": STATUS_NOT_RUN,
            "evidence": "default-app-evidence.json missing", "detail": None, "required": True,
        }]
    ax = default.get("ax") or {}
    screenshot = default.get("screenshot") or {}
    accepted_regular = (acceptance_screenshots or {}).get("regular") or {}
    expected_size = accepted_regular.get("actual_ax_size") or {}
    actual_size = screenshot.get("actual_ax_size") or {}
    visible_texts = ax.get("visible_texts") or []
    output_name = Path(str(screenshot.get("output", ""))).name
    output = (evidence / output_name) if evidence and output_name else Path("")
    actual_digest = hashlib.sha256(output.read_bytes()).hexdigest() if output.is_file() else ""
    stable_tokens = (
        "统一交付工单流水线",
        "字段裁决矩阵",
        "重新检测",
        "关闭流水线",
        "有效阶段",
        "有效节点",
        "facts revision",
    )
    def stable_visible(values: Any) -> dict[str, bool]:
        text = "\n".join(str(value) for value in (values or [])).casefold()
        return {token: token.casefold() in text for token in stable_tokens}
    default_stable = stable_visible(visible_texts)
    acceptance_stable = stable_visible((acceptance_ax or {}).get("visible_texts"))
    default_scroll = ax.get("pipeline_scroll") or {}
    checks = {
        "run_id": bool(run_id) and default.get("run_id") == run_id,
        "same_launch_pid": bool(screenshot.get("pid")) and screenshot.get("pid") == ax.get("pid"),
        "acceptance_mode_unset": default.get("acceptance_mode_unset") is True,
        "default_mode": ax.get("mode") == "default",
        "demo_mode_zero": default.get("demo_mode") == 0,
        "ffi_enabled": default.get("use_ffi") == 1,
        "fixture_env_unset": default.get("pipeline_fixture_env_unset") is True,
        "default_identity_present": ax.get("identity_identifier") == "delivery-pipeline-identity",
        "acceptance_identity_absent": default.get("acceptance_identifier_present") is False,
        "default_audit_passed": ax.get("audit_passed") is True and not ax.get("issues"),
        "default_scroll_to_identity": default_scroll.get("bottom_changed") is True and default_scroll.get("bottom_after") == 1 and default_scroll.get("top_changed") is True and default_scroll.get("top_after") == 0,
        "default_stable_pipeline_visible": all(default_stable.values()),
        "acceptance_stable_pipeline_visible": all(acceptance_stable.values()),
        "technical_id_not_visible": not any("project_id=" in str(text) or "anchor_object_id=" in str(text) for text in visible_texts),
        "window_size_matches_acceptance": actual_size == expected_size,
        "png_present": bool(screenshot.get("png_width")) and bool(screenshot.get("png_height")),
        "png_hash": len(str(screenshot.get("sha256", ""))) == 64 and screenshot.get("sha256") == actual_digest,
        "ocr_visible": "统一交付工单流水线" in str(screenshot.get("ocr_text", "")).casefold() and "facts revision" in re.sub(r"\s+", " ", str(screenshot.get("ocr_text", "")).casefold()),
    }
    return [{
        "key": "default_app_ux", "item": "default Debug App remains acceptance-hook-free",
        "status": STATUS_PASS if all(checks.values()) else STATUS_FAIL,
        "evidence": "default AX + screenshot + SHA-256", "detail": checks, "required": True,
    }]


def validate_cleanup(
    cleanup: dict[str, Any] | None,
    ui_cleanup: dict[str, Any] | None,
) -> list[dict[str, Any]]:
    if not cleanup:
        rows = [{
            "key": "provider_cleanup", "item": "sandbox fixture cleanup and next-run readiness", "status": STATUS_NOT_RUN,
            "evidence": "provider-cleanup.json missing", "detail": None, "required": True,
        }]
    else:
        checks = {
        "main_issue_closed": cleanup.get("main_issue_state") == "CLOSED",
        "child_issue_closed": cleanup.get("child_issue_state") == "CLOSED",
        "pull_request_closed": cleanup.get("pull_request_state") == "CLOSED",
        "discussion_absent_or_closed": cleanup.get("discussion_absent_or_closed") is True,
        "branch_deleted": cleanup.get("branch_deleted") is True,
        "open_run_resources": cleanup.get("open_run_resources") == 0,
        "actions_restored": cleanup.get("actions_permissions_restored") is True,
        "next_run_unblocked": cleanup.get("next_run_unblocked") is True,
        "no_live_processes": cleanup.get("live_processes_remaining") == [],
        "parent_processes_terminated": cleanup.get("parent_processes_alive") == [],
        "cleanup_errors": cleanup.get("cleanup_errors") == [],
        }
        rows = [{
            "key": "provider_cleanup", "item": "sandbox fixture cleanup and next-run readiness",
            "status": STATUS_PASS if all(checks.values()) else STATUS_FAIL,
            "evidence": "provider cleanup API readback", "detail": {"checks": checks, "retained": cleanup.get("retained")}, "required": True,
        }]
    if not ui_cleanup:
        rows.append({
            "key": "ui_process_cleanup", "item": "acceptance and default GUI processes terminated",
            "status": STATUS_NOT_RUN, "evidence": "ui-process-cleanup.json missing",
            "detail": None, "required": True,
        })
    else:
        ui_checks = {
            "server_pid_present": bool(str(ui_cleanup.get("child_server_pid") or "").strip()),
            "acceptance_gui_pid_present": bool(str(ui_cleanup.get("acceptance_gui_pid") or "").strip()),
            "default_gui_pid_present": bool(str(ui_cleanup.get("default_gui_pid") or "").strip()),
            "swift_pid_present": bool(str(ui_cleanup.get("swift_test_pid") or "").strip()),
            "child_server_terminated": ui_cleanup.get("child_server_alive") is False,
            "acceptance_gui_terminated": ui_cleanup.get("acceptance_gui_alive") is False,
            "default_gui_terminated": ui_cleanup.get("default_gui_alive") is False,
            "swift_test_terminated": ui_cleanup.get("swift_test_alive") is False,
        }
        checked = {str(value) for value in (ui_cleanup.get("checked_pids") or []) if str(value)}
        ui_checks["all_pids_checked"] = {
            str(ui_cleanup.get("child_server_pid") or "").strip(),
            str(ui_cleanup.get("acceptance_gui_pid") or "").strip(),
            str(ui_cleanup.get("default_gui_pid") or "").strip(),
            str(ui_cleanup.get("swift_test_pid") or "").strip(),
        } <= checked
        rows.append({
            "key": "ui_process_cleanup", "item": "acceptance and default GUI processes terminated",
            "status": STATUS_PASS if all(ui_checks.values()) else STATUS_FAIL,
            "evidence": "ui-process-cleanup.json", "detail": ui_checks, "required": True,
        })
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
        pipeline_scroll = ax.get("pipeline_scroll") or {}
        scroll_ok = (
            pipeline_scroll.get("bottom_changed") is True
            and pipeline_scroll.get("bottom_after") == 1
            and pipeline_scroll.get("top_changed") is True
            and pipeline_scroll.get("top_after") == 0
        )
        ax_ok = (
            ax.get("mode") == "acceptance"
            and ax.get("audit_passed") is True
            and not ax.get("issues")
            and scroll_ok
            and ax.get("identity_identifier") == "delivery-pipeline-acceptance-identity"
            and bool(identity.get("result_version"))
            and bool(identity.get("project_id"))
            and bool(identity.get("anchor_object_id"))
            and (parse_uint64(identity.get("facts_revision")) or 0) > 0
        )
        add_row(rows, "macos_dynamic_ax", "actual macOS App dynamic AX and identity", STATUS_PASS if ax_ok else STATUS_FAIL, "pipeline-ax-live.json", {"issues": ax.get("issues", []), "identity": identity, "pipeline_scroll": pipeline_scroll, "pipeline_view_size": ax.get("pipeline_view_size")})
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
            actual_identity = parity.get("actual_app_identity") or {}
            parity_ok = parity_ok and actual_identity.get("result_version") == mcp.get("result_version") and parse_uint64(actual_identity.get("facts_revision")) == parse_uint64(mcp.get("facts_revision")) and parse_uint64(mcp.get("facts_revision")) is not None
        add_row(rows, "ui_mcp_same_snapshot", "actual App identity and MCP match", STATUS_PASS if parity_ok else STATUS_FAIL, "actual-App AX + MCP", {"checks": checks, "parity": parity})
    if not screenshots:
        add_row(rows, "macos_regular_and_narrow_screenshots", "macOS regular/narrow captures", STATUS_NOT_RUN, "screenshot manifest missing")
    else:
        checks: dict[str, Any] = {}
        targets = screenshots.get("targets") or {}
        target_checks = {
            "regular": targets.get("regular_outer_window") == {"width": 1280, "height": 800},
            "narrow": targets.get("narrow_outer_window") == {"width": 940, "height": 660},
            "narrow_sheet": targets.get("narrow_pipeline_sheet_min") == {"width": 860, "height": 580},
            "narrow_reason": bool(targets.get("narrow_reason")),
        }
        for name, target_width, target_height in (("regular", 1280, 800), ("narrow", 940, 660)):
            item = screenshots.get(name) or {}
            actual = item.get("actual_ax_size") or {}
            width = float(actual.get("width", 0))
            height = float(actual.get("height", 0))
            ocr_raw = str(item.get("ocr_text", ""))
            ocr = re.sub(r"\s+", " ", ocr_raw).strip().casefold()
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
                and "统一交付工单流水线" in ocr
                and "facts revision" in ocr
            )
        checks["targets"] = all(target_checks.values())
        pipeline_size = (ax or {}).get("pipeline_view_size") or {}
        pipeline_ok = float(pipeline_size.get("width", 0)) >= 860 and float(pipeline_size.get("height", 0)) >= 580
        checks["pipeline_sheet_minimum"] = pipeline_ok
        checks["pid_consistency"] = bool(
            ax
            and screenshots.get("regular", {}).get("pid") == ax.get("pid")
            and screenshots.get("narrow", {}).get("pid") == ax.get("pid")
        )
        add_row(rows, "macos_regular_and_narrow_screenshots", "actual regular/narrow AX sizes, PNG pixels, hash and OCR", STATUS_PASS if all(checks.values()) else STATUS_FAIL, "screenshots.json + pipeline-ax-live.json", checks)
    return rows


def validate_gui_launch_binding(
    evidence: Path,
    ax: dict[str, Any] | None,
    default_app: dict[str, Any] | None,
) -> list[dict[str, Any]]:
    acceptance = load(evidence / "gui-pid-acceptance.json") or {}
    default = load(evidence / "gui-pid-default.json") or {}
    default_ax = (default_app or {}).get("ax") or {}

    def valid(value: dict[str, Any], observed_ax: dict[str, Any]) -> bool:
        adopted = value.get("adopted_pid")
        source = value.get("source_pid")
        return bool(
            value.get("status") == "pass"
            and value.get("launch_method") == "open -n LaunchServices"
            and value.get("activation_bound") is True
            and value.get("activation_method") == "open -a LaunchServices"
            and isinstance(adopted, int)
            and not isinstance(adopted, bool)
            and isinstance(source, int)
            and not isinstance(source, bool)
            and adopted != source
            and value.get("observed_matching_pids") == [adopted]
            and observed_ax.get("pid") == adopted
            and str(value.get("command", "")).startswith(str(value.get("binary", "")))
        )

    checks = {
        "acceptance_launchservices": valid(acceptance, ax or {}),
        "default_launchservices": valid(default, default_ax),
    }
    return [{
        "key": "gui_launchservices_binding",
        "item": "Debug App launched through LaunchServices and bound to the observed AX PID",
        "status": STATUS_PASS if all(checks.values()) else STATUS_FAIL,
        "evidence": "gui-pid-acceptance.json + gui-pid-default.json + AX reports",
        "detail": checks,
        "required": True,
    }]


def validate_webhook(
    expectations: dict[str, Any] | None,
    summary: dict[str, Any] | None,
    expected_scope: dict[str, Any],
    run_id: str,
) -> list[dict[str, Any]]:
    rows: list[dict[str, Any]] = []
    if not expectations or not summary:
        add_row(rows, "repository_webhook_bridge_hmac_and_forwarding", "repository webhook HMAC and forwarding", STATUS_NOT_RUN, "webhook-expectations.json or webhook-summary.json missing")
        add_row(rows, "webhook_duplicate_stale_drop_reconcile", "duplicate/stale/drop/reconcile paths", STATUS_NOT_RUN, "webhook evidence missing")
        return rows

    expected_deliveries = expectations.get("deliveries") or {}
    actual_deliveries = summary.get("delivery_bindings") or {}
    required_names = {"source_a", "applied", "duplicate", "stale", "dropped", "invalid_hmac", "issue_comment", "discussion", "pull_request", "pull_request_review"}
    scope_required_events = {"issues", "issue_comment", "discussion", "pull_request", "pull_request_review"}
    expected_names = set(expected_deliveries)
    common_fields = (
        "delivery_id", "event", "issue_number", "action", "source_version", "repository_id",
        "installation_id", "forwarder_hmac_valid", "delivery_present",
    )
    delivery_checks: dict[str, Any] = {}
    for name, expected in sorted(expected_deliveries.items()):
        actual = actual_deliveries.get(name) or {}
        required = expected.get("required") is not False
        if name == "invalid_hmac":
            delivery_checks[name] = bool(
                actual.get("delivery_id") == expected.get("delivery_id")
                and actual.get("forwarder_hmac_valid") is False
                and actual.get("delivery_present") is False
                and actual.get("bridge_disposition") == "rejected"
                and actual.get("status") == 401
                and actual.get("bridge_audit_present") is False
                and actual.get("delivery_ledger_present") is False
            )
            continue
        fields_ok = all(actual.get(field) == expected.get(field) for field in common_fields)
        disposition_ok = (
            actual.get("bridge_disposition") == expected.get("expected_bridge_disposition")
        )
        if expected.get("expected_kshift_disposition") is None:
            disposition_ok = disposition_ok and actual.get("kshift_disposition") is None
        else:
            disposition_ok = disposition_ok and actual.get("kshift_disposition") == expected.get("expected_kshift_disposition")
        if expected.get("expected_http_status") is not None:
            disposition_ok = disposition_ok and actual.get("status") == expected.get("expected_http_status")
        if expected.get("delivery_present") is False:
            fields_ok = fields_ok and actual.get("delivery_present") is False
        delivery_checks[name] = fields_ok and disposition_ok if required or actual else not required
    checks = summary.get("checks") or {}
    expected_events = {
        item.get("event")
        for name, item in expected_deliveries.items()
        if item.get("required") is not False and name != "invalid_hmac"
    }
    event_types = set(summary.get("event_types") or [])
    reconcile_expected = expectations.get("reconcile") or {}
    reconcile_ok = bool(
        summary.get("run_id") == run_id
        and expectations.get("run_id") == run_id
        and summary.get("installation_identity_source") == "local-verified-app-config"
        and expectations.get("installation_identity_source") == "local-verified-app-config"
        and summary.get("reconcile_delivery_id") == reconcile_expected.get("delivery_id")
        and summary.get("source_version_before") == reconcile_expected.get("source_version_before")
        and summary.get("source_version_after") == reconcile_expected.get("source_version_after")
        and summary.get("actual_source_version_before") == reconcile_expected.get("source_version_before")
        and summary.get("actual_source_version_after") == reconcile_expected.get("source_version_after")
        and int(summary.get("projection_before_reconcile", -1)) >= 0
        and int(summary.get("projection_after_reconcile", -1)) > int(summary.get("projection_before_reconcile", -1))
        and int(summary.get("scan_generation_before", -1)) >= 0
        and int(summary.get("scan_generation_after", -1)) > int(summary.get("scan_generation_before", -1))
        and int((summary.get("reconcile_response") or {}).get("scan_generation", -1)) == int(summary.get("scan_generation_before", -1))
    )
    scope = expected_scope.get("repository_webhook_bridge") or {}
    scope_coverage = set(scope.get("coverage") or [])
    check_run_expected = expected_deliveries.get("check_run") or {}
    check_run_scope = (scope.get("check_run_delivery") or {}).get("classification")
    if check_run_expected.get("required") is True:
        check_run_scope_ok = check_run_scope == "required_limited" and "check_run" in scope_coverage
    else:
        check_run_scope_ok = check_run_scope == "limited_out_of_scope" and "check_run" not in scope_coverage
    scope_ok = bool(
        scope.get("classification") == "required_limited"
        and scope.get("approved_by") == "@wyz541"
        and scope.get("approved_at")
        and scope_required_events.issubset(scope_coverage)
        and check_run_scope_ok
    )
    expected_installations = {row.get("installation_id") for row in expected_deliveries.values() if row.get("installation_id") is not None}
    expected_repositories = {row.get("repository_id") for row in expected_deliveries.values() if row.get("repository_id") is not None}
    provenance_ok = bool(
        summary.get("bootstrap_installation_id")
        and summary.get("bootstrap_app_id")
        and summary.get("bootstrap_connection_id")
        and expected_installations == {summary.get("bootstrap_installation_id")}
        and expected_repositories == {summary.get("bootstrap_repository_id")}
    )
    expected_reconcile_ids = set(expectations.get("expected_reconcile_required_delivery_ids") or [])
    observed_reconcile_ids = set(summary.get("observed_reconcile_required_delivery_ids") or [])
    issue_comment_id = (expected_deliveries.get("issue_comment") or {}).get("delivery_id")
    reconcile_required_ok = bool(
        issue_comment_id
        and expected_reconcile_ids == observed_reconcile_ids
        and issue_comment_id in expected_reconcile_ids
    )
    checks_ok = set(checks) >= {
        "applied", "duplicate", "stale", "dropped", "invalid_hmac_rejected",
        "forwarder_hmac_valid", "reconcile_caught_up",
    } and all(checks.get(name) is True for name in (
        "applied", "duplicate", "stale", "dropped", "invalid_hmac_rejected",
        "forwarder_hmac_valid", "reconcile_caught_up",
    ))
    delivery_ok = bool(
        expected_names == required_names | {"check_run"}
        and required_names.issubset(expected_names)
        and all(delivery_checks.values())
    )
    events_ok = expected_events == event_types
    detail = {
        "scope": scope,
        "delivery_checks": delivery_checks,
        "expected_deliveries": expected_deliveries,
        "actual_deliveries": actual_deliveries,
        "expected_events": sorted(value for value in expected_events if value),
        "actual_events": sorted(event_types),
        "reconcile": reconcile_ok,
        "bootstrap_provenance": provenance_ok,
    }
    add_row(rows, "repository_webhook_bridge_hmac_and_forwarding", "repository webhook bridge has immutable per-delivery expectations", STATUS_PASS if scope_ok and checks_ok and delivery_ok and provenance_ok and reconcile_required_ok else STATUS_FAIL, "webhook-expectations.json + bridge audit + PostgreSQL", detail)
    add_row(rows, "webhook_duplicate_stale_drop_reconcile", "duplicate/stale/drop/reconcile bind to exact deliveries", STATUS_PASS if delivery_ok and events_ok and reconcile_ok else STATUS_FAIL, "per-delivery bridge + PostgreSQL evidence", detail)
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
        "provider-readback.json",
        "source-docs-after-tombstone.json",
        "source-docs-after-webhook.json",
        "snapshot-final-backend.json",
        "postgres-summary.json",
        "webhook-summary.json",
        "webhook-expectations.json",
        "expected-effect.sha256",
        "protected-files.sha256",
        "workflow-consistency.json",
        "seed-local.json",
        "provider-cleanup.json",
        "default-app-evidence.json",
        "default-pipeline.png",
        "pipeline-ax-default.json",
        "ui-process-cleanup.json",
        "pipeline-ax-live.json",
        "screenshots.json",
        "pipeline-regular.png",
        "pipeline-narrow.png",
        "ui-mcp-parity.json",
        "gui-preflight.json",
        "gui-pid-acceptance.json",
        "gui-pid-default.json",
        "run-ui-self-test.log",
        "server-polling.json",
        "rate-before-fixture.json",
        "rate-before-bootstrap-server.json",
        "rate-after-bootstrap.json",
        "rate-before-evidence-server.json",
        "rate-after-source-docs.json",
        "rate-after-webhook.json",
        "rate-before-ui.json",
        "rate-after-ui.json",
        "retry-logs/bootstrap.summary.json",
        "freshness-bootstrap.json",
        "freshness-final.json",
        "reconcile-final-freshness.json",
        "wait-freshness-self-test.log",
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


def validate_rate_and_polling(evidence: Path, webhook: dict[str, Any] | None) -> list[dict[str, Any]]:
    stages = (
        "before-fixture",
        "before-bootstrap-server",
        "after-bootstrap",
        "before-evidence-server",
        "after-source-docs",
        "after-webhook",
        "before-ui",
        "after-ui",
    )
    rate_checks: dict[str, Any] = {}
    installation_ids: set[int] = set()
    for stage in stages:
        path = evidence / f"rate-{stage}.json"
        value = load(path) or {}
        available = value.get("available") is True
        remaining = value.get("remaining")
        minimum = value.get("minimum_required")
        reset = value.get("reset")
        passed = (
            available
            and value.get("stage") == stage
            and isinstance(remaining, int)
            and not isinstance(remaining, bool)
            and isinstance(minimum, int)
            and not isinstance(minimum, bool)
            and remaining >= minimum
            and value.get("passed") is True
            and isinstance(reset, int)
            and not isinstance(reset, bool)
            and reset > 0
        )
        if isinstance(value.get("installation_id"), int) and not isinstance(value.get("installation_id"), bool):
            installation_ids.add(value["installation_id"])
        rate_checks[stage] = {
            "available": available,
            "remaining": remaining,
            "minimum": minimum,
            "passed": passed,
        }

    def integer(value: Any) -> int:
        return value if isinstance(value, int) and not isinstance(value, bool) else 0

    polling = load(evidence / "server-polling.json") or {}
    servers = polling.get("servers") or {}
    polling_checks = {
        stage: (
            integer((servers.get(stage) or {}).get("poll_interval_seconds")) >= 3600
            and integer((servers.get(stage) or {}).get("reconcile_interval_seconds")) >= 3600
        )
        for stage in ("bootstrap", "evidence", "ui")
    }
    reconcile_checks = {
        "explicit_reconcile_passed": (webhook or {}).get("checks", {}).get("reconcile_caught_up") is True,
        "reconcile_delivery_bound": bool((webhook or {}).get("reconcile_delivery_id")),
        "reconcile_request_observed": bool((webhook or {}).get("observed_reconcile_required_delivery_ids")),
        "source_version_advanced": (webhook or {}).get("actual_source_version_before")
        != (webhook or {}).get("actual_source_version_after"),
    }
    checks = {
        "all_rate_stages_passed": all(item["passed"] for item in rate_checks.values()),
        "single_installation_identity": len(installation_ids) == 1,
        "all_server_intervals_long": all(polling_checks.values()) and set(polling_checks) == {"bootstrap", "evidence", "ui"},
        "explicit_reconcile_path": all(reconcile_checks.values()),
    }
    return [{
        "key": "installation_rate_and_polling_policy",
        "item": "installation rate gate, long server intervals and explicit reconcile",
        "status": STATUS_PASS if all(checks.values()) else STATUS_FAIL,
        "evidence": "rate-*.json + server-polling.json + webhook-summary.json",
        "detail": {
            "checks": checks,
            "rates": rate_checks,
            "polling": polling_checks,
            "reconcile": reconcile_checks,
        },
        "required": True,
    }]


def validate_fixture_retries(evidence: Path) -> list[dict[str, Any]]:
    required_labels = {
        "bootstrap",
        "source-docs-primary",
        "source-docs-tombstone",
        "snapshot-base",
        "reconcile",
        "reconcile-final-freshness",
        "source-docs-after-webhook",
        "source-docs-fail",
        "snapshot-fail",
        "source-docs-restored",
        "snapshot-stale",
        "snapshot-truncated",
        "snapshot-cycle",
        "snapshot-multi",
        "snapshot-final-backend",
        "workflow-consistency",
    }
    root = evidence / "retry-logs"
    checks: dict[str, Any] = {}
    for label in sorted(required_labels):
        summary_path = root / f"{label}.summary.json"
        summary = load(summary_path) or {}
        attempts = summary.get("attempts") or []
        attempt_numbers = [item.get("attempt") for item in attempts]
        files_present = all(
            (root / str(item.get("stdout", ""))).is_file()
            and (root / str(item.get("stderr", ""))).is_file()
            and (root / str(item.get("exit_code_file", ""))).is_file()
            for item in attempts
        )
        checks[label] = bool(
            summary.get("status") == "success"
            and summary.get("success") is True
            and summary.get("label") == label
            and 1 <= len(attempts) <= 3
            and attempt_numbers == list(range(1, len(attempts) + 1))
            and all(isinstance(item.get("transient"), bool) for item in attempts)
            and files_present
        )
    return [{
        "key": "fixture_transient_retry_evidence",
        "item": "bounded retry evidence for idempotent fixture commands",
        "status": STATUS_PASS if all(checks.values()) else STATUS_FAIL,
        "evidence": "retry-logs/*.summary.json",
        "detail": checks,
        "required": True,
    }]


def validate_freshness_waits(evidence: Path) -> list[dict[str, Any]]:
    checks: dict[str, Any] = {}
    final_reconcile = load(evidence / "reconcile-final-freshness.json") or {}
    for label in ("bootstrap", "final"):
        value = load(evidence / f"freshness-{label}.json") or {}
        attempts = value.get("attempts") or []
        checks[label] = bool(
            value.get("label") == label
            and value.get("passed") is True
            and attempts
            and attempts[-1].get("passed") is True
            and attempts[-1].get("objects")
            and all(attempts[-1]["objects"].values())
        )
    checks["final_reconcile"] = bool(
        final_reconcile.get("binding_id")
        and int(final_reconcile.get("scan_generation", 0)) >= 0
        and final_reconcile.get("already_running") in {True, False}
    )
    return [{
        "key": "freshness_wait_evidence",
        "item": "bootstrap and final snapshots wait for all expected objects to be genuinely fresh",
        "status": STATUS_PASS if all(checks.values()) else STATUS_FAIL,
        "evidence": "freshness-bootstrap.json + freshness-final.json",
        "detail": checks,
        "required": True,
    }]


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
    parser.add_argument("--provider-readback", type=Path)
    parser.add_argument("--bootstrap", type=Path)
    parser.add_argument("--source-docs", type=Path)
    parser.add_argument("--source-docs-webhook", type=Path)
    parser.add_argument("--webhook-comment", type=Path)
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
    parser.add_argument("--default-app", type=Path)
    parser.add_argument("--webhook", type=Path)
    parser.add_argument("--webhook-expectations", type=Path)
    parser.add_argument("--postgres", type=Path)
    parser.add_argument("--workflow-consistency", type=Path)
    parser.add_argument("--seed-local", type=Path)
    parser.add_argument("--provider-cleanup", type=Path)
    parser.add_argument("--ui-process-cleanup", type=Path)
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
    provider_readback = load(args.provider_readback)
    bootstrap = load(args.bootstrap)
    final = load(args.final)
    mcp_raw = load(args.mcp)
    mcp = snapshot_from_mcp(mcp_raw)
    database = load(args.postgres)
    write_probe = load(args.write_probe)
    ax = load(args.ax)
    parity = load(args.parity)
    screenshots = load(args.screenshots)
    default_app = load(args.default_app)
    webhook = load(args.webhook)
    webhook_expectations = load(args.webhook_expectations)
    consistency = load(args.workflow_consistency)
    provider_cleanup = load(args.provider_cleanup)
    ui_process_cleanup = load(args.ui_process_cleanup)
    scope_expected = expected.get("acceptance_scope") or {}

    matrix.extend(validate_preflight(preflight, args.expected_main, expected, args.run_id))
    matrix.extend(validate_provider(provider, bootstrap, database))
    matrix.extend(validate_provider_readback(provider, provider_readback, args.run_id))
    matrix.extend(validate_source_comments(provider, database, final, load(args.source_docs), bootstrap, load(args.source_docs_webhook), load(args.webhook_comment)))
    matrix.extend(validate_final(final, load(args.fail_snapshot), load(args.stale), load(args.truncated), load(args.cycle), load(args.multi_snapshot), mcp, expected))
    matrix.extend(validate_final_binding_and_freshness(final, provider, bootstrap, database, mcp, ax))
    matrix.extend(validate_final_consistency(final, consistency, provider, database, preflight, expected, load(args.seed_local)))
    matrix.extend(validate_actual_app(ax, parity, screenshots, mcp, args.evidence))
    matrix.extend(validate_default_app(default_app, ax, screenshots, args.evidence, args.run_id, final, mcp))
    matrix.extend(validate_gui_launch_binding(args.evidence, ax, default_app))
    matrix.extend(validate_webhook(webhook_expectations, webhook, scope_expected, args.run_id))
    matrix.extend(validate_rate_and_polling(args.evidence, webhook))
    matrix.extend(validate_fixture_retries(args.evidence))
    matrix.extend(validate_freshness_waits(args.evidence))
    matrix.extend(validate_cleanup(provider_cleanup, ui_process_cleanup))
    matrix.extend(validate_no_write(database, write_probe))
    matrix.extend(validate_sha256(args.sha256))
    matrix.extend(validate_expected_digest(args.expected, args.expected_digest))
    scope_rows, out_of_scope = validate_scope(expected)
    matrix.extend(scope_rows)

    # Optional diagnostics do not become PASS values. They are required regression
    # evidence when provided and are otherwise explicit NOT_RUN failures.
    if args.orphan_unit and args.orphan_unit.exists():
        log = args.orphan_unit.read_text(encoding="utf-8")
        marker = "workflow::pipeline::tests::graph_cycle_and_orphan_are_isolated ... ok"
        passed = log.count(marker) == 1 and "0 failed" in log
        add_row(matrix, "orphan_unit_contract", "orphan isolation unit contract", STATUS_PASS if passed else STATUS_FAIL, "orphan unit log", {"exact_test_passes": log.count(marker)})
    else:
        add_row(matrix, "orphan_unit_contract", "orphan isolation unit contract", STATUS_NOT_RUN, "orphan unit log missing")

    if args.isolation and args.isolation.exists():
        isolation = load(args.isolation) or {}
        wrong_project_blocked = bool(
            isolation.get("wrong_project_blocked")
            or (
                isolation.get("wrong_project_exit") != 0
                and (
                    isolation.get("wrong_project_not_found") is True
                    or isolation.get("wrong_project_permission_denied") is True
                )
                and isolation.get("wrong_project_data_absent") is True
            )
        )
        isolation_ok = (
            isolation.get("permission_denied") is True
            and isolation.get("permission_data_absent") is True
            and wrong_project_blocked
        )
        add_row(matrix, "project_repository_isolation", "project/repository isolation", STATUS_PASS if isolation_ok else STATUS_FAIL, "isolation.json", isolation)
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
        "run_id": "run-1",
        "repository": {"full_name": "wyz541/Kshift-288-sandbox", "id": 1487824413},
        "discussion": {"id": "D1", "number": 7},
        "main_issue": {"number": 19, "node_id": "I_main"},
        "child_issue": {"number": 20, "node_id": "I_child"},
        "pull_request": {"number": 21, "head_sha": "abc"},
        "commit": "abc",
        "sub_issue": {"issue": {"number": 19}, "subIssue": {"number": 20}},
        "check_runs": [
            {"id": 1, "name": "verify", "status": "completed", "conclusion": "success", "head_sha": "abc"},
            {"id": 2, "name": "approve", "status": "completed", "conclusion": "success", "head_sha": "abc"},
        ],
        "approved_reviews": [{"id": 3, "state": "APPROVED", "commit_id": "abc", "user": "github-actions[bot]"}],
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
        "project": {"id": "project"},
        "binding": {"binding_id": "binding", "repository": {"repository_id": 1487824413, "full_name": "wyz541/Kshift-288-sandbox"}},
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
            {"external_comment_id": "7", "object_id": "main", "parent_external_comment_id": None, "deleted_at": None, "body_markdown": "webhook", "author_login": "wyz541", "source_url": "u7", "provider_position": 2, "fetched_at": "t", "is_truncated": False},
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
    bad_sub_issue = copy.deepcopy(provider)
    bad_sub_issue["sub_issue"]["subIssue"]["number"] = 999
    bad_sub_issue.pop("provider_sha256", None)
    bad_sub_issue["provider_sha256"] = hashlib.sha256(json.dumps(bad_sub_issue, sort_keys=True, separators=(",", ":")).encode()).hexdigest()
    assert any(row["key"] == "native_sub_issue_relation" and row["status"] == STATUS_FAIL for row in validate_provider(bad_sub_issue, bootstrap, database))
    readback = {
        "run_id": provider["run_id"] if "run_id" in provider else provider.get("run_id", ""),
        "provider_fixture_sha256": provider["provider_sha256"],
        "repository": {"full_name": "wyz541/Kshift-288-sandbox", "id": 1487824413, "private": True},
        "discussion": {"id": "D1", "number": 7},
        "main_issue": {"number": 19, "node_id": "I_main", "state": "open"},
        "child_issue": {"number": 20, "node_id": "I_child", "state": "open"},
        "sub_issue": {"issue": {"number": 19}, "subIssue": {"number": 20}},
        "pull_request": {"number": 21, "head_sha": "abc", "state": "open"},
        "commit": "abc",
        "check_runs": provider["check_runs"],
        "approved_reviews": [{"id": 3, "state": "APPROVED", "commit_id": "abc", "user": "github-actions[bot]"}],
    }
    readback["readback_sha256"] = hashlib.sha256(json.dumps(readback, sort_keys=True, separators=(",", ":")).encode()).hexdigest()
    assert validate_provider_readback(provider, readback, "run-1")[0]["status"] == STATUS_PASS
    compliant_unspecified = {"compliance": 1, "nodes": [{"rules": [{"rule_code": "FIELD-000", "result": 0}]}]}
    assert snapshot_compliance_is_safe(compliant_unspecified) is False
    compliant_unknown_number = {"compliance": 1, "nodes": [{"rules": [{"rule_code": "FIELD-999", "result": 99}]}]}
    assert snapshot_compliance_is_safe(compliant_unknown_number) is False
    duplicate_unspecified = {"compliance": 1, "nodes": [{"rules": [
        {"rule_code": "FIELD-000", "result": 0},
        {"rule_code": "FIELD-000", "result": 1},
    ]}]}
    assert snapshot_compliance_is_safe(duplicate_unspecified) is False
    malformed_result = {"compliance": 1, "nodes": [{"rules": [{"rule_code": "FIELD-001", "result": True}]}]}
    assert snapshot_compliance_is_safe(malformed_result) is False
    assert timestamp_seconds({"seconds": 10, "nanos": 500_000_000}) == 10.5
    assert timestamp_seconds({"seconds": True, "nanos": 0}) is None
    assert timestamp_seconds({"seconds": 1, "nanos": 1_000_000_000}) is None
    assert within_budget({"seconds": 100, "nanos": 0}, {"seconds": 1_000, "nanos": 0}, 900) is True
    assert within_budget({"seconds": 100, "nanos": 0}, {"seconds": 1_001, "nanos": 0}, 900) is False
    final = {
        "effective_node_id": "solution_confirm",
        "template": {"nodes": [{"node_id": "solution_confirm", "ordinal": 4}]},
        "nodes": [{"rules": [{"rule_code": "TEXT-030", "result": 1}, {"rule_code": "TEXT-031", "result": 1}]}],
    }
    source_docs = {"sources": [{"object_id": "main", "comment_count": 2, "comments_are_truncated": False, "page_count": 2, "comment_external_ids": ["1", "4"]}]}
    webhook_source_docs = {"sources": [{"object_id": "main", "comment_count": 3, "comments_are_truncated": False, "page_count": 3, "comment_external_ids": ["1", "4", "7"]}]}
    database["main_issue_object_id"] = "main"
    assert all(row["status"] == STATUS_PASS for row in validate_source_comments(provider, database, final, source_docs, bootstrap, webhook_source_docs, {"id": "7"}))
    duplicate_source_docs = {"sources": [{"object_id": "main", "comment_count": 3, "comments_are_truncated": False, "page_count": 2, "comment_external_ids": ["1", "1", "4"]}]}
    assert validate_source_comments(provider, database, final, duplicate_source_docs, bootstrap, duplicate_source_docs, {"id": "1"})[0]["status"] == STATUS_FAIL
    upstream_final = copy.deepcopy(final)
    upstream_final["effective_node_id"] = "requirements_intake"
    upstream_final["template"]["nodes"] = [{"node_id": "requirements_intake", "ordinal": 1}, {"node_id": "solution_confirm", "ordinal": 4}]
    upstream_final["nodes"][0]["rules"] = [{"rule_code": "TEXT-030", "result": 5}, {"rule_code": "TEXT-031", "result": 5}]
    assert all(row["status"] == STATUS_PASS for row in validate_source_comments(provider, database, upstream_final, source_docs, bootstrap, webhook_source_docs, {"id": "7"}))
    upstream_final["nodes"][0]["rules"][0]["result"] = 1
    assert validate_source_comments(provider, database, upstream_final, source_docs, bootstrap, webhook_source_docs, {"id": "7"})[0]["status"] == STATUS_FAIL
    assert all(row["status"] == STATUS_PASS for row in validate_no_write(database, {"rejected": True, "code": "failed_precondition"}))
    preflight = {
        "run_id": "run-1",
        "expected_main": FINAL_MAIN,
        "expected_branch": "issue/334-acceptance",
        "branch": "issue/334-acceptance",
        "origin_main": FINAL_MAIN,
        "head_is_descendant": True,
        "worktree_clean": True,
        "branch_diff_is_harness_only": True,
        "protected_files_match": True,
        "semantic_locks": {"acceptance_mode": True},
        "delivery_prerequisites": {str(number): {"ancestor": True} for number in (336, 337, 338, 339, 342)},
    }
    assert validate_preflight(preflight, FINAL_MAIN, {"delivery_prerequisites": [336, 337, 338, 339, 342]}, "run-1")[0]["status"] == STATUS_PASS
    consistency = {
        "binding_id": "binding",
        "discussion_external_id": "D1",
        "objects": {"3:D1": "discussion", "2:19": "main", "2:20": "child", "4:21": "pr"},
        "baseline": {
            "status": 2,
            "version": 1,
            "content": {
                "target_metrics": "docs/evidence/acceptance-334/expected-effect.json",
                "experience_boundaries": "macOS normal and narrow windows",
                "acceptance_criteria": "UI and MCP normalized snapshots share facts/template/ruleset/result identities",
            },
            "evidence_ids": ["baseline:acceptance-334", "ux:acceptance-334"],
        },
        "active_attempt_evidence": [
            {"evidence_id": "ux:acceptance-334"},
            {"evidence_id": "baseline:acceptance-334"},
        ],
        "attestations": [{
            "gate_key": "acceptance-334",
            "stage": 1,
            "attempt": 1,
            "platform_key": "macos",
            "artifact_refs": ["baseline:acceptance-334", "ux:acceptance-334"],
            "source_facts": [{"kind": 2, "external_object_id": "19", "source_version": "v1", "binding_id": "binding"}],
        }],
    }
    final_consistency_expected = {
        "delivery_prerequisites": [336, 337, 338, 339, 342],
        "product_invariants": {
            "template": {"key": "t"},
            "ruleset": {"key": "r"},
            "final_consistency_checks": [
                "locked Expected Effect Baseline fields equal the final delivery evidence",
                "E1 evidence chain resolves to Activity chain",
                "Actual Effect equals locked Expected Effect including declared blockers",
                "delivery prerequisites chain is complete",
            ],
            "final_consistency_contract": {"baseline": {
                "target_metrics": "docs/evidence/acceptance-334/expected-effect.json",
                "experience_boundaries": "macOS normal and narrow windows",
                "acceptance_criteria": "UI and MCP normalized snapshots share facts/template/ruleset/result identities",
                "evidence_ids": ["baseline:acceptance-334", "ux:acceptance-334"],
                "e1_evidence_id": "baseline:acceptance-334",
                "activity_evidence_id": "ux:acceptance-334",
            }},
            "expected_final_effect": {
                "compliance": "BLOCKED",
                "effective_node_id": "requirements_intake",
                "blockers": [{"node_id": "requirements_intake", "rule_code": "FIELD-001"}],
            },
        },
    }
    final_consistency_snapshot = {
        "compliance": 2,
        "effective_node_id": "requirements_intake",
        "blockers": [{"node_id": "requirements_intake", "rule_code": "FIELD-001"}],
        "template": {"pin": {"key": "t"}},
        "ruleset": {"key": "r"},
        "nodes": [{"rules": [{"rule_code": "FIELD-120", "result": 1, "evidence": [
            {"object_id": "workflow:baseline:acceptance-334", "external_object_id": "baseline:acceptance-334", "source_authority": 2},
            {"object_id": "workflow:ux:acceptance-334", "external_object_id": "ux:acceptance-334", "source_authority": 2},
        ]}]}],
        "graph": {
            "objects": [
                {"object_id": "discussion"},
                {"object_id": "main", "source_version": "v1"},
                {"object_id": "child"},
                {"object_id": "pr"},
            ],
            "edges": [
                {"source_object_id": "discussion", "target_object_id": "main", "relation_kind": "linked_issue"},
                {"source_object_id": "pr", "target_object_id": "child", "relation_kind": "linked_issue"},
            ],
        },
    }
    consistency_preflight = {"delivery_prerequisites": {str(number): {"ancestor": True, "merge_commit": "m"} for number in (336, 337, 338, 339, 342)}}
    assert validate_final_consistency(final_consistency_snapshot, consistency, provider, database, consistency_preflight, final_consistency_expected, {"main_issue_source_version": "v1"})[0]["status"] == STATUS_PASS
    unsafe_consistency_snapshot = copy.deepcopy(final_consistency_snapshot)
    unsafe_consistency_snapshot["nodes"][0]["rules"][0]["result"] = 0
    assert validate_final_consistency(unsafe_consistency_snapshot, consistency, provider, database, consistency_preflight, final_consistency_expected, {"main_issue_source_version": "v1"})[0]["status"] == STATUS_FAIL
    missing_attestation = copy.deepcopy(consistency)
    missing_attestation["attestations"] = []
    assert validate_final_consistency(final_consistency_snapshot, missing_attestation, provider, database, consistency_preflight, final_consistency_expected, {"main_issue_source_version": "v1"})[0]["status"] == STATUS_FAIL
    missing_activity_edge = copy.deepcopy(final_consistency_snapshot)
    missing_activity_edge["graph"]["edges"] = []
    assert validate_final_consistency(missing_activity_edge, consistency, provider, database, consistency_preflight, final_consistency_expected, {"main_issue_source_version": "v1"})[0]["status"] == STATUS_FAIL
    actual_effect_mismatch = copy.deepcopy(provider)
    actual_effect_mismatch["commit"] = "different-head"
    assert validate_final_consistency(final_consistency_snapshot, consistency, actual_effect_mismatch, database, consistency_preflight, final_consistency_expected, {"main_issue_source_version": "v1"})[0]["status"] == STATUS_FAIL
    identity = {
        "project_id": "p",
        "anchor_object_id": "a",
        "result_version": "sha256:" + "1" * 64,
        "facts_revision": 12_328_096_674_945_167_526,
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
        "facts_revision": 12_328_096_674_945_167_526,
        "ruleset": {"key": "r", "version": 1, "content_sha256": "sha256:" + "1" * 64},
        "template": {"pin": {"key": "t", "version": 1, "content_sha256": "sha256:" + "2" * 64}},
    }
    ax = {
        "pid": 7,
        "mode": "acceptance",
        "audit_passed": True,
        "issues": [],
        "identity_identifier": "delivery-pipeline-acceptance-identity",
        "identity": identity,
        "pipeline_scroll": {"bottom_before": 0, "bottom_after": 1, "bottom_changed": True, "top_before": 1, "top_after": 0, "top_changed": True},
        "pipeline_view_size": {"width": 860, "height": 580},
    }
    fresh_bootstrap = copy.deepcopy(bootstrap)
    fresh_bootstrap["project"] = {"id": "project"}
    fresh_final = {
        "project_id": "project",
        "anchor_object_id": "discussion",
        "evaluated_at": "2026-12-09T00:00:00Z",
        "compliance": 1,
        "facts_sources": [{"binding_id": "binding", "projection_revision": 4, "freshness": 2, "truncated": False, "last_success_at": "2026-12-09T00:00:00Z"}],
        "graph": {
            "truncated": False,
            "objects": [
                {"object_id": "discussion", "kind": 3, "external_object_id": "D1", "freshness": 2, "visibility": 1, "is_truncated": False, "last_synced_at": "2026-12-09T00:00:00Z"},
                {"object_id": "main", "kind": 2, "external_object_id": "19", "freshness": 2, "visibility": 1, "is_truncated": False, "last_synced_at": "2026-12-09T00:00:00Z"},
                {"object_id": "child", "kind": 2, "external_object_id": "20", "freshness": 2, "visibility": 1, "is_truncated": False, "last_synced_at": "2026-12-09T00:00:00Z"},
                {"object_id": "pr", "kind": 4, "external_object_id": "21", "freshness": 2, "visibility": 1, "is_truncated": False, "last_synced_at": "2026-12-09T00:00:00Z"},
            ],
        },
    }
    fresh_ax = {"identity": {"project_id": "project", "anchor_object_id": "discussion"}}
    fresh_mcp = {"project_id": "project", "anchor_object_id": "discussion"}
    assert all(row["status"] == STATUS_PASS for row in validate_final_binding_and_freshness(fresh_final, provider, fresh_bootstrap, {"relations": []}, fresh_mcp, fresh_ax))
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
        png(narrow, 940, 660)
        screenshots = {
            "regular": {"pid": 7, "actual_ax_size": {"width": 1280, "height": 800}, "png_width": 1280, "png_height": 800, "sha256": hashlib.sha256(regular.read_bytes()).hexdigest(), "ocr_text": "统一交付工单流水线 FACTS REVISION", "output": str(regular)},
            "narrow": {"pid": 7, "actual_ax_size": {"width": 940, "height": 660}, "png_width": 940, "png_height": 660, "sha256": hashlib.sha256(narrow.read_bytes()).hexdigest(), "ocr_text": "统一交付工单流水线 FACTS REVISION", "output": str(narrow)},
            "targets": {
                "regular_outer_window": {"width": 1280, "height": 800},
                "narrow_outer_window": {"width": 940, "height": 660},
                "narrow_pipeline_sheet_min": {"width": 860, "height": 580},
                "narrow_reason": "test",
            },
        }
        ax_rows = validate_actual_app(ax, parity, screenshots, mcp, root)
        assert all(row["status"] == STATUS_PASS for row in ax_rows)
    def expectation(delivery_id, event, issue_number, action, source_version, bridge, kshift, *, hmac=True, present=True, required=True, status=None):
        row = {
            "delivery_id": delivery_id,
            "event": event,
            "issue_number": issue_number,
            "action": action,
            "source_version": source_version,
            "repository_id": 2,
            "installation_id": 1,
            "forwarder_hmac_valid": hmac,
            "delivery_present": present,
            "expected_bridge_disposition": bridge,
            "expected_kshift_disposition": kshift,
            "required": required,
        }
        if status is not None:
            row["expected_http_status"] = status
        return row
    expectations = {
        "run_id": "run-1",
        "installation_identity_source": "local-verified-app-config",
        "deliveries": {
            "source_a": expectation("a0", "issues", 19, "edited", "v0", "held_for_ordering_test", None, present=False),
            "applied": expectation("a", "issues", 19, "edited", "v1", "accepted_by_kshift", "applied"),
            "duplicate": expectation("d", "issues", 19, "edited", "v1", "accepted_by_kshift", "duplicate"),
            "stale": expectation("s", "issues", 19, "edited", "v0", "accepted_by_kshift", "stale"),
            "dropped": expectation("x", "issues", 19, "edited", "v2", "dropped_for_reconcile_test", None, present=False),
            "invalid_hmac": expectation("i", "issues", 19, "edited", "v1", "rejected", None, hmac=False, present=False, status=401),
            "issue_comment": expectation("c", "issue_comment", 19, "created", "v1", "accepted_by_kshift", "reconcile_required"),
            "discussion": expectation("q", "discussion", 19, "edited", "v1", "accepted_by_kshift", "applied"),
            "pull_request": expectation("p", "pull_request", 21, "edited", "v1", "accepted_by_kshift", "applied"),
            "pull_request_review": expectation("r", "pull_request_review", 21, "submitted", "v1", "accepted_by_kshift", "applied"),
            "check_run": expectation("k", "check_run", 21, "completed", "v1", "limited_out_of_scope", None, present=False, required=False),
        },
        "reconcile": {"delivery_id": "x", "source_version_before": "v1", "source_version_after": "v2"},
        "expected_reconcile_required_delivery_ids": ["c"],
    }
    expectations["deliveries"]["source_a"]["installation_id"] = None
    expectations["deliveries"]["dropped"]["installation_id"] = None
    expectations["deliveries"]["check_run"]["installation_id"] = None
    def actual(expected):
        row = {
            **{key: expected[key] for key in ("delivery_id", "event", "issue_number", "action", "source_version", "repository_id", "installation_id", "forwarder_hmac_valid", "delivery_present")},
            "bridge_disposition": expected["expected_bridge_disposition"],
            "kshift_disposition": expected["expected_kshift_disposition"],
            "status": expected.get("expected_http_status", 200),
        }
        if expected.get("expected_bridge_disposition") == "rejected":
            row.update({"bridge_audit_present": False, "delivery_ledger_present": False})
        return row
    webhook = {
        "run_id": "run-1",
        "installation_identity_source": "local-verified-app-config",
        "event_types": ["discussion", "issue_comment", "issues", "pull_request", "pull_request_review"],
        "delivery_bindings": {name: actual(row) for name, row in expectations["deliveries"].items()},
        "checks": {name: True for name in ("applied", "duplicate", "stale", "dropped", "invalid_hmac_rejected", "forwarder_hmac_valid", "reconcile_caught_up")},
        "reconcile_delivery_id": "x",
        "source_version_before": "v1",
        "source_version_after": "v2",
        "actual_source_version_before": "v1",
        "actual_source_version_after": "v2",
        "projection_before_reconcile": 4,
        "projection_after_reconcile": 5,
        "scan_generation_before": 2,
        "scan_generation_after": 3,
        "reconcile_response": {"binding_id": "binding", "scan_generation": 2},
        "observed_reconcile_required_delivery_ids": ["c"],
        "bootstrap_installation_id": 1,
        "bootstrap_app_id": 9,
        "bootstrap_connection_id": "connection",
        "bootstrap_repository_id": 2,
    }
    scope = {"repository_webhook_bridge": {"classification": "required_limited", "coverage": ["issues", "issue_comment", "pull_request", "discussion", "pull_request_review"], "check_run_delivery": {"classification": "limited_out_of_scope"}, "approved_by": "@wyz541", "approved_at": "2026-12-09"}}
    assert all(row["status"] == STATUS_PASS for row in validate_webhook(expectations, webhook, scope, "run-1"))
    with tempfile.TemporaryDirectory() as directory:
        root = Path(directory)
        for stage in (
            "before-fixture",
            "before-bootstrap-server",
            "after-bootstrap",
            "before-evidence-server",
            "after-source-docs",
            "after-webhook",
            "before-ui",
            "after-ui",
        ):
            (root / f"rate-{stage}.json").write_text(
                json.dumps({
                    "stage": stage,
                    "available": True,
                    "passed": True,
                    "installation_id": 1,
                    "remaining": 4000,
                    "minimum_required": 1000,
                    "reset": 1796766704,
                }),
                encoding="utf-8",
            )
        polling = {
            "servers": {
                stage: {"poll_interval_seconds": 3600, "reconcile_interval_seconds": 3600}
                for stage in ("bootstrap", "evidence", "ui")
            }
        }
        (root / "server-polling.json").write_text(json.dumps(polling), encoding="utf-8")
        assert validate_rate_and_polling(root, webhook)[0]["status"] == STATUS_PASS
        polling["servers"]["ui"]["poll_interval_seconds"] = 5
        (root / "server-polling.json").write_text(json.dumps(polling), encoding="utf-8")
        assert validate_rate_and_polling(root, webhook)[0]["status"] == STATUS_FAIL
    expected_scope = {"acceptance_scope": {"mode": "macos", "out_of_scope": {"ios": {"reason": "r", "approved_by": "@wyz541", "approved_at": "2026-12-09"}}}}
    assert validate_scope(expected_scope)[0][0]["status"] == STATUS_PASS
    assert parse_uint64(UINT64_MAX) == UINT64_MAX
    assert parse_uint64(UINT64_MAX + 1) is None
    assert parse_uint64(True) is None
    print("validate.py self-test: PASS")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
