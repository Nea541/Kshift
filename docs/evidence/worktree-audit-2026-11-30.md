---
slug: /evidence/worktree-audit-2026-11-30
title: Worktree 只读审计证据 2026-11-30
type: report
status: active
version: "1.0"
updated: "2026-11-30"
keywords:
  - Worktree
  - 审计
  - 清理候选
  - Git
  - 证据
description: 记录 2026-11-30 注册 Worktree 的只读审计快照；不包含清理批准或删除操作。
---

# Worktree 只读审计证据 2026-11-30

> 结论：审计记录 4 个注册 Worktree：主检出、3 个任务 Worktree。0 个 cleanup-candidate，2 个 manual-review，1 个 active。本次只做只读审计，没有 remove、prune、`branch -d` 或 `branch -D`。

## 1. 范围和数量

| 项目 | 值 |
| --- | --- |
| 审计日期 | `2026-11-30` |
| 审计 Issue | [#174](https://github.com/wyz541/Kshift/issues/174) |
| 审计根 | `~/repo/_worktrees/Kshift/issue-174-stale-status-docs` |
| 基线分支 | `origin/main` at `76b26a9df9f8a1c828683286dd5b1efd93ee00e3` |
| 注册 Worktree 总数 | 4 个，包括主检出 |
| 任务 Worktree | 3 个 |
| cleanup-candidate | 0 个 |
| manual-review | 2 个 |
| active | 1 个 |
| unmerged | 0 个 |

## 2. 只读审计方法

运行以下命令。

```bash
python3 scripts/audit_worktrees.py --repo . --format json
python3 scripts/audit_worktrees.py --repo . --format markdown
```

原始快照：`worktree-audit-2026-11-30.json`。本次运行没有传入 `--expected-task-worktrees`，因此快照中的 `expectedTaskWorktrees` 为 `null`。

| 文件 | SHA-256 |
| --- | --- |
| `worktree-audit-2026-11-30.json` | `4c20b70cffeeae5052583994d8e9e02f45c5bd3fec61db0b40fe6583dd77dde8` |

审计工具只读取 Git 状态。工具不执行 fetch、prune、remove、branch 删除或文件写入。

## 3. 审计结果

| Role | Disposition | Issues | Branch | HEAD | Dirty | Merged | Remote | Unpushed | Path |
| --- | --- | --- | --- | --- | --- | --- | --- | ---: | --- |
| main | retain | unknown | `main` | `76b26a9df9f8` | no | yes | present | 0 | `~/repo/Kshift` |
| task | active | #174 | `issue/174-stale-status-docs` | `76b26a9df9f8` | no | yes | missing | 0 | `~/repo/_worktrees/Kshift/issue-174-stale-status-docs` |
| task | manual-review | #175 | `issue/175-windows-ci-toolchain` | `76b26a9df9f8` | yes | yes | missing | 0 | `~/repo/_worktrees/Kshift/issue-175-windows-ci-toolchain` |
| task | manual-review | #176 | `issue/176-schedule-fab-inset` | `76b26a9df9f8` | yes | yes | missing | 0 | `~/repo/_worktrees/Kshift/issue-176-schedule-fab-inset` |

## 4. 人工复核项

| Issue | Branch | 原因 | 说明 |
| --- | --- | --- | --- |
| #175 | `issue/175-windows-ci-toolchain` | uncommitted-changes | 审计时 Worktree 有 2 个未提交项：`.github/workflows/windows-client.yml` 和 `.github/workflows/windows-gpui-spike.yml`。该 Worktree 属于进行中的 Task，不是清理候选。 |
| #176 | `issue/176-schedule-fab-inset` | uncommitted-changes | 审计时 Worktree 有 1 个未提交项：`Kshift.xcodeproj/project.pbxproj`。该 Worktree 属于进行中的 Task，不是清理候选。 |

`Remote` 列的 `missing` 表示审计时远端 branch 尚未推送。三个任务 Worktree 都在 2026-11-30 新建，HEAD 均等于审计基线。

## 5. 与 2026-11-14 审计的差异

[2026-11-14 审计](worktree-audit-2026-11-14.md) 后保留的 5 个 manual-review Worktree（#3、#42、#5、#9 concurrency、#39）不再出现在本次注册列表中。本文只记录这一实测差异，不复核其清理过程；已知记录见对应 Issue 的 `kshift-close-gate` 评论。本文不新增清理批准。

## 6. 未执行项

| 项目 | 原因 |
| --- | --- |
| Worktree removal | 本 Task 非目标；没有清理批准 |
| Branch deletion | 本 Task 非目标；没有清理批准 |
| `--strict` 运行 | 未传入期望数量；本快照只记录实测数量 |
