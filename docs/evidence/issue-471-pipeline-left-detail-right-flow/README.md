---
slug: /evidence/issue-471-pipeline-left-detail-right-flow
title: Issue #471 — 交付链路左主详情、右整体流程
type: evidence
status: review
updated: "2026-12-18"
owner: "@wyz541"
keywords:
  - macOS
  - SwiftUI
  - Delivery Pipeline
  - Work List Peek
  - Apple HIG
  - Accessibility
description: 记录交付链路宽屏双栏主辅顺序修正的真实 App 与渲染 fixture Before/After、AX、测试与构建证据。
---

# Issue #471 — 交付链路左主详情、右整体流程

## 结论

PASS（本地实现、渲染 fixture 与真实 macOS App 交互验收）。宽屏布局现为**左主右辅**：左侧宽主列展示当前聚焦节点详情，右侧 300pt 窄辅助列展示总体状态与完整阶段/节点流程链路。选择右侧阶段或节点后，左侧详情同步更新。

## 根因与修复

修复前 `DeliveryPipelineView` 把 `summarySection + progressSections + matrixSection` 放在左侧主列，把阻断、下一步条件、事实来源和主锚点图谱放进右侧 300pt 辅助列。整体流程链路因此占据主内容区，而当前节点的阻断与下一步反而被压缩在窄列中。

修复后：

- 左侧 `focusedNodeList`（`delivery-pipeline-main`）包含：
  - 当前节点状态、标题、说明、所属阶段/节点序号/路径定位/核验条件；
  - 仅属于当前节点的阻断与下一步条件；
  - 仅属于当前节点的核验明细与结果筛选；
  - 事实来源与主锚点图谱证据。
- 右侧 `flowSidebar`（`delivery-pipeline-status-sidebar`，300pt）包含：
  - 总体状态摘要、进度、全局计数与技术信息；
  - 阶段纵向流程；
  - 核验步骤纵向流程与“聚焦节点”菜单；
  - identity 页脚。
- 移除了“全部节点”聚合筛选，节点选择统一为单一聚焦节点；阻断/下一步/核验明细计数均按聚焦节点作用域计算。
- 窄屏与 540×760 Peek 保持单栏，但顺序改为当前节点详情 → 核验/证据 → 整体流程链路。
- 全部既有 AX identifier 保留：`delivery-pipeline-main`、`delivery-pipeline-status-sidebar`、`delivery-pipeline-focused-node`、`delivery-pipeline-node-filter`、阶段/节点/规则/条件/阻断/图谱与 identity。

## 真实 macOS App Before / After

| Before | After |
| --- | --- |
| ![Before real app](before/real-app-work-item-peek.jpg) | ![After real app](after/real-app-work-item-peek.jpg) |

- 同一 Demo 数据、同一 Work List Peek、深色系统外观。
- Before：左侧为总体状态 + 交付链路，右侧为节点阻断/下一步/证据；AX `delivery-pipeline-main` 承载流程链路，`delivery-pipeline-status-sidebar` 承载详情。
- After：左侧为当前节点详情，右侧为总体状态 + 交付链路；右侧选择“需求评审”后，左侧更新为 `需求评审 · 节点 3`，显示该节点说明、阻塞、有效/推断标识、阻断、下一步条件与 2/2 条核验明细。
- 交互后截图：`after/real-app-selected-node.jpg`。
- AX 记录：`before/real-app-ax.txt`、`after/real-app-ax.txt`、`after/real-app-selected-node-ax.txt`。

## 渲染 Fixture Before / After

| 场景 | Before | After |
| --- | --- | --- |
| Regular 1180×1420 Light | ![Before regular](before/scenario-regular-1180x1420.png) | ![After regular](after/scenario-regular-1180x1420.png) |
| Regular 1180×1420 Dark | ![Before dark](before/scenario-dark-1180x1420.png) | ![After dark](after/scenario-dark-1180x1420.png) |
| Narrow 760×1260 | ![Before narrow](before/scenario-narrow-760x1260.png) | ![After narrow](after/scenario-narrow-760x1260.png) |
| Accessibility 3 760×1260 | ![Before accessibility](before/scenario-accessibility3-760x1260.png) | ![After accessibility](after/scenario-accessibility3-760x1260.png) |
| Work Item Peek 540×760 | ![Before peek](before/scenario-work-item-peek-540x760.png) | ![After peek](after/scenario-work-item-peek-540x760.png) |
| Production sheet 860×580 | ![Before sheet](before/scenario-production-sheet-860x580.png) | ![After sheet](after/scenario-production-sheet-860x580.png) |
| Truncated / unknown | ![Before truncated](before/scenario-truncated-unknown.png) | ![After truncated](after/scenario-truncated-unknown.png) |

- 渲染 fixture 使用同一 `docs/evidence/issue-332-pipeline-ui/fixture.json`。
- Regular 场景可在 After 左主列看到当前节点 `修复及 Review` 的标题/说明/指标/阻断/下一步/核验明细/证据；右辅列看到总体状态、阶段链与核验步骤。Before 将同一流程链路放在左列，详情放在 300pt 右列。
- 300pt 右侧概览的 `Grid` 已加垂直固定尺寸，避免多行“流转状态 / 下一步”在 List 行内被裁切。
- WorkItemPeek 540×760 单栏首屏现在以当前节点详情开头，`总体状态` 与流程链路随后滚动展示。

## 执行检查

| 检查 | 命令 | 实际结果 |
| --- | --- | --- |
| DeliveryPipeline visual + structure | `KSHIFT_PIPELINE_VISUAL_DIR=/tmp/issue471-after swift test --filter DeliveryPipelineTests` | PASS — DeliveryPipelineTests 18 + DemoDeliveryPipelineTests 3，共 21 tests, 0 failures；含 1 个新增聚焦节点条件作用域测试 |
| Full Swift tests | `make swift-test` | PASS — KshiftCore 258 tests, 13 skipped, 0 failures；KshiftAdapterBoundary 6 tests, 0 failures；Swift Testing 7 tests, 0 failures |
| macOS Debug build | `make mac-build` | PASS — `** BUILD SUCCEEDED **`（`build/DerivedData`） |
| iOS Simulator Debug build | `make ios-build` | PASS — `** BUILD SUCCEEDED **`（iPhone 18 Pro Simulator，`build/DerivedData`） |
| R0 / Spec governance | `./scripts/check-r0.sh` | PASS — `R0 checks passed`（Markdown 249、JSON 18、8 Active Specs、646 unique rule IDs） |
| Capability catalog | `python3 scripts/check_capability_catalog.py` | PASS — 78 capabilities, 54 RPCs；catalog snapshot `capabilities/catalog.v1.json @ ab4446881b98c4e5713e80cfaffdd56c70e14ccb4874ed59394bef1bcdbb9bee` |
| UI capability boundaries | `python3 scripts/check_ui_capability_boundaries.py` | PASS — 2 platforms, 79 mappings, 15 exceptions |
| Platform boundaries | `./scripts/check-platform-boundaries.sh` | PASS — 19 classified surfaces, 4 adapter utilities, 15 UI exceptions |
| Reverse coverage | `python3 scripts/check_reverse_coverage.py` | PASS — 78 capabilities, 54 RPCs, 15 command variants, 55 client methods, 62 FFI symbols, 21 utilities |

## 证据边界（未运行）

- 物理设备 VoiceOver 人工朗读：未运行；已使用真实 macOS AX 树验证左主/右辅容器、当前节点更新与全部控件可达。
- 物理设备 Increase Contrast 人工视觉验收：未运行；Dark、Light 与 Accessibility 3 的确定性 fixture 已保存。
- iOS 模拟器全量 UI 测试：未运行；共享 SwiftUI 代码已通过 `make ios-build` 与 258 项 KshiftCore Swift 测试。
- GitHub CI：PR 创建后执行。
