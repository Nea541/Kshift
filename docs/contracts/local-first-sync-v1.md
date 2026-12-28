---
slug: /contracts/local-first-sync-v1
title: Kshift Local-First Sync Contract v1
type: reference
status: active
version: "1.0"
updated: "2026-12-28"
keywords:
  - 本地优先
  - 加密同步
  - AES-256-GCM
  - Keychain
  - DPAPI
  - 离线队列
description: 定义默认游客本地加密存储、可选登录、设备会话、加密云同步、幂等 outbox、冲突解决、密钥轮换、撤销、迁移与威胁模型。
---

# Kshift Local-First Sync Contract v1

> 结论：游客模式默认离线可用并把 Task / Note 文档加密保存在本机；交互式登录仅使用 Sign in with Apple，登录和云同步必须显式确认。个人 Workspace 通过独立 `kshift.sync.v1` 合同同步端到端加密 envelope，团队 Workspace 继续使用既有服务端权威 `kshift.v1` 模型。

## 1. 状态与权威

| 项目 | 值 |
| --- | --- |
| 合同版本 | `1.0` |
| Wire package | `kshift.sync.v1` |
| 既有兼容边界 | `kshift.v1`、`docs/contracts/workspace-v1.md`、`docs/contracts/protocol-v0.1.md` |
| 领域语义 | [KS-DOMAIN](../specs/domain.md) |
| 架构边界 | [KS-ARCH](../specs/architecture.md) |
| 身份与会话 | [KS-INT](../specs/integration.md) |
| 用户交互 | [KS-UI](../specs/ui.md) |
| 决策来源 | [Feature #598](https://github.com/Nea541/Kshift/issues/598)、[Task #599](https://github.com/Nea541/Kshift/issues/599) |

本文件定义本地优先个人数据的存储、加密、同步、冲突、密钥和设备生命周期。它不改变团队 Workspace、ProjectMember、GitHub 集成或 `kshift.v1` 既有字段语义。

## 2. 核心不变量

- `LFS-001`：首次启动无需 endpoint、CA、token、账号或网络；客户端必须创建或恢复本地游客 Workspace 并可直接创建、编辑和删除 Task / Note 文档。
- `LFS-002`：游客 Workspace 是本地 personal Workspace，只有一个本地 owner actor，不提供邀请、成员、共享或团队权限能力。
- `LFS-003`：云同步默认关闭。只有在已认证用户明确确认当前同步范围后，客户端才可上传本地文档或注册云端 vault。
- `LFS-004`：本地敏感内容必须使用 AES-256-GCM 认证加密后落盘；日志、崩溃报告、分析事件、URL 和错误文案不得包含文档标题、Markdown 正文、标签、成员信息、token、密钥或明文同步载荷。
- `LFS-005`：每次本地文档写入、revision 递增和 outbox 入队必须在同一 SQLite 事务内提交；崩溃或断电后不得出现“界面已保存但 outbox 丢失”或“outbox 已发但本地未保存”。
- `LFS-006`：同步重试必须幂等。同一设备序号与 mutation 内容重放只能产生一个服务端提交结果；客户端必须在真实 ACK、cursor 或冲突证据到达前保留 outbox。
- `LFS-007`：同步冲突不得静默覆盖。无重叠字段可确定性合并；重叠字段必须形成可解释的 conflict，并保留双方完整载荷直到用户解决或明确保留副本。
- `LFS-008`：本地游客数据与云端账号数据物理分区；未登录、登出、撤销、Workspace 切换或跨账号访问时，不得把旧账号数据混入当前范围。
- `LFS-009`：客户端不得把 team Workspace、GitHub 数据、成员邀请或权限变更伪装成本地游客同步内容；这些能力继续走既有服务端权威 `kshift.v1` 路径并受在线鉴权约束。
- `LFS-010`：同步状态必须由真实持久化事实派生。`local_only`、`offline`、`pending`、`syncing`、`up_to_date`、`conflict`、`auth_required`、`revoked` 和 `error` 不得互相伪装。

## 3. 身份、Workspace 与权威映射

### 3.1 本地游客 Workspace

- `LFS-011`：本地存储维护稳定 `store_id`、`guest_actor_id`、`guest_workspace_id` 和 `device_id`，均使用 UUIDv7 或由 CSPRNG 生成的 UUID；这些 ID 在重装或显式重置前保持稳定。
- `LFS-012`：游客 Workspace 的 `kind = guest_personal`、`authority = local`、`sync_mode = local_only`。其 Task / Note 文档沿用现有 `document_id`、相对路径、Markdown 正文、frontmatter、状态、优先级、日期、时间块、提醒、循环、路程时间、标签和负责人语义；个人 Workspace 的负责人只能引用 `guest_actor_id` 或其登录后绑定的 `user_id`。
- `LFS-013`：本地 Workspace 可包含本地个人 Project 与目录树。团队 Workspace 不可离线加入、邀请成员或接收跨账号项目；本地游客视图不得显示其他 Workspace 的成员和任务。

### 3.2 登录后的映射

- `LFS-014`：用户首次登录并开启同步时，服务端必须确保该 `app_user` 拥有唯一 `kind=personal` 的 Workspace，并创建或恢复与该个人 Workspace 一一对应的 `sync_vault`。`workspace_member` 仍只保留该 Owner，不能因登录或同步增加成员。
- `LFS-015`：客户端把本地 `guest_workspace_id` 绑定为 `local_origin_workspace_id`，把本地 Project / 目录 / Task / Note 以稳定 ID 导入目标个人 Workspace；服务端不改写文档正文或文档类型。若目标个人 Workspace 已有内容，则按第 9 节执行可解释的导入与冲突流程，禁止先删除云端内容再上传。
- `LFS-016`：个人 Workspace 的云端同步镜像与团队 Workspace 的权威数据库行分离。`kshift.sync.v1` 的 opaque entity 不得被解释为团队 `kshift.v1` Task 行；需要由 UI 或 CLI 读取个人 Workspace 文档时，必须经客户端解密投影，服务端不得把密文投影成明文 Task / Note。
- `LFS-017`：登录身份、owner 和 Workspace 角色由服务端解析。客户端提交的 `actor_id`、`user_id`、`workspace_id`、成员角色或 owner 字段不能作为授权依据。

## 4. 本地存储与数据模型

### 4.1 SQLite 结构

本地数据存储使用 SQLite，启用 WAL、foreign keys 和 `busy_timeout`。敏感实体正文以认证密文保存，SQL 表只保留同步和完整性所需的非敏感结构字段。

```sql
CREATE TABLE local_store_meta (
  key TEXT PRIMARY KEY,
  value BLOB NOT NULL
);

CREATE TABLE document (
  document_id TEXT PRIMARY KEY,
  workspace_id TEXT NOT NULL,
  project_id TEXT,
  kind TEXT NOT NULL CHECK (kind IN ('task', 'note')),
  local_revision INTEGER NOT NULL,
  cloud_version INTEGER,
  base_cloud_version INTEGER,
  key_id TEXT NOT NULL,
  nonce_prefix BLOB NOT NULL,
  nonce_counter INTEGER NOT NULL,
  ciphertext BLOB NOT NULL,
  tombstone INTEGER NOT NULL DEFAULT 0,
  conflict_pending INTEGER NOT NULL DEFAULT 0,
  updated_hlc TEXT NOT NULL
);

CREATE TABLE outbox (
  device_id TEXT NOT NULL,
  mutation_seq INTEGER NOT NULL,
  document_id TEXT NOT NULL,
  base_cloud_version INTEGER,
  mutation_kind TEXT NOT NULL CHECK (mutation_kind IN ('upsert', 'delete')),
  payload_digest BLOB NOT NULL,
  state TEXT NOT NULL CHECK (state IN ('pending', 'inflight', 'acked', 'conflict', 'rejected')),
  attempt_count INTEGER NOT NULL DEFAULT 0,
  next_attempt_at INTEGER,
  last_error_code TEXT,
  PRIMARY KEY (device_id, mutation_seq)
);

CREATE TABLE conflict_record (
  conflict_id TEXT PRIMARY KEY,
  document_id TEXT NOT NULL,
  local_revision INTEGER NOT NULL,
  remote_cloud_version INTEGER NOT NULL,
  local_ciphertext BLOB NOT NULL,
  remote_ciphertext BLOB NOT NULL,
  created_at INTEGER NOT NULL,
  resolved_at INTEGER
);
```

- `LFS-018`：文档标题、相对路径、Markdown 正文、frontmatter 派生字段、标签、负责人、备注、提醒内容和其他用户内容必须在 `ciphertext` 内。SQLite 行、FTS、日志、崩溃报告或备份文件名只允许保留随机 ID、类型、同步计数器、长度/时间等最小结构元数据；目录树、搜索、筛选和排序从解密后的内存投影生成。
- `LFS-019`：本地文档密文解密后的规范载荷为 RFC 8785 JSON 的 `LocalDocumentPayloadV1`，至少包含 `schema_version`、`document_id`、`kind`、`workspace_id`、`project_id`、`path`、`title`、`markdown`、任务元数据、负责人、标签、时间信息、`updated_hlc` 和 `origin_device_id`。未知字段必须保留或拒绝，禁止静默丢弃。

```json
{
  "schema_version": 1,
  "document_id": "0195b7d4-5c58-7d63-a4bb-64f3a8c6d201",
  "kind": "task",
  "workspace_id": "0195b7d4-5c58-7d63-a4bb-64f3a8c6d202",
  "project_id": "0195b7d4-5c58-7d63-a4bb-64f3a8c6d203",
  "path": "Launch Room/ship-brief.md",
  "title": "Ship brief",
  "markdown": "- [ ] Verify release notes",
  "task": {
    "status": "in_progress",
    "priority": "P1",
    "starts_on": "2026-12-25",
    "due_on": "2026-12-27"
  },
  "updated_hlc": { "physical_ms": 1798176000000, "logical": 0 },
  "origin_device_id": "0195b7d4-5c58-7d63-a4bb-64f3a8c6d204"
}
```

- `LFS-020`：本地查询、搜索、筛选和排序可以使用解密后的内存投影与加密本地索引；索引缓存不得以明文持久化。重建索引必须从解密文档确定性生成，索引损坏不得修改源文档。
- `LFS-021`：每次本地文档修改必须递增 `local_revision`、写入新密文、更新 `updated_hlc` 并在同一事务追加或合并 outbox 记录。对同一文档的连续离线修改可以在发送前合并为一个仍以最后已同步 `cloud_version` 为基线的 mutation，但不得丢失最终文档内容。
- `LFS-022`：本地删除采用 tombstone 和 outbox `delete`，不得在尚未同步前物理删除唯一可恢复信息。已确认删除的 tombstone 在本地保留至服务端确认且其他设备完成同步或按保留策略安全清理。

### 4.2 加密 envelope

- `LFS-023`：本地和云端对称加密统一使用 AES-256-GCM，密钥长度为 256 bit，nonce 长度为 96 bit，认证标签长度为 128 bit。禁止使用 AES-GCM-SIV、AES-CBC、ChaCha20-Poly1305 或未认证模式作为本合同的替代实现，除非先建立新合同版本并评审。
- `LFS-024`：nonce 必须唯一。每个写入设备在本地密钥或 vault key epoch 下获得唯一 32-bit `nonce_prefix`，并使用持久化的 64-bit 单调 `nonce_counter`；nonce 固定编码为 `nonce_prefix || big_endian_u64(counter)`。`nonce_counter` 只能在冲突持久化前递增，重试不得复用旧 nonce 加密不同明文，计数器接近 `2^63 - 1` 时必须停止写入并申请新前缀或轮换密钥。
- `LFS-025`：AAD 必须使用无歧义的 UTF-8 字段串：`kshift.local-store.v1\0<store_id>\0<document_id>\0<kind>\0<local_revision>` 或 `kshift.local-sync.v1\0<vault_id>\0<entity_id>\0<entity_kind>\0<operation>\0<key_epoch>\0<nonce_prefix_hex>\0<nonce_counter>`。解密时必须重建全部字段并校验，任何 AAD 不匹配、标签失败或明文长度异常必须 fail closed。
- `LFS-026`：密文字段包含 `cipher_suite = "AES-256-GCM"`、`key_id`/`key_epoch`、`nonce`、`ciphertext`、`tag` 和 AAD 原始字段。不得把密钥、nonce 计数器或明文载荷写入同步日志。
- `LFS-027`：AES-GCM 密钥只能在内存中使用后清零；内存表示应尽可能采用 `zeroize` / `Zeroizing` 或平台等价机制。错误对象不得携带密钥、明文或完整密文。

## 5. 平台密钥保护与密钥层级

### 5.1 本地设备密钥

- `LFS-028`：每次本地 store 初始化由操作系统 CSPRNG 生成独立 256-bit `local_device_key`。macOS / iOS 存入 Keychain（`kSecUseDataProtectionKeychain = true`，iOS 使用 `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`，禁止 iCloud Keychain 同步）；Windows 使用当前用户范围的 DPAPI Credential Manager（或经评审的同等 Windows 安全存储）。
- `LFS-029`：`local_device_key` 不得写入 SQLite、UserDefaults、Preferences plist、Markdown 镜像、日志、环境变量输出、崩溃附件、测试夹具或 Git。测试可以使用显式测试密钥 provider，但生产 factory 必须拒绝缺失或纯内存 fallback。
- `LFS-030`：本地密钥 item 的 service/account 名称、App 签名身份、访问控制和删除策略必须稳定。密钥读取失败、Keychain/DPAPI 拒绝、store 被复制到其他设备或认证上下文改变必须返回可恢复错误，禁止明文降级、自动重建空 store 覆盖原文件或静默删除数据。
- `LFS-031`：本地密钥轮换必须先把新 key 写入平台安全存储，再在事务中逐页重加密文档并保留可恢复的双密钥检查点；中途失败必须回滚到旧 key 仍可解密的一致快照。旧密钥仅在确认无引用后删除。

### 5.2 云端 vault 密钥

- `LFS-032`：每个 `sync_vault` 维护递增 `key_epoch` 和 256-bit `vault_data_key`。服务端 KMS 使用独立 256-bit KEK 和 AES-256-GCM 包装 `vault_data_key`；数据库只保存 `wrapped_vault_key`、`kms_key_id`、`key_epoch` 和 created/retired 时间，不保存明文 vault key。
- `LFS-033`：客户端在设备 active 且用户已确认同步后，通过 `GetVaultKey` 经 TLS 获取当前 active epoch 的 `vault_data_key`，服务端同时分配并持久化该 `(device_id, key_epoch)` 唯一的 4-byte nonce prefix；该 key 只驻留内存、不得持久化到普通文件。客户端加密同步载荷时只使用当前 active epoch；服务端在每次 `PushMutations` 中验证 `key_epoch` 为当前 epoch、设备为 active、nonce prefix 属于该设备且 payload AAD 与 envelope 元数据一致。
- `LFS-034`：KMS KEK 至少每年轮换一次；轮换必须重新包装所有 active `vault_data_key` 并记录版本。设备撤销、会话失陷或管理员触发安全事件必须立即创建新 `key_epoch`，新 epoch 使用新随机 `vault_data_key`；旧 epoch 变为 decrypt-only，新的写入只能使用新 epoch。
- `LFS-035`：设备撤销不能追溯擦除已下载到该设备的缓存或在撤销前获得的旧 epoch 密钥；合同要求撤销后立即拒绝该设备的新会话、刷新和同步读取，并使旧设备无法解密新 epoch 写入。服务端必须在响应、UI 和验收证据中准确说明这一边界，不得宣称远程抹除本机数据。
- `LFS-036`：KMS 不可用、wrapped key 缺失或 epoch 不匹配时，同步写入必须 fail closed；客户端继续以本地游客模式读写，不得退回明文同步。云端数据恢复必须使用 KMS 授权后的重新解包流程。

### 5.3 密钥派生、轮换与恢复计划

- `LFS-083`：所有对称密钥必须由操作系统 CSPRNG 或 KMS 生成 256-bit 随机值；禁止直接用密码、密码哈希、Apple identity token、authorization code、session token 或固定字符串作为文档密钥。若实现需要从根密钥派生域隔离的子密钥，必须使用 HKDF-SHA-256（32-byte salt、明确 `info` 命名空间 `kshift.local-sync.v1/<purpose>/<key_id>`、输出 32 bytes）；本版不提供密码登录，Apple 登录材料不得用于文档加密派生。
- `LFS-084`：本地 `local_device_key` 至少每 365 天或疑似泄露时轮换；云端 `vault_data_key` 至少每 180 天、单 epoch 达到 2^28 次写入、设备撤销或发生安全事件时轮换；KMS KEK 至少每年轮换。轮换必须推进 key ID/epoch、拒绝旧 epoch 新写入并保留可恢复检查点。
- `LFS-085`：KMS KEK 轮换只需重新包装 active `vault_data_key`，但设备撤销或 vault epoch 轮换必须为后续写入生成新随机 data key，并对需要被撤销设备无法读取的历史/新数据执行可恢复的重加密任务。重加密幂等且可断点续跑，失败不得把旧密文标记为新 epoch。
- `LFS-086`：云 vault 在用户重新认证且 KMS 可用时可由当前 wrapped key 恢复；本地游客 `local_device_key` 丢失时本地游客文档不可由云端密钥恢复，客户端必须 fail closed 并提供保留原文件/导出诊断/重置新 store 的选择，禁止尝试用默认密钥解密。

### 5.4 信任边界声明

- `LFS-037`：本版加密目标是为本地磁盘、设备备份、网络传输、服务端数据库、对象存储和备份介质提供机密性与完整性，并防止未授权账号、被撤销设备和越权 Workspace 读取。客户端的云端同步载荷以密文写入服务端，普通查询、日志和备份不读取明文。
- `LFS-038`：本版不是“恶意云管理员零知识”承诺：授权服务端进程和 KMS 为密钥恢复和密钥轮换可以解包 vault key。任何后续端到端零知识方案必须新建合同并重新定义恢复、设备配对、密钥丢失和冲突合并，不得修改本版语义。

## 6. 交互式登录与设备会话

- `LFS-039`：Kshift 的生产级交互式登录只使用 Sign in with Apple。macOS/iOS 必须通过 AuthenticationServices 的 `ASAuthorizationAppleIDProvider` / `ASAuthorizationController` 获取 identity token、authorization code，并为每次登录生成随机 nonce；客户端把 Apple 原始 nonce、identity token 与 authorization code 经 TLS 发送给服务端，由服务端验证 Apple issuer、audience、签名、expiry、nonce（按 Apple native 请求规则校验 SHA-256）与授权码后才建立会话。禁止密码、邮箱 Magic Link 或第二 provider；Apple token、authorization code、nonce、refresh token 或 access token 不得写入日志、URL、崩溃报告或遥测。既有 `BeginLogin`/`CompleteLogin` 消息仅为未来显式决策保留，不得在当前 Kshift UI 中启用。
- `LFS-040`：登录成功后服务端签发高熵 opaque access token（有效期不超过 15 分钟）和 rotating refresh token（有效期不超过 30 天）；refresh token 必须单次使用并在重放时撤销整个设备会话。服务端只保存 token 的 SHA-256 摘要、设备 ID、会话 ID、签发/过期时间和撤销状态。
- `LFS-041`：access token、refresh token 与本地设备密钥分别存储。token 存入 Keychain / Windows Credential Manager；禁止存入 SQLite、UserDefaults、环境变量回显或日志。刷新必须按 `(device_id, session_id)` single-flight，旧 refresh token 不得并发重放。
- `LFS-042`：设备注册必须记录 `device_id`、用户/账号、Workspace/vault、平台、用户可见设备名、创建时间、最后活动和 active/revoked 状态。用户可在设置中查看并撤销设备；撤销必须使 access/refresh token 立即失效、取消后续同步并触发第 5.2 节 key epoch 轮换。
- `LFS-043`：登出只清除当前设备的云端凭据、内存 vault key 和账号缓存访问；默认保留使用 `local_device_key` 加密的游客 Workspace。账号云端缓存分区使用该 vault 的 `vault_data_key` 加密并在登出时删除访问/内存密钥，重新登录并取得当前 epoch key 后才可恢复；存在未同步账号内容时必须要求“先同步”“另存为游客副本”或明确确认保留本机加密副本。云端 Workspace 数据不会因登出删除。
- `LFS-044`：`DisableSync` 只暂停同步并保留本地文档；`Logout` 撤销当前会话；`RevokeDevice` 撤销目标设备；三者必须使用不同确认文案与结果，不得共用模糊的“清除数据”按钮。
- `LFS-087`：Sign in with Apple 的服务端验证配置（Apple Team ID、Key ID、Service ID/App ID、返回 URL、私钥引用与 JWKS 缓存）必须显式配置并 fail closed；JWKS 拉取失败、签名/issuer/audience/expiry/nonce 不匹配或授权码交换失败时不得建立会话。服务端只保存 Apple 外部身份的 `(provider=apple, subject)` 唯一关联、公开校验结果与可选 email/email_verified/is_private_email，不得保存或记录原始 identity token、authorization code 或 nonce。
- `LFS-088`：`app_identity` 是 Kshift 账号与外部 provider 的权威关联表：同一 `(provider, subject)` 最多绑定一个 `app_user`，新 subject 可创建账号；已认证用户显式关联 Apple 时，若 subject 已绑定其他用户必须返回结构化冲突。Private Relay email 合法且不作为主键；禁止按 email、姓名或通讯录信息自动合并账号；解绑/删除身份必须另立合同并保证账号仍可恢复。
- `LFS-089`：登录、账号关联与个人同步不得直接写团队 Workspace 成员关系；被邀请者只有通过 `kshift.v1` 的邀请链接接受命令，且在有效服务端会话中被验证为 active `app_user` 后，才能在团队 Workspace 事务中新增 `workspace_member`。邀请链接与 `kshift.sync.v1` 的 vault/同步载荷物理分离，邀请 token 不进入 sync store、日志或遥测。

## 7. `kshift.sync.v1` 协议

### 7.1 兼容与传输

- `LFS-045`：同步服务使用独立 protobuf package `kshift.sync.v1` 与 `KshiftSyncService`，通过 gRPC over HTTP/2 + TLS 传输。既有 `kshift.v1` package、字段编号、RPC 和 `KshiftService` 行为保持不变；旧客户端无需实现新 package。
- `LFS-046`：Stable 要求 TLS 1.3 优先、最低 TLS 1.2 且必须使用 AEAD cipher suite、严格证书主机名校验、deadline、取消传播和有界响应大小；禁止明文 gRPC、gRPC reflection 和任意用户提供的同步 origin。
- `LFS-047`：所有请求大小上限由协议统一限制：单 mutation 加密载荷 1 MiB，单 Push 批次 100 条、总请求 16 MiB，单 Pull 页 100 条或 16 MiB，snapshot 页最大 8 MiB；超限必须返回 `INVALID_ARGUMENT` 或 `RESOURCE_EXHAUSTED`，不得截断文档正文。

### 7.2 消息形状

```proto
syntax = "proto3";
package kshift.sync.v1;

service KshiftSyncService {
  rpc BeginLogin(BeginLoginRequest) returns (BeginLoginResponse);
  rpc CompleteLogin(CompleteLoginRequest) returns (CompleteLoginResponse);
  rpc SignInWithApple(SignInWithAppleRequest) returns (SignInWithAppleResponse);
  rpc RefreshSession(RefreshSessionRequest) returns (RefreshSessionResponse);
  rpc Logout(LogoutRequest) returns (LogoutResponse);

  rpc ListDevices(ListDevicesRequest) returns (ListDevicesResponse);
  rpc RevokeDevice(RevokeDeviceRequest) returns (RevokeDeviceResponse);

  rpc EnableSync(EnableSyncRequest) returns (EnableSyncResponse);
  rpc DisableSync(DisableSyncRequest) returns (DisableSyncResponse);
  rpc GetSyncState(GetSyncStateRequest) returns (GetSyncStateResponse);
  rpc GetVaultKey(GetVaultKeyRequest) returns (GetVaultKeyResponse);

  rpc PushMutations(PushMutationsRequest) returns (PushMutationsResponse);
  rpc PullChanges(PullChangesRequest) returns (PullChangesResponse);
  rpc GetSnapshot(GetSnapshotRequest) returns (GetSnapshotResponse);
}

enum DevicePlatform {
  DEVICE_PLATFORM_UNSPECIFIED = 0;
  DEVICE_PLATFORM_MACOS = 1;
  DEVICE_PLATFORM_IOS = 2;
  DEVICE_PLATFORM_WINDOWS = 3;
}

enum MutationKind {
  MUTATION_KIND_UNSPECIFIED = 0;
  MUTATION_KIND_UPSERT = 1;
  MUTATION_KIND_DELETE = 2;
}

enum SyncStatus {
  SYNC_STATUS_UNSPECIFIED = 0;
  SYNC_STATUS_LOCAL_ONLY = 1;
  SYNC_STATUS_DISABLED = 2;
  SYNC_STATUS_IDLE = 3;
  SYNC_STATUS_SYNCING = 4;
  SYNC_STATUS_OFFLINE = 5;
  SYNC_STATUS_PENDING = 6;
  SYNC_STATUS_UP_TO_DATE = 7;
  SYNC_STATUS_CONFLICT = 8;
  SYNC_STATUS_AUTH_REQUIRED = 9;
  SYNC_STATUS_REVOKED = 10;
  SYNC_STATUS_ERROR = 11;
}

message BeginLoginRequest {
  string provider = 1;              // server-configured provider id
  string redirect_uri = 2;          // installed-app loopback / custom scheme allowlisted by server
  string code_challenge = 3;        // base64url SHA-256(code_verifier)
  string code_challenge_method = 4; // exactly "S256"
}

message BeginLoginResponse {
  string flow_id = 1;
  string authorization_url = 2;     // reserved compatibility path; not used by Kshift Apple-only UI
  string state = 3;
}

message CompleteLoginRequest {
  string flow_id = 1;
  string code = 2;
  string code_verifier = 3;
  string device_name = 4;
  DevicePlatform platform = 5;
}

message CompleteLoginResponse {
  SessionCredentials session = 1;
  Identity identity = 2;
}

message SignInWithAppleRequest {
  string identity_token = 1;              // Apple-issued JWT; never logged
  string authorization_code = 2;          // Apple authorization code; never logged
  string nonce = 3;                       // client-generated raw nonce; never logged
  string device_name = 4;
  DevicePlatform platform = 5;
  bool link_to_authenticated_user = 6;    // requires valid bearer; never merges by email
}

message SignInWithAppleResponse {
  SessionCredentials session = 1;
  Identity identity = 2;
  bool account_created = 3;
  bool apple_identity_linked = 4;
}

message SessionCredentials {
  string access_token = 1;          // opaque; <= 15 min
  string refresh_token = 2;         // opaque; single-use rotating; <= 30 days
  int64 access_expires_at_unix_ms = 3;
  int64 refresh_expires_at_unix_ms = 4;
  string session_id = 5;
  string device_id = 6;
}

message Identity {
  string user_id = 1;
  string display_name = 2;
}

message RefreshSessionRequest {
  string session_id = 1;
  string device_id = 2;
  string refresh_token = 3;
}

message RefreshSessionResponse {
  SessionCredentials session = 1;
}

message LogoutRequest {
  string device_id = 1;
  string session_id = 2;
  bool revoke_device = 3;
}

message LogoutResponse {
  bool device_revoked = 1;
}

message ListDevicesRequest {
  string vault_id = 1;
}

message DeviceSummary {
  string device_id = 1;
  string display_name = 2;
  DevicePlatform platform = 3;
  bool current_device = 4;
  string status = 5;                // active | revoked
  int64 created_at_unix_ms = 6;
  int64 last_seen_at_unix_ms = 7;
}

message ListDevicesResponse {
  repeated DeviceSummary devices = 1;
}

message RevokeDeviceRequest {
  string vault_id = 1;
  string device_id = 2;
  string reason = 3;
}

message RevokeDeviceResponse {
  uint64 new_key_epoch = 1;
}

message EnableSyncRequest {
  string consent_version = 1;
  bool include_local_documents = 2;
  string device_name = 3;
  DevicePlatform platform = 4;
  string local_origin_workspace_id = 5;
}

message EnableSyncResponse {
  string workspace_id = 1;          // user's unique personal Workspace
  string vault_id = 2;
  uint64 key_epoch = 3;
}

message DisableSyncRequest {
  string vault_id = 1;
  string device_id = 2;
}

message DisableSyncResponse {
  SyncStatus status = 1;
}

message GetSyncStateRequest {
  string vault_id = 1;
  string device_id = 2;
}

message SyncState {
  SyncStatus status = 1;
  string vault_id = 2;
  uint64 key_epoch = 3;
  uint64 server_sequence = 4;
  int64 last_success_at_unix_ms = 5;
  bool sync_enabled = 6;
}

message GetSyncStateResponse {
  SyncState state = 1;
}

message GetVaultKeyRequest {
  string vault_id = 1;
  string device_id = 2;
}

message GetVaultKeyResponse {
  uint64 key_epoch = 1;
  bytes data_key = 2;               // 32 bytes; TLS + active device only; memory-only
  bytes nonce_prefix = 3;           // 4 bytes assigned to this device/epoch
}

message SyncEnvelopeV1 {
  uint32 protocol_version = 1;      // must be 1
  string vault_id = 2;              // UUID
  string entity_id = 3;             // stable document/entity UUID
  string entity_kind = 4;           // task | note | project | folder | preference
  MutationKind operation = 5;       // UPSERT | DELETE
  uint64 key_epoch = 6;             // active epoch used for encryption
  bytes nonce_prefix = 7;           // exactly 4 bytes
  uint64 nonce_counter = 8;         // sender durable monotonic counter
  bytes nonce = 9;                  // prefix || big-endian counter; cross-checked
  bytes ciphertext = 10;            // AES-256-GCM ciphertext + 16-byte tag
  string cipher_suite = 11;         // exactly "AES-256-GCM"
  string payload_schema = 12;       // exactly "local-document-v1"
  string origin_device_id = 13;
  int64 client_hlc_physical_ms = 14;
  uint32 client_hlc_logical = 15;
}

message SyncMutation {
  string client_id = 1;
  string command_id = 2;            // UUIDv7
  uint64 device_sequence = 3;       // durable per-device sequence
  optional uint64 base_cloud_version = 4;
  bytes payload_digest = 5;         // SHA-256 of canonical envelope metadata + ciphertext
  SyncEnvelopeV1 envelope = 6;
}

message PushMutationsRequest {
  string vault_id = 1;
  string device_id = 2;
  repeated SyncMutation mutations = 3; // <= 100, ascending device_sequence
}

message PushMutationsResponse {
  repeated MutationResult results = 1;
  uint64 server_sequence = 2;
}

message MutationResult {
  string command_id = 1;
  oneof outcome {
    Applied applied = 2;
    Conflict conflict = 3;
    Rejected rejected = 4;
  }
}

message Applied {
  uint64 cloud_version = 1;
  uint64 server_sequence = 2;
  bool replayed = 3;
}

message Conflict {
  uint64 current_cloud_version = 1;
  SyncEnvelopeV1 current_envelope = 2;
}

message Rejected {
  string code = 1;                  // structured error code; no plaintext payload
  bool retryable = 2;
}

message PullChangesRequest {
  string vault_id = 1;
  string device_id = 2;
  string cursor = 3;                // opaque signed cursor; empty = snapshot first
  uint32 limit = 4;                 // 1..100
}

message PullChangesResponse {
  repeated PullChange changes = 1;
  string next_cursor = 2;
  bool has_more = 3;
  bool snapshot_required = 4;
}

message PullChange {
  SyncEnvelopeV1 envelope = 1;
  uint64 cloud_version = 2;
  uint64 server_sequence = 3;
  bool tombstone = 4;
}

message GetSnapshotRequest {
  string vault_id = 1;
  string device_id = 2;
  string snapshot_id = 3;           // empty on first call
  string page_token = 4;
  uint32 page_size = 5;             // 1..100
}

message GetSnapshotResponse {
  string snapshot_id = 1;
  repeated PullChange entries = 2;
  string next_page_token = 3;
  uint64 snapshot_through_sequence = 4;
}
```

- `LFS-048`：`GET`/`Push` 的服务端授权从已认证会话解析 `actor_id`、`user_id`、`vault_id`、`device_id` 和 Workspace 角色；请求中的 `user_id`/actor/role 不得覆盖认证上下文。`vault_id` 必须归属于当前用户唯一个人 Workspace，且设备状态为 active。
- `LFS-049`：cursor 必须是不透明、完整性受保护的 token，绑定 `vault_id`、`device_id` 与 `server_sequence`；解码失败、过期或 vault/device 不匹配必须返回 `INVALID_CURSOR`，不得当成空同步。`snapshot_required=true` 时客户端必须进入快照重同步，不得继续增量拉取。
- `LFS-050`：`PushMutations` 必须按 `(vault_id, device_id, device_sequence)` 幂等。服务端必须持久化 `payload_digest`、`command_id` 和结果，并原子更新 `sync_device.highest_applied_sequence`；同键同 digest 的重试直接返回原结果（`replayed=true`），同键不同 digest、不同 vault 或不同设备必须 `CONFLICT/INVALID_ARGUMENT` 并保留审计事件。receipt 至少保留 30 天；更旧重放如序列不高于 watermark 必须返回 `ALREADY_APPLIED`，客户端转为拉取最新状态，不得重复写入。
- `LFS-051`：服务端成功响应必须至少包含每个 mutation 的 applied、conflict 或 rejected 结果和新的 `server_sequence`。部分成功允许同批中独立实体成功，但客户端不得把未成功条目从 outbox 删除；所有重试与游标更新必须是幂等的。
- `LFS-052`：服务端收到较旧 `base_cloud_version` 时必须不读写明文、直接返回 `Conflict` 与当前加密 envelope；客户端负责解密、合并或形成 conflict。服务端不得自行用墙钟时间覆盖用户文档。
- `LFS-053`：首次启用同步的 `EnableSync` 必须包含用户可见的 `consent_version`、产品/隐私说明版本、`include_local_documents` 和请求的 `device_name`；缺失或版本不匹配必须返回 `PRECONDITION_FAILED`。`DisableSync` 必须保留已同步文档和本地文档，仅停止后续上传/下载，直到用户显式重新启用。

## 8. 同步状态、重试和快照

- `LFS-054`：客户端同步状态机至少包含：`local_only`（未启用）、`disabled`（用户关闭）、`idle`、`syncing`、`offline`（网络不可用但有本地写入）、`pending`（outbox 非空）、`up_to_date`（cursor 已确认且 outbox 为空）、`conflict`、`auth_required`、`revoked`、`error`。UI 必须显示最后的真实成功同步时间或“尚未同步”，不得把 pending/conflict 显示成已同步。
- `LFS-055`：重试使用有界指数退避加随机抖动，默认基数 1 秒、上限 60 秒、最多 8 次自动重试；网络超时、5xx、`RESOURCE_EXHAUSTED` 和 `UNAVAILABLE` 可重试，`UNAUTHENTICATED`、`PERMISSION_DENIED`、`INVALID_ARGUMENT`、`DEVICE_REVOKED` 和 `KEY_EPOCH_INVALID` 不得盲目重试。用户手动“立即同步”可重置退避但不得跳过登录/设备/权限校验。
- `LFS-056`：Pull 与 Push 的 cursor 更新必须在本地事务中与 outbox ACK、文档密文和 `cloud_version` 一起提交；收到冲突时保留 outbox 条目、保存 remote envelope 到 `conflict_record` 并标记 `conflict_pending=true`，不得覆盖本地草稿或把冲突计为成功。
- `LFS-057`：每当 cursor 过期、服务端 `snapshot_required`、schema 版本升级、密钥 epoch 变化或本地数据库从备份恢复时，客户端必须进入 staging snapshot 流程：完整拉取当前加密 snapshot 到隔离临时区，验证 envelope、AAD、key epoch、schema 和完整性后，再在同一事务中与未同步 outbox 合并。禁止用空 snapshot 清空本地未同步文档。
- `LFS-058`：同步任务必须在同一 vault 上 single-flight；用户切换账号、Workspace、网络状态或登出时必须取消当前任务并丢弃旧上下文响应。取消不得删除已确认的 outbox，也不得把未确认响应标记为失败以外的状态。`GetSnapshot` 的 `snapshot_id` 固定 snapshot 的 `server_sequence`，分页 token 只能向下继续；完成全部分页后才能把 staging 提升为当前投影。

## 9. 冲突与合并协议

### 9.1 版本和 HLC

- `LFS-059`：每个文档维护 `base_cloud_version`（上次成功同步的云端版本）、本地 `local_revision`、最近云端 `cloud_version` 和 `hybrid_logical_clock`。本版使用服务端 per-entity `cloud_version` 乐观 CAS 加 HLC，而非传递完整版本向量；HLC 由 `(physical_ms, logical, device_id)` 组成，收到远端 HLC 时按 `max(local_physical, remote_physical, now)` 推进，同一毫秒内递增 logical，HLC 只用于排序/解释冲突，不决定静默覆盖。
- `LFS-060`：服务端只在 `base_cloud_version == current_cloud_version`（首次上传时两者都为空）时把 mutation 应用到新 `cloud_version` 和递增 `server_sequence`；否则返回冲突。服务端不得用 HLC 或机器时钟决定文档胜负。

### 9.2 自动合并与冲突

- `LFS-061`：客户端拿本地上一基线、当前本地草稿和云端 current envelope 解密后进行三路合并。顶层结构化标量字段（标题、状态、优先级、自然日期、时间块、提醒、循环、路程时间、路径、类型等）可独立合并；当且仅当本地和远端修改的字段互不重叠且无 delete/update 竞争时，生成确定性的 merged payload，并以 current cloud version 为新基线重推。
- `LFS-062`：Markdown 正文、标签集合、负责人集合和其他数组/自由文本字段按整字段处理，不得在无用户确认时做模糊文本合并。双方都修改同一字段且内容不同、双方同时新建同一路径、或一方删除另一方更新时，必须产生 `ConflictRecord` 并进入 `conflict_pending`，保留两份完整密文。
- `LFS-063`：冲突不得静默选择最后写入者。确定性结果只能是：无重叠字段的自动合并、明确的 conflict 状态、用户选择本地/远端/保留两者/手工合并后的新 mutation；自动合并遇到新一轮 CAS 冲突时最多重试 3 次，之后必须进入 `conflict_pending`。用户选择必须留审计元数据（不含正文）并写入新的 `cloud_version`。
- `LFS-064`：删除与更新的并发冲突保留 tombstone 与更新载荷，默认不把任何一方物理丢弃；用户选择“删除”时必须提交新的 delete mutation，选择“恢复”时提交新的 upsert mutation，二者都必须从当前 cloud version 重新 CAS。

## 10. Outbox 与离线恢复

- `LFS-065`：outbox 必须持久化在本地 SQLite，包含 `(device_id, mutation_seq)`、命令 ID、文档 ID、基线版本、操作类型、payload digest、状态、尝试次数和下一次重试时间；`mutation_seq` 只增不减，不能跨设备复用。
- `LFS-066`：本地写入先提交 SQLite，再异步调度同步；UI 保存成功表示本地事务提交，不表示云端已同步。若本地事务失败必须回滚 UI 状态并保留原文档；若网络失败必须保留成功本地状态并展示待同步。
- `LFS-067`：崩溃恢复必须把 `inflight` 恢复到可重试状态并保持原 `device_sequence` 和 payload，以便服务端幂等去重；conflict 条目不得自动转为 pending 重发，直到用户解决或新同步策略确认。
- `LFS-068`：outbox 与冲突记录必须有容量上限和明确的用户可见恢复路径；达到上限时停止新写入或要求用户导出/清理，禁止静默丢弃最早记录。不得无限增长内存队列。

## 11. 服务端持久化与迁移计划

- `LFS-069`：服务端新增 additive migration 时至少创建以下表，并通过外键保证 vault、Workspace、设备和用户归属：

```sql
CREATE TABLE kshift.sync_vault (
  vault_id uuid PRIMARY KEY,
  workspace_id uuid NOT NULL UNIQUE REFERENCES kshift.workspace(id),
  owner_user_id uuid NOT NULL REFERENCES kshift.app_user(id),
  status text NOT NULL CHECK (status IN ('active', 'disabled', 'revoked')),
  current_key_epoch bigint NOT NULL DEFAULT 1,
  server_sequence bigint NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE kshift.sync_device (
  device_id uuid PRIMARY KEY,
  vault_id uuid NOT NULL REFERENCES kshift.sync_vault(vault_id),
  user_id uuid NOT NULL REFERENCES kshift.app_user(id),
  display_name text NOT NULL,
  platform text NOT NULL,
  status text NOT NULL CHECK (status IN ('active', 'revoked')),
  highest_applied_sequence bigint NOT NULL DEFAULT 0,
  created_at timestamptz NOT NULL DEFAULT now(),
  last_seen_at timestamptz,
  revoked_at timestamptz
);

CREATE TABLE kshift.sync_wrapped_key (
  vault_id uuid NOT NULL REFERENCES kshift.sync_vault(vault_id),
  key_epoch bigint NOT NULL,
  kms_key_id text NOT NULL,
  wrapped_key bytea NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now(),
  retired_at timestamptz,
  PRIMARY KEY (vault_id, key_epoch)
);

CREATE TABLE kshift.sync_entity (
  vault_id uuid NOT NULL REFERENCES kshift.sync_vault(vault_id),
  entity_id uuid NOT NULL,
  cloud_version bigint NOT NULL,
  server_sequence bigint NOT NULL,
  key_epoch bigint NOT NULL,
  nonce_prefix bytea NOT NULL,
  nonce_counter bigint NOT NULL,
  nonce bytea NOT NULL,
  ciphertext bytea NOT NULL,
  payload_schema text NOT NULL,
  tombstone boolean NOT NULL DEFAULT false,
  updated_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (vault_id, entity_id),
  UNIQUE (vault_id, key_epoch, nonce)
);

CREATE TABLE kshift.sync_device_nonce_prefix (
  vault_id uuid NOT NULL REFERENCES kshift.sync_vault(vault_id),
  device_id uuid NOT NULL REFERENCES kshift.sync_device(device_id),
  key_epoch bigint NOT NULL,
  nonce_prefix bytea NOT NULL CHECK (octet_length(nonce_prefix) = 4),
  issued_at timestamptz NOT NULL DEFAULT now(),
  retired_at timestamptz,
  PRIMARY KEY (vault_id, device_id, key_epoch),
  UNIQUE (vault_id, key_epoch, nonce_prefix)
);

CREATE TABLE kshift.sync_mutation_receipt (
  vault_id uuid NOT NULL,
  device_id uuid NOT NULL REFERENCES kshift.sync_device(device_id),
  device_sequence bigint NOT NULL,
  payload_digest bytea NOT NULL,
  outcome text NOT NULL,
  result_cloud_version bigint,
  result_server_sequence bigint,
  expires_at timestamptz NOT NULL,
  PRIMARY KEY (vault_id, device_id, device_sequence)
);
```

- `LFS-070`：vault、设备、key epoch、nonce_prefix 分配、entity 写入、device watermark、server sequence 和 mutation receipt 必须在一个 PostgreSQL 事务内提交；幂等重放和冲突不推进 entity version。sync 表不复制任务正文的明文列，不把密文写入 audit body 或业务搜索索引。
- `LFS-071`：迁移只能 additive，保留既有 `workspace`、`workspace_member`、`project`、`task`、`note` 表与 `kshift.v1` RPC；旧服务端不认识 `kshift.sync.v1` 时客户端显示“同步不可用”并保持本地模式，不得删除本地数据。新客户端对不存在的 sync 表/服务返回明确 capability 缺失错误。
- `LFS-072`：migration 前置备份、schema digest、失败回滚、恢复演练继续遵守 [KS-OPS](../specs/operations.md) 和 [Release Contract](release-v0.1.md)。本地 SQLite schema 版本升级必须事务化，遇到比当前二进制更新的 schema 时只读 fail closed 并提示升级 App，不得降级覆盖。
- `LFS-073`：本地导出/备份必须默认加密，manifest 标明加密算法、KDF 参数、schema 版本和完整性摘要；导出文件不得把密钥或 token 写入。删除本地 store 必须经过明确确认并提供平台安全删除说明。

## 12. 日志、遥测与隐私边界

- `LFS-074`：日志和遥测只允许记录随机 ID、状态码、耗时、大小、版本和脱敏设备平台；禁止记录文档标题、Markdown、标签、评论、邮箱、成员名、token、密钥、nonce、AAD、ciphertext 或完整 RPC payload。
- `LFS-075`：崩溃报告默认不附带本地数据库、Markdown 镜像、同步 envelope 或用户目录；用户显式导出诊断时必须经过本地脱敏检查并提示敏感信息风险。
- `LFS-076`：不得增加广告追踪、内容分析、默认遥测上传或第三方 SDK 来读取文档。云同步数据只用于用户明确开启的同步、恢复、设备管理和安全审计。
- `LFS-077`：删除账号、删除云端 Workspace 与删除本机数据是三个不同操作；若产品未来提供账号删除，必须新增合同定义云端 tombstone 保留、备份清理窗口和未同步本地副本处理，不得在本版静默扩大范围。

## 13. 威胁模型

### 13.1 资产

- 本地与云端 Task / Note 标题、Markdown 正文、元数据、标签、负责人和目录结构。
- 本地 `local_device_key`、云端 vault key、KMS KEK、access/refresh token 和设备身份。
- 同步 envelope、cursor、幂等 receipt、设备列表和密钥 epoch。
- 本地 SQLite、平台备份、日志、崩溃报告和导出文件。

### 13.2 对手与缓解

| 威胁 | 对手能力 | 必须缓解 | 残余风险 |
| --- | --- | --- | --- |
| 本地数据库窃取 | 获取设备磁盘或备份文件但无当前用户安全存储 | AES-256-GCM 记录加密；key 仅存 Keychain/DPAPI；应用数据保护 | 同用户会话恶意软件、root/内核攻击、已解锁设备被接管 |
| Keychain/DPAPI 暴力或跨用户访问 | 其他本机用户或离线复制 | OS 访问控制、`ThisDeviceOnly`、不设固定测试 key、密钥失败 fail closed | 平台密钥服务或管理员权限被攻陷 |
| nonce 重用导致 GCM 失效 | 并发/崩溃/回滚 | 每设备唯一 prefix、持久化单调 counter、发送前持久化、密钥 epoch 隔离 | RNG/存储损坏或恶意客户端实现 |
| 传输窃听或篡改 | 网络中间人 | TLS 1.2+ AEAD / 优先 1.3、证书与主机名校验、mTLS/短时会话可选、deadline 与大小上限 | 客户端设备本身被控制、错误信任根配置 |
| 云端数据库/备份窃取 | 只获得 DB/对象存储 dump，无 KMS 权限 | sync payload AES-256-GCM；vault key 由 KMS 包装；密钥与密文分域；备份加密 | KMS 权限被滥用、内存中解密进程被攻陷 |
| 跨账号/跨 Workspace 越权 | 伪造 vault/workspace/device/actor | 服务端从会话解析主体；vault owner=personal workspace owner；所有写入校验设备 active 与 epoch | 认证系统或 KMS 管理员被攻陷 |
| 设备撤销后继续读取新数据 | 被撤销设备保留旧 token/密钥 | 撤销 token、active=false、新 epoch/新 vault key、拒绝旧 epoch 写入；客户端清空内存密钥 | 撤销前已下载数据无法远程收回，本地磁盘拷贝仍可能留存 |
| 重放与幂等冲突 | 重放 mutation 或替换 payload | `(vault_id, device_id, device_sequence)` 唯一；payload digest；同键异内容拒绝；cursor 签名绑定 | 数据库管理员篡改历史审计需额外检测 |
| 日志/崩溃泄漏 | 读取日志或崩溃附件 | 禁止敏感字段进入日志、错误与遥测；测试断言脱敏 | 操作系统崩溃 dump 需依赖平台保护 |
| 错误冲突覆盖 | 并发更新/删除、时钟偏差 | 服务端 CAS、HLC 排序、三路合并、ConflictRecord、保留双方完整密文 | 用户长期不处理冲突会阻塞该文档同步，但不得丢失内容 |
| 云服务/KMS 不可用 | 网络、KMS 或区域故障 | 本地继续可用；sync fail closed；outbox 保留；有界重试；恢复演练 | 云端恢复时间受运维备份 RPO/RTO 约束 |

### 13.3 不在本版保证范围

- 不防御已控制当前用户会话、root/内核、调试器或恶意客户端的对手。
- 不承诺对恶意云管理员、KMS 管理员或服务器代码执行者的端到端零知识。
- 不把云同步当作唯一备份或灾难恢复副本；用户仍应保有平台加密备份/导出能力。
- 不保证设备撤销后的远程擦除；撤销只阻止新访问和新 epoch 解密。

## 14. Capability、FFI、CLI 与 MCP 计划

- `LFS-078`：实现前必须在 `capabilities/catalog.v1.json` 登记本地身份/存储、登录会话、设备管理、同步开关、push/pull、冲突读取与解决、密钥轮换等 capability；每个写能力声明幂等、确认、恢复和错误码，并同步 `capabilities/ui-map.v1.json`、平台边界检查和跨适配器测试。
- `LFS-079`：SwiftUI 和 Windows gpui 只能通过 `kshift-ffi` typed JSON 调用本地存储与同步；FFI 不向 UI host 暴露原始数据库连接、vault key、local_device_key、token 或未加密的跨账号缓存。平台安全存储桥接只能把密钥交给 Rust 内核使用。
- `LFS-080`：CLI 可以提供 `sync status`、显式 `sync enable`、`sync run` 和 `device list/revoke`，但必须要求交互确认或显式非交互确认参数，输出脱敏状态；CLI 不得提供“无确认上传本地全部数据”的默认行为。
- `LFS-081`：MCP 对同步写、登录、登出、设备撤销、密钥轮换和冲突提交必须 `forbidden`；只允许在具备 active capability、授权和脱敏白名单时读取 `sync.status` 等只读状态。
- `LFS-082`：`kshift.sync.v1` 的 RPC 和消息必须纳入 `buf lint`、breaking-change 检查、golden fixture、client/FFI 解析测试与 capability catalog binding。`kshift.v1` 的任何变更继续遵守原有兼容规则。

## 15. 验收入口

实现 Issue 必须在真实平台和自动化中证明以下矩阵，未运行项必须写明原因。

| 场景 | 必须证据 |
| --- | --- |
| 无配置首次启动 | macOS / iOS / Windows：无 endpoint/CA/token 仍进入本地个人 Workspace；创建、编辑、重启恢复 Task / Note |
| 本地加密 | 磁盘扫描无明文标题/正文/标签；SQLite 文件、WAL、临时文件与导出均受保护；Keychain/DPAPI 中只有 key item |
| 密钥失败 | Keychain/DPAPI 缺失、损坏、权限拒绝、store 复制到另一设备均 fail closed，不覆盖原文件 |
| 登录与显式同步 | 登录成功但未确认不同步；确认后创建个人 vault；重复点击/重试只上传一次 |
| 离线队列 | 断网、超时、崩溃恢复、重复响应、部分失败后最终一致；UI 不伪装已同步 |
| 冲突 | 双端修改不同字段自动合并；同字段、Markdown、删除/更新竞争产生 ConflictRecord 并保留双方；用户选择产生新 cloud version |
| 跨设备恢复 | 第二台设备登录/授权后恢复当前 epoch 数据；没有账号权限的会话不能读取 |
| 密钥轮换与撤销 | 撤销设备后旧 token 和新请求失败；新 epoch 数据旧设备不能解密；KMS 重包装与恢复演练通过 |
| 登出/切换 | 登出后云端 token/内存密钥清除，游客本地数据保留；切换账号/Workspace 不串数据 |
| 日志脱敏 | 单元/集成测试断言日志、错误和崩溃附件不含正文、token、key、nonce、AAD、ciphertext |
| 兼容 | `kshift.v1` 旧客户端、team Workspace 与 GitHub 路径无回归；旧服务端缺 sync 能力时本地模式可用 |

## 16. 变更与回滚

改变加密算法/参数、nonce 规则、密钥存储、vault key 层级、wire package、冲突语义或登录/设备生命周期必须先建立新的 Research/Task Issue，更新本文件和 Active Spec，并完成安全评审。

回滚只能使用上一版合同/软件，不得把已加密文档降级为明文或删除未同步 outbox。关闭云同步必须保留本地游客行为与已同步数据的可恢复路径；生产迁移必须 additive，并在回滚前完成数据库备份与恢复验证。
