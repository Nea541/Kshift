#!/usr/bin/env python3
"""Create a real, reviewable GitHub sandbox fixture for Issue #334."""

from __future__ import annotations

import argparse
import atexit
import base64
import hashlib
import json
import os
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path
from typing import Any

REPO = "wyz541/Kshift-288-sandbox"


def utc_now() -> str:
    return datetime.now(timezone.utc).isoformat().replace("+00:00", "Z")


def gh_api(method: str, path: str, body: dict[str, Any] | None = None) -> Any:
    command = ["gh", "api", "--method", method, path, "-H", "Accept: application/vnd.github+json"]
    if body is not None:
        command.extend(["--input", "-"])
    result = subprocess.run(
        command,
        input=json.dumps(body).encode() if body is not None else None,
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=False,
    )
    if result.returncode != 0:
        raise RuntimeError(
            f"gh api {method} {path} failed: {result.stderr.decode(errors='replace').strip()}"
        )
    text = result.stdout.decode().strip()
    return json.loads(text) if text else None


def graphql(query: str, variables: dict[str, Any]) -> dict[str, Any]:
    command = [
        "gh",
        "api",
        "graphql",
        "--input",
        "-",
        "-H",
        "Accept: application/vnd.github+json",
    ]
    result = subprocess.run(
        command,
        input=json.dumps({"query": query, "variables": variables}).encode(),
        stdout=subprocess.PIPE,
        stderr=subprocess.PIPE,
        check=False,
    )
    if result.returncode != 0:
        raise RuntimeError(f"GraphQL failed: {result.stderr.decode(errors='replace').strip()}")
    payload = json.loads(result.stdout)
    if payload.get("errors"):
        raise RuntimeError(f"GraphQL errors: {json.dumps(payload['errors'])}")
    return payload["data"]


def create_blob(repo: str, content: str) -> str:
    value = gh_api(
        "POST",
        f"repos/{repo}/git/blobs",
        {"content": base64.b64encode(content.encode()).decode(), "encoding": "base64"},
    )
    return value["sha"]


def require_sandbox(repo: str) -> tuple[dict[str, Any], dict[str, Any]]:
    """Fail before any mutation unless the caller is admin on the fixed sandbox."""
    if repo != REPO:
        raise RuntimeError(f"refusing non-fixed repository: {repo}")
    repo_info = gh_api("GET", f"repos/{repo}")
    viewer = gh_api("GET", "user")
    permissions = repo_info.get("permissions") or {}
    if repo_info.get("full_name") != REPO or repo_info.get("private") is not True:
        raise RuntimeError(f"refusing non-private or mismatched sandbox: {repo_info.get('full_name')}")
    if permissions.get("admin") is not True:
        raise RuntimeError(f"current GitHub user is not sandbox admin: {viewer.get('login')}")
    if not viewer.get("login"):
        raise RuntimeError("cannot resolve current GitHub user")
    return repo_info, viewer


def wait_for_checks_and_review(repo: str, sha: str, pr_number: int, timeout: int) -> dict[str, Any]:
    deadline = time.time() + timeout
    last: dict[str, Any] = {}
    while time.time() < deadline:
        checks = gh_api("GET", f"repos/{repo}/commits/{sha}/check-runs?per_page=100")
        reviews = gh_api("GET", f"repos/{repo}/pulls/{pr_number}/reviews?per_page=100")
        runs = checks.get("check_runs", [])
        approved = [
            review
            for review in reviews
            if review.get("state") == "APPROVED" and review.get("commit_id") == sha
        ]
        last = {
            "check_runs": [
                {
                    "id": run["id"],
                    "name": run["name"],
                    "status": run["status"],
                    "conclusion": run.get("conclusion"),
                    "started_at": run.get("started_at"),
                    "completed_at": run.get("completed_at"),
                    "details_url": run.get("details_url"),
                    "head_sha": run.get("head_sha"),
                }
                for run in runs
            ],
            "approved_reviews": [
                {
                    "id": review["id"],
                    "user": review.get("user", {}).get("login"),
                    "state": review["state"],
                    "commit_id": review.get("commit_id"),
                    "submitted_at": review.get("submitted_at"),
                    "html_url": review.get("html_url"),
                }
                for review in approved
            ],
        }
        if runs and approved and all(
            run.get("status") == "completed" and run.get("conclusion") == "success"
            for run in runs
        ):
            return last
        time.sleep(10)
    raise TimeoutError(f"timed out waiting for checks/review: {json.dumps(last)}")


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--repo", default=REPO)
    parser.add_argument("--output", type=Path, required=True)
    parser.add_argument("--timeout", type=int, default=900)
    parser.add_argument("--run-id", default=None)
    args = parser.parse_args()
    run_id = args.run_id or datetime.now(timezone.utc).strftime("334-%Y%m%dT%H%M%SZ")
    repo_info, viewer = require_sandbox(args.repo)
    resources: dict[str, Any] = {}

    def cleanup_failed_fixture() -> None:
        try:
            pull = resources.get("pull_request")
            if pull:
                gh_api("PATCH", f"repos/{args.repo}/pulls/{pull['number']}", {"state": "closed"})
            for issue in reversed(resources.get("issues", [])):
                gh_api("PATCH", f"repos/{args.repo}/issues/{issue['number']}", {"state": "closed"})
            discussion = resources.get("discussion")
            if discussion:
                graphql(
                    "mutation($id:ID!){closeDiscussion(input:{discussionId:$id}){discussion{id}}}",
                    {"id": discussion["id"]},
                )
            branch = resources.get("branch")
            if branch:
                gh_api("DELETE", f"repos/{args.repo}/git/refs/heads/{branch}")
            actions_before = resources.get("actions_permissions_before")
            if actions_before:
                gh_api("PUT", f"repos/{args.repo}/actions/permissions/workflow", actions_before)
        except Exception:
            pass

    atexit.register(cleanup_failed_fixture)
    repository_id = repo_info["id"]

    discussion_body = """## 问题现象\n触发条件：sandbox acceptance run changes a delivery fact。\n影响：需要验证 GitHub fact 与 Kshift effective stage 分离。\n\n## 影响范围\n受影响用户：sandbox acceptance；环境：local Debug macOS；范围：Issue #334。\n\n## 复现步骤\n1. 创建 Discussion 与主/子 Issue。\n2. 打开 PR 并运行真实 GitHub Actions。\n3. 由 Kshift 只读裁决。\n"""
    main_body = """## 目标 Goal\n提供统一的只读交付工单流水线裁决证据。\n\n## 非目标 non-goal\n不由 Kshift 执行 GitHub 写操作。\n\n## 验收 Acceptance\nGiven real GitHub facts, When Kshift evaluates them, Then the same snapshot is used by UI and MCP.\n\n## 权限 permission\n最小权限：installation read，所有 GitHub 写操作由外部测试 harness 使用 wyz541 身份执行。\n"""
    child_body = """## 目标 Goal\n实现 sandbox acceptance evidence fixture。\n\n## 非目标\n不修改生产规则。\n\n## 验收 Acceptance\nGiven the PR checks and approved review, When reconciliation completes, Then the smoke check is fresh and success.\n"""
    solution_comment = """## 技术方案 Solution\n使用真实 GitHub Discussion、Issue、PR、Actions check 和 Review 作为事实源；Kshift 仅读取并裁决。\n\n## 风险与回滚 Risk / Rollback\n风险：sandbox 临时事实增多；回滚：关闭 Issue、关闭 PR、归档 Discussion。不会修改 stable repository。\n"""

    category_data = graphql(
        """query($owner:String!,$name:String!){repository(owner:$owner,name:$name){id discussionCategories(first:20){nodes{id,name}}}}""",
        {"owner": args.repo.split("/")[0], "name": args.repo.split("/")[1]},
    )["repository"]
    category = next(
        item for item in category_data["discussionCategories"]["nodes"] if item["name"] == "General"
    )
    created_discussion = graphql(
        """mutation($repositoryId:ID!,$categoryId:ID!,$title:String!,$body:String!){createDiscussion(input:{repositoryId:$repositoryId,categoryId:$categoryId,title:$title,body:$body}){discussion{id,number,url,title}}}""",
        {
            "repositoryId": category_data["id"],
            "categoryId": category["id"],
            "title": f"Kshift #334 live acceptance discussion {run_id}",
            "body": discussion_body,
        },
    )["createDiscussion"]["discussion"]
    resources["discussion"] = created_discussion

    main_issue = gh_api(
        "POST",
        f"repos/{args.repo}/issues",
        {"title": f"Kshift #334 live acceptance main {run_id}", "body": main_body},
    )
    resources["issues"] = [main_issue]
    child_issue = gh_api(
        "POST",
        f"repos/{args.repo}/issues",
        {
            "title": f"Kshift #334 live acceptance child {run_id}",
            "body": child_body + f"\nPart of #{main_issue['number']}\n",
        },
    )
    resources["issues"].append(child_issue)
    main_issue_comment = gh_api(
        "POST",
        f"repos/{args.repo}/issues/{main_issue['number']}/comments",
        {"body": solution_comment},
    )
    main_issue_second_comment = gh_api(
        "POST",
        f"repos/{args.repo}/issues/{main_issue['number']}/comments",
        {"body": "Pagination probe comment for the #339 continuation path."},
    )
    main_issue_tombstone_comment = gh_api(
        "POST",
        f"repos/{args.repo}/issues/{main_issue['number']}/comments",
        {"body": "Tombstone probe comment for the #339 deletion path."},
    )
    discussion_comment = graphql(
        """mutation($id:ID!,$body:String!){addDiscussionComment(input:{discussionId:$id,body:$body}){comment{id,url,body,createdAt,updatedAt,author{login}}}}""",
        {
            "id": created_discussion["id"],
            "body": "Provider comment for the #339 Discussion comment persistence edge.",
        },
    )["addDiscussionComment"]["comment"]
    discussion_reply = graphql(
        """mutation($id:ID!,$replyToId:ID!,$body:String!){addDiscussionComment(input:{discussionId:$id,replyToId:$replyToId,body:$body}){comment{id,url,body,createdAt,updatedAt,author{login}}}}""",
        {
            "id": created_discussion["id"],
            "replyToId": discussion_comment["id"],
            "body": "Provider reply for the #339 parent binding edge.",
        },
    )["addDiscussionComment"]["comment"]
    issue_nodes = graphql(
        """query($owner:String!,$name:String!,$main:Int!,$child:Int!){repository(owner:$owner,name:$name){main:issue(number:$main){id} child:issue(number:$child){id}}}""",
        {
            "owner": args.repo.split("/")[0],
            "name": args.repo.split("/")[1],
            "main": main_issue["number"],
            "child": child_issue["number"],
        },
    )["repository"]
    sub_issue = graphql(
        """mutation($issueId:ID!,$subIssueId:ID!){addSubIssue(input:{issueId:$issueId,subIssueId:$subIssueId}){issue{number} subIssue{number}}}""",
        {"issueId": issue_nodes["main"]["id"], "subIssueId": issue_nodes["child"]["id"]},
    )["addSubIssue"]

    actions_permissions_before = gh_api(
        "GET", f"repos/{args.repo}/actions/permissions/workflow"
    )
    resources["actions_permissions_before"] = actions_permissions_before
    # Enable the sandbox repository's Actions bot to approve the PR authored by the human
    # fixture owner. This is a GitHub-native review fact, not a fabricated review.
    gh_api(
        "PUT",
        f"repos/{args.repo}/actions/permissions/workflow",
        {"default_workflow_permissions": "read", "can_approve_pull_request_reviews": True},
    )

    ref = gh_api("GET", f"repos/{args.repo}/git/ref/heads/{repo_info['default_branch']}")
    base_sha = ref["object"]["sha"]
    base_commit = gh_api("GET", f"repos/{args.repo}/git/commits/{base_sha}")
    probe = f"""# Kshift #334 sandbox acceptance\n\nrun_id: {run_id}\ncreated_at: {utc_now()}\nrepository_id: {repository_id}\nmain_issue: #{main_issue['number']}\nchild_issue: #{child_issue['number']}\ndiscussion: #{created_discussion['number']}\n"""
    workflow = f"""name: Kshift Sandbox Acceptance Check\n\non:\n  pull_request:\n    types: [opened, synchronize, reopened]\n\npermissions:\n  contents: read\n  pull-requests: write\n\njobs:\n  verify:\n    runs-on: ubuntu-latest\n    steps:\n      - uses: actions/checkout@v4\n      - name: Verify fixture\n        run: |\n          test -f acceptance-334/{run_id}.txt\n          grep -F 'Kshift #334 sandbox acceptance' acceptance-334/{run_id}.txt\n  approve:\n    needs: verify\n    runs-on: ubuntu-latest\n    steps:\n      - name: Native GitHub review\n        env:\n          GH_TOKEN: ${{{{ github.token }}}}\n        run: |\n          gh pr review "${{{{ github.event.pull_request.number }}}}" \\\n            --repo "${{{{ github.repository }}}}" \\\n            --approve \\\n            --body "Automated sandbox approval after real verification check for Issue #334."\n"""
    probe_sha = create_blob(args.repo, probe)
    workflow_sha = create_blob(args.repo, workflow)
    tree = gh_api(
        "POST",
        f"repos/{args.repo}/git/trees",
        {
            "base_tree": base_commit["tree"]["sha"],
            "tree": [
                {"path": f"acceptance-334/{run_id}.txt", "mode": "100644", "type": "blob", "sha": probe_sha},
                {
                    "path": ".github/workflows/kshift-acceptance-334.yml",
                    "mode": "100644",
                    "type": "blob",
                    "sha": workflow_sha,
                },
            ],
        },
    )
    commit = gh_api(
        "POST",
        f"repos/{args.repo}/git/commits",
        {
            "message": f"test(acceptance): add #334 live provider fixture {run_id}",
            "tree": tree["sha"],
            "parents": [base_sha],
        },
    )
    branch = f"acceptance/334-{run_id.lower()}"
    gh_api(
        "POST",
        f"repos/{args.repo}/git/refs",
        {"ref": f"refs/heads/{branch}", "sha": commit["sha"]},
    )
    resources["branch"] = branch
    pr_body = f"""## Summary\nReal GitHub provider fixture for Kshift Issue #334.\n\n## Changes\n- Add a bounded acceptance probe file.\n- Run a real GitHub Actions verification and approval workflow.\n\n## Verification\n- The `verify` job checks the probe file.\n- The `approve` job submits a native GitHub review.\n\n## Risk\nSandbox-only content; no stable repository or product code is changed.\n\nPart of #{child_issue['number']}\n"""
    pull = gh_api(
        "POST",
        f"repos/{args.repo}/pulls",
        {
            "title": f"Kshift #334 live acceptance PR {run_id}",
            "head": branch,
            "base": repo_info["default_branch"],
            "body": pr_body,
            "draft": False,
        },
    )
    resources["pull_request"] = pull
    pull_request_comment = gh_api(
        "POST",
        f"repos/{args.repo}/issues/{pull['number']}/comments",
        {"body": "Provider comment for the #339 pull request comment persistence edge."},
    )
    review_and_checks = wait_for_checks_and_review(
        args.repo, commit["sha"], pull["number"], args.timeout
    )
    result = {
        "generated_at": utc_now(),
        "run_id": run_id,
        "repository": {
            "full_name": args.repo,
            "id": repository_id,
            "default_branch": repo_info["default_branch"],
        },
        "viewer": {"login": viewer["login"], "id": viewer["id"]},
        "actions_permissions_before": actions_permissions_before,
        "discussion": created_discussion,
        "discussion_comment": {
            "id": discussion_comment["id"],
            "url": discussion_comment["url"],
            "body": discussion_comment["body"],
            "author": discussion_comment.get("author", {}).get("login"),
        },
        "discussion_reply": {
            "id": discussion_reply["id"],
            "parent_id": discussion_comment["id"],
            "url": discussion_reply["url"],
            "body": discussion_reply["body"],
            "author": discussion_reply.get("author", {}).get("login"),
        },
        "main_issue": {
            "id": main_issue["id"],
            "number": main_issue["number"],
            "node_id": main_issue["node_id"],
            "url": main_issue["html_url"],
        },
        "main_issue_comment": {
            "id": str(main_issue_comment["id"]),
            "url": main_issue_comment["html_url"],
            "body": main_issue_comment["body"],
            "author": main_issue_comment.get("user", {}).get("login"),
        },
        "main_issue_second_comment": {
            "id": str(main_issue_second_comment["id"]),
            "url": main_issue_second_comment["html_url"],
            "body": main_issue_second_comment["body"],
            "author": main_issue_second_comment.get("user", {}).get("login"),
        },
        "main_issue_tombstone_comment": {
            "id": str(main_issue_tombstone_comment["id"]),
            "url": main_issue_tombstone_comment["html_url"],
            "body": main_issue_tombstone_comment["body"],
            "author": main_issue_tombstone_comment.get("user", {}).get("login"),
        },
        "child_issue": {
            "id": child_issue["id"],
            "number": child_issue["number"],
            "node_id": child_issue["node_id"],
            "url": child_issue["html_url"],
        },
        "sub_issue": sub_issue,
        "branch": branch,
        "commit": commit["sha"],
        "pull_request": {
            "number": pull["number"],
            "url": pull["html_url"],
            "head_sha": pull["head"]["sha"],
            "base_ref": pull["base"]["ref"],
        },
        "pull_request_comment": {
            "id": str(pull_request_comment["id"]),
            "url": pull_request_comment["html_url"],
            "body": pull_request_comment["body"],
            "author": pull_request_comment.get("user", {}).get("login"),
        },
        **review_and_checks,
    }
    result["provider_sha256"] = hashlib.sha256(
        json.dumps(result, sort_keys=True, separators=(",", ":")).encode()
    ).hexdigest()
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(result, indent=2, sort_keys=True), encoding="utf-8")
    atexit.unregister(cleanup_failed_fixture)
    print(json.dumps(result, indent=2, sort_keys=True))
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except Exception as error:  # noqa: BLE001 - top-level evidence failure
        print(f"github_fixture: {error}", file=sys.stderr)
        raise SystemExit(1)
