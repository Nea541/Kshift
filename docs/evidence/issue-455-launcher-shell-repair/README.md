---
slug: /evidence/issue-455-launcher-shell-repair
title: Issue #455 — 新项目 Tab 壳层与 Apple 原生项目启动器重构
type: evidence
status: review
updated: "2026-12-22"
owner: "@wyz541"
keywords:
  - Workspace
  - Project Launcher
  - macOS
  - Full-Height Sidebar
  - HIG
description: 记录新项目 Tab 保持全高工作区壳层、项目列表迁入 Full-Height Sidebar、单一聚焦 Welcome 内容与完整 AX/测试证据。
---

# Issue #455 — 新项目 Tab 壳层与 Apple 原生项目启动器重构

## 结论

PASS（最终版本地实现、真实 App 走查、AX audit、视觉夹具、全量 Swift tests 与 macOS / iOS Debug build 已通过；等待 PR 合并与 `@wyz541` UX 终态验收）。

新项目 Tab 保持 Regular macOS Full-Height Sidebar 与 44pt titlebar；启动器不再使用“空 Sidebar + 主内容区两栏浏览器”的三栏结构，而是符合 Apple 原生应用习惯的：

- **Full-Height Sidebar**：Workspace Switcher → 项目搜索 → 当前工作区项目列表 → `新建项目…` / `从 GitHub 导入…` 入口。
- **单一聚焦内容区**：选中项目的居中 Welcome/Overview（图标、名称、状态、唯一主操作、紧凑项目信息 Grid）；创建项目时为原生 grouped `Form`，GitHub 导入时承接既有状态流。
- **无重复项目列表、无三栏拓扑、无每行重复蓝色“打开”按钮**。

## 根因与迭代

1. `KshiftRootView` 的 Regular macOS 全高壳层判断原本依赖 `workspace.activeModel != nil`；进入 launcher Tab 时壳层卸载，出现 standalone TabBar 与顶部空白带。
2. 第一版修复只补了空 Sidebar 和单列启动器，仍像 Web 表单；用户 UX 验收打回。
3. 第二版把项目列表和项目预览做成主内容区两栏浏览器，但叠加 Full-Height Sidebar 后形成三栏；项目预览与左侧列表重复、右侧大面积空白，用户再次判定不合格。
4. 最终版改为 Apple 原生信息架构：**把项目搜索、列表与操作迁入 Full-Height Sidebar，把主内容区收敛为单一聚焦的 Welcome/Overview 或表单/流程**。

## 最终重构结果

- `KshiftRootView` 以活动 Tab 存在判断 Regular macOS 全高壳层；`WorkspaceTabContentView` 为所有非 ready Tab 保持 `MacWorkspaceLauncherShell`，并拥有一个与 Sidebar、内容区共享的 `ProjectLauncherState`。
- `MacWorkspaceLauncherShell` 复用 226pt Sidebar、44pt titlebar、`.windowTitle` 项目 Tab、`mac-sidebar-toggle` 与系统 `.background` / `.bar`。
- `MacWorkspaceLauncherSidebarView`：
  - 顶部只保留一个 `WorkspaceSwitcherButton(style: .macSidebar)`。
  - Launcher 状态下依次显示带放大镜的搜索字段、项目标题、项目列表、以及 `新建项目…` / `从 GitHub 导入…` 入口。
  - 项目行复用 Full-Height Sidebar 的 36pt 胶囊选中态、20pt 图标列、整行点击、双击打开、右键菜单与“在新 Tab 打开”AX action。
  - 搜索字段提供清除按钮；无匹配项目时显示清晰提示。
  - 非 launcher 非 ready 状态显示明确的加载/受限/不可用状态空态，不伪造项目导航或 Snapshot。
- `ProjectLauncherView`：
  - macOS 主内容区不再包含第二列项目列表，只显示单一聚焦内容。
  - 选中项目时显示居中 Welcome/Overview：项目图标、名称、`FOCUS · 本地项目 · 已打开` 等副标题、唯一主操作（`打开项目` / `切换到项目` / `查看访问`）、紧凑项目信息 Grid（项目 Key、权限、时区、GitHub/同步）。
  - 顶部内容栏显示 `打开项目` 与当前工作区上下文；创建或 GitHub 模式下显示返回按钮、模式标题与同一上下文。
  - 创建项目使用原生 grouped `Form`（项目名称、IANA 时区、只读工作区），底部唯一 `创建项目` 主操作；macOS launcher Tab 不再显示多余的“在新 Tab 打开”开关。
  - GitHub 导入复用既有 `GitHubImportFlowView` 状态流，在主内容区呈现。
  - 空工作区 / 搜索无结果有明确 CTA；选中项目在 Create / GitHub 返回后恢复。
- `ProjectTabBar` 抑制与项目名相同的 standalone 副标题；新项目 Tab 单行显示并暴露“新项目，项目启动器”AX 标签。
- iOS / ProjectSwitcher Popover 继续使用紧凑单列回退，保留 `project-launcher`、`project-search`、`launcher-project-*`、`launcher-open-project`、`create-project-*` 等 AX identifier。
- 更新 `docs/specs/ui.md`：`UI-WS-008`、`UI-WS-009`、`UI-WS-021`、`QA-UI-024`；更新 `capabilities/ui-map.v1.json` 的 `swiftui.workspace.projects.list` surface 说明。
- 新增 `WorkspaceLauncherVisualTests`（1142pt Light / 940pt 窄屏 / 1142pt Dark / Accessibility 3）与 `WorkspaceSwiftUISourceTests` 结构回归。

## Before / After

| 场景 | Before（被 UX 打回） | After（最终版） |
| --- | --- | --- |
| 项目选择 | 空 Sidebar + 项目列表 + 项目预览三栏，重复且大片空白：![Rejected two-pane](before/rejected-two-pane.png) | Full-Height Sidebar 承载搜索/项目/操作，主区单一聚焦 Welcome：![After launcher light](after/launcher-light.png) |
| 创建项目 | 顶部大分段后再堆卡片式表单 | 左侧“新建项目…”选中，主区原生 grouped Form + 底部唯一主操作：![After create light](after/create-light.png) |
| GitHub 导入 | 主区与顶部第三层控制堆叠 | 左侧“从 GitHub 导入…”选中，主区承接既有导入流程：![After GitHub light](after/github-light.png) |
| 暗色模式 | forced dark 下内容可读性不稳定 | 系统背景、Sidebar 胶囊、分组 Form 与居中 Overview 保持克制层级：![After launcher dark](after/launcher-dark.png) |

更早的原始用户截图：[before/original-user-report.png](before/original-user-report.png)；本次打回的两栏版本：[before/rejected-two-pane.png](before/rejected-two-pane.png)。

## 真实 App 走查

使用 bundled `DemoKshiftClient`（`KSHIFT_DEMO_MODE=1`、`KSHIFT_USE_FFI=0`、`KSHIFT_ACTOR_ID=person-mia`），在最终 macOS Debug App 中走查：

| 操作 | 实际结果 |
| --- | --- |
| 打开新项目 Tab | 226pt 全高 Sidebar、44pt titlebar 保持；顶部 `workspace-switcher` 唯一；Tab 单行“新项目”。 |
| Sidebar 项目区 | Workspace Switcher 下方为项目搜索、项目列表与 `新建项目…` / `从 GitHub 导入…`，没有空 Sidebar 或第二列项目列表。 |
| 单击 Customer Follow-up | Sidebar 选中态、主区橙色图标、标题、`CUSTOMER · 本地项目` 与项目 Key 同步切换；主按钮变为“打开项目”。 |
| 双击 Customer Follow-up | 打开 Customer Follow-up 项目 Tab；项目标题、工具栏和 Board 内容加载正常。 |
| Return 打开 | 新项目 Tab 成为 key window 后按 Return，`launcher-open-project` 默认动作打开/切换到所选项目。 |
| 搜索 `zz` | Sidebar 显示“没有匹配项目”并提供清除按钮；主区显示空态与“清除搜索”/“新建项目”；清除后项目列表与选中项恢复。 |
| 创建项目 | 点击 `新建项目…`，主区显示 grouped Form；填写 `Launcher Test` 后主按钮启用，提交后 `Launcher Test` 项目 Tab 加载。 |
| Create → Back | 返回后之前选中的项目恢复，不回到空选择。 |
| GitHub 导入 | 主区展示授权/Repository/目标项目/名称/时区与提交按钮；Sidebar 项目列表持续可见。 |
| 侧边栏折叠 | 点击 `mac-sidebar-toggle` 收起 Sidebar，主区扩展到窗口右边界；再次点击恢复。 |

## AX 审计

全部由最终 Debug App 进程的外部 AX tree 使用 `scripts/audit-macos-accessibility.swift` 捕获：

| 场景 | 元素数 | 交互元素 | 结果 |
| --- | ---: | ---: | --- |
| Light launcher | 259 | 16 | PASS — 0 issues / 0 duplicate IDs / 0 missing IDs |
| Light Create Form | 258 | 19 | PASS — 0 issues / 0 duplicate IDs / 0 missing IDs |
| Light GitHub 导入 | 262 | 26 | PASS — 0 issues / 0 duplicate IDs / 0 missing IDs |
| Dark launcher | 259 | 16 | PASS — 0 issues / 0 duplicate IDs / 0 missing IDs |
| Accessibility 3 launcher | 262 | 16 | PASS — 0 issues / 0 duplicate IDs / 0 missing IDs |

审计文件：`ax/launcher-light.json`、`ax/create-light.json`、`ax/github-light.json`、`ax/launcher-dark.json`、`ax/launcher-accessibility3.json`。

## 视觉夹具

`WorkspaceLauncherVisualTests` 在固定窗口尺寸下渲染 `KshiftRootView`：

- [launcher-1142-light.png](after/fixture/launcher-1142-light.png)
- [launcher-940-light.png](after/fixture/launcher-940-light.png)
- [launcher-1142-dark.png](after/fixture/launcher-1142-dark.png)
- [launcher-1142-accessibility3.png](after/fixture/launcher-1142-accessibility3.png)

## 实际验证结果

| 检查 | 实际结果 |
| --- | --- |
| `env -u KSHIFT_ENDPOINT -u KSHIFT_CA_PATH -u KSHIFT_TOKEN KSHIFT_CARGO_OFFLINE=1 make swift-test` | PASS — FFI 5；Core 298（15 skipped）；Adapter 6；Swift Testing 7 |
| `KSHIFT_CARGO_OFFLINE=1 make mac-build` / `make ios-build` | PASS — 两个 `BUILD SUCCEEDED` |
| `WorkspaceLauncherVisualTests` | PASS — 1 test / 4 张夹具 |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| `python3 scripts/check_spec_governance.py` | PASS — 8 Active Specs / 707 unique rule IDs |
| `python3 scripts/check_docs.py` | PASS — 270 Markdown / 18 JSON / 267 unique slugs |
| `python3 scripts/check_capability_catalog.py` | PASS — 78 capabilities / 54 RPCs |
| `python3 scripts/check_ui_capability_boundaries.py` | PASS — 2 platforms / 81 mappings / 15 exceptions |
| `python3 scripts/check_reverse_coverage.py` | PASS — 78 capabilities / 54 RPCs |
| `./scripts/test-cli-contract.sh` | PASS — `CLI contract checks passed` |
| `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 455` | PASS — 0 errors / 0 warnings |
| `git diff --check` | PASS |

## 未覆盖与边界

- 真实 PostgreSQL + FFI live 集成未在本轮单独运行；全量 `make swift-test` 中 live FFI 用例按环境跳过。
- iOS 真机触控、VoiceOver 与物理设备 DPI 未人工运行；iOS Simulator Debug build 通过。
- Windows gpui 未运行；本 Issue 只改共享 SwiftUI 启动器与 macOS 壳层。
- Accessibility 3 夹具与 AX 审计完成；macOS 系统字体在本次截图捕获中未呈现明显视觉字号变化。
- 本 Issue 不新增 API、schema、Rust、proto 或持久化字段；未提前把 launcher 草稿写入权威数据。

## 工作区状态

- Worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-455-launcher-shell-repair`
- Branch：`issue/455-launcher-shell-repair`
- Evidence：本目录（Before/After、fixture、AX JSON、命令摘要、SHA256SUMS）
- 清理状态：保留 Worktree 与 branch，等待 PR 合并与 `@wyz541` 的 UX 终态验收和清理批准。
