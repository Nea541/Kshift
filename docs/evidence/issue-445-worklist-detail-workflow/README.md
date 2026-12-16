---
slug: /evidence/issue-445-worklist-detail-workflow
title: Issue #445 — Work List 详情默认显示状态工作流
type: evidence
status: review
updated: "2026-12-16"
owner: "@wyz541"
keywords:
  - macOS
  - SwiftUI
  - Work List
  - Delivery Pipeline
  - Demo Fixture
description: 记录显式 Demo 模式下 Work List 详情默认显示状态工作流（统一交付工单流水线）的根因、修复、Before/After、AX 与测试证据。
---

# Issue #445 — Work List 详情默认显示状态工作流

## 结论

显式 Demo 模式（`KSHIFT_DEMO_MODE=1`、未设置 `KSHIFT_PIPELINE_FIXTURE_PATH`）下，macOS App 使用 `DemoKshiftClient`。旧实现只从 `RustClient` 或文件 fixture 注入 `DeliveryPipelineProviding`；Demo 模式下两者都不存在，`WorkItemPeek.hasPipeline` 为 false，详情直接回退到通用“项目上下文/事项详情”。

修复后，显式 Demo 模式下的 Discussion、Issue、PR 都会打开统一交付状态工作流，默认选中“交付链路”，并保留“事项详情”作为次级切换。

## Before / After

| Before | After |
| --- | --- |
| [用户报告时的运行窗口](before-worklist-detail.png) | [修复后的状态工作流](after-worklist-detail-workflow.png) |

- **Before**：用户报告时运行的 `Kshift Dev` 构建（2026-12-13）在 Work List 右侧只显示“项目上下文”：KSHIFT 项目摘要、父子关系、依赖与其他关联、来源与新鲜度、打开原文、GitHub 写入。没有“流程视图”模式切换，也没有阶段/节点状态工作流。AX 记录：[before-worklist-detail.ax.txt](before-worklist-detail.ax.txt)。
- **After**：本 Issue 修复分支的最终 Debug 构建，以 `KSHIFT_DEMO_MODE=1`、未设置 `KSHIFT_PIPELINE_FIXTURE_PATH` 启动：
  - 详情顶部显示“流程视图”，默认选中“交付链路”；
  - 显示 11 个阶段、15 个核验步骤；
  - Discussion #211 定位需求节点，当前有效节点为“需求评审（阻塞）”；
  - 显示 1 个阻断、1 个风险、2 个待满足条件，以及 blocker 与下一步条件；
  - 点击“事项详情”后仍显示通用摘要，且不包含 `delivery-pipeline-view`，证明次级模式未回退。
  - AX 记录：[after-worklist-detail-workflow.ax.txt](after-worklist-detail-workflow.ax.txt)、[details-mode.ax.txt](details-mode.ax.txt)。

After 截图为 960pt 宽详情弹窗（1920 × 1546 px @2x）；Before 截图为用户当时 1142pt 宽主窗口（2284 × 1690 px @2x），仅用于对照报告时的错误界面。截图尺寸见 [screenshot-metrics.json](screenshot-metrics.json)。

## 根因与实现

### 根因

- `KshiftMacOSApp` 在 Demo 模式下得到 `DemoKshiftClient`，`rust` 为 nil。
- `pipelineProvider` 只尝试 `KSHIFT_PIPELINE_FIXTURE_PATH` 文件 fixture，否则赋值为 `rust`（nil）。
- `WorkItemPeek` 的 `hasPipeline` 要求 provider 和 `WorkItemPipelineDestination` 同时存在，因此 Demo 模式的 Discussion/Issue/PR 都会跳过状态工作流，直接渲染 `detailsContent`。

### 修复

- 新增 `DeliveryPipelineDemoFixture`（`KshiftPresentation`）：
  - 生成只读 `DeliveryPipelineSnapshot`，包含冻结的 11 阶段 / 15 节点定义、30 条规则结果、blocker/warning/next conditions、模板与 ruleset pin、fact source 与 anchor graph；
  - Discussion 默认锚定 `requirements_intake`，Issue 默认锚定 `issue_ticket`，PR 默认锚定 `pr_review`；
  - 节点状态由 anchor kind 与 WorkItem status 确定，Review/Blocked 节点显式标记阻塞，Todo/InProgress 为未知/当前，Done 为 Compliant；
  - 全部 UI 展示字段直接来自 snapshot，不在 SwiftUI 本地重算 PASS/FAIL 或有效阶段。
- 新增 `DemoKshiftClient: DeliveryPipelineProviding`（`KshiftCore`）：
  - 从现有 Demo WorkItem projection 查锚点，只接受 Discussion/Issue/PR；
  - 锁定规则集 v1，未知规则集返回 `unsupportedRuleset`，未知/非工作流锚点返回 `invalidAnchor`。
- `KshiftMacOSApp` 保持 `KSHIFT_PIPELINE_FIXTURE_PATH` 最高优先级；否则从当前 client 注入 `DeliveryPipelineProviding`。因此 Rust live 路径继续使用 `RustClient`，显式 Demo 模式使用 Demo provider，生产不存在隐式 Demo 回退。

未修改 `WorkItemPeek` 的默认模式与“交付链路 / 事项详情”切换；修复恢复了既有生产 UI 在 Demo 数据下的一致行为。

## 实际验证

| 检查 | 命令 / 方法 | 实际结果 |
| --- | --- | --- |
| Demo provider 单测 | `swift test --filter DemoDeliveryPipelineTests` | PASS — 3/3；覆盖 Discussion/Issue/PR、规则集锁定/拒绝、未知锚点/非工作流拒绝、Codable 往返 |
| 全量 Swift 测试 | `make swift-test` | PASS — 206 KshiftCore tests（11 skipped，0 failures）；6 adapter tests；7 Swift Testing tests |
| Factory wiring 单测 | `swift test --filter KshiftClientFactoryTests` | PASS — 5/5；显式 Demo 模式返回 `DeliveryPipelineProviding` 并产出 blocked 快照 |
| macOS Debug build | `make mac-build` | PASS — `BUILD SUCCEEDED` |
| R0 / capability 检查 | `./scripts/check-r0.sh` | PASS — catalog、UI boundary、reverse coverage、CLI contract 等全部通过 |
| 运行时 AX：默认模式 | 真实 `Kshift Dev` Work List 详情 | PASS — `work-item-peek-mode` 存在；“交付链路” Value=1；“事项详情” Value=0；`delivery-pipeline-view` 存在；阶段 2/节点 3 为阻塞 |
| 运行时 AX：次级模式 | 点击“事项详情” | PASS — “事项详情” Value=1；显示 `KSHIFT 项目摘要`；`delivery-pipeline-view` 消失 |
| Issue 关系审计 | `python3 scripts/audit_issue_relations.py --repo wyz541/Kshift --issue 445` | PASS — 0 errors / 0 warnings |
| Worktree 审计 | `python3 scripts/audit_worktrees.py --repo . --expected-task-worktrees 7` | PASS — 7 个任务 Worktree，数量匹配；#445 为当前 active |

原始输出：

- [demo-delivery-pipeline-tests.txt](demo-delivery-pipeline-tests.txt)
- [kshift-client-factory-tests.txt](kshift-client-factory-tests.txt)
- [swift-tests.txt](swift-tests.txt)
- [macos-build.txt](macos-build.txt)
- [r0.txt](r0.txt)
- [interaction-results.json](interaction-results.json)
- [issue-relations.txt](issue-relations.txt)
- [worktree-audit.txt](worktree-audit.txt)

## 证据边界

- 本 Issue 使用显式 Demo fixture 验证 Work List 详情内容与模式切换；不替代真实 GitHub / FFI / PostgreSQL live 链路。live 路径未改动，仍由既有 pipeline live 测试覆盖。
- 窄窗口独立截图/AX 未在本 Bug 范围重跑：本次修复只改变 provider 注入与 Demo snapshot 内容，不修改 `DeliveryPipelineView` 的响应式布局；既有窄窗布局测试在未设置 `KSHIFT_PIPELINE_VISUAL_DIR` 时 skipped。
- 物理设备 VoiceOver 人工朗读、Increase Contrast 人工视觉验收未运行。
- 验证使用修复分支的 Debug 构建；主检出 app 未替换，PR 合并后由主检出重新构建。

## 回滚

移除 Demo provider 注入、`DemoDeliveryPipelineFixture` 与对应测试即可恢复旧回退行为；不改动 Core 数据、GitHub 写入、合同或生产 live 路径。
