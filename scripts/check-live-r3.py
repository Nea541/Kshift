#!/usr/bin/env python3
"""Verify GUI/R3/MCP checkpoints against explicit natural-date and version expectations."""

from datetime import date, timedelta
import json
import os
from pathlib import Path
import runpy
import sys

HERE = Path(__file__).resolve().parent
mcp = runpy.run_path(str(HERE / "check-live-mcp.py"))["mcp"]
screenshot = runpy.run_path(str(HERE / "check-live-ui-artifacts.py"))["screenshot"]


def require(condition, description):
    if not condition:
        raise ValueError(description)


def read(path):
    return json.loads(path.read_text(encoding="utf-8"))


STAGES = {
    "seed": (0, 0, 0, 1, 1, "todo", 0),
    "single": (1, 1, 0, 2, 1, "todo", 1),
    "between": (2, 1, 0, 2, 2, "blocked", 1),
    "linked": (3, 2, 1, 3, 3, "blocked", 3),
    "after": (4, 2, 1, 3, 4, "in_progress", 3),
}
FIELDS = ("id", "title", "starts_on", "due_on", "status", "version")


def projection(row):
    return {field: row[field] for field in FIELDS}


def verify_checkpoint(binary, fixture, out):
    stage = out.name
    step, root_shift, child_shift, root_version, child_version, child_status, history = STAGES[stage]
    project = fixture["project_id"]
    revision = fixture["revision"] + step
    value = read(out / "checkpoint.json")
    require(value["revision"] == value["plan"]["project"]["revision"] == revision,
            "plain and R3 snapshots must identify the expected revision")
    require(value["project_id"] == value["plan"]["project"]["id"] == project, "wrong project")

    def row(role, title, shift, status, version):
        return dict(id=fixture[role], title=title, status=status, version=version,
                    starts_on=str(date.fromisoformat(fixture["starts_on"]) + timedelta(days=shift)),
                    due_on=str(date.fromisoformat(fixture["due_on"]) + timedelta(days=shift)))

    root = row("root", "A Root", root_shift, "todo", root_version)
    child = row("child", "B Child", child_shift, child_status, child_version)
    expected = [root, child]
    for rows in (value["plain"], value["plan"]["tasks"]):
        by_id = {row["id"]: projection(row) for row in rows}
        require([by_id[x["id"]] for x in expected] == expected, "R3/ordinary task facts split")
    reschedules = value["plan"]["reschedules"]
    require(len(reschedules) == history, "wrong number of retained reschedules")
    if step:
        first = [x for x in reschedules if x["revision"] == fixture["revision"] + 1]
        require(len(first) == 1 and first[0]["task_id"] == root["id"], "single reschedule affected descendants")
    if step >= 3:
        linked = [x for x in reschedules if x["revision"] == fixture["revision"] + 3]
        require(sorted(x["task_id"] for x in linked) == sorted(x["id"] for x in expected),
                "linked reschedule history is not one row per affected task")
    if stage in ("single", "linked"):
        gui = read(out / "gui.json")
        affected = expected if stage == "linked" else [root]
        require((gui["project_id"], gui["revision"], gui["operation"]) == (project, revision, stage)
                and sorted(gui["tasks"], key=lambda x: x["id"]) == sorted(affected, key=lambda x: x["id"]),
                "GUI receipt did not contain exactly the affected tasks and committed revision")
    if stage == "linked":
        events = [json.loads(line) for line in (out / "watch.jsonl").read_text().splitlines()]
        require(events[0]["revision"] == revision - 1 and events[0]["project_id"] == project
                and any(x["event"] == "reconnecting" for x in events[1:-1]), "watch did not disconnect")
        replay = events[-1]
        require(replay["event"] == "change" and replay["project_id"] == project
                and replay["revision"] == revision and replay["command_id"] == gui["command_id"]
                and sorted(replay["upserted_task_ids"]) == sorted(x["id"] for x in expected),
                "watch failed to replay the single atomic linked commit")
    if stage == "between":
        stale = value["stale"]
        require(stale["revision"] == revision and {row["case"]: row["code"] for row in stale["rejected"]}
                == dict.fromkeys(("linked_stale_preview", "ordinary_stale_revision", "ordinary_stale_entity"), "conflict"),
                "all three stale requests must be rejected without a new revision")
    prediction = value["prediction"]
    by_id = {p["task_id"]: p["outcome"] for p in prediction["predictions"]}
    finish = date.fromisoformat(prediction["as_of_date"]) + timedelta(days=2)
    require(prediction["source_revision"] == revision and by_id[fixture["root"]]["basis"] == {"kind": "as_of_date"}
            and by_id[fixture["root"]]["earliest_finish"] == str(finish)
            and by_id[fixture["root"]]["predicted_delay_days"] == (finish - date.fromisoformat(root["due_on"])).days,
            "prediction did not use the three-day inclusive planned duration")
    require(by_id[fixture["unknown"]]["reason"] == "invalid_plan_dates", "missing dates should stay unknown")
    with mcp(binary, out, "r3", os.environ["KSHIFT_TOKEN"]) as rpc:
        project_arg = {"project_id": project}
        for phase in ("before", "after"):
            overview = rpc.tool("get_project_overview", project_arg)
            require(overview["project"]["id"] == project and overview["revision"] == revision,
                    f"MCP {phase} bookend revision mismatch")
            if phase == "before":
                for task in expected:
                    require(projection(rpc.tool("get_task", project_arg | {"task_id": task["id"]})) == task,
                            f"MCP facts mismatch for {task['id']}")
    print(json.dumps({"result": "passed", "stage": stage, "revision": revision,
                      "affected_fixture_tasks": expected}, indent=2))


def verify_observations(scratch):
    expected = {
        "single": {"ios-r3-prediction", "ios-r3-single-committed", "ios-r3-single-ax"},
        "linked": {"ios-r3-prediction", "ios-r3-linked-preview", "ios-r3-linked-committed", "ios-r3-linked-ax"},
        "dark": {"ios-r3-prediction", "ios-r3-observe-ax"},
        "xxxl": {"ios-r3-prediction", "ios-r3-observe-ax"},
    }
    for step, names in expected.items():
        directory = scratch / step / "attachments"
        attachments = [x for suite in read(directory / "manifest.json") for x in suite["attachments"]]
        files = {x["suggestedHumanReadableName"].split("_", 1)[0]: directory / x["exportedFileName"]
                 for x in attachments if not x["isAssociatedWithFailure"]}
        require(len(attachments) == len(files) and files.keys() == names, f"{step}: missing/extra evidence")
        for name, path in files.items():
            if name.endswith("-ax"):
                require("预计延期" in path.read_text(encoding="utf-8"), f"{step}: missing prediction AX text")
            else:
                screenshot(path)
    print("iOS attachments verified (single, linked, dark, XXXL)")


def verify_macos_observations(scratch):
    fixture = read(scratch / "r3-fixture.json")
    root = fixture["root"]
    unknown = fixture["unknown"]
    linked = scratch / "linked"
    preview = read(linked / "macos-r3-preview-ax.json")
    require(any(row.get("AXValue") == "确认联动改期：2 个任务" for row in preview)
            and any(row.get("AXValue") == "下界按当前完整计划工期计算，不是剩余工时估算。" for row in preview),
            "missing two-task preview or full-duration explanation")
    committed = {row["AXIdentifier"]: row for row in read(linked / "macos-r3-committed-ax.json")
                 if "AXIdentifier" in row}
    require(committed[f"plan-depth-gantt-task-{root}"]["AXValue"] == "延期 2 天"
            and committed[f"plan-depth-prediction-{root}"]["AXValue"].startswith("预计延期 ")
            and committed[f"plan-depth-prediction-{unknown}"]["AXValue"] == "预计延期未知：缺少可信的计划起止日期",
            "missing separate factual delay, estimate or unknown task AX labels")
    print("macOS AX verified (preview, factual delay, estimate, unknown)")


def verify_outbox(scratch):
    value = read(scratch / "outbox.json")
    seed = read(scratch / "r3-fixture.json")["revision"]
    require([value[x] for x in ("stale_audit", "stale_result", "stale_outbox")] == [0, 0, 0],
            "stale preview left durable partial writes")
    require([x["revision"] for x in value["outbox"]] == list(range(1, seed + 5)), "outbox revision gap/extra commit")
    for stage, offset in (("between", 2), ("after", 4)):
        ordinary = read(scratch / stage / "checkpoint.json")["ordinary"]
        require(value["outbox"][seed + offset - 1] == ordinary, "ordinary commit does not match outbox")
    print("Stale commands left no result/audit/outbox; outbox revisions are continuous")


if __name__ == "__main__":
    if sys.argv[1] == "--observations":
        verify_observations(Path(sys.argv[2]))
    elif sys.argv[1] == "--macos-observations":
        verify_macos_observations(Path(sys.argv[2]))
    elif sys.argv[1] == "--outbox":
        verify_outbox(Path(sys.argv[2]))
    else:
        verify_checkpoint(sys.argv[1], read(Path(sys.argv[2])), Path(sys.argv[3]))
