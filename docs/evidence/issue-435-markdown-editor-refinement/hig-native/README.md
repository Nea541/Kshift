---
slug: /evidence/issue-435-markdown-editor-refinement/hig-native
title: Issue #435 — HIG Native Task Editor Refactor
type: evidence
status: review
updated: "2026-12-16"
owner: "@wyz541"
keywords:
  - HIG
  - macOS
  - SwiftUI
  - Form
  - Task Editor
  - Accessibility
description: 记录 Task editor sheet 与新建/quick-edit popover 从卡片布局重构为系统分组表单，以及后续占位符、状态与优先级语义色、紧凑行布局、单行日期与工时、小时/天工时分组、详情模式大视口、共享控件左轴、固定标签列左对齐与状态平铺分段的最终证据。
---

# Issue #435 — HIG Native Task Editor Refactor

## 结论

第二次终态复验否决了玻璃卡片、渐变背景和多彩药丸方案。最终实现改为系统语义背景上的原生 `Form(.grouped)`，并根据第三至第十一轮复核完成紧凑化、详情模式、popover 同步、共享控件左轴、固定标签列左对齐、单行日期/工时与优先级/状态语义色修正：

- 内容区不再使用渐变、`ultraThinMaterial`、`GlassEffectContainer` 或 `kshiftGlassCard`；分组表单使用系统圆角分组容器与内缩分隔线。
- `ClassicTaskFormRowStyle` 与 `classicInlineField` 使用固定标签列宽并统一左对齐：macOS regular 主标签列基准 `52pt`、短标签列基准 `32pt`，iOS 基准 `76pt` / `40pt`，均通过 `@ScaledMetric(relativeTo: .callout)` 随 Dynamic Type 缩放；标签左缘与控件左缘各共用一条连续轴线，标签与控件间距统一 `8pt`。regular macOS sheet 使用紧凑合并行，compact 与 Accessibility 大字号回退垂直行。
- 首行任务标题为无边框大号输入，不显示“任务名称”标签；描述行保持 shared Markdown workspace。
- 描述占位符只在**空且未聚焦**时显示；获得焦点或输入后立即隐藏，不再与插入光标重叠。
- 状态与优先级均使用同一套紧凑平铺分段选择器：优先级为 P0 红、P1 橙、P2 蓝、P3 中性灰，状态为待处理灰、进行中蓝、受阻橙、已完成绿；状态不再使用下拉菜单，选中态跟随当前值语义色。
- 优先级分段选择器逐项使用统一语义色：P0 红、P1 橙、P2 蓝、P3 中性灰；选中态使用当前优先级语义色的浅底与描边，不再把不同优先级都显示成系统蓝色。
- `优先级` + `状态` 在 regular sheet/popover 合并为一行；regular sheet 与 regular popover 上 `开始日期` + `截止日期` + `工时` 全部合并为同一行；`负责人` 保持独立行。
- 工时提供原生 segmented 单位组 `小时 / 天`；在现有起止日期模型下按 `1 天 = 8 小时` 显示与换算，保存仍按整天边界写入起止日期。
- 详情模式描述编辑视口增大到 `448pt`（compact 为 `360pt`），移除了“编辑基于任务版本”这类内部元数据行；validation/conflict 等可操作状态提示仍保留。
- 新建任务与 quick-edit 的 anchored popover 已与 sheet 共用同一套 `Form(.grouped)` 和原生控件；旧三列卡片、自定义圆角输入壳与 `popoverFieldGroup` 已移除。regular popover 调整为 `640×620`，compact anchored popover 为 `320×420` 并在 Form 内滚动。
- Footer 使用原生 bordered / borderedProminent 按钮；中性次要操作使用 `.tint(.primary)`，Save 使用唯一主 accent，Delete 保留语义红。
- 第七轮对齐修正：负责人 Menu 改为 `.buttonStyle(.plain)`，以 `24pt`（compact `44pt`）最小可点击高度与 3pt/13pt 垂直内边距保持可见头像与相邻控件共用同一左轴；当时的状态菜单使用 `-16pt` leading compensation 抵消 AppKit 内部前导 inset，该菜单已在第十一轮替换为同口径平铺分段。
- 第八轮对齐修正：将 `ClassicTaskFormRowStyle` 与 `classicInlineField` 的标签从尾部对齐改为固定标签列左对齐，所有主字段标签共用同一左缘、所有主控件共用同一控件左缘；同时将 macOS 标签列从 `88pt` 收窄到基准 `52pt`，减少标签与控件之间的空白，并避免四字标签截断。
- 第九轮排期行合并：regular popover 与 regular sheet 共用 `scheduleDurationRow`，把 `开始日期` + `截止日期` + `工时` 放入同一行；常规 popover 参考尺寸调整为 `640×620`，完整保留原生 DatePicker、Stepper 与 `小时 / 天` segmented 单位组的固有宽度，不压缩、不截断；compact 与 Accessibility 大字号仍回退垂直行。
- 第十轮优先级颜色修正：原原生 segmented Picker 的选中态统一使用系统 accent 蓝，导致 P0/P1/P2/P3 被选中时都显示蓝色；改为 `TaskPrioritySegmentedControl`，逐项使用 P0 红 / P1 橙 / P2 蓝 / P3 中性灰语义色，选中态使用当前优先级的浅底与描边；通过 `accessibilityRepresentation` 保留原生 segmented Picker 的 `task-priority` 组和 P0–P3 选项语义。
- 第十一轮状态平铺修正：将状态下拉 `Picker(.menu)`、状态圆点渲染与菜单前导补偿全部移除，改为与优先级共用 `TaskFormSegmentedControl` 的 `TaskStatusSegmentedControl`；四个状态同排平铺，逐项使用待处理灰 / 进行中蓝 / 受阻橙 / 已完成绿语义色，选中态使用当前状态语义色浅底与描边，并通过 `accessibilityRepresentation` 保留原生 segmented Picker 的 `task-status` 组与选项语义。

## Before

- [HIG 复验中的 Before（多卡片 + 多色胶囊）](before-hig-review.png)
- [上一轮迭代的复验截图](before-prior-iteration.png)
- [第三轮反馈 · 占位符与光标重叠](before-placeholder-overlap.png)
- [第三轮反馈 · 状态菜单颜色未区分](before-status-colors.png)
- [第三轮反馈 · 日期与工时分占三行](before-separate-rows.png)
- [第五轮反馈 · 详情模式编辑视口与多余版本元数据行](before-detail-round5.png)
- [第六轮反馈 · 新建任务仍为旧三列卡片布局](before-new-task-popover-round6.png)
- [第七轮反馈 · 新建任务菜单控件可见左缘错位](before-alignment-round7.png)
- [第八轮反馈 · 标签左缘参差](before-alignment-round8.png)
- [第九轮反馈 · 工时独占一行](before-one-row-round9.png)
- [第十轮反馈 · 优先级无法区分颜色](before-priority-colors-round10.png)
- [第十一轮反馈 · 状态仍为下拉菜单](before-status-flat-round11.png)

## After

- [After · Light 完整窗口（合并行 + 小时/天分组）](after-light-full.png)
- [After · 聚焦编辑器（占位符已隐藏）](after-focused-placeholder.png)
- [After · 状态菜单 Light（逐项语义色）](after-status-menu-light.png)
- [After · 状态菜单 Dark（逐项语义色）](after-status-menu-dark.png)
- [After · 工时切换为小时（4 天 = 32 小时）](after-duration-hours.png)
- [After · Dark 完整窗口](after-dark-full.png)
- [After · Accessibility 3](after-accessibility3-full.png)
- [After · 详情模式（448pt 大视口，无版本元数据行）](after-detail-full.png)
- [After · 新建任务 Popover（HIG grouped form）](after-new-task-popover-round6.png)
- [After · 新建任务 Popover Dark](after-new-task-popover-dark-round6.png)
- [After · 新建任务 Popover Accessibility 3](after-new-task-popover-accessibility3-round6.png)
- [After · 第七轮新建任务 Popover（共享可见左轴）](after-alignment-new-task-round7.png)
- [After · 第七轮字段裁剪（标签右缘 / 控件左缘对齐）](after-alignment-fields-round7.png)
- [After · 第七轮状态菜单（语义色圆点 + checkmark）](after-alignment-status-menu-round7.png)
- [After · 第七轮详情 Sheet 对齐](after-alignment-sheet-round7.png)
- [After · 第七轮 Dark 对齐](after-alignment-dark-round7.png)
- [After · 第七轮 Accessibility 3 对齐](after-alignment-accessibility3-round7.png)
- [After · 第八轮新建任务 Popover（固定标签列左对齐）](after-alignment-new-task-round8.png)
- [After · 第八轮字段裁剪（标签左缘 / 控件左缘对齐）](after-alignment-fields-round8.png)
- [After · 第八轮详情 Sheet](after-alignment-sheet-round8.png)
- [After · 第八轮 Dark](after-alignment-dark-round8.png)
- [After · 第八轮 Accessibility 3](after-alignment-accessibility3-round8.png)
- [After · 第九轮新建任务 Popover（日期与工时同一行）](after-one-row-new-task-round9.png)
- [After · 第九轮字段裁剪（开始日期 / 截止日期 / 工时同一行）](after-one-row-fields-round9.png)
- [After · 第九轮 Dark](after-one-row-dark-round9.png)
- [After · 第九轮 Accessibility 3](after-one-row-accessibility3-round9.png)
- [After · 第十轮优先级语义色（默认 P2）](after-priority-colors-round10.png)
- [After · 第十轮 P0 选中态（红色）](after-priority-p0-selected-round10.png)
- [After · 第十轮新建任务 Popover](after-priority-new-task-round10.png)
- [After · 第十轮 Dark](after-priority-dark-round10.png)
- [After · 第十轮 Accessibility 3](after-priority-accessibility3-round10.png)
- [After · 第十一轮状态平铺分段（Dark，待处理选中）](after-status-segments-dark-round11.png)
- [After · 第十一轮状态平铺分段（Light，待处理选中）](after-status-segments-light-round11.png)
- [After · 第十一轮状态平铺分段（Accessibility 3）](after-status-segments-accessibility3-round11.png)
- [After · 第十一轮优先级/状态同排裁剪](after-status-segments-row-round11.png)

## 实现

- `TaskEditorView`
  - `compactSheetContent`、`detailSheetContent` 与 `popoverFormContent` 共用 `taskEditorForm(paneHeight:scheduleLayout:showsValidationMessage:)`；统一使用 SwiftUI 原生 `Form(.grouped)`、`ClassicTaskFormRowStyle` 与系统语义背景。详情模式编辑视口为 regular `448pt` / compact `360pt`，popover 为 `96pt`。
  - 删除旧 popover 的 `popoverFields`、`popoverFieldGroup`、`metadataFieldGroup`、`fieldGroup`、`TaskPopoverInputSurface`、`TaskMetadataControlLabel`，新建任务与 quick-edit 不再保留三列卡片或内层圆角输入框。
  - `TaskEditorScheduleLayout` 简化为 `stacked` / `inline`：regular sheet 与 regular popover 共用 `priorityStatusRow` + `scheduleDurationRow`（`开始日期` + `截止日期` + `工时` 同一行）；compact / Accessibility 大字号回退 `startDateFormRow` / `dueDateFormRow` / `durationFormRow` 垂直行。`startDueDateRow` 已移除。
  - `TaskEditorPresentation.anchoredPopover` 用于 quick-edit 锚定 popover；regular popover 固定 `640×620` 以容纳单行三字段，compact anchored popover 使用 `320×420` 并保留系统锚定呈现。新建任务继续使用 `.popover` 和系统默认 compact presentation，避免 Form 在无高度约束的 popover 中塌陷。
  - `ClassicTaskFormRowStyle(labelWidth:)` 使用固定标签列宽、`HStack(alignment: .center, spacing: 8)` 与 `.frame(width: labelWidth, alignment: .leading)`，使标签左对齐且控件紧跟其后；Accessibility 大字号下纵向堆叠并保持左对齐。
  - `classicInlineField` 使用显式 `labelWidth` 与 `.lineLimit(1)` + `.multilineTextAlignment(.leading)` + `.frame(width: labelWidth, alignment: .leading)`；macOS 主标签列基准 `52pt` / 短标签 `32pt`，iOS 为 `76pt` / `40pt`，并由 `@ScaledMetric(relativeTo: .callout)` 随动态字号缩放。
  - `priorityStatusRow`：`优先级` + `状态` 同一行，两者均使用同一套 `TaskFormSegmentedControl` 平铺分段。
  - `priorityPicker` 使用 `TaskPrioritySegmentedControl` 并以 `usesExpandedTouchTarget` 在 macOS regular `40×24pt` 分段与 compact/touch `36×44pt` 分段之间切换；每项 `foregroundStyle(option.tint)`：urgent 红、high 橙、medium 蓝、low 中性灰。
  - `statusPicker` 使用 `TaskStatusSegmentedControl`，在 macOS regular 使用 `56×24pt` 分段、compact/touch 使用 `50×44pt` 分段；每项按待处理灰、进行中蓝、受阻橙、已完成绿着色，顺序固定为待处理 → 进行中 → 受阻 → 已完成。
  - `TaskFormSegmentedControl` 作为优先级与状态的共享实现，使用中性 `Color.primary.opacity(0.06)` 轨道、当前值 `tint` 的浅底与 0.75pt 描边（Dark `0.24/0.55`，Light `0.14/0.36`）、`matchedGeometryEffect` 选中滑块与 Reduce Motion 回退；`accessibilityRepresentation` 内嵌原生 segmented `Picker` 并显式匹配分组宽度，使 `task-priority` 下保留 P0–P3、`task-status` 下保留四个状态选项的可访问语义。
  - `scheduleDurationRow`：`开始日期` + `截止日期` + `工时` 同一行，由 regular sheet 与 regular popover 共用；三组原生控件保持固有宽度，不使用 `.minimumScaleFactor`、截断或缩小 control size。
  - `assigneeFormRow`：原生 menu，包含头像、姓名和 chevron。
  - 第十一轮删除 `statusDotImage(for:)`、`statusPickerLeadingCompensation` 与状态下拉 `Picker(.menu)`，状态不再保留下拉入口；`TaskStatusSegmentedControl` 与优先级共用轨道、选中滑块、字号、Reduce Motion 与 AX 结构，AX 角色计数由 6 个 radio button 增至 10 个（P0–P3、四个状态、小时/天）。
  - 负责人 Menu 使用 `.menuStyle(.button)`、`.buttonStyle(.plain)`、`.menuIndicator(.hidden)`；label 垂直内边距为 regular `3pt` / compact `13pt`，最小高度为 regular `24pt` / compact `44pt`，既移除 bordered button 的可见 padding，也满足 AX pointer target 要求。
  - `TaskDurationUnit` 提供 `小时 / 天` 分组、`hoursPerDay = 8`、显示值换算与整天边界映射；`TextField` + 原生 `Stepper` + segmented Picker 组合为工时控件。
  - 移除 `editorStatusMessages` 中的静态“编辑基于任务版本”行；状态区只在 validation/conflict 时显示。popover 将 validation 保留在固定 footer、conflict 保留在表单内，避免重复提示。
  - Footer 使用 `.bordered` / `.borderedProminent`；移除 `sheetBackdrop` 渐变、`GlassEffectContainer` 表单底板和 `kshiftGlassCard`。
- `MarkdownEditorView`
  - 模式统一为中文 `实时预览` / `源码`；macOS 为轻量文本 Menu，iOS 保留 segmented control。
  - 工具栏 3 组紧凑左对齐；`MarkdownToolbarMetrics` 在 shared layer 以运行时分派 `.pointer`（32pt）与 `.touch`（44pt），不使用 `#if os`。
  - 占位符判断为 `text.isEmpty && !isFocused`；源码模式显示同高提示行，切换不产生布局跳动。
- `docs/specs/ui.md`
  - 更新 `UI-EDIT-001`、`UI-PPL-020/024/025/028/033/043/044/045/047/048`、`QA-UI-018/019`，要求新建任务与 quick-edit popover 复用 compact HIG grouped form；regular popover 使用 `640×620` 并将开始日期/截止日期/工时排在单行，禁止裁切或压缩原生控件；优先级与状态必须均为紧凑平铺分段选择器，逐项使用语义色（P0 红 / P1 橙 / P2 蓝 / P3 中性灰；待处理灰 / 进行中蓝 / 受阻橙 / 已完成绿）并保留 AX 组/单选语义。
- `capabilities/ui-map.v1.json`
  - 更新 `swiftui.task.create` 与 `swiftui.task.update.editor` 的 surface 描述（ASCII），说明新建/quick-edit popover 共用 HIG grouped native form，并使用同口径语义色优先级与状态分段选择器。

## 实际验证

| 检查 | 命令或来源 | 实际结果 |
| --- | --- | --- |
| Task editor / toolbar tests | `KSHIFT_CARGO_OFFLINE=1 swift test --filter ToolbarCompositionTests` | PASS — 13/13，包含优先级与状态分段语义色/共享实现测试 |
| Full Swift tests | `KSHIFT_CARGO_OFFLINE=1 swift test` | PASS — 202 KshiftCore tests, 11 skipped, 0 failures；6 adapter tests；7 Swift Testing tests |
| macOS Debug build | `xcodebuild -scheme Kshift-macOS -configuration Debug -destination 'platform=macOS' -derivedDataPath build/DerivedData build` | PASS — `BUILD SUCCEEDED` |
| iOS Debug build | `xcodebuild ... -scheme Kshift-iOS -destination 'generic/platform=iOS Simulator' ARCHS=arm64 ONLY_ACTIVE_ARCH=YES build` | PASS — `BUILD SUCCEEDED` |
| iOS UI tests | 未运行 — 本机 CoreSimulator 1174.21.0 低于 Xcode 27.3 要求的 1215.3.0，无法启动模拟器 | 未运行（原因见证据边界） |
| macOS AX audit（regular） | `swift scripts/audit-macos-accessibility.swift`（最终 macOS Debug build，新建任务 popover 打开） | PASS — 368 elements / 74 interactive / 0 issues |
| macOS AX audit（Accessibility 3） | `swift scripts/audit-macos-accessibility.swift`（Accessibility 3，新建任务 popover 打开） | PASS — 366 elements / 74 interactive / 0 issues |
| R0 | `./scripts/check-r0.sh` | PASS |
| Capability catalog | `python3 scripts/check_capability_catalog.py` | PASS — 69 capabilities / 50 RPCs |
| Platform / UI boundaries | `./scripts/check-platform-boundaries.sh`、`python3 scripts/check_ui_capability_boundaries.py`、`python3 scripts/test_check_ui_capability_boundaries.py` | PASS — 26 UI boundary tests |
| Reverse coverage | `python3 scripts/check_reverse_coverage.py` | PASS — 69 capabilities / 50 RPCs |
| CLI contract | `bash scripts/test-cli-contract.sh` | PASS |
| Issue relations | `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 435` | PASS — 0 errors / 0 warnings |
| Manual interaction | 真实 Debug App（CUA） | PASS — 新建任务 popover 中 `优先级` 与 `状态` 同排平铺；点击 `进行中` 后 `task-status` AX value 更新为 `进行中`；Light、Dark、Accessibility 3 下四个状态选项全部可见、无裁切 |
| Status flat segments | `after-status-segments-dark-round11.png`、`after-status-segments-light-round11.png`、`after-status-segments-row-round11.png` | PASS — 待处理灰、进行中蓝、受阻橙、已完成绿；待处理选中态为灰色浅底/描边，四个选项均以文字与颜色区分 |
| Priority semantic colors | `after-priority-new-task-round10.png`（历史对照） | PASS — P0 红、P1 橙、P2 蓝、P3 中性灰保持不变 |

原始输出：

- [markdown-toolbar-tests.txt](markdown-toolbar-tests.txt)
- [swift-tests.txt](swift-tests.txt)
- [macos-build.txt](macos-build.txt)
- [ios-build.txt](ios-build.txt)
- [ios-tests.txt](ios-tests.txt)
- [ax-audit.json](ax-audit.json)
- [ax-audit-accessibility3.json](ax-audit-accessibility3.json)
- [r0.txt](r0.txt)
- [catalog.txt](catalog.txt)
- [platform-boundaries.txt](platform-boundaries.txt)
- [ui-boundaries.txt](ui-boundaries.txt)
- [ui-boundary-tests.txt](ui-boundary-tests.txt)
- [reverse-coverage.txt](reverse-coverage.txt)
- [cli-contract.txt](cli-contract.txt)
- [issue-relations.txt](issue-relations.txt)
- [worktree-audit.txt](worktree-audit.txt)
- [第十一轮 Swift tests](swift-tests-round11.txt)
- [第十一轮 macOS build](macos-build-round11.txt)
- [第十一轮 iOS arm64 build](ios-build-round11.txt)
- [第十一轮 AX audit](ax-audit-round11.json)
- [第十一轮 AX audit（Accessibility 3）](ax-audit-accessibility3-round11.json)
- [第十一轮 R0](r0-round11.txt)
- [第十一轮 catalog](catalog-round11.txt)
- [第十一轮 platform/UI boundaries](platform-ui-boundaries-round11.txt)
- [第十一轮 reverse coverage](reverse-coverage-round11.txt)
- [第十一轮 CLI contract](cli-contract-round11.txt)
- [第十一轮 issue relations](issue-relations-round11.txt)

## 证据边界

- 工时转换：当前 Task 合同只有 `starts_on` / `due_on`，没有独立持久化工时字段；本轮 `小时 / 天` 分组按 `1 天 = 8 小时` 换算并按整天边界保存，不新增合同字段。若产品需要可持久化的精确小时，应另立 Feature 并更新 Core/FFI/CLI/数据库合同。
- 本轮 iOS UI tests 未运行：当前 Xcode 27.3 要求的 CoreSimulator 版本为 1215.3.0，本机为 1174.21.0，模拟器设备服务不可用；iOS Debug 编译已通过 arm64 simulator generic build 验证，历史轮次的 UI test 结果仍保留在上方原始输出中。
- iOS Debug build 使用 `ARCHS=arm64 ONLY_ACTIVE_ARCH=YES` 以匹配本机已构建的 arm64 simulator FFI；默认 generic 双架构链接因缺少 x86_64 FFI slice 未作为本轮通过项。
- 物理设备 VoiceOver 人工朗读：未运行。
- 物理设备 Increase Contrast 人工视觉验收：未运行。
- 完整 manual IME / Undo-Redo matrix：未运行；shared Markdown parser、format command 与既有回归测试继续通过。
- Windows gpui Markdown editor：不适用；Windows 不渲染该 shared SwiftUI surface。

## 回滚

回滚到上一提交的 Task editor 表单与 popover 实现（恢复原标签列宽、尾部对齐与两行排期）；不改动 `description_markdown`、任务保存合同或共享 Markdown parser。优先级/状态回滚时需同时恢复原生单色 segmented Picker 或状态下拉菜单及其 AX 语义。
