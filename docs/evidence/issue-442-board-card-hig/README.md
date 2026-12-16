---
slug: /evidence/issue-442-board-card-hig
title: Issue #442 — Apple HIG Board Task Card
type: evidence
status: review
updated: "2026-12-16"
owner: "@wyz541"
keywords:
  - macOS
  - SwiftUI
  - Board
  - Apple HIG
  - Liquid Glass
description: 记录 Kshift 人员分组看板任务卡按 Apple HIG 重构的 Before/After、交互、AX、构建与测试证据。
---

# Issue #442 — Apple HIG Board Task Card

## 结论

看板任务卡已从固定三行、四角散落控件的“表单式卡片”重构为内容驱动的两层结构：

- **主行**：44pt 完成控件与标题首行视觉中线对齐，标题始终使用 `.primary` 高对比度。
- **按需元数据行**：从标题起始线排列中性优先级、文字状态、备注和共享负责人提示；无元数据时不占行。
- **去重状态与负责人**：`.todo` / `.done` 不再出现第二行同心圆圈或对勾；人员分组列内不再重复显示当前列负责人头像，多负责人任务只显示其他共享负责人的单色 `person.2` 文本。
- **收敛材质与色彩**：卡片只使用一个原生 `Glass.regular.interactive()` 外表面；暗色模式亮度从约 `#5E5C5B` 降至 `#3F3E3E`，不再叠加高亮底板与硬描边；正常优先级为中性单色，只有 urgent / blocked / done 保留克制语义色。
- **渐进式更多操作**：macOS `...` 在 hover / focus 时淡入并带轻量 hover 反馈；iOS 保持可见的 `任务操作`；`contextMenu` 与 44pt hit target 保持完整。
- **响应式高度**：移除固定最小高度与三行布局，卡片随标题、元数据和 Dynamic Type 自动收紧或增长。

## Before / After

![Board task card before and after — Light](before-after-board-light.png)

![Board task card before and after — Dark](before-after-board-dark.png)

- [Before · main Light](before-board-main-light.png)
- [Before · main Dark](before-board-main-dark.png)
- [After · Light](after-board-light.png)
- [After · Dark](after-board-dark.png)
- [After · Accessibility 3](after-board-accessibility3.png)
- [After · macOS hover](after-board-hover-light.png)
- [After · Reduce Transparency Dark](after-board-reduce-transparency-dark.png)
- [After · Reduce Transparency Light](after-board-reduce-transparency-light.png)

所有 macOS 截图来自最终 Debug build 的 bundled DemoKshiftClient。带窗口渲染的截图由 App 证据协调器捕获为 `2284×1690` 像素（`1142×845pt`，2x）；hover 证据由 `screencapture -l` 捕获，包含窗口阴影（`2508×1914`）。Light / Dark 使用默认字号；Accessibility 3 使用 `KSHIFT_FORCE_DYNAMIC_TYPE=accessibility3`。

## 实现范围

- `Sources/KshiftUI/TaskCard.swift`
  - 新增 `BoardTaskCardPresentation`、`BoardTaskCardLayout`。
  - 重构 `TaskCard` 主行、按需元数据行、稳定 44pt 控件热区、hover 更多操作和 accessibility 描述。
  - 优先级 badge、状态文字、备注按钮和共享负责人提示使用统一 SF Symbols 字重与单色渲染。
- `Sources/KshiftUI/BoardView.swift`
  - 将 `column.person` 作为 `assigneeContext` 传入卡片，消除人员分组列中的重复头像。
- `Sources/KshiftUI/Theme.swift`
  - 新增 `BoardTaskCardSurface` / `kshiftBoardTaskCardSurface(isSelected:)`：原生 interactive Liquid Glass、单一外表面、选中/Increase Contrast 轮廓、Reduce Transparency 不透明降级。
- `docs/specs/ui.md`
  - 新增 `UI-CARD-001` 至 `UI-CARD-008`，覆盖两层结构、去重状态/负责人、材质、hover 操作、44pt 热区与无障碍。
- `Tests/KshiftCoreTests/BoardTaskCardPresentationTests.swift`
  - 7 项测试覆盖重复负责人排除、共享负责人、todo/done 状态去重、in-progress/blocked 文字状态、默认优先级收紧、notes/urgent 元数据及源文件结构约束。

## 实际测试

| 检查 | 命令或来源 | 实际结果 |
| --- | --- | --- |
| Board card tests | `swift test --filter BoardTaskCardPresentationTests` | PASS — 7/7 |
| Full Swift tests | `KSHIFT_FFI_PATH=... swift test` | PASS — 203 XCTest（11 skipped）+ 6 adapter tests + 7 Swift Testing tests；0 failures |
| macOS Debug build | `xcodebuild ... -scheme Kshift-macOS ... -derivedDataPath build/DerivedData build` | PASS — `BUILD SUCCEEDED` |
| iOS arm64 Simulator compile | `xcodebuild ... -scheme Kshift-iOS ... ARCHS=arm64 ONLY_ACTIVE_ARCH=YES CODE_SIGNING_ALLOWED=NO build` | PASS — `BUILD SUCCEEDED` |
| iOS Simulator XCUITest | `xcodebuild ... -destination 'platform=iOS Simulator,name=iPhone 18 Pro' test` | **NOT RUN** — 本机 CoreSimulator `1174.21.0` 低于 Xcode 要求的 `1215.3.0`，无法枚举模拟器设备 |
| macOS AX audit | `swift scripts/audit-macos-accessibility.swift <pid> ...` | PASS — 302 elements / 39 interactive / 0 issues |
| macOS controls | AX press notes / completion | PASS — `board-task-notes` Sheet 打开；完成按钮从“标记为已完成”切换为“标记为待处理” |
| macOS hover actions | AX move + press `任务操作` | PASS — hover 时出现；菜单包含“编辑 / 查看历史和详情 / 删除”；点击“编辑”打开 `task-editor-popover` |
| R0 | `./scripts/check-r0.sh` | PASS |
| Capability catalog | `python3 scripts/check_capability_catalog.py` | PASS — 69 capabilities / 50 RPCs |
| Platform boundaries | `./scripts/check-platform-boundaries.sh` | PASS — 2 platforms / 62 mappings / 15 exceptions |
| UI capability boundaries | `python3 scripts/check_ui_capability_boundaries.py` | PASS — 2 platforms / 62 mappings / 15 exceptions |
| Reverse coverage | `python3 scripts/check_reverse_coverage.py` | PASS — 69 capabilities / 50 RPCs |
| CLI contract | `bash scripts/test-cli-contract.sh` | PASS |
| Issue relations | `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 442` | PASS — 0 errors / 0 warnings |
| Worktree audit | `python3 scripts/audit_worktrees.py --repo . --expected-task-worktrees 24` | PASS — 24 task worktrees; #442 active, clean, pushed |

原始输出：

- [swift-tests.txt](swift-tests.txt)
- [macos-build.txt](macos-build.txt)
- [ios-build.txt](ios-build.txt)
- [ios-tests.txt](ios-tests.txt)
- [accessibility-audit.txt](accessibility-audit.txt)
- [accessibility-audit.json](accessibility-audit.json)
- [interaction-results.json](interaction-results.json)
- [control-results.json](control-results.json)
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

- iOS Simulator 运行时 / XCUITest / 触控验收：**未运行**，原因是本机 CoreSimulator 版本与 Xcode 不匹配；iOS arm64 编译通过，共享 SwiftUI 逻辑由 macOS 单测覆盖。
- 物理设备 VoiceOver 人工朗读和物理 Increase Contrast 目视检查：**未运行**。
- Reduce Transparency 通过 `KSHIFT_FORCE_REDUCE_TRANSPARENCY=1` 捕获最终渲染，证明降级分支可见且卡片仍与列底有层级区分。
- 真实 GitHub 对账、服务端合同与数据写入：不适用；本任务只修改共享 SwiftUI 呈现、无障碍和 UI Spec。

## 回滚

恢复 `TaskCard.swift`、`BoardView.swift`、`Theme.swift` 与 `docs/specs/ui.md` 到改动前版本即可；不涉及任务数据、筛选、排序、持久化或服务端合同。
