---
slug: /evidence/issue-531-remove-sidebar-favorites
title: Issue #531 — 移除 macOS Sidebar 收藏分组及快捷入口
type: evidence
status: review
updated: "2026-12-22"
owner: "@wyz541"
keywords:
  - Sidebar
  - Favorites
  - macOS
  - HIG
  - Navigation
description: 记录移除 macOS 全高 Sidebar「收藏 / 项目审计 / 交付链路样例」分组、保留高级入口可达性及统一验收 App 的视觉、AX 和构建证据。
---

# Issue #531 — 移除 macOS Sidebar 收藏分组及快捷入口

## 结论

PASS（代码、Spec、回归测试、真实统一 App 走查、AX 审计、完整 Swift tests、macOS / iOS Debug build 与全部治理检查均通过；等待 PR 合并与 `@wyz541` 验收）。

本 Task 响应用户验收反馈：macOS 全高 Sidebar 中的「收藏」分组及「项目审计」「交付链路样例」快捷行属于多余内容，需要删除。此次删除的是 Sidebar 呈现层，不删除项目审计、计划深度或交付链路能力本身；这些能力继续从既有 toolbar / More 菜单 / 项目上下文入口访问。

## 根因与调整

1. `MacFullHeightSidebarView` 之前额外渲染 `favoritesSection`，其中包含「计划深度」「项目审计」「交付链路样例」等收藏快捷项；对应 `UI-WS-009` 还要求 Sidebar 按「固定导航 → 收藏」分组。
2. 本轮删除 `MacFullHeightSidebarView` 的四个 favorites-only props、`favoritesSection`、`favoriteItems`、`sidebarDivider`、`SidebarFavoriteItem` 与 `OptionalKeyboardShortcutModifier`；Sidebar 中部只保留「固定导航」与「当前团队」。
3. `MacWorkspaceShell` 移除仅用于 Sidebar 收藏的 props / 初始化参数透传；`KshiftRootView` 的 `MacWorkspaceShell` 调用同步简化，保留右侧 `macWorkspaceDetail` 内既有项目审计、计划深度与交付链路入口。
4. `docs/specs/ui.md` 的 `UI-WS-009` 更新为：Sidebar 中部只显示固定导航与当前团队，不得重新渲染「收藏」或收藏快捷项；项目审计、交付链路样例、计划深度继续通过现有 toolbar / More 菜单 / 项目上下文入口保持可达。
5. 新增 `WorkspaceSwiftUISourceTests.testMacFullHeightSidebarOmitsFavoritesWhileAdvancedToolsRemainReachable`，同时约束 Sidebar 不出现收藏内容、`MacWorkspaceShell` 不保留 Sidebar favorites plumbing，并确认高级工具仍有既有内容入口。

## Before / After

| 场景 | Before | After |
| --- | --- | --- |
| macOS 全高 Sidebar | 显示「收藏」「项目审计」「交付链路样例」；[用户反馈截图](before/sidebar-favorites.png) | 只显示 Workspace Switcher、固定导航、当前团队与底部 profile/settings；[统一 App 真实截图](after/sidebar-no-favorites.png) |
| 统一验收 App 中的新任务编辑器 | 旧截图缺少「简约 / 详情」与独立状态行 | 同一 App 已验证 `#525` 生效：顶部 `简约 / 详情`、Markdown toolbar、优先级与状态独立行；[补充截图](after/unified-task-editor.png) |

## 真实 App 走查

使用合并后的统一 macOS Debug App（包含 #525、#528 与 #531）：

- 主窗口 Sidebar 不再显示「收藏」「项目审计」「交付链路样例」。
- Sidebar 仅有 Workspace Switcher、`固定导航`（人员排期 / 工作列表 / 看板 / 日历 / 表格）、`当前团队` 与底部 profile/设置齿轮。
- 主窗口 AX 中不存在 `project-audit`、`sidebar-workflow`、`sidebar-plan-depth` 三个 Sidebar 收藏 identifier。
- 点击右上角 `+ 新建任务`，真实 App 显示 `简约 / 详情` 分段控件、Markdown formatting toolbar、优先级独立行和状态独立行、原生标签行。
- 设置齿轮仍可打开 #528 的原生 Settings 四分类界面。

## AX 审计

由最终统一 Debug App 的外部 AX tree 捕获（`scripts/audit-macos-accessibility.swift`）：

| 场景 | 元素数 | 交互元素 | 结果 |
| --- | ---: | ---: | --- |
| Sidebar 无收藏 Light | 302 | 42 | PASS — 0 issues / 0 duplicate IDs / 0 missing IDs |

Expected identifiers：`settings-button`、`mac-full-height-sidebar`、`sidebar-view-mode-people_schedule`、`sidebar-view-mode-work_list`、`sidebar-view-mode-board`、`sidebar-view-mode-calendar`、`sidebar-view-mode-table`。审计文件：[ax/sidebar-no-favorites-light.json](ax/sidebar-no-favorites-light.json)。

## 实际验证结果

| 检查 | 实际结果 |
| --- | --- |
| `make swift-test`（sanitized KSHIFT env） | PASS — FFI 5；Core 317（17 skipped，0 failures）；Adapter 11；Swift Testing 7 |
| `WorkspaceSwiftUISourceTests` | PASS — 10 tests / 0 failures（含 Sidebar favorites 删除与高级入口可达性回归） |
| `make mac-build` | PASS — `BUILD SUCCEEDED` |
| `make ios-build` | PASS — `BUILD SUCCEEDED` |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| `python3 scripts/check_spec_governance.py` | PASS — 8 Active Specs / 712 rules |
| `python3 scripts/check_docs.py` | PASS — 273 Markdown / 18 JSON / 270 unique slugs（README 更新后复跑） |
| `python3 scripts/check_capability_catalog.py` | PASS — 78 capabilities / 54 RPCs |
| `python3 scripts/check_ui_capability_boundaries.py` | PASS — 2 platforms / 81 mappings / 15 exceptions |
| `python3 scripts/check_reverse_coverage.py` | PASS — 78 capabilities / 54 RPCs |
| `./scripts/test-cli-contract.sh` | PASS — `CLI contract checks passed` |
| `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 531` | PASS — 1 subject / 0 errors / 0 warnings |
| `git diff --check` | PASS |

逐项命令与结果见 [commands/verification-summary.txt](commands/verification-summary.txt)、[commands/swift-test.txt](commands/swift-test.txt)、[commands/macos-build.txt](commands/macos-build.txt)、[commands/ios-build.txt](commands/ios-build.txt)。

## 未覆盖与边界

- 不修改 API、proto、Rust、FFI、schema 或持久化模型。
- 未在 iOS 真机或系统级 Dark / Accessibility 3 重复捕获该 Sidebar 删除场景；Sidebar 分支仅影响 regular macOS 全高壳层，视觉夹具由最终 Debug App Light 真实截图覆盖，iOS Simulator Debug build 通过。
- 真实 PostgreSQL + FFI live 集成未在本轮单独运行；完整 `make swift-test` 中环境门禁用例按预期跳过。
- Windows gpui 不受影响；未运行。
- 本次仅删除 Sidebar 收藏呈现；项目审计、计划深度、交付链路功能仍保留，相关入口由既有内容区 toolbar / More 菜单 / 项目上下文负责。

## 工作区状态

- Worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-531-remove-sidebar-favorites`
- Branch：`issue/531-remove-sidebar-favorites`
- Base：`origin/main@9a7c4091`（分支起点 `4a374e71`，已 merge main 同步 #528）
- Issue：#531
- Cleanup：保留 Worktree 与 branch，等待 PR 合并与 `@wyz541` 明确清理批准。
