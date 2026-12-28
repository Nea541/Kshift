---
slug: /specs/architecture
title: KS-ARCH Kshift 架构与同步规范
type: standard
status: active
updated: "2026-12-25"
owner: "@wyz541"
keywords:
  - 架构
  - FFI
  - 同步
  - 缓存
  - protobuf
  - Markdown
  - 文件镜像
  - 文档
description: 定义 Kshift 的运行时边界、Rust workspace、本地优先个人加密存储、服务端权威团队 Markdown 文档与本地镜像、快照、outbox、缓存、协议和数据库架构规则。
---

# KS-ARCH Kshift 架构与同步规范

> 结论：所有 UI host 只通过 `kshift-ffi` 调用 Rust client。团队 Workspace 的 Task / Note 以 Core / Server 为唯一权威，个人游客文档由本地加密 store 权威保存并通过 `kshift.sync.v1` 可选同步；本地 Markdown 文件只是受控镜像。CLI、MCP 等非 UI 外壳通过共享 client 调用唯一的 Core Runtime。Core API 是 server 内 shell 无关应用服务边界，拥有业务用例编排；server 负责协议、事务、持久化适配和唯一的 GitHub 出站集成。Rust client 和 server 保留 `kshift.v1` 团队协议，并新增 `kshift.sync.v1` 本地同步合同。统一 capability catalog 是跨适配器能力语义和暴露矩阵的 canonical manifest；protobuf 仍是 wire schema authority。

## 1. 适用范围

本 Spec 约束运行时边界、Rust crate 责任、本地优先存储、协议传输、数据库访问边界、快照、事件流、缓存和兼容性。

GitHub 认证、事实源、同步和权限语义见 [KS-INT](integration.md)。安全边界、部署和容量限制见 [KS-OPS](operations.md)。Release JSON Schema 兼容规则见 [KS-RELEASE](release.md)。

## 2. 调用链

下图是首版唯一允许的调用链。

```mermaid
flowchart LR
  UI["macOS / iOS SwiftUI UI Host"] -->|"C ABI"| FFI["kshift-ffi"]
  WIN["Windows gpui UI Host"] -->|"rlib"| FFI
  FFI --> CL["kshift-client"]
  CL -->|"gRPC / HTTP2 + TLS"| SV["kshift-server"]
  SV -->|"sqlx transaction"| DB[("PostgreSQL 18")]
  DB -->|"change_event"| SV
  SV -->|"snapshot / stream"| CL
  SV -->|"outbound HTTPS"| GH["GitHub API"]
```

- `ARC-001`：所有 UI host 只调用 `kshift-ffi`。
- `ARC-002`：UI host 禁止直接调用 HTTP。
- `ARC-003`：UI host 禁止连接 PostgreSQL。
- `ARC-004`：PostgreSQL 凭据只存在服务端配置。
- `ARC-005`：Rust client 和 Rust server 共用 protobuf 合同。
- `ARC-006`：Rust 是业务规则、校验和持久化的唯一 owner。
- `ARC-007`：UI host 只拥有渲染、输入、焦点、无障碍、动画和临时 UI 状态。
- `ARC-008`：Windows host 以 rlib 方式依赖 `kshift-ffi`。它禁止直接依赖 `kshift-client`、`tonic`、`sqlx` 或数据库类型。

### 2.1 Core API 与多端外壳

```mermaid
flowchart LR
  SW["macOS / iOS SwiftUI"] -->|"C ABI"| FFI["kshift-ffi"]
  WIN["Windows gpui"] -->|"rlib"| FFI
  CLI["CLI / MCP adapter"] -->|"shared client"| CL["kshift-client"]
  FFI --> CL
  CL -->|"gRPC / TLS"| GRPC["kshift-server gRPC adapter"]
  GRPC --> CORE["Core API"]
  CORE --> REPO["PostgreSQL adapter / transaction / outbox"]
  REPO --> DB[("PostgreSQL 18")]
```

- `ARC-009`：Core API 是 shell 无关的应用服务层，拥有用例编排、权限上下文、幂等、事务边界、冲突处理、状态推进和领域结果。
- `ARC-010`：领域不变量属于 `kshift-domain`。Core API 不得暴露 protobuf、JSON-RPC、MCP 消息、SQLx 类型、数据库连接或 UI 类型。
- `ARC-011`：首版只有一个权威 Core Runtime。CLI 和 MCP 必须通过共享 client 调用 Core Runtime，不得直接连接 PostgreSQL，也不得在每个外壳内嵌第二套业务内核。
- `ARC-012`：gRPC、FFI、CLI 和 MCP 都是适配器。适配器只负责输入转换、上下文构造、输出裁剪和错误呈现，不得复制业务校验或状态机。
- `ARC-013`：所有适配器必须保留 command/request ID、trace ID、deadline、取消信号、项目 revision 和实体版本，并返回结构化业务错误及恢复线索。
- `ARC-014`：跨适配器验收必须覆盖成功、幂等重放、revision 冲突、实体冲突、权限拒绝、取消和错误映射；同一语义不得因入口不同而改变。
- `ARC-015`：Core API 先作为 `kshift-server` 内的 shell 无关应用服务模块；是否需要独立 crate 由后续评审决定。现有 `kshift-core` 继续承载 R3 共享投影和内存参考 store，不得成为生产写入路径，也不得被提升为第二套业务内核。
- `ARC-016`：MCP 不得持有 GUI 凭据、automation workload 凭据或业务提交权限，也不得通过读工具产生业务写入。MCP 只可经共享 client 获取只读预览，并为 Core 正向 allowlist 中的低风险 Workflow Transition 生成无授权效力的命令草稿；草稿 ID、普通 bearer、客户端自报 actor/role/DRI/confirmed 或模板审批证据均不构成提交授权。Merge、发布、归档、Project Status 写入、高风险审批、Baseline/平台变更和仓库绑定继续排除。现有 S3 P-256 enrollment/challenge RPC 保留 `kshift.v1` wire 兼容和原合同语义，但 [#310](https://github.com/wyz541/Kshift/issues/310) 已取消其作为生产低风险边运行时真人确认入口；该路径不得被改义为默认通过或自动化授权，旧 Execute 也不得成为旁路。生产自动化只可按 `ARC-023` 的独立 workload principal/policy 启用；仓库绑定继续遵循 GUI-only `ARC-022`。
- `ARC-022`：#304 的仓库绑定仅在独立授权的 macOS 操作者会话开放；Core 复用导入来源和只读提供方授权，以明确确认的版本化预览完成本地注册及审计。不向 MCP、Agent 或 CLI 登记入口，不影响 S3。 既有 v1 工作流不等于 GUI-bound：凭 Core 回执判定，允许在原实例上显式绑定，不覆盖历史。过期 ACK 只能在验证原会话和签名后对账；无提交须持久封存原命令后才能解除本地待定。
- `ARC-023`：生产 Workflow Automation Authorization 使用独立 `workflow_automation_principal` 和默认关闭、创建后 sticky 的 `workflow_automation_policy`，不复用人类 Workflow Owner、DRI、普通用户 bearer、S3 challenge 或 GUI 会话。Runbook 明确要求的非交互 `kshift-workflow-automation` workload executor 通过 TLS gRPC 调用独立 `WorkflowAutomationService` 的 additive `PrepareAutomatedWorkflowTransition`、`ExecuteAutomatedWorkflowTransition` 和 `RecoverAutomatedWorkflowTransition`；该 service 不加入交互式 `WorkflowService`，服务端只从认证上下文取得 principal，客户端不得提交 actor、role、DRI、confirmed、policy mode 或授权结果。受信 launcher 从 root-owned、精确 `0600` 的 executor credential 文件读取 bearer，凭据父目录必须 root-owned、精确 `0700` 且无额外 ACL；launcher 以隔离 Python `-I` 启动，核验 launcher、ACL helper、可信目录和 executor 的 owner/mode/ACL，拒绝 SUID/SGID，Linux 上拒绝 file capabilities、设置并验证 `NoNewPrivileges`，优先用 `setresgid/setresuid` 清空 saved IDs；在权限降级后通过继承 FD（`KSHIFT_AUTOMATION_TOKEN_FD`）交给 executor，executor 不直接打开文件并独立验证非 root 身份、空 supplementary groups 和 `NoNewPrivs`。Linux 自动化环境文件由 root 持有、精确 `0600`，无 symlink/ACL，只允许 HTTPS endpoint、绝对 CA 路径和可选 TLS domain，且不得通过 systemd `EnvironmentFile=` 在 launcher 校验前注入。server automation mapping 文件由服务用户持有、精确 `0600`，只保存 bearer 的 SHA-256 到 principal 映射。同一 principal 还必须被项目 policy 显式授权。MCP、UI 和普通 CLI 均不得调用 execute；MCP 最多生成 draft/read 结果，非交互 workload executor 不是交互式 CLI。Policy 由部署/IaC 或独立控制面管理，模式为 `observe`、`enforce`、`suspended`；无 policy 表示未启用，policy 行创建后不得回落 legacy Execute 或旧 S3 manual commit。首个且唯一的代码级 allowlist 是 revision 0、RequirementsIntake、`NotStarted → InProgress`、Start、同一 attempt、无 guard/rollback/unlock successor、无链式 Transition、唯一 Discussion writeback，并要求 binding/来源可见、未截断、fresh。Observe 只返回 Core 重算的计划且不写业务状态或持久 intent；Enforce 可持久化带 TTL 的 intent 并受项目级执行次数、频率、并发 intent、binding 范围和有效期限制；Suspended/过期拒绝 prepare/execute，并使 pending intent 与旧 epoch 失效，但原 principal/command 仍可查询既有 receipt 或建立 recovery observation。收敛后的 Recover 是 write：首次无 intent Recover 必须在同一 command advisory lock 内持久化服务端 first-seen/TTL observation，返回 PENDING；重复 Recover 返回同一 observation，只有 server first-seen+TTL 到期后才可在 workflow lock 内幂等封存同一 terminal tombstone。Exact retry 使用同一 `(project, workflow, client_id, command_id)` 和同一规范化 command，`intent_id` 属于命令内容；同键异内容拒绝。ACK 丢失只允许 Recover 原 command，不得换 command ID 或盲重发；迟到 Prepare/Execute 遇到 PENDING observation 或已封存 key 必须拒绝；provider writeback `Unknown` 与提交 ACK `Unknown` 分离。Automation workflow role 只是 evaluator overlay，不得进入 `WorkflowDri`/矩阵 DRI；event、receipt、observation、tombstone 和 recent-history projection 必须用 `authorization_basis` 与 automation attribution 区分 human DRI 和 automation principal/policy/epoch/role/bot。GitHub bot 写回使用独立、最小权限、可撤销的 App/service principal，并在发送前重验 policy epoch、principal、binding/allowlist、installation、来源版本和 freshness；审计同时记录 automation requester 与 bot author，不保存 secret。固定锁序与 #304/sync 实际实现一致：command advisory lock → policy → principal → operator/session → GitHub sync-state → connection → repository → project binding → Discussion/source → workflow_instance → intent/receipt/outbox；任何 suspend/revoke/epoch 变化均使尚未提交的旧 intent 失效，已提交 receipt 和审计只读保留。Merge、发布、归档、Project Status、高风险审批、人工 DRI attestation、Baseline、平台范围、仓库绑定、ACL、破坏性 provider 操作、未知 edge/effect 继续禁止自动化；扩大 allowlist 必须新增 Research 和 Active Spec 变更。
- `ARC-017`：MCP 默认输出必须是紧凑摘要或分页结果，不得返回完整 project snapshot。列表、搜索和导图节点必须有明确上限。
- `ARC-024`：统一交付流水线使用独立、只读的 `DeliveryPipelineService`，从已授权 GitHub 事实读取并输出 `DeliveryPipelineSnapshot`。该 service 不得复用写型 Workflow Transition，也不得向 GitHub、workflow、规则或模板写入；Core 是唯一求值器。
- `ARC-025`：同一 `DeliveryPipelineSnapshot` 必须绑定 `facts_revision`、包含 11 Stage、15 Node、43 Rule 与显式 Transition 图的 template pin、ruleset pin、`result_version` 和 `result_sha256`。共享 client、FFI、MCP 与 UI 只能投影该对象；任何层都不得复制状态机规则、按 ordinal 自造 Transition、重新聚合 severity 或把 unknown/stale 改为 PASS。
- `ARC-026`：统一流水线的 capability 必须是只读；MCP exposure active、CLI 可按现有 catalog 为 not_applicable、UI 为 active/derived。所有 write/destructive exposure 必须 forbidden。实现后须更新 catalog、FFI symbol、MCP tool 和 reverse coverage，未实现前不得声明 active。

### 2.2 GitHub 外部适配器

- `ARC-018`：GitHub API 调用和 GitHub 凭据只能存在于 `kshift-server` 的 outbound integration adapter。该 adapter 必须通过 Core API 执行授权、同步写入和审计；UI host 只消费 `kshift-ffi` projection，不得直接持有 GitHub client。
- `ARC-019`：共享 Work Item 层级、关系校验、筛选、分组和派生统计必须放在 `KshiftPresentation` 的纯投影层；UI 视图只负责渲染、焦点和临时状态，不得各自实现父子或依赖状态机。
- `ARC-020`：外部 GitHub Work Item 只能通过已授权的 bounded projection 注入 UI；UI 不得直接调用 GitHub，不得为 provider 同步、权限或 freshness 另建客户端状态机。

- `ARC-021`：GitHub 导入、Repository 候选、binding 复用、sync status 和 reconcile 必须通过 `GitHubService` typed RPC 与 `kshift-ffi` JSON adapter 暴露。它们不得强制塞入本地 task `CommandEnvelope`，但必须继续经过 server 鉴权、project authorization、事务、幂等、deadline、取消和审计。

### 2.3 Workspace 隔离架构

- `ARC-027`：团队与云端个人 Workspace 是服务端持久化的租户边界。PostgreSQL 必须维护 `workspace`、`workspace_member`、`workspace_audit_log` 和 `workspace_command_result`，并给 `project` 增加非空 `workspace_id`；所有 project-scoped 业务表继续通过 `project_id` 归属 Workspace。游客本地 Workspace 由本地加密 store 权威保存，登录后只绑定该用户唯一 personal Workspace；Domain/Core/Server 是服务端 Workspace 角色、成员与归属的唯一权威，客户端和 FFI 不得推断或补全服务端权限。
- `ARC-028`：所有 project-scoped RPC 必须先由服务端以 `project_id` 解析 `project.workspace_id`，再验证 active `app_user`、active Workspace 成员身份与 active ProjectMember 角色；ProjectSnapshot 的 people 投影必须在服务端显式连接 active `workspace_member`、active `project_member` 与 `app_user`，不得由任务负责人、全局用户表或客户端 Demo 数据推断。Workspace Owner/Admin 未加入 Project 时只能访问项目元数据和成员配置，不能读取 Task、Audit、附件或 GitHub 派生数据。跨 Workspace 请求必须返回 `PERMISSION_DENIED`，不能通过 `NOT_FOUND` 区分存在性。旧客户端 `ListProjects` 省略 `workspace_id` 时只返回调用者 ProjectMember 可访问项目；提供 `workspace_id` 时严格按 Workspace 过滤。
- `ARC-029`：Workspace 写入通过 `ExecuteWorkspaceCommand` 进入 Core Runtime；每条命令必须使用 `(client_id, command_id)` 幂等键、规范化请求摘要和 `expected_workspace_version` 乐观并发，并在同一事务写入 Workspace 变更、版本递增、审计和命令结果。首次提交与成功重放返回同一结果；版本过期按冲突返回；最后 Owner 保护、成员移除活跃任务指派保护和角色约束必须在事务内再次校验。PostgreSQL 约束/触发器必须同时拒绝个人 Workspace 非 Owner 成员、非 Workspace 成员的 ProjectMember 与 Guest Project Admin；真实 PostgreSQL 集成测试必须覆盖通过服务端持久化以及直接 SQL 绕过失败。服务端有责任为缺失个人 Workspace 的 active 用户创建默认个人 Workspace，且该操作幂等。
- `ARC-030`：Workspace 数据迁移必须是显式 migration、可审计、非破坏并经过 populated-database 测试：创建每个 active 用户的个人 Workspace 与迁移团队 Workspace，回填全部 `project.workspace_id`，按 `FR-WS-012` 映射成员角色，并保持既有 project ID、revision、Task、Audit、GitHub binding 不变。迁移不得在 server 启动时自动执行；失败必须回滚整个 migration；生产降级必须有迁移前备份。
- `ARC-031`：客户端缓存必须按 `workspace_id + project_id` 隔离；Workspace 切换、Workspace 角色变化、成员移除、权限拒绝或 Workspace 不可访问时，必须立即隐藏并清除旧 Workspace 的 snapshot/任务投影，取消旧订阅/流，重新请求目标 Workspace 的项目列表和快照。不得跨 Workspace 复用同一 `AppModel`、snapshot、项目 Tab 数据或缓存条目。
- `ARC-032`：`kshift.v1` 只做 additive 兼容扩展：`Project` 增加 `workspace_id`（field 7），`ListProjectsRequest` 增加 optional `workspace_id`（field 1），`ListProjectsResponse` 增加 repeated `ProjectAccess access`（field 2），`CreateProjectCommand` 增加 optional `workspace_id`（field 3），`ErrorDetail` 增加 optional `workspace_id`（field 9）与 `current_workspace_version`（field 10），新增 Workspace 消息、枚举与 RPC；所有既有字段编号、消息类型和旧客户端请求保持可解释。`ListProjectsRequest.workspace_id` 省略的兼容语义固定为所有 active ProjectMember 项目，不得改为仅个人 Workspace。Workspace additive 扩展不提升现有 snapshot/event `SCHEMA_VERSION`（当前 3），以免旧客户端严格版本检查失败；任何不兼容提升必须走独立 Decision。
- `ARC-033`：新增 Workspace capabilities 必须按统一目录登记，至少包含 `workspace.list`、`workspace.snapshot`、`workspace.member_candidates.search`、`workspace.create`、`workspace.update`、`workspace.member.upsert`、`workspace.member.remove`、`workspace.invite_link.create`、`workspace.invite_link.list`、`workspace.invite_link.revoke`、`workspace.invite_link.accept`、`workspace.projects.list`、`workspace.project.create`；保留既有 `project.list`、`project.create`、`project.snapshot`、`project.member.add` 的 ID 作为旧客户端兼容入口，并更新其描述、adapter schema 与测试。`project.list` 与 `project.create` 的 adapter schema 追加 optional `workspace_id`；`project.member.add` 不改变请求形状，但目标用户必须是项目所属 Workspace 的 active 成员且 Guest 不得获得 Project Admin。Capability catalog、schema、CLI dispatch、MCP read-only tools、FFI JSON/symbols、reverse coverage 与 UI mapping 必须一致；所有 Workspace 写入对 MCP exposure 为 `forbidden`；若首期暴露交互式 CLI 写命令，必须显式确认；候选用户搜索必须有界（默认/最大 50）。不得在任何 adapter 中复制 Workspace 角色裁决。
- `ARC-034`：GitHub binding、connection、repository allowlist 与 automation policy 仍以 Project 为归属，但必须继承 Project 的 Workspace 边界；Workspace 成员移除或角色/项目成员变化导致失去 Project 权限时，必须立即失效该用户的 GitHub 权限缓存、取消相关订阅并隐藏 GitHub 派生 projection。服务端不得扫描/返回其他 Workspace 的 Repository、Issue、Discussion、PR 或 Workflow 对象。
- `ARC-035`：Workspace 查询与授权路径必须有 `project(workspace_id)`、`workspace_member(user_id, workspace_id)`、`workspace_member(workspace_id, user_id)` 等索引与有界查询；`ListWorkspaces`、`GetWorkspaceSnapshot` 和项目列表不得产生无界成员/项目加载或 N+1 查询。Workspace 成员变更是低频管理操作，不得阻塞普通 project revision 写路径。
- `ARC-036`：团队 Workspace 邀请链接必须以独立 `workspace_invite_link` 记录持久化；数据库只存 CSPRNG token 的 SHA-256 摘要，不存原始 token。邀请创建/列表/撤销/接受必须经服务端 Workspace 鉴权与事务：固定 7 天过期、单次接受、角色矩阵、最后 Owner 与版本规则在事务内复核，接受成功同事务写 `workspace_member`、Workspace 版本与脱敏审计。客户端、FFI、MCP 与日志不得生成 token、推断权限或暴露目录搜索；旧 `workspace.member.upsert` 仅保留兼容。
- `ARC-037`：Sign in with Apple 是唯一生产级交互式身份 provider；服务端以 `app_identity` 保存 `(provider, subject)` 到 `app_user` 的唯一关联，并用 Apple JWKS/issuer/audience/nonce/expiry 验证 native identity token。macOS/iOS 通过 AuthenticationServices 原生授权；Apple token、authorization code、nonce 与 session token 只经 TLS 传给服务端，不入日志/URL/本地明文；Private Relay 合法且禁止邮箱自动合并。身份/会话由服务端权威，`#601` 的同步与设备密钥复用该基础，不建立第二套账号主体。

### 2.4 任务时间块架构

- `ARC-TB-001`：Task 时间块是 `kshift.v1` additive 扩展：新增 `TaskTimeBlock { start_minute, duration_minutes }` 与 `TaskTimeBlockPatch`；`Task`、`TaskDraft`、`TaskPatch` 使用新字段编号，不改变既有字段或自然日期语义。旧 protobuf/JSON 客户端必须忽略新字段，旧快照解码为无时间块。
- `ARC-TB-002`：PostgreSQL `kshift.task` 增加可空的 `time_block_start_minute` 与 `time_block_duration_minutes` 列；两列必须同时为空或同时满足 `FR-TB-003`。迁移只新增列/约束，不回填、不改变既有日期、版本、审计或 revision。
- `ARC-TB-003`：团队时间块写入必须经 Core/Server typed command 与现有事务、幂等、版本冲突、审计和授权路径；个人游客写入经过本地原子事务、加密 store、outbox 和可选同步。团队 snapshot/event 与 FFI JSON、CLI/MCP read 投影、Swift client、Windows model 只能消费同一权威值，个人游客 UI 只消费本地 store 投影，不得保存第二套隐藏事实。
- `ARC-TB-004`：时间块 additive 扩展不提升 snapshot/event `SCHEMA_VERSION`（当前 3）；`kshift-contract`、`kshift-ffi`、`kshift-windows` 与 Swift `TaskItem` 必须对缺失字段使用无时间块默认解码，并在 CI 中验证旧 JSON 兼容。


### 2.4.1 任务提醒架构

- `ARC-RM-001`：Task 提醒是 `kshift.v1` additive 扩展：`Task` 增加 optional `reminder_minutes_before`（field 20），`TaskDraft` 增加 optional 同名字段（field 13），`TaskSummary` 增加 optional 同名字段（field 13）；`TaskPatch` 增加 `TaskReminderPatch`（field 13，oneof clear/minutes_before）。旧 protobuf/JSON 客户端忽略新字段，旧快照解码为不提醒，不提升 snapshot/event `SCHEMA_VERSION`。
- `ARC-RM-002`：PostgreSQL `kshift.task` 增加可空 `reminder_minutes_before smallint` 与 CHECK（`0...10080` 且 `% 5 = 0`）；迁移只新增可空列与约束，不回填、不改变既有日期、版本、审计或 revision。
- `ARC-RM-003`：提醒写入必须经 Core / Server typed command 与现有事务、幂等、版本冲突、授权和审计路径；client、FFI JSON、CLI/MCP 读取投影、Swift 与 Windows 模型只消费同一权威值；本地通知不得成为第二业务事实。

### 2.4.2 任务循环与路程时间架构

- `ARC-RPT-001`：循环与路程时间是 `kshift.v1` additive 扩展：`Task` 增加 optional `repeat_rule`（field 21）与 `travel_minutes_before`（field 22），`TaskDraft` 使用 field 14/15，`TaskSummary` 使用 field 14/15；`TaskPatch` 增加 `TaskRepeatRulePatch`（field 14）与 `TaskTravelTimePatch`（field 15）。`repeat_rule` 为稳定字符串，允许预设 `daily/weekly/monthly/yearly` 与自定义 `every:N:(day|week|month|year)`（N 2–99），N=1 规范化为预设；旧 protobuf/JSON 客户端忽略新值并保持 additive，不提升 snapshot/event `SCHEMA_VERSION`。
- `ARC-RPT-002`：PostgreSQL `kshift.task` 使用可空 `repeat_rule text` 与 `travel_minutes_before smallint`；`0023` 建立字段与路程约束，`0024` 将循环 CHECK 扩展为预设与自定义规范值，同时保留路程 `5...1440` 且 `% 5 = 0`。迁移只调整可空列、约束与既有值兼容，不回填、不改变既有日期、版本、审计或 revision。
- `ARC-RPT-003`：循环完成生成下一实例必须与源任务状态更新处于同一事务、权限、版本冲突、幂等和事件路径；源任务 `TaskUpdated` 与下一实例 `TaskCreated` 必须在同一 change event 中传播，稳定下一实例身份用于防止重试/重开完成造成重复。
- `ARC-RPT-004`：循环与路程时间必须随 Core API、gRPC、client、FFI JSON、CLI/MCP 读取投影、Swift 模型与 Windows model 一致传播；R3 plan 事务更新既有任务时必须保留这两个字段，不得静默清空。
- `ARC-RPT-005`：Travel Time 日历表现是只读派生投影：日历视图模型从权威 `time_block + travel_minutes_before` 计算前置行程块，不改写权威字段；行程块必须与事件共用 lane、在跨午夜时截断到 00:00、保留可访问摘要，并在月/列表/全天投影提供紧凑行程徽标。

### 2.5 文件化 Markdown 文档与本地镜像

- `ARC-DOC-001`：团队 Workspace 的 Task / Note 文档身份、相对路径、Markdown 正文、元数据、版本与审计以 PostgreSQL 与 Core API 为唯一权威；个人游客文档以本地加密 store 为权威，登录同步后由 `kshift.sync.v1` 加密镜像。本地 `.md` 文件和 SwiftUI / Windows 临时状态不得成为第二业务事实。
- `ARC-DOC-002`：团队文档合同是 `kshift.v1` additive 扩展：既有 Task 字段、编号与自然日期语义保持不变；Task 补充文档路径 / frontmatter 投影，Note 使用新的文档消息与 typed command。个人游客文档沿用同一语义，通过本地加密 store 与 `kshift.sync.v1` envelope 保存。旧快照和旧客户端缺失字段时必须兼容解码，文档扩展不提升 snapshot / event `SCHEMA_VERSION`（当前 3）。
- `ARC-DOC-003`：团队路径的 Core API 必须在同一事务中校验文档类型、稳定 ID、标题、相对 `.md` 路径唯一性、Markdown 正文与元数据，并原子提交文档写入、审计、命令结果、project revision 和 outbox；个人游客路径的本地 store 必须在同一 SQLite 事务中完成等价校验、revision、密文与 outbox。重命名 / 移动只改变路径，不改变 `document_id`。
- `ARC-DOC-004`：本地 Markdown 镜像按 `workspace_id` 与 actor 隔离根目录，只从权威来源物化：团队来源为 snapshot / event，个人游客来源为本地加密 store，已登录个人空间可来自解密后的 sync 投影。正文与 frontmatter 写入使用临时文件与原子替换；团队删除只能在服务端确认后执行，个人删除只能在本地事务或 sync 确认后执行，且不得把 token、密钥或未授权元数据写入文件。
- `ARC-DOC-005`：外部 Markdown 修改只能经显式导入流程解析、校验、展示差异并通过 typed command 写回；个人游客可写回本地事务与 outbox，团队必须写回 Core / Server。禁止目录监听自动静默写回；冲突必须使用实体版本检出，保留本地未提交内容并提供恢复 / 导出，不得覆盖权威数据。
- `ARC-DOC-006`：Workspace 切换、退出登录、成员移除、角色变化或 Project 权限撤销时，客户端必须立即隐藏并清除该上下文的镜像访问范围与内存状态；个人游客本地加密 store 按 Local-First Sync Contract 保留或隔离，本地文件启用平台文件保护，禁止跨 Workspace / actor 读取。
- `ARC-DOC-007`：团队 Workspace 的待办、日历、笔记、搜索、CLI 与 MCP 查询服务端权威索引 / 投影；个人游客查询本地加密 store 的解密内存投影，登录同步后查询经过 envelope 校验的本地投影，均不得从本地 Markdown 镜像反推业务结果。frontmatter 只是权威字段的确定性投影，任何适配器不得独立编辑保留键。
- `ARC-DOC-008`：镜像引擎必须提供确定性 manifest 与失败恢复合同，覆盖创建、重命名 / 移动、删除、导入 / 导出、冲突、权限拒绝与原子替换；迁移与回滚必须 additive，禁止以镜像同步为由破坏既有 Task 数据或自动删除用户文件。

### 2.6 本地优先加密存储与同步架构

- `ARC-LFS-001`：实现阶段新增独立本地存储模块（首选 `kshift-local-store` crate），拥有本地 SQLite schema、AES-256-GCM 记录加密、事务、索引缓存、outbox、conflict record 和本地 migration；`kshift-ffi` 只暴露 typed opaque handle / JSON projection，UI host 不得直接打开数据库、读取密文或持有原始密钥。
- `ARC-LFS-002`：本地 store 使用 SQLite WAL + foreign keys，按 [Local-First Sync Contract](../contracts/local-first-sync-v1.md) 第 4 节保存结构字段与密文。标题、Markdown、标签、负责人和其他用户内容不得以明文进入 SQLite 列、FTS、日志、临时文件或导出；路径等结构元数据按合同最小化保存。
- `ARC-LFS-003`：本地文档写入、本地 revision、加密 envelope 和 outbox mutation 必须在同一 SQLite 事务中提交。同步器只能在该事务提交后读取 outbox；`inflight` 恢复重试保留原设备序号与 payload digest，服务端以 `(vault_id, device_id, device_sequence)` 幂等去重。
- `ARC-LFS-004`：本地 256-bit device key 只由平台安全存储提供：Apple Keychain（ThisDeviceOnly、禁止 iCloud 同步）或 Windows DPAPI / Credential Manager。key 缺失、损坏或跨设备不可解密时 fail closed；禁止纯内存 fallback、自动新建空 store 覆盖旧数据或明文降级。
- `ARC-LFS-005`：本地 key、云端 vault key、access token、refresh token 和明文载荷不得穿过普通 FFI JSON 字段或崩溃附件的持久化路径；平台 bridge 仅向 Rust 内核交接内存中的密钥材料，使用后清零，SwiftUI / gpui 只接收状态、错误码和已授权文档投影。
- `ARC-LFS-006`：云同步使用独立 additive package `kshift.sync.v1` 与 `KshiftSyncService`，不修改既有 `kshift.v1` package、字段编号和团队 RPC 语义。旧服务端缺少 sync capability 时客户端保持 `local_only` 并明确提示，不得删除或隔离本地数据。
- `ARC-LFS-007`：个人云端 vault 以 opaque encrypted entity 保存同步载荷；服务端只存 vault/device/key epoch/entity/nonce/ciphertext/receipt 元数据，并通过 KMS 包装 vault data key。普通 DB、对象存储、备份、搜索和审计不读写明文正文；服务端不得把 `kshift.sync.v1` 密文投影成团队 `kshift.v1` Task / Note。
- `ARC-LFS-008`：同步器以 cursor 增量 Pull、batch Push 和有界重试运行，全部状态变更与本地 outbox / cursor / cloud version 原子落盘。`snapshot_required`、cursor 过期、key epoch 变化或 schema 升级必须进入 staging snapshot 合并；禁止用空 snapshot 清空未同步本地数据。
- `ARC-LFS-009`：冲突检测与三路合并由 Rust 内核在解密后执行：互不重叠字段确定性合并；Markdown、数组或 delete/update 竞争写 ConflictRecord 并保留双方密文。服务端只做 `base_cloud_version` CAS 和 opaque 存储，不得用机器时钟或 HLC 静默覆盖内容。
- `ARC-LFS-010`：本地 schema migration、vault key epoch 轮换和设备撤销必须事务化并可恢复。遇到高于当前二进制支持的 schema、缺失 KMS key、Keychain/DPAPI 拒绝或 migration 校验失败时必须 fail closed，保留原文件并给出可恢复错误。
- `ARC-LFS-011`：日志、遥测、错误和诊断只包含随机 ID、状态码、耗时、大小与版本；禁止日志输出标题、正文、标签、token、密钥、nonce、AAD、密文或完整 RPC payload。脱敏规则必须有自动化负向测试。
- `ARC-LFS-012`：团队 Workspace 的在线写入、snapshot/event stream、R3、GitHub、成员和权限路径保持既有 `kshift.v1` 架构；个人同步 vault 与团队数据不得共享授权缓存或业务表投影。
- `ARC-LFS-013`：本地查询、日历投影、待办筛选与搜索必须从解密后的内存投影或加密存储的可验证索引生成；变更文档、Workspace、schema 或 sync cursor 时必须确定性失效缓存，禁止用旧投影冒充最新 revision。

## 3. Rust workspace

| Crate | 责任 | 禁止事项 |
| --- | --- | --- |
| `kshift-domain` | entity、command、业务不变量和纯 Rust 类型 | 不执行 I/O |
| `kshift-core` | R3 计划深度类型、共享投影和内存参考 store | 不包含协议、UI、SQLx 或生产数据库连接；不得成为第二写入路径 |
| `kshift-contract` | protobuf、error、snapshot、event 和 schema version | 不包含 UI 类型或业务编排 |
| `kshift-client` | TLS、认证、deadline、取消、重试、revision 和缓存 | 不持有数据库凭据或业务规则 |
| `kshift-cli` | catalog-driven typed dispatch、CLI 输入/输出和稳定退出码 | 不直接调用 tonic、SQLx、server 或数据库；不复制业务规则 |
| `kshift-mcp` | 只读 MCP stdio adapter | 不注册写工具；不复制共享投影 |
| `kshift-server` | 托管唯一 Core Runtime；gRPC、鉴权、PostgreSQL repository、事务、审计和 outbox 适配 | 不包含 UI 状态或第二套业务规则 |
| `kshift-ffi` | C ABI、opaque handle、bounded buffer 和错误映射；同时提供 rlib 供 Windows host 使用 | 不承载产品页面 |
| migrations | `sqlx` migration 和 digest | 不在 server 启动时自动执行 |

- `ARC-101`：crate 只依赖更内层模块。
- `ARC-102`：`unsafe` 只允许出现在 `kshift-ffi` 的 FFI 适配层。
- `ARC-103`：FFI 必须捕获 panic。panic 不得跨 C ABI。
- `ARC-104`：UI host 不接收 protobuf、tonic、sqlx 或数据库类型。
- `ARC-105`：Core API 的输出必须包含最新 revision、变更摘要和结构化错误；适配器不得从数据库或缓存自行重建业务结果。

## 4. 服务与数据库边界

| 项目 | 首版决策 |
| --- | --- |
| PostgreSQL | 18.x 最新可用 minor |
| 数据库监听 | loopback 或 Unix socket |
| Server 监听 | 内网接口 |
| 连接池 | 最少 4、最多 20 |
| 获取连接超时 | 5 秒 |
| 默认隔离级别 | `READ COMMITTED` |
| 跨行不变量 | `SERIALIZABLE` |
| 绝对时间 | UTC `TIMESTAMPTZ` |
| 自然日期 | `DATE`，按项目 IANA 时区解释 |
| 密码来源 | Keychain 或 `launchd` 受限环境变量 |

- `ARC-201`：数据库角色必须使用最小权限。
- `ARC-202`：`kshift_owner` 持有 schema 和 migration。
- `ARC-203`：`kshift_app` 只持有运行时 DML 权限。
- `ARC-204`：`kshift_backup` 只持有备份所需读取权限。
- `ARC-205`：运行角色不得是数据库超级用户。
- `ARC-206`：PostgreSQL 19 必须完成兼容性评审并更新 Active Spec 后才能启用。

## 5. 写入和事件流

下图展示一次成功写入的原子边界。

```mermaid
sequenceDiagram
  participant UI as SwiftUI UI
  participant CL as Rust client
  participant SV as Rust server
  participant DB as PostgreSQL 18
  UI->>CL: Execute typed command
  CL->>SV: ExecuteCommand
  SV->>DB: BEGIN / lock / version check
  DB-->>SV: Current entity version
  SV->>DB: Write data / audit / outbox / revision
  DB-->>SV: COMMIT
  SV-->>CL: Result + revision + event
  CL-->>UI: Immutable state update
```

- `SYNC-001`：每个成功写事务只生成一个 `change_event`。
- `SYNC-002`：业务数据、审计、命令结果、项目 revision 和 outbox 必须原子提交。
- `SYNC-003`：`change_event` 唯一约束必须为 `(project_id, revision)`。
- `SYNC-004`：事件 payload 必须使用版本化 protobuf。
- `SYNC-005`：`pg_notify` 只携带 `project_id`，并只用于唤醒分发。
- `SYNC-006`：Outbox 是事件事实源，`LISTEN/NOTIFY` 不是。
- `SYNC-007`：分发器必须按 revision 顺序读取事件。
- `SYNC-008`：`WatchProjectChanges(since_revision)` 必须回放缺失事件。
- `SYNC-009`：revision 不连续时必须返回 `ResetRequired`。
- `SYNC-010`：Outbox 保留 7 天。旧客户端必须重新获取 snapshot。
- `SYNC-011`：事件流每 15 秒发送 heartbeat。
- `SYNC-012`：重连使用带 jitter 的指数退避。初始 500 ms，上限 30 秒。
- `SYNC-013`：慢消费者超过有界 channel 时必须断开，并要求重新 snapshot。
- `SYNC-014`：R3 snapshot、command 和 report 使用专用 typed RPC；Swift host 只读取 FFI JSON projection。
- `SYNC-015`：R3 plan snapshot revision 必须等于项目 revision；不一致时拒绝 R3 写入。
- `SYNC-016`：普通任务命令与 R3 命令必须由唯一 Core Runtime 协调同一权威提交。两入口交替写入时，共享任务的 ID、起止日期、状态和实体版本必须在同一已提交项目 revision 下从两种读投影一致可见；各投影可有专属字段，但不得维护第二套任务事实。业务变更、改期历史（若有）与 `SYNC-001` / `SYNC-002` 的审计、幂等结果和 outbox 不得分开提交；不得只推进 revision 再异步补内容。服务端必须在同一权威提交内记录幂等键与 actor、project 及规范化命令内容的绑定；跨入口的重试与键冲突按[协议幂等规则](../contracts/protocol-v0.1.md#42-幂等)处理。
- `SYNC-017`：v0.3.0 发布必须在真实 server 上证明 GUI 改期（单任务及显式联动）后，独立 MCP 进程通过共享 client 读取同一项目的已提交 revision **及共享任务内容**（日期、状态、实体版本）。只对比 revision 或使用 mock/进程内 MCP 不通过；还须证明过期编辑没有部分写入、普通/R3 交替写不丢内容，且 watch 断线后可按既有规则回放或重建到一致快照。

## 6. 客户端缓存

- `CACHE-001`：团队 Workspace 的瞬态业务缓存只存在内存；本地优先个人文档属于持久化加密 store，不属于缓存。
- `CACHE-002`：缓存最多保留 3 个最近项目。
- `CACHE-003`：normalized snapshot 总内存预算为 128 MiB。
- `CACHE-004`：超过预算时按 LRU 清理项目。
- `CACHE-005`：revision gap、schema mismatch 或授权变化时清除项目缓存。
- `CACHE-006`：除 `ARC-DOC-004` 至 `ARC-DOC-007` 约束的本地 Markdown 镜像和 `ARC-LFS-001` 至 `ARC-LFS-013` 的本地优先个人 store 外，团队 Workspace 禁止把任务 / 笔记业务数据明文或未受合同保护的缓存写入磁盘。
- `CACHE-007`：团队 Workspace 实时路径禁止未经版本/权限/冲突控制的离线写队列；个人本地优先路径使用 Local-First Sync Contract 定义的事务 outbox。
- `CACHE-008`：团队 Workspace 断网时只读展示已授权内存 snapshot 并禁用写入；个人游客空间断网时继续本地读写并把 mutation 留在 outbox，且显示未同步状态。
- `CACHE-009`：附件缓存可以使用磁盘 LRU，默认上限 256 MiB。
- `CACHE-010`：附件缓存以 SHA-256 为键，并开启平台文件保护。
- `CACHE-011`：退出账号、切换账号或失去权限时必须清除团队缓存与当前账号内存密钥/同步上下文；个人游客本地加密 store 按 Local-First Sync Contract 保留或隔离，不得混入新账号。
- `CACHE-012`：认证 token 只存平台安全存储：macOS/iOS Keychain、Windows DPAPI / Credential Manager；不得进入 SQLite、UserDefaults、日志或明文配置。
- `CACHE-013`：客户端 project/snapshot/Tab 缓存必须以 Workspace 为分区；Workspace 切换、Workspace 角色变化、成员移除或 Workspace 权限撤销时，旧分区的任务、快照和订阅必须立即清除/隐藏，禁止跨 Workspace 复用内存状态。
- `CACHE-014`：本地 Markdown 镜像不是缓存，也不能作为权威读取来源；团队镜像不得替代 snapshot / event，个人镜像不得替代本地加密 store 或同步 envelope，镜像文件的存在、时间戳或本地编辑不得越权改写权威数据。

## 7. 合同与兼容

| 合同 | 文件 | 版本 |
| --- | --- | --- |
| gRPC/protobuf | [`kshift.proto`](../../proto/kshift/v1/kshift.proto) | `kshift.v1` |
| Local-first sync | [Local-First Sync Contract](../contracts/local-first-sync-v1.md) | `kshift.sync.v1` |
| GitHub integration | [GitHub Integration Contract](../contracts/github-integration-v1.md) | `1.0` |
| Unified delivery pipeline | [Delivery Pipeline Contract](../contracts/pipeline-v1.md) | `1.0` |
| Workspace boundary | [Workspace Contract](../contracts/workspace-v1.md) | `1.0` |
| Capability catalog | [`catalog.v1.json`](../../capabilities/catalog.v1.json) | `catalog.v1` |

- `CAPC-001`：`capabilities/catalog.v1.json` 是 Kshift capability 的 canonical manifest，同时是版本化机器可读 snapshot。禁止再生成内容重复的第二份 capability snapshot。
- `CAPC-002`：Capability catalog 必须通过 `schemas/capability-catalog.schema.json` 的 JSON Schema Draft 2019-09 校验。
- `CAPC-003`：每个 capability 必须有稳定 id、`since`、summary、status、effect、auth、input/output Schema、errors、revision、recovery、exposure 和 implementation bindings。
- `CAPC-004`：`kshift.v1` protobuf 是团队 wire RPC、message 和 field number 的权威；`kshift.sync.v1` 是本地优先同步的 wire 权威。Capability catalog 通过 binding 引用对应 protobuf，不得取代或复制 wire 合同。
- `CAPC-005`：Core API 是 server 内 shell 无关用例边界。Capability catalog 的 `core_api` binding 只记录实现映射，不得把 server 内部类型暴露给 CLI、MCP、FFI 或 UI。
- `CAPC-006`：所有 active exposure 必须与实现 binding 一致。gRPC binding 必须由 `buf build` descriptor set 校验；适配器载荷不同时必须声明 `adapter_schemas` 并用 golden fixture 验证；MCP 工具必须有真实 dispatch；CLI active exposure 必须有显式 typed dispatch。
- `CAPC-007`：任何 `write` 或 `destructive` capability 的 MCP exposure 必须是 `forbidden`，包括 `workflow.transition.execute` 及 `workflow.transition.automation.*`。`ARC-016` 的 S3 草稿和 `ARC-023` 的 automation prepare 结果都不授予 execute 权限，不预留业务成功，不得借 preview、Recover、旧 Execute、CLI 或其他 adapter 绕过授权。#312 已激活 grpc/core/client exposure，但项目 policy 仍默认关闭；MCP 始终 `forbidden`。扩大已批准范围须经新 Research 和 Active Spec 变更。
- `CAPC-008`：写入 capability 必须声明 idempotency 和 confirmation 语义。交互式 CLI 写命令必须要求显式确认，并保留 command/request ID、project revision 和 entity version。`auth=automation_workload` 的非交互 capability 不得伪装成 CLI：它必须声明 `confirmation.automation=policy_required`、`confirmation.cli=not_applicable`、`confirmation.ui=not_applicable`，并由服务端 policy/principal 而不是客户端字段授权。
- `CAPC-009`：已知边界缺口必须使用 `known_gap` status，并记录 owner、原因和不超过 180 天的复核日期。Known-gap capability 不得声明 active Core API exposure。
- `CAPC-010`：Capability id 发布后不得重命名。删除公开字段、改变 effect/auth/confirmation/recovery 语义或新增必填输入属于破坏性变化，必须提升 catalog major 或建立新 capability id；任何破坏性 protobuf 变化仍必须新增 package major。
- `CAPC-011`：CLI 必须根据 catalog 做 fail-closed dispatch；未登记、未启用 CLI exposure 或 binding 缺失的 capability 不得被动态反射调用。

- `CTR-001`：团队 gRPC/protobuf package 必须是 `kshift.v1`；个人本地同步必须使用独立 `kshift.sync.v1` package，不得把同步 envelope 塞入既有 `kshift.v1` 消息或改变其字段语义。
- `CTR-002`：删除字段时，必须保留 field number 和 field name。
- `CTR-003`：改变字段语义或删除字段时，必须新增 package major version。
- `CTR-004`：所有 RPC 必须显式设置 deadline。
- `CTR-005`：协议大小上限固定为 request 1 MiB、response 和 snapshot 16 MiB、event 256 KiB、attachment 256 MiB。
- `CTR-008`：gRPC unary request 上限为 1 MiB。
- `CTR-009`：gRPC unary response 和 snapshot 上限为 16 MiB。
- `CTR-010`：单个 event 上限为 256 KiB。
- `CTR-011`：附件缓存单项上限为 256 MiB。

详细规则见 [Protocol Contract](../contracts/protocol-v0.1.md)、[Workspace Contract](../contracts/workspace-v1.md)、[GitHub Integration Contract](../contracts/github-integration-v1.md)、[Delivery Pipeline Contract](../contracts/pipeline-v1.md) 和 [Capability Catalog](../capability-catalog.md)。

## 8. 验收入口

- Rust workspace 和集成测试：`cargo test --workspace`
- 协议检查：`buf lint`
- 生成代码检查：`buf generate` 和差异检查
- Core API 跨适配器一致性测试：纳入 `cargo test --workspace`
- Capability catalog：`python3 scripts/check_capability_catalog.py`
- Capability checker 负向测试：`python3 scripts/test_check_capability_catalog.py`
- Capability Schema：`npx --yes --package ajv-cli@5 --package ajv-formats@3 ajv validate --spec=draft2019 --strict=false -c ajv-formats -s schemas/capability-catalog.schema.json -d capabilities/catalog.v1.json`
- 本地优先加密存储与同步：本地 AWS/Keychain/DPAPI 加密、SQLite 事务、outbox、迁移、冲突、TLS、幂等、设备撤销和双设备恢复测试；合同见 [Local-First Sync Contract](../contracts/local-first-sync-v1.md)。
- client/FFI 检查：`cargo test --locked -p kshift-client -p kshift-ffi`
- 文档合同与本地镜像：由 #500 Spec 与后续文档合同 / 镜像交付 Issue 执行；覆盖真实 PostgreSQL 18、FFI、CLI、Swift / Windows 投影与文件系统 fixture。
- 迁移来源：[ADR-0001](../adr/0001-rust-authority-and-swiftui-host.md)、[ADR-0005](../adr/0005-revisioned-snapshot-outbox.md)、[ADR-0006](../adr/0006-grpc-protobuf-ffi.md)

## 9. 变更和回滚

改变调用链、文档权威 / 镜像边界、同步模型、缓存策略或协议兼容规则时，必须先建立 Research 或 Task Issue。

回滚使用 Git 中上一版 Active Spec。协议回滚必须遵守兼容规则，禁止复用 field number 或静默改变字段语义；关闭镜像、个人 store 或同步能力不得删除用户已导出的本地 Markdown 文件、本地加密文档或未同步 outbox。
