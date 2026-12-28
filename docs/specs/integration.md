---
slug: /specs/integration
title: KS-INT Kshift GitHub 集成规范
type: standard
status: active
updated: "2026-12-25"
owner: "@wyz541"
keywords:
  - GitHub
  - 集成
  - 事实源
  - 同步
  - 权限
  - 仓库映射
  - 本地登录
description: 定义 Kshift 账号登录与加密同步边界，以及首版 GitHub 集成、认证、事实源、同步、权限、secret、读取和写入边界。
---

# KS-INT Kshift GitHub 集成规范

> 结论：Kshift 账号登录用于可选的个人空间加密同步，身份与设备由服务端会话解析；云同步默认关闭且与团队权限隔离。团队成员资格和 GitHub 集成仍以服务端权威会话与授权为准。首版只集成 GitHub，GitHub 保持 GitHub 自有对象的来源权威；Kshift 保存有界投影并拥有项目映射、本地关系和同步状态。

## 1. 适用范围

本 Spec 约束 Kshift 账号登录、加密同步的认证边界，以及 Kshift 与 GitHub 的认证、出站网络、项目与仓库映射、事实源、权限交集、同步、新鲜度、secret、读取范围和写入范围。

本 Spec 只把 GitHub.com 纳入首版交付；GHES 保持接口兼容但不作为首版发布门禁。GitHub 对象在 Kshift 中的呈现仍受 [KS-UI](ui.md) 约束。调用链仍受 [KS-ARCH](architecture.md) 约束。安全部署仍受 [KS-OPS](operations.md) 约束。项目、任务和关系的本地语义仍受 [KS-DOMAIN](domain.md) 约束。版本化数据与协议兼容边界见 [GitHub Integration Contract](../contracts/github-integration-v1.md)。

## 2. 认证和网络边界

- `INT-AUTH-001`：GitHub-backed 项目的服务端读取默认使用 GitHub App installation access token。App 必须只申请读取和后续写入范围所需的最小 repository permissions。
- `INT-AUTH-002`：每个访问 GitHub-backed 项目的 Kshift 用户必须完成 GitHub App user authorization；该授权用于验证用户对目标仓库的实际访问权限，并为未来用户归因写入提供身份基础。没有有效用户授权时不得读取 GitHub-derived 数据。
- `INT-AUTH-003`：Fine-grained PAT 只能用于本地诊断或一次性迁移，禁止作为产品长期认证方式。禁止在客户端分发 GitHub App installation token、GitHub 用户 token 或 App private key。
- `INT-AUTH-004`：GitHub App private key、App JWT、client secret、webhook secret、installation token、GitHub 用户 token、GitHub OAuth authorization code、`state` 和 PKCE verifier 只能由 `kshift-server` 的 GitHub integration service 在其有效窗口内使用。原始 secret 禁止进入 UI、日志、崩溃报告、审计正文、URL、测试夹具或 Git；GitHub OAuth code、state 和 verifier 使用后必须立即失效。Kshift 账号登录的会话规则见 2.1。
- `INT-AUTH-005`：GitHub.com 的 web base 为 `https://github.com`、REST base 为 `https://api.github.com`、GraphQL endpoint 为 `https://api.github.com/graphql`。GHES 只能通过管理员显式配置的 web/REST/GraphQL base 和 capability profile 启用，设计兼容基线为 3.18；低版本必须独立资格验证。禁止用户提交任意回调地址或 API origin。
- `INT-AUTH-006`：connection 必须区分 `configuring`、`active`、`unauthorized`、`disabled` 和 `error`。installation 撤销、权限不足、用户授权撤销或 repository allowlist 变化必须使相关缓存访问失效。
- `INT-AUTH-007`：用户授权必须保存 `active`、`reauth_required` 或 `revoked` 状态、access/refresh expiry 和 granted permissions，并启用 expiring user token。刷新必须按 `(Kshift user, host)` single-flight、原子替换旋转后的 refresh token；并发旧 refresh token、`invalid_grant` 或重新授权要求必须立即使该用户状态进入 `reauth_required` 并要求重新连接。
- `INT-AUTH-008`：v1 每个 Kshift 用户在每个 GitHub host 最多关联一个 GitHub identity，一个 GitHub identity 也不能关联多个 Kshift 用户。重新授权到不同 GitHub account 必须先撤销旧关联、清除缓存并重新完成权限校验。
- `INT-AUTH-009`：Workflow Automation 的 Discussion 写回使用独立、最小权限、可撤销的 GitHub App/bot service identity。该身份只绑定 policy allowlist 内的 repository binding，只可执行契约允许的 Discussion comment writeback；不得借用人类 OAuth refresh token、普通用户 bearer 或交互式 CLI 会话。Bot 的 App installation、repository allowlist、policy/principal 和 credential version 必须分别可审计。
- `INT-AUTH-010`：Automation principal 与 GitHub bot identity 分开撤销但必须成对校验。撤销 automation principal、暂停/过期 policy、撤销 App installation、移除 repository allowlist 或轮换 bot credential 后，新 writeback 立即 fail closed；已进入 `unknown` 的 operation 只能按既有 operation identity 只读 reconcile，不得以新 bot 身份盲目重发。

- `INT-NET-001`：GitHub API 请求必须由 `kshift-server` 内的出站适配器发起，并经过唯一 Core Runtime 的应用用例、授权和审计边界。UI host 和客户端禁止直接调用 GitHub API。
- `INT-NET-002`：允许 Kshift server 主动访问受控 GitHub API，但不改变 [KS-OPS](operations.md) 的入站边界；Kshift server 仍禁止直接暴露到公网。
- `INT-NET-003`：Webhook 不是首版正确性依赖。GitHub.com 无法到达内网 server 时不得为此开放入站端口。未来启用时必须另立 Research 或 Task，批准 DMZ relay、来源验证、持久化和运维责任。
- `INT-NET-004`：受控 relay 只能把已验证的 delivery 当作“尽快拉取”的触发信号。GitHub API 拉取结果仍是事实源；重复、乱序、漏投或伪造的 delivery 不得直接改写对象投影。

## 2.1 本地优先账号登录与同步边界

- `INT-LFS-001`：Kshift 账号的交互式登录只使用 Sign in with Apple。macOS/iOS 必须通过 AuthenticationServices 的 `ASAuthorizationAppleIDProvider` / `ASAuthorizationController` 获取签名 identity token、authorization code 与每次登录随机 nonce；客户端只把这些材料经 TLS 发往 `kshift-server`，服务端验证 Apple issuer、audience、签名、expiry、nonce 与授权码后才建立会话。禁止密码或第二 provider；Apple token、authorization code、nonce 和 session token 不得进入日志、URL、遥测、崩溃报告或 Git，服务端配置缺失时必须 fail closed。
- `INT-LFS-002`：服务端签发高熵 opaque access token（不超过 15 分钟）和 single-use rotating refresh token（不超过 30 天），只保存摘要、设备 ID、会话 ID、有效期与撤销状态。刷新按 `(device_id, session_id)` single-flight；旧 refresh token 重放必须撤销整个设备会话。客户端 token 只存 Keychain / Windows Credential Manager。
- `INT-LFS-003`：所有 `kshift.sync.v1` RPC 必须从已认证会话解析 `user_id`、`actor_id`、`device_id`、`vault_id`、Workspace owner 和角色；客户端自报主体、角色、owner 或 Workspace 关系不得成为授权依据。vault 只能绑定该用户唯一 personal Workspace，跨账号和跨 Workspace 访问返回 `PERMISSION_DENIED` 且不得泄露对象存在性。
- `INT-LFS-004`：用户必须显式调用并确认 `EnableSync`（含 `consent_version` 和上传范围）后才允许上传本地文档；`DisableSync`、登出和设备撤销不得删除本机游客数据。服务端不得在登录、刷新 token 或后台读取时隐式开启同步或上传。
- `INT-LFS-005`：同步网络失败、deadline、取消、`UNAVAILABLE`、`RESOURCE_EXHAUSTED` 和 5xx 使用有界退避与幂等重试；认证失败、权限拒绝、设备撤销、cursor 无效和 key epoch 不匹配必须 fail closed 并映射为稳定结构化错误，不得无限重试或降级明文。
- `INT-LFS-006`：`RevokeDevice`、`Logout`、refresh token 重放或管理员安全事件必须立即使相关会话/设备失效；设备撤销必须触发新的 vault key epoch，使被撤销设备不能解密或写入新 epoch 数据。撤销不能追溯删除已在本机下载的数据，产品与 API 文案不得宣称远程抹除。
- `INT-LFS-007`：Kshift 账号登录与个人同步不得改变 GitHub App installation、GitHub 用户授权、团队 Workspace 成员或 ProjectMember 权限。个人同步 vault 不得被用于 GitHub writeback、成员邀请、项目共享或跨 Workspace 授权。
- `INT-LFS-008`：同步写、登录、登出、设备撤销、密钥轮换和冲突提交的 MCP exposure 必须为 `forbidden`；CLI 只能提供显式确认的同步/管理命令和脱敏输出。任何 adapter 不得绕过 `kshift.sync.v1` 的授权、幂等和设备状态检查。
- `INT-LFS-009`：`kshift.sync.v1` 必须使用 TLS 1.2+ AEAD（优先 TLS 1.3）、严格证书校验、deadline、取消传播和有界请求/响应；禁止明文 gRPC、gRPC reflection、任意用户提交的同步 origin 和无上限 retry。具体消息、错误码与大小限制见 [Local-First Sync Contract](../contracts/local-first-sync-v1.md)。
- `INT-LFS-010`：Workspace 邀请链接的接受必须依赖已认证的 active `app_user`（生产环境由 Sign in with Apple 建立）；链接 token 仅是邀请能力，不是登录凭据，不得绕过登录、Workspace 角色矩阵、active 状态或服务端事务。邀请链接的原始 token 只在创建响应出现一次，服务端只存摘要；UI、FFI、CLI、MCP 与日志不得把链接 token 当作用户搜索或成员写入授权。
- `INT-LFS-011`：Sign in with Apple 的稳定 subject 是外部身份主键；已绑定 subject 跨 Kshift 用户必须冲突，已认证用户必须在显式关联动作中完成绑定，禁止按邮箱或 Private Relay 地址自动合并。Apple 登录本身不改变团队 Workspace 成员关系；只有被邀请者显式接受有效链接后，服务端 Workspace 事务才能写入 `workspace_member`。

## 3. 项目和仓库映射

- `INT-MAP-001`：GitHub repository 的稳定身份必须使用 `host + repository_id`。`owner/name` 只作为可变化显示名和当前 API 路径，不得作为唯一键。
- `INT-MAP-002`：首版一个 Kshift 项目最多绑定一个 GitHub repository；一个 repository 在同一 Kshift 部署中最多绑定一个项目。纯本地项目允许零个 repository 绑定。
- `INT-MAP-003`：重复导入已绑定的 repository 必须打开或复用既有项目，不得创建第二个项目或第二份同步游标。多仓库项目和跨仓库工作列表推迟到后续 Decision Issue。
- `INT-MAP-004`：绑定必须由管理员显式确认，并记录 repository identity、connection、创建者和时间。禁止只按标题、URL 相似度或默认分支自动建立绑定。
- `INT-MAP-005`：import 是“创建或复用项目 + 创建或复用 repository binding + 启动 backfill”的单一可观察流程。任一步失败时项目必须显示明确状态，不得伪装为已完成导入。
- `INT-MAP-006`：Issue、Discussion 和 Pull Request 可作为带 `source_type` 与 stable external identity 的项目工作项进入统一列表；Commit 默认是仓库上下文和关联证据，不得仅因出现在同一分支就自动生成工作项。
- `INT-MAP-007`：v1 不读取或写入 GitHub Projects/Project fields。Kshift workflow status、priority 和 rank 属于 Kshift local overlay；GitHub Project 导入必须另建 Decision Issue 和合同变更。

### 3.1 导入用户闭环

- `INT-IMPORT-001`：GitHub 导入必须由 `kshift-server` 完成 authorization status、Repository 候选过滤、项目创建、stable binding 和首次回填调度。UI 只能通过 `kshift-ffi` typed client 读取候选和有界状态，禁止直接访问 GitHub HTTP。
- `INT-IMPORT-002`：Repository 候选必须同时满足 Kshift 管理员权限、App installation operation permission 和当前用户 GitHub repository permission；被拒绝的 Repository 不得出现在候选列表中。
- `INT-IMPORT-003`：导入以 `(host, repository_id)` 去重。同一 Repository 已存在 active binding 时，server 必须返回已有项目与 binding，不得创建第二个项目、第二个 Tab 或第二个 active binding。
- `INT-IMPORT-004`：新项目与 binding 必须在同一事务中提交；首次回填只能异步推进。`accepted`、`backfilling`、`pending checkpoint`、`fresh`、`stale`、`unauthorized` 和 `error` 必须可区分，绝不把 binding 创建伪报为同步完成。
- `INT-IMPORT-005`：`GetGitHubSyncStatus` 必须暴露 completed/total/pending stream 数量、最新 run 状态、最近 checkpoint 统计和错误分类；UI 仅可基于这些值显示真实进度和恢复入口。


## 4. 事实源

| 数据 | 唯一事实源 | Kshift 的职责 |
| --- | --- | --- |
| Repository 名称、owner、visibility、默认分支、archived 状态 | GitHub | 保存有界显示投影和同步状态 |
| Issue 标题、正文、open/closed、labels、assignees、milestone、comments、时间、原生 sub-issue 关系 | GitHub | 保存有界投影、层级展示缓存和 freshness |
| Discussion 标题、正文、category、state、comments/replies、作者和编辑时间 | GitHub | 保存有界投影和 freshness |
| Pull Request 标题、正文、state、draft/merged、review、check、关联 Issue、commit 摘要 | GitHub | 保存有界汇总和 freshness |
| Commit SHA、message、author、committer、时间、父提交和文件摘要 | GitHub | 保存有界投影；可生成明确标记的派生摘要 |
| 项目成员、Kshift 角色、Kshift workflow status、priority、rank、项目 Tab 状态、本地任务、local parent/child、link/dependency、saved views | Kshift | 作为唯一权威持久化；不得回写成 GitHub state |
| Repository binding、allowlist、sync cursor、last sync、projection digest、write request、operation result 和 audit | Kshift | 作为唯一权威持久化 |
| GitHub labels 与 Kshift 本地 tags/字段的对应关系 | Kshift | 两者默认分开；只保存显式映射，不得按名称静默合并 |

- `INT-SRC-001`：GitHub-owned 字段只能由已验证的 GitHub API 响应更新。Kshift UI 可以格式化、排序和派生汇总，但禁止把派生值写回为 GitHub 原值。
- `INT-SRC-002`：Kshift 只保存支持项目视图、层级、预览和审计所需的有界 projection，不得克隆完整 Git 对象库、完整 Issue 历史归档或 GitHub 的权限系统。
- `INT-SRC-003`：原文 Source Reader 必须显示 GitHub 原文和来源元数据；Kshift 摘要、优先级和项目关系必须与原文分区显示，禁止混入原文正文或伪装为 GitHub 内容。
- `INT-SRC-004`：GitHub 原生 sub-issue 关系在 GitHub-backed 对象上保持 GitHub authority。Kshift 本地父子关系和跨对象关联必须使用独立关系类型，不得因标题相似或同项目而自动升级为原生关系。
- `INT-SRC-005`：任何 GitHub-owned 字段的写入都必须走显式 command，携带预期 source version，并在成功后以 GitHub 响应确认；禁止通过本地编辑直接覆盖投影。
- `INT-SRC-006`：Kshift 可以给外部工作项保存本地 workflow status、priority、rank、tags、notes 和 Kshift-local relation 作为明确 overlay；overlay 必须与 GitHub 原字段分型保存，并在后续写入映射获批前保持只读隔离。

## 5. 权限和 secret

- `INT-PERM-001`：**用户交互路径**访问 GitHub-backed 项目时，有效权限等于 active Workspace 成员身份（外层门）、Kshift 项目角色、用户 GitHub repository permission 和 App installation 对该 operation 的授权四者交集。任一来源拒绝、Workspace 成员身份失效或缺少 GitHub operation permission 时不得以另一来源授权。
- `INT-PERM-002`：**用户交互路径**中，installation token 是服务端传输凭据，不是用户身份，不得让用户越过其 GitHub repository access。读取前必须验证用户与仓库的访问关系；用户写入必须使用该用户的授权并即时复核。
- `INT-PERM-003`：服务器必须维护 connection 级 repository allowlist。请求、游标、缓存和写入目标都必须绑定 allowlist 中的 repository identity；禁止接受客户端提供的任意 owner/repo 作为凭据使用范围。
- `INT-PERM-004`：用户 repository access 校验结果最多缓存 5 分钟。收到 401、明确表示权限不足的 403/GraphQL error、installation 变更、绑定变更或授权撤销时立即失效；rate-limit 403 必须按 rate-limit 元数据分类，不得误报为权限撤销。写操作不得复用旧校验结果。
- `INT-PERM-007`：超过 5 分钟且 GitHub 暂时不可达时，permission decision 为 `permission_unverified`。任何用户都不得继续读取 GitHub-derived 内容；Admin 也只能查看 connection health 和同步错误，不得查看仓库正文。恢复 GitHub 验证后才可重新显示最后成功 projection。
- `INT-PERM-005`：Kshift 用户必须显式关联 GitHub account 才能对 GitHub-backed 项目执行写入。未关联或 GitHub 权限不足时，UI 必须返回可解释的只读或拒绝状态。
- `INT-PERM-006`：用户失去仓库访问时必须立即失去该项目 GitHub-derived 数据的读取能力并断开相关订阅。安装级凭据失效时，connection 进入 `unauthorized`，相关 GitHub-derived 数据停止更新；本地任务是否仍可见由 Kshift 项目权限和既有 Spec 决定，但不得把旧 GitHub 投影当作当前事实。
- `INT-PERM-008`：`INT-PERM-008/009` 是唯一 machine-to-machine automation bot 例外，不采用 `INT-PERM-001/002` 的用户权限交集，也不接受用户 repository permission 冒充授权，或因缺少真人 OAuth 而失败。其有效授权等于 active automation principal、项目 automation policy epoch/mode、App installation operation permission、repository allowlist 和 exact binding/source 的交集；任何一项不匹配即拒绝。每次 Prepare 和发送前都必须重算，禁止复用旧 decision。
- `INT-PERM-009`：Automation bot 的 GitHub 操作只允许将已提交工作流事件映射为一次 Discussion comment；不得创建 Issue/Discussion、修改标签/负责人/里程碑、Merge、发布、归档或写其他 provider 对象。Bot 不能借 installation token 读取或写入 allowlist 之外的 repository。
- `INT-PERM-010`：Workspace 边界是 GitHub 项目权限的外层门。Workspace Owner/Admin 未加入 Project 时不得读取 GitHub 派生数据；移除 Workspace 成员、取消其 ProjectMember 或角色降级导致失去项目权限时，必须立即失效该用户的 GitHub permission cache、断开/取消相关订阅并隐藏缓存中的 GitHub 派生内容。GitHub binding、connection allowlist 和 automation policy 仍以 Project 为归属，但不得跨 Project 所属 Workspace 解析或返回 Repository/Issue/Discussion/PR 对象。

- `INT-SEC-001`：GitHub App private key、client secret 和 webhook secret 必须存放在服务端 OS secret store，或以运行账户独占的 `0600` 文件挂载；数据库只保存 secret reference、key version 和 fingerprint。
- `INT-SEC-002`：用户 access token 和 refresh token 必须使用服务端 envelope encryption 加密后保存，并记录 KEK version、expiry 和 granted permissions。KEK 只能来自服务端 OS secret store；轮换时保留旧 KEK 仅供受控解密和 rewrap，完成后撤销。日志、trace、错误和审计只能记录 token fingerprint 或 secret reference。
- `INT-SEC-003`：secret 必须有版本、轮换和撤销流程。private key 或 client secret 泄漏时必须撤销 App 凭据、轮换 secret、使 installation token cache 失效并保留安全审计，不得通过回滚恢复已泄漏值。

## 6. 同步、对账和 freshness

| 状态 | 含义 | 读取行为 |
| --- | --- | --- |
| `backfilling` | 首次导入或重建，尚未完成完整扫描 | 可显示已完成页，必须标记未完整 |
| `fresh` | 最近一次成功增量同步在 freshness 预算内 | 正常读取 |
| `stale` | 有成功投影，但超过 freshness 预算或暂时同步失败 | 可读并显著标记时间；写入禁用 |
| `unauthorized` | 用户授权、installation 或仓库权限不足 | 不提供任何 GitHub-derived 读取 |
| `error` | 配置、服务或不可分类错误阻断同步 | 可读最后成功数据并标记错误；写入禁用 |
| `disabled` | 绑定或连接被管理员停用 | 不更新；按解绑规则处理投影 |

- `INT-SYNC-001`：首版默认在导入或重新授权后执行 backfill；active binding 每 5 分钟做一次增量拉取，每 24 小时做一次完整对账；权限、credential 或 repository 变化必须立即触发重新校验和必要的重建。
- `INT-SYNC-002`：每个外部对象必须保存 GitHub identity、`external_updated_at`、`last_synced_at`、source cursor 或 etag、payload digest 和 freshness 状态。时间戳不得替代 identity 和 digest。
- `INT-SYNC-003`：增量同步必须使用 GitHub 支持的 `since`、cursor、ETag 或条件请求；完整对账必须按 repository metadata、Issue、comment、Discussion、PR/review/check、Commit 等独立 stream 分页枚举，每个 stream 每次运行最多 100 页并保存可恢复 checkpoint。未耗尽全部 stream cursor 时，本轮保持 `backfilling` 或 `stale`，下一轮从 checkpoint 继续；不得标记完整对账成功，也不得把“未出现在增量页”解释为删除。
- `INT-SYNC-004`：同一 repository binding 同时最多有一个主动同步 writer。调度器必须避免重入；重复触发必须合并、排队或跳过，禁止并发覆盖同一 cursor。
- `INT-SYNC-005`：backfill 和完整对账必须可恢复并保存 checkpoint。完成前不得把 binding 标记为 `fresh`，也不得因为部分页成功而删除未扫描对象。只有完整、成功且未截断的 reconcile/backfill 才能把逻辑扫描实际观察到的对象提升为 `fresh`；续跑必须使用同一 scan generation 的持久观察标记（`last_seen_generation = scan_generation`），不能只依赖最后一次 worker 调用看到的页面。只有 incoming observation 的 provider version/timestamp 不旧于数据库当前事实时才可推进用于 promotion 的 generation；旧 payload 可以记录安全 observation，但不得获得可提升 generation，也不得因此 tombstone 已保存的较新事实。partial/failed run、未观察对象、`source_document_dirty`、`source_conflict_pending` 或截断对象必须保持 `backfilling`/`stale` 等 fail-closed 状态；关系、review 或 check 分页不完整必须映射为对象截断。freshness 提升不得伪造 revision、digest 变更或删除未观察对象。
- `INT-SYNC-006`：外部对象 application 必须按稳定 identity 和 payload digest 幂等 upsert，并在同一 Core 事务内推进 projection、freshness、cursor、审计和 change event；摘要未变化时不得产生伪业务变更。同一 source version 下若权威 polling 更新了关系/review/check 完整性或对象 truncation，metadata 与 payload digest 必须同步更新；digest 实际变化时推进 projection revision 并写入 change event，重复相同观测不得重复推进。same-version different payload 必须设置 `source_conflict_pending`/stale，且不得推进 `last_seen_generation` 或 `last_synced_at`；旧 observation 同样不得刷新 freshness 时间。
- `INT-SYNC-007`：GitHub 请求必须检查 primary 和 secondary rate limits、`Retry-After` 和 reset time。限流预算必须按 `(host, credential kind, installation/user identity, rate-limit resource)` 全局协调，不能按 binding 各自消费 70%；transient 重试使用带 jitter 的指数退避，初始 1 秒、上限 5 分钟，最多 6 次；进入低配额时等待 reset 而不是持续请求。默认最多 4 个并发 GitHub 请求，同一 binding 仍只能有一个同步 writer。
- `INT-SYNC-008`：绑定 freshness 预算固定为 10 分钟，以最近一次成功增量同步为起点。超过预算标记 `stale`；6 次 transient 重试耗尽或不可重试错误标记 `error`；认证或仓库权限失败立即标记 `unauthorized`。stale 数据只能带最后成功时间和错误类别展示，写入必须禁用；是否可读还受 `INT-PERM-004` / `INT-PERM-007` 的逐用户权限验证约束。
- `INT-SYNC-009`：对象只有在完整对账确认 repository identity 可读且目标确实消失，或 GitHub 对同一 repository/object identity 返回可归因的 404/410 时，才可写 tombstone 并从 active list 移除；installation/private-repo 的通用 404 必须按权限或配置错误处理。审计和必要 identity 保留到绑定清理，禁止静默当作从未存在。
- `INT-SYNC-010`：同步中断、进程重启、漏投 Webhook 或乱序 Webhook 都不得造成永久错误；下一次成功完整对账必须能收敛到 GitHub 当前状态。
- `INT-SYNC-011`：同步 outbox event 只能携带 bounded metadata、identity、freshness 和读取引用，不得内嵌超过既有 event 上限的正文或评论；大 payload 必须通过分页读取获取。
- `INT-SYNC-012`：GitHub Webhook listener 必须使用配置的 TLS 终结、active connection、独立 `webhook_secret_ref`、`X-Hub-Signature-256` HMAC-SHA256、`X-GitHub-Delivery`、事件类型、installation/target identity、`Content-Type=application/json` 和 1 MiB 默认可配置上限共同准入。缺 secret、签名错误、身份错配、超大或缺失必需 header 必须在写入事实前拒绝。
- `INT-SYNC-013`：Webhook delivery receipt 以 `(connection_id, delivery_id)` 为第一幂等键，并额外保存 provider identity、event/action、object identity、provider version、`occurred_at`、payload SHA-256、接收/处理时间、处理 disposition 和 projection revision。审计 ledger 可以按保留期清理，但必须保留不可自动删除的 compact replay guard（delivery ID + payload digest）以继续拒绝旧重放。不得持久化 raw webhook body；同一 provider event 换 delivery ID 重投时也必须幂等。
- `INT-SYNC-014`：`issues`、`discussion`、`pull_request`、`pull_request_review`、`check_run` 和 `push` 的可解析快照可经版本和 `occurred_at` 有序 upsert 进入既有 `github_external_object`；comment、label、milestone、status、merge group、未知事件或无法完整归一化的事实只能登记 receipt、把相关对象或 binding 标为 stale 并触发巡检。Comment 事件必须设置 `source_document_dirty`，直到 Source Reader 刷新正文后才可恢复 fresh。只有 provider 明确删除事件或完整对账确认消失时才可 tombstone，Webhook 未到达本身不得解释为删除。
- `INT-SYNC-015`：Webhook upsert、对象 freshness、delivery disposition 和 binding `projection_revision` 必须在同一 PostgreSQL 事务内提交。重复、相同 payload、旧 version 或旧 `occurred_at` 不得推进 revision；有实质变化时写入与 polling 相同的 `github_projection_event`，供只读流水线重算。
- `INT-SYNC-016`：Webhook 审计必须可查询批次（按连接和分钟聚合）、delivery 数、applied、duplicate、stale、reconcile-required、failed、最大处理延迟、最大事件滞后和降级原因。Webhook 失败、身份/secret 不可用或处理预算耗尽时必须保留 polling/reconcile 兜底，不得把错误状态投影为 `COMPLIANT`。
- `INT-SYNC-017`：同一 provider identity 和同一 `(external_updated_at, source_version)` 下出现不同 payload 或 visibility 时，Webhook 或 polling 的到达顺序不是因果顺序。系统必须保留当前事实、标记 `source_conflict_pending`/stale、请求权威 polling/reconcile；只有 provider 快照可以消除冲突。冲突 observation 不得推进 promotion generation 或 freshness timestamp。visible→deleted 和 deleted→visible 两个方向必须使用相同规则，禁止后到事件直接覆盖。
- `INT-PIPE-001`：统一交付流水线只消费已授权、已导入的 GitHub 事实。每个规则结果必须引用 provider identity、source version、freshness、visibility 和 observed_at；不得从摘要猜原文、从本地标题猜关系或跨 binding 拼接。
- `INT-PIPE-002`：GitHub surface state、source freshness 与 Kshift effective stage 必须分开保存/输出。GitHub CLOSED/MERGED/SUCCESS 只能作为事实，不得直接写 workflow 完成或绕过 ruleset。
- `INT-PIPE-003`：图锚点优先使用主 Issue；Discussion 孵化、子 Issue、PR、Review、Check 和 Commit 必须通过 provider-native 或显式 Kshift-local relation 解析。无权限、不可见、stale、缺失或越界的实体必须 GAP/UNKNOWN/quarantine。
- `INT-PIPE-004`：Webhook 与巡检共同维护 fact revision；事件重复、乱序、漏投和 reconcile 只能更新事实或触发重算，不得推进有效阶段。UI/MCP 读取必须在同一 fact revision 上生成同一结果 digest。
- `INT-PIPE-005`：Review、CI 与测试证据规则必须先检查父 PR 自身可用于裁决：未截断、未 dirty/conflict，且 freshness 在预算内；随后分别要求 `reviews_complete=true` 或 `checks_complete=true`。父 PR stale/dirty/conflict 或分页不完整时，即使已取到的部分成功 Review/Check 子对象存在，规则也只能返回 `UNKNOWN`/`STALE`，不得 `PASS` 或 `FAIL`。

## 7. 首版读取范围

- `INT-READ-001`：首版必须读取 repository metadata、Issue 和原生 sub-issues、Discussion、Pull Request、review/check summary、Commit metadata 和文件摘要。Issue、Discussion 和 PR 的 open/closed、draft/merged、review/check 状态必须可区分显示。
- `INT-READ-002`：Issue、Discussion 和 PR 的正文与 comments 使用分页 projection。默认列表只返回摘要；打开 Source Reader 时通过服务端读取原文和按页 comments，不能把摘要当作原文。
- `INT-READ-003`：Commit 首版只列默认分支最近 90 天的提交，默认页大小 50，并支持按 SHA 读取单次提交和文件摘要；禁止默认下载完整 Git history 或完整 diff。
- `INT-READ-004`：任何详情读取都必须返回 `last_synced_at`、`external_updated_at`、freshness 和来源深链。读取到更新版本时必须刷新对应 projection，不得只在客户端临时拼接。
- `INT-READ-005`：首版只读闭环包括导入、项目切换、父子事项列表、peek、原文 Source Reader、commit/PR/check 状态和 stale/unauthorized/deleted 呈现。

- `INT-READ-006`：生命周期投影区分 provider Issue 分类、原生 `parent_of` / `blocked_by`、PR 当前 head 的 Checks 及确认的 Merge 时间与 commit；这些事实不得自动推进 Kshift workflow。未观察或超出仓库授权范围的关系不得推断为不存在。
- `INT-READ-007`：Source Reader 成功读取正文与 comments 时，必须在同一事务中持久化 binding/object identity、comment external identity、author、provider position、reply parent、provider timestamps、source URL、truncation 和 fetched-at freshness。分页页只能 upsert 已知 comment，不得把未返回项解释为删除；continuation token 必须绑定同一 sync id、provider source version 与首次有效 page size，只允许连续 first→last 页链。最终页必须重新权威读取完整页链并核对同一 source version 与 comment identity/count 集合；continuation 响应只返回该 sync 中尚未返回的 comment identity，provider 边界重复且内容一致时必须过滤，重复但内容变化时必须 fail closed。只有验证通过并可证明完整、未截断时，才可把本轮未观察到的 comment 标记为 tombstone。成功空线程是确定空，读取失败、未拉取和截断线程必须保持 UNKNOWN/stale，不得伪造确定空事实。评论正文规则消费该持久化事实，UI/MCP 不得自行补猜。

## 8. 写入范围

- `INT-WRITE-001`：GitHub 写入必须位于独立的受控开关之后并默认关闭。交互式用户写入启用前必须具备已交付的读取闭环、用户/App 权限交集、同步状态和审计，禁止用 installation token 跳过用户权限。唯一例外是 `INT-WRITE-010` 的 policy-authorized automation：它不使用用户 OAuth，而必须同时通过 automation principal/policy、App installation、repository allowlist、binding/source freshness 和 bot identity；该例外不能扩展到任何其他 mutation。
- `INT-WRITE-002`：v1 受控写入只允许 create Issue/Discussion、comment、label、assignee、milestone 和 close/reopen Issue。PR 创建只接受已有 `head_ref`/`base_ref`；Merge、删除对象、删除仓库、branch create/rewrite、force push、权限和 App 设置写入必须保持拒绝。
- `INT-WRITE-003`：用户触发的写入必须使用用户 GitHub 授权、即时复核 Kshift/GitHub 权限交集、记录 Kshift actor 与 GitHub actor、携带 idempotency key 和预期 source version，并生成不可变审计。`INT-WRITE-010` 的 policy-authorized automation 是唯一例外：它使用专用 automation principal 与 bot identity，但仍须记录 requester、bot author、policy/epoch 和同一组幂等/来源版本证据。
- `INT-WRITE-004`：写入结果必须区分 `pending`、`confirmed`、`failed` 和 `unknown`。收到超时或连接中断时不得假定失败；必须先查询 GitHub 目标状态或幂等结果，再决定重试或标记 unknown。
- `INT-WRITE-005`：写入前必须读取并记录目标 source version。预检发现 source version 已变化时必须拒绝并要求刷新预览；若 GitHub operation 不支持原子 conditional mutation，合同和 UI 必须把冲突检查标为 `best_effort`，禁止宣称原子乐观锁，写后必须回读并记录最终差异。
- `INT-WRITE-006`：用户发起的写操作必须由用户在确认界面明确触发。AI、MCP 或批量视图只能生成待确认预览，不得持有 GitHub 提交权限或自行批准写入。唯一非交互例外是 `INT-WRITE-010`：它不声称真人确认，只允许服务端 policy 授权、Core 事务复核的单一低风险 Discussion writeback。
- `INT-WRITE-007`：写入和之后的重新对账必须共用同一 operation identity。`pending`/`failed` 的自动重试只允许针对可证明未发送的 definite failure；`unknown`、timeout、5xx 和损坏响应必须先只读 reconcile，且同一 command 不得产生第二次非幂等副作用。
- `INT-WRITE-008`：write audit 只允许保存 digest、bounded metadata、Kshift/GitHub actor、结果 identity 和稳定错误分类；禁止 token、完整 body、raw webhook、request payload 或附件字节进入 audit。

- `INT-WRITE-009`：已提交的工作流完成事件可生成绑定到 Discussion 和预期 source version 的幂等评论计划；无授权、目标未知或版本冲突时不得发送。计划不能从轮询事实推断工作流完成；普通用户路径仍按 `INT-WRITE-006` 确认，只有匹配 `INT-WRITE-010` 的 automation policy 才可由 bot 发送。
- `INT-WRITE-010`：Workflow Automation 的 Discussion writeback 是 `INT-WRITE-001` 的唯一非交互策略例外，由 automation policy、automation principal 和专用 GitHub bot 三者共同授权。发送前必须重验 policy id/epoch/mode、principal、binding allowlist、App installation、Discussion visible/untruncated/fresh、source version 和同一 command/outbox identity；只允许 comment，不产生第二条评论。Bot author、automation requester、policy、event/receipt、operation identity 和结果分类写入不可变审计。实现验收必须覆盖 bot 缺失/撤销、installation 缺失/撤销、allowlist 移除、credential 轮换、policy/principal 撤销和 provider `Unknown`，每项均需审计且不得重发 Transition。提交 ACK `Unknown` 与 provider delivery `Unknown` 分开处理：前者只 Recover 原 workflow command，后者只 reconcile 原 GitHub operation。

## 9. 保存和清理

- `INT-DATA-001`：projection、comments 和文件摘要必须执行下表固定上限。超限时必须标记 `truncated` 或要求按页读取，不得静默截断为完整原文。

| 对象 | v1 上限 | 超限行为 |
| --- | ---: | --- |
| 单个 Issue/PR/Discussion 正文 | 512 KiB UTF-8 | 标记 `truncated`；Source Reader 可按 provider 原文继续读取 |
| 单条 comment/reply 正文 | 128 KiB UTF-8 | 标记 `truncated`；保留 comment identity、author 和 source order |
| comment/reply page | 100 项 | 使用 provider cursor 分页 |
| 每个线程缓存 comments | 500 项或 32 MiB，先到者 | 超出后只保留页码索引，按需读取；不得把未缓存显示为完整 |
| 单个对象 relations | 500 项 | 标记 `truncated` 并提供来源深链 |
| 单个 Commit 文件摘要 | 300 项 | 标记 `truncated`；不默认执行完整 diff |
| 单个 repository projection 总量 | 512 MiB | 新同步进入 `error` 并要求管理员清理或调高已评审上限；不得静默淘汰 provider-owned 行 |

- `INT-DATA-002`：解绑或禁用 connection 后必须立即隐藏 GitHub-derived 数据并停止同步；原始正文和 comments 的 projection 必须在 30 天内清除，审计、binding 证据和 tombstone 按 Kshift 审计规则保留。
- `INT-DATA-003`：Kshift 不得承诺作为 GitHub 的备份、历史归档或代码浏览替代品。GitHub 不可用且用户权限仍在 5 分钟验证窗口内时，只能提供最后成功 projection 和明确 freshness；权限变为 `permission_unverified` 后必须隐藏 GitHub-derived 数据。

## 10. 合同和兼容

- `INT-CTR-001`：Kshift/GitHub integration 的版本化兼容边界由 [GitHub Integration Contract](../contracts/github-integration-v1.md) 定义。Kshift 账号登录与个人加密同步的兼容边界由 [Local-First Sync Contract](../contracts/local-first-sync-v1.md) 定义。实施不得只靠 UI 文案或隐式数据库约定表达合同。
- `INT-CTR-002`：`kshift.v1` 内只允许添加可忽略的字段、RPC 和 enum value；删除、复用 field number 或改变既有语义必须升级 package major version。
- `INT-CTR-003`：共享类型必须先由 Core API 定义稳定的 external identity、source version、freshness、permission decision 和 write result，再由 gRPC、FFI 和 UI 做适配；外壳不得各自实现 GitHub 状态机。
- `INT-CTR-004`：integration 实施必须更新 `protocol-v0.1.md` 的 RPC、错误和快照描述，并在生成代码、FFI 和客户端测试中证明旧客户端可忽略新增字段。
- `INT-CTR-005`：统一交付流水线的只读 wire、节点、规则、图隔离和 UI/MCP 同源边界由 [Delivery Pipeline Contract](../contracts/pipeline-v1.md) 定义；不得把该 projection 混入 GitHub 写 mutation。

## 11. 验收入口

- #226 消费项目 Tab、项目切换和 GitHub import 映射规则。
- #227 消费 Issue 原生 sub-issues 与 Kshift 本地父子关系的区分和进度汇总规则。
- #228 消费认证、outbound polling、backfill、reconciliation、rate limit 和 stale 契约。
- #229 消费原文 Source Reader、原始正文与派生显示分区、freshness 和深链契约。
- #230 消费受控写入、权限交集、幂等、未知结果和审计契约。
- #231 执行端到端验收，并证明未把 summary 冒充原文。
- Source Reader 实现与窗口/状态证据：[#229 Source Reader Evidence](../evidence/source-reader/README.md)。
- 本地登录与加密同步：[Feature #598](https://github.com/wyz541/Kshift/issues/598)、[Local-First Sync Contract](../contracts/local-first-sync-v1.md)。
- 合同和检查：`python3 scripts/check_spec_governance.py`、`python3 scripts/check_docs.py`、`./scripts/check-r0.sh`。
- 决策证据：[GitHub Integration Decision Evidence](../evidence/github-integration-boundaries.md)。

## 12. 变更和回滚

改变账号登录、设备会话、个人同步认证、网络方向、事实源、项目仓库映射、权限交集、同步状态或读取/写入范围时，必须先建立 Research 或 Task Issue，并同时更新本 Spec、对应合同、Protocol Contract（如涉及 `kshift.v1`）和下游实现 Issue。

回滚使用 Git 中上一版 Active Spec。回滚必须保留已产生的 GitHub write audit 和 tombstone，不得把旧 projection 重新标记为 fresh，也不得恢复已撤销的 secret 或 installation token。
