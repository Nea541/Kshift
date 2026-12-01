---
slug: /evidence/source-reader
title: GitHub Source Reader 证据
type: report
status: active
updated: "2026-12-02"
keywords:
  - Source Reader
  - GitHub
  - macOS
  - iOS
  - WindowGroup
  - 证据
description: 记录 Issue #229 的 Source Reader 模型、独立多窗口、compact sheet、freshness 和回归证据。
---

# GitHub Source Reader 证据

结论：Issue #229 已实现独立 macOS modeless Source Reader、同一 source 默认去重与显式复制、不同项目并行窗口、iOS compact full-screen sheet，以及原文与 Kshift context 的视觉隔离。

## 权威入口

- Feature：[#224](https://github.com/wyz541/Kshift/issues/224)
- Task：[#229](https://github.com/wyz541/Kshift/issues/229)
- Decision：[#225](https://github.com/wyz541/Kshift/issues/225)
- Active Spec：[KS-INT](../../specs/integration.md)、[KS-UI](../../specs/ui.md)
- Contract：[GitHub Integration v1](../../contracts/github-integration-v1.md)、[Protocol](../../contracts/protocol-v0.1.md)
- Product fixture：`Sources/KshiftCore/SourceReaderDemoFixtures.swift`
- Core boundary：`Sources/KshiftCore/SourceReaderModels.swift`
- UI：`Sources/KshiftUI/SourceReader/`
- Peek hand-off：`Sources/KshiftUI/WorkList/WorkListStyle.swift` 的 `KshiftOpenSourceRequest`，由 WorkItemPeek 发出，app-level resolver 映射为 `SourceReaderIdentity`。
- Tests：`Tests/KshiftCoreTests/SourceReaderTests.swift`、`Apps/KshiftIOSUITests/KshiftIOSUITests.swift`

## 截图

| 文件 | 内容 |
| --- | --- |
| `macos-single-window.png` | 单个 macOS modeless 原文窗口；正文、provider-order comments 和独立 Kshift context |
| `macos-multi-discussion-a.png` / `macos-multi-discussion-b.png` | 同一 Discussion 的两个显式实例，证明 `⌘⇧O` 复制语义所需的独立 window identity |
| `macos-different-project-pr.png` | 与 Discussion 同时打开的 Customer Follow-up 项目 PR 原文窗口 |
| `macos-stale-issue.png` | stale Issue；明确显示“数据已过期”和最后同步时间 |
| `macos-multiwindow-contact-sheet.png` | 四个窗口的集成总览：同 source 复制、不同项目、PR 和 stale |
| `ios-source-reader-sheet.png` | iOS compact full-screen Source Reader sheet |
| `ios-source-reader-sheet-closed.png` | 关闭 sheet 后恢复原 Workspace 项目 Tab、排期筛选和滚动上下文 |

所有图片的 SHA-256、字节数和采集平台记录在 [`manifest.json`](manifest.json)。

## 已运行检查

| 检查 | 结果 |
| --- | --- |
| `scripts/build-ffi.sh macos` | 通过 |
| `swift build` | 通过 |
| `swift test` | 通过；KshiftCoreTests 执行 104 项、3 项 live skip、0 failure；Adapter tests 6 项通过 |
| `cargo test --workspace` | 通过；全部 Rust unit/integration/doc tests 通过 |
| macOS `xcodebuild build` | 通过 |
| iOS Simulator `xcodebuild build` | 通过 |
| `KshiftIOSUITests/testSourceReaderCompactSheetRestoresPlannerContext` | 通过；sheet 打开、原文身份存在、关闭后恢复 `project-switcher` |
| `python3 scripts/check_capability_catalog.py` | 通过；35 capabilities、26 RPCs |
| `python3 scripts/check_ui_capability_boundaries.py` | 通过；2 platforms、26 mappings、4 exceptions |

## 可重复采集

macOS：

```bash
KSHIFT_DEMO_MODE=1 \
KSHIFT_SOURCE_READER_DEMO=1 \
KSHIFT_SOURCE_READER_EVIDENCE_MODE=multi \
KSHIFT_RESET_PLANNER_VIEW_STATE=1 \
build/DerivedData/Build/Products/Debug/Kshift-macOS.app/Contents/MacOS/Kshift-macOS
```

iOS Simulator：

```bash
xcrun simctl ui <UDID> content_size medium
xcodebuild -project Kshift.xcodeproj -scheme Kshift-iOS \
  -destination 'platform=iOS Simulator,id=<UDID>' \
  -only-testing:Kshift-iOS-PlannerUITests/KshiftIOSUITests/testSourceReaderCompactSheetRestoresPlannerContext \
  test CODE_SIGNING_ALLOWED=NO
```

截图来自 deterministic demo boundary，不调用 GitHub.com，不包含 token 或私有内容。

## 未运行项

- 未使用真实 GitHub installation/repository 做四窗口并发 live soak；由 #231 端到端验收覆盖。
- WorkItemPeek 到 Source Reader 的 request 映射由单元测试覆盖；本地 iOS UI automation 在 #227 Work List 行点击上存在既有 hit-point 失败，因此未把该交互写成稳定截图证据。
- 未运行 Instruments memory leak/footprint 场景；窗口关闭时 registry 注销和 `@StateObject` 释放由代码路径与单元测试覆盖，但不替代 Instruments 证据。
- 未自动化验证 macOS Window menu 的窗口枚举；实现使用 SwiftUI `WindowGroup(for:)` 标准 scene，人工菜单路径未录屏。
- 未在 iOS physical device 采集截图；本轮为 iOS 27.0 Simulator。
- typed attachments 尚未进入当前 `GetGitHubSourceDocument` contract；原文 Markdown 内链接可见，但不声称附件已完整加载。

## 清理

截图已迁移到 `docs/evidence/source-reader/`。branch 和 worktree 按本 Task 要求保留，Issue 不关闭。
