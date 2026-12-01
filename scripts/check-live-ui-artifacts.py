#!/usr/bin/env python3
"""Fail closed on missing live UI screenshots and mismatched accessibility evidence."""

import argparse
import hashlib
import json
from pathlib import Path
import re
import struct
import sys


def require(condition, message):
    if not condition:
        raise ValueError(message)


def screenshot(path):
    data = path.read_bytes()
    require(data.startswith(b"\x89PNG\r\n\x1a\n\x00\x00\x00\rIHDR")
            and data.endswith(b"\x00\x00\x00\x00IEND\xaeB`\x82") and len(data) > 45,
            f"{path}: incomplete or invalid PNG")
    width, height = struct.unpack_from(">II", data, 16)
    require(width > 0 and height > 0, f"{path}: invalid screenshot dimensions")
    return {"file": path.name, "width": width, "height": height,
            "sha256": hashlib.sha256(data).hexdigest()}


def verify_macos(out, task):
    shots = [screenshot(out / f"macos-{kind}.png")
             for kind in ("before", "after", "dark", "large-text")]
    task_id = f"task-{task['id']}"
    for phase, status in (("before", "待处理"), ("after", "已完成")):
        path = out / f"macos-{phase}-ax.json"
        rows = json.loads(path.read_text(encoding="utf-8"))
        require(any(row.get("AXIdentifier") == task_id and row.get("AXRole") == "AXGroup"
                    and row.get("AXDescription", "").startswith(f"{task['title']}，{status}")
                    for row in rows), f"{path}: missing {task_id} ({status})")
        require(any(row.get("AXIdentifier") == f"toggle-{task_id}" and row.get("AXRole") == "AXButton"
                    for row in rows), f"{path}: missing task status action")
    return shots


def verify_ios(out, task):
    directory = out / "attachments"
    manifest = json.loads((directory / "manifest.json").read_text(encoding="utf-8"))
    expected = {"ios-mcp-before": ".png", "ios-mcp-after": ".png", "ios-mcp-ax": ".txt"}
    matches = [attachment for suite in manifest
               if suite["testIdentifier"] == "KshiftIOSUITests/testLiveMCPGuiWrite()"
               for attachment in suite["attachments"]]
    require(len(matches) == len(expected), f"Expected exactly 3 iOS live UI attachments, got {len(matches)}")
    paths = {}
    for item in matches:
        name = item["suggestedHumanReadableName"]
        key = next((label for label, suffix in expected.items()
                    if re.fullmatch(re.escape(label) + r"_\d+_[\w-]+" + re.escape(suffix), name)), None)
        require(key is not None and key not in paths and item["isAssociatedWithFailure"] is False,
                f"Missing, duplicate, or failed live UI evidence: {name}")
        filename = Path(item["exportedFileName"])
        require(filename.name == str(filename) and filename.suffix == expected[key],
                f"Unexpected exported attachment path: {filename}")
        paths[key] = directory / filename
    require(paths.keys() == expected.keys() and len(set(paths.values())) == len(expected),
            "iOS evidence must contain three distinct files")
    shots = [screenshot(paths[key]) for key in ("ios-mcp-before", "ios-mcp-after")]
    # The XCTest also checks this card via the accessibility API. Tie the saved
    # tree to the task returned in the genuine GUI receipt (not just any card).
    tree = paths["ios-mcp-ax"].read_text(encoding="utf-8").splitlines()
    require(any(f"identifier: 'task-{task['id']}'" in line
                and f"label: '{task['title']}，待处理" in line and f"版本 {task['version']}" in line
                for line in tree), "iOS AX attachment is missing the created task, status or version")
    require(any("identifier: 'daily-task-count'" in line and "label: '当日任务 4'" in line
                for line in tree), "iOS AX attachment is missing the expected post-write count")
    return shots


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("platform", choices=("macos", "ios"))
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    try:
        tasks = json.loads((args.output / "gui.json").read_text(encoding="utf-8"))["post_command"]["tasks"]
        require(len(tasks) == 1, "GUI receipt must identify exactly one task for this baseline")
        verify = {"macos": verify_macos, "ios": verify_ios}[args.platform]
        shots = verify(args.output, tasks[0])
    except (OSError, ValueError, KeyError, TypeError) as error:
        sys.exit(f"{args.platform} live UI evidence failed: {error}")
    print(json.dumps({"result": "passed", "platform": args.platform, "task_id": tasks[0]["id"],
                      "screenshots": shots, "accessibility": "task matched"}, indent=2))


if __name__ == "__main__":
    main()
