---
slug: /evidence/issue-631-invite-link-apple-spec
title: Issue #631 — Workspace 链接邀请与 Apple 身份 Active Spec / 合同
type: evidence
status: review
updated: "2026-12-28"
owner: "@Nea541"
keywords:
  - Workspace
  - Invitation Link
  - Sign in with Apple
  - Apple ID
  - Active Spec
  - Contract
description: 将 #629 的正式决策落入 Workspace 领域、架构、集成、运维、UI Active Spec 以及 workspace-v1 / local-first-sync-v1 additive 合同。
---

# Issue #631 — Workspace 链接邀请与 Apple 身份 Active Spec / 合同

## 结论

PASS（规范、合同与自动化校验通过；本 Issue 不实现产品代码，交付子 Issue #632–#635 与 Acceptance #636 已按原生关系建立）。

## 已确认决策（#629）

- **联网匹配 = D**：只生成并分享邀请链接，不做用户目录、系统通讯录或 Apple ID 搜索。
- **链接有效期 = 7 天**：推荐安全默认——Owner/Admin 生成、单次接受、可撤销、复制/系统 ShareLink 分享；不发送邮件。
- **身份 provider = 仅 Sign in with Apple**：使用稳定 Apple subject 关联 Kshift 账号，支持 Private Relay，禁止按邮箱自动合并。
- **边界**：个人 Workspace 仍只有唯一 Owner，不提供邀请；既有 `workspace.member.upsert` 只保留为旧客户端/内部兼容，不再是新 UI 邀请主路径。
- **平台**：macOS/iOS 使用 AuthenticationServices 原生 Sign in with Apple；Windows Preview 首批不展示假 Apple 登录按钮，Apple web flow 另立决策。

## 变更

- `docs/specs/domain.md`
  - 重写 `FR-WS-007`，新增 `FR-WS-015` 与 `FR-ID-001` / `FR-ID-002`。
- `docs/specs/architecture.md`
  - 更新 `ARC-033` capability 清单，新增 `ARC-036`（邀请链接事务/摘要/审计）与 `ARC-037`（Apple identity/session）。
- `docs/specs/integration.md`
  - 重写 `INT-LFS-001` 为 Sign in with Apple-only，新增 `INT-LFS-010` / `INT-LFS-011`。
- `docs/specs/operations.md`
  - 更新 `SEC-016`，新增 `SEC-027`（邀请 token）与 `SEC-028`（Apple 配置与校验）。
- `docs/specs/ui.md`
  - 重写 `UI-WS-015` / `UI-WS-016`、`UI-LFS-009`、`UI-LFS-011`，新增 `UI-WS-029`、`UI-LFS-013`、`QA-UI-041`，同步 `QA-UI-040` / `QA-UI-036`。
- `docs/specs/core.md`
  - 新增场景 `SCN-016`，更新团队 Workspace 范围说明。
- `docs/contracts/workspace-v1.md`
  - 新增 Workspace invite 枚举/消息、8 个 additive RPC 中的 4 个邀请链接 RPC、token 生命周期、角色矩阵、错误枚举、JSON 投影和 capability 清单。
- `docs/contracts/local-first-sync-v1.md`
  - 新增 `SignInWithApple` RPC/请求响应、Apple identity 关联/Private Relay/禁止邮箱合并规则；同步登录/会话边界。

## 验证结果

| 检查 | 实际结果 | 证据 |
| --- | --- | --- |
| R0 | `R0 checks passed` | [check-r0.txt](commands/check-r0.txt) |
| Spec governance | 8 Active specs / 822 unique rule IDs / 822 unique rule texts | [spec-governance.txt](commands/spec-governance.txt) |
| Docs | 312 Markdown / 18 JSON / 309 unique slugs | [docs.txt](commands/docs.txt) |
| Issue relations | PASS #631，blocking #632/#633/#634/#635/#636，0 error / 0 warning | [issue-relations.txt](commands/issue-relations.txt) |
| Diff check | 无异常 | [git-diff-check.txt](commands/git-diff-check.txt) |
| Changed files | 8 份规范/合同文件 | [changed-files.txt](commands/changed-files.txt) |

## 边界与未覆盖

- 本 Issue 只交付决策、Active Spec 和 additive 合同；未运行产品迁移、Apple Developer 配置、真实 Apple 登录或实现测试。这些由 #632、#633、#634、#635 与 Acceptance #636 负责。
- 未发布新 Release，未替换本地 App。
- Worktree 与 branch 暂保留，清理等待 `@Nea541` 明确批准。
