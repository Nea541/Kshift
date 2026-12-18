#!/usr/bin/env bash
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
TMP_DIR="$(mktemp -d)"
TARGET_DIR="${CARGO_TARGET_DIR:-$ROOT/target}"
if [[ "$TARGET_DIR" != /* ]]; then
  TARGET_DIR="$ROOT/$TARGET_DIR"
fi
READY_FILE="$TMP_DIR/server-ready.txt"
SERVER_LOG="$TMP_DIR/mock-server.log"
PROJECT_ID="11111111-2222-4333-8444-555555555555"
TASK_ID="aaaaaaaa-0000-4000-8000-000000000001"
WORKSPACE_ID="44444444-4444-4444-8444-444444444444"

cd "$ROOT"
"$ROOT/scripts/rust-toolchain.sh" run cargo build --locked -p kshift-client --example mock_server
"$ROOT/scripts/rust-toolchain.sh" run cargo build --locked -p kshift-cli -p kshift-mcp

CLI_BIN="$TARGET_DIR/debug/kshift-cli"
MCP_BIN="$TARGET_DIR/debug/kshift-mcp"
MOCK_BIN="$TARGET_DIR/debug/examples/mock_server"

"$MOCK_BIN" \
  --cert "$ROOT/fixtures/tls/server.pem" \
  --key "$ROOT/fixtures/tls/server-key.pem" \
  --ready-file "$READY_FILE" \
  --delay-ms 500 \
  >"$SERVER_LOG" 2>&1 &
SERVER_PID=$!
cleanup() {
  kill "$SERVER_PID" 2>/dev/null || true
  wait "$SERVER_PID" 2>/dev/null || true
  python3 -c 'import shutil, sys; shutil.rmtree(sys.argv[1], ignore_errors=True)' "$TMP_DIR"
}
trap cleanup EXIT

for _ in $(seq 1 100); do
  if [[ -s "$READY_FILE" ]]; then
    break
  fi
  if ! kill -0 "$SERVER_PID" 2>/dev/null; then
    cat "$SERVER_LOG" >&2
    exit 1
  fi
  sleep 0.1
done
if [[ ! -s "$READY_FILE" ]]; then
  cat "$SERVER_LOG" >&2
  echo "mock server did not become ready" >&2
  exit 1
fi

ENDPOINT="$(head -n 1 "$READY_FILE")"
export KSHIFT_TEST_ENDPOINT="$ENDPOINT"
export KSHIFT_TEST_CA_PATH="$ROOT/fixtures/tls/ca.pem"
export KSHIFT_TEST_CLI_BIN="$CLI_BIN"
export KSHIFT_TEST_MCP_BIN="$MCP_BIN"
export KSHIFT_TEST_ROOT="$ROOT"
export KSHIFT_TEST_PROJECT_ID="$PROJECT_ID"
export KSHIFT_TEST_TASK_ID="$TASK_ID"
export KSHIFT_TEST_WORKSPACE_ID="$WORKSPACE_ID"

python3 - <<'PY'
import importlib.util
import json
import os
import signal
import subprocess
import tempfile
import time

ROOT = os.environ["KSHIFT_TEST_ROOT"]
ENDPOINT = os.environ["KSHIFT_TEST_ENDPOINT"]
CA_PATH = os.environ["KSHIFT_TEST_CA_PATH"]
CLI = os.environ["KSHIFT_TEST_CLI_BIN"]
MCP = os.environ["KSHIFT_TEST_MCP_BIN"]
PROJECT_ID = os.environ["KSHIFT_TEST_PROJECT_ID"]
TASK_ID = os.environ["KSHIFT_TEST_TASK_ID"]
WORKSPACE_ID = os.environ["KSHIFT_TEST_WORKSPACE_ID"]

CATALOG_PATH = os.path.join(ROOT, "capabilities", "catalog.v1.json")
with open(CATALOG_PATH, encoding="utf-8") as handle:
    CATALOG = json.load(handle)
CAPABILITIES = {item["id"]: item for item in CATALOG["capabilities"]}

spec = importlib.util.spec_from_file_location(
    "catalog_checker", os.path.join(ROOT, "scripts", "check_capability_catalog.py")
)
assert spec and spec.loader
checker = importlib.util.module_from_spec(spec)
spec.loader.exec_module(checker)

BASE_ENV = {
    "KSHIFT_ENDPOINT": ENDPOINT,
    "KSHIFT_CA_PATH": CA_PATH,
    "KSHIFT_TOKEN": "smoke-token",
}


def clean_env() -> dict[str, str]:
    env = os.environ.copy()
    for key in (
        "KSHIFT_ENDPOINT",
        "KSHIFT_CA_PATH",
        "KSHIFT_TOKEN",
        "KSHIFT_TLS_DOMAIN",
        "KSHIFT_CLI_DEADLINE_MS",
        "KSHIFT_MCP_DEADLINE_SECS",
    ):
        env.pop(key, None)
    return env


def cli_env(**overrides: str):
    env = clean_env()
    env.update(BASE_ENV)
    env.update(overrides)
    return env


def run_cli(*args: str, expect: int = 0, env=None):
    completed = subprocess.run(
        [CLI, *args],
        cwd=ROOT,
        env=env or cli_env(),
        text=True,
        capture_output=True,
        timeout=20,
        check=False,
    )
    assert completed.returncode == expect, (
        f"CLI {' '.join(args)} expected exit {expect}, got {completed.returncode}\n"
        f"stdout={completed.stdout}\nstderr={completed.stderr}"
    )
    if expect == 0:
        assert completed.stderr == "", f"success must keep stderr empty: {completed.stderr}"
        assert completed.stdout.count("\n") == 1, f"success must be one JSON line: {completed.stdout!r}"
        value = json.loads(completed.stdout)
    else:
        assert completed.stdout == "", f"error must keep stdout empty: {completed.stdout}"
        assert completed.stderr.count("\n") == 1, f"error must be one JSON line: {completed.stderr!r}"
        value = json.loads(completed.stderr)
    return value


def mcp_call(name: str, arguments: dict, token: str = "smoke-token") -> dict:
    request = {
        "jsonrpc": "2.0",
        "id": 1,
        "method": "tools/call",
        "params": {"name": name, "arguments": arguments},
    }
    completed = subprocess.run(
        [MCP],
        cwd=ROOT,
        env=cli_env(KSHIFT_MCP_DEADLINE_SECS="5", KSHIFT_TOKEN=token),
        input=json.dumps(request) + "\n",
        text=True,
        capture_output=True,
        timeout=20,
        check=False,
    )
    assert completed.returncode == 0, completed.stderr
    response = json.loads(completed.stdout)
    return response["result"]


def assert_result_schema(capability_id: str, result: object) -> None:
    checker.validate_instance(
        CAPABILITIES[capability_id]["output_schema"], result, capability_id
    )


catalog_output = run_cli("capabilities", "--compact", env=clean_env())
assert catalog_output == CATALOG, "CLI capability output drifted from canonical catalog"
read_only_catalog = run_cli("--read-only", "capabilities", "--compact", env=clean_env())
assert all(item["effect"] == "read" for item in read_only_catalog["capabilities"])

cli_results = {}
cli_results["project.list"] = run_cli("call", "project.list")["result"]
cli_results["workspace.list"] = run_cli("call", "workspace.list")["result"]
cli_results["workspace.projects.list"] = run_cli(
    "call",
    "workspace.projects.list",
    "--input",
    json.dumps({"workspace_id": WORKSPACE_ID}),
)["result"]
cli_results["project.overview"] = run_cli(
    "call", "project.overview", "--input", json.dumps({"project_id": PROJECT_ID})
)["result"]
cli_results["task.search"] = run_cli(
    "call",
    "task.search",
    "--input",
    json.dumps({"project_id": PROJECT_ID, "query": "windows", "limit": 1}),
)["result"]
cli_results["task.get"] = run_cli(
    "call",
    "task.get",
    "--input",
    json.dumps({"project_id": PROJECT_ID, "task_id": TASK_ID}),
)["result"]
cli_results["mindmap.get"] = run_cli(
    "call",
    "mindmap.get",
    "--input",
    json.dumps({"project_id": PROJECT_ID, "node_limit": 1}),
)["result"]
cli_results["project.audit"] = run_cli(
    "call",
    "project.audit",
    "--input",
    json.dumps({"project_id": PROJECT_ID}),
)["result"]
cli_results["task.history"] = run_cli(
    "call",
    "task.history",
    "--input",
    json.dumps({"project_id": PROJECT_ID, "task_id": TASK_ID}),
)["result"]

for capability_id, result in cli_results.items():
    assert_result_schema(capability_id, result)

workspace_filtered_projects = run_cli(
    "call",
    "project.list",
    "--input",
    json.dumps({"workspace_id": WORKSPACE_ID}),
)["result"]
assert_result_schema("project.list", workspace_filtered_projects)
workspace_project_rows_without_role = [
    {key: value for key, value in project.items() if key != "role"}
    for project in cli_results["workspace.projects.list"]["projects"]
]
assert workspace_filtered_projects == workspace_project_rows_without_role

mcp_overview = mcp_call("get_project_overview", {"project_id": PROJECT_ID})
assert mcp_overview["structuredContent"] == cli_results["project.overview"]

mcp_search = mcp_call(
    "search_tasks", {"project_id": PROJECT_ID, "query": "windows", "limit": 1}
)
assert mcp_search["structuredContent"] == cli_results["task.search"]

mcp_task = mcp_call("get_task", {"project_id": PROJECT_ID, "task_id": TASK_ID})
assert mcp_task["structuredContent"] == cli_results["task.get"]

mcp_mind_map = mcp_call(
    "get_mind_map", {"project_id": PROJECT_ID, "node_limit": 1}
)
assert mcp_mind_map["structuredContent"] == cli_results["mindmap.get"]

mcp_projects = mcp_call("list_projects", {})
assert mcp_projects["structuredContent"]["projects"] == cli_results["project.list"]

mcp_workspace_projects = mcp_call("list_projects", {"workspace_id": WORKSPACE_ID})
assert mcp_workspace_projects["structuredContent"]["projects"] == workspace_filtered_projects

mcp_workspaces = mcp_call("list_workspaces", {})
assert mcp_workspaces["structuredContent"] == cli_results["workspace.list"]

mcp_workspace_scope_projects = mcp_call(
    "list_workspace_projects", {"workspace_id": WORKSPACE_ID}
)
assert mcp_workspace_scope_projects["structuredContent"] == cli_results["workspace.projects.list"]

mcp_workspace_write = mcp_call("create_workspace", {})
assert mcp_workspace_write["isError"] is True
assert mcp_workspace_write["structuredContent"]["error"]["code"] == "read_only"

unknown = run_cli(
    "call", "project.missing", "--input", "{}", expect=2, env=clean_env()
)
assert unknown["error"]["code"] == "unknown_capability"

read_only = run_cli(
    "--read-only", "call", "task.update", expect=2, env=clean_env()
)
assert read_only["error"]["code"] == "read_only"

invalid = run_cli(
    "call",
    "project.overview",
    "--input",
    '{"project_id":"not-a-uuid"}',
    expect=2,
    env=clean_env(),
)
assert invalid["error"]["code"] == "invalid_argument"

unauthorized = run_cli("call", "project.list", expect=3, env=cli_env(KSHIFT_TOKEN="wrong-token"))
assert unauthorized["error"]["code"] == "unauthenticated"

denied = run_cli(
    "call",
    "project.overview",
    "--input",
    json.dumps({"project_id": PROJECT_ID}),
    expect=4,
    env=cli_env(KSHIFT_TOKEN="viewer-token"),
)
assert denied["error"]["code"] == "permission_denied"

mcp_denied = mcp_call(
    "get_project_overview", {"project_id": PROJECT_ID}, token="viewer-token"
)
assert mcp_denied["isError"] is True
assert mcp_denied["structuredContent"]["error"]["code"] == denied["error"]["code"]

for capability, payload in [
    ("task.search", {"project_id": PROJECT_ID, "limit": None}),
    ("task.search", {"project_id": PROJECT_ID, "limit": 201}),
    ("task.search", {"project_id": PROJECT_ID, "query": "x" * 201}),
    ("mindmap.get", {"project_id": PROJECT_ID, "node_limit": None}),
    ("mindmap.get", {"project_id": PROJECT_ID, "node_limit": 1001}),
    ("project.overview", {}),
    ("project.overview", {"project_id": "not-a-uuid"}),
]:
    invalid_before_config = run_cli(
        "call", capability, "--input", json.dumps(payload), expect=2, env=clean_env()
    )
    assert invalid_before_config["error"]["code"] == "invalid_argument"

with tempfile.NamedTemporaryFile(prefix="kshift-cli-oversize-", delete=False) as oversized:
    oversized.write(b" " * (1024 * 1024 + 1))
    oversized_path = oversized.name
try:
    oversized_error = run_cli(
        "call",
        "project.list",
        "--input-file",
        oversized_path,
        expect=2,
        env=clean_env(),
    )
    assert oversized_error["error"]["code"] == "invalid_argument"
finally:
    os.unlink(oversized_path)

missing = run_cli(
    "call",
    "project.overview",
    "--input",
    json.dumps({"project_id": "99999999-9999-4999-8999-999999999999"}),
    expect=5,
)
assert missing["error"]["code"] == "not_found"

mcp_missing = mcp_call(
    "get_project_overview", {"project_id": "99999999-9999-4999-8999-999999999999"}
)
assert mcp_missing["isError"] is True
assert mcp_missing["structuredContent"]["error"]["code"] == missing["error"]["code"]

mcp_write = mcp_call("update_task", {"project_id": PROJECT_ID})
assert mcp_write["isError"] is True
assert mcp_write["structuredContent"]["error"]["code"] == "read_only"

write_input = {
    "client_id": "22222222-2222-4222-8222-222222222222",
    "command_id": "33333333-3333-4333-8333-333333333333",
    "project_id": PROJECT_ID,
    "expected_project_revision": 1,
    "task_id": TASK_ID,
    "expected_entity_version": 1,
    "patch": {"title": "Updated through CLI"},
}
unconfirmed = run_cli(
    "call",
    "task.update",
    "--input",
    json.dumps(write_input),
    expect=2,
    env=clean_env(),
)
assert unconfirmed["error"]["code"] == "confirmation_required"
overview_after_unconfirmed = run_cli(
    "call", "project.overview", "--input", json.dumps({"project_id": PROJECT_ID})
)["result"]
assert overview_after_unconfirmed["revision"] == 1, overview_after_unconfirmed

write_result = run_cli(
    "call",
    "task.update",
    "--input",
    json.dumps(write_input),
    "--confirm",
)["result"]
assert_result_schema("task.update", write_result)
assert write_result["command_id"] == write_input["command_id"]
assert write_result["revision"] == 2
assert write_result["entity_version"] == 2
assert write_result["event"]["changes"][0]["type"] == "task_updated"
assert run_cli(
    "call", "project.overview", "--input", json.dumps({"project_id": PROJECT_ID})
)["result"]["revision"] == 2

missing_revision = dict(write_input)
missing_revision.pop("expected_project_revision")
missing_revision["command_id"] = "44444444-4444-4444-8444-444444444444"
invalid_write = run_cli(
    "call",
    "task.update",
    "--input",
    json.dumps(missing_revision),
    "--confirm",
    expect=2,
    env=clean_env(),
)
assert invalid_write["error"]["code"] == "invalid_argument"

deadline = run_cli(
    "call",
    "project.list",
    expect=7,
    env=cli_env(KSHIFT_CLI_DEADLINE_MS="50"),
)
assert deadline["error"]["code"] == "deadline_exceeded"

process = subprocess.Popen(
    [CLI, "call", "project.list", "--deadline-ms", "5000"],
    cwd=ROOT,
    env=cli_env(),
    text=True,
    stdout=subprocess.PIPE,
    stderr=subprocess.PIPE,
)
time.sleep(0.2)
process.send_signal(signal.SIGINT)
stdout, stderr = process.communicate(timeout=10)
assert process.returncode == 130, f"cancel exit={process.returncode}, stderr={stderr}"
assert stdout == "", f"cancel stdout must be empty: {stdout}"
cancelled = json.loads(stderr)
assert cancelled["error"]["code"] == "cancelled"

stdin_process = subprocess.Popen(
    [CLI, "call", "project.list", "--input-file", "-"],
    cwd=ROOT,
    env=clean_env(),
    stdin=subprocess.PIPE,
    text=True,
    stdout=subprocess.PIPE,
    stderr=subprocess.PIPE,
)
assert stdin_process.stdin is not None
stdin_process.stdin.write('{"project_id":')
stdin_process.stdin.flush()
time.sleep(0.2)
stdin_process.send_signal(signal.SIGINT)
stdin_process.wait(timeout=10)
assert stdin_process.stdout is not None
assert stdin_process.stderr is not None
stdin_stdout = stdin_process.stdout.read()
stdin_stderr = stdin_process.stderr.read()
stdin_process.stdin.close()
assert stdin_process.returncode == 130, (
    f"stdin cancel exit={stdin_process.returncode}, stderr={stdin_stderr}"
)
assert stdin_stdout == "", f"stdin cancel stdout must be empty: {stdin_stdout}"
stdin_cancelled = json.loads(stdin_stderr)
assert stdin_cancelled["error"]["code"] == "cancelled"

print("CLI contract checks passed")
PY
