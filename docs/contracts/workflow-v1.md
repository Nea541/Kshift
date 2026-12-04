---
slug: /contracts/workflow-v1
title: Kshift Workflow Contract v1
type: reference
status: active
version: "1"
updated: "2026-12-05"
keywords:
  - Workflow
  - protobuf
  - Discussion
  - Baseline
description: 定义统一交付状态机的版本化数据形状和兼容边界。
---

# Kshift Workflow Contract v1

> 规则见 [KS-DOMAIN：Discussion 统一交付工作流](../specs/domain.md#71-discussion-统一交付工作流)。决策见 [Discussion #288（v36）](https://github.com/wyz541/Kshift/discussions/288)，交付范围见 [Feature #289](https://github.com/wyz541/Kshift/issues/289) 和 [Task #290](https://github.com/wyz541/Kshift/issues/290)。仓库交付流程仍以 [workflow.drawio 第 3 页](../workflow.drawio) 为准。

## 1. 版本边界

[`workflow.proto`](../../proto/kshift/v1/workflow.proto) 增加 `kshift.v1` 类型，不改变 `TaskStatus`、既有 RPC、snapshot schema version 或 GitHub projection。合同可用 protobuf 编解码；#290 未定义独立的 JSON 表示，#291 增加了有界 FFI 投影（见第 4 节）。枚举的零值和未知值不能用于 v1 执行校验；字段编号不复用，删除时保留编号和名称，破坏性变更使用新 package。旧 Task、Issue 和 PR 不自动迁移为已通过的工作流记录。

`delivery_template()` 发布 `discussion_delivery` 版本 1；`delivery_template_pin()` 使用固定有序、无 map 的 Rust/prost 模板编码计算 SHA-256。消费者保存发布端提供的摘要，不自行用其他 protobuf 库重算。已发布快照须保留，改模板内容须发布新版本。v1 校验器只承认内置 pin，不接收可编辑模板。

## 2. 数据与校验

| 数据 | 约束与入口 |
| --- | --- |
| `WorkflowState` / `WorkflowNodeAttempt` | 一轮交付绑定一个不可变 Discussion 引用。初始 revision 0，只物化需求补充。每个节点尝试以 `(stage, attempt)` 引用；`attempt` 为分配时提交的 workflow revision + 1，回退后重新物化也不复用旧值。只保存当前有效前缀，历史另行追加保留。 |
| `WorkflowTransitionRequest` / `WorkflowTransitionDefinition` | `resolve_transition` 按当前 revision、前沿尝试、模板边和请求动作解析唯一目标；请求不写目标状态。返回 guards 和可预检影响，不代表获得权限、门禁通过或已执行。当前前沿可以回退到已经物化的自身或上游；之前的完成记录不可直接执行。 |
| `WorkflowGateProfile` / `WorkflowMatrixItem` | `gate_profile` 从固定模板生成完整裁剪清单；保留 `omitted` 记录和理由，但不计入所需通过项。完成度、结论、DRI、协作角色分别保存；单一 `WorkflowDri` 的 actor 由服务端建立。 |
| `WorkflowFork` / `WorkflowBranchResult` | `platform_fork` 从锁定平台生成 `all` 分支；`evaluate_join` 只汇总同一尝试中已判定的分支，按分支身份去重。在无法达到阈值时返回 `failed`，否则未通过时返回 `stale` 或 `unknown`。独立角色必须逐一有人类审批证据；同人例外由模板标明理由。 |
| `WorkflowIntakeMetadata` / `WorkflowInheritedPlatforms` | `validate_intake_lock` 校验递增 revision、模板生成的 profile 和平台变更审批引用。平台 key 为小写 ASCII 字母/数字以短横线分段；示例 `macos`、`ios`、`windows`、`server`。大小写不折叠，不允许空或重复集合。`validate_platform_inheritance` 检查同一 revision 和集合，不依赖顺序。 |
| `WorkflowBaseline` / `WorkflowBaselineVersion` | `validate_baseline_lock` 校验 review 尝试、版本、冻结内容及 Demo 证据、已批准的不适用理由或快速通道替代证据。`draft_content` 只用于草稿或解冻后的工作内容。锁定后续 review 版本必须来自更新的尝试。回退计划返回被替换的目标尝试、独立的下游失效集合、当前 Baseline 版本和解冻标志，以及是否解锁需求补充元数据。 |
| `WorkflowTransitionRecord` / `WorkflowDiscussionWriteback` | 记录 actor、前后状态、逐门禁结果与证据、回退影响与时间。`WorkflowSourceFactRef` 仅绑定 provider 对象和 source version，不更新 provider 原字段。每个已提交事件产生稳定的写回意图。 |

## 3. 幂等与运行时交接

以 `(workflow_id, client_id, command_id)` 区分首次提交和成功重放；运行时须拒绝同键不同请求，成功重放复用原 revision、事件和副作用。准备写回时，`discussion_writeback` 使用 `wf-discussion-v1:` 加两个 UTF-8 字段（workflow ID、event ID）各带 8 字节大端长度的 SHA-256 小写十六进制，作为唯一 outbox key。此 helper 只校验引用与生成 key；实际事件真实性、提交与去重由运行时事务负责。模板默认写回包括回退和普通进度事件，没有人工矩阵项或开关。

[#291](https://github.com/wyz541/Kshift/issues/291) 负责认证角色/审批、求值证据和 freshness、分支处置、串行化写入、追加历史和 outbox 重试。门禁针对当前有效尝试，禁止使用已失效尝试的证据；消费端不得将结构校验或 `passed` 字段自身视为通过。此合同不开放用户发布模板、紧急跳关或外部补偿操作。

## 4. Runtime service (#291)

`kshift.v1.WorkflowService` is additive. It does not change the published seed or its digest, existing task/GitHub RPCs, or snapshot schema version. Its stable operations are `workflow.template.get`, `workflow.instance.create`, `workflow.instance.get`, `workflow.evidence.record`, `workflow.gates.explain`, `workflow.transition.preview`, and `workflow.transition.execute`. The catalog registers typed Rust client and C ABI bindings, the MCP read/preview surface in §5, and the macOS cockpit read/Preview/Execute binding. It does not expose create/evidence recording or a CLI adapter.

- Instance operations use a project/workflow UUID selector. Creating an instance requires a project administrator who is also the configured human Workflow Owner and a **visible, projected Discussion** in the same enabled binding. No legacy task or provider record becomes a workflow automatically. `GetWorkflow` returns the active prefix, absent stages as `locked_stages`, and the inherited metadata revision/platform set.
- The deployment administrator provisions `kshift.workflow_principal` from active editor/admin project members: one principal per workflow role per project. Human roles must use separately held human credentials (not tokens shared with an agent); System uses a separate service identity. Bearer authentication does not independently verify that a person is at the keyboard. Revocation, deactivation and membership changes are rechecked, and missing grants fail closed. DRI assignments are snapshotted when an attempt materializes; changing the configured DRI mid-attempt requires a new attempt. Project membership alone grants no transition authority. There is no client-supplied actor, role, DRI or verdict.
- The current human DRI explicitly records an immutable attestation per attempt/gate/platform. Attestations are staging inputs, not workflow transitions; their insertion does not advance workflow revision. `ExplainWorkflowGates` exposes the current evidence evaluation independent of the matrix completion state. A human attestation is the authority for qualitative claims and the completeness of the artifact/check set; artifact references are not fetched, and their contents are not machine-certified. Provider evidence additionally requires a visible untruncated observation from the same binding, a matching source version, and freshness within the configured GitHub budget. Review and CI observations are tied to the accepted PR head; merge is tied to the accepted PR and `main`; build check observations are tied to the merge commit. Missing, unsuccessful, stale or unrecognized observations do not pass. Local attestations expire after seven days; open a new attempt to replace an attestation. v1 executes the immutable template's all-platform branches; unsupported future fork definitions deny rather than silently degrade.
- Intake locks the generated profile and platform set atomically with completion. The intake DRI classifies high risk and supplies an upgrade reason when L2/L3 is raised to L1; neither a weaker effective tier nor a changed platform set without explicit approval can replace a previous lock. Review locks a new immutable Baseline from the attested content and Demo disposition. Rollback and re-lock preserve historical Baseline and platform revisions. The stored prior response contains the full committed audit snapshot, including old attempts and evidence references.
- Preview is read-only, not an authorization grant. Execute re-evaluates inside the workflow row transaction. Allowed replies contain the new snapshot, event and Discussion intent. A guard denial is a successful transport response with `decision.allowed = false`, stable `reasons` (for example `illegal_transition`, `revision_conflict`, `role_denied`, `gates_not_passed`), and no mutation. Invalid envelopes, project authorization failures and command collisions are RPC errors. Exact replay by the same still-authorized actor returns the original success, even after later revisions. Revision is workflow-scoped; task/project revision and watch streams are unchanged. An append-only event, receipt, updated workflow and writeback intent commit together.
- One durable intent per successful transition is automatically handed off when GitHub writes are enabled. The worker freezes the `DiscussionWritebackPlan` request once a suitable observation exists and uses the existing GitHub write permission, command identity, operation marker and mutation queue. Replaying the handoff cannot create another operation. `GetWorkflow(writeback_event_id=...)` reports handoff and operation state. A writeback failure does not roll back the workflow. A frozen source-version conflict is surfaced rather than silently rebased. `Unknown` (including an expired in-flight send) cannot be retried as a new POST; an authorized operator uses the existing GitHub operation `reconcile` path, which checks the marker even if the target version has advanced. Unresolved results stay unknown; no compensation or force-resend is provided.
- `GetWorkflow(include_recent_history=true)` additionally returns up to 12 recent committed transitions, newest first, and up to 24 unique original source references per active attempt (from the first 64 eligible attestations). The references are not gate verdicts. This is a bounded read projection, not full audit history. An explicit `writeback_event_id` still takes precedence; otherwise delivery refers to the latest returned event. Older clients can omit the opt-in.
- C ABI inputs and outputs are bounded UTF-8 JSON projections of the protobuf messages: snake_case keys, numeric enum values, byte arrays, and `{seconds,nanos}` timestamps. Send `{}` to read the template and free the returned buffer via `kshift_buffer_free`. Existing FFI calls are unchanged.

## 5. MCP read surface (#294)

The MCP adapter calls `GetWorkflowTemplate`, `GetWorkflow`, `ExplainWorkflowGates`, and `PreviewWorkflowTransition` through the shared typed client. It preserves WorkflowService’s snake_case JSON projection (numeric enums) and adds `current_node` to instance reads (the final attempt of the active prefix) and `command_id` plus `confirmation` to previews. `confirmation.required` and `confirmation.channel` describe the [KS-ARCH submission boundary](../specs/architecture.md), not an extra WorkflowService guard. `confirmation.human_approval_guard` reports whether the returned edge declares `WORKFLOW_GUARD_HUMAN_APPROVAL`; it is `null` if no edge was returned.

`decision.allowed` and `decision.reasons` come only from WorkflowService. Preview does not reserve a command, authorize a later execution, or produce a Discussion writeback. An authorized GUI may submit a separately confirmed command; the service still rechecks it. MCP does not expose execute/replay, create/bind, evidence attestation, or a GitHub mutation/reconciliation tool. See the [MCP tool reference](../mcp.md).
