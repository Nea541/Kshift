#!/usr/bin/env python3
"""Independently read back the real GitHub provider fixture over the API."""

from __future__ import annotations

import argparse
import hashlib
import json
import subprocess
from types import SimpleNamespace
from typing import Any

REPO = "wyz541/Kshift-288-sandbox"


def gh(*args: str) -> Any:
    result = subprocess.run(
        ["gh", *args, "-H", "Accept: application/vnd.github+json"],
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=False,
    )
    if result.returncode != 0:
        raise RuntimeError(result.stderr.strip())
    text = result.stdout.strip()
    return json.loads(text) if text else None


def graphql(query: str, variables: dict[str, Any]) -> dict[str, Any]:
    result = subprocess.run(
        ["gh", "api", "graphql", "--input", "-"],
        input=json.dumps({"query": query, "variables": variables}).encode(),
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=False,
    )
    if result.returncode != 0:
        raise RuntimeError(result.stderr.decode(errors="replace").strip())
    payload = json.loads(result.stdout)
    if payload.get("errors"):
        raise RuntimeError(json.dumps(payload["errors"]))
    return payload["data"]


def self_test() -> int:
    calls: list[list[str]] = []
    original = subprocess.run
    try:
        def fake_run(command: list[str], **_: Any) -> SimpleNamespace:
            calls.append(command)
            return SimpleNamespace(returncode=0, stdout="{}", stderr="")
        subprocess.run = fake_run  # type: ignore[assignment]
        assert gh("api", "repos/wyz541/Kshift-288-sandbox") == {}
    finally:
        subprocess.run = original  # type: ignore[assignment]
    assert calls and calls[0][:3] == ["gh", "api", "repos/wyz541/Kshift-288-sandbox"]
    print("provider_readback.py self-test: PASS")
    return 0


def main() -> int:
    if "--self-test" in __import__("sys").argv:
        return self_test()
    parser = argparse.ArgumentParser()
    parser.add_argument("--fixture", required=True)
    parser.add_argument("--output", required=True)
    args = parser.parse_args()
    fixture = json.load(open(args.fixture, encoding="utf-8"))
    if fixture.get("repository", {}).get("full_name") != REPO or not fixture.get("run_id"):
        raise SystemExit("provider fixture repository mismatch")
    repo = gh("api", f"repos/{REPO}")
    if repo.get("full_name") != REPO or repo.get("private") is not True:
        raise SystemExit("provider readback requires the fixed private sandbox")
    main_number = fixture["main_issue"]["number"]
    child_number = fixture["child_issue"]["number"]
    pr_number = fixture["pull_request"]["number"]
    head_sha = fixture["pull_request"]["head_sha"]
    discussion = graphql(
        "query($id:ID!){node(id:$id){... on Discussion{id number title}}}",
        {"id": fixture["discussion"]["id"]},
    )["node"]
    main = gh("api", f"repos/{REPO}/issues/{main_number}")
    child = gh("api", f"repos/{REPO}/issues/{child_number}")
    pull = gh("api", f"repos/{REPO}/pulls/{pr_number}")
    sub = graphql(
        "query($owner:String!,$name:String!,$number:Int!){repository(owner:$owner,name:$name){issue(number:$number){number subIssues(first:50){nodes{number}}}}}",
        {"owner": REPO.split("/")[0], "name": REPO.split("/")[1], "number": main_number},
    )["repository"]["issue"]
    checks = gh("api", f"repos/{REPO}/commits/{head_sha}/check-runs?per_page=100").get("check_runs", [])
    reviews = gh("api", f"repos/{REPO}/pulls/{pr_number}/reviews?per_page=100")
    payload = {
        "schema": "kshift.acceptance-334.provider-readback.v1",
        "run_id": fixture["run_id"],
        "provider_fixture_sha256": fixture["provider_sha256"],
        "repository": {"full_name": repo["full_name"], "id": repo["id"], "private": repo["private"]},
        "discussion": {"id": discussion["id"], "number": discussion["number"]},
        "main_issue": {"number": main["number"], "node_id": main["node_id"], "state": main["state"]},
        "child_issue": {"number": child["number"], "node_id": child["node_id"], "state": child["state"]},
        "sub_issue": {
            "issue": {"number": sub["number"]},
            "subIssue": {"number": next(node["number"] for node in sub["subIssues"]["nodes"] if node["number"] == child_number)},
        },
        "pull_request": {"number": pull["number"], "head_sha": pull["head"]["sha"], "state": pull["state"]},
        "commit": pull["head"]["sha"],
        "check_runs": [
            {
                "id": row.get("id"),
                "name": row.get("name"),
                "status": row.get("status"),
                "conclusion": row.get("conclusion"),
                "head_sha": row.get("head_sha"),
            }
            for row in checks
        ],
        "approved_reviews": [
            {
                "id": row.get("id"),
                "state": row.get("state"),
                "commit_id": row.get("commit_id"),
                "user": (row.get("user") or {}).get("login"),
            }
            for row in reviews
            if row.get("state") == "APPROVED"
        ],
    }
    payload["readback_sha256"] = hashlib.sha256(
        json.dumps(payload, sort_keys=True, separators=(",", ":")).encode()
    ).hexdigest()
    with open(args.output, "w", encoding="utf-8") as handle:
        json.dump(payload, handle, indent=2, sort_keys=True)
    print(json.dumps(payload, indent=2, sort_keys=True))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
