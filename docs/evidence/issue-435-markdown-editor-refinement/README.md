---
slug: /evidence/issue-435-markdown-editor-refinement
title: Issue #435 — Markdown Editor Surface Refinement
type: evidence
status: review
updated: "2026-12-16"
owner: "@wyz541"
keywords:
  - Markdown
  - Live Preview
  - Task Editor
  - SwiftUI
  - macOS
  - Accessibility
description: 记录 Markdown 描述编辑器与 Task editor 从玻璃卡片到 HIG 原生分组表单的迭代证据。
---

# Issue #435 — Markdown Editor Surface Refinement

> **最终状态（2026-12-16）**：第二次终态复验否决了玻璃卡片方案，最终实现已按 Apple HIG 重构为系统背景上的原生分组表单与经典中轴线对齐，并完成第三轮紧凑行布局、状态语义色、占位符聚焦隐藏、小时/天工时分组、详情模式大视口与内部元数据清理，以及新建任务/quick-edit Popover 的 HIG grouped form 同步；第七轮消除了状态 Picker 的 AppKit 内部前导 inset 与负责人 bordered menu padding，使状态圆点、头像、日期控件和工时输入框共用同一可见左轴；第八轮将标签列改为固定宽度左对齐，收窄 macOS 标签列并让标签左缘与控件左缘分别形成连续轴线；第九轮进一步把 regular popover 的 `开始日期 / 截止日期 / 工时` 合并为同一行，并将常规 popover 调整为 `640×620` 以避免压缩或裁切原生控件；第十轮将优先级分段选择器改为 P0 红 / P1 橙 / P2 蓝 / P3 中性灰的逐项语义色，并让选中态跟随当前优先级而非统一蓝色；第十一轮进一步把状态从下拉菜单改为与优先级共用同一套紧凑平铺分段控件（待处理灰 / 进行中蓝 / 受阻橙 / 已完成绿），状态选中态使用当前状态语义色浅底与描边，并同步更新 UI Spec、UI capability mapping 与 AX 语义。最终截图、AX、构建与测试证据见 [hig-native/README.md](hig-native/README.md)。


## 结论

旧描述编辑器同时叠加了外层 glass card、格式工具栏灰底和编辑画布灰底；`Live Preview / 源码` 使用 segmented control，空内容仍显示“0 字符”，格式图标对比度偏低，聚焦后的空编辑区也没有操作提示。

修复后：

- macOS 模式切换为单层原生 Menu；iOS 继续使用 segmented control。
- 字符计数只在内容非空时出现，并移到 header。
- 格式工具栏移除自身灰底，按 inline / block / link 三组排列。
- inactive 格式图标使用高对比主文本色。
- header、toolbar、editor 共用同一个外层编辑 surface。
- 空内容即使已聚焦，也显示“输入描述，或使用工具栏添加格式”。

## Before / After

![Markdown editor before and after](before-after-markdown-editor.png)

- [用户标注的 Before](before-user-annotation.png)
- [After · Light 完整窗口](after-live-preview-light-full.png)
- [After · Light 编辑器裁剪](after-live-preview-light-crop.png)
- [After · Dark](after-live-preview-dark-full.png)
- [After · Accessibility 3](after-live-preview-accessibility3-full.png)

## 实现

- `MarkdownEditorView`
  - 新增 `MarkdownModeControlStyle.segmented / .menu`。
  - macOS mode Menu 使用单层胶囊 label + checkmark options；iOS 保留 segmented。
  - 字符计数仅非空显示，位于 header trailing 信息位。
  - 空 placeholder 不再依赖失焦。
  - 背景只在外层 `MarkdownEditorView` 绘制一次。
- `MarkdownFormattingToolbar`
  - 删除 `.primary.opacity(0.035)` 圆角灰底。
  - 三组：inline、block、link；组间原生 divider。
  - inactive icon 从 `secondary` 提升为 `primary.opacity(0.78)`。
  - 保留 44pt hit target、keyboard shortcut、help 与 AX identifier/value。
- `TaskEditorView`
  - full editor 与 quick-edit 都传 `showsBackground: false`，避免嵌套 surface。
  - macOS mode control 使用 `.menu`，iOS 使用 `.segmented`。
- 更新 `UI-PPL-045`、`UI-PPL-047`、`QA-UI-018` 与 `swiftui.task.update.editor` mapping。

## 实际测试

| 检查 | 命令或来源 | 实际结果 |
| --- | --- | --- |
| Markdown / toolbar tests | `swift test --filter 'MarkdownEditorTests|ToolbarCompositionTests'` | PASS — 23/23 |
| Full Swift tests | `KSHIFT_CARGO_OFFLINE=1 make swift-test` | PASS — 196 KshiftCore tests, 11 skipped, 0 failures；6 adapter tests；7 Swift Testing tests |
| macOS Debug build | `xcodebuild ... -scheme Kshift-macOS ... build` | PASS — `BUILD SUCCEEDED` |
| iOS Debug build | `xcodebuild ... -scheme Kshift-iOS ... build` | PASS — `BUILD SUCCEEDED` |
| iOS Markdown UI test | `testTaskMarkdownEditorWritesAndPreviewsBlocks` | PASS — 1/1 |
| macOS AX audit | `swift scripts/audit-macos-accessibility.swift` | PASS — 385 elements / 84 interactive / 0 issues |
| R0 | `./scripts/check-r0.sh` | PASS |
| Catalog | `python3 scripts/check_capability_catalog.py` | PASS — 69 capabilities / 50 RPCs |
| Platform boundaries | `./scripts/check-platform-boundaries.sh` | PASS |
| UI capability boundaries | `python3 scripts/check_ui_capability_boundaries.py` | PASS — 62 mappings / 15 exceptions |
| Reverse coverage | `python3 scripts/check_reverse_coverage.py` | PASS |
| CLI contract | `bash scripts/test-cli-contract.sh` | PASS |
| Issue relation audit | `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 435` | PASS — 0 errors / 0 warnings |
| Worktree audit | `python3 scripts/audit_worktrees.py --repo . --expected-task-worktrees 21` | PASS — expected count match |

原始输出：

- [markdown-toolbar-tests.txt](markdown-toolbar-tests.txt)
- [swift-tests.txt](swift-tests.txt)
- [macos-build.txt](macos-build.txt)
- [ios-build.txt](ios-build.txt)
- [ios-tests.txt](ios-tests.txt)
- [accessibility-audit.txt](accessibility-audit.txt)
- [accessibility-audit.json](accessibility-audit.json)
- [interaction-results.json](interaction-results.json)
- [screenshot-metrics.json](screenshot-metrics.json)
- [r0.txt](r0.txt)
- [catalog.txt](catalog.txt)
- [platform-boundaries.txt](platform-boundaries.txt)
- [ui-boundaries.txt](ui-boundaries.txt)
- [reverse-coverage.txt](reverse-coverage.txt)
- [cli-contract.txt](cli-contract.txt)
- [issue-relations.txt](issue-relations.txt)
- [worktree-audit.txt](worktree-audit.txt)

## 证据边界

- 物理设备 VoiceOver 人工朗读：未运行。
- 物理设备 Increase Contrast 人工视觉验收：未运行。
- 完整 manual IME / Undo-Redo matrix：未运行；既有 parser、format command 与 iOS Markdown UI test 继续通过。
- Windows gpui Markdown editor：不适用；Windows 当前不渲染该 shared SwiftUI surface。

## 回滚

恢复旧 segmented mode picker、字符计数位置、工具栏灰底和内层 editor background；不改动 Markdown backing string、格式命令或数据合同。
