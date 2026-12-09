---
slug: /contracts/pipeline-v1
title: Kshift Unified Delivery Pipeline Contract v1
type: standard
status: active
updated: "2026-12-08"
owner: "@wyz541"
keywords:
  - delivery pipeline
  - effective state
  - GitHub facts
  - contract adjudication
  - MCP
description: Defines the additive read-only delivery-pipeline protocol, 15 fixed nodes, criteria-v1 rule kinds, graph isolation and UI/MCP projection semantics.
---

# Kshift Unified Delivery Pipeline Contract v1

> 结论：GitHub 保存事实，Agent 保留执行权，Kshift 只读计算有效阶段与契约缺口。UI 和 MCP 必须消费同一裁决对象。

## 1. Scope

本合同的来源决策为 Feature [#329](https://github.com/wyz541/Kshift/issues/329)，来源讨论为 [#321](https://github.com/wyz541/Kshift/discussions/321)。本合同冻结：

- additive `DeliveryPipelineService.GetDeliveryPipeline` Proto 合同；
- `delivery_pipeline` 模板 v1 的 15 个固定节点；
- `delivery_pipeline_criteria` v1 的字段、文本、跨实体、时序、freshness 和 graph 规则；
- `DeliveryPipelineSnapshot` 的统一裁决输出；
- UI 与 MCP 同源读取边界。

本合同不新增 GitHub 写入、workflow transition、规则编辑、豁免编辑或模板编辑能力。

Capability `workflow.pipeline.get` 的 gRPC、Core、shared client、FFI、MCP 和 macOS UI exposure 已由 #331/#332 激活。当前生产库没有独立的 waiver provider，因此 runtime 不注入 waiver，所有规则都按原始事实 fail closed；未来引入 waiver 时必须由合同定义的可信持久来源提供审批身份和有效期。

## 2. Authority and control

| Plane | Authority | Responsibility |
| --- | --- | --- |
| Fact | GitHub | Discussion、Issue、PR、评论、标签、Review、Check、Commit、时间线 |
| Execution | Agent / external tools | 自由执行外部操作与试探 |
| Adjudication | Kshift Core | 事实归一化、规则求值、有效阶段与缺口 |
| Projection | macOS UI / MCP | 只读呈现同一裁决，不自行推导 |

GitHub surface state 仅证明外部事实已发生，不证明 Kshift 流水线有效推进。

## 3. Wire contract

Proto：`proto/kshift/v1/pipeline.proto`。

### 3.1 RPC

```proto
service DeliveryPipelineService {
  rpc GetDeliveryPipeline(GetDeliveryPipelineRequest) returns (GetDeliveryPipelineResponse);
}

message GetDeliveryPipelineRequest {
  string project_id = 1;
  string anchor_object_id = 2;
  optional string ruleset_version = 3;
}
```

- `project_id` 与 `anchor_object_id` 必填。
- 服务端必须在当前项目和当前授权 binding 中解析 anchor。
- 未指定 `ruleset_version` 时使用当前 active ruleset。
- 不支持的规则版本返回 `failed_precondition`，不得降级到另一版本。
- RPC 为 read-only；不得产生 workflow、GitHub、规则或审计写入。

### 3.2 Snapshot identity

`DeliveryPipelineSnapshot` 必须同时输出：

- `facts_revision`：已导入 GitHub 事实的稳定 revision。
- `facts_sources`：参与的 binding、projection revision、freshness、last success 和 truncation，不得只返回一个无法解释来源的数字。
- `template`：完整模板定义和 pin，包括 11 个宏观 Stage、15 个节点、43 条规则和显式 Transition 图。
- `ruleset`：规则 key、version 和 content SHA-256。
- `result_version`：确定性内容身份，格式为 `sha256:<64 lowercase hex>`。
- `result_sha256`：清除 `result_sha256`、`result_version` 和 `evaluated_at` 后对完整 Proto snapshot 计算的 SHA-256。
- `evaluated_at`：本次只读裁决时间。
- `blocked_transition_id`：当 surface-inferred 进度领先于 effective prefix 时，指向 effective 节点发出的第一条被阻断的 Forward/Close Transition；其余情况为空。
- `blockers` / `warnings`：服务端已应用 severity 与 waiver 后的稳定 rule refs，客户端不得再次推导。
- `next_conditions`：按 condition kind、node、rule 和 action 返回的结构化下一步。

相同事实和规则版本必须得到相同节点、规则结果和 digest；`evaluated_at` 不参与 digest，因此 UI/MCP 在不同时间读取同一裁决时仍得到同一 `result_version`。waiver 是否生效必须 materialize 为其输出状态、blockers/warnings 和 compliance，不能用未写入结果的“当前时间”暗中改变同一 digest 的含义。

## 4. Template v1

Stage 是宏观生命周期；Node 是 Stage 内的固定核验节点。15 个节点固定在同一个有向状态机中。每个 Stage 冻结 `entry_rule_codes`、`exit_rule_codes` 和 `invariant_rule_codes`；每条 Transition 冻结来源节点、目标节点、方向（`FORWARD`、`ROLLBACK`、`CLOSE`）和来源节点的必需规则。Template pin 覆盖节点、Stage、规则和 Transition 的完整内容。

| # | Node | Stage | Purpose |
| ---: | --- | --- | --- |
| 1 | `requirements_intake` | `requirements_intake` | 问题现象、影响范围、复现步骤、提出者 |
| 2 | `auto_group` | `requirements_intake` | 可选协作预检；无生产能力时返回 GAP/UNKNOWN |
| 3 | `requirements_review` | `requirements_review` | 目标、非目标、验收标准 |
| 4 | `solution_confirm` | `development_plan` | 技术方案、风险与回滚 |
| 5 | `responsibility_confirm` | `development_plan` | 唯一 DRI、批准人 |
| 6 | `permission_plan` | `development_plan` | 最小权限、数据范围、授权证明 |
| 7 | `issue_ticket` | `issue_work` | 主/子 Issue、依赖、Acceptance、图谱完整性 |
| 8 | `fix_review` | `issue_work` | branch、测试、Code Review 证据 |
| 9 | `pr_review` | `pr_acceptance` | PR 关联、正文、CI、Review |
| 10 | `merge` | `merge` | Merge commit、目标分支、事件顺序 |
| 11 | `build` | `build` | CD Build、digest、provenance |
| 12 | `artifact_acceptance` | `build_acceptance` | 验收结论、UX 证据、freshness |
| 13 | `publish` | `delivery` | 上传、签名、发布状态 |
| 14 | `consistency_review` | `consistency_review` | Expected Effect Baseline 偏差与文档沉淀 |
| 15 | `close` | `archive` | 关联事项、证据归档、关闭顺序 |

`auto_group` 是可选协作预检，不得阻塞没有生产能力配置的仓库；它必须返回 `UNKNOWN` 并说明缺失能力，同时作为 Warning 保留在投影中。

Stage 边界语义：

- `ENTRY`：进入该 Stage 前，首个节点的 Blocker 规则必须满足。
- `EXIT`：离开该 Stage 前，该 Stage 内所有 Blocker 规则必须满足或有效豁免。
- `INVARIANT`：驻留期间持续展示 Warning 规则，不得由客户端改写。

Transition 图冻结 13 条 Forward、10 条 Rollback 和 1 条 Close 边。客户端不得自行增加、删除或按 ordinal 推导转换。事实推断节点只能沿 Template 中的合法路径得出有效节点；非法跳阶必须产生 `FLOW_VIOLATION` 或对应 `UNKNOWN/FAIL` 结果，而不是静默推进。

`inferred_node_id` 是外部事实推断位置，`effective_node_id` 是应用门禁后的当前有效位置。两者不同时，有效节点必须存在 blocker/gap，并通过 `blocked_transition_id` 明确指出第一条被阻断的 Forward/Close 边；这不是历史 Rollback。Rollback 边用于外部事实确实回退时的合法后移，不得把“被门禁挡住的前向进度”伪装成 Rollback。

## 5. Criteria v1

### 5.1 Rule kinds

| Kind | Meaning |
| --- | --- |
| `FIELD` | 必填字段、类型、枚举、数量或唯一性 |
| `TEXT` | 正文/评论中的必需段落、关键字或可测试表达 |
| `CROSS_ENTITY` | Discussion、Issue、PR、Review、Check、Commit 的关联一致性 |
| `TEMPORAL` | 前置事件、时间顺序、跳阶和越界 |
| `FRESHNESS` | unknown、stale、缺失或不可用事实 |
| `GRAPH` | 孤儿、多主冲突、循环引用和遍历上限 |

规则代码、节点、要求、来源和 next action 由 `crates/kshift-contract/src/pipeline.rs` 冻结。规则数量不得由客户端配置覆盖。

`GITHUB_FACT` / `KSHIFT_FACT` 的 `PASS` 必须携带可解释的 evidence identity、authority、source version、freshness、visibility 和 observed time。GitHub evidence 必须解析到同一 facts source 与图中对象；Kshift evidence 使用本地 evidence identity。对任意 authority，PASS 所绑定的 facts source 必须为 `FRESH` 且未截断；PASS evidence 必须为 `FRESH + VISIBLE` 且 `observed_at <= evaluated_at`。truncated source/object、`source_document_dirty`、`source_conflict_pending` 或 quarantined object 不得作为 PASS evidence；这些状态也不得因 `last_synced_at` 仍在预算内而被重新升级为 fresh。graph truncated 时相关 CROSS_ENTITY/GRAPH 规则不得 PASS。Review、CI 和测试证据规则还必须要求父 PR 自身可用（未截断、未 dirty/conflict、freshness 在预算内），并读取对应的 `reviews_complete` / `checks_complete`；父 PR 不可用或不完整时，已取到的部分成功 Review/Check 只能产生 `UNKNOWN`/`STALE`，不得产生 `PASS/FAIL`。`EXTERNAL_CAPABILITY_GAP` 只能产生 `UNKNOWN`（或尚未到达时的 `WAITING`），不得产生 `PASS/FAIL/STALE`。

每条规则和结果必须声明 `source_authority`：

- `GITHUB_FACT`：GitHub 原始事实；
- `KSHIFT_FACT`：Kshift 派生事实或证据；
- `EXTERNAL_CAPABILITY_GAP`：当前没有生产能力的外部来源，必须返回 GAP/UNKNOWN。

### 5.2 Result

| Result | Meaning |
| --- | --- |
| `PASS` | 事实完整、fresh 且满足要求 |
| `FAIL` | 事实存在且明确不满足要求 |
| `UNKNOWN` | 无法取得或无法解析所需事实 |
| `STALE` | 事实存在但超出 freshness 预算 |
| `WAITING` | 前置条件尚未完成，本规则尚不可执行 |

`WAITING` 是 presentation/evaluation 状态，不加入既有 `WorkflowGateVerdict`。

有效节点之后的全部节点和规则必须为 `WAITING`；有效前缀内不得出现 `WAITING`。未来事实不得提前进入 blockers、warnings 或 next conditions，也不得影响当前 compliance。

### 5.3 Aggregation

聚合优先级：

```text
unwaived BLOCKER FAIL > BLOCKER UNKNOWN > BLOCKER STALE > COMPLIANT
```

- 任一无有效豁免的 `BLOCKER/FAIL`：`BLOCKED`。
- 否则存在无豁免的 `BLOCKER/UNKNOWN`：`UNKNOWN`。
- 否则存在无豁免的 `BLOCKER/STALE`：`STALE`。
- 否则：`COMPLIANT`。
- `WARNING/FAIL`、`WARNING/UNKNOWN` 和 `WARNING/STALE` 不改变顶层 compliance，但必须出现在 UI/MCP。
- `WAITING` 不单独使 compliance 失败。

服务端必须把聚合结果显式写入 `blockers`、`warnings` 和带分类的 `next_conditions`；客户端不得重新聚合或手工把规则改成 PASS。

### 5.4 Waiver

`PipelineWaiver` 必须包含：

- reason；
- approver；
- issued_at / expires_at；
- ruleset_version。

无审批来源、尚未生效、已过期、规则版本不匹配或缺少有效期的 waiver 无效。验证必须使用快照的 `evaluated_at`：`issued_at <= evaluated_at < expires_at`。豁免只影响对应 rule code，不得扩大为节点级或全局豁免；`EXTERNAL_CAPABILITY_GAP` 不能被改写为 `PASS`，只能按规则结果表达并由有效 waiver 决定是否阻断。

## 6. Graph normalization

- anchor 必须是当前项目、当前 binding、visible 的 Discussion、Issue 或 PR。
- GitHub-native relation 保留 GitHub authority；Kshift-link 不得伪装为 native relation。
- 图遍历必须有上限和稳定排序。
- orphan、多主冲突、循环引用写入 `quarantined`，且不得出现在 active edge 中。
- 被 quarantine 的实体不能参与 PASS 计算。
- 图不完整时必须 `truncated=true`，相关规则不得 PASS。

## 7. UI and MCP parity

- macOS 和 MCP 必须读取同一 `DeliveryPipelineSnapshot`。
- UI 可按节点、severity、result 筛选，但不得改变 result。
- UI/MCP 必须显示同一 `facts_revision`、template pin、ruleset pin 和 result digest。
- UI 无规则编辑；MCP 无规则、豁免、模板或节点推进工具。
- MCP output 必须有固定大小上限、分页或节点级读取策略；不得返回无限图。
- 影响有效推进的 Blocker unknown/stale/missing 不得显示为 Compliant；Warning 级缺口必须显示，但按聚合规则不阻断顶层 compliance。

## 8. Errors and recovery

| Error | Recovery |
| --- | --- |
| `unauthenticated` / `permission_denied` | 重新授权或请求项目访问 |
| anchor 不在项目/binding | 选择可见 anchor |
| ruleset version unsupported | 使用 active ruleset 或显式迁移 |
| facts stale/unknown | 触发 GitHub reconcile 后重试 |
| graph truncated/cycle/multi-anchor | 隔离异常并人工修正来源关系 |
| no provider capability | 保留 GAP/UNKNOWN，不得伪造 PASS |

错误不得通过客户端本地拼接事实绕开。

## 9. Compatibility

- 本合同为 `kshift.v1` additive wire contract。
- 既有 Workflow、GitHub、MCP read-only 和 project revision 语义不变。
- `DeliveryPipelineService` 独立于写型 `WorkflowService`。
- 修改 15 节点顺序、规则代码或聚合优先级必须提升 template/ruleset version，并保留旧版本读取或显式迁移。

## 10. Verification

- `buf lint` 与 `buf breaking`。
- `cargo test -p kshift-contract pipeline`。
- 15 节点、11 Stage、13 Forward / 10 Rollback / 1 Close Transition、规则引用、template pin、ruleset pin、digest、waiver 生效窗口和 compliance 负例测试。
- R0、catalog、UI mapping 和 reverse coverage。
- Core、FFI、MCP 与 macOS 端到端完成后，由 #334 Acceptance 验证真实 GitHub sandbox。
