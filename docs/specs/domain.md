---
slug: /specs/domain
title: KS-DOMAIN Kshift 任务领域规范
type: standard
status: active
updated: "2026-12-25"
owner: "@wyz541"
keywords:
  - 项目
  - 任务
  - 负责人
  - 时区
  - 历史
  - 文档
  - 笔记
  - Markdown
description: 定义 Kshift 的 Workspace 与项目隔离、成员角色、本地优先个人空间、文件化 Task / Note 文档、负责人、自然日期、查询、并发、历史、附件和 Discussion 交付工作流语义。
---

# KS-DOMAIN Kshift 任务领域规范

> 结论：Workspace 是组织、成员与权限的一级隔离边界，项目是 Task 与 Note 文档的归属边界。团队 Workspace 的 Task / Note 由服务端权威保存；个人游客空间默认在本地加密保存并可显式登录同步。更新必须带版本前置条件，项目时区决定自然日期，负责人是无序成员集合。

## 1. 适用范围

本 Spec 约束项目、成员、文件化 Task / Note 文档、本地优先个人空间、负责人、自然日期、视图、并发、历史、附件和 Discussion 交付工作流的业务语义。

本 Spec 不定义传输格式、数据库事务实现、UI 外观或运维程序。GitHub object identity、原生 sub-issue authority 和 repository binding 见 [KS-INT](integration.md)。接口细节见 [Protocol Contract](../contracts/protocol-v0.1.md)。

## 2. 项目与成员

- `FR-PRJ-001`：用户必须只看到已授权项目。
- `FR-PRJ-002`：项目切换必须清除旧项目的可见任务。
- `FR-PRJ-003`：服务端必须执行项目级授权。
- `FR-PRJ-004`：身份来源状态为 `pending`。客户端提交的角色不得作为授权依据。
- `FR-PRJ-005`：每个项目必须保存一个 IANA `time_zone`。
- `FR-PRJ-006`：项目时区决定自然日期。用户时区只决定绝对时间戳的显示。

### 2.1 Workspace 隔离与成员权限

- `FR-WS-001`：Workspace 是 Project 之上的服务端一级隔离边界。每个 Project 必须归属且只能归属一个 Workspace；Task、Note、文档镜像元数据、审计、附件、自动化策略和 GitHub binding 通过 Project 继承 Workspace 边界，禁止跨 Workspace 关联。
- `FR-WS-002`：Workspace 类型只有 `personal` 与 `team`。每个 active `app_user` 必须且只能拥有一个默认个人 Workspace；个人 Workspace 始终置顶，在没有有效持久化选择时作为默认入口。用户可拥有或加入多个团队 Workspace。
- `FR-WS-003`：Workspace 成员角色为 `owner`、`admin`、`member`、`guest`。Workspace 成员身份是 Workspace 自身持久化的权威属性，也是项目级操作的外层安全门；服务端必须同时验证 active `app_user`、active Workspace 会员关系与项目级角色，客户端提交的 Workspace/Project 角色均不得作为授权依据。ProjectSnapshot 的 people、人员排期与成员目录只能投影 active Workspace 成员与 active ProjectMember 的交集，禁止从任务负责人、项目成员字段或演示夹具反推成员资格。跨 Workspace 访问返回 `permission_denied`，不得泄露对象存在性。
- `FR-WS-004`：团队 Workspace 的权限矩阵为：Owner 可命名/改色、创建/管理项目、添加/变更/移除任意成员与 Owner；Admin 可命名/改色、创建/管理项目、添加/变更/移除 `member` 与 `guest`，不得变更 Owner 或 Admin；Member 只能访问自己被显式加入的项目并按 ProjectRole 操作；Guest 只能访问被显式加入的项目，ProjectRole 只能为 Viewer/Editor，不得为 Project Admin。个人 Workspace 只有唯一 Owner，不允许添加其他成员；个人 Workspace 内所有项目的 ProjectMember 与任务负责人只能引用该 Owner，其他用户不得通过项目成员、任务指派、人员排期或聚合投影出现。
- `FR-WS-005`：项目必须归属一个 Workspace；创建项目时目标 Workspace 必须存在且目标角色为 Owner/Admin；创建者自动成为该项目 Admin。缺少 `workspace_id` 的旧客户端创建项目时，服务端在调用者个人 Workspace 创建。项目创建、添加项目成员与任务命令继续由服务端裁决。
- `FR-WS-006`：Workspace 项目可见性：携带 `workspace_id` 的项目列表对 Owner/Admin 返回 Workspace 内全部项目元数据（但不授予任务/GitHub 内容读取），对 Member/Guest 只返回其显式 ProjectMember 项目；未携带 `workspace_id` 的旧客户端项目列表返回调用者以 active ProjectMember 身份可访问的全部项目，不得因为 Owner/Admin 身份扩大到未加入项目的任务数据。读取任务、审计、附件和 GitHub 派生数据始终要求 active Workspace 成员身份与 ProjectMember（Workspace Owner/Admin 不自动绕过项目角色）。
- `FR-WS-007`：团队 Workspace 成员邀请主路径必须是服务端签发的 7 天分享链接：Owner/Admin 选择角色生成单次、可撤销链接；不提供联网用户、系统通讯录或 Apple ID 搜索，不发送邮件。被邀请者打开链接并仅通过 Sign in with Apple 登录后显式接受，服务端事务校验 token 摘要、未过期/未撤销/未使用、active `app_user`、角色矩阵和 team Workspace 后写入 `workspace_member`、递增 Workspace 版本并记录脱敏审计；个人 Workspace 不提供邀请。既有 `workspace.member.upsert` 仅保留为内部/旧客户端兼容路径，不再是 UI 邀请主路径；公开的邮箱/密码或匿名注册、SSO/SAML 与外部目录仍不在范围（Sign in with Apple 可按身份合同创建账号）。
- `FR-WS-008`：每个 Workspace 必须始终至少有一个 Owner。最后一个 Owner 不得被移除或降级；个人 Workspace 的 Owner 不可移除、Workspace 不可被删除或转移。
- `FR-WS-009`：移除 Workspace 成员时必须先检查该用户在 Workspace 内所有项目的活跃任务指派（活跃任务指状态不为 `done` 的任务）；存在活跃任务指派时服务端必须 fail closed 返回前置条件错误，不得静默丢失或改写任务负责人。检查通过后，移除 Workspace 成员与删除其在该 Workspace 下全部 ProjectMember 关系必须在同一事务提交；已完成任务可保留历史负责人显示，但不得再把该用户作为新指派目标；禁止遗留非 Workspace 成员的 ProjectMember。
- `FR-WS-010`：Workspace 配置至少包含 `name`、`color_hex` 与不可变 `kind`。`name` 去除首尾空白后长度必须为 1–120；`color_hex` 必须是规范化 `#RRGGBB`；Owner/Admin 可修改团队 Workspace 配置，个人 Workspace 仅其 Owner 可修改。团队 Workspace 可创建；Workspace 删除、所有权转移、项目跨 Workspace 移动在首期不提供。
- `FR-WS-011`：Workspace 写入必须使用 `(client_id, command_id)` 幂等键、规范化请求摘要与 `expected_workspace_version` 乐观并发；版本冲突返回结构化冲突，成功重放返回原结果，失败不得写入成功结果。Workspace 修改、成员变更与 Workspace 审计记录必须在同一事务提交。
- `FR-WS-012`：现有安装迁移必须为全部 active `app_user` 创建唯一默认个人 Workspace（初始名“个人空间”）；若存在现有项目，再创建一个迁移团队 Workspace（初始名“默认工作区”）。全部现有项目、ProjectMember、Task、审计与 GitHub binding 保持原 ID/内容和项目 revision 语义，只新增 Workspace 归属。迁移角色映射：active `app_user.is_admin` 为 owner；有任意项目 `admin`/`editor` 角色的用户为 member；仅有 `viewer` 角色的用户为 guest；若没有 owner，按 `created_at ASC, id ASC` 选择最早 active 用户提升为 owner，存在项目但没有任何 active 用户时迁移必须 fail closed。迁移后不得存在无 Workspace 的 Project 或非 Workspace 成员的 ProjectMember。
- `FR-WS-013`：GitHub-backed 项目访问的有效权限等于 active Workspace 成员身份、active ProjectMember 角色、用户 GitHub repository permission 与 App installation operation permission 四者交集。Workspace 移出成员、角色降级或 ProjectMember 失效必须立即使 GitHub 权限缓存/订阅失效，并隐藏对应 GitHub 派生数据。
- `FR-WS-014`：Workspace 列表按个人 Workspace 优先、团队 Workspace 名称/ID 稳定排序；服务端返回调用者 Workspace 角色。项目、任务和审计在 Workspace 切换或权限撤销后不得继续出现在旧 Workspace 视图；旧客户端的项目列表与 project-scoped RPC 必须保持可用，但不得获得跨 Workspace 越权读取。
- `FR-WS-015`：邀请链接 token 必须由密码学安全随机源生成至少 256-bit，原始 token 仅在创建响应返回一次，PostgreSQL 只保存 SHA-256 摘要；链接从服务端创建时刻起精确 7 天过期、单次接受、可撤销。Owner 可按既有矩阵生成 Owner/Admin/Member/Guest 链接受邀请，Admin 只能生成 Member/Guest 链接并只能查看/撤销同类链接；解析出的受邀者必须是 active `app_user`。接受在 Workspace 事务内原子消费链接并写入成员/审计，同一 token 并发最多一个成功，重复接受幂等且不得降级既有更高角色；不得自动写 ProjectMember，不得把原始 token 写入审计、日志、URL 分析或错误文案。

### 2.2 文件化文档与笔记

- `FR-DOC-001`：每个 Task 与 Note 都必须是一份 Markdown 文档，拥有永不复用的稳定 `document_id`；Task 复用既有 Task ID，Note 使用独立 UUID，重命名或移动路径不得改变 `document_id`。团队 Workspace 以 Core / Server 为权威，个人游客空间以本地加密 store 为权威并按 Local-First Sync Contract 可选同步。
- `FR-DOC-002`：每份文档必须且只能归属一个 Project，并通过 Project 继承唯一 Workspace；团队路径的读取、写入、搜索、日历投影与本地镜像遵循 Workspace / Project 权限、revision 与审计边界，跨 Workspace 访问由服务端拒绝。个人游客 Project 只属于本地个人 Workspace，登录同步后仍只绑定该用户的唯一 personal Workspace。
- `FR-DOC-003`：文档类型只能是 `task` 或 `note`。标题去除首尾空白后长度为 1–200 字符；Markdown 正文与 frontmatter 大小限制由协议合同定义。类型转换必须是显式 typed command，保留 `document_id` 与正文，不得复制成第二份文档。
- `FR-DOC-004`：每份文档必须拥有 Workspace 内唯一的相对 `.md` 路径。路径使用 `/` 分隔、规范化后禁止绝对路径、空段、`.`、`..`、反斜杠、NUL 与重复路径；重命名 / 移动必须携带实体版本并通过 typed command 提交，路径冲突必须返回结构化冲突，不得静默改号。
- `FR-DOC-005`：frontmatter 是权威字段的确定性投影（团队来自 Core / Server，个人游客来自本地加密 store）；导入外部 Markdown 时，保留键必须解析、校验并转换为 typed command 或本地原子事务，未识别键不得静默丢弃，必须在导入预览中显式保留或拒绝。
- `FR-DOC-006`：Note 文档保存 Markdown 正文、标签、Project 与 Workspace，不拥有状态、优先级、负责人、自然日期或时间块；Note 可在显式命令下转换为 Task 文档并复用同一 `document_id` 与 Markdown 正文。
- `FR-DOC-007`：Task 文档的 Markdown 正文与现有任务 `notes` 是同一权威字段；待办、日历、笔记与本地 Markdown 镜像都消费同一份 Task 文档事实，不得为不同入口创建隐藏副本或独立业务状态。
- `FR-DOC-008`：从待办、日历、笔记或快速捕获创建条目时，必须创建同一文档模型中的 Task 或 Note 文档并记录创建者、Workspace、Project、版本与审计；个人 Workspace 文档私有，团队 Workspace 文档继续遵循 Workspace / Project 成员权限。游客本地创建在离线时先持久化本地 revision 与 outbox，不得要求服务端在线。
- `FR-DOC-009`：文档创建、更新、重命名 / 移动、转换与删除必须通过 typed command 与实体版本检查；团队文档不得绕过 Core / Server 权威，个人游客文档不得绕过本地事务、加密与 outbox 合同，本地文件镜像、外部编辑器或 Demo 状态不得伪装写入成功。

### 2.3 本地优先个人空间与加密同步

- `FR-LFS-001`：首次启动不要求 `KSHIFT_ENDPOINT`、CA、token、账号或网络；客户端必须创建或恢复唯一本地游客个人 Workspace，并允许离线创建、编辑、删除和重启恢复 Task / Note 文档。
- `FR-LFS-002`：游客 Workspace 的唯一 actor 是本地 `guest_actor_id`，没有邀请、成员、团队角色或跨账号共享能力。登录后该 actor 只能绑定当前用户，个人 Workspace 的 `workspace_member` 仍只有 Owner 一人。
- `FR-LFS-003`：本地优先权威适用于 personal Workspace 的 Task、Note、Project、目录和个人偏好；团队 Workspace、ProjectMember、GitHub binding 与成员权限仍以服务端为权威，游客离线状态不得伪造成团队写入成功。
- `FR-LFS-004`：本地与云端使用同一稳定 `document_id`、Project 归属、相对路径、文档类型、Markdown 正文、frontmatter 投影和任务元数据语义；同步不得创建第二份隐藏文档或因设备切换改写自然日期、时间块、提醒、循环或路程时间。
- `FR-LFS-005`：云同步必须由已登录用户显式开启，默认 `local_only`。未确认、登出、撤销或关闭同步时不得上传本地文档，客户端不得把本地保存、网络请求成功或后台排队显示成已同步。
- `FR-LFS-006`：个人离线编辑必须先在本机事务中成功，并把文档 revision 与 outbox mutation 原子记录；网络失败、超时或异步重试不得回滚已提交的本地内容，也不得静默丢失未发送 mutation。
- `FR-LFS-007`：同步冲突使用明确的三路合并与 conflict 语义。无重叠字段可确定性合并；同一字段、Markdown 正文、路径或删除/更新竞争必须保留双方完整载荷并呈现可解释状态，禁止静默最后写入者覆盖。
- `FR-LFS-008`：删除作为可同步 tombstone 传播；本地删除在云端确认前不得丢弃唯一可恢复内容。并发删除/更新保留冲突双方；用户显式选择删除或恢复后才提交新的版本、审计和同步 mutation。
- `FR-LFS-009`：登录同步只能写入当前用户唯一 personal Workspace 对应的 sync vault；撤销设备后旧设备不得继续获取新 epoch 密钥、刷新会话或写入新数据，不得以客户端自报 owner、角色或 Workspace ID 绕过服务端授权。
- `FR-LFS-010`：登出必须清除当前设备云端凭据与内存密钥，但默认保留本地游客 Workspace；存在未同步账号内容时必须要求用户先同步、另存为游客副本或明确确认保留本机加密副本，不得静默删除。
- `FR-LFS-011`：个人本地文档不会因登录自动变成团队共享文档；显式导出、导入或显式升级为团队项目必须走独立确认流程，保留源文档、目标和审计，失败时不得删除源文档。
- `FR-LFS-012`：本地和云端存储的敏感内容、密钥、token、日志、崩溃报告和导出备份遵循 [Local-First Sync Contract](../contracts/local-first-sync-v1.md) 的加密、nonce、密钥生命周期与隐私规则；本 Spec 不定义具体 wire 消息或加密实现细节。

### 2.4 账号身份与 Apple 关联

- `FR-ID-001`：Kshift 的生产级交互式账号登录只使用 Sign in with Apple。服务端必须校验 Apple issuer、audience、签名、expiry、nonce 与授权码，使用稳定的 `(provider=apple, subject)` 作为外部身份键；新 subject 可创建 active `app_user`，已认证用户必须显式关联 Apple，跨用户 subject 冲突必须 fail closed。禁止仅按邮箱自动合并账号或把 Apple ID 当作可搜索目录。
- `FR-ID-002`：Apple 返回的 email、Private Relay 地址与首次授权姓名均为可选资料，不作为唯一身份主键；允许 Private Relay 并记录其语义。Apple identity token、authorization code、nonce、session token 不得写入日志、URL、遥测或崩溃报告，也不得作为文档加密密钥；账号关联/会话撤销必须由服务端权威状态决定。

## 3. 任务与负责人

- `FR-TSK-001`：任务必须包含项目、标题、状态、优先级、负责人和自然日期。
- `FR-TSK-002`：任务更新必须携带实体版本前置条件。
- `FR-TSK-003`：任务删除必须携带实体版本前置条件。
- `FR-TSK-004`：看板拖拽必须作为 typed command 提交。
- `FR-TSK-005`：批量处理必须原子提交；任一实体版本过期时整批拒绝。
- `FR-TSK-006`：R3 的子任务、依赖、附件和 Markdown 描述必须使用 v1 合同扩展点。
- `FR-TSK-007`：任务负责人是集合。集合包含 0 至 20 个唯一用户 ID。
- `FR-TSK-008`：新指派或修改负责人时，目标必须是当前项目的活跃成员，并属于同一 active Workspace；已完成任务可以保留历史负责人显示，但该用户不得作为新指派目标。空集合表示未分配。
- `FR-TSK-009`：负责人写入替换完整集合。列表顺序不表示主负责人或排序优先级。
- `FR-TSK-010`：服务端输出负责人时按用户 ID 升序排列，保证相同 revision 的 snapshot 稳定。

附件缓存和传输上限分别由 [KS-ARCH](architecture.md) 和 [Protocol Contract](../contracts/protocol-v0.1.md) 定义。

## 4. 自然日期和用户时区

- 项目时区在创建项目时写入。首版禁止修改项目时区。
- 项目时区决定 `planned_on`、`starts_on`、`due_on`、人员看板、日历、报告范围、今天和逾期判断。
- 自然日期保存为 `DATE`。服务端和客户端禁止把自然日期当作 UTC 时间点。
- 用户时区来自当前设备，不作为服务端业务字段持久化。
- 用户时区只影响绝对时间戳的显示。
- 用户时区缺失或非法时，客户端回退到项目时区。
- 用户时区禁止改变任务的 `planned_on`、`starts_on` 或 `due_on`。
- 修改项目时区属于后续决策。后续实现禁止自动改写已有自然日期。


### 4.1 任务时间块

- `FR-TB-001`：Task 可以包含可选的时间块值 `TaskTimeBlock`，由 `start_minute` 与 `duration_minutes` 两个字段组成；两字段必须同时存在或同时缺省，缺省表示全天任务或无时间块的任务。
- `FR-TB-002`：时间块锚定在任务 `planned_on` 对应的项目时区自然日；`start_minute` 是当天 00:00 起的墙上时钟分钟数（`0...1439`），不转换为 UTC，不随用户时区变化。`planned_on / starts_on / due_on` 的自然日期语义保持不变。
- `FR-TB-003`：`duration_minutes` 范围是 `15...1440`，且 `start_minute` 与 `duration_minutes` 均为 15 分钟倍数；`start_minute + duration_minutes` 必须不超过 2880。
- `FR-TB-004`：当 `start_minute + duration_minutes > 1440` 时允许跨午夜，时间块可延伸至次日 24:00，但不得跨两个以上自然日；时间块跨午夜不自动改写 `starts_on / due_on`。
- `FR-TB-005`：创建、更新和清除时间块必须通过 typed command；更新 patch 中 `time_block` 缺省表示保持不变，`null` 表示清除，值表示设置。
- `FR-TB-006`：团队时间块以 Core / Server 为唯一权威，个人游客时间块以本地加密 store 为权威并进入 outbox；创建、更新、冲突、权限和非法分钟/时长必须 fail closed，UI 不得伪造时间块成功。
- `FR-TB-007`：已完成任务可以保留时间块并继续编辑；状态变为 `done` 不得自动清除时间块。
- `FR-TB-008`：时间块必须随 Task snapshot、command result、event、outbox、FFI/CLI/MCP 投影和 Swift/Windows 模型一致传播；旧快照或旧客户端缺少该字段时解码为无时间块。


### 4.2 任务提醒

- `FR-RM-001`：Task 可以包含可选的 `reminder_minutes_before` 非负整数；缺省表示不提醒，`0` 表示开始时提醒；有效范围为 `0...10080` 且必须为 5 的倍数，非法值必须由 Domain / Server 拒绝。
- `FR-RM-002`：带 `time_block` 的任务以 `planned_on` 项目时区自然日 + `time_block.start_minute` 为事件起点；无时间块的全天任务以 `planned_on` 项目时区 `09:00` 为锚点。提醒时间均为锚点减去 `reminder_minutes_before`，不得改写 `planned_on`、`starts_on`、`due_on` 或 `time_block`。
- `FR-RM-003`：创建、修改和清除提醒必须通过 typed command 或本地事务；更新 patch 中 `reminder_minutes_before` 缺省表示保持、`null` 表示清除、整数表示设置。团队提醒以 Core / Server 为权威，个人游客提醒以本地加密 store 为权威并同步，UI 不得保存第二套任务提醒事实。
- `FR-RM-004`：提醒字段必须随 Task snapshot、command result、event、outbox、FFI/CLI/MCP 读取投影、Swift 与 Windows 模型一致传播；旧快照或旧客户端缺少该字段时解码为不提醒，不提升既有 schema version。
- `FR-RM-005`：macOS / iOS 本地通知只是权威提醒字段的设备投影；授权被拒绝或系统投递失败不得改写任务提醒字段或声称已送达。关闭提醒、完成任务或删除任务后不得继续保留旧 pending 通知。

### 4.3 任务循环

- `FR-RPT-001`：Task 可以包含可选 `repeat_rule`，合法值为预设 `daily`、`weekly`、`monthly`、`yearly`，以及自定义规范值 `every:N:(day|week|month|year)`（N 为 `2...99`）；缺省表示不重复，非法值必须由 Domain / Server 拒绝。
- `FR-RPT-002`：创建、修改和清除循环必须通过 typed command；更新 patch 中 `repeat_rule` 缺省表示保持、`null` 表示清除、合法字符串表示设置，旧快照缺失该字段时解码为不重复。
- `FR-RPT-003`：当未完成任务首次转为 `done` 且存在 `repeat_rule` 时，Server 必须在同一权威写事务中创建下一实例：状态为 `todo`，`planned_on` 以及存在的 `starts_on`、`due_on` 按规则推进，保留标题、备注、优先级、负责人、标签、时间块、提醒、路程时间和循环规则，依赖集合为空，版本从 1 开始。
- `FR-RPT-004`：日/周推进固定自然日；月/年推进使用自然月/自然年并在目标月无对应日期时收敛到月末（例如 1 月 31 日 -> 2 月 28/29 日，闰年 2 月 29 日 -> 次年 2 月 28 日）。同一源任务和目标 `planned_on` 必须产生稳定的下一实例身份，重开或重试不得重复生成。
- `FR-RPT-005`：自定义循环 `every:N:unit` 表示每 N 个 unit 推进一次；N=1 必须规范化为对应预设值，不写入 `every:1:*`。UI 自定义编辑允许 1–99，但保存时遵循该规范化规则。

### 4.4 路程时间

- `FR-TR-001`：Task 可以包含可选 `travel_minutes_before` 整数；缺省表示无路程时间，合法范围为 `5...1440` 且必须为 5 的倍数，`0` 或非法步进必须拒绝。
- `FR-TR-002`：路程时间的事件锚点与提醒一致：带 `time_block` 时使用 `planned_on` 项目时区自然日 + `time_block.start_minute`，全天任务使用 `planned_on` 项目时区 `09:00`；出发提醒时间为锚点减去 `travel_minutes_before`，不得改写自然日期或时间块。
- `FR-TR-003`：创建、修改和清除路程时间必须通过 typed command；更新 patch 中缺省表示保持、`null` 表示清除、整数表示设置；旧快照缺失该字段时解码为无路程时间。
- `FR-TR-004`：macOS / iOS 对未完成任务在出发提醒时间晚于当前时间时调度一条本地通知；修改、清除、完成或删除任务后必须清理旧 pending，且不得把本地通知当作第二套权威事实。
- `FR-TR-005`：Travel Time 是任务排期的日历投影：带 `time_block` 的任务在事件开始前形成独立的 `[start_minute - travel_minutes_before, start_minute)` 行程时间块（跨午夜时截断到当天 00:00），不得改写 `time_block`、任务时长、优先级或状态；全天任务不在时间轴绘制块，但在月/列表/全天卡片显示紧凑行程徽标。

## 5. 视图与查询

- `FR-VIEW-001`：R2 必须保留人员与自然日期看板作为次级规划能力。
- `FR-VIEW-002`：R2 必须保留日历视图，日历属于一级入口；顶层规划视图不再提供表格模式，历史持久化值必须兼容回退。
- `FR-VIEW-003`：搜索、筛选和排序必须在当前项目内执行。
- `FR-VIEW-004`：基础统计必须基于同一 snapshot revision。
- `FR-VIEW-005`：报告和导出必须记录使用的项目 revision。
- `FR-VIEW-006`：人员看板、日历和自然日期筛选必须使用项目时区。
- `FR-VIEW-007`：多负责人任务必须出现在每个负责人的人员列。筛选匹配任一负责人。
- `FR-VIEW-008`：把看板任务拖到人员列时，负责人集合替换为目标人员。拖到未分配列时，负责人集合清空。看板拖放只改派，不修改任务日期或顺序；人员排期的移动遵循 `FR-VIEW-015`。
- `FR-VIEW-009`：没有保存的视图选择时，客户端必须默认打开待办清单。
- `FR-VIEW-010`：用户明确选择其他视图后，客户端必须按项目恢复该选择。
- `FR-VIEW-011`：人员排期必须按自然日期显示周或月范围。`starts_on` 与 `due_on` 共同确定任务跨度。
- `FR-VIEW-012`：同一人员行内的任务跨度不得重叠。重叠任务必须分配到不同泳道。
- `FR-VIEW-013`：人员排期必须按项目保存当前日期、横向位置、人员列宽度、日期列宽度和显示密度。
- `FR-VIEW-014`：搜索必须匹配当前项目文档的标题、Markdown 正文和标签；Note 与 Task 共用同一搜索索引。负责人、状态、优先级、文档类型和标签筛选可以组合。
- `FR-VIEW-015`：人员排期中的移动和缩放必须使用 typed command。写入必须保留 `starts_on <= due_on`。

跨端查询规则（`FR-VIEW-003`、`FR-VIEW-014`）：搜索和标题排序都先进行 NFC 规范化、逐 Unicode 标量转小写，再进行 NFC 规范化。搜索按字面子串匹配，保留重音，不把 `ß` 展开成 `ss`。标题按规范化后的 Unicode 顺序比较，连续 ASCII 数字按数值比较；相等时保留快照顺序。标签选项与筛选以 NFC 去重和匹配，区分大小写，不改写快照里的标签。

最近更新按 RFC 3339 表示的时间点倒序（含数字时区偏移和秒的小数），同一时间点保留快照顺序，无效时间戳排在末尾。排序接受 `T`/`Z` 的大小写形式，校验完整输入和公历日期；FFI 时间戳不表示闰秒，排序只接受 `00`–`59` 秒。

日历的“今天”（`FR-VIEW-006`）跟随项目时区的自然日变化，不自动改动用户所选日期；按“今天”时读取当前日期。

## 5.1 Work Item 投影与关系

- `FR-WORK-001`：共享 Work Item 投影必须区分 Kshift Task、GitHub Issue、Pull Request、Discussion、Commit、Review 和 Check；投影不得把外部对象自动转换为本地 Task。
- `FR-WORK-002`：GitHub 原生 sub-issue 与 Kshift local parent/child 必须使用不同关系类型。两者可以同时存在，但不得因标题、项目或普通链接被合并。
- `FR-WORK-003`：`blocks`、`blocked_by` 和 `relates_to` 必须独立建模，不得复用父子关系的方向或语义。
- `FR-WORK-004`：父子图必须检测自引用、多个父事项、缺失目标和循环。循环节点仍可显示，但不得递归展开或静默删除其原始关系。
- `FR-WORK-005`：父事项状态必须显式保存。子事项完成数、阻塞数、逾期数、Review 数和 stale 数只能派生展示，不得回写父状态。自动关闭父事项必须使用独立、显式且可审计的命令。
- `FR-WORK-006`：层级优先分组必须保留匹配事项的祖先上下文；字段优先分组必须对同一筛选结果使用稳定字段顺序和排序。
- `FR-WORK-007`：Work Item 筛选、排序、分组和派生统计必须基于同一已授权 projection 和项目自然日，不得由各视图重复计算不同状态。

## 6. 并发与冲突

- `FR-CON-001`：服务端必须在事务内检查 revision 和实体版本。
- `FR-CON-002`：过期任务写入必须返回冲突。
- `FR-CON-003`：冲突结果必须包含当前项目 revision、实体 ID 和当前实体版本。
- `FR-CON-004`：客户端禁止自动合并任务内容。
- `FR-CON-005`：客户端禁止自动覆盖冲突。
- `FR-CON-006`：UI 必须允许用户刷新或重新提交。
- `FR-CON-007`：成功命令必须保持幂等；按 `SYNC-016` 和[协议幂等规则](../contracts/protocol-v0.1.md#42-幂等)区分成功重放与首次提交。

## 6.1 R3 计划深度

- `FR-R3-001`：父任务和子任务必须属于同一项目。
- `FR-R3-002`：子任务层级禁止形成循环。
- `FR-R3-003`：任务依赖必须属于同一项目。
- `FR-R3-004`：任务依赖禁止直接或间接形成循环。
- `FR-R3-005`：删除父任务前，用户必须删除或移动子任务。
- `FR-R3-006`：`starts_on` 不得晚于 `due_on`。
- `FR-R3-007`：`starts_on` 等于 `due_on` 表示单日任务。
- `FR-R3-008`：`starts_on` 不等于 `due_on` 表示跨日任务。
- `FR-R3-009`：附件必须按项目内 SHA-256 去重。
- `FR-R3-010`：单文件附件上限为 10 MiB。
- `FR-R3-011`：服务端必须校验附件 MIME type、扩展名和内容。
- `FR-R3-012`：附件文件名只保留 basename。
- `FR-R3-013`：回退只允许 Admin。
- `FR-R3-014`：回退必须选择更早的 retained revision。
- `FR-R3-015`：回退创建新 revision，不删除已有历史。
- `FR-R3-016`：回退记录必须保存 `restored_from_revision` 和恢复内容 SHA-256。
- `FR-R3-017`：报告必须固定一个 `source_revision`。
- `FR-R3-018`：工作报告、统计、打印和 PNG 导出必须读取同一个 report snapshot。
- `FR-R3-019`：旧单任务改期必须使用 typed `RescheduleTask` command。命令必须携带 task ID、expected entity version、新的 `starts_on` / `due_on`、原因和 request ID。 显式联动使用 `FR-R3-026` / `FR-R3-027` 的独立 typed 命令。
- `FR-R3-020`：只有 `starts_on` 或 `due_on` 实际变化时才允许生成 append-only reschedule event。事件必须保存 previous/new dates、`delay_days`、`was_overdue_at_change`、reason、actor、occurred_at 和 revision。
- `FR-R3-021`：原始计划基线由最早 retained reschedule event 的 previous dates 确定，不得被后续改期覆盖。当前计划始终是任务当前的 `starts_on` / `due_on`。
- `FR-R3-022`：`delay_days` 必须按自然日计算，等于 `new due_on - previous due_on` 的正数；截止日期提前或只改变开始日期时不得伪造负数延期。
- `FR-R3-023`：`was_overdue_at_change` 必须由服务端按项目时区计算。旧 `due_on` 已早于改期日且任务未完成时为 true。阻塞状态本身不得使该字段为 true。
- `FR-R3-024`：改期任务更新、reschedule event、任务版本递增、项目 revision 和审计记录必须在同一事务内提交。首次提交时任一版本或 revision 过期则整次改期拒绝；成功重放按 `FR-CON-007` 处理。
- `FR-R3-025`：改期历史只能追加。回退必须恢复目标 revision 的完整 reschedule 链，不得删除已有 retained history。
- `FR-R3-026`：默认改期只作用于被选中的任务。联动必须选择独立的显式命令并确认服务端预览。仅允许根任务的起止日期以相同、非零的有符号自然日数整体平移（项目时区；不按 24 小时换算）；单独拉长或缩短仍走单任务改期。沿同项目父子树遍历所有层级，平移根任务及所有未完成后代，保持各自的含首尾自然日工期。已完成后代本身不改，但仍检查其后代；不沿祖先或依赖边改写，不跨项目。最多改变 **50 个任务（含根）**，并受 [协议大小限制](../contracts/protocol-v0.1.md#8-大小限制) 约束；不得截断或拆批提交。
- `FR-R3-027`：联动预览只读，必须返回固定 revision 下的受影响任务集合、各任务预期版本及起止日期前后差异。首次提交时服务端以同一授权和权威状态验证项目、根任务、预览 revision、受影响集合和全部实体版本。缺失/无效日期、平移越界、零位移、非等量平移、项目归属不符、权限不足、超限或前置条件变化，均整笔拒绝；不得悄悄跳过或退回单任务提交。冲突后须刷新并重新预览/确认。成功时每个实际变化任务恰好追加一条 `FR-R3-020` 事件并递增一次实体版本；整个命令只产生一个新项目 revision，符合 `FR-R3-024` / `FR-R3-025` 与 `SYNC-016`。
- `FR-R3-028`：延期预测是只读的自然日关键路径下界，不是实际延期或完成承诺。以固定 `source_revision` 的同项目任务图和项目时区中的 `as_of_date` 计算；未完成任务最早开始为当前 `starts_on`、`as_of_date` 及所有直接前置任务完成日次日的最大值。已完成的前置使用可信 `completed_at` 在项目时区的真实完成日；未完成的前置递归使用其预测完成日。完成后的非状态编辑不得改变真实完成日。预测完成日为最早开始加上当前起止日期的含首尾自然日工期减一天；预计延期为预测完成日与当前 `due_on` 的非负日差。已完成任务不显示预测。不得假定进度百分比、剩余工时、人力或工作日历。
- `FR-R3-029`：预测结果必须携带 `source_revision`、`as_of_date`、算法版本及可解释依据（决定下界的日期或前置任务）。预测只使用权威起止日期和真实完成记录，不得使用投影中以 `planned_on` 补全的起止日期，或以 `updated_at` 推定完成时间。起止日期或真实完成时间缺失、不可信或无效、前置无法解析或预测、依赖成环、日期越界或计算超出预算时，受影响任务返回“未知”及原因，不填零、不猜日期；未受影响且输入完整的任务仍可给出结果。预测不得修改任务、历史、事实 `delay_days`、项目 revision 或 outbox；项目自然日变化后须按新的 `as_of_date` 计算。

## 7. 历史与审计

- `FR-HIS-001`：每次成功写入必须生成审计记录。
- `FR-HIS-002`：审计记录必须包含 actor、command、project、entity 和时间。
- `FR-HIS-003`：R3 历史回退必须生成新的审计记录。
- `FR-HIS-004`：日志禁止包含 token、数据库密码、完整敏感请求体或附件内容。
- `FR-HIS-005`：Snapshot 必须包含有界项目审计记录。Task history 从项目审计记录映射。

## 7.1 Discussion 统一交付工作流

产品范围来自 [Discussion #288（已确认 v36）](https://github.com/wyz541/Kshift/discussions/288) 和 [Feature #289](https://github.com/wyz541/Kshift/issues/289)；[Task #290](https://github.com/wyz541/Kshift/issues/290) 冻结 v1 模型，不交付运行时、持久化、UI、MCP 或 GitHub 同步。

[`workflow.drawio` 第 3 页](../workflow.drawio) 仍是 Kshift 仓库交付流程的权威，[文字镜像](../workflow.md) 与 [KS-GOV](governance.md) 继续约束工单准入、评审、合并、最终验收和关单。下列产品模型不改写这些规则，也不替代 GitHub Project `Status`。Discussion、Issue、Sub-issue、PR、Review、Check 和 Merge 的 provider 事实遵循 [KS-INT](integration.md)；货架、任务列表或驾驶舱的投影不得反向写成工作流或 provider 事实。旧 `TaskStatus` 保持为兼容投影输入，不作为迁移证据，不补造历史。

- `WF-001`：v1 默认模板依序包含需求补充、需求评审、开发方案确认、Issue 工单、PR 验收、Merge、构建、构建产物验收、交付、人工一致性复核和归档。Stage 是模板定义；同一轮的节点按 Stage 实例化。下游只在直接前置节点完成后解锁；未解锁节点不存在于当前有效尝试中，投影显示 `locked`，不是 `not_started`。
- `WF-002`：节点 State 只有 `not_started / in_progress / pending_verification / completed / rejected / cancelled`。矩阵事项只有 `not_started / drafting / pending_confirmation / locked`；结论和证据独立于完成度。每项只绑定一名 DRI，协作角色不能替代 DRI。流程角色和实际身份须分开保存与校验。
- `WF-003`：已发布模板按 key、version 和内容摘要固定；只能执行模板声明的来源 State、事件/Action、目标 State 与 Guard 组合。正常完成仅来自待验证状态；驳回后可显式重做，开启新尝试；需求评审已有 Baseline 锁时，必须用显式回退解冻。门禁缺失、失败、未知或过期时不通过。人工作出最终验收、高风险审批、Merge、发布和回退决策；Agent 可准备证据，不能代替人工。模板只描述声明式动作和副作用，不存任意可执行内容。
- `WF-004`：Fork 声明命名分支、角色和证据要求；Join 只计算同一尝试中取得有效证据的不同分支。`all` 全部通过，`any` 至少一项通过，`quorum(n)` 至少 n 项通过；`role_independent` 每个独立角色均通过，默认要求不同责任人。同一责任人跨角色仅允许模板显式记录例外理由。`any`/`quorum` 必须声明未通过分支的处置；未知或过期证据不计通过。
- `WF-005`：需求补充完成时锁定 Tier 与 Target Platforms。L1 完整；L2 精简市场竞品和产品备选的证据要求；L3 由模板裁去市场竞品和多方案比较、用验收证据代替完整 Demo，并精简开发方案证据，但仍须锁定 Baseline、确认开发方案并经过 Issue 工单及其后的门禁。需求评审的七项为现状基线、效率与收益、市场与竞品、体验目标、Demo、Expected Effect Baseline 和净收益结论；备选与取舍是市场竞品和净收益门禁的证据，不是新增矩阵状态。开发方案的七项为技术可行性/基准、路线、架构、合同/数据、平台实现、测试映射、风险/回滚。裁剪由模板生成，可审计，执行人不可删除门禁；高风险升级须记录原因，不能降级来规避门禁。适用的 Demo 须确认，不适用须有原因和人工审批。
- `WF-006`：平台只作为需求补充的版本化元数据写入；下游引用同一 revision 并继承相同平台集合，不得局部维护。增加或变更平台必须回到需求补充并有偏离/需求变更审批；旧尝试保留原平台 revision。角色或平台的实际取值不推断客户端权限。
- `WF-007`：Expected Effect Baseline 保存目标指标、体验边界和验收口径。首次 `draft`，在需求评审接受 Demo 或模板允许的替代证据后锁定为 v1。回退到需求评审或更早时，已锁定 Baseline 变为 `unfrozen`，保留上一锁定版本；重新锁定才递增为 v2，反复回退不额外递增。回退到更晚节点保留已锁定版本。历史证据不可覆盖。
- `WF-008`：回退是显式 Transition，必须提供目标和原因，目标为已到达的来源节点或其上游；归档可重开。回退开启目标的新尝试，使其后已物化的尝试失效并重新锁定；旧状态、证据、偏离、Baseline 和 Discussion 事件保留。回退预检须显示目标、失效范围和 Baseline 影响；不会撤销外部 Merge、PR 或发布事实。
- `WF-009`：每个成功 Transition 默认产生自动 Discussion 写回意图（完成、驳回、回退等均无开关），不是门禁或矩阵项；同一事件重试使用同一写回身份。Transition、审计和写回意图应原子记录。外部写回、权限、重试与对账由运行时与 GitHub mutation queue 负责，失败不等同于写入成功，也不把门禁变为人工补写。

- `WF-010`：运行时以项目成员身份和受信部署配置中的工作流角色授权共同检查调用者；当前尝试的矩阵 DRI 负责提交证据，协作者不能代签。人工授权只用于独立保管的人类凭据；缺少授权、证据或可核实 provider 事实时拒绝。证据登记与门禁结果不同，客户端不得提交判定结果。
- `WF-011`：实例使用独立 Workflow revision；预检和执行使用同一服务端判定，执行在事务中复核。证据、旧尝试、锁定版本、事件和 Discussion 写回意图可追溯；外部操作的未知结果复用 GitHub mutation queue 的对账路径，不提交第二条评论。
- `WF-012`：生产自动化只允许代码级 allowlist 中的一个边：revision 0、RequirementsIntake、`NotStarted → InProgress`、Start、同一 attempt、无 guard/rollback/unlock successor、无链式 Transition，副作用只有一次 Discussion writeback，且 binding/来源 visible、untruncated、fresh。授权依据是服务端认证出的独立 automation principal 与项目 `observe`/`enforce`/`suspended` policy，不是真人确认、人类角色或客户端自报字段；`observe` 只产生计划，`enforce` 才可 prepare/execute，`suspended`/过期拒绝新 execute，但原 principal/command 仍可查询既有 receipt 或建立 recovery observation。首次无 intent Recover 必须在同一 command advisory lock 内持久化服务端 first-seen 和 TTL observation，返回 PENDING；重复 Recover 返回同一 observation，只有 server first-seen+TTL 到期后才可建立同一 terminal tombstone，迟到 Prepare/Execute 必须拒绝。Automation workflow role 只是 evaluator overlay，不得进入 `WorkflowDri`/矩阵 DRI；event、receipt、observation、tombstone 和 recent-history projection 必须携带 `authorization_basis` 与 automation principal/policy/epoch/role/bot，以区别 human DRI。Policy 一经创建即 sticky，无 policy 才保留既有 v1 路由，创建后不得回落到 legacy Execute 或旧 S3 manual commit。prepare/execute/recover 使用同一 command identity 和规范化摘要；provider 写回 Unknown 不得触发 Transition 重发。高风险动作、人工 attestation、Baseline/平台、仓库绑定、Merge、发布、归档、Project Status 和 ACL 仍禁止自动化。详细协议见 [Workflow Contract §8](../contracts/workflow-v1.md#8-workflow-automation-authorization-311)。

## 7.2 外部事实与统一交付流水线

- `WF-PIPE-001`：执行权归属 Agent 与外部工具，事实存储权归属 GitHub，有效阶段裁决权归属 Kshift。Kshift 不得因拥有 GitHub 写能力而将自由外部操作改为必须由自身执行。
- `WF-PIPE-002`：GitHub surface state 只表示外部事实已发生；有效节点和有效 Stage 必须由 Kshift 基于同一 fact revision、template pin 和 ruleset pin 计算，不得直接把 provider state 映射为完成。
- `WF-PIPE-003`：统一交付模板 v1 固定 15 个节点，并按现有 11 个宏观 Stage 分组。Stage 是宏观生命周期，Node 是 Stage 内核验项；模板必须冻结每个 Stage 的 Entry/Exit/Invariant 规则引用，以及 Forward/Rollback/Close Transition 图。禁止把 15 个节点升级成破坏既有语义的 15 个 `WorkflowStage`，也禁止客户端按 ordinal 自造跳阶路径。
- `WF-PIPE-004`：裁决输入必须绑定项目、binding、主工单锚点、provider identity、source version、freshness、visibility 和已导入关系。跨项目、跨 binding 或不可见实体不得进入有效图。
- `WF-PIPE-005`：规则只能属于 `FIELD / TEXT / CROSS_ENTITY / TEMPORAL / FRESHNESS / GRAPH` 六类，结果为 `PASS / FAIL / UNKNOWN / STALE / WAITING`，severity 只能是 `BLOCKER / WARNING`。GitHub/Kshift fact 的 PASS 必须携带 evidence identity、authority、source version、freshness、visibility 和 observed time；GitHub evidence 必须解析到同一 facts source 与图对象，任意 authority 的 PASS 绑定 source 都必须 fresh 且未截断，PASS evidence 必须 fresh/visible 且不晚于 evaluated_at。truncated source/object 或 quarantined object 不得进入 PASS；graph truncated 时相关 CROSS_ENTITY/GRAPH 规则必须 fail closed。外部能力缺口只能为 UNKNOWN/WAITING，不得写成 PASS。
- `WF-PIPE-006`：聚合优先级固定为无有效豁免的 `BLOCKER/FAIL > BLOCKER/UNKNOWN > BLOCKER/STALE > COMPLIANT`。`WARNING/FAIL`、`WARNING/UNKNOWN` 和 `WARNING/STALE` 不阻断 Compliance，但必须显示；`WAITING` 不是 `WorkflowGateVerdict`，不得自行记为通过。
- `WF-PIPE-007`：任何参与有效推进的 Blocker unknown、stale、missing、graph truncation 或不可验证事实不得产生 Compliant。有效节点之后全部规则必须 WAITING，有效前缀内不得出现 WAITING；未来事实不得污染当前 blockers、warnings、next conditions 或 compliance。inferred 领先 effective 时必须存在 blocker/gap，并以 `blocked_transition_id` 指向被阻断的第一条 Forward/Close 边；历史回退才使用 Rollback。没有生产能力来源的规则必须返回 GAP/UNKNOWN，不能伪造 PASS；Warning 级 GAP 可保留 Compliant 聚合但必须显式投影。
- `WF-PIPE-008`：规则和模板只按 key、version、content SHA-256 固定。修改节点顺序、Stage 边界、Transition、规则代码、severity 或聚合语义必须提升模板或规则版本；不得静默改写存量裁决。
- `WF-PIPE-009`：豁免只作用于指定 rule code，必须含 reason、approver、issued_at、expires_at 和 ruleset version。豁免必须满足 `issued_at <= evaluated_at < expires_at`；尚未生效、过期、缺审批或版本不匹配的豁免无效，不得扩大为节点或全局豁免。
- `WF-PIPE-010`：主锚点、原生关系、Kshift-local 关系和异常图谱必须分型。孤儿、多主冲突、循环引用和截断图必须隔离，不得参与 PASS，也不得导致无界遍历。
- `WF-PIPE-011`：开发者 UI 与 MCP 必须消费同一 `DeliveryPipelineSnapshot`，绑定同一 facts/template/ruleset/result revision。客户端不得复制求值器、手改 PASS 或建立第二套有效阶段。
- `WF-PIPE-012`：统一流水线是只读裁决，不授予 GitHub、workflow、规则、豁免、模板或节点推进写权限。Agent 写入后必须回到 GitHub 事实导入，再按新的 fact revision 重算。

## 8. 关联合同

- [KS-INT](integration.md)：GitHub 原生 sub-issue、外部对象身份和本地父子关系分型。
- [Protocol Contract](../contracts/protocol-v0.1.md)：ID、负责人集合、时区、命令、快照和审计记录。
- [Local-First Sync Contract](../contracts/local-first-sync-v1.md)：游客本地权威、加密存储、显式登录同步、离线 outbox、冲突、密钥与设备生命周期。
- [Workspace Contract](../contracts/workspace-v1.md)：Workspace、成员角色、默认迁移、兼容读取和 Workspace 命令合同。
- [Workflow Contract v1](../contracts/workflow-v1.md)：交付模型、模板和兼容边界。
- [Unified Delivery Pipeline Contract v1](../contracts/pipeline-v1.md)：只读事实裁决、15 节点、criteria、图隔离和 UI/MCP 同源输出。
- [kshift.proto](../../proto/kshift/v1/kshift.proto)：`kshift.v1` 类型定义。

## 9. 验收入口

- 交付工作流：`buf lint`、`cargo test -p kshift-contract workflow`、`./scripts/check-r0.sh`；端到端见 [Acceptance #295](https://github.com/wyz541/Kshift/issues/295)。
- 负责人和时区：[Issue #16](https://github.com/wyz541/Kshift/issues/16)
- 任务和视图：[Issue #7](https://github.com/wyz541/Kshift/issues/7)、[Issue #8](https://github.com/wyz541/Kshift/issues/8)
- 历史与审计：[MVP](../MVP.md)、[R1 Acceptance](../r1-acceptance.md)
- 本地优先与加密同步：[Feature #598](https://github.com/wyz541/Kshift/issues/598)、[Task #599](https://github.com/wyz541/Kshift/issues/599)
- 迁移来源：[ADR-0008](../adr/0008-task-ownership-and-time-zones.md)

## 10. 变更和回滚

改变项目隔离、文档身份 / 路径、任务版本、负责人或时区语义时，必须先建立 Research 或 Task Issue。合同和客户端映射必须在同一个 PR 更新。

回滚使用 Git 中上一版 Active Spec。回滚禁止自动改写已有自然日期或业务数据，也禁止把个人本地加密文档降级为明文或破坏未同步 outbox。

交付工作流模板变更发布新版本，不静默迁移旧实例。回退文档合同或禁用入口时保留旧 Task、Note、provider 事实、已记录历史与用户已导出的 Markdown 文件。
