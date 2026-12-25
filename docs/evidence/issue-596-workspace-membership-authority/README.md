---
slug: /evidence/issue-596-workspace-membership-authority
title: Issue #596 — 个人空间成员边界与 Workspace 权威成员投影
type: evidence
status: review
updated: "2026-12-25"
owner: "@wyz541"
keywords:
  - Personal Workspace
  - Workspace Membership
  - PostgreSQL
  - Server Authorization
  - People Schedule
  - Accessibility
description: 修复个人空间人员排期显示非 Workspace 成员的问题，并补齐服务端读取门禁、PostgreSQL 权威存储验证、Demo 夹具一致性和真实服务端 App 走查。
---

# Issue #596 — 个人空间成员边界与 Workspace 权威成员投影

## 结论

PASS（服务端读取门禁、Workspace 成员命令、PostgreSQL 约束与存储、Demo 与 SwiftUI 投影、定向/全量测试、macOS/iOS 构建、真实服务端 App Light/Dark/Accessibility 3 与 AX audit 均通过；等待 PR 合并与用户 UX 终验）。

根因不是真实数据库允许个人空间新增成员；PostgreSQL `workspace_member` 与触发器已经阻止个人空间出现非 Owner。问题在于：

1. `DemoKshiftClient` 把全局用户写进个人项目的 `memberIDs`、`people` 与任务负责人，个人空间测试夹具违反真实服务端不变量。
2. `DemoKshiftClient.getWorkspaceSnapshot` 的 `users` 返回了全部 `app_user`，而不是当前 Workspace 成员目录。
3. `AppModel` 个人聚合展示层未将 `people` 限制为快照中的项目成员交集。
4. 人员排期将 `未分配` 分组行计入「N 人」。
5. 服务端项目快照读取虽然受数据库触发器保护，但 `load_project_members` 没有显式连接 active `workspace_member` 与 active `app_user`，缺少读取层 fail-closed 约束与直接验证。

修复后，Workspace 成员只来自服务端 `workspace_member`；个人 Workspace 始终只有唯一 Owner；ProjectSnapshot 人员投影与人员排期只消费 active Workspace 成员 ∩ active ProjectMember；`未分配` 只作为任务分组，不计作成员。

## Before / After

### Before — 用户反馈

个人空间「人员排期」显示 Mia Chen、Noah Li 与「未分配」，顶部显示 `3 人`；`VoiceOver` 与 `Review window` 被指派给 Noah Li，与个人 Workspace 仅 Owner 的权威模型冲突。

- [Before — 个人空间混入其他成员](before/personal-space-other-members.png)

### After — 真实服务端与 PostgreSQL 支撑的 macOS App

走查环境：最新 Debug App、`KSHIFT_DEMO_MODE=0`、`KSHIFT_USE_FFI=1`、TLS loopback 服务端、PostgreSQL 18.6、Actor `11111111-1111-4111-8111-111111111111`（Mia Chen）。个人空间有一个 Owner 指派任务和一个未分配任务。

- [Light — 个人空间人员排期仅 Mia Chen 与未分配](after/macos-light-personal-people.png)
- [Dark — 个人空间人员排期](after/macos-dark-personal-people.png)
- [Accessibility 3 — 个人空间人员排期](after/macos-accessibility3-personal-people.png)

Light 截图中顶部摘要为 `2 项任务 · 1 人`，人员表头为 `1`；Mia Chen 为管理员，`未分配` 单独成组且不计入成员数。

### AX audit

使用 `scripts/audit-macos-accessibility.swift` 审计真实服务端 App 外部 AX tree；预期 identifier 为 `people-schedule-view`、`schedule-density`、`schedule-next`、`schedule-previous`、`schedule-settings`、`schedule-today`、`settings-button`。

| 场景 | 元素数 | 交互元素 | 结果 |
| --- | ---: | ---: | --- |
| Light | 280 | 30 | PASS — 0 issue，无重复/缺失 identifier |
| Dark | 280 | 30 | PASS — 0 issue，无重复/缺失 identifier |
| Accessibility 3 | 283 | 34 | PASS — 0 issue，无重复/缺失 identifier |

证据：[Light](after/ax/macos-light.json)、[Dark](after/ax/macos-dark.json)、[Accessibility 3](after/ax/macos-accessibility3.json)。

## 实现摘要

- `Sources/KshiftCore/DemoClient.swift`
  - 个人 Workspace 的 `workspace_member`、`users`、项目成员与任务指派统一为当前 Owner；`getWorkspaceSnapshot.users` 只返回当前 Workspace 成员。
  - 项目成员/人员投影按 active Workspace 成员 ∩ ProjectMember 计算；新建或导入项目不清空或继承其他 Workspace 的人员。
  - 任务创建、更新、移动与改派在 Demo 适配器中也拒绝非 Workspace/Project 成员指派，保持与真实服务端一致。
  - 使用任意 `KSHIFT_ACTOR_ID` 时，个人 Workspace 只包含该 actor，其他 Workspace 仍按各自成员目录投影。
- `crates/kshift-server/src/service.rs`
  - `load_project_members` 显式连接 `project`、`workspace_member`、active `app_user` 与 `project_member`，ProjectSnapshot.people 读取层 fail closed，不再只依赖触发器间接保证。
- `Sources/KshiftUI/AppModel.swift`
  - 个人聚合只接受快照项目成员集合内的人员，不再把全局人员或未授权用户并入聚合投影。
- `Sources/KshiftUI/PeopleSchedule/PeopleScheduleView.swift`
  - 人数摘要、矩阵表头与 AX 标签统一使用真实成员行数量；`未分配` 不计入人数。
- `Sources/KshiftUI/Workspace/WorkspaceManagementView.swift`
  - 团队 Workspace 管理入口统一为「邀请成员 / 邀请加入」，仍调用服务端 Workspace 成员命令与事务，不在客户端伪造成员。
- `Crates/kshift-server/tests/workspace_integration.rs`
  - 新增真实 PostgreSQL 测试：个人 Workspace 只有 Owner；服务端命令拒绝添加成员；直接 SQL 写入个人非 Owner 成员被数据库触发器拒绝；直接 SQL 写入非 Workspace 成员的 ProjectMember 被拒绝；Workspace 快照与项目快照都只返回 Owner。
  - 团队 Workspace 成员添加后直接查询 PostgreSQL `workspace_member` 与 `workspace_audit_log` 验证持久化与审计；移除保护继续验证活跃任务指派、最后 Owner 与事务清理。
- `docs/specs/domain.md`、`architecture.md`、`ui.md`
  - 更新 `FR-WS-003/004/007`、`ARC-028/029`、`UI-PPL-055`、`QA-UI-036`，明确成员是 Workspace 的权威属性、个人空间只允许 Owner、人员排期不从未分配或任务负责人推导成员。

## 实际验证结果

| 检查 | 实际结果 | 证据 |
| --- | --- | --- |
| 真实 PostgreSQL `workspace_integration` | `5/5`，含个人 Owner 唯一、命令/DB 触发器拒绝、团队成员持久化与审计、移除事务清理 | [workspace-integration.txt](commands/logs/workspace-integration.txt) |
| 定向 Swift tests | `WorkspaceDemoClientTests` 7/7、`WorkspaceIsolationTests` 23/23、`WorkspaceSwiftUISourceTests` 13/13、`PeopleScheduleTests` 30/30，共 `73/73` | [targeted-tests.txt](commands/logs/targeted-tests.txt) |
| 全量 Swift tests | Core 383（20 skipped）/ Adapter 20 / Swift Testing 7，0 failures | [swift-test.txt](commands/logs/swift-test.txt) |
| macOS Debug build | `** BUILD SUCCEEDED **` | [mac-build.txt](commands/logs/mac-build.txt) |
| iOS Debug build | `** BUILD SUCCEEDED **` | [ios-build.txt](commands/logs/ios-build.txt) |
| iOS Simulator UI 回归 | 3/3：个人空间独立性、项目启动器第二 Tab、其他项目审计空态 | [ios-ui-tests.txt](commands/logs/ios-ui-tests.txt) |
| 真实服务端 + PostgreSQL 走查 | 个人 Workspace 仅 1 行 Owner；项目仅 1 行 Owner ProjectMember；唯一任务指派为 Owner；非成员 `project.member.add` 返回 `failed_precondition`；`project.overview member_count=1` | [live-server-db.txt](commands/logs/live-server-db.txt) |
| 真实 macOS App 走查 | Light / Dark / Accessibility 3 各真实服务端截图，人员摘要均只计 1 人 | [Light](after/macos-light-personal-people.png)、[Dark](after/macos-dark-personal-people.png)、[Accessibility 3](after/macos-accessibility3-personal-people.png) |
| 外部 AX audit | Light 280/30、Dark 280/30、Accessibility 3 283/34；均 0 issue、无重复/缺失 identifier | [Light](commands/logs/ax-light.txt)、[Dark](commands/logs/ax-dark.txt)、[Accessibility 3](commands/logs/ax-accessibility3.txt) |
| R0 静态门禁 | `R0 checks passed` | [check-r0.txt](commands/logs/check-r0.txt) |
| Spec governance | `Spec-first governance: OK`；8 Active specs / 749 unique rules | [spec-governance.txt](commands/logs/spec-governance.txt) |
| Docs | Markdown / JSON / slug 校验通过 | [check-docs.txt](commands/logs/check-docs.txt) |
| Capability catalog | 78 capabilities / 54 RPCs，hash `1aad5259317ec4c76aaa4a7139d8320ff8b02b175200ef6ae32404c8c4e8393f` | [capability-catalog.txt](commands/logs/capability-catalog.txt) |
| Platform boundaries | `Platform boundary check passed` | [platform-boundaries.txt](commands/logs/platform-boundaries.txt) |
| Reverse coverage | 78 capabilities / 54 RPCs / 15 command variants / 55 client methods / 62 FFI symbols / 21 utilities | [reverse-coverage.txt](commands/logs/reverse-coverage.txt) |
| CLI contract | `CLI contract checks passed` | [cli-contract.txt](commands/logs/cli-contract.txt) |
| Cargo fmt / diff check | fmt clean；diff check 无输出 | [cargo-fmt.txt](commands/logs/cargo-fmt.txt)、[git-diff-check.txt](commands/logs/git-diff-check.txt) |
| Issue relations | `PASS #596`，0 error / 0 warning | [issue-relations.txt](commands/logs/issue-relations.txt) |

## 边界与未覆盖

- 沿用 [Workspace Contract v1](../../contracts/workspace-v1.md) 首期成员语义：Owner/Admin 邀请/添加的对象为已有 active `app_user`；本次没有新增邮箱邀请、公开注册、SSO、所有权转移或 Workspace 删除。
- 未新增 protobuf 字段、RPC、数据库 migration 或 capability；复用既有 `ExecuteWorkspaceCommand`、`workspace_member` 与数据库触发器。
- 真实服务端走查使用本机 TLS loopback 与隔离 PostgreSQL 测试库，不代表生产部署；生产迁移与备份策略不变。
- 未发布版本、未替换 `/Users/wyz/Applications/Kshift.app`。
- Worktree 与 branch 暂保留，等待 PR 合并、用户验收与后续清理批准。
