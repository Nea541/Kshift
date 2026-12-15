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
description: 记录 Task editor sheet 从玻璃卡片重构为系统分组表单，以及后续占位符、状态语义色、紧凑行布局、小时/天工时分组与详情模式大视口的最终证据。
---

# Issue #435 — HIG Native Task Editor Refactor

## 结论

第二次终态复验否决了玻璃卡片、渐变背景和多彩药丸方案。最终实现改为系统语义背景上的原生 `Form(.grouped)`，并根据第三轮复核完成紧凑化与交互修正：

- 内容区不再使用渐变、`ultraThinMaterial`、`GlassEffectContainer` 或 `kshiftGlassCard`；分组表单使用系统圆角分组容器与内缩分隔线。
- `ClassicTaskFormRowStyle` 在非合并行中保持标签右对齐 `88pt` + `8pt` 间距 + 控件左对齐；regular macOS sheet 使用紧凑合并行，compact 与 Accessibility 大字号回退垂直行。
- 首行任务标题为无边框大号输入，不显示“任务名称”标签；描述行保持 shared Markdown workspace。
- 描述占位符只在**空且未聚焦**时显示；获得焦点或输入后立即隐藏，不再与插入光标重叠。
- 状态当前值与菜单选项使用逐项语义色圆点：待处理灰、进行中蓝、受阻橙、已完成绿；不再全部沿用同一 accent 色。
- `优先级` + `状态` 在 regular macOS 合并为一行；`开始日期` + `截止日期` + `工时` 合并为一行；`负责人` 保持独立行。
- 工时提供原生 segmented 单位组 `小时 / 天`；在现有起止日期模型下按 `1 天 = 8 小时` 显示与换算，保存仍按整天边界写入起止日期。
- 详情模式描述编辑视口增大到 `448pt`（compact 为 `360pt`），移除了“编辑基于任务版本”这类内部元数据行；validation/conflict 等可操作状态提示仍保留。
- Footer 使用原生 bordered / borderedProminent 按钮；中性次要操作使用 `.tint(.primary)`，Save 使用唯一主 accent，Delete 保留语义红。

## Before

- [HIG 复验中的 Before（多卡片 + 多色胶囊）](before-hig-review.png)
- [上一轮迭代的复验截图](before-prior-iteration.png)
- [第三轮反馈 · 占位符与光标重叠](before-placeholder-overlap.png)
- [第三轮反馈 · 状态菜单颜色未区分](before-status-colors.png)
- [第三轮反馈 · 日期与工时分占三行](before-separate-rows.png)
- [第五轮反馈 · 详情模式编辑视口与多余版本元数据行](before-detail-round5.png)

## After

- [After · Light 完整窗口（合并行 + 小时/天分组）](after-light-full.png)
- [After · 聚焦编辑器（占位符已隐藏）](after-focused-placeholder.png)
- [After · 状态菜单 Light（逐项语义色）](after-status-menu-light.png)
- [After · 状态菜单 Dark（逐项语义色）](after-status-menu-dark.png)
- [After · 工时切换为小时（4 天 = 32 小时）](after-duration-hours.png)
- [After · Dark 完整窗口](after-dark-full.png)
- [After · Accessibility 3](after-accessibility3-full.png)
- [After · 详情模式（448pt 大视口，无版本元数据行）](after-detail-full.png)

## 实现

- `TaskEditorView`
  - `compactSheetContent` / `detailSheetContent` 使用 SwiftUI 原生 `Form(.grouped)` 与系统语义背景；详情模式编辑视口为 regular `448pt` / compact `360pt`。
  - `ClassicTaskFormRowStyle` 保持经典中轴线对齐；Accessibility 大字号下纵向堆叠。
  - `priorityStatusRow`：`优先级` + `状态` 同一行。
  - `scheduleDurationRow`：`开始日期` + `截止日期` + `工时` 同一行。
  - `assigneeFormRow`：原生 menu，包含头像、姓名和 chevron。
  - `statusDotImage(for:)` 使用 `ImageRenderer` 生成彩色圆点，状态当前值与菜单选项分别使用 `.secondary` / `.blue` / `.orange` / `.green` 语义色。
  - `TaskDurationUnit` 提供 `小时 / 天` 分组、`hoursPerDay = 8`、显示值换算与整天边界映射；`TextField` + 原生 `Stepper` + segmented Picker 组合为工时控件。
  - 移除 `editorStatusMessages` 中的静态“编辑基于任务版本”行；`hasEditorStatusMessages` 只在 validation/conflict 时显示状态区。
  - Footer 使用 `.bordered` / `.borderedProminent`；移除 `sheetBackdrop` 渐变、`GlassEffectContainer` 表单底板和 `kshiftGlassCard`。
- `MarkdownEditorView`
  - 模式统一为中文 `实时预览` / `源码`；macOS 为轻量文本 Menu，iOS 保留 segmented control。
  - 工具栏 3 组紧凑左对齐；`MarkdownToolbarMetrics` 在 shared layer 以运行时分派 `.pointer`（32pt）与 `.touch`（44pt），不使用 `#if os`。
  - 占位符判断为 `text.isEmpty && !isFocused`；源码模式显示同高提示行，切换不产生布局跳动。
- `docs/specs/ui.md`
  - 更新 `UI-PPL-024/025/028/033/043/044/045/047/048`、`QA-UI-018/019`。
- `capabilities/ui-map.v1.json`
  - 更新 `swiftui.task.update.editor` 的 surface 描述。

## 实际验证

| 检查 | 命令或来源 | 实际结果 |
| --- | --- | --- |
| Markdown / toolbar / platform isolation | `swift test --filter 'MarkdownEditorTests\|ToolbarCompositionTests\|KshiftPlatformIsolationTests'` | PASS — 26 KshiftCore tests + 3 platform isolation tests，0 failures |
| Full Swift tests | `KSHIFT_CARGO_OFFLINE=1 make swift-test` | PASS — 199 KshiftCore tests, 11 skipped, 0 failures；6 adapter tests；7 Swift Testing tests |
| macOS Debug build | `xcodebuild -scheme Kshift-macOS ... build` | PASS — `BUILD SUCCEEDED` |
| iOS Debug build | `xcodebuild -scheme Kshift-iOS ... build` | PASS — `BUILD SUCCEEDED` |
| iOS UI tests | `testTaskMarkdownEditorWritesAndPreviewsBlocks`、`testTaskDetailPanelShowsReferenceModesAndActions` | PASS — 2/2 |
| macOS AX audit | `swift scripts/audit-macos-accessibility.swift` | PASS — 377 elements / 72 interactive / 0 issues |
| R0 | `./scripts/check-r0.sh` | PASS |
| Capability catalog | `python3 scripts/check_capability_catalog.py` | PASS — 69 capabilities / 50 RPCs |
| Platform / UI boundaries | `./scripts/check-platform-boundaries.sh`、`python3 scripts/check_ui_capability_boundaries.py`、`python3 scripts/test_check_ui_capability_boundaries.py` | PASS — 26 UI boundary tests |
| Reverse coverage | `python3 scripts/check_reverse_coverage.py` | PASS — 69 capabilities / 50 RPCs |
| CLI contract | `bash scripts/test-cli-contract.sh` | PASS |
| Issue relations | `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 435` | PASS — 0 errors / 0 warnings |
| Worktree audit | `python3 scripts/audit_worktrees.py --repo . --expected-task-worktrees 21` | PASS — expected count match |
| Manual interaction | 真实 Debug App | PASS — 聚焦即隐藏占位符；状态菜单四色圆点可区分；优先级/状态与日期/工时各同一行；工时 `天 4 → 小时 32`；详情模式大视口且无版本元数据行 |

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
- [ui-boundary-tests.txt](ui-boundary-tests.txt)
- [reverse-coverage.txt](reverse-coverage.txt)
- [cli-contract.txt](cli-contract.txt)
- [issue-relations.txt](issue-relations.txt)
- [worktree-audit.txt](worktree-audit.txt)

## 证据边界

- 工时转换：当前 Task 合同只有 `starts_on` / `due_on`，没有独立持久化工时字段；本轮 `小时 / 天` 分组按 `1 天 = 8 小时` 换算并按整天边界保存，不新增合同字段。若产品需要可持久化的精确小时，应另立 Feature 并更新 Core/FFI/CLI/数据库合同。
- iOS UI tests 首次组合运行出现一次任务操作菜单弹出时序抖动；随后单用例重跑与最终 2/2 组合运行均已通过。
- 物理设备 VoiceOver 人工朗读：未运行。
- 物理设备 Increase Contrast 人工视觉验收：未运行。
- 完整 manual IME / Undo-Redo matrix：未运行；shared Markdown parser、format command 与 iOS Markdown UI test 继续通过。
- Windows gpui Markdown editor：不适用；Windows 不渲染该 shared SwiftUI surface。

## 回滚

回滚到上一提交的 Task editor 表单实现；不改动 `description_markdown`、任务保存合同或共享 Markdown parser。
