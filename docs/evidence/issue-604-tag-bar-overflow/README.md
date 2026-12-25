---
slug: /evidence/issue-604-tag-bar-overflow
title: Issue #604 — 标签行按可用宽度完整展示并按需溢出
type: evidence
status: review
updated: "2026-12-25"
owner: "@wyz541"
keywords:
  - Task Editor
  - Tag Picker
  - Overflow
  - SwiftUI
  - Accessibility
description: 修复标签行在空间充足时仍固定折叠为 `#first +N` 的问题，改为按可用宽度显示完整标签，仅在真正溢出时保留最大完整前缀与 `+N`。
---

# Issue #604 — 标签行按可用宽度完整展示并按需溢出

## 结论

PASS（真实 `TaskEditorView` SwiftUI 渲染夹具、Light / Dark / Accessibility 3、源码/AX 契约测试、全量 Swift tests、macOS/iOS build 与静态门禁全部通过；等待 PR 合并与用户 UX 终验）。

## Before / After

### Before

标签行固定输出 `#first +N`：即使 420pt 简约编辑器仍有大量剩余横向空间，也只显示首个标签与 `+1`。

- [Before — 固定折叠为 `#1 +1`](before/tag-row-collapsed.png)

### After

真实 `TaskEditorView` 在 AppKit 宿主中按 420×680pt 简约 Popover 渲染：

- [两标签：`#launch #review` 全部显示](after/editor-compact-two-tags-light.png)
- [五标签：`#launch #review #design #ship #blocked` 全部显示](after/editor-compact-many-tags-all-fit-light.png)
- [十标签：空间不足时显示四个完整标签 + `+6`](after/editor-compact-overflow-tags-light.png)
- [Dark — 两标签完整显示](after/editor-compact-two-tags-dark.png)
- [Accessibility 3 — 两标签完整显示](after/editor-compact-two-tags-accessibility3.png)

溢出示意图中每个可见标签都保持完整文本；不存在单标签截断、竖排或折行。`+6` 只在 10 个标签无法全部容纳时出现。

## 实现摘要

- `Sources/KshiftUI/TaskTagsView.swift`
  - 删除固定 `summary = "#first +N"` 折叠逻辑。
  - 新增 `TaskTagSummary`：使用 `ViewThatFits(in: .horizontal)` 从全部标签到 0 个可见标签依次测量，选择第一个能完整容纳的布局。
  - 每个标签使用 `.fixedSize(horizontal: true, vertical: false)`，禁止截断自身；空间不足时保留最大完整前缀并追加单一 `+N`。
  - 行高、内联布局、chevron、点击热区和 `task-tags-picker` 保持不变；`accessibilityValue(fullSummary)` 与 `help(fullSummary)` 继续提供完整标签列表。
  - 简约 / 详情切换及窗口缩放时由 SwiftUI 重新测量，不写死可见标签数量。
- `docs/specs/ui.md`
  - 补充 `UI-EDIT-001`：标签行按可用宽度完整显示；只有真正溢出才显示完整前缀与 `+N`，不得截断/换行单个标签。
- `Tests/KshiftCoreTests/ToolbarCompositionTests.swift`、`TaskEditorPriorityLayoutVisualTests.swift`
  - 增加源码契约断言与 5 标签全显示 / 10 标签溢出 / Light / Dark / Accessibility 3 真实组件渲染夹具。

## 实际验证结果

| 检查 | 实际结果 | 证据 |
| --- | --- | --- |
| 标签行定向源码测试 | `ToolbarCompositionTests` 35/35 | [toolbar-tests.txt](commands/logs/toolbar-tests.txt) |
| SwiftUI 视觉夹具 | `TaskEditorPriorityLayoutVisualTests` 1/1，生成 5 组标签场景与 Light/Dark/Accessibility 3 图片 | [visual-fixtures.txt](commands/logs/visual-fixtures.txt) |
| 全量 Swift tests | Core 383（20 skipped）/ Adapter 20 / Swift Testing 7，0 failures | [swift-test.txt](commands/logs/swift-test.txt) |
| macOS Debug build | `** BUILD SUCCEEDED **` | [mac-build.txt](commands/logs/mac-build.txt) |
| iOS Debug build | `** BUILD SUCCEEDED **` | [ios-build.txt](commands/logs/ios-build.txt) |
| R0 静态门禁 | `R0 checks passed` | [check-r0.txt](commands/logs/check-r0.txt) |
| Spec governance | `Spec-first governance: OK`；8 Active specs / 749 unique rules | [spec-governance.txt](commands/logs/spec-governance.txt) |
| Docs | Markdown / JSON / slug 校验通过 | [check-docs.txt](commands/logs/check-docs.txt) |
| Capability catalog | 78 capabilities / 54 RPCs | [capability-catalog.txt](commands/logs/capability-catalog.txt) |
| Platform boundaries | `Platform boundary check passed` | [platform-boundaries.txt](commands/logs/platform-boundaries.txt) |
| Reverse coverage | 78 capabilities / 54 RPCs / reverse coverage passed | [reverse-coverage.txt](commands/logs/reverse-coverage.txt) |
| Issue relations | `PASS #604`，0 error / 0 warning | [issue-relations.txt](commands/logs/issue-relations.txt) |
| Diff check | 无输出 | [git-diff-check.txt](commands/logs/git-diff-check.txt) |

## 边界与未覆盖

- 本次只改标签行展示，不改 Task 数据模型、Markdown、Popover 选择逻辑或标签保存命令。
- 未运行全量 iOS UI suite；运行了 macOS/iOS Debug build、SwiftUI 组件视觉夹具和全量 Swift package tests。
- 未另做外部 AX audit；`ToolbarCompositionTests` 断言 `.accessibilityValue(fullSummary)`、`.help(fullSummary)` 与 `task-tags-picker` 保留，视觉夹具覆盖 Accessibility 3。
- Worktree 与 branch 暂保留，等待 PR 合并与用户验收。
