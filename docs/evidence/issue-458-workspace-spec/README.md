---
slug: /evidence/issue-458-workspace-spec
title: Issue #458 — Workspace 领域模型、Active Spec 与 v1 合同
type: evidence
status: review
updated: "2026-12-18"
owner: "@wyz541"
keywords:
  - Workspace
  - Active Spec
  - Protobuf
  - Authorization
  - HIG
  - Evidence
description: 记录 Workspace Option A 的 domain/architecture/ui/integration Active Spec 与 workspace-v1 合同证据。
---

# Issue #458 — Workspace 领域模型、Active Spec 与 v1 合同

## 结论

通过。Research #456 的 Option A 已落为可实现的 Active Spec 与 `workspace-v1` 兼容合同，后续 #459–#462 可直接按合同实现，不需要再猜测默认空间、角色矩阵、迁移或旧客户端兼容行为。

- **边界**：Workspace 是服务端一级隔离边界；每个 Project 必须归属唯一 Workspace；Task、审计、附件、自动化和 GitHub binding 通过 Project 继承 Workspace 边界。
- **默认空间**：每个 active `app_user` 拥有唯一默认个人 Workspace，置顶且无有效偏好时默认进入；个人 Workspace 只有 Owner，不能添加成员或删除。用户可创建多个团队 Workspace。
- **角色与隔离**：Workspace 角色为 `owner` / `admin` / `member` / `guest`；项目级 `viewer` / `editor` / `admin` 继续作为项目能力上限。Workspace Owner/Admin 未加入 Project 时不能读取任务、审计、附件或 GitHub 派生数据。
- **成员与生命周期**：最后 Owner 不可移除/降级；存在未完成（非 `done`）任务指派时拒绝移除成员；无活跃指派时在同一事务清理该用户在该 Workspace 的全部 `project_member` 与 `workspace_member`，不得遗留非成员 ProjectMember。首期只管理已有 active `app_user`，不做邮箱邀请、SSO、Workspace 删除或所有权转移。
- **兼容与合同**：Workspace additive 扩展保持现有 snapshot/event `SCHEMA_VERSION`（当前 3），旧客户端继续忽略未知 `Project.workspace_id`，不因版本严格检查失效。`kshift.v1` 只做 additive 扩展：`Project.workspace_id`（7）、`ListProjectsRequest.workspace_id`（1）、`ListProjectsResponse.access`（2）、`CreateProjectCommand.workspace_id`（3）、`ErrorDetail.workspace_id`（9）/`current_workspace_version`（10），新增 4 个 Workspace RPC 与对应 FFI/CLI/MCP/capability 边界。旧客户端省略 `workspace_id` 仍返回其 ProjectMember 可访问项目；新客户端显式携带并严格过滤。
- **迁移**：为所有 active 用户创建个人 Workspace；存在现有项目时创建迁移团队 Workspace“默认工作区”，回填项目并映射成员；如存在项目但无任何 active 用户则 fail closed。迁移不改变现有 Project/Task/Audit/GitHub binding 的 ID 或 revision 语义。
- **UI**：新增 Workspace Switcher、Management（General/Members/Permissions）、创建团队 Workspace、项目/Tab/搜索状态隔离与 AX/HIG 规则，并修正 Section 4 标题层级。

## 规格与合同范围

| 文件 | 变更 |
| --- | --- |
| `docs/specs/domain.md` | 新增 `FR-WS-001`–`FR-WS-014`；更新 Workspace 结论；明确 `FR-TSK-008` 新指派与已完成任务历史负责人边界 |
| `docs/specs/architecture.md` | 新增 `ARC-027`–`ARC-035`、`CACHE-013`；定义 v1 additive、服务端双层鉴权、命令幂等/版本/审计、迁移、缓存隔离与 capability |
| `docs/specs/integration.md` | 更新 `INT-PERM-001` 为 Workspace 外层门；新增 `INT-PERM-010` 权限撤销与 GitHub cache/订阅失效 |
| `docs/specs/ui.md` | 新增 `UI-WS-012`–`UI-WS-020`、`QA-UI-025`；更新 `UI-WS-003/006/009`；明确 `actorID` 偏好、只读成员目录与 project-row 受限入口 |
| `docs/contracts/workspace-v1.md` | 新增完整 Workspace v1 合同：枚举/消息/RPC、角色矩阵、迁移、FFI JSON、错误、幂等与 capability |
| `docs/contracts/README.md` | 增加 Workspace Contract 入口 |

## 实际运行结果

| 检查 | 命令 | 结果 |
| --- | --- | --- |
| Spec governance | `python3 scripts/check_spec_governance.py` | PASS — 8 Active specs，646 unique rule IDs，646 unique rule texts |
| R0 | `./scripts/check-r0.sh` | PASS — `R0 checks passed`（docs/JSON/slug、spec、capability、UI/platform/reverse、release schema 全部通过） |
| Diff check | `git diff --check` | PASS |
| Issue relations | `python3 scripts/audit_issue_relations.py --repo wyz541/Kshift --issue 456 ... --issue 462` | PASS — 7 subjects，0 errors，0 warnings |
| Worktree audit | `python3 scripts/audit_worktrees.py --repo . --expected-task-worktrees 13` | PASS — 13 task worktrees，count match；#458 active；其余 12 个既有 worktree 未改动 |

## 证据文件

- [spec-governance.txt](spec-governance.txt)
- [r0.txt](r0.txt)
- [diff-check.txt](diff-check.txt)
- [changed-files.txt](changed-files.txt)
- [issue-relations.txt](issue-relations.txt)
- [worktree-audit.txt](worktree-audit.txt)

## 未运行项与边界

- Rust/Swift/Windows 产品测试：未运行；本 Issue 只改 Active Spec 与合同，不修改执行代码，相关实现由 #459、#460、#461 交付，最终由 #462 验收。
- `test-cli-contract.sh`：未运行；本 Issue 不改变 CLI 或 FFI 实现；#459 在新增 Workspace capability 后必须运行。
- 真实 App Light/Dark/Accessibility 3 与 AX 截图：未运行；由 #460/#462 在 UI 实现后采集。
- 本 Issue 只提交文档和合同；所有结论待 #462 独立验收复核。

## 运行身份

- Base：`origin/main` `a012bbe3b31244d981e70466a639cb3a9d32a2ca`
- Branch：`issue/458-workspace-spec`
- Worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-458-workspace-spec`
- Issue：https://github.com/Nea541/Kshift/issues/458
- Feature：https://github.com/Nea541/Kshift/issues/457
