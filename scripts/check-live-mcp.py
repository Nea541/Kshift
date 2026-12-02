#!/usr/bin/env python3
"""Check a GUI receipt against an independent Kshift stdio process and watch replay."""

import argparse
import contextlib
import json
import os
from pathlib import Path
import selectors
import subprocess
import time


READ_TOOLS = {"list_projects", "get_project_overview", "search_tasks", "get_task", "get_mind_map"}
WRITE_TOOLS = (
    "create_project", "add_project_member", "create_task", "update_task",
    "delete_task", "batch_update_tasks", "set_task_status",
)
TASK_FIELDS = ("id", "title", "starts_on", "due_on", "status", "version")


def require(condition, message):
    if not condition:
        raise ValueError(message)


class Rpc:
    def __init__(self):
        self.id = 0

    def call(self, method, params=None):
        self.id += 1
        self.send({"jsonrpc": "2.0", "id": self.id, "method": method, "params": params or {}})
        reply = self.receive(method)
        require(reply.get("jsonrpc") == "2.0" and reply.get("id") == self.id and "result" in reply,
                f"{method}: unexpected reply: {reply}")
        return reply["result"]

    def tool(self, name, arguments=None, error=None):
        result = self.call("tools/call", {"name": name, "arguments": arguments or {}})
        require(result["isError"] is (error is not None), f"{name}: unexpected result: {result}")
        payload = result["structuredContent"]
        if error is not None:
            require(payload["error"]["code"] == error, f"{name}: expected {error}, got {payload}")
        return payload


class Stdio(Rpc):
    def __init__(self, process, trace):
        super().__init__()
        self.process = process
        self.trace = trace
        self.pending = b""

    def send(self, request):
        self.trace.write(json.dumps({"request": request}) + "\n")
        self.trace.flush()
        self.process.stdin.write(json.dumps(request).encode() + b"\n")
        self.process.stdin.flush()

    def receive(self, method):
        deadline = time.monotonic() + 20
        with selectors.DefaultSelector() as selector:
            selector.register(self.process.stdout, selectors.EVENT_READ)
            while b"\n" not in self.pending:
                require(selector.select(max(0, deadline - time.monotonic())), f"{method}: no response")
                data = os.read(self.process.stdout.fileno(), 65536)
                require(data, f"{method}: MCP stdout closed")
                self.pending += data
                require(len(self.pending) <= 2_000_000, f"{method}: response exceeded fixture budget")
        raw_line, self.pending = self.pending.split(b"\n", 1)
        reply = json.loads(raw_line)
        self.trace.write(json.dumps({"response": reply}, ensure_ascii=False) + "\n")
        self.trace.flush()
        return reply


def initialize(rpc):
    result = rpc.call("initialize", {"protocolVersion": "2025-06-18", "capabilities": {},
                                    "clientInfo": {"name": "live-ui-e2e", "version": "1"}})
    require(result["serverInfo"]["name"] == "kshift-mcp", "unexpected stdio server")
    rpc.send({"jsonrpc": "2.0", "method": "notifications/initialized"})


@contextlib.contextmanager
def mcp(binary, out, role, token):
    env = os.environ.copy()
    env.pop("KSHIFT_E2E_OUTSIDER_TOKEN", None)
    env.update(KSHIFT_TOKEN=token, KSHIFT_MCP_DEADLINE_SECS="10")
    with (out / f"mcp-{role}.stderr").open("wb") as stderr, \
            (out / f"mcp-{role}.jsonl").open("w", encoding="utf-8") as trace:
        with subprocess.Popen([binary], env=env, stdin=subprocess.PIPE,
                              stdout=subprocess.PIPE, stderr=stderr) as process:
            try:
                rpc = Stdio(process, trace)
                trace.write(json.dumps({"process": "kshift-mcp", "pid": process.pid, "role": role}) + "\n")
                initialize(rpc)
                yield rpc
                process.stdin.close()
                require(process.wait(timeout=5) == 0, "MCP failed on EOF")
            finally:
                if process.poll() is None:
                    process.kill()


def verify(args, open_mcp=None):
    out = args.output
    if open_mcp is None:
        def open_mcp(role):
            token = "KSHIFT_TOKEN" if role == "member" else "KSHIFT_E2E_OUTSIDER_TOKEN"
            return mcp(args.binary, out, role, os.environ[token])
    fixture = json.loads(args.fixture.read_text(encoding="utf-8"))
    receipt = json.loads((out / "gui.json").read_text(encoding="utf-8"))
    project = fixture["alpha_project_id"]
    expected = receipt["post_command"]
    require(receipt["actor_id"] == fixture["actor_id"], "unexpected GUI actor")
    require(expected["project_id"] == project, "GUI wrote a different project")
    require(receipt["refreshed"] == expected, "GUI refresh did not match post-command snapshot")
    require(len(expected["tasks"]) == 1, "receipt must identify exactly one task")
    task = expected["tasks"][0]
    due = fixture["alpha_date"]
    expected_fields = {"title": args.title, "starts_on": due, "due_on": due, "status": "todo", "version": 1}
    if args.platform == "macos":
        expected_fields.update(starts_on=None, status="done", version=2)
    require({key: task[key] for key in expected_fields} == expected_fields,
            f"unexpected GUI task fields: {task}")

    watch = [json.loads(line) for line in (out / "watch.jsonl").read_text(encoding="utf-8").splitlines()]
    require(len(watch) >= 3 and watch[0]["event"] == "initial_snapshot"
            and all(row["event"] == "reconnecting" for row in watch[1:-1])
            and watch[-1]["event"] == "change", "watch did not resume from a network interruption")
    before, replay = watch[0], watch[-1]
    require(before["project_id"] == replay["project_id"] == project
            and before["revision"] + 1 == replay["revision"] == expected["revision"]
            and replay["upserted_task_ids"] == [task["id"]]
            and replay["command_id"] == receipt["command_id"], "replay is not the exact GUI commit")

    project_arg = {"project_id": project}
    task_arg = project_arg | {"task_id": task["id"]}
    with open_mcp("member") as rpc:
        tools = [tool["name"] for tool in rpc.call("tools/list")["tools"]]
        require(set(tools) == READ_TOOLS and len(tools) == len(READ_TOOLS), f"tool list differs: {tools}")
        for name in WRITE_TOOLS:
            rpc.tool(name, task_arg, error="read_only")
        # No GUI/fixture writers run while these requests are in flight.
        bookend_before = rpc.tool("get_project_overview", project_arg)
        read = rpc.tool("get_task", task_arg)
        bookend_after = rpc.tool("get_project_overview", project_arg)
        for bookend in (bookend_before, bookend_after):
            require(bookend["project"]["id"] == project and bookend["revision"] == expected["revision"],
                    "MCP bookend does not identify the GUI commit revision")
        require({key: read[key] for key in TASK_FIELDS} == task, f"MCP task mismatch: {read}")

    with open_mcp("outsider") as rpc:
        # Positive control: valid identity can read Beta as a viewer, but not Alpha.
        visible = rpc.tool("list_projects")["projects"]
        require([proj["id"] for proj in visible] == [fixture["beta_project_id"]],
                f"unexpected visible projects for outsider: {visible}")
        rpc.tool("get_project_overview", {"project_id": fixture["beta_project_id"]})
        rpc.tool("get_project_overview", project_arg, error="permission_denied")
        rpc.tool("get_task", task_arg, error="permission_denied")

    print(json.dumps({"result": "passed", "project_id": project, "revision": expected["revision"],
                      "task": task, "replayed_command_id": replay["command_id"],
                      "member_role": "owner", "outsider_role": "viewer of Beta only"}, indent=2))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("binary")
    parser.add_argument("fixture", type=Path)
    parser.add_argument("output", type=Path)
    parser.add_argument("title")
    parser.add_argument("--platform", choices=("macos", "ios"), required=True)
    verify(parser.parse_args())
