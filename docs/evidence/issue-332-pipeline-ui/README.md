---
slug: /evidence/issue-332-pipeline-ui
title: Issue #332 — macOS 统一交付工单流水线事实裁决视图
type: evidence
status: active
updated: "2026-12-08"
owner: "@wyz541"
keywords:
  - delivery pipeline
  - macOS
  - SwiftUI
  - workflow.pipeline.get
description: 记录统一交付工单流水线 macOS 只读投影、Before/After、自动化测试和 Swift→FFI→TLS→PostgreSQL live 链路证据。
---

# Issue #332 — macOS 统一交付工单流水线事实裁决视图

## 边界

- 基线合同：`ca34289`（`issue/330-pipeline-contract`）；runtime #331/PR #337 最终 head `28c07a0` 已 squash merge 为 main `7a17f52`。
- UI 只消费 `DeliveryPipelineSnapshot`；不计算 `PASS`、`Compliance`、有效阶段、阻断转换、evidence 有效性或豁免聚合。
- Discussion 默认定位 `requirements_intake`，Issue 默认定位 `issue_ticket`，PR 默认定位 `pr_review`；不沿用 blocked snapshot 的 effective node。
- 三张参数化 anchor 截图均将 destination `initialNodeID` 传入生产 HostView；测试对渲染图执行 OCR，断言所选节点和阶段标题实际可见，并断言 `selectedNodeID` / `selectedStageID`。
- `blocked_transition_id`、evidence `source_authority`、facts freshness/truncation、graph quarantine/truncation 都直接显示 Core 字段。
- 首次成功读取后锁定 `snapshot.ruleset.version`；后续刷新持续请求该版本。服务端切换 ruleset 时 fail closed 并显式提示；同一 ruleset 下 result identity 变化也会显示提示。
- 不包含 GitHub、Workflow、规则、豁免或节点推进写入口。
- 本次仅验证 macOS 本地 Debug 构建；移动端不在本轮范围。

## 交互

Work List 的 Discussion、Issue、PR Peek 在注入 `DeliveryPipelineProviding` 后增加唯一入口“查看统一流水线裁决”。打开后显示：

- 11 个冻结 Stage 与 15 个固定 Node；
- 当前/推断/有效节点、Compliance、`blocked_transition_id`；
- Blocker、Warning、Next Conditions；
- Requirement/Source/Observed/Result/Severity/Evidence/Waiver/Next action 字段矩阵；
- facts revision、template/ruleset/result identity；
- fresh/stale/truncated/unknown、graph anchor/quarantine/truncation；
- loading、empty、error、permission denied 与重新检测。

## Before / After

| Before | After |
| --- | --- |
| [Peek 无流水线入口](pipeline-before-work-item-peek.png) | [Peek 增加只读入口](pipeline-after-work-item-peek.png) |
| 原有 Work Item Peek | [常规宽度流水线](pipeline-after-regular.png) |
|  | [窄窗流水线](pipeline-after-narrow.png) |
|  | [Unknown + truncated graph](pipeline-truncated-unknown.png) |
|  | [Permission denied](pipeline-permission-denied.png) |
|  | [Live 权限撤权后的生产 HostView](pipeline-permission-denied-live.png) |
| [Discussion 参数化](pipeline-entry-discussion.png) | [Issue 参数化](pipeline-entry-issue.png) |
| [PR 参数化](pipeline-entry-pull_request.png) | 三类 WorkItem 均进入同一个 HostView |

截图为原生 SwiftUI `NSHostingView` 渲染，使用注入的合同 fixture；它不是 live GitHub 或真人验收。真实 Swift→FFI→TLS→PostgreSQL 链路另见下方 live 测试。

## 实际测试

| 检查 | 结果 |
| --- | --- |
| `swift test` | PASS；147 XCTest + 6 adapter XCTest，0 failure，7 skipped（含无视觉环境时的 native render test） |
| `DeliveryPipelineTests` | PASS；15/15 |
| `DeliveryPipelineLiveTests` | PASS；1/1，先成功读取，再撤销 project member，刷新得到 typed permissionDenied 并清空 snapshot；生产 HostView 错误视图已截图 |
| UI / MCP parity | PASS；同一 live runtime 下 Swift/FFI snapshot 与 MCP `structuredContent.snapshot` 归一化后完全一致，见 `pipeline-ui-mcp-parity.json` |
| Scroll-wheel AppKit fixture | **PASS 10/10** 连续重复，垂直 outer origin 与 Shift 横向 inner origin 均实际移动；未放宽为只检查 `true` |
| Dynamic macOS AX audit | `scripts/audit-pipeline-accessibility.swift`：PASS；从真实 Work List Peek 打开 HostView，覆盖 opener、refresh/close、11 Stage、15 Node、节点/结果 filter popover 全部选项；所有产品可操作控件有标签、动作和 ≥44pt AXSize，finding=0 |
| `cargo test -p kshift-contract pipeline` | PASS；18/18 |
| `make mac-build` | PASS；Debug `.app` 构建成功 |
| `./scripts/check-r0.sh` | PASS |
| capability catalog | PASS；69 capabilities / 47 RPCs |
| UI capability boundary | PASS；2 platforms / 62 mappings / 15 exceptions |
| reverse coverage | PASS；69 capabilities / 47 RPCs / 46 client methods / 57 FFI symbols |
| Issue #332 关系审计 | PASS；0 error / 0 warning |
| `make check-build-governance` | FAIL；三处既有固定路径问题，见 `build-governance.log`，不属于 #332 改动 |

Swift 测试覆盖模型解码、Discussion/Issue/PR 实际 selectedNodeID、生产 sheet 860×580 原生渲染、规则版本首次锁定与升级 fail-closed、result identity 显式变化、参数化 anchor 路由、跨项目错配、权限/空态、瞬时刷新失败缓存、撤权后清除缓存、只读裁决不被客户端重算、常规/窄窗原生渲染、源码级 AX/44pt 契约，以及真实 Swift → FFI → TLS → PostgreSQL 的成功读取、撤销权限和 MCP structuredContent 同源对比。动态 AX 由 live script 启动真实 Work List，从生产 Peek 打开 HostView，并展开两个 filter popover；报告见 `pipeline-ax-live.json`；live 日志：`pipeline-live-swift-ffi-tls-postgres.log`。

## 未运行 / 集成缺口

- **VoiceOver 实际朗读/人工操作未运行**：动态 AX 树、语义、动作和 44pt 目标已自动验证；未把 AX 树结果等同于真人 VoiceOver 朗读验收。
- **未运行真实 GitHub**：live fixture 使用隔离 PostgreSQL 和可控 facts；不代表真实 GitHub provider lifecycle 或生产授权。
- 真实 UI/MCP 同源 parity 已在本 PR 覆盖；最终跨平台与真实 GitHub sandbox 仍由 #334 验收。
- **未运行生产启用**：未启用 S3、未修改生产项目或远端数据。

## 集成 seam

`DeliveryPipelineProviding` 是唯一 UI 读取边界。主 App 默认注入 `RustClient`，调用链为：

```text
DeliveryPipelineView
→ RustClient: DeliveryPipelineProviding
→ KshiftClient.getDeliveryPipeline
→ kshift_client_get_delivery_pipeline
→ TLS
→ Core DeliveryPipelineService
→ PostgreSQL
```

仅 Debug 设置 `KSHIFT_PIPELINE_FIXTURE_PATH` 时可用文件 fixture 覆盖 provider；生产不存在隐式样例回退。
