#!/usr/bin/env python3
"""Verify GUI/R3/MCP checkpoints against explicit natural-date and version expectations."""

from contextlib import contextmanager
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


class ArchivedMCP:
    def __init__(self, path):
        self.rows = iter(json.loads(line) for line in path.read_text(encoding="utf-8").splitlines())
        process = next(self.rows)
        require(process.get("process") == "kshift-mcp" and process.get("role") == "r3", "not a captured MCP process")
        request, response = next(self.rows)["request"], next(self.rows)["response"]
        require(request["method"] == "initialize" and response["id"] == request["id"]
                and response["result"]["serverInfo"]["name"] == "kshift-mcp", "MCP initialization is missing")
        require(next(self.rows)["request"]["method"] == "notifications/initialized", "MCP ready notification missing")

    def tool(self, name, arguments):
        request, response = next(self.rows)["request"], next(self.rows)["response"]
        require(request["method"] == "tools/call" and request["params"] == dict(name=name, arguments=arguments)
                and request["id"] == response["id"] and response["result"]["isError"] is False,
                f"unexpected captured MCP call for {name}")
        return response["result"]["structuredContent"]


@contextmanager
def archive_mcp(out):
    rpc = ArchivedMCP(out / "mcp-r3.jsonl")
    yield rpc
    require(next(rpc.rows, None) is None, "archived MCP bookends must account for all calls")


def verify_checkpoint(binary, fixture, out):
    stage = out.name
    gui_alternation = "control" in fixture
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
    if gui_alternation:
        child.update(status="todo", version=1 + (step >= 3))
    affected = [root, child]
    expected = list(affected)
    if gui_alternation:
        control = dict(id=fixture["control"], title="D Ordinary control",
                       starts_on=fixture["control_date"], due_on=fixture["control_date"],
                       status="done" if step in (2, 3) else "todo",
                       version=1 + (step >= 2) + (step >= 4))
        expected.append(control)
        if stage in ("between", "after"):
            receipt = read(out / "gui.json")
            require(receipt["post_command"] == receipt["refreshed"]
                    == dict(project_id=project, revision=revision, tasks=[control]),
                    "ordinary GUI did not commit and refresh the control task")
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
        require(sorted(x["task_id"] for x in linked) == sorted(x["id"] for x in affected),
                "linked reschedule history is not one row per affected task")
    if stage in ("single", "linked"):
        gui = read(out / "gui.json")
        committed_tasks = affected if stage == "linked" else [root]
        require((gui["project_id"], gui["revision"], gui["operation"]) == (project, revision, stage)
                and sorted(gui["tasks"], key=lambda x: x["id"]) == sorted(committed_tasks, key=lambda x: x["id"]),
                "GUI receipt did not contain exactly the affected tasks and committed revision")
    if stage == "linked":
        events = [json.loads(line) for line in (out / "watch.jsonl").read_text().splitlines()]
        require(events[0]["revision"] == revision - 1 and events[0]["project_id"] == project
                and any(x["event"] == "reconnecting" for x in events[1:-1]), "watch did not disconnect")
        replay = events[-1]
        require(replay["event"] == "change" and replay["project_id"] == project
                and replay["revision"] == revision and replay["command_id"] == gui["command_id"]
                and sorted(replay["upserted_task_ids"]) == sorted(x["id"] for x in affected),
                "watch failed to replay the single atomic linked commit")
    if stage == "between":
        stale = value["stale"]
        keys = ["ordinary_stale_revision", "ordinary_stale_entity"]
        if not gui_alternation:
            keys.append("linked_stale_preview")
        require(stale["revision"] == revision and {row["case"]: row["code"] for row in stale["rejected"]}
                == dict.fromkeys(keys, "conflict"),
                "all three stale requests must be rejected without a new revision")
    prediction = value["prediction"]
    by_id = {p["task_id"]: p["outcome"] for p in prediction["predictions"]}
    finish = date.fromisoformat(prediction["as_of_date"]) + timedelta(days=2)
    require(prediction["source_revision"] == revision and by_id[fixture["root"]]["basis"] == {"kind": "as_of_date"}
            and by_id[fixture["root"]]["earliest_finish"] == str(finish)
            and by_id[fixture["root"]]["predicted_delay_days"] == (finish - date.fromisoformat(root["due_on"])).days,
            "prediction did not use the three-day inclusive planned duration")
    require(by_id[fixture["unknown"]]["reason"] == "invalid_plan_dates", "missing dates should stay unknown")
    endpoint = archive_mcp(out) if binary is None else mcp(binary, out, "r3", os.environ["KSHIFT_TOKEN"])
    with endpoint as rpc:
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
    if "control" in read(scratch / "r3-fixture.json"):
        expected["dark"].add("ios-r3-unknown-visible")
    if (scratch / "stale/competing.json").is_file():
        expected["stale"] = {"ios-r3-prediction", "ios-r3-linked-preview", "ios-r3-stale-ax", "ios-r3-stale-conflict"}
    for step, names in expected.items():
        directory = scratch / step / "attachments"
        archived = not directory.is_dir()
        manifest = scratch / step / "attachments-manifest.json" if archived else directory / "manifest.json"
        attachments = [x for suite in read(manifest) for x in suite["attachments"]]
        files = {}
        for item in attachments:
            if item["isAssociatedWithFailure"]:
                continue
            label = item["suggestedHumanReadableName"].split("_", 1)[0]
            source = Path(item["exportedFileName"])
            require(source.name == str(source), f"{step}: invalid attachment path")
            files[label] = scratch / step / (label + source.suffix) if archived else directory / source
        require(len(attachments) == len(files) and files.keys() == names, f"{step}: missing/extra evidence")
        for name, path in files.items():
            if name.endswith("-ax"):
                label = "项目或预览已变化。请刷新后重新预览并确认。" if step == "stale" else "预计延期"
                require(label in path.read_text(encoding="utf-8"), f"{step}: missing AX text {label}")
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
    child = fixture["child"]
    require(committed[f"plan-depth-gantt-task-{child}"]["AXValue"] == "延期 1 天"
            and committed[f"plan-depth-prediction-{child}"]["AXValue"].startswith("预计延期 "),
            "missing separate factual delay and estimate for the affected child")
    if "control" in fixture:
        for phase in ("before", "preview", "committed"):
            screenshot(linked / f"macos-r3-light-{phase}.png")
        for phase in ("dark", "large"):
            screenshot(scratch / phase / "macos-r3-predictions.png")
    print("macOS AX verified (two affected tasks: factual delay and estimate; unknown; preview)")


def verify_gui_stale(scratch):
    fixture = read(scratch / "r3-fixture.json")
    ios = (scratch / "stale/competing.json").is_file()
    before = read(scratch / ("stale/competing.json" if ios else "between/checkpoint.json"))
    after = read(scratch / "stale/checkpoint.json")
    receipt = read(scratch / "stale/gui.json")
    require(receipt["code"] == "conflict" and receipt["preview_revision"] + 1
            == receipt["refreshed_revision"] == before["revision"], "GUI did not refresh stale preview")
    for field in ("project_id", "revision", "plain", "audit", "plan"):
        require(before[field] == after[field], f"stale GUI confirmation changed {field}")
    if ios:
        verify_observations(scratch)
        prior = read(scratch / "after/checkpoint.json")
        control = fixture["control"]
        before_tasks = {x["id"]: projection(x) for x in before["plain"]}
        prior_tasks = {x["id"]: projection(x) for x in prior["plain"]}
        require(before["revision"] == prior["revision"] + 1 and before["competing"]["revision"] == before["revision"]
                and before_tasks.pop(control) == dict(prior_tasks.pop(control), status="done", version=4)
                and before_tasks == prior_tasks, "competing write was not isolated to the fixture control task")
    else:
        conflict = read(scratch / "stale/macos-r3-conflict-ax.json")
        require(any(row.get("AXValue") == "项目或预览已变化。请刷新后重新预览并确认。" for row in conflict),
                "GUI did not present the refreshed stale-preview conflict")
    print(f"{'iOS' if ios else 'macOS'} GUI confirmed a stale preview, observed conflict and refreshed; snapshots and audit unchanged")


def verify_outbox(scratch):
    value = read(scratch / "outbox.json")
    fixture = read(scratch / "r3-fixture.json")
    seed = fixture["revision"]
    require([value[x] for x in ("stale_audit", "stale_result", "stale_outbox")] == [0, 0, 0],
            "stale preview left durable partial writes")
    competing_path = scratch / "stale/competing.json"
    count = seed + (5 if competing_path.is_file() else 4)
    require([x["revision"] for x in value["outbox"]] == list(range(1, count + 1)), "outbox revision gap/extra commit")
    if competing_path.is_file():
        require(value["outbox"][-1] == read(competing_path)["competing"], "competing write is missing from outbox")
    for stage, offset in (("between", 2), ("after", 4)):
        if "control" in fixture:
            receipt = read(scratch / stage / "gui.json")
            ordinary = dict(command_id=receipt["command_id"], revision=receipt["post_command"]["revision"])
        else:
            ordinary = read(scratch / stage / "checkpoint.json")["ordinary"]
        require(value["outbox"][seed + offset - 1] == ordinary, "ordinary commit does not match outbox")
    print("Stale commands left no result/audit/outbox; outbox revisions are continuous")


if __name__ == "__main__":
    if sys.argv[1] == "--archive":
        directory = Path(sys.argv[2])
        for platform in ("macos", "ios"):
            out = directory / platform
            fixture = read(out / "r3-fixture.json")
            for stage in STAGES:
                verify_checkpoint(None, fixture, out / stage)
            verify_outbox(out)
            if platform == "macos":
                verify_macos_observations(out)
                if (out / "stale/gui.json").exists():
                    verify_gui_stale(out)
            else:
                if (out / "stale/competing.json").exists():
                    verify_gui_stale(out)
                else:
                    verify_observations(out)
    elif sys.argv[1] == "--observations":
        verify_observations(Path(sys.argv[2]))
    elif sys.argv[1] == "--macos-observations":
        verify_macos_observations(Path(sys.argv[2]))
    elif sys.argv[1] == "--gui-stale":
        verify_gui_stale(Path(sys.argv[2]))
    elif sys.argv[1] == "--outbox":
        verify_outbox(Path(sys.argv[2]))
    else:
        verify_checkpoint(sys.argv[1], read(Path(sys.argv[2])), Path(sys.argv[3]))
