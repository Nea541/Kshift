#!/usr/bin/env python3
import json
import pathlib
import sys

ui_path, mcp_path, report_path = map(pathlib.Path, sys.argv[1:])
ui = json.loads(ui_path.read_text())["snapshot"]
lines = [line for line in mcp_path.read_text().splitlines() if line.strip()]
if not lines:
    raise SystemExit("MCP returned no JSON-RPC response")
response = json.loads(lines[-1])
if response.get("error") or response.get("result", {}).get("isError"):
    raise SystemExit(f"MCP pipeline call failed: {response}")
mcp = response["result"]["structuredContent"]["snapshot"]

def normalize(value):
    if isinstance(value, dict):
        return {
            key: normalize(item)
            for key, item in sorted(value.items())
            if key != "evaluated_at" and item is not None
        }
    if isinstance(value, list):
        return [normalize(item) for item in value]
    return value

ui = normalize(ui)
mcp = normalize(mcp)
if ui != mcp:
    raise SystemExit("MCP structuredContent snapshot differs from the UI Swift FFI snapshot")
report_path.write_text(json.dumps({
    "status": "PASS",
    "project_id": ui["project_id"],
    "anchor_object_id": ui["anchor_object_id"],
    "facts_revision": ui["facts_revision"],
    "template_pin": ui["template"]["pin"],
    "ruleset_pin": ui["ruleset"],
    "result_version": ui["result_version"],
    "result_sha256": ui["result_sha256"],
}, ensure_ascii=False, indent=2, sort_keys=True) + "\n")
