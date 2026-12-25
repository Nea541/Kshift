---
slug: /contracts/protocol-v0.1
title: Kshift Protocol Contract v0.1
type: reference
status: active
version: "0.1"
updated: "2026-12-25"
keywords:
  - gRPC
  - protobuf
  - FFI
  - 幂等
  - revision
description: 定义 Kshift v1 的传输、错误、幂等、快照、事件和 FFI 协议规则。
---

# Kshift Protocol Contract v0.1

> 结论：Rust client 和 server 只使用 `kshift.v1` protobuf。SwiftUI host 只使用 `kshift-ffi`。所有写入必须幂等并携带并发前置条件。当前规则见 [KS-ARCH](../specs/architecture.md) 和 [KS-DOMAIN](../specs/domain.md)。

## 1. 合同文件

| 项目 | 值 |
| --- | --- |
| Protobuf | [`proto/kshift/v1/kshift.proto`](../../proto/kshift/v1/kshift.proto) |
| Workflow protobuf | [`proto/kshift/v1/workflow.proto`](../../proto/kshift/v1/workflow.proto) |
| GitHub protobuf | [`proto/kshift/v1/github.proto`](../../proto/kshift/v1/github.proto) |
| Package | `kshift.v1`（团队）；个人本地同步使用独立 `kshift.sync.v1`，见 [Local-First Sync Contract](local-first-sync-v1.md) |
| 传输 | gRPC over HTTP/2 + TLS |
| 流式接口 | `WatchProjectChanges`、`WatchGitHubChanges` |
| Schema version | `3` |
| 状态 | `review` |

## 2. RPC

| RPC | 类型 | 用途 |
| --- | --- | --- |
| `ListProjects` | unary | 返回当前身份可见项目 |
| `GetProjectSnapshot` | unary | 获取完整项目快照 |
| `GetProjectOverview` | unary | 在同一个授权读取中返回 compact project counts，不返回 task payload |
| `GetTask` | unary | 在同一个授权读取中返回 revision-pinned compact task summary |
| `GetTaskHistory` | unary | 返回最近 100 条项目 audit 中指定 task 的有界历史 |
| `ExecuteCommand` | unary | 提交一个幂等写命令 |
| `WatchProjectChanges` | server streaming | 回放增量事件和 heartbeat |
| `GetPlanDepthSnapshot` | unary | 获取 R3 plan-depth snapshot 和调用者 role |
| `ExecutePlanDepthCommand` | unary | 提交 status、reschedule 或 rollback R3 command |
| `GetPlanDepthReport` | unary | 生成绑定 source revision 的 R3 报告 |
| `GitHubService` | 混合 | GitHub App 连接、binding、projection、Source Reader 和受控写入 operation 接口 |
| `WorkflowAutomationService` | unary | 独立 automation workload 的 Prepare/Execute/Recover 合同；#312 才注册 runtime |

- `PROTO-001`：所有 RPC 必须设置 deadline。
- `PROTO-000`：本文件不改变个人本地优先存储和 `kshift.sync.v1` 同步合同；账号登录、设备会话、加密 envelope、outbox、冲突与密钥生命周期以 [Local-First Sync Contract](local-first-sync-v1.md) 为准。旧客户端可不实现 `kshift.sync.v1`。
- `PROTO-002`：取消必须传递到 server。
- `PROTO-003`：Stable 禁止明文 gRPC。
- `PROTO-004`：Stable 禁止启用 gRPC reflection。
- `PROTO-005`：健康检查保持启用。
- `PROTO-006`：R3 service 从认证身份取得 actor 和 role。Client 不得提交可信 actor 或 role。
- `PROTO-007`：R3 snapshot revision 必须等于项目 revision。两者不一致时返回 `FAILED_PRECONDITION`。
- `PROTO-008`：R3 command 使用 `request_id` 保持重试幂等。
- `PROTO-009`：旧单任务 `ExecutePlanDepthCommand` RPC 的 `ReschedulePlanTaskCommand` 分支必须包含 task ID、expected entity version、新的自然日期范围和 reason。Server 必须生成 append-only reschedule event。 显式联动改走 `PROTO-011`；旧客户端的单任务行为不变。
- `PROTO-010`：`PlanDepthSnapshot.reschedules` 必须保留 previous/new dates、delay days、overdue-at-change、reason、actor、occurred_at 和 revision。新增字段必须保持旧客户端可忽略。

### 2.1 联动改期与预测的兼容边界

以下条款适用于支持这些可选 RPC 的服务端及 FFI；旧服务端返回 `UNIMPLEMENTED` 时，客户端明示不支持。领域语义以 [KS-DOMAIN `FR-R3-026` 至 `FR-R3-029`](../specs/domain.md#61-r3-计划深度) 为准。

- `PROTO-011`：保留 `ReschedulePlanTaskCommand` 和现有 FFI 的单任务语义。联动必须使用独立 typed 命令及有界只读预览；不可在旧单任务命令上增加可能被旧 server 忽略的联动开关。预览与提交必须绑定 `project_id`、根任务、同一 revision、受影响任务 ID/预期版本以及被确认的日期差异；提交必须提供第 4.2 节的幂等标识 `(client_id, command_id)` 和改期原因。成功结果必须可标识已提交 revision 和实际受影响任务。旧端不支持新能力时明确报不支持，不得降级写入。首次提交才校验 revision、实体版本和预览状态，过期按第 4.4 节映射冲突；成功重放遵循第 4.2 节，其余拒绝按第 7 节已有错误类别呈现。
- `PROTO-012`：预测必须从授权项目的固定快照获取，通过有界且有类型的只读查询或兼容投影分别表达已计算、未知与不适用，不得用事实 `delay_days` 或缺省零值编码未知。客户端与 FFI 保留预测的 revision、计算日期、算法版本和解释，不在外壳重算。
- `PROTO-013`：普通与 R3 投影对共享任务字段的一致性和 outbox 连续性遵循 [KS-ARCH `SYNC-016` / `SYNC-017`](../specs/architecture.md#5-写入和事件流)。在没有单响应定版字段时，独立 MCP 验收可在无其他写入的夹具中，用任务读取前后的项目 revision 夹读；两次 revision 均须等于 GUI 提交 revision，并比对共享任务内容。此约束不引入 MCP 写操作。
- `PROTO-014`：`GitHubService` 使用同一 `kshift.v1` package、TLS、bearer metadata、deadline、取消和 `ErrorDetail`。GitHub-derived 读取必须返回 `GitHubPermissionInfo`、`last_synced_at`、`external_updated_at`、`source_version` 和 freshness；`permission_unverified`、`unauthorized`、`stale`、`deleted` 不得被旧客户端降级为 fresh 或 success。
- `PROTO-015`：GitHub projection 使用 binding-local revision。`GitHubProjectionEvent` 只携带对象 identity、tombstone identity 或 repository-updated 标记，不内嵌正文或评论；大 payload 通过 `GetGitHubSourceDocument` 和 comment cursor 分页读取。Configure/Register/Bind/Import/Reconcile 和 #230 的 typed mutation submit/get/list/reconcile/retry/abandon 均为兼容新增 RPC。旧客户端可忽略新增字段与 RPC；写入不进入 `ProjectSnapshot`。
- `PROTO-016`：GitHub write operation 使用 `(client_id, command_id)` 幂等。同一键不同 actor、project、binding 或规范化 mutation digest 必须返回冲突，不得重放旧结果。`pending` 只代表持久化，`confirmed` 必须有 provider identity 或只读回读，`failed` 必须可证明未生效或明确拒绝，`unknown` 必须先 `ReconcileGitHubOperation`；`RetryGitHubOperation` 不得把 unknown 重发为非幂等写入。
- `PROTO-017`：GitHub operation request summary、result summary 和审计只能包含 bounded metadata 与 SHA-256。token、完整 body、raw webhook 和 secret value 禁止出现在 gRPC 错误、摘要、事件、审计或 FFI 输出。GitHub actor ID/login 是 operation 的可归因 evidence。
- `PROTO-018`：FFI Work Item 列表入口必须使用有界 pages、返回 provider identity、kind、parent identity、source version、freshness、visibility 和摘要 metadata，不得内嵌 raw body 或 comments。原生 sub-issue 只由 GitHub `parent_external_object_id` 表达，FFI/UI 不得据标题相似度推导父子关系。
- `PROTO-019`：`ImportGitHubRepository` 以 `(host, repository_id)` 为稳定去重键。新项目与 binding 必须在同一 server transaction 中提交；已有 active binding 时必须返回原 project/binding 和 `reused_existing=true`，不得创建重复项目或 binding。
- `PROTO-020`：`GetGitHubSyncStatus` 的 completed/total/pending stream 数量来自 binding-local checkpoint；`backfill_complete` 只能在完整 backfill checkpoint 完成后为 true。只有完整成功的 backfill/reconcile 才能把同一 scan generation 中 `last_seen_generation` 匹配、未截断且无 source conflict/dirty 的对象提升为 fresh；续跑不得只依据最后一次 worker 调用的内存页面集合。incoming provider version/timestamp 旧于数据库事实时不得推进 promotion generation，但可作为安全 observation 保留较新事实。partial/failed run 和未观察对象不得被提升；关系、review 或 check 分页不完整必须阻止 fresh。UI 必须保留 backfilling/stale/unauthorized/error，不得把 binding 创建或 partial run 显示为 fresh。
- `PROTO-021`：`WorkflowAutomationService` 是独立非交互 service，不属于 `WorkflowService`、MCP、UI、FFI 或普通 CLI 的暴露面。它使用 TLS 和专用 executor bearer；executor 只从受信 launcher 继承的 token FD 读取 bearer，不直接打开凭据文件；executor credential 文件由 root 持有、精确 `0600`，其直接父目录由 root 持有、精确 `0700` 且无额外 ACL；launcher 以隔离 Python `-I` 启动并核验 launcher、ACL helper、可信目录和 executor，拒绝 SUID/SGID 与 Linux file capabilities，设置并验证 `NoNewPrivileges`，清空 saved IDs 后才继承 token FD；Linux 自动化环境文件由 root 持有、精确 `0600`，无 symlink/ACL，只允许 HTTPS endpoint、绝对 CA 路径和可选 TLS domain。server automation mapping 文件由服务用户持有、精确 `0600`，只保存其 SHA-256 到 automation principal 映射。服务端不得接受客户端 actor/role/DRI/confirmed。`RecoverAutomatedWorkflowTransition` 是 write：首次无 intent Recover 持久化 `WorkflowAutomationRecoveryObservation` 并返回 PENDING，只有服务端 first-seen+TTL 到期后才可在 workflow lock 内建立 terminal tombstone。Runtime 只在 `KSHIFT_WORKFLOW_AUTOMATION_ENABLED=true` 且服务端 automation auth file 已配置时注册；启用前仍必须补齐部署环境的 auth resolver、错误映射和 observation 并发/interleaving 证据。协议字段或 metadata 变化时先更新本节。
- `PROTO-022`：Automation command/impact digest 使用固定 protobuf message version 和 domain separator：`SHA-256("kshift.workflow.automation.command.v1\0" || WorkflowAutomationCommand.encode_to_vec())`，impact 使用 `kshift.workflow.automation.impact.v1\0`。禁止客户端 JSON 规范化或替代 encoder 作为授权输入；字段编号、消息版本或 domain 变化必须新增合同版本。

### 2.2 GitHubService RPC

| RPC | 类型 | 用途 |
| --- | --- | --- |
| `ConfigureGitHubConnection` | unary | Admin 保存 App/host/installation 和 secret references |
| `RegisterGitHubUserAuthorization` | unary | 保存服务器 OAuth 交换后的用户 token references |
| `ListGitHubConnections` | unary | Admin 有界列出 GitHub App/host/installation connection |
| `GetGitHubAuthorizationStatus` | unary | 返回当前用户的 active/reauth_required/revoked/missing 授权状态和恢复 URL |
| `ListGitHubRepositories` | unary | 有界列出 App installation 与当前用户仓库权限交集内的 repository |
| `ListGitHubBindings` | unary | 返回项目 GitHub binding、freshness、错误和权限判定 |
| `BindGitHubRepository` | unary | 为已有项目建立 v1 单项目/单 repository binding |
| `ImportGitHubRepository` | unary | 原子创建或复用项目、stable repository binding 和首次回填状态 |
| `ListGitHubObjects` | unary | 有界列出 GitHub object projection |
| `GetGitHubSourceDocument` | unary | 返回 raw body 和一页评论，不混入 Kshift summary |
| `GetGitHubSyncStatus` | unary | 返回 freshness、错误和 rate-limit 状态 |
| `TriggerGitHubReconcile` | unary | 请求幂等的完整对账 |
| `WatchGitHubChanges` | server streaming | 回放 binding-local projection events、heartbeat 或 reset |
| `SubmitGitHubMutation` | unary | 幂等提交受控 create/comment/metadata/state/PR mutation |
| `GetGitHubOperation` | unary | 读取一个 project-scoped operation |
| `ListGitHubOperations` | unary | 有界列出 project/binding-scoped operation |
| `ReconcileGitHubOperation` | unary | 对 unknown 请求只读 provider 对账 |
| `RetryGitHubOperation` | unary | 只重试明确 retryable 的 defined failure |
| `AbandonGitHubOperation` | unary | 显式解除 unknown/failed operation，不重发写入 |

GitHub 导入 FFI 映射：

| RPC | C ABI（JSON） | 返回 |
| --- | --- | --- |
| `ListGitHubConnections` | `kshift_client_list_github_connections` | `{ connections: GitHubConnection[] }` |
| `GetGitHubAuthorizationStatus` | `kshift_client_get_github_authorization_status` | `GitHubAuthorizationStatus` |
| `ListGitHubRepositories` | `kshift_client_list_github_repositories` | `{ repositories, next_page_token }`，已在 server 完成用户仓库权限过滤 |
| `ListGitHubBindings` | `kshift_client_list_github_bindings` | `{ bindings, permission }` |
| `ImportGitHubRepository` | `kshift_client_import_github_repository` | `{ project, binding, reused_existing }` |
| `GetGitHubSyncStatus` | `kshift_client_get_github_sync_status` | binding、latest run 和 completed/total/pending stream checkpoint |
| `TriggerGitHubReconcile` | `kshift_client_trigger_github_reconcile` | `{ binding_id, scan_generation, already_running }` |

实现边界：

| RPC | C ABI（JSON） | 返回 |
| --- | --- | --- |
| `PreviewLinkedReschedule` | `kshift_client_preview_linked_reschedule` | `LinkedReschedulePreview`；根任务、源 revision、最多 50 项日期差异和版本、到期时间，以及绑定当前 actor 的不透明确认 token |
| `ExecuteLinkedReschedule` | `kshift_client_execute_linked_reschedule` | `committed_revision` 和已确认的 `changes` |
| `GetPlanPredictions` | `kshift_client_get_plan_predictions` | 固定 revision、项目计算日、算法版本和 1–50 个对应任务的判别结果 |

预览有效期为 5 分钟；服务器重启也会使未提交预览失效。成功重放先验证当前权限与原请求绑定，不依赖签发预览的进程仍然存活。`PlanTask` 保留旧展示日期；`starts_on_is_fallback` / `due_on_is_fallback` 标记来自 `planned_on` 的填充，不是可信计划日期。客户端不得改写 token 或确认后的日期；原因首尾去空白用于规范化匹配。FFI 使用 `snake_case`；预测的 `predictions[].outcome.kind` 为 `calculated`、`unknown` 或 `not_applicable`。`ExecutePlanDepthCommand` 新客户端传入 `client_id`，继续使用原 `request_id` 承担命令 ID；未传入 `client_id` 的旧客户端使用隔离的旧命令命名空间。

## 3. 标识与时间

- 所有 ID 都是 opaque string。客户端不得解析 ID。
- `project_id` 标识隔离边界。
- `client_id` 标识一个客户端安装实例。
- `command_id` 标识一次幂等命令。
- 时间戳使用 UTC RFC 3339。
- 自然日期使用 `YYYY-MM-DD`。
- 项目 `time_zone` 使用 IANA 时区名称。项目时区决定所有自然日期语义。
- 用户时区只影响 UTC 时间戳的显示。用户时区不改变 `planned_on`、`starts_on` 或 `due_on`。
- 用户时区缺失或非法时，客户端回退到项目时区。
- 客户端不得按用户时区移动自然日期，也不得把自然日期转换为 UTC 时间。
- 服务端按用户 ID 升序输出 `assignee_ids`。列表顺序不表示主负责人。
- 空 `assignee_ids` 表示未分配。非空列表最多包含 20 个唯一项目成员。
- 金额和二进制数据不进入 v1 任务合同。

### 3.1 负责人集合

- 任务负责人是无序集合。集合元素是项目成员用户 ID。
- 新建和更新使用替换语义。`TaskPatch.assignee_ids` 缺失表示不变，空 `StringList` 表示清空。
- 服务端拒绝重复 ID、nil ID、非项目成员、停用用户和超过 20 项的列表。
- 多负责人任务在人员看板中出现在每个负责人的人员列。
- 人员筛选使用交集判断。任务命中任一已选负责人时显示。
- 拖到人员列时，负责人集合替换为目标人员。拖到未分配列时，负责人集合清空。

### 3.2 时区

- 项目时区在项目创建时写入，首版不支持修改。
- 项目时区决定看板人员列日期、日历分桶、报告范围、今天和逾期判断。
- 用户时区由当前设备提供，不作为业务数据持久化。
- 用户时区用于显示 `created_at`、`updated_at`、`occurred_at` 等绝对时间戳。
- 同一任务在不同用户时区下必须保持相同 `planned_on`、`starts_on` 和 `due_on`。


### 3.3 任务时间块

- `TaskTimeBlock` 包含 `uint32 start_minute = 1` 与 `uint32 duration_minutes = 2`；`Task`、`TaskDraft` 和 `TaskPatch` 分别以 additive 新字段承载可选的 tasked block。
- `start_minute` 是项目时区 `planned_on` 当天 00:00 起的墙上时钟分钟数，范围 `0...1439`；`duration_minutes` 范围 `15...1440`；两者必须均为 15 分钟倍数，且 `start_minute + duration_minutes <= 2880`。
- 缺省表示无时间块/全天任务；`TaskTimeBlock` 存在时两字段同时存在。跨午夜块可延伸到次日 24:00，不修改 `planned_on / starts_on / due_on`，也不依赖用户时区。
- `TaskPatch.time_block` 缺省表示保持不变；`TaskTimeBlockPatch.clear = true` 表示清除；`TaskTimeBlockPatch.value` 表示设置；两者不得同时出现。`TaskPatch` 的非法范围、部分字段、同时清除与写入或未知字段必须返回 `INVALID_ARGUMENT`。
- `TaskTimeBlock` 是 `kshift.v1` additive 扩展，不提升 snapshot/event `SCHEMA_VERSION`；旧客户端可忽略，旧数据解码为无时间块。Core/Server 是唯一写入与校验权威。

### 3.4 任务提醒

- `Task.reminder_minutes_before`（field 20）、`TaskDraft.reminder_minutes_before`（field 13）与 `TaskSummary.reminder_minutes_before`（field 13）为 optional `uint32`；缺省表示不提醒，`0` 表示开始时提醒，范围 `0...10080` 且必须为 5 的倍数。
- `TaskPatch.reminder`（field 13）使用 `TaskReminderPatch`：缺省表示保持，`clear = true` 表示清除，`minutes_before` 表示设置；两者不得同时出现，非法范围、非 5 分钟步进、部分字段或未知字段必须返回 `INVALID_ARGUMENT`。
- timed 任务以 `planned_on + time_block.start_minute` 的项目时区墙钟时间为锚点，全天任务以 `planned_on` 项目时区 `09:00` 为锚点；提醒时间为锚点减去 `reminder_minutes_before`，不改写日期或时间块。
- 提醒字段属于 `kshift.v1` additive 扩展，不提升 snapshot/event `SCHEMA_VERSION`；旧客户端可忽略，旧快照解码为不提醒。Core / Server 是权威；客户端本地通知只是设备投影，不得伪造送达或持有第二套任务事实。

### 3.5 任务循环与路程时间

- `Task.repeat_rule`（field 21）、`TaskDraft.repeat_rule`（field 14）与 `TaskSummary.repeat_rule`（field 14）为 optional `string`，合法值为预设 `daily`、`weekly`、`monthly`、`yearly` 或自定义规范值 `every:N:(day|week|month|year)`（N 2–99）；缺省表示不重复，N=1 必须规范化为对应预设。旧客户端可忽略自定义值，连接新服务端时保持 additive 兼容。
- `TaskPatch.repeat`（field 14）使用 `TaskRepeatRulePatch`：缺省保持，`clear = true` 清除，`rule` 设置；同时 clear 与 rule、非法值或未知字段返回 `INVALID_ARGUMENT`。
- `Task.travel_minutes_before`（field 22）、`TaskDraft.travel_minutes_before`（field 15）与 `TaskSummary.travel_minutes_before`（field 15）为 optional `uint32`；缺省表示无路程时间，合法范围 `5...1440` 且必须为 5 的倍数。
- `TaskPatch.travel_time`（field 15）使用 `TaskTravelTimePatch`：缺省保持，`clear = true` 清除，`minutes_before` 设置；同时 clear 与值、越界或非 5 分钟步进返回 `INVALID_ARGUMENT`。
- 完成带循环规则的任务时，同一事务返回源任务 `task_updated` 与下一实例 `task_created` 两个 change；下一实例状态为 `todo`，日期按规则推进并保留用户编排元数据。循环任务与路程时间同样属于 additive 扩展，旧快照缺失字段解码为不重复/无路程时间。

## 4. 写入

### 4.1 命令信封

每个写命令使用 `CommandEnvelope`。

| 字段 | 规则 |
| --- | --- |
| `client_id` | 非空；客户端安装内稳定 |
| `command_id` | 非空；客户端生成，建议 UUID |
| `project_id` | 非空；必须匹配授权项目 |
| `expected_project_revision` | 可选；项目级前置条件 |
| `command` | 必须有一个 `oneof` 分支 |

### 4.2 幂等

- `(client_id, command_id)` 在 server 内唯一。
- 收到同一 `(client_id, command_id)` 的请求时先重新鉴权；若有成功记录，且 actor、project 与规范化命令内容（含原命令前置条件）完全匹配，则直接返回原成功结果，不重复写入。同键但任一项不同须拒绝，不返回原结果。
- 幂等记录保留 7 天。
- 没有同键成功记录时，才按首次提交检查当前 revision、实体版本和预览是否过期或已消费（按命令适用）。提交成功但响应丢失时，在成功记录保留期内原样重试携带的旧 revision 或已失效预览不影响成功重放。
- 命令 ID 不能跨项目复用。
- 从旧 R3 服务迁移时，旧成功快照没有原请求的规范化内容，不能满足完整匹配。已知旧 R3 请求 ID 在原项目内保留；重新授权后返回 `FAILED_PRECONDITION`，不泄露旧结果、不当成首次提交。客户端应刷新并核对已提交事实；仍需要改动时才用新 ID 重新确认。该切换限制不改变新命令的正常重放。
- 冲突不是成功结果。冲突不得写入幂等成功表。

### 4.3 实体版本

- 更新和删除任务必须携带 `expected_entity_version`。
- 批量命令中每个更新或删除独立携带实体版本。
- 任一实体版本过期时，整个批次拒绝。
- 项目级操作可以携带 `expected_project_revision`。
- 授权失败优先于并发冲突。
- 输入校验失败优先于数据库事务。

### 4.4 GitHub write operation

GitHub 写入仍使用 `(client_id, command_id)`，但不是项目 revision command。服务端保存规范化 mutation digest 和 bounded summary；同键但 digest、actor、project 或 binding 不同必须拒绝。operation 状态为 `pending`、`confirmed`、`failed`、`unknown`，`unknown` 不是成功或失败，必须在重试前只读 reconcile。PR 创建合同只接受已有 `head_ref`、`base_ref` 和 title/body/draft，不定义 merge、delete、branch create/rewrite 或 force-push 字段。

### 4.5 冲突

- 实体版本不匹配时返回 gRPC `ABORTED`。
- `ErrorDetail.code` 使用 `ERROR_CODE_CONFLICT`。
- 冲突详情包含 `current_project_revision`。
- 冲突详情包含 `entity_id` 和 `current_entity_version`。
- Client 不得自动合并任务内容。
- Client 不得自动覆盖冲突。
- UI 必须让用户选择刷新或重新提交。

## 5. Snapshot

`ProjectSnapshot` 是不可变完整视图。

| 字段 | 规则 |
| --- | --- |
| `schema_version` | 必须为 `3` |
| `revision` | 对应项目快照 revision |
| `project` | 必须有值 |
| `users` | 只包含项目成员身份 |
| `members` | 只包含当前项目成员 |
| `tasks` | 只包含当前项目任务 |
| `audit` | 最多 100 条项目审计记录，按时间升序 |
| `project.time_zone` | 项目 IANA 时区；决定自然日期 |
| `generated_at` | UTC 时间；客户端按用户时区显示 |

审计记录包含 `id`、`revision`、`action`、`summary`、`task_id`、`actor_id` 和 `occurred_at`。`revision` 在 outbox 记录过期后可以为空。

- `PROTO-101`：Snapshot 必须通过 `project_id` 隔离。
- `PROTO-102`：Snapshot 不得包含数据库凭据。
- `PROTO-103`：Snapshot 不得包含未授权项目实体。
- `PROTO-104`：Server 必须执行项目级授权。
- `PROTO-105`：客户端提交的 role 或 permission 不作为授权依据。
- `PROTO-106`：Snapshot 审计记录必须有固定上限，不得随审计表无限增长。
- `PROTO-107`：`GetProjectOverview` 的项目元数据、成员数、任务数和状态/优先级计数必须来自同一个授权 PostgreSQL statement snapshot；不得返回未授权项目或把缺失 task 误算为 active。
- `PROTO-108`：`GetTask` 必须返回与 snapshot-derived `task.get` 完全相同的摘要字段、稳定 assignee/dependency 顺序、项目 revision 与错误语义，且不得读取完整 task、relation 或 audit 集合。允许使用 revision-pinned bounded cache，但每次命中前必须重新校验当前授权和项目 revision。
- `PROTO-109`：`GetTaskHistory` 冷读必须在同一个 PostgreSQL statement snapshot 中绑定当前 membership/active user 授权、项目 revision、task 可见性，并按 `occurred_at DESC, id DESC` 限定最近 100 条项目 audit，再过滤指定 task；热读只能复用完全相同的 project revision，并以 snapshot 顺序返回，不得把超出项目审计窗口的 task 记录重新放入结果。
- `PROTO-110`：Task summary/history cache 必须同时受 entry 数和估算 retained bytes 限制，并按 exact revision 做 LRU 驱逐；retention 删除 `change_event` 前必须把仍可恢复的 revision 持久化到 `audit_log`，保证冷读与热读等价。

## 6. 事件流

`WatchProjectChanges(since_revision)` 从 outbox 回放事件。

- 事件 revision 必须单调递增。
- 每个成功写事务只生成一个 `ProjectChangeEvent`。
- Revision 不连续时返回 `ResetRequired`。
- Client 收到 `ResetRequired` 后清除对应项目缓存。
- Client 随后调用 `GetProjectSnapshot`。
- Heartbeat 间隔为 15 秒。
- 重连退避从 500 ms 开始，上限 30 秒。
- 慢消费者超限时断开。
- 写请求不得等待慢消费者。
- Outbox 保留 7 天。

## 7. 错误

| gRPC code | App code | 场景 |
| --- | --- | --- |
| `UNAUTHENTICATED` | `ERROR_CODE_AUTH_REQUIRED` | 缺少或无效身份 |
| `PERMISSION_DENIED` | `ERROR_CODE_FORBIDDEN` | 项目授权失败 |
| `INVALID_ARGUMENT` | `ERROR_CODE_INVALID_INPUT` | 字段或大小非法 |
| `NOT_FOUND` | `ERROR_CODE_INVALID_STATE` | 实体不存在或已删除 |
| `ALREADY_EXISTS` | `ERROR_CODE_ALREADY_EXISTS` | 唯一约束或幂等键冲突 |
| `FAILED_PRECONDITION` | `ERROR_CODE_FAILED_PRECONDITION` | 状态不允许或事件无效 |
| `ABORTED` | `ERROR_CODE_CONFLICT` | 实体版本过期 |
| `FAILED_PRECONDITION` | `ERROR_CODE_RESET_REQUIRED` | revision gap 或 schema mismatch |
| `RESOURCE_EXHAUSTED` | `ERROR_CODE_LIMIT_EXCEEDED` | 容量或消息大小超限 |
| `UNAVAILABLE` | `ERROR_CODE_INTERNAL` | 服务暂时不可用 |
| `INTERNAL` | `ERROR_CODE_INTERNAL` | 未分类服务端失败 |

`ErrorDetail` 放入 gRPC status details。错误消息不得包含秘密或完整敏感请求体。

## 8. 大小限制

所有消息和缓冲必须有显式上限。以下值由 `DEC-027` 固定。

| 对象 | 上限 |
| --- | ---: |
| gRPC unary request | 1 MiB |
| gRPC unary response | 16 MiB |
| Snapshot response | 16 MiB |
| Single event | 256 KiB |
| Attachment cache item | 256 MiB |

- 超过上限时返回 `RESOURCE_EXHAUSTED`。
- Server、Rust client 和 FFI 必须使用同一组上限常量。
- 长度检查必须在分配大缓冲前完成。
- FFI 必须传递 buffer length。
- FFI 不得依赖 NUL 终止符。
- FFI 不得让 Rust 持有未定义生命周期的 Swift 内存。

## 9. C ABI 边界

`kshift-ffi` 的 v1 设计边界如下。

| 能力 | 规则 |
| --- | --- |
| Client handle | opaque pointer；create 和 destroy 配对 |
| Snapshot | 有界 byte buffer 或 typed FFI view |
| R3 snapshot | typed plan-depth JSON projection；必须包含 server role |
| R3 command | typed status/reschedule/rollback request；必须包含 `request_id` 和 revision |
| R3 linkage / prediction | 独立 typed preview/execute/read JSON API；保留项目 revision、日期差异与预测判别类型 |
| R3 report | 绑定 `source_revision` 的 report JSON projection |
| Command | typed FFI struct 转换为 Rust command |
| GitHub source | `kshift_client_get_github_source_document` 返回 bounded raw body、一页 provider-order comments、permission 和 freshness projection |
| Event stream | callback 或 poll handle；必须支持取消 |
| Error | stable status enum、error code 和 owned message |
| Panic | 在 FFI 边界捕获；不得跨 C ABI |
| Ownership | Rust 分配的结果由显式 release 函数释放 |
| Threading | handle 的并发规则必须写入头文件 |

- `FFI-001`：Swift host 不接收 protobuf 类型。
- `FFI-002`：Swift host 不接收 tonic channel。
- `FFI-003`：Swift host 不接收 sqlx 类型。
- `FFI-004`：释放后的 handle 调用必须返回明确错误。
- `FFI-005`：空指针、非法 UTF-8 和超长消息必须返回明确错误。
- `FFI-006`：panic 不得跨 C ABI。
- `FFI-007`：`unsafe` 只允许出现在 FFI 适配层。

## 10. 兼容

- Package major version 变化表示 breaking change。
- 字段编号不得复用。
- 删除字段时使用 `reserved` 标记编号和名称。
- 新字段必须可被旧客户端忽略。
- Enum 新值必须保持 zero 值语义。
- 生成代码必须可重现。
- CI 必须执行 `buf lint` 和 breaking-change 检查。

## 11. 关联

- [KS-DOMAIN](../specs/domain.md)
- [KS-ARCH](../specs/architecture.md)
- [KS-OPS](../specs/operations.md)
- [ADR-0005](../adr/0005-revisioned-snapshot-outbox.md)
- [ADR-0006](../adr/0006-grpc-protobuf-ffi.md)
