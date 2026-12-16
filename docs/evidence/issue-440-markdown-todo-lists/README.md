---
slug: /evidence/issue-440-markdown-todo-lists
title: Issue #440 — Markdown TODO 与有序 TODO 支持
type: evidence
status: review
updated: "2026-12-16"
owner: "@wyz541"
keywords:
  - Markdown
  - TODO
  - Ordered List
  - Formatting Toolbar
  - SwiftUI
  - Accessibility
description: 记录 Markdown 编辑器新增普通 TODO、有序 TODO 的插入命令、Live Preview 识别与只读 Markdown checkbox 渲染的验证证据。
---

# Issue #440 — Markdown TODO 与有序 TODO 支持

## 结论

shared SwiftUI Markdown 编辑器现已支持两类任务列表：

- `待办事项`：工具栏插入 `- [ ] `，再次应用移除完整前缀。
- `有序待办`：工具栏插入 `1. [ ] `、`2. [ ] ` 等递增前缀；多行选区按行生成连续编号，再次应用移除完整前缀。
- Live Preview 识别 `- [ ]` / `* [ ]` / `+ [ ]` 与 `1. [ ]`，同时支持 `[x]` / `[X]` 已完成状态；保留可编辑 Markdown marker 和 source round-trip。
- `KshiftMarkdownText` 为无序与有序 TODO 渲染 `square` / `checkmark.square.fill` checkbox；checked 项文本显示删除线和 secondary 色。
- 不新增独立 Todo 数据模型、Rust Core 能力或持久化合同；Markdown 文本仍是唯一 truth。

## Before / After

- [Before · Markdown 编辑器（尚无 TODO 入口）](before-markdown-editor-light.png)
- [After · 工具栏新增待办事项与有序待办入口](after-markdown-todo-toolbar.png)
- [After · Dark 新建任务弹窗（实际插入普通与有序 TODO）](after-markdown-todo-dark.png)
- [After · Light 新建任务弹窗](after-markdown-todo-light.png)
- [After · Accessibility 3 新建任务弹窗](after-markdown-todo-accessibility3.png)

## 实现

- `Sources/KshiftUI/Markdown/MarkdownLivePreview.swift`
  - `MarkdownFormattingCommand` 新增 `todoList`（`待办事项`）与 `orderedTodoList`（`有序待办`）。
  - `MarkdownLivePreviewKind` 新增 `.todo(checked:)` 与 `.orderedTodo(checked:)`。
  - `MarkdownLivePreviewDocument` 识别无序（`-` / `*` / `+`）与有序（`1.`）TODO marker，支持 `[ ]`、`[x]`、`[X]`。
  - `MarkdownFormattingEngine` 对当前行和多行选区写入／移除完整前缀；有序 TODO 按选区行号递增；列表类型切换时先移除旧列表标记。
  - Live Preview styler 保留待办 marker 为可编辑文本，对 checked 内容应用删除线和 secondary 色。
- `Sources/KshiftUI/Markdown/MarkdownEditorView.swift`
  - block formatting tool group 增加两个 TODO 按钮，带 help、accessibility label/value、active 状态与稳定 identifier。
  - `MarkdownBlockParser` 新增 `.todo`、`.orderedTodo`；`KshiftMarkdownText` 使用原生 SF Symbol checkbox 渲染并区分完成态。
- `docs/specs/ui.md`
  - 新增 `UI-PPL-049` 和 `QA-UI-020`，约束 TODO / 有序 TODO 的插入、切换、marker 解析、Live Preview 与只读渲染。
- `capabilities/ui-map.v1.json`
  - 更新 `swiftui.task.create`、`swiftui.task.get`、`swiftui.task.update.editor` 的 surface 描述（ASCII）。

## 实际验证

| 检查 | 命令或来源 | 实际结果 |
| --- | --- | --- |
| Markdown editor tests | `KSHIFT_CARGO_OFFLINE=1 swift test --filter MarkdownEditorTests` | PASS — 18 tests，0 failures |
| Toolbar composition tests | `KSHIFT_CARGO_OFFLINE=1 swift test --filter ToolbarCompositionTests` | PASS — 10 tests，0 failures |
| Full Swift tests | `KSHIFT_CARGO_OFFLINE=1 swift test` | PASS — 201 KshiftCore tests, 11 skipped, 0 failures；6 adapter tests；7 Swift Testing tests |
| macOS Debug build | `xcodebuild -scheme Kshift-macOS -configuration Debug -destination 'platform=macOS' -derivedDataPath build/DerivedData build` | PASS — `BUILD SUCCEEDED` |
| iOS arm64 Simulator Debug build | `xcodebuild -scheme Kshift-iOS -destination 'generic/platform=iOS Simulator' ARCHS=arm64 ONLY_ACTIVE_ARCH=YES build` | PASS — `BUILD SUCCEEDED` |
| iOS UI tests | 未运行 — 本机 CoreSimulator 1174.21.0 低于 Xcode 27.3 要求的 1215.3.0 | 未运行（原因见证据边界） |
| macOS AX audit（regular） | `swift scripts/audit-macos-accessibility.swift`（新建任务 popover 打开） | PASS — 354 elements / 69 interactive / 0 issues |
| macOS AX audit（Accessibility 3） | `swift scripts/audit-macos-accessibility.swift`（Accessibility 3，新建任务 popover 打开） | PASS — 353 elements / 69 interactive / 0 issues |
| R0 | `./scripts/check-r0.sh` | PASS |
| Capability catalog | `python3 scripts/check_capability_catalog.py` | PASS — 69 capabilities / 50 RPCs |
| Platform / UI boundaries | `./scripts/check-platform-boundaries.sh`、`python3 scripts/check_ui_capability_boundaries.py`、`python3 scripts/test_check_ui_capability_boundaries.py` | PASS — 26 UI boundary tests |
| Reverse coverage | `python3 scripts/check_reverse_coverage.py` | PASS — 69 capabilities / 50 RPCs |
| CLI contract | `bash scripts/test-cli-contract.sh` | PASS |
| Issue relations | `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 440` | PASS — 0 errors / 0 warnings |
| Manual interaction | 真实 Debug App（CUA） | PASS — 点击 `待办事项` 后输入 `Buy milk` 生成 `- [ ] Buy milk`；点击 `有序待办` 生成 `1. [ ] `，输入 `Ship it` / `Review it` 后 Live Preview 显示两类待办；按钮 AX value 随选区更新为 `已应用` |

## 原始输出

- [Markdown editor tests](markdown-editor-tests.txt)
- [Toolbar tests](toolbar-tests.txt)
- [Full Swift tests](swift-tests.txt)
- [macOS build](macos-build.txt)
- [iOS arm64 build](ios-build.txt)
- [AX audit](ax-audit.json)
- [AX audit Accessibility 3](ax-audit-accessibility3.json)
- [R0](r0.txt)
- [Catalog](catalog.txt)
- [Platform/UI boundaries](platform-ui-boundaries.txt)
- [Reverse coverage](reverse-coverage.txt)
- [CLI contract](cli-contract.txt)
- [Issue relations](issue-relations.txt)

## 证据边界

- iOS UI tests 本轮未运行：当前 Xcode 27.3 要求的 CoreSimulator 版本为 1215.3.0，本机为 1174.21.0，模拟器设备服务不可用；iOS arm64 Simulator Debug build 已通过。
- 实时预览保留可编辑 Markdown TODO marker（`- [ ]`、`1. [ ]`）而只读 `KshiftMarkdownText` 渲染 checkbox；本轮不实现只读预览内的交互式 checkbox 点击切换。
- 物理设备 VoiceOver 人工朗读：未运行。
- 物理设备 Increase Contrast 人工视觉验收：未运行。
- 完整 manual IME / Undo-Redo matrix：未运行；既有 Markdown parser、format command 与 Swift 回归测试继续通过。
- Windows gpui Markdown editor：不适用；Windows 当前不渲染该 shared SwiftUI surface。

## 回滚

移除 `todoList` / `orderedTodoList` 命令、TODO parser kind、`KshiftMarkdownText` checkbox 分支与对应 toolbar 按钮，并回退 `UI-PPL-049` / `QA-UI-020` 与 UI mapping 描述；不改动 Markdown backing string、任务保存合同或既有列表行为。
