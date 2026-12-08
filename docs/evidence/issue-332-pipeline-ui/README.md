# Issue #332 — macOS 统一交付工单流水线事实裁决视图

## 边界

- 基线合同：`ca34289`（`issue/330-pipeline-contract`）。
- UI 只消费 `DeliveryPipelineSnapshot`；不计算 `PASS`、`Compliance`、有效阶段、阻断转换、evidence 有效性或豁免聚合。
- `blocked_transition_id`、evidence `source_authority`、facts freshness/truncation、graph quarantine/truncation 都直接显示 Core 字段。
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

截图为原生 SwiftUI `NSHostingView` 渲染，使用注入的合同 fixture；不是 live GitHub、真实 FFI/TLS/PostgreSQL 或真人验收。

## 实际测试

| 检查 | 结果 |
| --- | --- |
| `swift test` | PASS；142 XCTest + 6 adapter XCTest，0 failure，5 skipped |
| `DeliveryPipelineTests` | PASS；11/11 |
| `cargo test -p kshift-contract pipeline` | PASS；18/18 |
| `make mac-build` | PASS；Debug `.app` 构建成功 |
| `./scripts/check-r0.sh` | PASS |
| capability catalog | PASS；69 capabilities / 47 RPCs |
| UI capability boundary | PASS；2 platforms / 61 mappings / 15 exceptions |
| reverse coverage | PASS；69 capabilities / 47 RPCs |
| Issue #332 关系审计 | PASS；0 error / 0 warning |
| `make check-build-governance` | FAIL；三处既有固定路径问题，见 `build-governance.log`，不属于 #332 改动 |

Swift 测试覆盖模型解码、数值/字符串 enum 兼容、权限/空态/错配响应、瞬时刷新失败缓存、撤权后清除缓存、只读裁决不被客户端重算、Work List 唯一入口、常规/窄窗原生渲染以及源码级 AX/44pt 契约检查。

## 未运行 / 集成缺口

- **等待 #331 FFI**：当前没有 `DeliveryPipelineService.GetDeliveryPipeline` 的 Swift FFI adapter，因此没有运行 Swift → FFI → TLS → PostgreSQL live pipeline。
- **未运行动态 AX/VoiceOver**：外部 AX 读取在当前测试进程没有可用辅助功能树；本轮只通过源码级语义/标识/44pt 检查与原生截图验证，不能记为动态 AX PASS。
- **未运行真实 GitHub**：fixture 不代表 provider freshness、权限、Discussion 写回或生产授权。
- **未运行生产启用**：未启用 S3、未修改生产项目或远端数据。

## 集成 seam

`DeliveryPipelineProviding` 是唯一读取边界。主 App 仅在 Debug 设置 `KSHIFT_PIPELINE_FIXTURE_PATH` 时注入文件 fixture；生产接线须由 #331 提供真实 Rust FFI provider 后替换，不使用隐式样例回退。
