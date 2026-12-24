---
slug: /evidence/issue-589-personal-work-view-context
title: Issue #589 — 个人空间工作视图不得自动打开或切换项目
type: evidence
status: review
updated: "2026-12-24"
owner: "@wyz541"
keywords:
  - Workspace
  - Personal Workspace
  - Project Tabs
  - WorkspacePreferences
  - Migration
  - macOS
  - iOS
description: 修复个人空间默认落地和点击工作视图时自动打开或切换项目的问题，并记录真实 macOS Before/After、旧偏好迁移、AX、iOS UI 与构建验证。
---

# Issue #589 — 个人空间工作视图不得自动打开或切换项目

## 结论

PASS（实现、真实 macOS 完整走查、旧偏好迁移、Light / Dark 截图、外部 AX 审计、全量 Swift tests、macOS / iOS Debug build、定向 iOS UI 回归与 R0 门禁均通过；等待 PR 合并与 UX 终态验收）。

个人空间现在是独立的 Workspace 上下文：

- 无历史偏好时默认激活「个人空间」主页，不自动打开项目；
- 点击「人员排期 / 工作列表 / 看板 / 日历」不会创建、打开或切换项目 Tab；
- 当前 Tab 是个人主页或非就绪态时，只记录待应用视图；显式打开项目后才应用；
- 当前已有就绪个人项目时，点击工作视图只更新该项目 `viewMode`；
- v0.5.0 已持久化的单一自动项目 Tab 会保留但改为未激活，并一次性激活个人空间主页。

## 根因与修正

1. **工作视图触发项目打开**：`WorkspaceModel.openPersonalWorkView` 曾调用 `openProject(personalAccessibleProjects.first, behavior: .currentTab)`，导致点击工作视图直接打开或切到 `Launch Room`。现在该方法不再调用 `openProject`：就绪个人项目只修改 `viewMode`，其他状态只写入 `pendingPersonalViewMode`。
2. **首次恢复仍自动选项目**：`restoreTabs` 曾在个人 Workspace 无历史 Tab 时选用首个可访问项目。现在个人 Workspace 默认创建并激活 launcher / 个人空间主页；团队 Workspace 保持原行为。
3. **旧偏好迁移**：`WorkspacePreferences` 新增可选 `personalHomeVersion`。首次加载 v0.5.0 旧偏好（缺少该字段）时保留已有项目 Tab，插入或复用个人空间主页 Tab 并激活主页，随后写回 `personalHomeVersion = 1`。
4. **显式打开路径**：只有项目列表/启动器、已存在项目 Tab 的显式激活，才切换项目；待应用视图在切换后消费并清空。
5. **Sidebar 语义**：个人主页未选择工作视图时不再默认高亮「人员排期」；点击工作视图后仅显示待应用选择态，不改变项目 Tab。
6. **Tab 文案**：个人 Workspace 的 launcher Tab 显示「个人空间」，AX label 为「个人空间，个人空间主页」。

## Before / After

| 场景 | Before（v0.5.0） | After（本 Issue Debug App） |
| --- | --- | --- |
| 个人空间首次进入 | ![个人空间自动打开 Launch Room](before/macos-personal-workspace-default-opens-project.png) | ![个人空间主页](after/macos-fresh-personal-home-light.png) |
| 点击工作视图 | ![点击人员排期后仍打开 Launch Room](before/macos-personal-work-view-opens-launch-room.png) | ![点击工作视图后仍停留个人主页](after/macos-work-view-stays-home-light.png) |
| 旧 v0.5.0 偏好迁移 | 旧偏好中的 `Launch Room` 直接成为活动 Tab | ![保留项目 Tab 但激活个人主页](after/macos-migration-personal-home-light.png) |
| 显式打开项目 | 无显式/隐式区分 | ![显式打开后应用待处理日历视图](after/macos-explicit-project-applies-calendar-light.png) |

真实 App 走查条件：

- Before：本机安装的 v0.5.0，`KSHIFT_DEMO_MODE=1`、`KSHIFT_USE_FFI=0`、隔离 `KSHIFT_UI_TEST_DEFAULTS_SUITE`、无历史偏好；
- After：本 Issue worktree 的 Debug App，同一 Demo actor；迁移场景先写入与 v0.5.0 实际格式一致的 `Launch Room` 个人项目 Tab 偏好；
- Light 与 Dark 分别通过 `-kshift.appearance.themeMode light|dark` 启动；
- 截图为真实 `CGEvent` 点击后的窗口捕获，数据来自 [macos-personal-work-view-verify.swift](commands/macos-personal-work-view-verify.swift)。

### 真实迁移状态结果

| 步骤 | Light | Dark | Fresh |
| --- | --- | --- | --- |
| 初始 Tab | 个人空间主页（活动）+ Launch Room（未激活，保留） | 同 Light | 仅个人空间主页 |
| 点击「日历」 | 仍为个人空间主页；Tab 数量不变；无项目内容 | 同 Light | 同 Light |
| 显式点击 Launch Room | 激活 Launch Room，旧 Tab 复用，应用日历视图 | 同 Light | 当前 Tab 打开项目并应用日历视图 |
| 返回项目启动器 | 个人空间主页重新激活 | 同 Light | 新建并激活个人空间主页 |
| 存在未激活就绪项目时点击「人员排期」 | 仍停留个人空间主页，不切换到该项目 | 同 Light | 同 Light |

机器可读结果：[Light](after/macos-migration-verify-light.json)、[Dark](after/macos-migration-verify-dark.json)、[Fresh](after/macos-fresh-verify-light.json)、[Before](before/macos-personal-work-view-verify.json)。

### 视觉夹具

- [personal-home Light](after/visual-fixtures/personal-home-1142-light.png)
- [personal-home Dark](after/visual-fixtures/personal-home-1142-dark.png)
- [personal-home Accessibility 3](after/visual-fixtures/personal-home-1142-accessibility3.png)
- [launcher 940 Light](after/visual-fixtures/launcher-940-light.png)

## AX 审计

使用 `scripts/audit-macos-accessibility.swift` 在真实 App 上审计外部 AX tree：

| 场景 | 元素数 | 交互元素 | 结果 |
| --- | ---: | ---: | --- |
| Before Light | 292 | 36 | PASS — 0 issues / 0 duplicate IDs |
| After Light（迁移后） | 253 | 19 | PASS — 0 issues / 0 duplicate IDs |
| After Dark（迁移后） | 261 | 19 | PASS — 0 issues / 0 duplicate IDs |
| After Fresh Light | 261 | 19 | PASS — 0 issues / 0 duplicate IDs |

证据：[Before](ax/macos-before.json)、[After Light](ax/macos-after-light.json)、[After Dark](ax/macos-after-dark.json)、[After Fresh](ax/macos-after-fresh.json)。

## 实际验证结果

| 检查 | 实际结果 | 证据 |
| --- | --- | --- |
| Workspace 定向 tests | `WorkspaceIsolationTests` 16/16；`WorkspaceSwiftUISourceTests` 11/11 | [swift-test.txt](commands/swift-test.txt) |
| 全量 Swift tests | Core 371（19 skipped）/ Adapter 20 / Swift Testing 7，0 failures | [swift-test.txt](commands/swift-test.txt) |
| 视觉夹具 | `WorkspaceLauncherVisualTests` 3/3 | [visual-fixtures.txt](commands/visual-fixtures.txt) |
| macOS Debug build | `** BUILD SUCCEEDED **` | [mac-build.txt](commands/mac-build.txt) |
| iOS Debug build | `** BUILD SUCCEEDED **` | [ios-build.txt](commands/ios-build.txt) |
| iOS 定向 UI 回归 | 4/4：个人空间默认主页与显式打开、二 Tab 项目启动器、Popover 编辑、Plan Depth | [ios-ui-tests.txt](commands/ios-ui-tests.txt) |
| R0 静态门禁 | `R0 checks passed` | [check-r0.txt](commands/check-r0.txt) |
| Spec / Docs | Spec governance OK；294 Markdown / 18 JSON | [spec-docs.txt](commands/spec-docs.txt) |
| CLI contract | `CLI contract checks passed` | [cli-contract.txt](commands/cli-contract.txt) |
| Issue 关系 | `PASS #589`，0 error / 0 warning | [issue-relations.txt](commands/issue-relations.txt) |
| `git diff --check` | PASS | 本次提交前检查 |

补充：首次直接执行 `make swift-test` 时，环境变量指向的本机 live server 未监听（`KSHIFT_ENDPOINT=https://localhost:7443`），导致既有 live FFI 集成测试连接失败；取消 live 环境变量后重新执行全量测试，371 个 Core tests 全部通过（19 个需显式环境的测试跳过）。

## 变更文件

- `Sources/KshiftUI/Workspace/WorkspaceModels.swift`：`WorkspacePreferences.personalHomeVersion`。
- `Sources/KshiftUI/Workspace/WorkspaceModel.swift`：个人主页默认/迁移、待应用工作视图、显式打开消费逻辑。
- `Sources/KshiftUI/Workspace/MacWorkspaceShell.swift`：个人 launcher Sidebar 使用统一工作视图选择态。
- `Sources/KshiftUI/Workspace/ProjectTabBar.swift`：个人空间主页 Tab 标题与 AX label。
- `Tests/KshiftCoreTests/WorkspaceIsolationTests.swift`：默认主页、不切项目、pending、迁移与幂等覆盖。
- `Tests/KshiftCoreTests/WorkspaceSwiftUISourceTests.swift`：源码契约回归。
- `Tests/KshiftCoreTests/WorkspaceLauncherVisualTests.swift`：视觉夹具改为真实默认个人主页。
- `Apps/KshiftIOSUITests/KshiftPersonalHomeUITestSupport.swift`：iOS UI 测试显式项目打开辅助。
- `Apps/KshiftIOSUITests/KshiftProjectTabsUITests.swift`：新增个人空间独立性与显式打开回归。
- `Apps/KshiftIOSUITests/KshiftIOSUITests.swift`、`KshiftPlanDepthUITests.swift`、`KshiftVoiceOverProbeUITests.swift`：把依赖旧自动项目打开的测试改为显式打开。
- `docs/specs/ui.md`：更新 `UI-WS-022`、`QA-UI-035`。

## 边界与未覆盖

- 本轮未发布新版本、未替换 `/Users/wyz/Applications/Kshift.app`；当前安装版本仍为 v0.5.0，后续按 KS-RELEASE 发布新 patch。
- 未运行全量 iOS UI suite 与真机触控 / VoiceOver；运行了与本变更直接相关的 4 个定向 iOS Simulator UI tests，且 UI test target 全量编译通过。
- 团队 Workspace 行为未变；本轮只调整个人 Workspace 的默认落点、工作视图点击与偏好迁移。
