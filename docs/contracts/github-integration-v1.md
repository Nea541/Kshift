---
slug: /contracts/github-integration-v1
title: Kshift GitHub Integration Contract v1
type: reference
status: active
version: "1.3"
updated: "2026-12-07"
keywords:
  - GitHub
  - 合同
  - external identity
  - 同步状态
  - 迁移
description: 定义 Kshift GitHub 集成的稳定身份、权限判定、同步状态、写入结果、协议演进和数据库迁移边界。
---

# Kshift GitHub Integration Contract v1

> 结论：本合同的稳定边界是 external identity、repository binding、permission decision、source version、freshness、sync checkpoint、write result 和 audit。GitHub-owned 内容与 Kshift-owned 项目语义保持分离。规则语义以 [KS-INT](../specs/integration.md) 为准，本文件只定义兼容、标识、状态和迁移约束。

## 1. 权威与版本

| 项目 | 值 |
| --- | --- |
| 版本 | `1.3` |
| 状态 | `active` |
| 当前 Active Spec | [KS-INT](../specs/integration.md) |
| 首个交付范围 | GitHub.com 只读闭环；不含 GitHub Projects/Project fields |
| GHES | 接口兼容；首版不作为发布门禁 |
| Wire protocol | 继续使用 `kshift.v1`；#228 新增只读同步， #230 以兼容方式新增受控写入 operation RPC；#311 只新增 additive workflow automation wire contract |
| 决策 Issue | [#225](https://github.com/wyz541/Kshift/issues/225) |

本合同不替代 [Protocol Contract](protocol-v0.1.md)。未来实现新增 RPC、消息、错误码或 FFI 类型时，必须同时更新 Protocol Contract，并保持 `kshift.v1` 兼容或升级 package major version。

## 2. 稳定身份

| identity | 结构 | 稳定性要求 |
| --- | --- | --- |
| `github_host` | logical provider host/profile ID | 同一个 host 绑定 web/REST/GraphQL base 与 API capability profile |
| `github_web_base` | canonical HTTPS web base | 用于 issue/PR/discussion/commit 深链 |
| `github_rest_base` | canonical HTTPS REST base | GitHub.com 固定；GHES 显式登记 |
| `github_graphql_url` | canonical HTTPS GraphQL endpoint | GitHub.com 固定；GHES 显式登记 |
| `github_repository_id` | GitHub numeric repository ID | 仓库改名或转移后保持不变；唯一 |
| `github_object_id` | `(repository_id, object_type, object_id)` | Issue、Discussion、PR、Commit、comment、review、check 等分别命名空间化 |
| `github_connection_id` | Kshift opaque ID | 绑定 App/host/installation 配置 |
| `kshift_project_id` | Kshift opaque ID | 项目隔离边界 |
| `binding_id` | Kshift opaque ID | 一个项目与一个 repository 的唯一映射 |
| `command_id` | Kshift opaque ID | 写请求幂等键的一部分 |

- `owner/name`、URL、node ID 和标题都不得替代 `github_repository_id` 的唯一身份。
- `github_object_id` 的 `object_type` 至少区分 `issue`、`discussion`、`pull_request`、`commit`、`comment`、`review`、`check_run`；comment 必须保存 provider subtype、parent identity 和 provider order。
- 所有 Kshift ID 继续保持 opaque string；客户端禁止解析或推导。

## 3. 逻辑数据模型

实施 migration 时至少需要下列逻辑实体。表名和 PostgreSQL 类型可以按工程实现调整，但唯一性、状态和审计语义不得改变。

| 逻辑实体 | 必需字段 | 关键约束 |
| --- | --- | --- |
| connection | id、host、web/REST/GraphQL base、provider version、capability profile、app identity、installation id、secret ref/key version、permission snapshot、state、timestamps | 同一 host + installation 唯一；GHES 低于 3.18 需独立资格；不保存原始 token |
| repository | id、connection id、repository id、current full name、visibility、default branch、archived、allowlisted | `(host, repository_id)` 唯一 |
| project binding | id、project id、repository id、role、is_primary、state、created by、timestamps | `(project_id, repository_id)` 唯一；v1 同时建立 `UNIQUE(project_id) WHERE state <> 'disabled'` 与 `UNIQUE(repository_id) WHERE state <> 'disabled'`；未来可删除后者放宽多仓库 |
| external object | id、binding id、object type、external object id、parent identity、source version、payload digest、bounded payload、external updated at、last synced at、freshness、tombstone | `(binding_id, object_type, external_object_id)` 唯一 |
| object relation | id、source object、target object/identity、relation kind、authority、created by | GitHub-native 与 Kshift-local 关系分型 |
| work item overlay | external object、workflow status、priority、rank、tags、notes、updated by、version | Kshift-owned；与 GitHub 原字段分开，不伪装成 provider state |
| field authority rule | object type、field path、authority、allowed write operation、source version field | provider/GitHub-owned 与 Kshift overlay 不得重叠；实现可用代码级 registry，但必须有机器测试 |
| sync cursor | binding id、stream kind、cursor/etag/since、checkpoint、attempt、last success/error、rate-limit state | 每个 `(binding, stream)` 唯一；单 writer |
| delivery receipt | host、delivery id、event、received at、verified、consumed at | `(host, delivery_id)` 唯一；只用于去重 |
| user GitHub identity | Kshift user id、host、GitHub user id、login、state、authorization ref/KEK version、access/refresh expiry、refresh generation、access checked at、granted permissions | `(Kshift user, host)` 与 `(host, GitHub user)` 均唯一；state 为 `active` / `reauth_required` / `revoked`；refresh rotation 原子 |
| automation GitHub principal | id、project id、service actor、workflow role、GitHub bot/app identity、credential ref/version、state、policy id/epoch、timestamps | 与人类 Workflow Owner/DRI 分离；binding allowlist 与 bot identity 独立可撤销 |
| write request | command id、binding、object identity、operation、expected source version、provider conditional support、conflict check mode、requester kind、Kshift actor 或 automation principal、policy id/epoch、payload digest、state、GitHub response identity、timestamps | `command id` 幂等；payload digest 绑定；automation 还绑定 intent/receipt |
| write audit | write request id、requester principal、policy/epoch、GitHub actor/app/bot identity、before/after digest、result、error class、timestamps | append-only；不含原始 secret；requester 与 bot author 分列 |

- `bounded payload` 必须记录 encoding、byte length、digest 和 `truncated`；具体 v1 数值上限见 [KS-INT `INT-DATA-001`](../specs/integration.md#9-保存和清理)。被截断的值不得被任何读取路径标成完整原文。
- `source version` 优先使用 GitHub 提供的稳定 revision/更新时间组合；没有单值时使用规范化 payload digest 作为变更检测版本。
- `object relation` 的 `authority` 至少取 `github_native` 或 `kshift_local`。聚合读取不得丢失该字段。
- work item overlay 可以随项目导出和审计，但不得序列化为 GitHub 原生 title、state 或 label；未来显式写入映射必须另列 operation。
- 每个会被读取或写入的 GitHub 字段必须在 field authority registry 中登记 authority。未登记的字段只能作为 opaque bounded payload 展示，禁止出现在写入 payload。

## 4. 项目与仓库映射合同

- 纯本地项目可以没有 repository binding。
- 一个 Kshift 项目首版只能有一个 repository binding。
- 同一 deployment 内一个 GitHub repository 只能主动绑定一个 Kshift 项目。
- 绑定以 `repository_id` 判重；重新导入使用已有 binding，不新建平行项目或平行 cursor。
- 解绑不得立即删除本地任务、项目成员或 Kshift 本地关系；GitHub-derived projection 按 [KS-INT](../specs/integration.md) 清理。
- 多仓库项目、一个项目多 repository aggregate 和跨项目对象 mirror 不属于 v1 contract。

## 5. 权限判定合同

用户触发的写入，服务端授权输入必须同时包含：

1. authenticated Kshift subject；
2. Kshift project role；
3. GitHub host/profile 和 repository identity；
4. 用户 GitHub repository permission；
5. App installation 对该 operation 的 permission；
6. 当前请求 operation。

授权输出至少为：

| 字段 | 值 |
| --- | --- |
| `decision` | `allow` / `deny` |
| `effective_access` | `none` / `read` / `write` / `admin` |
| `reason` | `kshift_project_denied` / `github_repo_denied` / `app_permission_denied` / `authorization_missing` / `permission_unverified` / `connection_unauthorized` / `allowed` |
| `checked_at` | UTC timestamp |
| `source_version` | 权限快照或校验结果版本 |
| `user_github_identity` | host + GitHub user ID 或 null |

- 映射、缓存 key 和审计不得只使用 login、email 或 repo 名称。每个 Kshift 用户在每个 host 只能有一个 active GitHub identity，反向映射也必须唯一。
- 读权限缓存语义由 `INT-PERM-004` / `INT-PERM-007` 约束；写权限每次重新判定。
- 服务端内部 App installation token 的成功调用不能把 `decision` 改成 allow。

`INT-WRITE-010` 的 automation writeback 不使用 `user GitHub repository permission`，也不接受真人 OAuth。其输入固定为 authenticated automation principal、policy id/epoch/mode、App installation operation permission、repository allowlist、binding identity、Discussion source version 和当前 comment operation。授权输出必须包含 `requester_kind=automation_principal`、policy/epoch、bot identity 和 `authorization_basis=automation_policy`；其中任一项缺失、撤销或过期都为 deny。Bot 只能 comment allowlist 内的 Discussion，不能扩大为 Issue/Discussion create、label、assignee、milestone、PR、Merge、release 或 archive。

## 6. 同步和 freshness 合同

### 6.1 Connection 状态

connection state enum 为：

- `configuring`
- `active`
- `unauthorized`
- `disabled`
- `error`

允许的状态迁移如下：

| 当前 | 可进入 | 条件 |
| --- | --- | --- |
| `configuring` | `active` | App installation、host、secret reference 和 allowlist 校验完成 |
| `configuring` | `error` | 配置或凭据初始化失败 |
| `active` | `unauthorized` | installation、App credential 或仓库权限失效 |
| `active` | `error` | 非授权类连接故障 |
| `active` | `disabled` | 管理员停用 |
| `unauthorized` | `active` | 重新授权并复核 allowlist |
| `error` | `active` | 修复后重新验证成功 |
| `disabled` | `active` | 管理员显式启用并重新验证 |

### 6.2 Binding freshness 状态

binding freshness enum 为：

- `backfilling`
- `fresh`
- `stale`
- `unauthorized`
- `error`
- `disabled`

connection 到 binding 的默认映射如下：

| connection / binding 条件 | binding freshness |
| --- | --- |
| `configuring` 或初次导入尚未完成完整扫描 | `backfilling` |
| `active` 且最近成功增量同步在 10 分钟内 | `fresh` |
| `active` 且成功同步超过 10 分钟 | `stale` |
| `unauthorized` | `unauthorized` |
| `error` 或重试预算耗尽 | `error` |
| `disabled` | `disabled` |

`deleted` 是 object tombstone 观察，不是 connection 或 binding 状态。对象删除必须写 tombstone；不得用 `deleted` 状态掩盖连接级失败。

### 6.3 版本和 freshness 输出

所有 GitHub-derived 读取结果必须能返回：

| 字段 | 语义 |
| --- | --- |
| `external_updated_at` | GitHub 返回的对象更新时间；未知则 null |
| `last_synced_at` | 最近一次成功应用该对象 projection 的时间 |
| `source_version` | provider revision 或规范化 digest |
| `freshness` | `backfilling` / `fresh` / `stale` / `unauthorized` / `error` / `disabled` |
| `is_truncated` | 当前 projection 是否不是完整原文 |
| `source_url` | GitHub canonical deep link |
| `tombstoned_at` | 已确认删除时的时间；否则 null |

- 空值不得表示“权威为不存在”，只有完整 reconciliation 或明确的 provider 404/410 才能产生 tombstone。
- 旧 client 不认识新的 freshness enum 时必须保留 unknown/ignore 语义，不得当作 fresh。
- 完整成功的 backfill/reconcile 只能提升逻辑扫描实际观察到的对象；续跑依据同一 scan generation 的 `last_seen_generation`，不得依赖最后一次 worker 调用的内存页面集合。只有 authoritative observation 可以推进 promotion generation 和 `last_synced_at`；旧 payload 或 same-version different payload 可保留安全 observation，但不能刷新 freshness 预算、提升 fresh 或 tombstone 较新事实。same-version different payload 必须进入 `source_conflict_pending`/stale。partial/failed run、未观察对象、截断对象、不完整关系/review/check 分页、source conflict 或仍待 Source Reader 刷新的 dirty 对象不得提升为 fresh。freshness 转变本身不得改变 payload digest 或伪造 projection revision。

### 6.4 Checkpoint 合同

- 每个 binding 的每个 GitHub stream 必须独立保存 checkpoint。
- checkpoint 必须绑定 repository identity、permission snapshot、sync policy version 和 cursor/etag/since。
- credential、host、repository identity、permission policy 或 cursor schema 变化时，旧 checkpoint 必须失效并要求 backfill/reconciliation。
- checkpoint 的推进和 projection application 必须在同一个 Core 事务中完成；失败时不得只推进 cursor。

## 7. Rate limit 和结果分类

同步错误至少分类为：

| 类别 | 典型来源 | 后续动作 |
| --- | --- | --- |
| `transient` | 5xx、网络中断、超时 | 有界重试并保留 stale |
| `rate_limited` | primary/secondary limit、429 | 按 `Retry-After`、reset time 等待 |
| `unauthorized` | 401、installation 撤销 | 停止该 connection，要求重新授权 |
| `forbidden` | 403、permission/allowlist 不足 | 停止或收缩范围，不循环重试 |
| `not_found` | 404/410 且已确认 repository identity 可读 | tombstone 或 binding break，不自动重绑定；通用安装/private-repo 404 不得直接 tombstone |
| `invalid_response` | schema/分页/identity 异常 | 标记 error，保留最后成功数据 |
| `unknown` | 结果无法确认 | 不自动重试写操作，先读取确认 |

retry 次数、backoff 和 stale 阈值由 [KS-INT `INT-SYNC-007` / `INT-SYNC-008`](../specs/integration.md#6-同步对账和-freshness) 定义；本合同只要求把最终失败映射为上述稳定错误类别和 binding state。

## 8. 读取和写入结果合同

### 8.1 Read result

读取 Issue、Discussion、PR 和 Commit 的 result 必须区分：

- source identity 和 source URL；
- 原文/projection 与 Kshift 派生内容；
- body/comments/file list 的分页和 truncation；
- GitHub 状态（open/closed/draft/merged/review/check）；
- freshness 和 permission reason；
- 原生态 relation 与 Kshift-local relation。

### 8.2 Write result

`#230` 已实现以下持久状态机。`draft` 只存在于客户端确认界面，不是服务端状态：

```text
pending -> confirmed
        -> failed
        -> unknown -> confirmed
                   -> failed（仅显式 abandon）
                   -> unknown（重新对账仍未确认）
```

- `pending` 表示请求已持久化且可能已到达 GitHub，不是成功。
- `confirmed` 必须绑定 GitHub response identity 或回读结果。
- `failed` 必须是可证明未生效或明确拒绝。`conflict_check=best_effort` 表示 provider 不支持原子前置条件，不得在 UI 或审计中声称写入已防止并发覆盖。
- `unknown` 表示可能生效但无法确认；在 resolution 前不得发出第二次非幂等写入。普通 `RetryGitHubOperation` 不允许从 `unknown` 转换；只能请求只读 reconcile 或显式 abandon。
- 每个 request 必须有 `(client_id, command_id)` 幂等键、request digest、expected source version、Kshift actor、GitHub actor identity、operation payload digest 和 audit link。
- Policy-authorized automation request 用 `automation_principal` 替代 Kshift actor，并额外绑定 policy id/epoch、workflow intent/receipt、GitHub bot/app identity 和 `authorization_basis=automation_policy`。Requester 与 provider bot author 必须分别记录；不得把 bot 显示成真人。
- v1 mutation allowlist 固定为 create Issue、create Discussion、comment、replace labels、replace assignees、set milestone、close/reopen Issue 和 create PR。PR 只接收既有 `head_ref`/`base_ref`，不提供 branch create、rewrite、merge 或 delete API。
- 写操作由 `KSHIFT_GITHUB_WRITE_ENABLED=true` 独立启用；默认关闭。服务端在提交和 worker 发送前分别计算 Kshift project role、用户 GitHub repository permission 与 App installation permission 的交集。
- Automation writeback 是上述用户权限交集的唯一例外：由独立 `KSHIFT_WORKFLOW_AUTOMATION_ENABLED`/项目 policy 双重 gate，默认关闭。服务端在 Prepare、Execute 和 worker 发送前分别重算 principal/policy/epoch、App installation、repository allowlist、binding/source version 和 freshness；任何变化 fail closed。该例外只允许 Discussion comment，不能扩大到其他 mutation。
- audit 只保存 request digest、bounded summary、body SHA-256、GitHub actor、result identity、稳定 error class 和 response digest，不保存 token、完整 body 或 raw webhook。
- 429/secondary rate limit 是 definite retryable failure，`next_attempt_at` 同时考虑指数 backoff、`Retry-After` 和 rate-limit reset；403 是 definite permission failure；5xx、响应损坏和 timeout 在可能已发送后进入 `unknown`。

## 9. Secret 引用合同

数据库和日志只允许出现 secret reference，不得出现 secret value。

| secret | 允许位置 | 禁止位置 |
| --- | --- | --- |
| App private key | OS secret store 或 `0600` service-owned file | DB、Git、日志、客户端 |
| App JWT | 仅短时内存 | DB、Git、日志、审计、客户端 |
| App client secret | OS secret store 或 `0600` service-owned file | DB、Git、日志、客户端 |
| Webhook secret | OS secret store 或 `0600` service-owned file | DB、Git、日志、客户端 |
| installation access token | 仅内存或短 TTL 加密 cache | DB、日志、客户端 |
| user access/refresh token | envelope-encrypted secret record + reference | 明文 DB、日志、客户端 |
| authorization code / OAuth state / PKCE verifier | 仅当前授权事务的短时内存或一次性存储 | 长期 DB、Git、日志、审计、客户端 |

secret reference 至少包含 provider、path/key、version 和 fingerprint。轮换后新请求立即使用新版本；回滚不得重新启用已撤销的 credential。

## 10. Protocol 演进

本次 Research 本身不新增 protobuf RPC、message、enum 或数据库 migration 文件。后续实现按以下顺序推进：

1. 在 Core API 定义 provider-neutral external identity、permission decision、freshness、source detail 和 write result。
2. 在 `kshift.v1` 新增可忽略字段和有界 typed RPC；保留旧 field number 与 enum zero 语义。
3. 更新 [Protocol Contract](protocol-v0.1.md)、FFI view 和客户端映射。
4. 增加 migration、迁移回滚前备份和兼容测试。
5. 任何无法兼容的 wire 语义变化升级 package major version。

#228 已新增 [`github.proto`](../../proto/kshift/v1/github.proto) 的只读 `GitHubService`、binding-local projection revision 和 `0003_github_sync.sql`。#230 在同一个 `kshift.v1` package 中兼容新增 typed mutation、operation、attempt/reconcile RPC 和 `0004_github_write.sql`。#252 兼容新增 GitHub connection/auth/repository discovery、atomic import、binding list、sync checkpoint progress 和 reconcile 字段；没有删除、重排或复用已有 field number。

`#252` 新增的导入闭环 wire 边界为：

| RPC | 语义 |
| --- | --- |
| `ListGitHubConnections` | Admin 读取已配置 App connection，不返回 secret |
| `GetGitHubAuthorizationStatus` | 返回当前用户 GitHub 授权状态和可选恢复 URL，不把 installation token 当作用户身份 |
| `ListGitHubRepositories` | 返回 App installation 与用户 repository permission 交集内的候选 |
| `ImportGitHubRepository` | 以 stable repository ID 去重；在单事务中创建或复用 project/binding，并初始化 backfill checkpoint |
| `ListGitHubBindings` | 返回项目 binding、freshness、错误和权限拒绝原因 |
| `GetGitHubSyncStatus` | 增加 completed/total/pending streams、latest run state、pages/objects 统计和最近错误 |
| `TriggerGitHubReconcile` | 以 request identity 排队完整对账，不伪装同步完成 |

`#230` 新增的 wire 边界为：

| RPC | 语义 |
| --- | --- |
| `SubmitGitHubMutation` | 以 `(client_id, command_id)` 幂等创建 pending operation |
| `GetGitHubOperation` / `ListGitHubOperations` | 读取 project/binding-scoped operation 状态 |
| `ReconcileGitHubOperation` | 对 `unknown` 请求只读 provider 对账 |
| `RetryGitHubOperation` | 仅重试明确 retryable 的 definite failure |
| `AbandonGitHubOperation` | 显式结束无法或不再需要解决的 operation，不重复 provider write |

旧客户端可忽略新增 enum、message、field 和 RPC。写入摘要和 mutation 不进入 `ProjectSnapshot`；客户端必须通过 operation RPC 读取。

### #292 GitHub provider lifecycle slice

- `ListGitHubObjects` continues to use the existing kinds. Feature uses the provider Issue `type` (`metadata_json.issue_type`), not a second object or a label-derived workflow status. `native_relations` contains same-binding `parent_of` / `blocked_by` edges with `authority`, `target_kind`, and `target_external_object_id`; `native_relations_truncated` means the data is incomplete. An absent relation field on older projections means it has not been observed. Cross-repository targets are omitted rather than resolved by a colliding issue number.
- PR facts include `head_sha`, `merged`, `merged_at`, and `merge_commit_sha` (no test-merge SHA for an unmerged PR). Reviews retain the PR number and review commit; Check Runs retain the commit ref. PR `check_run_ids` points to its current head's observations. `reviews_complete` and `checks_complete` describe read coverage, not workflow gates.
- `GetGitHubSourceDocument` adds optional `GitHubSourceComment.source_url` and `comments_are_truncated`. Page tokens are opaque; positions are sequence-wide, including visible replies. A continuation response returns only comment identities not already returned in the same sync; identical provider-boundary repeats are filtered and conflicting repeats fail closed. A bounded reply preview can be incomplete; use the provider deep link for remaining replies. A transport outage may return a stale cached body without comments; a denied read never returns the cache. Ambiguous provider `404`/`410` returns a source error, not a confirmed deletion. Confirmed tombstones return identity without raw body/comments. Each fetch allocates an observation ordering token before provider I/O; an older response must return stale and cannot overwrite a later observation, clear a tombstone, or mark the later result stale. Missing or wrong-type body, comment body, reply container, reply nodes, or reply page metadata fails closed; explicit `null` text remains an explicit empty value. Any body or comment truncation prevents an authoritative complete snapshot and tombstones.
- `DiscussionWritebackEvent` turns an explicit workflow completion into a stable `SubmitGitHubMutation` comment candidate. A stale/missing target or changed expected source version does not produce a write. Submission keeps the existing actor, confirmation, permissions, queue and unknown-result reconciliation; exact command replays reuse the operation even after the target version advances. No workflow transition, automatic merge, or automatic provider submission is implied by reading these facts.
- `#311` adds no GitHub RPC. It freezes the policy-authorized bot path used by future `workflow.transition.automation.*`: only a committed automation receipt may enqueue one Discussion comment under the separate bot identity. The workflow commit ACK and provider delivery ACK remain separate; neither may trigger a second Transition or a second comment.

## 11. 迁移计划

| 顺序 | Migration | 目的 | 回滚/保护 |
| --- | --- | --- | --- |
| 1 | connection | 保存 GitHub App host/installation 和 secret reference | migration 前备份；只向前 |
| 2 | repository + binding | 建立稳定 repository identity 和单项目映射 | 组合唯一 + 两个 v1 partial unique；未来可放宽多仓库 |
| 3 | user GitHub identity | 保存用户授权引用和访问校验元数据 | token 加密；撤销不清除 audit |
| 4 | external object + relation | 保存有界 projection、native/local relation 和 tombstone | projection digest 幂等 |
| 5 | sync cursor + delivery receipt | 保存增量/完整对账 checkpoint 和 Webhook 去重 | 绑定 policy version；不可复用旧 cursor |
| 6 | write request + write audit | `0004_github_write.sql` 保存 operation、attempt、event、幂等写请求、unknown 解决、lease 和用户归因 | append-only audit；禁止 secret/body；payload 到期清理 |
| 7 | indexes/constraints | 支撑 allowlist、freshness、rate limit 和查询 | 以唯一性防重复绑定 |

Migration 使用 expand/backfill/contract 三阶段：

1. **Expand**：只新增 nullable 列、表和索引，旧代码继续运行；不启用新的读写路径。
2. **Backfill**：按 stable external identity 幂等回填；checkpoint 可恢复，失败不推进到下一批。
3. **Contract**：先验证零孤儿、零重复 active binding、全部 secret reference 可解析和旧路径兼容，再收紧 `NOT NULL` 与约束。
4. **Rollout**：先用单一测试 repository 启用，再逐步扩大 allowlist；每一步保留功能开关。
5. **Rollback**：关闭新 adapter 和功能开关，保留 additive schema、audit、tombstone 和 secret revocation；不得执行破坏性 down migration 或恢复已撤销 token。

Migration 实施必须验证：

- 重复 repository import 只产生一个 binding；
- 同一 GitHub object 的重复 delivery 或轮询只产生一个逻辑 projection update；
- cursor 不能早于已应用 projection；
- 解绑后 GitHub-derived 数据按保留期限不可读并被清理；
- unauthorized/disabled 不得继续后台拉取；
- write request 的 `unknown` 不得被自动重放成第二次写。

## 12. 兼容和验收边界

后续 #228、#229、#230、#231 必须把本合同作为 Decision Issue #225 的实现入口，并至少验证：

- GitHub.com 出站轮询在断网、重启、重复触发和 rate limit 下收敛；
- GHES 配置字段不会让任意 URL 变成 SSRF 入口；
- 用户 Kshift/GitHub 权限交集无法被服务端 App token 绕过；
- stale、unauthorized、deleted、unknown 和 truncated 不被 UI 显示成 fresh/complete/success；
- Source Reader 原文与 Kshift 派生视图分区；
- 写操作可归因、幂等、可审计且无未知结果自动重试；`#230` 以 fake adapter、HTTP fixture 和 PostgreSQL integration 证明该边界。
- `#312` 的 automation bot 只可 comment allowlist 内 Discussion；普通 bearer/真人 OAuth 不能冒领 bot 身份，policy/principal/installation/allowlist 任一撤销都拒绝新写，provider `Unknown` 不产生第二条评论。

## 13. 关联

- Active Spec: [KS-INT](../specs/integration.md)
- Product scope: [KS-CORE](../specs/core.md)
- Architecture: [KS-ARCH](../specs/architecture.md)
- Security and operations: [KS-OPS](../specs/operations.md)
- Domain: [KS-DOMAIN](../specs/domain.md)
- Protocol: [Protocol Contract](protocol-v0.1.md)
- Evidence: [GitHub Integration Decision Evidence](../evidence/github-integration-boundaries.md)
- Decision Issue: [#225](https://github.com/wyz541/Kshift/issues/225)
- Feature: [#224](https://github.com/wyz541/Kshift/issues/224)
