---
slug: /evidence/issue-620-workspace-operation-guide
title: Issue #620 — Notion 式页面操作引导与 Todo 完成提示
type: evidence
status: review
updated: "2026-12-27"
owner: "@wyz541"
keywords:
  - Onboarding
  - Operation Guide
  - Notion
  - Todo
  - Apple HIG
  - SwiftUI
description: 为 Kshift 增加 Notion 式可恢复的快速上手清单与上下文操作提示，明确如何打开项目、创建/完成 Todo、恢复待处理以及打开快速编辑与详情。
---

# Issue #620 — Notion 式页面操作引导与 Todo 完成提示

## 结论

PASS（真实 `KshiftRootView` / Guide SwiftUI 夹具、真实 macOS Debug App 自动 Popover、真实 Todo 完成与进度持久化、AX audit、定向/全量 Swift tests、macOS/iOS Debug build 与静态门禁全部通过；等待 PR 合并、用户 UX 终验与清理批准）。

## 设计决策

参考 Notion 的「Getting Started + Just-in-time 提示」心智，而不是长模态 Tour：

- **入口常驻、自动出现一次**：首次设置完成/跳过后自动显示一次原生 Popover；关闭后不再自动出现，但工具栏 `?`（`workspace-guide-button`）可随时重开并保留进度。
- **清单可执行、可恢复**：5 个主题依次为切换工作视图、打开/新建项目、创建 Todo、完成 Todo、快速编辑与详情；每一行有完成圆圈、说明与上下文动作，顶部显示 `已完成 n/5` 和系统 ProgressView。
- **真实行为驱动打勾**：打开具体项目、切换工作视图、`saveTask` 新建成功、`toggleDone` 从未完成变为已完成、选择任务行/打开快速编辑后自动完成对应主题；保存失败、取消或恢复待处理不会误打勾。用户也可手动切换 Checkbox。
- **Notion 式上下文提示条**：首次进入个人主页、个人聚合视图与具体项目的看板/工作列表/日历/人员排期时，在内容顶部显示一条可关闭的原生提示；关闭后该 surface 不再重复。
- **准确的个人空间只读语义**：个人空间看板提示明确写「这里是个人项目的只读汇总。点击 + 打开具体项目后，在看板卡片左侧点击圆圈即可完成；再点一次恢复为待处理」，不把聚合视图伪装成可写入口。
- **Apple HIG 表面**：原生 Popover、系统文字层级、Divider、ProgressView、系统绿色完成符号和标准按钮；无渐变、玻璃大卡片、营销插画或全屏遮罩。
- **自动化兼容**：Demo / UI 状态重置默认抑制自动 Popover 与 tip，保持既有截图和 UI 测试语义；`KSHIFT_WORKSPACE_GUIDE=1` 显式展示验收。正常首次安装不设置该变量。

## Before / After

### Before

旧版个人主页没有页面操作入口、Todo 完成方式说明或上下文提示，用户进入后只能自行摸索。

- [Before — 旧版个人主页无操作引导](before/personal-home-no-operation-guide.png)

### After

- [After — 真实 Debug App 自动 Popover 初始态 0/5](after/workspace-guide-popover-real-initial.png)
- [After — 真实 Debug App：打开项目并完成一个 Todo 后自动进度 2/5](after/workspace-guide-popover-real-progress.png)
- [After — 真实 Debug App：关闭 Popover 后的个人主页上下文提示](after/workspace-guide-tip-real-personal-launcher.png)
- [After — 真实 Debug App：完成 Todo 后的项目看板](after/project-board-after-todo-completion-real.png)
- [After — Popover 420 Light 夹具](after/workspace-guide-popover-420-light.png)
- [After — Popover 420 Dark 夹具](after/workspace-guide-popover-420-dark.png)
- [After — Popover 420 Accessibility 3 夹具](after/workspace-guide-popover-420-accessibility3.png)
- [After — 个人主页提示条 1142 Light](after/workspace-guide-tip-personal-launcher-1142-light.png)
- [After — 个人主页提示条 940 窄窗](after/workspace-guide-tip-personal-launcher-940-light.png)
- [After — 个人空间看板只读汇总提示：明确如何在具体项目中完成 Todo](after/workspace-guide-tip-personal-board-1142-light.png)

## 真实 App 验收路径

Debug App 使用隔离 defaults suite 与 Demo client：

```text
KSHIFT_DEMO_MODE=1
KSHIFT_USE_FFI=0
KSHIFT_ACTOR_ID=person-mia
KSHIFT_UI_TEST_DEFAULTS_SUITE=kshift.acceptance.620.guide
KSHIFT_RESET_PLANNER_VIEW_STATE=1
KSHIFT_PERSONAL_ONBOARDING=0
KSHIFT_WORKSPACE_GUIDE=1
```

实际结果：

1. 启动后自动显示原生 `workspace-guide-popover`，初始 `已完成 0/5`；291 elements / 25 interactive，0 issue / 0 duplicate / 0 missing。
2. 触发 `workspace-guide-dismiss` 后 Popover 关闭，个人主页显示 `workspace-guide-tip-personalLauncher`；260 elements / 16 interactive，0 issue / 0 duplicate / 0 missing。
3. 触发 `launcher-open-project` 打开具体项目，再触发 `toggle-task-task-launch-brief` 完成 Todo；重新打开 `workspace-guide-button` 后进度为 `已完成 2/5`，`workspace-guide-checkbox-openProject` 与 `workspace-guide-checkbox-completeTodo` 的 AX value 均为 `已完成`，其余 3 项为 `未完成`。
4. 不重置 defaults suite 再启动：Popover 不自动弹出（`workspace-guide-button`、`new-project-tab`、`workspace-switcher` 可达，290 elements / 34 interactive，0 issue）；手动点击 `workspace-guide-button` 后进度仍为 `已完成 2/5`，证明本机按 actor 持久化。
5. `workspace-guide-tip-personalBoard` 夹具明确显示只读汇总与「打开具体项目后点击卡片左侧圆圈」；`workspace-guide-tip-personalLauncher` 在 940 窄窗完整换行，无按钮压缩/文字截断。

证据：

- [Guide 初始 AX JSON](after/ax/guide-initial.json)
- [Tip AX JSON](after/ax/guide-tip.json)
- [不重置重启动 AX JSON](after/ax/guide-relaunch.json)
- [真实操作后的 2/5 AX 文本](after/ax/guide-progress-ax.txt)

## 实现摘要

- `Sources/KshiftUI/Workspace/WorkspaceGuideModels.swift`
  - 新增 `WorkspaceGuideTopic`（5 个主题）、`WorkspaceGuideSurface`（9 类上下文）、`WorkspaceGuideTip` / `WorkspaceGuideTipAction`。
  - 新增按 actor 持久化的 `WorkspaceGuideStore`：清单已看、主题完成、surface 提示关闭与自动化 suppress。
  - 新增 `WorkspaceGuideRecorder` 环境闭包，将真实交互事件回传给 WorkspaceModel。
- `Sources/KshiftUI/Workspace/WorkspaceGuideViews.swift`
  - 新增 `WorkspaceGuideButton`（工具栏 `?` + Popover）、`WorkspaceGuidePopover`（进度、Checkbox 清单、动作）、`WorkspaceGuideTipBar`（页面顶部上下文提示）。
- `Sources/KshiftUI/Workspace/WorkspaceModel.swift`
  - 新增 guide 呈现状态、进度、tip surface 状态、手动/自动完成、动作路由、`openProjectLauncherFromGuide()` 与持久化刷新。
- `Sources/KshiftUI/KshiftRootView.swift` / `ProjectTabBar.swift`
  - ProjectTabBar / Mac titlebar 接入 `workspace-guide-button`；个人主页、个人聚合视图与具体项目视图接入 `WorkspaceGuideTipBar`；TaskCard / WorkListRow / TaskEditor 的真实操作通过环境 recorder 打勾。
- `Sources/KshiftUI/TaskCard.swift` / `TaskEditorView.swift` / `WorkList/WorkListRow.swift`
  - `toggleDone` 成功完成 Todo、`saveTask` 新建成功、选择任务行与开放快速编辑记录对应 guide 主题；失败/取消/恢复待处理不误完成。
- `Sources/KshiftUI/RuntimeEnvironment.swift`
  - 注入同一 defaults suite 的 `WorkspaceGuideStore`；自动化 reset/demo 默认 suppress，`KSHIFT_WORKSPACE_GUIDE=1` 显式验收。
- `docs/specs/ui.md`
  - 新增 `UI-WS-026`、`UI-WS-027`、`QA-UI-038`；Spec governance 当前 8 Active specs / 807 unique rules。

## 实际验证结果

| 检查 | 实际结果 | 证据 |
| --- | --- | --- |
| Workspace 单元测试 | `WorkspaceIsolationTests` 34/34 | [workspace-isolation-tests.txt](commands/logs/workspace-isolation-tests.txt) |
| Source 契约测试 | `WorkspaceSwiftUISourceTests` 15/15 | [workspace-source-tests.txt](commands/logs/workspace-source-tests.txt) |
| Task Card 回归 | `BoardTaskCardPresentationTests` 8/8 | [task-card-tests.txt](commands/logs/task-card-tests.txt) |
| SwiftUI 视觉夹具 | `WorkspaceLauncherVisualTests` 6/6 | [visual-fixtures.txt](commands/logs/visual-fixtures.txt) |
| 全量 Swift tests | Core 399（22 skipped）/ Adapter 20 / Swift Testing 7，0 failures | [swift-test.txt](commands/logs/swift-test.txt) |
| 真实 App Guide AX | 291 elements / 25 interactive，0 issue / 0 duplicate / 0 missing | [guide-initial.json](after/ax/guide-initial.json) |
| 真实 App Tip AX | 260 elements / 16 interactive，0 issue / 0 duplicate / 0 missing | [guide-tip.json](after/ax/guide-tip.json) |
| 真实 App 重载 AX | 290 elements / 34 interactive，0 issue / 0 duplicate / 0 missing | [guide-relaunch.json](after/ax/guide-relaunch.json) |
| 真实操作进度 | 打开项目 + 完成 Todo 后 `已完成 2/5`；重启后仍为 2/5 | [guide-progress-ax.txt](after/ax/guide-progress-ax.txt) |
| macOS Debug build | `** BUILD SUCCEEDED **` | [macos-build.txt](commands/logs/macos-build.txt) |
| iOS Debug build | `** BUILD SUCCEEDED **` | [ios-build.txt](commands/logs/ios-build.txt) |
| R0 静态门禁 | `R0 checks passed` | [check-r0.txt](commands/logs/check-r0.txt) |
| Spec governance | `Spec-first governance: OK`；8 Active specs / 807 unique rules | [spec-governance.txt](commands/logs/spec-governance.txt) |
| Docs | `308 Markdown / 18 JSON / 305 unique slugs` | [check-docs.txt](commands/logs/check-docs.txt) |
| Capability catalog | 78 capabilities / 54 RPCs | [capability-catalog.txt](commands/logs/capability-catalog.txt) |
| Platform boundaries | `Platform boundary check passed` | [platform-boundaries.txt](commands/logs/platform-boundaries.txt) |
| Reverse coverage | 78 capabilities / 54 RPCs / reverse coverage passed | [reverse-coverage.txt](commands/logs/reverse-coverage.txt) |
| Issue relations | `PASS #620`，0 error / 0 warning | [issue-relations.txt](commands/logs/issue-relations.txt) |
| Diff check | 无输出 | [git-diff-check.txt](commands/logs/git-diff-check.txt) |

## 边界与未覆盖

- 不改变 Todo 完成/创建、个人聚合只读、Workspace/Project 权限或协议；引导状态只写本地客户端偏好。
- 本轮未运行会连接真实 PostgreSQL 的 live Rust FFI integration；本地全量 Swift tests 通过关闭外部 `KSHIFT_ENDPOINT` 执行，Core 22 skipped 包含当前环境既有 benchmark/live 跳过与 live server 测试跳过。
- 未运行全量 iOS UI suite；macOS/iOS Debug build、SwiftUI 视觉夹具、真实 macOS Debug App Popover / Tip / Todo 完成 / 重启持久化路径已运行，iOS compact 共用同一 `WorkspaceGuideButton` / `WorkspaceGuidePopover` 组件并由源契约与 build 覆盖。
- Worktree 与 branch 暂保留，等待用户验收与 `@wyz541` 明确清理批准。
