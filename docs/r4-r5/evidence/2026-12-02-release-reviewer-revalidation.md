---
slug: "/docs/r4-r5/evidence/2026-12-02-release-reviewer-revalidation"
title: "Release reviewer 可用性复验证据"
type: "reference"
status: "review"
updated: "2026-12-02"
keywords:
  - 发布门禁
  - 职责分离
  - reviewer
  - GitHub Actions
description: "复核仓库协作者、组织成员、团队、release 环境和本机凭据，确认是否具备第二位独立真人 reviewer。"
---

# Release reviewer 可用性复验证据

**结论：** 2026-12-02 复验仍未找到第二位独立真人。仓库协作者、唯一的组织成员、组织/仓库团队以及 `release` required reviewers 都只有 `@wyz541`（GitHub User ID `194566164`）。本机两个 `gh` 凭据虽然使用不同 token，但 `/user` 都解析到同一 user id。因此非触发者批准和正向 Promote 仍未运行；环境保护保持 `prevent_self_review=true`、`can_admins_bypass=false`。

- 交付：[Issue #183](https://github.com/wyz541/Kshift/issues/183)
- 决策：[Issue #173 DEC-022 B](https://github.com/wyz541/Kshift/issues/173#issuecomment-7309944491)，只需一名与触发者不同的真人 reviewer。
- Spec：[Release `REL-008`](../../specs/release.md#4-单一写入者和-promote)。
- 上一轮证据：[2026-12-01 Release 环境职责分离证据](2026-12-01-release-environment-separation.md)。

## 身份与权限回读

以下 API 回读均在 2026-12-02 UTC 执行。请求 ID 是 GitHub 返回的 `X-GitHub-Request-Id`；完整机器记录见 [JSON](2026-12-02-release-reviewer-revalidation.json)。

| 检查 | 命令 | 实际结果 |
| --- | --- | --- |
| 当前凭据 | `gh api user` | `@wyz541`，User ID `194566164`，type `User`，`site_admin=false`；HTTP `200`，request ID `C30A:B212B:3103E6:4D09CA:6B0F7F82`。 |
| 本地第二凭据 | `GH_TOKEN="$(gh auth token --user wises231)" gh api user` | 传入的 token 与当前凭据不同，但 `/user` 仍返回同一 `@wyz541` / ID `194566164`；HTTP `200`，request ID `C310:2162CA:31A956:4DB9AB:6B0F7F82`。未记录 token 内容。 |
| 候选用户名 | `gh api users/wises231` | HTTP `404 Not Found`，request ID `C372:114A5:309955:4CB153:6B0F7F8F`。不能作为 reviewer。 |
| 仓库协作者 | `gh api 'repos/wyz541/Kshift/collaborators?affiliation=all&per_page=100'` | 仅 `@wyz541`，role `admin`；HTTP `200`，request ID `C30B:1E2EE4:32EBBF:4F041C:6B0F7F82`。 |
| 仓库团队 | `gh api 'repos/wyz541/Kshift/teams?per_page=100'` | `[]`；HTTP `200`，request ID `C30C:A8B5B:30534B:4C5BF8:6B0F7F82`。 |
| 当前用户组织成员关系 | `gh api 'user/memberships/orgs?per_page=100'` | 仅组织 `wyz231`（ID `333452667`），角色 `admin`；HTTP `200`，request ID `C30D:3F4F62:316B57:4DAF15:6B0F7F83`。 |
| 组织成员 | `gh api 'orgs/wyz231/members?per_page=100'` | 仅 `@wyz541`（ID `194566164`）；HTTP `200`，request ID `C30F:3641AB:A6F35:108690:6B0F7F83`。 |
| 组织团队 | `gh api 'orgs/wyz231/teams?per_page=100'` | `[]`；HTTP `200`，request ID `C30E:3A4440:2ED768:4A31BB:6B0F7F83`。 |

`wyz541/Kshift` 的所有者是 User，不是 Organization。上述 `wyz231` 是当前账号唯一的 active organization membership；它没有第二名成员或团队，也不能为 User-owned repository 提供不同的 reviewer 身份。

## `release` 环境快照

`gh api repos/wyz541/Kshift/environments/release` 于 `2026-12-02T02:16:36Z` 返回 HTTP `200`，request ID `C311:19D997:332B62:4FD0B6:6B0F7F83`。

| 字段 | 回读值 |
| --- | --- |
| Environment | `release`，ID `27471742908`，`updated_at=2026-12-01T11:46:24Z` |
| `can_admins_bypass` | `false` |
| Required reviewer rule | ID `72724357`，type `required_reviewers` |
| `prevent_self_review` | `true` |
| Reviewer 名单 | 仅 `@wyz541`，User ID `194566164`，type `User`，`site_admin=false` |
| Deployment branch policy | 自定义规则共 1 条：`main` |

分支策略回读：`gh api repos/wyz541/Kshift/environments/release/deployment-branch-policies` 返回 HTTP `200`，request ID `C312:34E33:308BFE:4C8AC9:6B0F7F82`。

## 正向验收状态

**未运行。** 当前没有与 `@wyz541` 不同的合格真人 reviewer，因此无法执行合法的 required approval，也没有可记录的“实际 approver / approved_at”。不得把 `$GITHUB_ACTOR`、workflow 步骤时间、管理员权限或同一 user id 的本地凭据当作审批记录。

受控负向 run [`46641044322`](https://github.com/wyz541/Kshift/actions/runs/46641044322) 的终态仍为 `completed/cancelled`：[`pending_deployments`](https://api.github.com/repos/wyz541/Kshift/actions/runs/46641044322/pending_deployments) 与 [`approvals`](https://api.github.com/repos/wyz541/Kshift/actions/runs/46641044322/approvals) 当前均为空。2026-12-02 复读分别返回 HTTP `200`，request ID `C373:BCF00:31A9C3:4DBFAA:6B0F7F8F` 和 `C375:172FEB:31164E:4D2A9D:6B0F7F8F`。该 run 没有可替代正向验收的 approval。

本次没有：

- 修改 `release` environment 或 required reviewer；
- 放宽 `prevent_self_review` 或 `can_admins_bypass`；
- 触发新的 Draft、Promote、tag 或 Release；
- 把配置回读当作 admin bypass 实测；
- 声称赞助、审批或 Promote 已通过。

## 解除条件

仓库 owner 需要提供一个真实、独立、非 bot、非共享身份的 GitHub 用户，使其具备可加入 required reviewers 的仓库权限；由该用户配置进 `release` environment 后，再由不同真人账号执行受控正向验收。正向验收至少需要记录：

1. 触发 run ID、触发者、`release` environment 和审批前 Draft artifact 名称及 SHA-256。
2. GitHub environment 的真实 approver、user id 和批准时间。
3. 批准后的 Promote 是否按固定 artifact 清单校验完整附件集，再执行首次写入。
4. 新 manifest 与 `release-evidence.json` 的 `promotion.approved_by` / `promotion.approved_at` 是否来自真实 approval 记录；若不是，保持 Issue open 并另建修复项。

## #186 阻断评估

`GET /repos/wyz541/Kshift/issues/186/dependencies/blocked_by` 于 `2026-12-02T02:16:54Z` 返回 HTTP `200`，request ID `C38E:246C13:324B81:4E7877:6B0F7F96`。依赖为 #181、#182、#183、#184、#185；其中只有 #185 已关闭。因此 #186 不只被 #183 阻塞：

- #181：缺非开发机的 macOS server 主机和 root 验收环境。
- #182：缺离机存储 provider 与独立恢复数据库，DEC-025 截止为 2026-12-18。
- #183：缺第二位独立真人 reviewer，本文记录。
- #184：缺干净外部 Mac。

#180 与 #186 均保持 Open / Blocked，不在本复验中关闭。
