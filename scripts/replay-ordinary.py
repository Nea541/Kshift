#!/usr/bin/env python3
"""Recompute ordinary GUI → MCP checks from an archive, without starting any process."""

import argparse
from contextlib import contextmanager
import json
from pathlib import Path
import runpy
from types import SimpleNamespace


CHECKS = runpy.run_path(str(Path(__file__).with_name("check-live-mcp.py")))
require = CHECKS["require"]
PLATFORMS = (("macos", "Shared roadmap task"), ("ios", "iOS live MCP task"))


class RecordedRpc(CHECKS["Rpc"]):
    def __init__(self, trace):
        super().__init__()
        self.trace = trace
        self.line = 0

    def read(self):
        self.line += 1
        row = self.trace.readline()
        require(row, f"{self.trace.name}:{self.line}: truncated trace")
        return json.loads(row)

    def send(self, request):
        require(self.read() == {"request": request},
                f"{self.trace.name}:{self.line}: unexpected request for {request['method']}")

    def receive(self, method):
        record = self.read()
        require(isinstance(record, dict) and record.keys() == {"response"}
                and isinstance(record["response"], dict),
                f"{self.trace.name}:{self.line}: invalid recorded response for {method}")
        return record["response"]


@contextmanager
def archived_mcp(out, role):
    with (out / f"mcp-{role}.jsonl").open(encoding="utf-8") as trace:
        rpc = RecordedRpc(trace)
        process = rpc.read()
        require(isinstance(process, dict) and process.get("process") == "kshift-mcp"
                and process.get("role") == role and type(process.get("pid")) is int and process["pid"] > 0,
                f"{trace.name}: missing kshift-mcp process witness for {role}")
        CHECKS["initialize"](rpc)
        yield rpc
        require(not trace.readline(), f"{trace.name}: unexpected records after the last call")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path, help="ordinary archive containing macos/, ios/, and fixture.json")
    args = parser.parse_args()
    for platform, title in PLATFORMS:
        out = args.archive / platform
        inputs = SimpleNamespace(output=out, fixture=args.archive / "fixture.json", title=title, platform=platform)
        try:
            CHECKS["verify"](inputs, open_mcp=lambda role: archived_mcp(out, role))
        except (OSError, ValueError, KeyError, TypeError) as error:
            parser.exit(1, f"{platform}: {error}\n")


if __name__ == "__main__":
    main()
