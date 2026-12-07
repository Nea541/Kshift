---
slug: /contracts/workflow-v1
title: Kshift Workflow Contract v1
type: reference
status: active
version: "1"
updated: "2026-12-07"
keywords:
  - Workflow
  - protobuf
  - Discussion
  - Baseline
description: 定义统一交付状态机的版本化数据形状和兼容边界。
---

# Kshift Workflow Contract v1

> 规则见 [KS-DOMAIN：Discussion 统一交付工作流](../specs/domain.md#71-discussion-统一交付工作流)。决策见 [Discussion #288（v36）](https://github.com/wyz541/Kshift/discussions/288)，交付范围见 [Feature #289](https://github.com/wyz541/Kshift/issues/289) 和 [Task #290](https://github.com/wyz541/Kshift/issues/290)。生产自动化授权见 [#310](https://github.com/wyz541/Kshift/issues/310) 和 [#311](https://github.com/wyz541/Kshift/issues/311)。仓库交付流程仍以 [workflow.drawio 第 3 页](../workflow.drawio) 为准。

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

`decision.allowed` and `decision.reasons` come only from WorkflowService. Preview does not reserve a command, authorize a later execution, or produce a Discussion writeback. MCP does not expose execute/replay, create/bind, evidence attestation, or a GitHub mutation/reconciliation tool. See the [MCP tool reference](../mcp.md).

## 6. S3 Transition handoff contract (#294)

[Decision #303](https://github.com/wyz541/Kshift/issues/303) authorizes this contract, not a runtime change. The additive `kshift.v1` RPCs are `DraftWorkflowTransition`, `PreviewS3WorkflowTransition`, `IssueWorkflowTransitionChallenge`, and `CommitS3WorkflowTransition`. The latter three have macOS FFI/UI bindings and are never MCP tools. Installing the runtime does not opt in any project. The existing read tools, WorkflowService wire shapes, and independent legacy/GUI repository binding are unchanged.

### 6.1 Untrusted command draft

The [draft v1 JSON schema](../../schemas/workflow-transition-draft.v1.schema.json) specifies a portable handoff document, not an RPC or grant. It carries a workflow selector and an intended command: `client_id`, `command_id`, expected workflow revision, source attempt, action, and optional rollback target/reason. Revision and attempt are canonical decimal strings so transport via JSON does not round `uint64` values: the receiver must validate numeric range before mapping to typed v1 and reject duplicate JSON keys before decoding into a map. The maximum reason length at the service is measured in UTF-8 bytes (2,048), and empty-after-trim or NUL-containing reasons are invalid. Never put credentials in reason text. A draft has no claimed identity, permissions, verdict, challenge, credential or evidence; a draft ID or command ID is never proof of authority. Schema validity is not Core eligibility.

The MCP adapter may produce a draft only after shared-client read/preview and Core validation against the explicit low-risk allowlist. A draft decision reports eligibility, not GUI authority; an authorized project reader with its own non-GUI identity can draft. Core evaluates the resolved edge and its effects, not just a client-supplied action enum or source stage. Unknown and missing entries deny by default. Merge, publication, Archive, Project Status writes, high-risk approvals and repository binding are excluded even with confirmation. Repository binding is independently tracked as [GUI-only #304](https://github.com/wyz541/Kshift/issues/304). Drafting does not reserve a command ID, persist a proposal, create an event or enqueue a writeback. Raw preview never generates a draft implicitly.

### 6.2 GUI re-preview and submit

1. **Re-preview.** The macOS GUI imports the draft as untrusted input. With its own isolated, Core-verifiable GUI session, it asks Core to re-resolve the edge and recalculate effective permissions, guards, affected entity versions, revision, destination, changed/invalidated states, Baseline changes and expected Discussion writeback. It shows this result, not the Agent's claimed result. A denial or mismatch cannot be accepted by silently editing the draft.
2. **Confirm.** An eligible Core preview returns a short-lived, stateless server-MACed signing ticket. It binds the authenticated actor, enrolled key, GUI session, project/workflow, current policy epoch, canonical typed command, expiry and digest of the displayed Core impacts (including entity/source versions and revision). The ticket is not authorization and does not write a row or reserve a slot. The macOS GUI obtains explicit, per-use user verification before signing that message. Issuance must re-evaluate the impact and verify the ticket and the pinned P-256 signature **before** reserving any pending challenge. Exact issuance retry reuses the same challenge and deadline. Session labels, an ordinary bearer, an enrollment ID, a ticket, a draft or prior template approval are not proof; MCP gets neither ticket nor signature. The same proof is checked again at commit. The ticket/challenge expires within 90 seconds of preview, not 90 seconds after issuance.
3. **Submit.** Core reauthenticates the GUI session and actor, rechecks current permissions, entity versions, workflow revision, normalized command, allowlist, guards and impact digest, and validates challenge expiry, binding and proof under the same transaction as challenge consumption, workflow update, append-only event/receipt and Discussion outbox. A changed guard or impact invalidates confirmation even if revision did not change. Invalid, canceled, expired, revoked or mismatched confirmations must not write workflow state or enqueue an outbox item; if the user still wants the action, refresh and re-preview. No fallback through legacy Execute: before activation the implementation must prove the S3 action cannot be submitted without the S3 checks through legacy RPCs, ordinary credentials, or other adapters; existing non-S3 operations must not acquire draft semantics. Preserve v1 compatibility; do not silently reinterpret an existing field or RPC as confirmation.

### 6.3 Idempotency, unknown and audit

- A successful submission consumes the confirmation and commits exactly one event, receipt and outbox intent. Concurrent requests cannot reuse a challenge for another command. A still-authorized exact retry by the same actor and bound GUI session may retrieve the original receipt using the same command identity and content; it must not reapply the mutation, consume another confirmation or enqueue another writeback. The same key with different content is a collision; an expired or consumed challenge never authorizes a new write. Before sending, macOS stores the signed envelope in the device-only Keychain and uses only that envelope with `recover_only` after loss of acknowledgment or restart. Before expiry, an absent receipt stays Unknown. After expiry, a verified signed ticket and absent receipt under the workflow lock yield `s3_not_committed_expired` without writing; only a matching receipt or that terminal decision releases the local envelope. Do not generate a new command ID to bypass uncertain submission.
- An unknown **provider delivery** outcome is separate from an unknown **submit acknowledgment**. A committed event may exist while Discussion delivery is `Unknown`; retain the event receipt and follow the existing authorized reconciliation path in §4. An unresolved result is never displayed as success, and no new provider send is triggered by reading status or recovering a receipt.
- Audit the draft/confirmation provenance as available, server-authenticated confirmer and session reference, time, normalized command and impact digests, revision/entity versions, rejection class or committed event/receipt, and outbox reference. Never persist credentials or challenge proof in audit output. Disable S3 and invalidate outstanding challenges on rollback; preserve audit, receipts, and read-only tools.

### 6.4 Activation evidence

The shipped allowlist is limited to **the initial Requirements Intake Start edge** (revision zero, `NotStarted → InProgress`, same attempt, no predecessor/gate, no unlock or rollback, one default Discussion outbox intent). The server resolves the template edge and checks its effects. It also binds the visible, fresh Discussion observation's source version and repository binding version. No provider API is called by draft, preview, challenge, commit or receipt recovery. A changed version, visibility, freshness, role or displayed impact fails closed.

For default projects and non-allowlisted transitions, existing v1 Execute semantics stay the same. An opted-in or suspended project rejects legacy Execute of the protected edge (`s3_confirmation_required`). The database increments the policy epoch on every policy update. Resuming never restores an old epoch: old tickets and unconsumed challenges cannot become valid again. Verified issuance prunes expired and superseded rows for that credential; credential revocation removes its pending rows without deleting receipts. Existing legacy receipts may still be retrieved without mutation; S3 receipts use only the same registered credential and signed GUI-session command. The S3 RPCs require TLS at the server. See the [operator guide](../runbooks/workflow-s3.md) for the approved trust root and activation sequence.


Before activation, verify real MCP → shared client → Core read/preview → isolated macOS GUI → the existing Core guard/transaction, including a real human viewing and confirming the same impacts. Test unknown/illegal actions, project/workflow/role denial and revocation, stale entity versions/revision/impacts, tampered commands, no approval and cross-session/expired/consumed proof, legacy or alternate adapter bypass denial, concurrent replay/collision, lost submit acknowledgment and unknown Discussion delivery. Fixtures and automation test the contract but do not stand in for witnessed human confirmation. Do not opt in production projects before this evidence is recorded in #295.

## 7. macOS imported repository binding (#304)

`ListWorkflowBindingSources` reads only the selected project's enabled Core-imported repository and visible projected Discussions. `PreviewWorkflowBinding` returns an exact, authorized source and impact: register a new workflow, or bind an existing legacy workflow without modifying its revision, history or state. `CommitWorkflowBinding` attaches an append-only binding receipt to the unique Discussion workflow. Legacy `CreateWorkflow` retains v1 registration/replay semantics but cannot create a receipt. `GetWorkflow` reports `LEGACY_ONLY` or `GUI_BOUND` based on a persisted receipt, not the Discussion reference, revision, or caller. The GUI does not fall back to `CreateWorkflow`. An intervening legacy registration changes the reviewed impact; refresh and explicitly confirm the existing workflow instead of silently switching. Neither binding mode executes a Transition or creates provider work.

These RPCs require the ordinary authenticated account **and** an independently provisioned, expiring and revocable binding-only operator session. Session material is not a CLI option, environment variable, Agent/MCP input, or reusable GitHub token. The application requires explicit confirmation of the Core preview. Core accepts only the exact signed preview for a new commit, matching the session, actor, command, bound source, observed version, permission and impact. The signed preview is valid for two minutes and cannot substitute for the session credential. This protocol does not attest macOS process identity or an individual click to Core; provisioning isolates the credential and #295 witnesses the actual human flow. This is not the S3 proof mechanism defined in §6.

Core rechecks active project membership, human Workflow Owner, imported repository/provider identity, current GitHub read permission, visible Discussion, and freshness/versions before committing. Access to GitHub is read-only and does not refresh OAuth on this path. The initial workflow and an append-only receipt are inserted in one PostgreSQL transaction. A no-op exact replay by the same still-authorized actor **and original GUI session** can read the original receipt even after the source version or preview ages, but not after revocation or loss of source visibility. Reusing an actor-scoped command ID with different content is rejected. Uncertain ACKs must replay the original command and never infer success from timeouts or a new preview. Denials do not change workflow, source, or provider state. All request and response types are additive in `kshift.v1`.

### 7.1 Provisioning and recovery

- In a TLS deployment, use an existing active Kshift project administrator who is assigned the human Workflow Owner role. The operator also needs an active GitHub App authorization with read access to the imported repository. Refresh expired GitHub authorization through the established UI before trying again.
- The deployment administrator generates a random 32-byte token encoded as 64 lowercase hexadecimal characters, stores its SHA-256 **of the encoded ASCII** (32-byte `bytea`) in `kshift.workflow_binding_gui_session` alongside a new session ID, actor and explicit expiry, and delivers the plaintext only to the authorized human through an approved secret channel. Do not enter plaintext into SQL, logs, shell arguments, launch environment, issue comments, or Agent tools. Use the secure field under **交付链路 → 绑定已导入仓库**. Ordinary account authentication is still required. Revoke by setting `revoked_at`; disable all pending/new authorizations by revoking all active binding sessions. Do not delete receipt or session rows for rollback.
- A database-scoped signing key is provisioned by migration and restricted to the Core runtime and database operators. It supports verification of the original envelope after a server restart or on a different replica. Back up the key with the database; key loss requires administrative reconciliation, not a guess. When access is revoked after an uncertain ACK, regain authorized visibility or ask an operator to investigate the persisted receipt; a later access denial does not prove the earlier request failed.
- The macOS app journals the confirmed envelope before dispatch without storing the session secret. A domain-separated local fingerprint gates opening the envelope with the original credential; it is not an authority or the server’s token digest. The server/project slot retains the signed actor, non-secret GUI session ID, workflow ID and command ID. Core checks actor and session before any receipt lookup and validates the stored session on replay. Once delivery is uncertain, any refusal (including a different Owner, a different session, or an invalid or expired preview) leaves the entry intact and the outcome Unknown. The app only clears a recovered entry on a matching authenticated binding receipt or a matching closed-uncommitted receipt. If the original session cannot be restored, an operator must reconcile the original identity against the persistent audit records; a new Owner must not retry or discard it.

`CommitWorkflowBinding` with `reconcile_expired = true` never creates a workflow or attaches a binding. Core authorizes the original actor/session, serializes on the same actor/command lock as commit, and returns an existing exact outcome. Before expiry, absence means unresolved. Once expired, Core verifies the signed exact envelope using the database key and appends an irrevocable closed-uncommitted audit record under the same lock. That key is permanently barred from committing; the macOS slot can now release so an explicitly reviewed new command can proceed. Receipt absence alone, an invalid signature, or an unrelated actor/session is never terminal.

## 8. Workflow Automation Authorization (#311)

本章冻结 [#310](https://github.com/wyz541/Kshift/issues/310) 选择的独立 Automation Authorization，不启用任何运行时。它取代生产 S3 对当前唯一低风险边的真人运行时确认要求，但不改变现有 S3 P-256 RPC 的 wire 形状、历史语义或回滚证据；旧 S3 challenge 永远不是 automation 授权，新 automation 路径也不得通过关闭 challenge、普通 bearer、legacy `ExecuteWorkflowTransition`、MCP、CLI 或 UI 绕过。`kshift.v1` additive wire contract 新增独立 `WorkflowAutomationService`，包含 `PrepareAutomatedWorkflowTransition`、`ExecuteAutomatedWorkflowTransition` 和 `RecoverAutomatedWorkflowTransition`；它不加入交互式 `WorkflowService`，由独立非交互 `kshift-workflow-automation` workload executor 调用，不注册为 MCP tool。

### 8.1 Principal、policy 与唯一 allowlist

Core 只从 TLS 认证上下文取得 `automation_principal_id`，再匹配项目 `workflow_automation_principal` 和 `workflow_automation_policy`。`WorkflowAutomationCommand` 不得携带 actor、role、DRI、confirmed、policy mode、permission 或 effect；出现这些客户端字段必须拒绝。Principal 绑定 project、专用 service actor、workflow role 和专用 GitHub bot identity。按 `SEC-020`，受信 launcher 从 root-owned、精确 `0600` 的 executor credential 文件读取 bearer，凭据父目录必须 root-owned、精确 `0700` 且无额外 ACL；launcher 以隔离 Python `-I` 启动并自校验 launcher、ACL helper、可信目录和 executor，拒绝 SUID/SGID 与 Linux file capabilities，Linux 上设置并验证 `NoNewPrivileges`，优先用 `setresgid/setresuid` 清空 saved IDs，并在权限降级后将已打开的 token FD（`KSHIFT_AUTOMATION_TOKEN_FD`，必须 >=3）继承给 executor；executor 不直接打开文件，并独立验证非 root 身份、空 supplementary groups 和 `NoNewPrivs`。Linux 自动化环境文件必须由 root 持有、精确 `0600`，无 symlink/ACL，只允许 HTTPS endpoint、绝对 CA 路径和可选 TLS domain。server automation mapping 文件由服务用户持有、精确 `0600`，只保存 bearer 的 SHA-256 到 principal 映射。普通用户 bearer 不能借用该身份，同一 principal 还必须被 policy 明确授权。Policy 只能由部署/IaC 或独立控制面修改，MCP 和 workload executor 无权修改。

首个且唯一的代码级 allowlist 是 revision `0`、`RequirementsIntake`、`NotStarted → InProgress`、action `Start`、同一 attempt、无 guard/rollback/unlock successor、无链式 Transition，且解析后的唯一副作用是 Discussion writeback。Workflow 必须绑定 visible、untruncated、fresh 的 Discussion projection；binding version、source version、template pin、policy id/epoch、principal 和规范化 impact 全部匹配。未知或新增 edge/effect、任何高风险类别、人工 attestation、Baseline/平台、仓库绑定、Merge、发布、归档、Project Status 或 ACL 都 deny by default。Policy 不能扩大 allowlist；新增边必须另建 Research 和 Active Spec 修改。

### 8.2 Policy routing matrix

| Policy state | Legacy `ExecuteWorkflowTransition` | Legacy S3 manual commit | Automation prepare | Automation execute | Automation recover |
| --- | --- | --- | --- | --- | --- |
| 无 policy | 保持 v1 | 保持旧合同，但生产不得新 opt-in | 拒绝 `automation_policy_missing` | 拒绝 | 拒绝 |
| `observe` | 受保护边拒绝 | 受保护边拒绝 | 只返回 Core 计划；不写业务状态、不持久 intent | 拒绝 | 仅原 principal/command：可返回既有 receipt；过期且无 receipt 时可封存 tombstone |
| `enforce` | 受保护边拒绝 | 受保护边拒绝 | 可持久化带 TTL intent | 仅 allowlist | 仅原 principal/command：receipt、`PENDING` 或过期封存 |
| `suspended` / policy expired | 拒绝 | 拒绝 | 拒绝 | 拒绝；pending intent 失效，迟到 execute 拒绝 | 仅原 principal/command：可返回既有 receipt；过期且无 receipt 时可封存 tombstone |

Policy 行一经创建即 sticky。`observe → enforce`、暂停和重新启用都递增 PostgreSQL 单调 `epoch`；实现必须保留每代 policy mode/expiry 的 append-only 历史，用于验证原 command 的 `expected_policy_epoch` 确实曾处于 `enforce`。恢复时即使调用者传入旧 epoch 也不能让旧 intent 复活。`enforce → observe`、`enforce → suspended` 或 policy 过期只关闭新的 prepare/execute，不关闭原 command 的只读 receipt 查询或在确认过期后的 tombstone 封存。无 intent 的首次 Recover 只有在 command 的 policy epoch 可由历史证明为 `enforce` 时才能封存；当前 observe/expired 不改变该历史证据。Suspended 不得删除已经提交的 receipt、event、outbox 或审计，也不得回落到 legacy/S3 路径。Principal 被撤销时新请求无法重新认证，receipt 只能由管理员按持久审计处理；不得为恢复而重新启用已撤销凭据。

### 8.3 Prepare, Execute and Recover

[`workflow-automation-command.v1.schema.json`](../../schemas/workflow-automation-command.v1.schema.json) 定义 portable JSON projection；protobuf 的 `WorkflowAutomationCommand` 是 wire authority。命令固定携带 `project_id`、`workflow_id`、`binding_id`、客户端预先生成且稳定的 `intent_id`、`client_id`、`command_id`、`expected_revision`、source、action、`expected_source_version`、`expected_policy_id`、`expected_policy_epoch` 和不超过 300 秒的 `intent_ttl_seconds`。服务端可使用更短 TTL，但必须在 intent 中保存实际值。幂等键固定为 `(project_id, workflow_id, client_id, command_id)`，`intent_id` 属于命令内容，因此同键更换 intent ID、TTL、impact 或其他字段都是 `automation_command_collision`。

命令摘要不得依赖 JSON canonicalization 或客户端序列化。固定算法为 `SHA-256("kshift.workflow.automation.command.v1\0" || WorkflowAutomationCommand.encode_to_vec())`，其中 protobuf message 版本由该 domain separator 固定，字段编号不得复用。Impact 摘要同样使用 `sha256("kshift.workflow.automation.impact.v1\0" || WorkflowAutomationImpact.encode_to_vec())`；Prepare、Execute、Recover 和审计只比较这些服务端重算的 bytes。

Prepare 在事务内重新认证 principal、验证项目/policy、模板 pin、binding/source 和唯一 allowlist，再重新解析 edge、guard、副作用、revision 和影响。Observe 返回 `WorkflowAutomationImpact` 与 `impact_sha256`，但 `intent` 为空且不持久化。Enforce 持久化 `WorkflowAutomationIntent`，使用上述 command 幂等键；同键同内容重试返回同一 intent/impact，同键异内容拒绝。Intent 是“可能执行”的恢复凭据，不是成功、event 或对外可见授权。

Execute 重复原始 command 并携带 Prepare 返回的 `impact_sha256`；Core 在同一事务中重新认证、匹配原 intent/policy epoch/principal、重新计算 guard/impact 和 source/binding/freshness，消费 intent，并一次性写入唯一 workflow event、receipt 和 Discussion outbox。成功响应返回 `WorkflowAutomationReceipt`；拒绝不得更新 workflow、消费另一个 intent 或创建 outbox。Exact retry 只能返回原 receipt，不重新应用 mutation。

Recover 是 **write** capability：它不重放 Transition，但会持久化 recovery observation，并可能在可信 TTL 到期后持久化唯一的 terminal tombstone。它只接受原 command，不生成新 command ID、不重算新 impact。存在已提交 receipt 时返回原 state/record/writeback/receipt。存在未消费且未过期 intent，或存在 PENDING observation 时返回 `PENDING`，不能证明成功或失败。

Prepare 未到 Core 时，首次 Recover 在持有同一 command advisory lock 后、若未找到 intent/receipt/tombstone，必须原子创建 `WorkflowAutomationRecoveryObservation`；它记录服务端 `first_seen_at_unix_seconds`、由该时间和有界 command TTL 得出的 `expires_at_unix_seconds`、principal/policy/command digest 与 attribution，但不写 workflow、event、receipt 或 outbox，并返回 `PENDING`。同一 command 的后续 Recover 返回完全相同的 observation，不得刷新 `first_seen` 或延长 TTL。

只有当 observation 的 server `first_seen + TTL` 已到期后，下一次 Recover 才能在固定锁序内把 observation 标为 CLOSED，并原子写 append-only `WorkflowAutomationClosedUncommitted` tombstone；tombstone 必须引用 `observation_id`。重复 Recover 返回完全相同的 `terminal_id`、observation 和响应，不得新建第二个 tombstone。Prepare/Execute 遇到 PENDING observation 返回 `automation_recovery_observation_pending`，遇到 CLOSED/tombstone 返回 `automation_command_closed_uncommitted`；迟到 Prepare/Execute 不能复活或覆盖 observation/tombstone。所有 recovery 路径不得以 timeout、撤权或缺行本身证明未提交。

Recovery 和 execute 的稳定错误语义如下；拒绝不得改变 workflow/event/outbox。

| App error | gRPC | 语义 |
| --- | --- | --- |
| `automation_policy_missing` | `FAILED_PRECONDITION` | 项目没有 policy；不可 automation，也不得伪造 tombstone |
| `automation_policy_suspended` / `automation_policy_expired` | `FAILED_PRECONDITION` | 禁止新 prepare/execute；原 principal 的 recovery 仍按本节执行 |
| `automation_policy_epoch_not_enforced` | `FAILED_PRECONDITION` | 无 intent 的 Recover 无法证明原 epoch 曾为 enforce，不得封存 tombstone |
| `automation_principal_revoked` | `PERMISSION_DENIED` | 认证 principal 无资格；已提交 receipt 交管理员审计 |
| `automation_epoch_changed` | `ABORTED` | 旧 intent/preview 的 policy epoch 已失效 |
| `automation_command_collision` | `ALREADY_EXISTS` | 同一 command key 的规范化内容或 digest 不同 |
| `automation_intent_expired` | `FAILED_PRECONDITION` | Execute 遇到过期 intent；只能 Recover 封存 |
| `automation_command_closed_uncommitted` | `FAILED_PRECONDITION` | key 已有 terminal tombstone，Prepare/Execute 永久拒绝 |
| `automation_recovery_pending` / `automation_recovery_not_expired` | `FAILED_PRECONDITION` | 存在 pending intent 或 observation 尚未到期；Recover 返回稳定 PENDING，不创建 tombstone |
| `automation_recovery_observation_pending` | `FAILED_PRECONDITION` | Prepare/Execute 遇到同一 key 的 PENDING recovery observation，必须拒绝 |
| `automation_impact_changed` | `ABORTED` | 重算 impact 或 source/binding version 与 Prepare 不同 |
| `automation_edge_denied` / `automation_binding_stale` | `FAILED_PRECONDITION` | 非唯一 allowlist 或来源不再 visible/fresh/eligible |

### 8.4 Blast radius、锁序、撤权与审计

Policy 必须设置项目级最大执行次数、频率、并发 pending intent、允许 binding 范围和到期时间。超过限制必须拒绝，不得通过队列或重试放大。一个执行周期只能推进一个 allowlist edge；禁止自动链式推进、批量启动多个 workflow 或跨 binding 重放。

固定锁序与现有 #304 `repo_binding` 及 GitHub sync 实际实现保持一致：`command advisory lock → policy → principal → operator/session → GitHub sync-state → connection → repository → project binding → Discussion/source → workflow_instance → intent/receipt/outbox`。`locked_imported_binding` 和 `apply_page` 已证明必须先把 `github_sync_state` 作为 projection barrier，再锁 connection/repository/binding，最后锁 Discussion；automation 不得先锁 `workflow_instance`。Prepare、Execute、Recover、source sync、binding、policy suspend/revoke 必须遵守该顺序；事务内重验 policy epoch、principal、membership、revision、template pin、binding/source version 和 impact digest。

#312 必须加入真实 PostgreSQL `pg_stat_activity` interleaving 测试：sync 先锁后 automation、automation 先锁后 sync、binding commit 与 sync 两种顺序、suspend/revoke 与 prepare/execute/recover，以及两个 Recover 并发。任一路径只能得到一个 commit/receipt 或一个 terminal tombstone，且不得死锁或超时后才靠重试掩盖。

自动化 principal 的 workflow role 只是 evaluator overlay，不得写入 `WorkflowDri`、矩阵事项 DRI、人工 attestation 或“真人已确认”字段。schema 已冻结 `WorkflowTransitionRecord.authorization_basis = 15`、`automation = 16` 和 `WorkflowHistoryEntry.authorization_basis = 7`、`automation = 8`；legacy/human 行可 absent/UNSPECIFIED，当前 human transition 写 `HUMAN` 且 automation 为空，`GetWorkflow(include_recent_history=true)` 受控复制这些字段。Automation event 的 `actor` 必须 absent，`authorization_basis=AUTOMATION_POLICY` 且 attribution 完整；human 记录不得伪造 attribution。#312 migration 必须持久化同等 append-only audit 列；UNSPECIFIED role/basis 不得用于 automation 成功、receipt、observation 或 tombstone。

审计记录 `authorization_basis=automation_policy`、automation principal、policy id/epoch、workflow role、intent/command/impact digest、revision、binding/source version、rejection class 或 event/receipt/outbox identity，以及 GitHub bot author。不得记录 token、认证文件内容、私钥、签名原文或完整 provider payload。撤权只新增不可变审计和失效状态，不删除已提交 receipt；管理员可暂停 policy、撤销 principal/bot、清空 pending intent 并保留 reconciliation 线索。

### 8.5 GitHub bot writeback and Unknown

自动化 Discussion 写回不复用真人 OAuth。专用 GitHub App/bot 只申请 Discussion comment 所需最小权限和 repository allowlist，发送前重验 App installation、repository binding、policy/principal、bot identity、Discussion visibility/source version/freshness 和 outbox identity。每次成功 Transition 仍只有一个稳定 outbox key；bot author、automation requester 和 event/receipt 分开审计。

#315 已实现 bot-only outbox handoff 和独立 operation worker；该 worker 默认关闭，仅由 `KSHIFT_WORKFLOW_AUTOMATION_BOT_WRITE_ENABLED=true` 且 GitHub writes enabled 时启动。它只消费 `github_bot_identity_id` 非空的行，human worker 只消费 bot identity 为空的行。每次 handoff 和发送前都必须重算 policy id/epoch/mode、principal、bot identity、binding grant、repository allowlist、installation、Discussion visible/untruncated/freshness 和 source version；拒绝写入 append-only automation audit，且不能产生第二条评论。`INT-WRITE-001` 的用户权限交集仅对交互式用户写生效；policy-authorized automation 只能按 `INT-WRITE-010` 的 bot 路径执行，这是唯一例外。

提交 ACK `Unknown` 与 provider delivery `Unknown` 是两个状态。前者只能通过 Recover 原 workflow command 查询或封存；后者只能通过原 GitHub operation identity 只读 reconcile，不得重发 Transition、创建新 bot operation 或换上新的 command ID。Provider `Unknown` 不能显示为 workflow 失败或成功；在解决前保留 receipt、outbox、operation 和 last observed digest。

### 8.6 Activation boundary

本合同的合并不等于生产启用。#312 已实现并注册 automation runtime；#315 已实现 bot-only handoff/operation worker，但默认关闭。Catalog 对三个 automation capability 激活 `grpc/core/client`，`mcp=forbidden`、`ui/cli/ffi=not_applicable`。实现 Task 必须证明真实 TLS workload 身份、独立认证文件、policy observe/enforce/suspend、epoch 不可复用、blast-radius 限制、并发锁序、撤权、ACK 丢失、请求未到 Core、迟到 execute、provider `Unknown`、bot 撤销和 repository allowlist；在此之前所有项目保持未启用。模拟器、fixture 和自动化 log 只能作为自动验收，不得写成真人确认通过，因为本路径明确不声称存在运行时真人确认。运维序列见 [Workflow Automation Authorization operations](../runbooks/workflow-automation.md)。
