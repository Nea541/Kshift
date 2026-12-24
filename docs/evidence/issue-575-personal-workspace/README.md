---
slug: /evidence/issue-575-personal-workspace
title: Issue #575 — 个人空间默认工作视图与个人设置入口
type: evidence
status: review
updated: "2026-12-24"
owner: "@wyz541"
keywords:
  - Workspace
  - Personal Workspace
  - Sidebar
  - Settings
  - HIG
  - macOS
  - iOS
description: 修复个人空间被受限项目 Tab 替换为“未加入项目”空态的问题，补齐默认工作视图、可访问项目、个人设置入口、凭据兼容与 Before/After 验证证据。
---

# Issue #575 — 个人空间默认工作视图与个人设置入口

## 结论

PASS（本地 Swift tests、视觉夹具、macOS / iOS Debug build、R0 与真实 App 外部 AX audit 通过；PR 待审）。修复后，个人空间不会再被受限/缺失的历史项目 Tab 占据，Sidebar 始终显示：

- Workspace Switcher；
- 「工作视图」：人员排期、工作列表、看板、日历、表格；
- 「项目」：当前账户可访问的个人项目与「打开项目启动器…」入口；
- 底部个人资料与「个人设置」入口。

个人设置复用原生 `KshiftAppSettingsView`，提供个人空间概览、角色、管理工作区入口、排期无活动项目说明，以及原有 Appearance / Updates / Accessibility / About 页面。

## 根因与修复

1. **历史受限 Tab 被误恢复为默认页**：`WorkspaceModel.restoreTabs` 曾恢复已无权访问或已删除的个人项目 Tab，导致 `MacWorkspaceLauncherShell` 用“未加入项目”空态替换整块 Sidebar。现在个人空间恢复时会跳过受限/缺失项目，自动回到可访问项目；没有可访问项目时显示项目启动器。
2. **launcher / non-ready 壳层缺少个人导航**：`MacWorkspaceLauncherSidebarView` 现在对个人空间复用 `PersonalWorkspaceSidebarSections` 与底部 `PersonalProfileSettingsButton`，团队空间继续使用原有 launcher Sidebar。
3. **缺少个人设置入口**：新增底部个人资料按钮（`settings-button`、AX label「个人设置」），以 workspace 上下文打开原生 Settings，并提供「管理个人空间…」入口。
4. **Demo 自定义 actor 被误判无权限**：`DemoKshiftClient` 将实际 `KSHIFT_ACTOR_ID` 加入 Demo people 与个人项目成员，修复自定义 actor 下个人项目被错误标记为“未加入”的问题；真实服务端权限判断未变。
5. **工作视图可实际进入项目**：个人 launcher 中点击任一工作视图会打开/切到第一个可访问个人项目，并应用对应 `PlannerViewMode`。

## Before / After

- Before：[个人空间被“未加入项目”空态替换，默认工作视图与设置入口全部消失](before/personal-workspace-restricted-sidebar.png)
- After：[修复后的个人空间默认工作视图、项目列表与个人设置](after/personal-workspace-home-light.png)
- After：[个人设置（原生 Settings 中心）](after/personal-settings-light.png)
- After：[管理工作区（个人空间名称/颜色/角色与只读权限矩阵）](after/personal-workspace-management-light.png)

Before 截图使用旧版 `v0.4.0` 本地 App 与 `KSHIFT_DEMO_MODE=1`、自定义 `KSHIFT_ACTOR_ID` 复现。After 截图使用同一 Demo actor、`KSHIFT_RESET_PLANNER_VIEW_STATE=1` 启动当前 Debug App 采集。

### 视觉夹具（Light / Dark / Accessibility 3 / 窄屏）

| 场景 | 图片 |
| --- | --- |
| 个人空间 Light | [personal-home-1142-light.png](after/visual-fixtures/personal-home-1142-light.png) |
| 个人空间 Dark | [personal-home-1142-dark.png](after/visual-fixtures/personal-home-1142-dark.png) |
| 个人空间 Accessibility 3 | [personal-home-1142-accessibility3.png](after/visual-fixtures/personal-home-1142-accessibility3.png) |
| 个人空间 launcher Light（940pt） | [launcher-940-light.png](after/visual-fixtures/launcher-940-light.png) |
| 个人空间 launcher Dark | [launcher-1142-dark.png](after/visual-fixtures/launcher-1142-dark.png) |
| 个人空间 launcher Accessibility 3 | [launcher-1142-accessibility3.png](after/visual-fixtures/launcher-1142-accessibility3.png) |
| 个人设置 More Light | [personal-settings-more-920-light.png](after/visual-fixtures/personal-settings-more-920-light.png) |
| 个人设置排期 Dark（无活动项目说明） | [personal-settings-schedule-920-dark.png](after/visual-fixtures/personal-settings-schedule-920-dark.png) |

## 自动化与构建证据

| 检查 | 实际结果 | 证据 |
| --- | --- | --- |
| 完整 Swift tests | KshiftCoreTests 365 executed / 19 skipped / 0 failures；KshiftAdapterBoundaryTests 20 executed / 0 failures | [commands/swift-test.txt](commands/swift-test.txt) |
| 个人空间视觉夹具 | 3 tests / 0 failures，生成 9 张 Light / Dark / Accessibility 3 / 窄屏截图 | [commands/visual-fixtures.txt](commands/visual-fixtures.txt) |
| macOS Debug build | `** BUILD SUCCEEDED **` | [commands/macos-build.txt](commands/macos-build.txt) |
| iOS Simulator Debug build | `** BUILD SUCCEEDED **` | [commands/ios-build.txt](commands/ios-build.txt) |
| R0 | `R0 checks passed` | [commands/check-r0.txt](commands/check-r0.txt) |
| Capability catalog | 78 capabilities / 54 RPCs，校验通过 | [commands/check-r0.txt](commands/check-r0.txt) |
| UI / platform boundary | 2 platforms / 81 mappings / 15 exceptions，校验通过 | [commands/check-r0.txt](commands/check-r0.txt) |
| Issue 关系审计 | `PASS #575`，0 error / 0 warning | [commands/issue-relations.txt](commands/issue-relations.txt) |
| Worktree 审计 | 31 task worktrees，0 cleanup candidates，1 active，expected 31 match，exit 0 | [commands/worktree-audit.txt](commands/worktree-audit.txt) |
| 外部 AX audit（个人空间） | `audit_passed=true`，295 elements，37 interactive，0 issues，0 duplicate IDs | [ax/macos-personal-workspace-audit.json](ax/macos-personal-workspace-audit.json) |
| 外部 AX audit（个人设置） | `audit_passed=true`，361 elements，48 interactive，0 issues，0 duplicate IDs | [ax/macos-personal-settings-audit.json](ax/macos-personal-settings-audit.json) |

关键自动化覆盖：

- `WorkspaceIsolationTests`：受限/缺失个人 Tab 回落、无可访问项目 enters launcher、个人工作视图切换到可访问项目并应用 `viewMode`；
- `WorkspaceDemoClientTests`：自定义 `KSHIFT_ACTOR_ID` 可读取个人 Workspace 项目与 Project snapshot；
- `WorkspaceSwiftUISourceTests`：个人 Sidebar 三段结构、Switcher 唯一性、个人设置与管理工作区入口；
- `WorkspaceLauncherVisualTests`：个人空间 home、launcher、Settings 在 Light / Dark / Accessibility 3 与窄屏下的渲染夹具。

## 边界与未覆盖

- 未发布新版客户端、未替换用户当前 `/Users/wyz/Applications/Kshift.app`，等待 PR review / 验收后再进行发布与替换。
- 未实现 #501 / #502 / #503 的文件式 Todo / Calendar / Notes 模型；本切片只修复个人空间信息架构、默认选择和设置入口。
- 真实服务端权限语义保持不变；Demo 自定义 actor 修复只影响 Demo fixture。
