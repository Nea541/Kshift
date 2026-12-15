---
slug: /evidence/issue-435-markdown-editor-refinement/hig-native
title: Issue #435 — HIG Native Task Editor Refactor
type: evidence
status: review
updated: "2026-12-15"
owner: "@wyz541"
keywords:
  - HIG
  - macOS
  - SwiftUI
  - Form
  - Task Editor
  - Accessibility
description: 记录 Task editor sheet 从玻璃卡片与多彩胶囊重构为系统分组表单、经典中轴线对齐和原生控件的最终证据。
---

# Issue #435 — HIG Native Task Editor Refactor

## 结论

第二次终态复验认为玻璃卡片、渐变背景和多彩胶囊不符合 Apple macOS HIG。最终实现改为系统语义背景上的原生 `Form(.grouped)`：

- 内容区不再使用渐变、`ultraThinMaterial`、`GlassEffectContainer` 或 `kshiftGlassCard`。
- 分组表单使用系统圆角分组容器和内缩分隔线；`ClassicTaskFormRowStyle` 将非无障碍尺寸下的标签右对齐到 `88pt` 列，并以 `8pt` 间距让控件左对齐。
- 首行任务标题为无边框大号输入，不再显示“任务名称”标签。
- 优先级使用单色系统 accent 的原生 segmented Picker；状态使用原生 menu Picker 与状态圆点；负责人使用原生 menu（头像 + 姓名 + chevron）；开始/截止使用 compact `DatePicker`；工时使用数字输入 + 原生 `Stepper` + “天”。
- 所有属性与排期字段改为垂直键值行，不再并排为多列；Light、Dark 与 Accessibility 3 均使用纯系统内容底色。
- Footer 使用原生 bordered / borderedProminent 按钮；中性次要操作使用 `.tint(.primary)`，Save 使用唯一主 accent，Delete 保留语义红。

## Before

- [HIG 复验中的 Before（多卡片 + 多色胶囊）](before-hig-review.png)
- [上一轮迭代的复验截图](before-prior-iteration.png)

## After

- [After · Light 完整窗口](after-light-full.png)
- [After · Dark 完整窗口](after-dark-full.png)
- [After · Accessibility 3](after-accessibility3-full.png)
- [After · 详情模式](after-detail-full.png)

## 实现

- `TaskEditorView`
  - `compactSheetContent` / `detailSheetContent` 改为 SwiftUI 原生 `Form(.grouped)`。
  - `ClassicTaskFormRowStyle` 实现 macOS 中轴线对齐：标签右对齐 `88pt`、控件左对齐、间距 `8pt`；Accessibility 大字号下自动转为纵向堆叠。
  - Section 1：无边框大号 `titleInput` + shared `MarkdownEditorView`。
  - Section 2：垂直 `优先级` / `状态` 行，使用原生 `Picker(.segmented)` 与 `Picker(.menu)`。
  - Section 3：垂直 `负责人` / `开始日期` / `截止日期` / `工时` 行，分别使用原生 menu、compact `DatePicker` 和数字输入 + `Stepper` + 单位。
  - Footer 改为 `.bordered` / `.borderedProminent`；移除 `sheetBackdrop` 渐变与 `GlassEffectContainer`。
- `MarkdownEditorView`
  - 模式统一为中文 `实时预览` / `源码`；macOS 为轻量文本 Menu，iOS 保留 segmented control。
  - 工具栏 3 组紧凑左对齐；`MarkdownToolbarMetrics` 在 shared layer 以运行时分派 `.pointer`（32pt）与 `.touch`（44pt），不使用 `#if os`。
  - 源码模式显示同高提示行，切换不产生布局跳动。
- `docs/specs/ui.md`
  - 更新 `UI-PPL-024/025/028/033/043/044/045/047`、`QA-UI-018`，新增 `UI-PPL-048`、`QA-UI-019`。
- `capabilities/ui-map.v1.json`
  - 更新 `swiftui.task.update.editor` 的 surface 描述。

## 实际验证

| 检查 | 命令或来源 | 实际结果 |
| --- | --- | --- |
| Markdown / toolbar / platform isolation | `swift test --filter 'MarkdownEditorTests\|ToolbarCompositionTests\|KshiftPlatformIsolationTests'` | PASS — 25 KshiftCore tests + 3 platform isolation tests，0 failures |
| Full Swift tests | `KSHIFT_CARGO_OFFLINE=1 make swift-test` | PASS — 198 KshiftCore tests, 11 skipped, 0 failures；6 adapter tests；7 Swift Testing tests |
| macOS Debug build | `xcodebuild -scheme Kshift-macOS ... build` | PASS — `BUILD SUCCEEDED` |
| iOS Debug build | `xcodebuild -scheme Kshift-iOS ... build` | PASS — `BUILD SUCCEEDED` |
| iOS UI tests | `testTaskMarkdownEditorWritesAndPreviewsBlocks`、`testTaskDetailPanelShowsReferenceModesAndActions` | PASS — 2/2 |
| macOS AX audit | `swift scripts/audit-macos-accessibility.swift` | PASS — 386 elements / 74 interactive / 0 issues |
| R0 | `./scripts/check-r0.sh` | PASS |
| Capability catalog | `python3 scripts/check_capability_catalog.py` | PASS — 69 capabilities / 50 RPCs |
| Platform / UI boundaries | `./scripts/check-platform-boundaries.sh`、`python3 scripts/check_ui_capability_boundaries.py` | PASS |
| Reverse coverage | `python3 scripts/check_reverse_coverage.py` | PASS — 69 capabilities / 50 RPCs |
| CLI contract | `bash scripts/test-cli-contract.sh` | PASS |
| Issue relations | `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 435` | PASS — 0 errors / 0 warnings |
| Worktree audit | `python3 scripts/audit_worktrees.py --repo . --expected-task-worktrees 21` | PASS — expected count match |
| Manual interaction | 真实 Debug App | PASS — 优先级 P1→P2 变为“中”；状态菜单列出 4 项；源码模式同高提示行 |

原始输出：

- [markdown-toolbar-tests.txt](markdown-toolbar-tests.txt)
- [swift-tests.txt](swift-tests.txt)
- [macos-build.txt](macos-build.txt)
- [ios-build.txt](ios-build.txt)
- [ios-tests.txt](ios-tests.txt)
- [ax-audit.json](ax-audit.json)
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
- 完整 manual IME / Undo-Redo matrix：未运行；shared Markdown parser、format command 与 iOS Markdown UI test 继续通过。
- Windows gpui Markdown editor：不适用；Windows 当前不渲染该 shared SwiftUI surface。

## 回滚

回滚到上一提交的 Task editor 外观实现；不改动 `description_markdown`、任务字段、保存语义或共享 Markdown parser。
