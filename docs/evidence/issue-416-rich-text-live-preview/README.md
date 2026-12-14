---
slug: /evidence/issue-416-rich-text-live-preview
title: Issue #416 — Markdown Rich Text Live Preview
type: evidence
status: review
updated: "2026-12-14"
owner: "@wyz541"
keywords:
  - Markdown
  - Live Preview
  - Rich Text
  - SwiftUI
  - macOS
  - iOS
  - Accessibility
description: Evidence for the shared SwiftUI Markdown Live Preview editor, selection-aware formatting toolbar, active-line marker reveal, and Markdown source preservation.
---

# Issue #416 — Markdown Rich Text Live Preview

## 结论

Task editor 的描述区已升级为 shared SwiftUI Markdown Live Preview：

- Task editor sheet 与 quick-edit popover 共用同一个编辑面。
- 默认模式为 `Live Preview`，`源码` 作为原始 Markdown escape hatch。
- 模式 picker 下方是作用于当前 selection 的格式工具栏：粗体、斜体、删除线、行内代码、标题、无序列表、有序列表、引用、链接。
- 非活动 Markdown 控制标记隐藏；caret/selection 进入对应 block/span 时显露原始标记。
- Bullet list 在非活动行显示 `•`，但 backing source 仍是 Markdown `-`；切换活动行后显示原始 `-`。
- Markdown source 始终是唯一保存值。

## Before / After

| Before：源码/预览二选一 | After：macOS Live Preview + toolbar |
| --- | --- |
| [Before](before-source-preview.png) | [After](after-live-preview-light.png) |

| macOS 源码模式 | iOS：非活动标记隐藏 |
| --- | --- |
| [Source mode](after-source-mode-light.png) | [iOS hidden markers](after-ios-live-preview-hidden-markers.png) |

| iOS：活动行显露 Markdown 标记 |
| --- |
| [iOS active markers](after-ios-live-preview-active-markers.png) |

## 交互结果

- `Live Preview` 默认打开；已有 Markdown 立即显示 heading、inline emphasis、list 和 paragraph 结构。
- 当 caret 在 heading 行时，原始 heading marker 显露；其他行保持 rendered。
- 当 caret 在 bold/list 行时，`-` 与 `**` 等原始标记显露；离开后恢复隐藏与 rendered bullet。
- 工具栏作用于当前 selection，而不是向文档末尾追加模板。
- `MarkdownEditorTests` 覆盖：
  - parser spans；
  - marker visibility；
  - bold wrap/toggle off；
  - heading/quote/list toggle；
  - link wrap/remove；
  - Unicode selection；
  - bullet presentation/source round-trip。
- iOS XCUITest 输入 Markdown 后：
  - Live Preview TextView 存在；
  - format toolbar 与 bold button 存在；
  - 非活动截图隐藏 markers；
  - 活动截图显露 list/bold markers；
  - 切换 `源码` 后 `markdown-source-editor` 存在。

完整结果见 [`interaction-results.json`](interaction-results.json)。

## 实际检查

```text
swift build --target KshiftUI
PASS

KSHIFT_FFI_PATH=<worktree>/.build/ffi/macos/libkshift_ffi.a \
  swift test
PASS — 183 KshiftCore tests + 3 FFI + 6 adapter tests, 11 skipped, 0 failures; 7 Swift Testing tests passed

swift test --filter MarkdownEditorTests
PASS — 13/13

swift test --filter ProjectNaturalDateTests
PASS — 3/3

xcodebuild -project Kshift.xcodeproj -scheme Kshift-macOS \
  -configuration Debug -destination 'platform=macOS' \
  -derivedDataPath build/DerivedData build
BUILD SUCCEEDED

xcodebuild -project Kshift.xcodeproj -scheme Kshift-iOS \
  -configuration Debug -destination 'platform=iOS Simulator,name=iPhone 18 Pro,OS=27.0' \
  -derivedDataPath build/DerivedData-iOS build
BUILD SUCCEEDED

xcodebuild ... -only-testing:Kshift-iOS-PlannerUITests/KshiftIOSUITests/testTaskMarkdownEditorWritesAndPreviewsBlocks test
TEST SUCCEEDED — 1/1

swift scripts/audit-macos-accessibility.swift <pid> accessibility-audit.json \
  'markdown-mode,markdown-format-toolbar,markdown-format-bold,markdown-format-link,markdown-live-preview-editor,task-title'
PASS — 375 elements, 68 interactive, 0 issues, 0 missing, 0 duplicate
```

```text
./scripts/check-r0.sh
PASS

./scripts/check-platform-boundaries.sh
PASS — 2 platforms / 62 mappings / 15 exceptions

python3 scripts/check_capability_catalog.py
PASS — 69 capabilities / 50 RPCs

python3 scripts/check_reverse_coverage.py
PASS — 69 capabilities / 50 RPCs / 50 client methods / 57 FFI symbols

bash scripts/test-cli-contract.sh
PASS
```

## 实现边界

- 使用 SwiftUI 26 原生 `TextEditor(Binding<AttributedString>, selection: Binding<AttributedTextSelection>)`，没有引入第三方富文本依赖，也没有向 shared UI 引入 AppKit/UIKit。
- `MarkdownLivePreviewDocument` 只解析 presentation spans；`MarkdownFormattingEngine` 对 Markdown backing string 执行确定性选区转换。
- `MarkdownLivePreviewDisplayText` 只负责活动/非活动 bullet 的可逆显示映射；保存与模式切换始终取回 Markdown source。
- 工具栏在 `源码` 模式隐藏，避免误以为 raw source 已被 rich-text 编辑。

## 未覆盖

- 未进行物理 iPhone 设备上的中文输入法 marked-text 手工矩阵；iOS UI test 使用 XCTest 文本输入，不覆盖软键盘 candidate/composition UI。
- 未进行完整 manual Undo/Redo matrix；格式命令和 source round-trip 已有确定性单元测试。
- 图片 Markdown 不会远程下载或内嵌；只作为文本/link presentation 保留。
- Windows Rich Text 不在本 Issue 范围。
- macOS 截图窗口高度受当前显示环境限制为 845pt，文件名记录实际尺寸。

## Raw verification files

- [Swift tests](swift-tests.txt)
- [macOS build](macos-build.txt)
- [iOS build](ios-build.txt)
- [iOS UI test](ios-ui-test.txt)
- [Platform/catalog/CLI checks](platform-checks.txt)
- [Accessibility audit](accessibility-audit.json)
- [Screenshot metrics](screenshot-metrics.json)
- [Interaction results](interaction-results.json)
