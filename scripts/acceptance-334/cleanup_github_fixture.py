#!/usr/bin/env python3
"""Close and verify all provider resources created by the #334 sandbox fixture."""

from __future__ import annotations

import argparse
import json
import subprocess
import time
from typing import Any

REPO = "wyz541/Kshift-288-sandbox"


def gh(*args: str, input_value: Any = None, check: bool = False) -> subprocess.CompletedProcess[str]:
    command = ["gh", *args]
    return subprocess.run(
        command,
        input=json.dumps(input_value) if input_value is not None else None,
        text=True,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=check,
    )


def gh_json(*args: str, input_value: Any = None) -> Any:
    result = gh(*args, input_value=input_value, check=True)
    return json.loads(result.stdout) if result.stdout.strip() else None


def graphql(query: str, variables: dict[str, Any]) -> Any:
    payload = gh_json("api", "graphql", "--input", "-", input_value={"query": query, "variables": variables})
    if payload.get("errors"):
        raise RuntimeError(json.dumps(payload["errors"]))
    return payload.get("data") or {}


def state_or_missing(path: str) -> str:
    result = gh("api", path)
    if result.returncode != 0:
        return "MISSING"
    try:
        return str(json.loads(result.stdout).get("state") or "UNKNOWN").upper()
    except json.JSONDecodeError:
        return "UNKNOWN"


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--fixture", required=True)
    parser.add_argument("--output", required=True)
    parser.add_argument("--run-id", required=True)
    parser.add_argument("--extra-issue-comment-id", default="")
    parser.add_argument("--extra-review-id", default="")
    parser.add_argument("--original-main-body", default="")
    parser.add_argument("--original-pr-title", default="")
    args = parser.parse_args()
    fixture = json.load(open(args.fixture, encoding="utf-8"))
    if fixture.get("run_id") != args.run_id:
        raise SystemExit("fixture run_id does not match cleanup run_id")
    if fixture.get("repository", {}).get("full_name") != REPO:
        raise SystemExit("fixture repository is not the fixed sandbox")
    repo_info = gh_json("api", f"repos/{REPO}")
    viewer = gh_json("api", "user")
    if repo_info.get("private") is not True or (repo_info.get("permissions") or {}).get("admin") is not True:
        raise SystemExit("cleanup requires the fixed private sandbox and current admin identity")
    if not viewer.get("login"):
        raise SystemExit("cleanup cannot resolve the current GitHub login")

    pr_number = fixture["pull_request"]["number"]
    main_number = fixture["main_issue"]["number"]
    child_number = fixture["child_issue"]["number"]
    discussion_id = fixture["discussion"]["id"]
    branch = fixture["branch"]
    cleanup_errors: list[str] = []

    if args.original_pr_title:
        gh("api", "--method", "PATCH", f"repos/{REPO}/pulls/{pr_number}", "--input", "-", input_value={"title": args.original_pr_title})
    if args.original_main_body:
        gh("api", "--method", "PATCH", f"repos/{REPO}/issues/{main_number}", "--input", "-", input_value={"body": args.original_main_body})
    gh("api", "--method", "PATCH", f"repos/{REPO}/pulls/{pr_number}", "-f", "state=closed")
    gh("api", "--method", "PATCH", f"repos/{REPO}/issues/{child_number}", "-f", "state=closed")
    gh("api", "--method", "PATCH", f"repos/{REPO}/issues/{main_number}", "-f", "state=closed")

    comment_ids = {
        fixture["main_issue_comment"]["id"],
        fixture["main_issue_second_comment"]["id"],
        fixture["main_issue_tombstone_comment"]["id"],
        fixture["pull_request_comment"]["id"],
    }
    if args.extra_issue_comment_id:
        comment_ids.add(args.extra_issue_comment_id)
    for comment_id in sorted(comment_ids):
        gh("api", "--method", "DELETE", f"repos/{REPO}/issues/comments/{comment_id}")
    if args.extra_review_id:
        gh("api", "--method", "DELETE", f"repos/{REPO}/pulls/{pr_number}/reviews/{args.extra_review_id}")

    gh("api", "--method", "DELETE", f"repos/{REPO}/git/refs/heads/{branch}")
    try:
        graphql(
            "mutation($id:ID!){deleteDiscussion(input:{discussionId:$id}){discussion{id}}}",
            {"id": discussion_id},
        )
    except Exception as error:  # noqa: BLE001 - readback determines cleanliness
        cleanup_errors.append(f"delete Discussion: {error}")
    gh(
        "api",
        "--method",
        "PUT",
        f"repos/{REPO}/actions/permissions/workflow",
        "--input",
        "-",
        input_value=fixture["actions_permissions_before"],
    )
    actions_result = gh("api", f"repos/{REPO}/actions/permissions/workflow")
    try:
        actions_now = json.loads(actions_result.stdout) if actions_result.returncode == 0 else {}
    except json.JSONDecodeError:
        actions_now = {}
    actions_restored = actions_now == fixture["actions_permissions_before"]

    search = -1
    for _ in range(20):
        try:
            search = graphql(
                "query($q:String!){search(type:ISSUE,query:$q,first:100){issueCount}}",
                {"q": f'repo:{REPO} is:open "{args.run_id}"'},
            )["search"]["issueCount"]
            if search == 0:
                break
        except Exception as error:  # noqa: BLE001 - missing readback is not cleanup success
            cleanup_errors.append(f"open resource search: {error}")
        time.sleep(0.5)
    branch_result = gh("api", f"repos/{REPO}/git/ref/heads/{branch}")
    discussion_result = gh(
        "api",
        "graphql",
        "-f",
        f"query=query($id:ID!){{node(id:$id){{... on Discussion{{id closed}}}}}}",
        "-F",
        f"id={discussion_id}",
    )
    discussion_node = {}
    discussion_clear = False
    if discussion_result.returncode == 0:
        graph_payload = json.loads(discussion_result.stdout)
        if graph_payload.get("errors"):
            errors = json.dumps(graph_payload["errors"]).lower()
            discussion_clear = "not found" in errors or "could not resolve" in errors
        else:
            discussion_node = (graph_payload.get("data") or {}).get("node") or {}
            discussion_clear = not discussion_node or discussion_node.get("closed") is True
    else:
        stderr = discussion_result.stderr.lower()
        discussion_clear = "not found" in stderr or "could not resolve" in stderr
    main_state = state_or_missing(f"repos/{REPO}/issues/{main_number}")
    child_state = state_or_missing(f"repos/{REPO}/issues/{child_number}")
    pr_state = state_or_missing(f"repos/{REPO}/pulls/{pr_number}")
    branch_error = branch_result.stderr.lower()
    branch_deleted = branch_result.returncode != 0 and any(token in branch_error for token in ("not found", "reference does not exist"))
    payload = {
        "schema": "kshift.acceptance-334.provider-cleanup.v1",
        "run_id": args.run_id,
        "main_issue_state": main_state,
        "child_issue_state": child_state,
        "pull_request_state": pr_state,
        "discussion_absent_or_closed": discussion_clear,
        "branch_deleted": branch_deleted,
        "open_run_resources": search,
        "actions_permissions_restored": actions_restored,
        "next_run_unblocked": search == 0 and branch_deleted and discussion_clear,
        "cleanup_errors": cleanup_errors,
        "retained": {
            "closed_issue_and_pr_rows": [main_number, child_number, pr_number],
            "check_runs": "GitHub check runs remain bound to the closed fixture commit and deleted branch; no open provider resource remains.",
        },
    }
    with open(args.output, "w", encoding="utf-8") as handle:
        json.dump(payload, handle, indent=2, sort_keys=True)
    ok = (
        main_state == "CLOSED"
        and child_state == "CLOSED"
        and pr_state == "CLOSED"
        and discussion_clear
        and branch_deleted
        and search == 0
        and actions_restored
        and not cleanup_errors
    )
    print(json.dumps(payload, indent=2, sort_keys=True))
    return 0 if ok else 1


if __name__ == "__main__":
    raise SystemExit(main())
