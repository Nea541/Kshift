#!/usr/bin/env python3
"""Compare the actual macOS App AX identity with the MCP pipeline snapshot."""

from __future__ import annotations

import json
import pathlib
import sys
from typing import Any

UINT64_MAX = (1 << 64) - 1


def load_mcp(path: pathlib.Path) -> dict[str, Any]:
    lines = [line for line in path.read_text(encoding="utf-8").splitlines() if line.strip()]
    if not lines:
        raise SystemExit("MCP returned no JSON-RPC response")
    response = json.loads(lines[-1])
    if response.get("error") or response.get("result", {}).get("isError"):
        raise SystemExit(f"MCP pipeline call failed: {response}")
    try:
        return response["result"]["structuredContent"]["snapshot"]
    except (KeyError, TypeError) as error:
        raise SystemExit(f"MCP structuredContent.snapshot missing: {error}") from error


def short_hash(value: Any) -> str:
    if isinstance(value, str):
        return value.removeprefix("sha256:")[:8]
    if isinstance(value, list):
        if not all(isinstance(byte, int) and not isinstance(byte, bool) and 0 <= byte <= 255 for byte in value):
            return ""
        return bytes(value).hex()[:8]
    return ""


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


def facts_revision_equal(left: Any, right: Any) -> bool:
    parsed_left = parse_uint64(left)
    parsed_right = parse_uint64(right)
    return parsed_left is not None and parsed_left == parsed_right


def compare(app_report: dict[str, Any], mcp: dict[str, Any]) -> dict[str, Any]:
    identity = app_report.get("identity") or {}
    template = (mcp.get("template") or {}).get("pin") or {}
    ruleset = mcp.get("ruleset") or {}
    checks = {
        "app_audit_passed": app_report.get("audit_passed") is True,
        "project_id": identity.get("project_id") == mcp.get("project_id"),
        "anchor_object_id": identity.get("anchor_object_id") == mcp.get("anchor_object_id"),
        "facts_revision": facts_revision_equal(identity.get("facts_revision"), mcp.get("facts_revision")),
        "result_version": identity.get("result_version") == mcp.get("result_version"),
        "ruleset_key": identity.get("ruleset_key") == ruleset.get("key"),
        "ruleset_version": identity.get("ruleset_version") == ruleset.get("version"),
        "ruleset_hash": identity.get("ruleset_hash") == short_hash(ruleset.get("content_sha256")),
        "template_key": identity.get("template_key") == template.get("key"),
        "template_version": identity.get("template_version") == template.get("version"),
        "template_hash": identity.get("template_hash") == short_hash(template.get("content_sha256")),
    }
    return {
        "status": "PASS" if all(checks.values()) else "FAIL",
        "same": all(checks.values()),
        "checks": checks,
        "actual_app_identity": identity,
        "mcp": {
            "project_id": mcp.get("project_id"),
            "anchor_object_id": mcp.get("anchor_object_id"),
            "facts_revision": mcp.get("facts_revision"),
            "result_version": mcp.get("result_version"),
            "ruleset": ruleset,
            "template_pin": template,
        },
    }


def main() -> int:
    if "--self-test" in sys.argv:
        for facts_revision in (5, 12_328_096_674_945_167_526, UINT64_MAX):
            identity = {
                "project_id": "p",
                "anchor_object_id": "a",
                "facts_revision": facts_revision,
                "result_version": "sha256:" + "1" * 64,
                "ruleset_key": "r",
                "ruleset_version": 1,
                "ruleset_hash": "11111111",
                "template_key": "t",
                "template_version": 1,
                "template_hash": "22222222",
            }
            app = {"audit_passed": True, "identity": identity}
            mcp = {
                "project_id": "p",
                "anchor_object_id": "a",
                "facts_revision": facts_revision,
                "result_version": "sha256:" + "1" * 64,
                "ruleset": {"key": "r", "version": 1, "content_sha256": "sha256:" + "1" * 64},
                "template": {"pin": {"key": "t", "version": 1, "content_sha256": "sha256:" + "2" * 64}},
            }
            if compare(app, mcp)["status"] != "PASS":
                print("compare_pipeline_ui_mcp_parity.py self-test: FAIL", file=sys.stderr)
                return 1

        byte_identity = {
            "project_id": "p",
            "anchor_object_id": "a",
            "facts_revision": 12_328_096_674_945_167_526,
            "result_version": "sha256:" + "1" * 64,
            "ruleset_key": "r",
            "ruleset_version": 1,
            "ruleset_hash": "a051b7c4",
            "template_key": "t",
            "template_version": 1,
            "template_hash": "685d6612",
        }
        byte_app = {"audit_passed": True, "identity": byte_identity}
        byte_mcp = {
            "project_id": "p",
            "anchor_object_id": "a",
            "facts_revision": 12_328_096_674_945_167_526,
            "result_version": "sha256:" + "1" * 64,
            "ruleset": {"key": "r", "version": 1, "content_sha256": [160, 81, 183, 196] + [0] * 28},
            "template": {"pin": {"key": "t", "version": 1, "content_sha256": [104, 93, 102, 18] + [0] * 28}},
        }
        if compare(byte_app, byte_mcp)["status"] != "PASS":
            print("compare_pipeline_ui_mcp_parity.py byte-array self-test: FAIL", file=sys.stderr)
            return 1
        if short_hash([160, 81, 300, 196]) != "" or short_hash([160, True, 183, 196]) != "":
            print("compare_pipeline_ui_mcp_parity.py byte-array bounds self-test: FAIL", file=sys.stderr)
            return 1
        if parse_uint64(UINT64_MAX + 1) is not None or parse_uint64(-1) is not None or parse_uint64(True) is not None:
            print("compare_pipeline_ui_mcp_parity.py uint64 boundary self-test: FAIL", file=sys.stderr)
            return 1
        print("compare_pipeline_ui_mcp_parity.py self-test: PASS")
        return 0
    if len(sys.argv) != 4:
        print("usage: compare_pipeline_ui_mcp_parity.py <app-ax.json> <mcp.json> <report.json>", file=sys.stderr)
        return 2
    app_path, mcp_path, report_path = map(pathlib.Path, sys.argv[1:])
    report = compare(json.loads(app_path.read_text(encoding="utf-8")), load_mcp(mcp_path))
    report_path.write_text(json.dumps(report, ensure_ascii=False, indent=2, sort_keys=True) + "\n", encoding="utf-8")
    print(json.dumps(report, ensure_ascii=False, indent=2, sort_keys=True))
    return 0 if report["status"] == "PASS" else 1


if __name__ == "__main__":
    raise SystemExit(main())
