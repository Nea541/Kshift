---
slug: /evidence/issue-455-launcher-shell-repair
title: Issue #455 — 新项目 Tab 壳层修复与原生项目浏览器重构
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
description: 记录新项目 Tab 保持全高工作区壳层、Workspace Switcher 唯一入口、原生两栏项目浏览器、创建项目 grouped Form、GitHub 导入与完整 AX/测试证据。
---

# Issue #455 — 新项目 Tab 壳层修复与原生项目浏览器重构

## 结论

PASS（本地实现、真实 App 走查、AX audit、视觉夹具、全量 Swift tests 与 macOS / iOS Debug build 已通过；等待 PR 合并与 `@wyz541` UX 终态验收）。

新项目 Tab 不再丢失 Regular macOS Full-Height Sidebar 与 44pt titlebar；启动器从“顶部大分段 + 孤立表单 + 每行蓝色打开按钮”重构为原生两栏项目浏览器：**左侧项目列表与搜索、右侧选中项目预览与唯一主操作**。新建项目使用原生 grouped `Form`，GitHub 导入在右侧承接既有状态流；iOS / 项目切换 Popover 继续使用紧凑单列回退。

## 根因

1. `KshiftRootView` 中的 `usesFullHeightMacShell` 依赖 `workspace.activeModel != nil`。进入新项目 Tab 时 `activeModel == nil`，整块全高壳层卸载，退回顶部 WorkspaceSwitcher + standalone `ProjectTabBar` + 单列内容，导致截图中的顶层层级、空白带和布局跳跃。
2. standalone `ProjectTabChip` 在 launcher 状态下同时显示 `projectName` 和 `state.title`，两者都是“新项目”，形成重复副标题。
3. 旧 `ProjectLauncherView` 用大分段 Picker 切换“已有项目 / 创建项目 / GitHub 导入”，每行重复高亮蓝色“打开”按钮，内容固定在 720pt 宽度中，大量无意义空白；缺少原生项目浏览器的选择、预览与单一主操作层级。

## 重构结果

- `KshiftRootView` 的 Regular macOS 判断改为活动 Tab 存在即使用全高壳层；`WorkspaceTabContentView` 对 launcher / idle / loading / restricted / unavailable / failed 使用 `MacWorkspaceLauncherShell`。
- `MacWorkspaceLauncherShell` 复用当前 226pt Sidebar、44pt titlebar、`.windowTitle` 项目 Tab、`mac-sidebar-toggle` 与系统背景；无活动模型时 Sidebar 顶部只有 `WorkspaceSwitcherButton(style: .macSidebar)`，中部显示明确的未打开项目空态，不伪造项目导航或 Snapshot。
- `ProjectTabBar` 为 launcher Tab 提供“新项目，项目启动器” AX 标签，并抑制与项目名相同的第二行副标题；`新项目` Tab 单行显示。
- Regular macOS launcher Tab 使用两栏项目浏览器：
  - 左栏：项目标题与数量、原生搜索框、可访问项目列表、单行选中态、`新建项目` / `GitHub 导入` 入口、当前工作区上下文。
  - 右栏：选中项目图标、名称副标题、项目信息 Grid（工作区、Key、权限、时区、GitHub/同步）、受限项目提示与唯一主操作。
  - 支持单击选择、双击打开、Return 打开、右键菜单、`在新 Tab 打开` AX action；无结果与空工作区有明确恢复入口。
  - 选中项目在进入 Create / GitHub 后返回时恢复；搜索清除后恢复列表。
- `新建项目` 切换为右栏原生 grouped `Form`：项目名称、IANA 时区、只读工作区，底部唯一 `创建项目` 主操作；不再在 macOS launcher Tab 中显示多余的“在新 Tab 打开”开关。
- `GitHub 导入` 在右栏承接既有 `GitHubImportFlowView`，保留授权、Repository 搜索与选择、创建/导入到已有项目、binding 与回填状态；macOS 不再在顶部堆叠第三层控制。
- iOS / ProjectSwitcher Popover 的单列回退保留，仍可通过分段入口访问已有项目、创建项目、GitHub 导入；`project-launcher`、`project-search`、`launcher-project-*`、`launcher-open-project`、`create-project-*` 等 AX identifier 保持唯一。
- 更新 `docs/specs/ui.md`：`UI-WS-008`、`UI-WS-009`、新增 `UI-WS-021` 与 `QA-UI-024`；更新 `capabilities/ui-map.v1.json` 的 `swiftui.workspace.projects.list` surface 说明。
- 新增 `WorkspaceLauncherVisualTests`（1142pt Light / 940pt 窄屏 / 1142pt Dark / Accessibility 3 夹具）与 `WorkspaceSwiftUISourceTests` 结构回归。

## Before / After

| 场景 | Before | After |
| --- | --- | --- |
| 新项目 Tab 壳层 | 全高 Sidebar 消失、standalone TabBar 下移、顶部空白 | 全高 Sidebar 保持，Workspace Switcher 唯一，Tab 单行：![After launcher light](after/launcher-light.png) |
| 已有项目 | 单列悬浮表单、每行蓝色“打开”按钮、大片空白 | 两栏项目浏览器，左侧选择/搜索，右侧预览与唯一主操作：![After launcher light](after/launcher-light.png) |
| 创建项目 | 简单输入卡片与开关 | 原生 grouped Form，仅保留项目字段、工作区和底部主操作：![After create light](after/create-light.png) |
| GitHub 导入 | 顶部第三层大分段后再堆表单 | 右栏原生导入状态流，左侧项目列表保持不变：![After GitHub light](after/github-light.png) |
| 暗色模式 | forced dark 下内容可读性不稳定 | 内容、Sidebar、选择态与 Form 均使用系统背景/材质：![After launcher dark](after/launcher-dark.png) |

用户原始截图：[before/user-report.png](before/user-report.png)。

## 真实 App 走查

使用 bundled `DemoKshiftClient`（`KSHIFT_DEMO_MODE=1`、`KSHIFT_USE_FFI=0`、`KSHIFT_ACTOR_ID=person-mia`），在 macOS Debug App 中走查：

| 操作 | 实际结果 |
| --- | --- |
| 打开新项目 Tab | 全高 Sidebar、226pt 宽度、44pt titlebar 保持；Sidebar 顶部只有 `workspace-switcher`；中部显示“未打开项目 / 在右侧选择或新建项目。” |
| 项目 Tab | `新项目` 单行显示，AX 为“新项目，项目启动器”；不再出现重复第二行“新项目”。 |
| 已有项目列表 | 两栏显示 Launch Room 与 Customer Follow-up；Launch Room 标记“已打开”，选中行使用系统浅灰选中态；右侧显示当前项目信息和“切换到项目”。 |
| 单击选择 Customer Follow-up | 左侧选中态、右侧标题、颜色图标、副标题与项目 Key 同步切换；主按钮由“切换到项目”变为“打开项目”。 |
| 搜索无结果 | 输入 `zz` 后左侧和右侧均显示“没有匹配项目”；点击“清除搜索”恢复列表并重选首个项目。 |
| 双击 Customer Follow-up | 打开 Customer Follow-up 项目 Tab；项目标题、工具栏和内容加载正常。 |
| Return 打开 | 选中 Launch Room 后按 Return，切换到 Launch Room 项目；主按钮 `launcher-open-project` 承担默认动作。 |
| 创建项目 | 点击“新建项目”进入右栏 grouped Form；填写 `Launcher Test` 后主按钮启用，提交后 `Launcher Test` 项目 Tab 加载并成为活动 Tab。 |
| Create → Back | 先选中 Customer Follow-up，再进入 New Project，点击返回项目列表后 Customer Follow-up 仍被选中。 |
| GitHub 导入 | 进入右栏“GitHub 导入”；原有授权检查、Repository 搜索、Repository 列表、导入目标、创建项目字段与提交按钮正常呈现。 |
| 侧边栏折叠 | 点击 `mac-sidebar-toggle` 后 Sidebar 收起、项目浏览器扩展到窗口右边界；再次点击恢复展开。 |

## AX 审计

全部由最终 Debug App 进程的外部 AX tree 使用 `scripts/audit-macos-accessibility.swift` 捕获：

| 场景 | 元素数 | 交互元素 | 结果 |
| --- | ---: | ---: | --- |
| Light launcher | 267 | 16 | PASS — 0 issues / 0 duplicate IDs / 0 missing IDs |
| Light Create Form | 264 | 19 | PASS — 0 issues / 0 duplicate IDs / 0 missing IDs |
| Light GitHub 导入 | 269 | 26 | PASS — 0 issues / 0 duplicate IDs / 0 missing IDs |
| Dark launcher | 267 | 16 | PASS — 0 issues / 0 duplicate IDs / 0 missing IDs |
| Accessibility 3 launcher | 267 | 16 | PASS — 0 issues / 0 duplicate IDs / 0 missing IDs |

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
