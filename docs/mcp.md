---
slug: /mcp
title: Kshift MCP Server
type: reference
status: active
updated: "2026-12-08"
keywords:
  - MCP
  - Agent
  - stdio
  - 只读
  - 项目
description: 说明 Kshift MCP Server 的只读 stdio 入口、配置环境变量、工具和资源边界。
---

# Kshift MCP Server

> 结论：`kshift-mcp` 是只读 stdio MCP adapter。它通过共享 `kshift-client` 读取 Kshift server，不直接访问 PostgreSQL，也不复制 Core API 业务规则。工具名称和输入 Schema 从 canonical capability catalog 派生；overview、task 和 mind-map 输出复用 `kshift-core` 的共享投影。

`PrepareAutomatedWorkflowTransition`、`ExecuteAutomatedWorkflowTransition` 和 `RecoverAutomatedWorkflowTransition` 属于独立 `automation_workload` principal/policy，不是 MCP tool。MCP 只能继续产出无授权 draft/read 结果；不得读取 workload credential、执行 automation RPC 或把 draft 当作 policy 授权。

## 启动

```sh
export KSHIFT_ENDPOINT='https://kshift.internal:8443'
export KSHIFT_CA_PATH='/absolute/path/to/ca.pem'
export KSHIFT_TOKEN='agent-scoped-token'
cargo run -p kshift-mcp
```

可选变量：

| 变量 | 用途 |
| --- | --- |
| `KSHIFT_TLS_DOMAIN` | 覆盖 TLS server name |
| `KSHIFT_MCP_DEADLINE_SECS` | 单次读取 deadline，默认 10 秒 |

## 工具

工具元数据来自 [`capabilities/catalog.v1.json`](../capabilities/catalog.v1.json)。MCP resources 使用 `kshift-contract` 的显式 `McpResourceBinding` 元数据，不依赖只检查 tools 的路径。项目只读工具：

- `list_projects`
- `get_project_overview`
- `search_tasks`
- `get_task`
- `get_mind_map`

`get_mind_map` 使用任务父子关系和依赖关系生成只读导图投影。写入工具不注册；调用 `create_task`、`update_task` 等名称会返回 `read_only` 错误。CLI 与 MCP 的只读语义由 [`scripts/test-cli-contract.sh`](../scripts/test-cli-contract.sh) 对照验收。

### 统一交付流水线（#331）

`get_delivery_pipeline` 通过共享 `kshift-client` 调用独立只读 `DeliveryPipelineService`，返回与 gRPC、Core 和 FFI 相同的 `DeliveryPipelineSnapshot`。输入为 `project_id`、`anchor_object_id` 和可选 `ruleset_version`；不接受 GitHub、workflow、规则、豁免或项目写操作。

- `snapshot.template.stages` 和 `snapshot.template.transitions` 原样携带合同冻结的 11 个 Stage 与 Forward/Rollback/Close 边。
- `surface_state` 只描述 GitHub 表面事实；`inferred_node_id` 与 `effective_node_id` 分离，inferred 领先时 `blocked_transition_id` 指向被阻断的模板 Transition。
- GitHub/Kshift PASS evidence 分别携带 `GITHUB_FACT` / `KSHIFT_FACT` source authority 和完整 evidence identity。
- 未到达节点全部返回 `WAITING`，不污染 `compliance`、`blockers` 或 `next_conditions`。
- `provider.group`、`release.*` 等无生产来源规则返回 `UNKNOWN`；unknown/stale/missing 不会成为 `COMPLIANT`。
- 当前没有持久 waiver provider，因此 runtime 不返回 waiver，也不伪造审批。

### 工作流工具（#294）

以下工具只通过 `kshift-client` → `WorkflowService` 读取，不直接调用 GitHub，不读取数据库。JSON 字段和数字枚举见 [Workflow Contract v1](contracts/workflow-v1.md) 与 [`workflow.proto`](../proto/kshift/v1/workflow.proto)。工具输出在 `structuredContent` 中。

| Tool | `arguments` | 返回 |
| --- | --- | --- |
| `get_workflow_template` | `{}` | 已发布的 `template` 和内容摘要 `pin`，含各阶段声明的动作、门禁和副作用。 |
| `get_workflow` | `selector`；可选 `writeback_event_id` | `state`（含当前 revision、有效尝试、已锁定 Baseline 历史）、`current_node`（最后一个有效尝试）、`locked_stages`、`inherited_platforms` 和可选的 `writeback_delivery`。 |
| `explain_workflow_gates` | `selector` | 当前 `revision`，以及服务端计算的 `gates` 和有效 `requirements`。证据引用、分支结果、`stale`/`unknown` 不会被改写为通过。 |
| `preview_workflow_transition` | `selector` 和 `transition` | 服务端 `decision`、输入 `command_id`、`confirmation`。`decision` 包含允许/拒绝原因、可解析的边和目标、门禁证据、下游解锁或失效及回退的 Baseline 影响。 |

`selector` 需要非空的 `project_id` 和 `workflow_id` UUID。以下预览尝试把当前 `Merge`（stage `6`）回退到 `RequirementsReview`（stage `2`）。实际调用时从 `get_workflow` 取得最新 revision 与 `{stage, attempt}`；不要猜测或手动递增它们。

```json
{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"preview_workflow_transition","arguments":{"selector":{"project_id":"11111111-1111-4111-8111-111111111111","workflow_id":"22222222-2222-4222-8222-222222222222"},"transition":{"client_id":"55555555-5555-4555-8555-555555555555","command_id":"66666666-6666-4666-8666-666666666666","expected_revision":17,"source":{"stage":6,"attempt":12},"action":7,"rollback_target":2,"reason":"Revisit the locked acceptance criteria"}}}}
```

- **可用动作**：模板列出声明的候选动作。对当前节点和 revision 逐项预览，`decision.allowed` 才是当前身份的服务端判定。客户端不计算门禁，不填入 actor、DRI、确认或目标状态。预览不会预留 command id；重复预览会重新读取，不能当成已经执行或回放了命令。
- **拒绝**：服务端工作流拒绝返回 `isError: false`、`decision.allowed: false` 和原因，例如 `role_denied`、`gates_not_passed` 或 `illegal_transition`。`revision_conflict` 同时返回 `current_revision`；应重新读取并预览，不盲目改 revision 重试。项目授权失败等 RPC 错误返回 `isError: true` 和 `error.code`，例如 `permission_denied`、`not_found` 或 `failed_precondition`。
- **确认**：即使 `decision.allowed: true`，`confirmation.required: true` 和 `channel: "authorized_gui"` 也明确表示 MCP 无权提交。`human_approval_guard` 只显示服务端边是否声明了人工审批门禁（无边时为 `null`），不是确认凭据。
- **写回**：有外部执行返回的事件 UUID 时可查询 `writeback_event_id`。`operation_state: 4` 表示 `Unknown`；不是失败或成功，也不会触发再次发送或自动对账。`operation_state: 0` 表示未指定，不假定已入队；检查 `operation_id` 和 `handoff_error`。未请求事件时 `writeback_delivery` 为 `null`；请求不存在的事件时返回 `not_found`。
- **执行与绑定不开放**：没有 `execute_workflow_transition`、`create_workflow` 或 `record_workflow_evidence` 工具；调用这些名字返回 `read_only`，不会发出 RPC。MCP 不接收自报确认或 GUI 凭据。
- **S3 草稿只读**：`draft_workflow_transition` 接收 [draft v1 JSON](../schemas/examples/workflow-transition-draft.v1.example.json)，返回 `decision` 和获准时的 `draft`，拒绝时为 `null` 或明确 RPC 错误。项目读取身份可以生成草稿，无需也不得借用 GUI 身份；草稿的 `decision` 只表示资格，不表示操作者授权。未启用项目不生成草稿。草稿不创建命令预约、凭据、challenge 或业务写入；用户可将 `draft` JSON 粘贴到授权 macOS App 的「工作流命令确认」窗口。仅服务器允许的初始需求补充 Start 可生成草稿。确认、提交、回执恢复及仓库绑定均不属于 MCP。详见 [S3 合同](contracts/workflow-v1.md#6-s3-transition-handoff-contract-294)。

## 资源

- `kshift://projects` → `project.list`
- `kshift://project/{project_id}/snapshot` → `project.overview`
- `kshift://project/{project_id}/mind-map` → `mindmap.get`

资源读取返回紧凑 JSON，不返回完整项目 snapshot。`fixed_mcp_resource()`、`template_mcp_resource()` 和 `mcp_resource_bindings()` 提供固定资源、模板资源及其 capability id，供 #247 的反向覆盖和 catalog 门禁使用。

Work List 的跨 Kshift task / GitHub object 查询由 `kshift-core::project_work_list` 提供；它是来自已授权 snapshot 与已授权 GitHub projection 的派生投影，不是新的 MCP 事实源。MCP 不直接访问 GitHub，也不注册写工具或写 resource。

## 安全边界

- 认证 token 由 `kshift-client` 发送，不写入日志。
- 项目授权由 server 执行；MCP 不信任 shell 传入的 actor 或 role。
- 工具结果有列表、搜索和节点上限。
- 不直连 PostgreSQL，不暴露原始堆栈，不注册写工具。
