---
slug: /evidence/issue-453-board-hig-iteration
title: Issue #453 — macOS Board HIG Iteration
type: evidence
status: review
updated: "2026-12-17"
owner: "@wyz541"
keywords:
  - macOS
  - SwiftUI
  - Board
  - Apple HIG
  - Toolbar
  - Accessibility
description: 记录 macOS 看板卡片挤压、重复状态、暗色标题栏/工具栏、卡片对齐与横向滚动按 Apple HIG 迭代的 Before/After、AX、交互、构建与测试证据。
---

# Issue #453 — macOS Board HIG Iteration

## 结论

本次迭代直接修复看板卡片挤压、状态噪音、暗色顶部区域和交互细节，并按 Apple HIG 对齐阅读流与材质层级：

- **列宽不再压缩卡片**：看板列宽下限 `280pt`，水平内容边距 `20pt`、列间距 `10pt`。可用宽度优先铺满最大整列数：1142pt 显示三列、940pt 显示两列、1440pt 显示四列，其余列使用 `viewAligned` 横向吸附滚动，避免列贴边或停在零碎位置。计数徽标固定单行且不被裁切。
- **卡片内容驱动、紧凑可读**：状态由列头表达，卡片不再重复 `进行中 / 受阻 / 已完成` 徽标；Done 卡片只保留主完成对勾，移除删除线；`P0/P1/P2/P3`、日期与负责人不再竖排或截成单字母。
- **完成圆圈与标题首行精确对齐**：macOS headline 使用真实 `16pt` 行高、iOS 使用 `22pt` 行高，并按各自 Dynamic Type 缩放；完成控件中心与标题首行文字中心对齐，不再浮在标题与元数据之间。
- **元数据换行而非截断**：元数据使用 `ViewThatFits`，宽时单行、窄时分为“优先级 + 计划日期”和“负责人 + 备注”两行。备注入口紧贴负责人元数据，不再被弹性占位推到卡片右边缘，并保留 `help` 与 AX 标签。
- **空间与指针热区校准**：macOS 标准字号下完成、备注与更多操作使用 `32×32pt` 热区，Accessibility 字号恢复 `44×44pt`；hover 的 `…` 使用 `24×24pt` 轻量视觉背景。
- **暗色材质更克制**：卡片与列均使用平铺低透明度系统色调，无玻璃胶囊、亮灰描边和重投影。真实 App 采样中，暗色卡片与列底色的 RGB 阶差由上一版约 `12` 级收敛为 `9` 级（detail `42/40/39` → column `47/45/44` → card `56/54/53`）。
- **顶部区域平铺化**：看板工具栏与项目 Tab 撤销玻璃胶囊堆叠，改用系统 `.bar`、`KshiftToolbarGroup(surface: .plain)`、无描边选中 Tab、borderless 新建 Tab 与 Snapshot 入口。
- **工具栏语义清晰且可回退**：1142pt 保持单行；940pt 自动回退两行。日期导航为 `32×32pt` 前后周期、`60×32pt` 文本“今天”与独立原生 `DatePicker`；筛选显示文本；刷新进入带文字的 `…` overflow 菜单；唯一主操作为 `+ 新建任务`。
- **无障碍动作完整**：卡片默认 AX 动作明确为“打开任务详情”；完成、备注为独立子控件，VoiceOver 可读出标题、状态、优先级、负责人、计划日期与备注存在性。

## Before / After

![Board dark before and after](before-after-board-dark.png)

- [Before · 用户反馈](before-user-board-dark.png)
- [After · 1142 Light](after-board-1142-light.png)
- [After · 1142 Dark](after-board-1142-dark.png)
- [After · 1142 Hover](after-board-1142-hover-light.png)
- [After · 940 Light（两列，两行工具栏）](after-board-940-light.png)
- [After · 1440 Light（四列完整显示）](after-board-1440-light.png)
- [After · 1142 Accessibility 3](after-board-1142-accessibility3.png)

所有 After 截图来自最终 Debug build 的真实 App（`KSHIFT_DEMO_MODE=1`、`KSHIFT_USE_FFI=0`、`KSHIFT_INITIAL_VIEW_MODE=board`），通过 `screencapture -l` 采集并包含窗口阴影。1142pt、940pt 截图分别对应 `1142×845pt`、`940×760pt` 窗口；1440pt 场景请求 `1440×900pt`，被当前屏幕可用高度限制为 `1440×845pt`，四列仍完整显示。Accessibility 3 通过 `KSHIFT_FORCE_DYNAMIC_TYPE=accessibility3` 固定。像素尺寸见 [screenshot-metrics.json](screenshot-metrics.json)，暗色表面采样见 [color-metrics.json](color-metrics.json)。

## 实现范围

- `Sources/KshiftUI/BoardView.swift`
  - 以最大可容纳整列数计算列宽，下限 `280pt`、上限 `360pt`；集中声明 `20pt` 水平边距与 `10pt` 列间距。
  - 使用 `.contentMargins(.horizontal, …, for: .scrollContent)` + `.scrollTargetBehavior(.viewAligned)`，保持边缘呼吸感并让横向滚动对齐列。
  - 列背景改为克制的系统色调表面；计数徽标固定单行，移除永久描边与玻璃胶囊。
- `Sources/KshiftUI/TaskCard.swift`
  - 移除重复状态呈现与 Done 删除线。
  - 按 macOS `16pt` / iOS `22pt` headline 行高计算首行对齐与动态字号缩放。
  - 元数据使用 `ViewThatFits(in: .horizontal)` 自适应一行/两行；备注入口紧跟负责人元数据，移除会把图标推到右边缘的弹性 assignee 占位。
  - macOS 标准字号 `32×32pt`、Accessibility `44×44pt` 热区；hover `…` 缩为 `24×24pt` 视觉背景；备注按钮提供 help、AX 标签与 hint。
  - 卡片提供默认 `accessibilityAction` 打开详情，保留完成、备注和 `任务操作` 的稳定 AX 标识。
- `Sources/KshiftUI/Theme.swift`
  - `BoardTaskCardSurface` 改为平铺系统色调卡片；暗色卡片填充从 `primary 0.07` 收敛到 `0.05`，仅选中、Increase Contrast 或 Reduce Transparency 降级时显示轮廓/不透明背景。
- `Sources/KshiftUI/KshiftRootView.swift`
  - 看板工具栏改为 `.bar` + `ViewThatFits` 单行/两行布局；重写日期导航、共享搜索框、筛选文本按钮、overflow 刷新和唯一 `.borderedProminent` 主操作。
  - 删除看板工具栏 `GlassEffectContainer` 与逐按钮玻璃胶囊。
- `Sources/KshiftUI/Workspace/ProjectTabBar.swift`
  - `.windowTitle` 下的项目 Tab 改为无描边平面选中态；新建项目 Tab 改为 `28×28pt` borderless plus 并保留 help/AX 标识。
- `Sources/KshiftUI/Workspace/MacSnapshotStatusControl.swift`
  - Snapshot 入口改为 borderless 文本/图标控件，保留 popover 与 AX value。
- `Sources/KshiftUI/PlannerView.swift`
  - 修复 Accessibility 看板分支将 `BoardView` 包在纵向 `ScrollView` 中导致看板空白的问题。
- `docs/specs/ui.md`
  - 更新 `UI-CARD-002/004/005/006/008`、`UI-GLS-003`、`UI-BRD-002/003/004` 与 `QA-UI-023`。
- `Tests/KshiftCoreTests/`
  - 更新卡片呈现、列宽与工具栏结构测试，新增 `BoardHIGVisualTests` 覆盖 1142/940/1440、Dark、Accessibility 3 渲染。

## 实际测试

| 检查 | 命令或来源 | 实际结果 |
| --- | --- | --- |
| Focused Board tests | `swift test --filter BoardTaskCardPresentationTests --filter PlannerBoardCalendarLayoutTests --filter ToolbarCompositionTests --filter WorkspaceSnapshotToolbarTests --filter BoardHIGVisualTests` | **PASS** — 30 tests / 0 failures |
| Full Swift tests | `CARGO_NET_OFFLINE=true make swift-test` | **PASS** — 230 XCTest（13 skipped）+ 6 adapter/isolated tests + 7 Swift Testing；0 failures |
| macOS Debug build | `CARGO_NET_OFFLINE=true make mac-build` | **PASS** — `** BUILD SUCCEEDED **` |
| iOS arm64 Simulator compile | `xcodebuild -scheme Kshift-iOS -destination 'generic/platform=iOS Simulator' ... build` | **PASS** — `** BUILD SUCCEEDED **` |
| R0 | `./scripts/check-r0.sh` | **PASS** — R0 checks passed |
| Spec governance | `python3 scripts/check_spec_governance.py` | **PASS** — 8 specs / 611 unique rules |
| Capability catalog | `python3 scripts/check_capability_catalog.py` | **PASS** — 69 capabilities / 50 RPCs |
| Platform boundaries | `./scripts/check-platform-boundaries.sh` | **PASS** |
| UI capability boundaries | `python3 scripts/check_ui_capability_boundaries.py` | **PASS** — 2 platforms / 62 mappings / 15 exceptions |
| Platform capabilities | `python3 scripts/check_platform_capabilities.py` | **PASS** — 19 surfaces / 4 adapter utilities / 15 UI exceptions |
| Reverse coverage | `python3 scripts/check_reverse_coverage.py` | **PASS** — 69 capabilities / 50 RPCs |
| CLI contract | `bash scripts/test-cli-contract.sh` | **PASS** — CLI contract checks passed |
| Issue relations | `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 453` | **PASS** — 0 errors / 0 warnings |
| Worktree audit | `python3 scripts/audit_worktrees.py --repo . --expected-task-worktrees 11` | **PASS** — 11 task worktrees；#453 active |
| Real App AX audit | 5 scenarios：1142 Light/Dark、940 Light、1440 Light、1142 Accessibility 3 | **PASS** — 每场景 6 张卡片；missing=0、duplicates=0、primaryActions=1、forbidden=0、cardValueFailures=0、cardActionFailures=0、undersized=0 |
| Real App interaction | AX press filter / overflow / new task / card detail / notes / toggle / hover | **PASS** — 各入口均打开正确 popover、sheet 或 menu；完成切换后 label 与 Snapshot 计数同步更新 |
| Horizontal scroll | `AXScrollRightByPage` on 1142pt `board-view` | **PASS** — 列位置从 `[367, 662, 957, 1252]` 滚动到 `[61, 356, 651, 946]`，第 4 列完整进入视口并保留右边缘余量 |

原始输出：

- [focused-board-tests.txt](focused-board-tests.txt)
- [swift-tests.txt](swift-tests.txt)
- [macos-build.txt](macos-build.txt)
- [ios-build.txt](ios-build.txt)
- [r0.txt](r0.txt)
- [spec-governance.txt](spec-governance.txt)
- [catalog.txt](catalog.txt)
- [platform-boundaries.txt](platform-boundaries.txt)
- [ui-boundaries.txt](ui-boundaries.txt)
- [platform-capabilities.txt](platform-capabilities.txt)
- [reverse-coverage.txt](reverse-coverage.txt)
- [cli-contract.txt](cli-contract.txt)
- [issue-relations.txt](issue-relations.txt)
- [worktree-audit.txt](worktree-audit.txt)
- [horizontal-scroll.txt](horizontal-scroll.txt)

## AX 与交互证据

- AX 原始输出：
  - [accessibility-1142-light.txt](accessibility-1142-light.txt)
  - [accessibility-1142-dark.txt](accessibility-1142-dark.txt)
  - [accessibility-940-light.txt](accessibility-940-light.txt)
  - [accessibility-1440-light.txt](accessibility-1440-light.txt)
  - [accessibility-1142-accessibility3.txt](accessibility-1142-accessibility3.txt)
- 交互原始输出：
  - [interaction-filter.txt](interaction-filter.txt) — 筛选 popover 包含优先级、负责人、状态与清除选择。
  - [interaction-overflow.txt](interaction-overflow.txt) — overflow 菜单包含“刷新共享快照”。
  - [interaction-new-task.txt](interaction-new-task.txt) — 主操作打开新建任务 popover。
  - [interaction-card-detail.txt](interaction-card-detail.txt) — 卡片默认 AX 动作打开任务详情。
  - [interaction-completion.txt](interaction-completion.txt) — 完成按钮从“标记为已完成”切换为“标记为待处理”，Snapshot 从 `1/3` 更新为 `2/3`。
  - [interaction-notes.txt](interaction-notes.txt) — 备注入口打开“任务备注” sheet。
  - [interaction-hover.txt](interaction-hover.txt) — hover 后出现 `AXMenuButton`“任务操作”。
  - [interaction-hover-menu-window.txt](interaction-hover-menu-window.txt) — AX press 后出现系统 menu popup window，证明卡片更多操作菜单可打开。

## 证据边界

- iOS Simulator XCUITest / 触控运行时验收：**未运行**；本机 CoreSimulator 版本限制未进行模拟器测试。iOS arm64 Simulator 编译通过，共享 SwiftUI 逻辑由 Swift 测试与 macOS 真实 App 验证。
- 物理设备 VoiceOver 人工聆听与系统 Increase Contrast 实际开关：**未运行**；AX 树、动态字号、Reduce Transparency 代码路径和真实 App AX 审计已验证。
- 1440pt 场景受当前显示器可用高度限制为 `1440×845pt`，宽度与四列布局已覆盖。
- 未修改任务数据合同、持久化、筛选/排序语义或服务端接口。

## 回滚

恢复 `BoardView.swift`、`TaskCard.swift`、`Theme.swift`、`KshiftRootView.swift`、`PlannerView.swift`、`ProjectTabBar.swift`、`MacSnapshotStatusControl.swift`、相关测试与 `docs/specs/ui.md` 到实现前基线即可；不涉及数据或协议迁移。
