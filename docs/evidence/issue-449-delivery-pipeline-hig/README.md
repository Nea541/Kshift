---
slug: /evidence/issue-449-delivery-pipeline-hig
title: Issue #449 — Apple HIG Delivery Pipeline
type: evidence
status: review
updated: "2026-12-16"
owner: "@wyz541"
keywords:
  - macOS
  - SwiftUI
  - Delivery Pipeline
  - Work List Peek
  - Apple HIG
description: 记录 Work List Peek 交付链路界面按 Apple HIG 重构的 Before/After、结构约束、渲染 fixture、构建与测试证据。
---

# Issue #449 — Apple HIG Delivery Pipeline

## 结论

交付链路详情已从“彩底毛玻璃 + 四张大圆角卡片 + 横向卡片轨道 + 多色胶囊”的 Web 化仪表盘，重构为 macOS 原生 `List` / `Section` / Inspector 信息架构：

- **系统背景承载内容**：核心详情使用 `.background(.background)` 与 `.listStyle(.inset)`；Peek 头部和模式栏才使用 `.bar` 材质，内容区不再叠加 `regularMaterial`、`thinMaterial`、渐变、硬描边或圆角底板。
- **固定阅读流**：总体状态（右对齐标签 + 左对齐值）→ 交付链路（纵向阶段行）→ 核验步骤（纵向节点行）→ 核验明细（原生 Picker + 行式规则）。宽屏为 `主 List + 300pt 状态侧栏`，窄屏与 Peek 回退为单列 `List`。
- **收敛控件与颜色**：阶段/节点改为 44pt 纵向原生列表行，使用文字表达状态，当前/选择态共享单一系统 Accent；阻断与风险只保留克制的红/橙语义色，不再使用状态胶囊。
- **去除噪声与重复**：筛选改为原生 `.pickerStyle(.menu)`；规则结果不再放在彩色卡片里；阻断对应的下一步条件在阻断行内合并显示，避免同一内容在侧栏重复堆叠。
- **保留只读事实与 AX 契约**：所有事实仍直接来自同一个 `DeliveryPipelineSnapshot`；全部既有 accessibility identifier、阶段/节点/规则/条件标识、有效/推断文字标识、只读语义和 44pt 点击热区保持可达。

## Before / After

![Before and after — regular 1180×1420](before-after-regular.png)

![Before and after — production sheet 860×580](before-after-production-sheet.png)

- [Before · regular](before-regular.png)
- [Before · narrow](before-narrow.png)
- [Before · production sheet](before-production-sheet.png)
- [Before · truncated unknown](before-truncated-unknown.png)
- [After · regular](after-regular.png)
- [After · regular full (List/rows/matrix)](after-regular-full.png)
- [After · narrow](after-narrow.png)
- [After · Light](after-regular.png) / [Dark](after-dark.png)
- [After · Accessibility 3](after-accessibility3.png)
- [After · Work List Peek](after-work-item-peek.png) / [Peek Dark](after-work-item-peek-dark.png)
- [After · production sheet](after-production-sheet.png)
- [After · loading](after-loading.png)
- [After · refresh failure](after-refresh-failure.png)
- [After · truncated unknown](after-truncated-unknown.png)
- [After · permission denied](after-permission-denied.png)
- Entry fixtures: [discussion](after-entry-discussion.png), [issue](after-entry-issue.png), [pull request](after-entry-pull-request.png)

截图由 macOS 原生 `NSHostingView` 渲染 fixture 捕获为 2x PNG：regular 1180×1420、narrow 760×1260、Peek 540×760、production sheet 860×580、entry 1180×760。Light/Dark 同时设置窗口 appearance 与 `preferredColorScheme`；Accessibility 3 通过 `.dynamicTypeSize(.accessibility3)` 渲染。

## 实现范围

- `Sources/KshiftUI/Pipeline/DeliveryPipelineView.swift`
  - `DeliveryPipelineHostView`：原生 `.bordered` 刷新按钮、44pt 热区、工具栏 `.bar` 材质、普通系统背景内容；刷新加载状态改为流内状态条，不再在内容上叠材质 HUD。
  - `DeliveryPipelineView`：`List` + `Section`；宽屏 `mainList + Divider + supportingList`，窄屏单列 `List`；总体状态使用 `Grid` 对齐标签/值；阶段/节点纵向 `StageRow` / `NodeRow`；节点与结果筛选为原生 menu `Picker`；规则明细使用 `Grid` 与行分隔线。
  - 移除 `StageTile`、`NodeTile`、`PipelineSection`、`SummaryValue`、`CountPill`、`PipelineLegendItem` 等旧卡片/轨道组件；无 `regularMaterial` / `thinMaterial` / `LazyHStack` / 横向滚动轨道。
  - 保留 `delivery-pipeline-view`、`delivery-pipeline-summary`、`delivery-pipeline-path`、`delivery-stage-rail`、`delivery-node-rail`、阶段/节点/规则/条件/图谱/身份等全部既有 AX 标识。
  - 新增 `DeliveryPipelineView.nextConditionsExcludingBlockers(in:)` 与 `nextCondition(for:in:)`：仅合并界面重复显示，不修改快照、不重算规则。
- `Sources/KshiftUI/WorkList/WorkItemPeek.swift`
  - 外层背景改为 `.background(.background)`；`.bar` 只保留在 Peek 头部与模式栏。
  - 模式栏去掉多余的“流程视图”标签，居中保留原生 segmented `Picker`。
- `docs/specs/ui.md`
  - 新增 `UI-PIPE-006` 至 `UI-PIPE-009` 与 `QA-UI-021`，把系统背景、纵向原生列表、克制语义色、合并阻断/下一步条件、只读事实和 AX 可达性写成可验证约束。
- `Tests/KshiftCoreTests/DeliveryPipelineTests.swift`
  - 更新 AX/布局结构断言，新增 HIG 禁止项（核心无 material/圆角底板/胶囊/横向轨道）、Peek 材质范围检查、阻断重复合并测试、Light/Dark/Accessibility 3/多尺寸/加载/刷新失败/截断/权限 fixture 渲染和可见文字 OCR 断言。

## 实际测试

| 检查 | 命令或来源 | 实际结果 |
| --- | --- | --- |
| DeliveryPipeline tests | `KSHIFT_FFI_PATH=.build/ffi/macos/libkshift_ffi.a KSHIFT_PIPELINE_VISUAL_DIR=/tmp/issue-449-after5 swift test --filter DeliveryPipelineTests` | PASS — 17/17，0 failures |
| Full Swift tests | `make swift-test` | PASS — 228 XCTest（12 skipped）+ 6 adapter + 7 Swift Testing；0 failures |
| macOS Debug build | `make mac-build` | PASS — `BUILD SUCCEEDED` |
| R0 docs | `./scripts/check-r0.sh` | PASS — R0 checks passed |
| Spec governance | `python3 scripts/check_spec_governance.py` | PASS — 8 active specs；609 unique rule IDs/texts |
| Capability catalog | `python3 scripts/check_capability_catalog.py` | PASS — 69 capabilities / 50 RPCs；catalog sha256 `4ff94cea208889c8fd0a0353d1f8ec51ee5aebd3c7e921d678b8aa6331fd08aa` |
| Platform boundaries | `./scripts/check-platform-boundaries.sh` | PASS — 2 platforms / 62 mappings / 15 exceptions |
| UI capability boundaries | `python3 scripts/check_ui_capability_boundaries.py` | PASS — 2 platforms / 62 mappings / 15 exceptions |
| Platform capabilities | `python3 scripts/check_platform_capabilities.py` | PASS — 19 classified surfaces / 4 adapter utilities / 15 exceptions |
| Reverse coverage | `python3 scripts/check_reverse_coverage.py` | PASS — 69 capabilities / 50 RPCs / 15 commands / 50 client methods / 57 FFI symbols / 21 utilities |
| CLI contract | `bash scripts/test-cli-contract.sh` | PASS — CLI contract checks passed |
| Issue relations | `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 449` | PASS — 0 errors / 0 warnings |
| Worktree audit | `python3 scripts/audit_worktrees.py --repo . --expected-task-worktrees 9` | PASS — 9 task worktrees；#449 active、clean、pushed、unmerged |

原始输出：

- [swift-tests.txt](swift-tests.txt)
- [pipeline-tests.txt](pipeline-tests.txt)
- [macos-build.txt](macos-build.txt)
- [r0.txt](r0.txt)
- [spec-governance.txt](spec-governance.txt)
- [catalog.txt](catalog.txt)
- [platform-boundaries.txt](platform-boundaries.txt)
- [ui-boundaries.txt](ui-boundaries.txt)
- [platform-capabilities.txt](platform-capabilities.txt)
- [reverse-coverage.txt](reverse-coverage.txt)
- [cli-contract.txt](cli-contract.txt)
- [issue-relations.txt](issue-relations.txt)
- [worktree-audit.txt](worktree-audit.txt)

## 证据边界

- 真实 App 窗口下的 Accessibility Inspector / VoiceOver 人工朗读：**未运行**；结构测试覆盖全部 AX identifier 与 header/selected trait，fixture 渲染覆盖所有可见状态，`make swift-test` 覆盖 ViewModel 状态与只读合同。
- 物理键盘/鼠标交互与性能基准：**未运行**；本次只重构 SwiftUI 呈现层，不改变 Core/FFI/网络请求或缓存路径。
- iOS 运行时：不适用；本任务限定 macOS Work List Peek（`area:macos`、`UI-PIPE-*`），仅修改 macOS 使用的共享 SwiftUI 文件。
- 真实 GitHub 写入、规则编辑、节点推进、Merge、发布：不适用；界面保持只读，无协议、FFI、数据或 capability 变化。

## 回滚

恢复 `DeliveryPipelineView.swift`、`WorkItemPeek.swift`、`docs/specs/ui.md` 与 `DeliveryPipelineTests.swift` 到改动前版本即可；不涉及 `DeliveryPipelineSnapshot`、规则计算、持久化、FFI 或服务端合同。
