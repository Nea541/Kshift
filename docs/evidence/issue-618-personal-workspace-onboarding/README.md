---
slug: /evidence/issue-618-personal-workspace-onboarding
title: Issue #618 — 首次安装个人空间设置引导
type: evidence
status: review
updated: "2026-12-27"
owner: "@wyz541"
keywords:
  - Onboarding
  - Workspace
  - Personal Space
  - Apple HIG
  - SwiftUI
  - macOS
  - iOS
description: 首次进入可编辑个人 Workspace 时显示原生分组设置引导，支持名称、标识颜色与主题配置，并在权威保存成功后持久化本机完成态。
---

# Issue #618 — 首次安装个人空间设置引导

## 结论

PASS（真实 `KshiftRootView` SwiftUI 夹具、真实 macOS Debug App 首次启动 / 名称保存 / AX audit、定向与全量 Swift tests、macOS/iOS Debug build 与静态门禁全部通过；等待 PR 合并、用户 UX 终验与清理批准）。

## 设计与行为

- 首次进入可编辑的个人 Workspace 时，`KshiftRootView` 在 bootstrap 完成后直接显示全窗口原生「设置你的个人空间」引导，不先闪出默认主页或空项目页。
- 引导采用系统背景和原生 grouped `Form` / `Section` / `LabeledContent` / `TextField` / `Picker`，没有渐变、玻璃卡片、营销插画、自定义胶囊或大圆角容器。
- 引导只聚焦三项：
  - 个人空间名称：预填当前权威名称，按既有合同校验为 1–120 字符。
  - 标识颜色：原生菜单 Picker，提供蓝 / 紫 / 粉 / 橙 / 绿 / 石墨语义色板。
  - 外观主题：跟随系统 / 浅色 / 深色，直接写入既有 `KshiftAppearancePreferences.themeModeKey`。
- 主操作「开始使用」：名称或颜色发生变化时调用既有 `ExecuteWorkspaceCommand.updateWorkspace`；只有权威成功后才写入完成态并进入主页。保持默认值时直接完成，不发送无意义写命令。
- 次操作「稍后设置」：不修改 Workspace，只写入设备本地完成态并进入个人空间主页；之后仍可从个人设置中的「管理个人空间…」修改。
- 非法名称或服务端失败保留引导、草稿和主题选择，并显示中文错误；不写入完成态，不伪装成功。
- `WorkspaceOnboardingStore` 按 `actorID` 隔离保存本地完成版本。正常首次安装（没有本地完成记录）展示；再次启动不重复；不同 actor 或清除本地偏好后独立判断。
- 个人空间名称保存后，Workspace Switcher、个人空间 Tab、macOS titlebar 与 Settings 均读取当前权威名称，不再硬编码旧显示。
- 现有 Demo / UI 自动化使用 `KSHIFT_RESET_PLANNER_VIEW_STATE=1` 或测试 suite 时默认将引导视为已完成，保持既有截图与测试语义；`KSHIFT_PERSONAL_ONBOARDING=1` 显式请求首次引导验收。正常生产启动不设置该变量，因此真实首次安装按本地完成态展示引导。

## Before / After

### Before

旧版首次启动直接进入默认名为「个人空间」的项目主页，没有个人空间命名、颜色或外观设置引导。

- [Before — 实际 main Debug App：首次启动直接进入个人空间主页](before/personal-home-no-onboarding.png)

### After

- [After — 真实 Debug App 首次启动：原生个人空间设置引导](after/personal-onboarding-real.png)
- [After — 1142 Light 视觉夹具](after/personal-onboarding-1142-light.png)
- [After — 1142 Dark 视觉夹具](after/personal-onboarding-1142-dark.png)
- [After — 1142 Accessibility 3 视觉夹具](after/personal-onboarding-1142-accessibility3.png)
- [After — 940 窄窗视觉夹具](after/personal-onboarding-940-light.png)
- [After — 真实 Debug App：保存名称「Mia Studio」后立即同步到 Switcher、Tab 与 titlebar](after/personal-workspace-renamed-real.png)
- [After — 引导完成后的个人空间主页回归](after/personal-home-1142-light.png)

真实 Debug App 首次引导 AX audit：240 elements / 8 interactive，`audit_passed=true`，0 issue、0 duplicate identifier、0 missing identifier；`personal-onboarding`、`personal-onboarding-title`、`personal-onboarding-name`、`personal-onboarding-color`、`personal-onboarding-theme`、`personal-onboarding-submit`、`personal-onboarding-skip` 全部可达。

真实 App 交互证据证明：

1. 通过 Accessibility 编辑 `personal-onboarding-name` 为 `Mia Studio` 并执行确认；
2. 触发 `personal-onboarding-submit` 后引导关闭；
3. `workspace-switcher` 的 AX description 更新为「切换工作区，当前 Mia Studio，个人，个人 · 所有者」；
4. 本地 onboarding store 写入完成版本 `1`；
5. 真实窗口截图中 Switcher、Tab 与 titlebar 均显示 `Mia Studio`。

- [AX JSON](after/ax/onboarding.json)
- [名称保存与 Switcher 更新证据](after/ax/rename-proof.txt)
- [本地完成态证据](after/ax/onboarding-store.txt)
- [真实 App capture metrics](after/onboarding-capture-metrics.json)

## 实现摘要

- `Sources/KshiftUI/Workspace/PersonalWorkspaceOnboardingView.swift`
  - 新增首次个人空间设置引导：原生 grouped Form、名称输入、颜色 Picker、主题 Picker、inline error、开始使用与稍后设置。
  - Regular macOS/iPadOS 居中呈现，compact iPhone 全屏自适应；Light / Dark / Accessibility 3 与窄窗不裁切。
- `Sources/KshiftUI/Workspace/WorkspaceModels.swift`
  - 新增 `WorkspaceOnboardingStore.currentVersion = 1`，按 actor 持久化本地完成版本。
- `Sources/KshiftUI/Workspace/WorkspaceModel.swift`
  - 新增 `shouldPresentPersonalOnboarding`、`completePersonalWorkspaceOnboarding(name:colorHex:)`、`skipPersonalWorkspaceOnboarding()`。
  - bootstrap / Workspace transition 后仅在可编辑个人 Workspace 且本地未完成时展示；团队、legacy/不可编辑、无 Workspace 不展示。
  - 名称或颜色权威保存后同步刷新个人聚合模型与所有名称显示。
- `Sources/KshiftUI/KshiftRootView.swift`
  - 在引导未完成时以 onboarding 视图替换 Workspace shell，同时保留根级主题、语言、tint、bootstrap 与生命周期任务。
- `Sources/KshiftUI/RuntimeEnvironment.swift`
  - 在同一 defaults suite 注入 `WorkspaceOnboardingStore`；保留 Demo / 测试状态重置兼容，并支持 `KSHIFT_PERSONAL_ONBOARDING=1` 显式验收引导。
- `Sources/KshiftUI/Workspace/ProjectTabBar.swift`、`MacWorkspaceShell.swift`
  - 个人空间标题读取当前权威 Workspace 名称，空值才使用本地化回退。
- `docs/specs/ui.md`
  - 新增 `UI-WS-024`、`UI-WS-025` 与 `QA-UI-037`；Spec governance 当前 8 Active specs / 804 unique rules。

## 实际验证结果

| 检查 | 实际结果 | 证据 |
| --- | --- | --- |
| Workspace 单元测试 | `WorkspaceIsolationTests` 30/30 | [workspace-isolation-tests.txt](commands/logs/workspace-isolation-tests.txt) |
| Source 契约测试 | `WorkspaceSwiftUISourceTests` 14/14 | [workspace-source-tests.txt](commands/logs/workspace-source-tests.txt) |
| SwiftUI 视觉夹具 | `WorkspaceLauncherVisualTests` 5/5，生成 onboarding Light / Dark / Accessibility 3 / 940 与既有主页回归 | [visual-fixtures.txt](commands/logs/visual-fixtures.txt) |
| 全量 Swift tests | Core 393（21 skipped）/ Adapter 20 / Swift Testing 7，0 failures | [swift-test.txt](commands/logs/swift-test.txt) |
| 真实 App AX audit | 240 elements / 8 interactive；0 issue、0 duplicate、0 missing | [onboarding.json](after/ax/onboarding.json) |
| 真实 App 名称保存 | `Mia Studio` 经 `workspace.update` 成功后 Switcher、Tab、titlebar 同步更新；完成态 = 1 | [rename-proof.txt](after/ax/rename-proof.txt) / [onboarding-store.txt](after/ax/onboarding-store.txt) |
| macOS Debug build | `** BUILD SUCCEEDED **` | [macos-build.txt](commands/logs/macos-build.txt) |
| iOS Debug build | `** BUILD SUCCEEDED **` | [ios-build.txt](commands/logs/ios-build.txt) |
| R0 静态门禁 | `R0 checks passed` | [check-r0.txt](commands/logs/check-r0.txt) |
| Spec governance | `Spec-first governance: OK`；8 Active specs / 804 unique rules | [spec-governance.txt](commands/logs/spec-governance.txt) |
| Docs | 307 Markdown / 18 JSON / 304 unique slugs | [check-docs.txt](commands/logs/check-docs.txt) |
| Capability catalog | 78 capabilities / 54 RPCs | [capability-catalog.txt](commands/logs/capability-catalog.txt) |
| Platform boundaries | `Platform boundary check passed` | [platform-boundaries.txt](commands/logs/platform-boundaries.txt) |
| Reverse coverage | 78 capabilities / 54 RPCs / reverse coverage passed | [reverse-coverage.txt](commands/logs/reverse-coverage.txt) |
| Issue relations | `PASS #618`，0 error / 0 warning | [issue-relations.txt](commands/logs/issue-relations.txt) |
| Diff check | 无输出 | [git-diff-check.txt](commands/logs/git-diff-check.txt) |

## 边界与未覆盖

- 不新增账号、登录、云同步、头像上传、成员邀请、Workspace 删除或协议字段；复用的 Workspace 名称/颜色规则与 `workspace.update` 合同保持不变。
- 本轮未运行会连接真实 PostgreSQL 的 live Rust FFI integration；本地全量 Swift tests 明确关闭外部 `KSHIFT_ENDPOINT` 后执行，Core 21 skipped 包含既有 20 项 benchmark/live 跳过与该项 live server 跳过。
- 未运行全量 iOS UI suite；macOS/iOS Debug build、SwiftUI 视觉夹具、真实 macOS Debug App 首次启动、AX audit 与名称保存路径已运行，iOS compact 共用同一 `PersonalWorkspaceOnboardingView` 且由源契约与 build 覆盖。
- Worktree 与 branch 暂保留，等待用户验收与 `@wyz541` 明确清理批准。
