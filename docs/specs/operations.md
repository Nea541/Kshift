---
slug: /specs/operations
title: KS-OPS Kshift 运行与运维规范
type: standard
status: active
updated: "2026-12-25"
owner: "@wyz541"
keywords:
  - 安全
  - 容量
  - 备份
  - 恢复
  - 部署
  - 本地加密
description: 定义 Kshift 的内网安全、本地与云端加密、出站集成、授权、容量、备份、恢复、迁移和部署规则。
---

# KS-OPS Kshift 运行与运维规范

> 结论：Kshift 只在内网提供入站服务；受控 GitHub API 出站访问不等于公网暴露。个人游客数据以 AES-256-GCM 加密保存在本机，密钥进入平台安全存储；个人云端同步以 KMS 包装的 vault key 加密同步载荷。数据库使用最小权限角色。备份使用一致性快照，恢复必须进入临时数据库并检查业务不变量。

## 1. 适用范围

本 Spec 约束安全、隐私、本地与云端加密、出站集成、授权、容量、备份、恢复、数据库部署和运维入口。

GitHub 认证、secret 和同步细节见 [KS-INT](integration.md)。本地优先存储、加密 envelope、KMS 包装和威胁模型见 [Local-First Sync Contract](../contracts/local-first-sync-v1.md)。调用链、缓存和数据库角色实现见 [KS-ARCH](architecture.md)。Release 程序和签名门禁见 [KS-RELEASE](release.md)。

## 2. 运行和数据库边界

| 项目 | 首版决策 |
| --- | --- |
| PostgreSQL | 18.x 最新可用 minor |
| 数据库位置 | 与 Rust server 同机 |
| 数据库监听 | loopback 或 Unix socket |
| Server 监听 | 内网接口 |
| 外部出站 | 仅 server 访问显式 allowlist 的 GitHub HTTPS API |
| 备份格式 | `pg_dump --format=custom --no-owner --no-acl` |
| 恢复格式 | `pg_restore` 到临时数据库 |
| 初始 RPO | 4 小时 |
| 初始 RTO | 4 小时 |

Migration 默认只向前。Migration 前必须创建备份。PostgreSQL minor 必须进入 Release manifest、健康检查和备份元数据。

## 3. 备份与管理功能

- `FR-OPS-001`：Admin 必须可以查看备份状态。
- `FR-OPS-002`：Admin 必须可以执行恢复演练。
- `FR-OPS-003`：受限数据库管理必须使用只读查询，或使用受审计的受控操作。
- `FR-OPS-004`：服务必须支持 `launchd` 启动、健康检查和日志轮转。
- `FR-OPS-005`：迁移前必须创建备份。

## 4. 安全与隐私

- `SEC-001`：服务只在内网提供。
- `SEC-002`：服务禁止直接暴露到公网。
- `SEC-003`：Server 证书 SAN 必须覆盖内网 DNS 名称和 loopback 名称。
- `SEC-004`：Stable gRPC 必须使用 TLS。禁止明文。
- `SEC-005`：客户端 token 必须放入 gRPC metadata。
- `SEC-006`：token 禁止进入 URL、日志、崩溃报告和 Release 资产。
- `SEC-007`：所有 RPC 必须有 deadline。
- `SEC-008`：客户端取消必须传递到服务端。
- `SEC-009`：Stable 禁止启用 gRPC reflection。
- `SEC-010`：健康检查继续启用。
- `SEC-011`：所有 unary message、event、snapshot 和附件必须有显式大小上限。具体值见 `CTR-008` 至 `CTR-011`。
- `SEC-012`：每个请求必须执行鉴权和项目级授权。
- `SEC-013`：Server 必须拒绝客户端提供的 role 或 permission。
- `SEC-014`：日志必须使用 request、project、client 和 command 标识。
- `SEC-015`：日志禁止记录 token、数据库密码、完整敏感请求体和附件内容。
- `SEC-016`：团队与 GitHub 集成的首版受控内网使用本地 bearer token（[#173](https://github.com/wyz541/Kshift/issues/173)，DEC-017）。每个用户独立签发由密码学安全随机源生成的高熵 token，不得共享。服务器认证文件只保存 SHA-256 hash 到用户 ID 的映射，不保存原始 token。gRPC 使用 TLS，服务端按用户和项目角色授权。个人空间登录与设备会话按 [Local-First Sync Contract](../contracts/local-first-sync-v1.md) 和 `INT-LFS-001` 至 `INT-LFS-011` 实现，不得复用团队 bearer 文件或扩大团队权限；生产交互式登录仅使用 Sign in with Apple。
- `SEC-017`：通过受控渠道交付原始 token；启动环境仅作当前启动传递，不是长期凭据库。Unix 认证文件必须为运行服务的账户持有、精确 `0600` 的普通文件；以绝对物理路径配置。服务启动时核验文件属主和 mode，以及父目录由 root 或服务账户持有、不得由 group/other 写入；部署时还须检查额外 ACL，防止未授权账户读取或替换文件。
- `SEC-018`：轮换时为同一用户签发新 token 并删除其原摘要，不保留重叠凭据；撤销时删除对应摘要，账号离职时同时停用该用户及其项目访问。泄漏时优先撤销，不等正常轮换。认证文件只在启动时读取；先停服并确认旧进程退出、旧订阅终止，再原子替换文件并启动。验证旧 token 的新请求和重连均被拒绝；不得在回滚中重新启用已泄漏或撤销的 token。参见[本地凭据运行手册](../runbooks/local-bearer-tokens.md)。
- `SEC-019`：GitHub API 出站只能由服务端 adapter 向显式 allowlist 的 HTTPS origin 发起，并校验证书、API version 和 repository scope。出站能力不得要求、暗示或授权任何公网入站监听。
- `SEC-020`：Workflow Automation workload executor 必须使用与人类用户不同的 executor auth file、server auth 记录、principal 和 service actor。受信 launcher/system service manager 负责读取可撤销的高熵 executor bearer，核验凭据文件绝对物理路径、root owner、精确 `0600`、root-owned 父目录（精确 `0700`，无额外 ACL）和凭据文件额外 ACL；launcher 以隔离 Python `-I` 启动，核验 launcher、ACL helper、可信目录和 executor 的 owner/mode/ACL，拒绝 SUID/SGID；Linux 上拒绝 file capabilities、设置并验证 `NoNewPrivileges`，优先用 `setresgid/setresuid` 清空 saved IDs；完成权限降级后只通过继承的 `KSHIFT_AUTOMATION_TOKEN_FD`（>=3）传给 executor，executor 不直接打开或读取文件并独立验证非 root 身份、空 supplementary groups 和 `NoNewPrivs`。服务端 automation mapping 文件由服务用户持有、精确 `0600`，只保存 bearer 的 SHA-256 到 automation principal 映射，不保存明文；Linux 自动化环境文件必须是 root-owned、精确 `0600` 的普通非 symlink 文件，无 ACL，只允许 HTTPS endpoint、绝对 CA 路径和可选 TLS domain；不得用 systemd `EnvironmentFile=` 在 launcher 校验前预注入。数据库、日志、审计和 MCP 均不得保存 bearer。轮换/撤销必须先停止旧 executor、确认旧连接消失、原子替换 executor 文件和服务端摘要并重启。普通用户 bearer、MCP、GUI 会话和 CLI 不得读取 executor auth file 或复用其 bearer。
- `SEC-021`：Workflow Automation gRPC service 只有在 TLS 已配置、`KSHIFT_WORKFLOW_AUTOMATION_ENABLED=true` 且 `KSHIFT_WORKFLOW_AUTOMATION_AUTH_FILE` 通过服务用户 owner/精确 `0600` 校验时才注册。没有项目 policy 时仍默认关闭；服务不得通过公网入站、MCP、GUI 或普通 CLI 暴露。

- `SEC-022`：个人本地 store 的敏感文档内容必须使用 AES-256-GCM 加密；nonce 由设备唯一 prefix 与持久化单调 counter 组成，AAD 绑定 store、document、类型与本地 revision。local device key 只能存 Keychain（ThisDeviceOnly、禁止 iCloud 同步）或 Windows DPAPI / Credential Manager，禁止明文文件、Preferences、SQLite、日志或崩溃附件。
- `SEC-023`：个人云端 sync vault 的 256-bit data key 必须由 KMS 256-bit KEK 以 AES-256-GCM 包装，数据库只存 wrapped key、KMS key ID 和 epoch。KMS KEK 至少每年轮换；设备撤销、会话失陷或安全事件必须创建新 key epoch，新写入只能使用新 epoch，旧 epoch 变为 decrypt-only。具体 envelope 与表结构见 [Local-First Sync Contract](../contracts/local-first-sync-v1.md)。
- `SEC-024`：`kshift.sync.v1` 必须使用 TLS 1.2+ AEAD（优先 1.3）、严格主机名校验、deadline、请求/响应大小上限和短时 access token + rotating refresh token；撤销设备后必须立即拒绝 token 刷新、同步读取和新 epoch 解密。产品不得宣称可以远程抹除旧设备已下载数据。
- `SEC-025`：本地与云端日志、遥测、错误、崩溃报告和诊断附件禁止包含标题、Markdown、标签、成员信息、token、密钥、nonce、AAD、密文或完整同步载荷。日志脱敏必须有自动化负向测试；数据库备份与对象存储不得保存可读明文同步内容。
- `SEC-026`：本版个人同步威胁模型以 [Local-First Sync Contract](../contracts/local-first-sync-v1.md) 第 13 节为准：保护本地磁盘、平台备份、传输、云端数据库/对象存储和备份的机密性与完整性，防止未授权账号、跨 Workspace 与被撤销设备读取；不宣称对恶意服务端/KMS 管理员提供端到端零知识，也不防御已控制当前用户会话、内核或调试器的攻击者。
- `SEC-027`：Workspace 邀请链接 token 必须使用 CSPRNG 高熵生成，数据库、审计、日志、telemetry 与错误只允许保存 SHA-256 摘要或随机 invite ID；原始 token 只在创建响应的可复制链接中返回一次。链接固定 7 天过期、单次接受、可撤销，服务端必须拒绝过期/撤销/重用/并发接受；邀请 URL 不接入分析或外部日志，禁止发邮件和按用户目录/通讯录/Apple ID 搜索。
- `SEC-028`：Sign in with Apple 的 Apple Developer/Team/Key/Service ID 配置和凭据只存放在服务端 OS secret store 或以运行账户精确 `0600` 文件挂载；服务端验证 Apple JWKS issuer、audience、签名、expiry、nonce 与授权码，JWKS 拉取失败时 fail closed。Apple token、authorization code、nonce、refresh/access token 不得写入日志、审计正文、崩溃报告、telemetry 或 Git；Private Relay 按合法身份处理，邮箱不可作为自动合并键。

## 5. 并发与容量

| 资源 | 首版目标 | 2 倍发布测试 |
| --- | ---: | ---: |
| 已连接客户端 | 50 | 100 |
| 同时编辑用户 | 20 | 40 |
| 并发写事务 | 8 | 16 |
| 并发事件流 | 32 | 64 |
| 并发 RPC | 100 | 200 |

- `CAP-001`：每个客户端最多 4 个并发 unary RPC。
- `CAP-002`：每个客户端最多 1 个事件流。
- `CAP-003`：Server 必须使用 semaphore 和 tower layer 限制连接、RPC、写事务和事件流。
- `CAP-004`：写事务超时为 10 秒。
- `CAP-005`：命令 deadline 必须大于写事务超时。
- `CAP-006`：超过容量时返回 `RESOURCE_EXHAUSTED`。
- `CAP-007`：队列必须有界。
- `CAP-008`：2 倍负载测试持续至少 30 分钟。
- `CAP-009`：测试必须记录 CPU、内存、连接数、事务等待、事件延迟和重连次数。
- `CAP-010`：发布门禁要求无崩溃、无内存无界增长、无丢事件和无静默覆盖。
- `CAP-011`：Automation policy 必须有项目级最大执行次数、频率、并发未完成 intent、允许 binding 范围和到期时间；达到限制返回 `RESOURCE_EXHAUSTED` 或 `failed_precondition`，不得排队放大。暂停 policy、撤销 principal/bot、DB/TLS 故障或 provider 撤权必须抑制新 execute；恢复后不得自动复活旧 intent。

## 6. 备份与恢复

- `BKP-001`：使用 `pg_dump --format=custom --no-owner --no-acl` 创建全量备份。
- `BKP-002`：每 4 小时创建一次备份。
- `BKP-003`：每次 migration 和 Stable Release 前必须创建备份。
- `BKP-004`：保留 42 个四小时备份。
- `BKP-005`：保留 12 个周备份。
- `BKP-006`：保留 12 个月备份。
- `BKP-007`：备份必须加密后复制到开发机之外。
- `BKP-008`：备份必须记录 PostgreSQL 版本、schema version、source commit、大小和 SHA-256。
- `BKP-009`：备份必须使用一致性快照。禁止复制正在写入的数据库目录。
- `BKP-010`：恢复必须进入临时数据库。
- `BKP-011`：恢复后必须检查 schema、外键、唯一性、引用和业务不变量。
- `BKP-012`：每月执行一次恢复演练。
- `BKP-013`：Stable Release 必须保留恢复证据。
- `BKP-014`：初始 RPO 和 RTO 均为 4 小时。
- `BKP-015`：离机加密备份 provider 仍为 `pending`。备份与恢复负责人 `@wyz541` 须在 **2026-12-18** 前复核并记录 provider 决策（[#173](https://github.com/wyz541/Kshift/issues/173)，DEC-025；交付 [#182](https://github.com/wyz541/Kshift/issues/182)）。在此之前每 4 小时保留本机加密备份作为临时兜底；本机副本或本机恢复不能证明离机存储、月度恢复演练或灾难 RPO/RTO 达标，也不豁免 `BKP-007`、`BKP-012`。
- `BKP-016`：个人 sync vault 的备份只包含 opaque ciphertext、wrapped vault key、KMS key ID、epoch 和同步元数据，不能把 KMS KEK 或明文 vault key 写入同一备份。恢复必须验证 KMS 授权、重新解包当前 active epoch，并覆盖 entity/ciphertext 完整性、cursor 与冲突记录；KMS 不可用时恢复必须 fail closed，不得退回明文副本。

## 7. 关联合同

- [Protocol Contract](../contracts/protocol-v0.1.md)：TLS、认证 metadata、deadline、取消、大小上限和错误映射。
- [Local-First Sync Contract](../contracts/local-first-sync-v1.md)：本地 AES-256-GCM、Keychain/DPAPI、KMS 包装、密钥轮换、设备撤销、同步与威胁模型。
- [GitHub Integration Contract](../contracts/github-integration-v1.md)：GitHub App/user authorization、secret reference、权限交集和同步状态。
- [Release Contract](../contracts/release-v0.1.md)：数据库版本、migration digest、备份和恢复证据。

## 8. 验收入口

- PostgreSQL 集成测试：`cargo test --workspace`，并设置 `TEST_DATABASE_URL`。
- 本地优先加密与同步安全验收：[Feature #598](https://github.com/wyz541/Kshift/issues/598)、[Task #599](https://github.com/wyz541/Kshift/issues/599)、[Local-First Sync Contract](../contracts/local-first-sync-v1.md)。
- 恢复演练：`./scripts/recovery-test.sh`
- 运维单元测试：`python3 -m unittest discover -s ops/tests`
- R4/R5 检查：`./scripts/check-r4-r5.sh`
- 迁移来源：[ADR-0004](../adr/0004-postgresql18-single-host.md)

## 9. 变更和回滚

改变本地加密、KMS/密钥层级、账号登录边界、威胁模型、安全边界、容量目标、备份格式、恢复程序或数据库版本时，必须先建立 Research 或 Task Issue。

回滚使用 Git 中上一版 Active Spec。数据库回滚默认只向前；需要逆向 migration 时，先建立独立 Issue 并保留备份证据。安全回滚不得关闭本地加密、删除未同步 outbox 或恢复已撤销 token。
