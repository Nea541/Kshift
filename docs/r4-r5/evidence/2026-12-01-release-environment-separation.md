---
slug: "/docs/r4-r5/evidence/2026-12-01-release-environment-separation"
title: "Release 环境职责分离证据"
type: "reference"
status: "review"
updated: "2026-12-01"
keywords:
  - 发布门禁
  - 职责分离
  - GitHub Actions
description: "记录 release 环境保护规则回读、触发者自审拒绝和仍待验证的独立审批。"
---

# Release 环境职责分离证据

**结论：** `release` 环境已禁止自审和管理员直接绕过。受控 run 验证了触发者不能批准，并在执行发布步骤前取消。因缺少第二位合格 reviewer，**独立批准后继续 Promote 未运行**；本证据不构成完整发布验收或发布许可。

- 交付：[Issue #183](https://github.com/wyz541/Kshift/issues/183)；依据：[Issue #173 owner 决策 DEC-022 B](https://github.com/wyz541/Kshift/issues/173#issuecomment-7309944491) 和 [KS-RELEASE `REL-008`](../../specs/release.md#4-单一写入者和-promote)。
- 受控 [run `46641044322`](https://github.com/wyz541/Kshift/actions/runs/46641044322)：`.github/workflows/release-orchestrate.yml`，`workflow_dispatch`，`operation=prepare`，`main` @ `e8fde397e4f161c03b152985f234978b3e71ce2e`。GitHub 记录 actor 和触发者均为 `@wyz541`。`prepare-draft` 和 `promote-same-draft` 使用同一个 `release` 环境；本次只验证 `prepare-draft` 路径的共享环境门禁，不声称执行过 Promote。

## 配置快照

2026-12-01 UTC，环境 `release`（ID `27471742908`）的配置更新于 `11:46:24Z`。`gh api repos/wyz541/Kshift/environments/release` 在 `11:51:29Z` 回读 HTTP `200`。

| 设置 | 回读结果 |
| --- | --- |
| `protection_rules[type=required_reviewers].prevent_self_review` | `true` |
| `can_admins_bypass` | `false` |
| Required reviewers 名单 | 仅 `@wyz541`（User ID `194566164`） |
| Deployment branch policy | 自定义分支规则：`main`（`gh api repos/wyz541/Kshift/environments/release/deployment-branch-policies`） |
| 仓库协作者 | 仅 `@wyz541`；候选用户名 `wises231` 未加入审批名单（`gh api users/wises231` 于 `11:53:22Z` 返回 HTTP `404`） |

主代理另使用本机 `gh` 的凭据别名 `wises231` 请求 `GET /user`，返回同一 GitHub 用户 `wyz541`（ID `194566164`），仓库权限同为 `admin`。这个本地别名不代表另一个 GitHub 身份，不能用于独立审批。

一名不同于触发者的合格 reviewer 批准即可；这不等同于审批名单只能列一个人。当前实际名单只有 `@wyz541`，因此其触发的发布不能通过该环境门禁。

## 受控验证（UTC）

Run `46641044322` 的输入：`operation=prepare`、`channel=stable`、`version=0.0.0`、`tag=v0.0.0-env-self-review-test-20261201t1156z`、`candidate_run_id=0`、`source_commit=e8fde397e4f161c03b152985f234978b3e71ce2e`。这些是受控测试输入，不是有效的发布候选。

| 验证 | 时间（2026-12-01 UTC） | 实际结果 |
| --- | --- | --- |
| 受控 dispatch | `11:55:08Z` | GitHub 创建 run `46641044322`，触发者为 `@wyz541`。 |
| 等待环境审批 | `11:55:15Z` | 主代理捕获 `GET /repos/wyz541/Kshift/actions/runs/46641044322/pending_deployments` 返回 HTTP `200`，request ID `CE72:158EE8:7317F6:B20925:6B0EB5A3`。待审环境为 `release`（ID `27471742908`），名单为 `@wyz541`（ID `194566164`），`current_user_can_approve=false`。 |
| 触发者自审 | `11:55:16Z` | 主代理以 `@wyz541` POST 同一端点；HTTP `422`，request ID `CE75:595E9:729F47:B1908C:6B0EB5A4`。响应 `message` 为 `Validation Failed`，`errors` 为 `No pending deployment requests to approve or reject`。该错误与等待时的 `current_user_can_approve=false` 一致；错误文本单独看不说明权限原因。 |
| 取消并回读 | `11:55:20Z` | Run `status=completed`、`conclusion=cancelled`。`prepare-draft` 已取消、`verify-draft` 和 `promote-same-draft` 均跳过，全为 `steps=[]`。取消后 `approvals=[]`、`pending_deployments=[]`。 |
| 发布副作用检查 | `11:56:32Z`、`11:56:33Z` | 对测试 tag 的 Git ref 和 Release 分别进行只读查询，均返回 HTTP `404`；测试未创建 tag、Release 或资产。 |

自审请求体：

```json
{"environment_ids":[27471742908],"state":"approved","comment":"Kshift DEC-022 self-review rejection test"}
```

较早的受控 [run `46639775151`](https://github.com/wyz541/Kshift/actions/runs/46639775151) 和 [run `46640968326`](https://github.com/wyz541/Kshift/actions/runs/46640968326) 同样由主代理观察到 `current_user_can_approve=false` 和自审 HTTP `422`；分别于 `11:47:42Z` 和 `11:54:53Z` 进入取消终态。两个 run 的 job steps 均为空。未记录这两次早期请求的精确时间或 request ID。

## 未运行与边界

- 未运行非触发者成功批准、获准后继续执行、Draft 准备或正式 Promote；不存在第二位符合资格的真人 reviewer。需仓库 owner 邀请并配置第二位合格 reviewer，再由不同真人账号完成受控正向验收并记录实际 reviewer、批准时间和 run ID。
- 未单独发起管理员直接 bypass 尝试；禁用状态来自配置回读，不把自审 POST 的拒绝当作 admin bypass 实测。
- 本次未执行发布步骤，未创建或提升 Draft，未更新历史标签或已发布资产。workflow、Release 合同和 `release/policy.json` 未修改。

机器可读记录：[2026-12-01-release-environment-separation.json](2026-12-01-release-environment-separation.json)。
