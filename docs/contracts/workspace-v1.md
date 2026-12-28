---
slug: /contracts/workspace-v1
title: Kshift Workspace Contract v1
type: reference
status: active
version: "1.0"
updated: "2026-12-28"
keywords:
  - Workspace
  - Tenant
  - 权限
  - 默认空间
  - gRPC
  - FFI
description: 定义 Kshift 在 kshift.v1 中新增的 Workspace 边界、默认个人空间、团队成员角色、兼容迁移、命令幂等和跨适配器投影。
---

# Kshift Workspace Contract v1

> 结论：Workspace 是 Project 之上的服务端一级隔离边界。本文件是 `kshift.v1` 的 additive 扩展合同，领域语义以 [KS-DOMAIN](../specs/domain.md)、实现边界以 [KS-ARCH](../specs/architecture.md)、用户界面以 [KS-UI](../specs/ui.md) 为准。现有 project-scoped 请求形状和字段编号保持不变。

## 1. 范围与兼容原则

- `kshift.v1` 只做兼容扩展：新增 message/enum/RPC/optional 字段；不得删除或重编号既有字段。
- 既有 `Project`、`ProjectMember`、`Task`、`ProjectSnapshot`、`ProjectChangeEvent`、`WatchProjectChanges` 和 `ExecuteCommand` 的行为保持；新 Workspace 归属与授权在服务端追加。
- 旧客户端省略 `workspace_id` 时仍可工作，且只能看到调用者通过 active `ProjectMember` 可访问的项目；新客户端必须显式携带当前 `workspace_id`。
- Workspace 的 additive 扩展不提升既有 snapshot/event `SCHEMA_VERSION`（当前为 `3`）；旧客户端继续按 version 3 解析并忽略未知的 `Project.workspace_id`。任何无法被旧客户端解释的版本提升都必须通过独立 Decision 和新协议版本处理。
- 所有 Workspace 角色、成员关系和项目归属由服务端认证和事务裁决；客户端、FFI、CLI、MCP 不得提交可信 actor/role 或复制权限逻辑。
- 团队 Workspace 成员邀请主路径为 7 天、单次、可撤销的分享链接；不提供联网用户/系统通讯录/Apple ID 搜索，不发送邮件。交互式身份 provider 仅使用 Sign in with Apple（见 [Local-First Sync Contract](local-first-sync-v1.md)）。Workspace 删除、所有权转移、跨 Workspace 移动 Project、公开的邮箱/密码或匿名注册与 SSO 仍不在范围（Sign in with Apple 可按身份合同创建账号）。旧 `UpsertWorkspaceMember` 保留为内部/旧客户端兼容，不再作为新客户端 UI 邀请主路径。

## 2. 数据模型与 ID

### 2.1 Enums

```proto
enum WorkspaceKind {
  WORKSPACE_KIND_UNSPECIFIED = 0;
  WORKSPACE_KIND_PERSONAL = 1;
  WORKSPACE_KIND_TEAM = 2;
}

enum WorkspaceRole {
  WORKSPACE_ROLE_UNSPECIFIED = 0;
  WORKSPACE_ROLE_OWNER = 1;
  WORKSPACE_ROLE_ADMIN = 2;
  WORKSPACE_ROLE_MEMBER = 3;
  WORKSPACE_ROLE_GUEST = 4;
}

enum WorkspaceInviteStatus {
  WORKSPACE_INVITE_STATUS_UNSPECIFIED = 0;
  WORKSPACE_INVITE_STATUS_PENDING = 1;
  WORKSPACE_INVITE_STATUS_ACCEPTED = 2;
  WORKSPACE_INVITE_STATUS_REVOKED = 3;
  WORKSPACE_INVITE_STATUS_EXPIRED = 4; // derived when expires_at <= server time
}

enum WorkspaceInviteErrorCode {
  WORKSPACE_INVITE_ERROR_UNSPECIFIED = 0;
  WORKSPACE_INVITE_ERROR_NOT_FOUND = 1;
  WORKSPACE_INVITE_ERROR_EXPIRED = 2;
  WORKSPACE_INVITE_ERROR_REVOKED = 3;
  WORKSPACE_INVITE_ERROR_ALREADY_ACCEPTED = 4;
  WORKSPACE_INVITE_ERROR_ROLE_FORBIDDEN = 5;
  WORKSPACE_INVITE_ERROR_WORKSPACE_NOT_FOUND = 6;
}
```

### 2.2 Messages

```proto
message Workspace {
  string id = 1;
  string name = 2;
  WorkspaceKind kind = 3;
  string color_hex = 4;
  uint64 version = 5;
  google.protobuf.Timestamp created_at = 6;
  google.protobuf.Timestamp updated_at = 7;
}

message WorkspaceMember {
  string user_id = 1;
  WorkspaceRole role = 2;
}

message WorkspaceInviteLink {
  string id = 1;
  string workspace_id = 2;
  WorkspaceRole role = 3;
  WorkspaceInviteStatus status = 4;
  string created_by = 5;
  google.protobuf.Timestamp created_at = 6;
  google.protobuf.Timestamp expires_at = 7;
  optional google.protobuf.Timestamp revoked_at = 8;
  optional google.protobuf.Timestamp accepted_at = 9;
  optional string accepted_by = 10;
}

message WorkspaceAccess {
  string workspace_id = 1;
  WorkspaceRole role = 2;
}

message ProjectAccess {
  string project_id = 1;
  ProjectRole role = 2;
}
```

- `Workspace.id`、`project.id`、`user.id` 都由服务端解析为 UUID；客户端不得从 ID 推断权限。
- `Workspace.name` 去除首尾空白后必须是 1–120 个 Unicode 字符；`color_hex` 必须是 `#RRGGBB`，服务端统一大写；`kind` 创建后不可变。
- `Workspace.version` 从 1 开始，每次成功 Workspace 命令递增 1；`WorkspaceMember` 不单独暴露版本。
- 每个 active `app_user` 必须拥有一个 `workspace.kind=personal` 的默认个人 Workspace；个人 Workspace 初始名称为“个人空间”，默认色 `#0A84FF`，只有一个 `owner`，不可添加其他成员或删除。
- 每个 Project 必须有且只有一个 `workspace_id`；`ProjectMember` 是 Project 内角色，不是 Workspace 角色的替代品。

### 2.3 对既有消息的 additive 修改

```proto
message Project {
  // fields 1..6 unchanged
  string workspace_id = 7;
}

message ListProjectsRequest {
  optional string workspace_id = 1;
}

message ListProjectsResponse {
  repeated Project projects = 1;
  repeated ProjectAccess access = 2;
}

message CreateProjectCommand {
  string name = 1;
  string time_zone = 2;
  optional string workspace_id = 3;
}

message ErrorDetail {
  // fields 1..8 unchanged
  optional string workspace_id = 9;
  optional uint64 current_workspace_version = 10;
  optional WorkspaceInviteErrorCode workspace_invite_error = 11;
}
```

- 新服务端的 `Project.workspace_id` 始终非空；旧服务端返回空字符串，客户端必须把空值视为旧数据且不得因此丢弃项目。`ListProjectsResponse.access` 是新增字段：旧服务端返回空数组，客户端不得把缺失或 `PROJECT_ROLE_UNSPECIFIED` 当作额外授权，写操作仍由服务端裁决。`ErrorDetail` 新增 `workspace_id`（field 9）、`current_workspace_version`（field 10）与 `workspace_invite_error`（field 11）用于 Workspace/邀请错误；既有字段编号与含义保持不变。项目列表继续按 `name ASC, id ASC` 稳定排序。
- `ListProjectsRequest.workspace_id`：
  - 存在时：调用者必须为 active Workspace 成员。Workspace `owner`/`admin` 返回该 Workspace 内全部项目元数据；`member`/`guest` 只返回存在 active `ProjectMember` 的项目。`access` 与 `projects` 一一对应，`ProjectRole` 为 `PROJECT_ROLE_UNSPECIFIED` 表示仅元数据、无任务读取权限。
  - 缺省时：兼容旧客户端，返回调用者在全部 Workspace 中拥有 active `ProjectMember` 的项目；不得因 Workspace Owner/Admin 身份返回其未加入项目的任务/GitHub 数据。`access` 仍返回调用者的项目角色。
- `CreateProjectCommand.workspace_id`：
  - 存在时：要求目标 Workspace 的 active `owner`/`admin`；项目创建到该 Workspace，创建者自动获得 `ProjectRole.ADMIN`。
  - 缺省时（旧客户端）：在调用者的个人 Workspace 创建，创建者同时是 Workspace Owner 与 Project Admin。
  - 缺少相应 Workspace 角色或跨 Workspace 伪造 `workspace_id` 一律 `PERMISSION_DENIED`。

## 3. RPC 合同

以下八个 RPC 为 `KshiftService` additive 扩展，均沿用 TLS/HTTP2、deadline、取消和结构化错误规则：

```proto
rpc ListWorkspaces(ListWorkspacesRequest) returns (ListWorkspacesResponse);
rpc GetWorkspaceSnapshot(GetWorkspaceSnapshotRequest) returns (GetWorkspaceSnapshotResponse);
rpc SearchWorkspaceMemberCandidates(SearchWorkspaceMemberCandidatesRequest)
    returns (SearchWorkspaceMemberCandidatesResponse); // legacy compatibility only
rpc ExecuteWorkspaceCommand(ExecuteWorkspaceCommandRequest)
    returns (ExecuteWorkspaceCommandResponse);
rpc CreateWorkspaceInviteLink(CreateWorkspaceInviteLinkRequest)
    returns (CreateWorkspaceInviteLinkResponse);
rpc ListWorkspaceInviteLinks(ListWorkspaceInviteLinksRequest)
    returns (ListWorkspaceInviteLinksResponse);
rpc RevokeWorkspaceInviteLink(RevokeWorkspaceInviteLinkRequest)
    returns (RevokeWorkspaceInviteLinkResponse);
rpc AcceptWorkspaceInviteLink(AcceptWorkspaceInviteLinkRequest)
    returns (AcceptWorkspaceInviteLinkResponse);
```

```proto
message ListWorkspacesRequest {}

message ListWorkspacesResponse {
  repeated Workspace workspaces = 1;
  repeated WorkspaceAccess access = 2;
}

message GetWorkspaceSnapshotRequest {
  string workspace_id = 1;
}

message GetWorkspaceSnapshotResponse {
  string schema_version = 1;
  Workspace workspace = 2;
  WorkspaceRole actor_role = 3;
  repeated User users = 4;
  repeated WorkspaceMember members = 5;
  google.protobuf.Timestamp generated_at = 6;
}

message SearchWorkspaceMemberCandidatesRequest {
  string workspace_id = 1;
  string query = 2;
  uint32 limit = 3;
}

message SearchWorkspaceMemberCandidatesResponse {
  repeated User candidates = 1;
}

message WorkspaceCommandEnvelope {
  string client_id = 1;
  string command_id = 2;
  string workspace_id = 3;
  optional uint64 expected_workspace_version = 4;

  oneof command {
    CreateWorkspaceCommand create_workspace = 10;
    UpdateWorkspaceCommand update_workspace = 11;
    UpsertWorkspaceMemberCommand upsert_workspace_member = 12;
    RemoveWorkspaceMemberCommand remove_workspace_member = 13;
  }
}

message CreateWorkspaceCommand {
  string name = 1;
  string color_hex = 2;
}

message UpdateWorkspaceCommand {
  optional string name = 1;
  optional string color_hex = 2;
}

message UpsertWorkspaceMemberCommand {
  string user_id = 1;
  WorkspaceRole role = 2;
}

message RemoveWorkspaceMemberCommand {
  string user_id = 1;
}

message ExecuteWorkspaceCommandRequest {
  WorkspaceCommandEnvelope command = 1;
}

message WorkspaceCommandResult {
  string command_id = 1;
  uint64 workspace_version = 2;
  Workspace workspace = 3;
  optional WorkspaceMember member = 4;
  optional string removed_user_id = 5;
}

message ExecuteWorkspaceCommandResponse {
  WorkspaceCommandResult result = 1;
}

message CreateWorkspaceInviteLinkRequest {
  string client_id = 1;
  string command_id = 2;
  string workspace_id = 3;
  uint64 expected_workspace_version = 4;
  WorkspaceRole role = 5;
}

message CreateWorkspaceInviteLinkResponse {
  WorkspaceInviteLink invite = 1;
  string invite_url = 2;            // raw token returned exactly once; never logged
  uint64 workspace_version = 3;
}

message ListWorkspaceInviteLinksRequest {
  string workspace_id = 1;
}

message ListWorkspaceInviteLinksResponse {
  repeated WorkspaceInviteLink invites = 1; // metadata only; never raw token/url
}

message RevokeWorkspaceInviteLinkRequest {
  string client_id = 1;
  string command_id = 2;
  string workspace_id = 3;
  string invite_link_id = 4;
  uint64 expected_workspace_version = 5;
}

message RevokeWorkspaceInviteLinkResponse {
  WorkspaceInviteLink invite = 1;
  uint64 workspace_version = 2;
}

message AcceptWorkspaceInviteLinkRequest {
  string client_id = 1;
  string command_id = 2;
  string invite_token = 3;          // capability secret; never logged
}

message AcceptWorkspaceInviteLinkResponse {
  string workspace_id = 1;
  Workspace workspace = 2;
  WorkspaceMember member = 3;
  string invite_link_id = 4;
  uint64 workspace_version = 5;
}
```

### 3.1 `ListWorkspaces`

- 按调用者的 active Workspace 成员关系返回 `workspaces` 与一一对应的 `access`。
- 排序：个人 Workspace 第一，随后团队 Workspace 按 `name ASC, id ASC`；同一响应内不得重复 Workspace。
- 调用者没有个人 Workspace 时，服务端必须在该读请求的事务内幂等创建个人 Workspace（或由 migration/创建用户流程保证存在），随后正常返回。

### 3.2 `GetWorkspaceSnapshot`

- 需要 active Workspace 成员身份；`actor_role` 始终是服务端认证出的 Workspace 角色。
- `owner`/`admin` 获得完整 `users` 与 `members` 目录；`member`/`guest` 获得 `workspace`、`actor_role` 和 `generated_at`，`users` 与 `members` 必须为空（成员目录仅管理角色可见）。
- 跨 Workspace 或无权访问统一返回 `PERMISSION_DENIED`，不得以 `NOT_FOUND` 暴露 Workspace 是否存在。
- 响应不得包含其他 Workspace 的项目、成员、任务、审计、GitHub 或自动化对象。

### 3.3 `SearchWorkspaceMemberCandidates`

- 仅 Workspace `owner`/`admin` 可调用；个人 Workspace 一律返回 `FAILED_PRECONDITION`（不能添加成员）。
- 仅返回 active `app_user` 中尚未属于该 Workspace 的候选，按 `display_name ASC, id ASC` 稳定排序；`query` 做 NFC + 大小写不敏感匹配 `display_name` 与 `id`，空查询返回前 `limit` 项。
- `limit` 缺省为 20，范围 1–50；超出范围返回 `INVALID_ARGUMENT`。不得返回不活跃用户、其他 Workspace 的成员关系或敏感凭据。
- 该接口仅是旧客户端/内部兼容的联网用户搜索入口，新客户端 UI 不得调用；新邀请主路径为 3.6 的链接邀请，且不提供用户/通讯录/Apple ID 搜索。

### 3.4 `ExecuteWorkspaceCommand`

- `workspace_id` 必须由客户端提供：`CreateWorkspace` 时它是客户端生成的新 Workspace UUID（与既有 `CommandEnvelope.project_id` 用于 `CreateProject` 的约定一致），必须尚未被使用，且 `expected_workspace_version` 必须缺省或为 0；非 0 返回 `INVALID_ARGUMENT`，已存在且不能构成匹配成功重放时返回 `ALREADY_EXISTS`。
- `UpdateWorkspace`、`UpsertWorkspaceMember`、`RemoveWorkspaceMember` 时 `workspace_id` 是目标 Workspace ID，必须提供 `>= 1` 的 `expected_workspace_version`；版本不等于当前值时拒绝为冲突并返回当前 Workspace 版本（不得部分写入）。
- `CreateWorkspaceCommand` 创建 `kind=team` Workspace；任意 active `app_user` 可创建，创建者为 `owner`，Workspace 初始只有一个 owner 成员，初始 `version=1`。成功结果必须返回新建的 `Workspace`，且 `WorkspaceCommandResult.workspace_version` 与 `workspace.version` 一致。
- `UpdateWorkspaceCommand`：团队 Workspace 仅 `owner`/`admin`，个人 Workspace 仅其 owner；不得改变 `kind`；只修改存在的 optional 字段；成功递增 Workspace 版本。
- `UpsertWorkspaceMemberCommand`：
  - 仅 `owner`/`admin` 调用；目标 `user_id` 必须是 active `app_user`；个人 Workspace 不提供成员写命令，`UpsertWorkspaceMember` 与 `RemoveWorkspaceMember` 一律返回 `FAILED_PRECONDITION`（创建/迁移流程除外）。
  - `owner` 可授予/变更 `owner`、`admin`、`member`、`guest`；`admin` 只能添加/变更 `member`、`guest`，不得修改 `owner`、`admin` 或自身角色为更高角色。
  - 不得把最后一个 `owner` 降级；重复添加同一用户按 upsert 处理并保持幂等；成员变更不自动添加任何 ProjectMember。
- `RemoveWorkspaceMemberCommand`：
  - 仅 `owner`/`admin` 调用；个人 Workspace 的 Owner 不可移除；团队 Workspace 不得移除最后一个 `owner`；`admin` 只能移除 `member`/`guest`，不能移除 `owner`/`admin`。
  - 活跃任务指派指状态不为 `done` 且负责人集合包含目标用户的任务；若在该 Workspace 任一项目存在此类指派，必须返回 `FAILED_PRECONDITION` 且不修改任何表。检查通过后在同一事务删除该用户在该 Workspace 下所有 `project_member` 与 `workspace_member`；已完成任务可保留历史负责人显示，但不得再把该用户作为新指派目标。
  - 成功记录 Workspace 审计并递增 Workspace 版本。
- 成功结果语义：`WorkspaceCommandResult.workspace` 始终是提交后的 Workspace；`member` 仅 `UpsertWorkspaceMember` 返回；`removed_user_id` 仅 `RemoveWorkspaceMember` 返回；`workspace_version` 必须等于返回的 `workspace.version`。
- Workspace 写入事件/审计至少记录：`workspace_created`、`workspace_updated`、`workspace_member_upserted`、`workspace_member_removed`；记录 actor、command_id、目标 user/role、变更前后摘要和 UTC 时间。审计不保存凭据或未授权的其他 Workspace 数据。

### 3.5 幂等与并发

- Workspace 命令统一使用 `(client_id, command_id)` 幂等键；同一键、同一 actor、同一 Workspace 和规范化请求摘要的成功重放必须返回首次结果，不得再次递增版本或写入第二条审计。
- 同键但请求摘要、actor 或 Workspace 不同必须拒绝，不得覆盖首次结果。
- Workspace 版本过期返回结构化冲突；冲突不得写入成功结果表。
- 输入校验优先于 Workspace 角色检查以外的数据库写入；授权失败优先于并发冲突；失败不产生部分成员关系、项目归属或审计。

### 3.6 链接邀请 RPC 与生命周期

- `CreateWorkspaceInviteLink`：仅团队 Workspace `owner`/`admin`；`owner` 可按既有角色矩阵创建 `owner/admin/member/guest` 链接，`admin` 只能创建 `member/guest` 链接；个人 Workspace `FAILED_PRECONDITION`。服务端生成至少 256-bit CSPRNG token，固定 `expires_at = created_at + 7 days`（服务端时钟，不接受客户端过期时间），DB 只保存 SHA-256 摘要；原始 token 只出现在本次 `invite_url` 中。成功递增 Workspace 版本并记录 `workspace_invite_created` 脱敏审计。
- `ListWorkspaceInviteLinks`：仅团队 Workspace `owner`/`admin`；返回该 Workspace 的链接元数据（`pending/accepted/revoked/expired` 由服务端计算），从不返回原始 token 或 invite URL；Admin 只返回其可管理的 Member/Guest 链接，不能看到/操作 Owner/Admin 链接；个人 Workspace 拒绝。
- `RevokeWorkspaceInviteLink`：仅团队 Workspace `owner`/`admin`，必须带 `expected_workspace_version`；已接受链接不可撤销，未接受/已过期链接可按幂等语义撤销；Admin 只能撤销 Member/Guest 链接；成功递增 Workspace 版本并写审计，未知 ID 返回 `NOT_FOUND` 且不泄露其他 Workspace。
- `AcceptWorkspaceInviteLink`：调用者必须是有有效服务端会话的 active `app_user`（生产环境仅由 Sign in with Apple 建立）；token 必须是未过期、未撤销、未接受的团队链接。服务端事务锁邀请行与 Workspace，校验角色矩阵后写入 `workspace_member`、消费邀请、递增 Workspace 版本并写 `workspace_invite_accepted` 审计；同一用户重复接受幂等且不降级其既有角色，其他用户重放返回 `ALREADY_ACCEPTED`；不自动写 `project_member`。无效 token 返回 `NOT_FOUND` 且不泄露 Workspace；过期/撤销/已接受分别通过 `workspace_invite_error` 返回明确状态；并发接受最多一个成功。
- 邀请链接不接受客户端提交的 `actor_id`、`user_id`、Workspace role 或 `workspace_id` 作为授权依据；服务端从会话解析接受者身份，从数据库解析邀请 Workspace/角色。链接 token 不进入日志、URL analytics、审计正文或 MCP。
- 兼容：`workspace.member_candidates.search` 与 `UpsertWorkspaceMember` 继续服务旧客户端/内部管理，但新 UI 只展示链接邀请；不发送邮件、不做公开目录或 Apple ID 搜索。

## 4. 团队成员与项目权限矩阵

| 操作 | Personal Owner | Team Owner | Team Admin | Team Member | Team Guest |
| --- | --- | --- | --- | --- | --- |
| `workspace.list` / 读取自身角色 | 允许 | 允许 | 允许 | 允许 | 允许 |
| 查看 Workspace 元数据 | 允许 | 允许 | 允许 | 允许（只读） | 允许（只读） |
| 查看成员目录 | 允许（仅自己） | 允许 | 允许 | 禁止（snapshot 为空） | 禁止（snapshot 为空） |
| 改名/改色 | 允许 | 允许 | 允许 | 禁止 | 禁止 |
| 创建团队 Workspace | 不适用（个人 Owner 也是普通用户） | 允许 | 允许 | 允许 | 允许 |
| 创建项目于当前 Workspace | 允许 | 允许 | 允许 | 禁止 | 禁止 |
| 查看 Workspace 全部项目元数据 | 仅自己的项目 | 允许 | 允许 | 禁止 | 禁止 |
| 管理项目成员（`project.member.add`） | 仅自己的项目 | 允许（不绕过项目数据） | 允许（不绕过项目数据） | 仅自己有 Project Admin 的项目 | 禁止 |
| 读取项目任务/审计/附件/GitHub | 仅 ProjectMember | 仅 ProjectMember | 仅 ProjectMember | 仅 ProjectMember | 仅 ProjectMember |
| 添加/变更/移除成员（旧 upsert 兼容） | 不允许（个人 Workspace 无成员） | 任意角色（保留至少一个 Owner） | Member/Guest | 禁止 | 禁止 |
| 创建/查看/撤销邀请链接 | 禁止（个人空间不邀请） | 允许（可按矩阵创建角色链接） | 仅 Member/Guest | 禁止 | 禁止 |
| 接受邀请链接 | 不适用（个人空间不邀请） | 有效链接 + 已认证账号 | 有效链接 + 已认证账号 | 有效链接 + 已认证账号 | 有效链接 + 已认证账号 |
| 删除 Workspace / 转移所有权 | 禁止 | 首期禁止 | 禁止 | 禁止 | 禁止 |

- `guest` 不得被授予 `ProjectRole.ADMIN`；Guest 的 ProjectRole 只能是 `VIEWER` 或 `EDITOR`。
- Workspace Owner/Admin 对 ProjectMember 的管理权限不等于任务内容读取权限；`GetProjectSnapshot`、`GetTask`、`GetTaskHistory`、`WatchProjectChanges`、附件、Plan Depth、GitHub 派生数据和 Workflow/GitHub 写入仍要求 active `ProjectMember` 及相应项目角色。
- `AddProjectMemberCommand` 的目标用户必须是项目所属 Workspace 的 active 成员；否则失败且不写入。`ProjectMember` 只能引用 active Workspace 成员。

## 5. 默认 Workspace 与数据迁移

迁移必须在一个事务内完成，并保留所有既有项目 ID、project revision、Task、Audit、附件、Workflow 和 GitHub binding：

1. 为每个 active `app_user` 创建个人 Workspace（`kind=personal`、`name=个人空间`、`color_hex=#0A84FF`），并插入 `(workspace_id,user_id,owner)`。
2. 若存在任何现有项目，为现有项目创建一个团队 Workspace：`kind=team`、`name=默认工作区`、`color_hex=#5E5CE6`；没有任何现有项目时不需要创建迁移团队 Workspace。
3. 将所有既有 `project.workspace_id` 回填为该迁移团队 Workspace；迁移后设置 `NOT NULL`。
4. 迁移团队 Workspace 成员映射：
   - active `app_user.is_admin=true` → `owner`；
   - 否则，若用户在任意现有项目为 `project_member.role IN ('admin','editor')` → `member`；
   - 否则，若用户仅有 `viewer` 项目角色 → `guest`；
   - 否则不加入迁移团队 Workspace（其个人 Workspace 仍存在）。
5. 若迁移团队 Workspace 没有 Owner，按 `created_at ASC, id ASC` 选择最早 active `app_user` 提升为 `owner`；仅当存在现有项目但没有任何 active 用户时，迁移必须明确失败，不得创建无主团队 Workspace。
6. 把全部既有 `project_member` 用户写入对应 Workspace 成员关系（若已由第 4 步写入则保留更强角色；editor/admin 映射 member，viewer 映射 guest，is_admin 映射 owner），包括非活跃用户的既有成员记录；Workspace 访问仍要求 active `app_user`，但迁移不得遗留非 Workspace 成员的 ProjectMember。
7. 个人 Workspace 不自动获得现有项目，也不自动加入迁移团队 Workspace；新用户个人 Workspace 由服务端幂等创建。

## 6. 客户端/FFI JSON 投影

Rust client 与 `kshift-ffi` 使用 snake_case JSON，枚举值使用小写名称（如 `personal`、`owner`、`viewer`）；除本节明确说明的读投影展平与 envelope 解包外，字段名与 proto 一致。时间戳为 RFC 3339 UTC，排序与 RPC 相同。proto wire 保持第 3 节的消息包装；FFI/CLI JSON 沿用既有 `execute_command` 约定，把 `ExecuteWorkspaceCommandRequest.command` envelope 与 `ExecuteWorkspaceCommandResponse.result` 包装解包为对象本身。

- `list_workspaces` → `kshift_client_list_workspaces`:
  ```json
  {"workspaces":[{"id":"uuid","name":"个人空间","kind":"personal","color_hex":"#0A84FF","version":1,"role":"owner","created_at":"...","updated_at":"..."}]}
  ```
  FFI/Client 把 proto 的 `workspaces + access` 展平为每个 Workspace 条目内的 `role` 字段，避免 UI 二次关联；个人 Workspace 始终排在第一位。
- `get_workspace_snapshot` → `kshift_client_get_workspace_snapshot`:
  ```json
  {"schema_version":"1","workspace":{"id":"uuid","name":"...","kind":"team","color_hex":"#5E5CE6","version":1,"created_at":"...","updated_at":"..."},"actor_role":"admin","users":[{"id":"uuid","display_name":"Mia Chen"}],"members":[{"user_id":"uuid","role":"member"}],"generated_at":"..."}
  ```
  非 Owner/Admin 的 `users` 与 `members` 为空数组。
- `search_workspace_member_candidates` → `kshift_client_search_workspace_member_candidates`:
  ```json
  {"candidates":[{"id":"uuid","display_name":"Noah Li"}]}
  ```
- `execute_workspace_command` → `kshift_client_execute_workspace_command` 接收：
  ```json
  {"client_id":"uuid","command_id":"uuid","workspace_id":"uuid","expected_workspace_version":1,"command":{"type":"update_workspace","value":{"name":"Acme"}}}
  ```
  `command.type` 支持 `create_workspace`、`update_workspace`、`upsert_workspace_member`、`remove_workspace_member`；成功返回 `WorkspaceCommandResult` 的 snake_case JSON 与 `workspace_version`。
- 邀请链接 JSON / FFI 投影：`create_workspace_invite_link`、`list_workspace_invite_links`、`revoke_workspace_invite_link`、`accept_workspace_invite_link` 使用 snake_case JSON；创建响应才包含一次性 `invite_url`，列表只包含 `WorkspaceInviteLink` 元数据，接受响应包含权威 `workspace`、`member`、`workspace_id`、`invite_link_id` 与 `workspace_version`。token/URL 不得进入日志或分析。
- `list_workspace_projects` → `kshift_client_list_workspace_projects`（新符号；保留旧 `kshift_client_list_projects` 无 `workspace_id` 兼容语义）返回：
  ```json
  {"workspace_id":"uuid","projects":[{"id":"uuid","workspace_id":"uuid","name":"Launch Room","time_zone":"Asia/Shanghai","current_revision":4,"role":"admin"}]}
  ```
  该投影把 proto 的 `projects + access` 按顺序展平为每个项目的 `role`，并用外层 `workspace_id` 标明查询作用域；`role` 可为 `null`（Owner/Admin 仅元数据、无 ProjectMember）或 `"viewer"|"editor"|"admin"`。旧 `kshift_client_list_projects` 保持原有 JSON 数组兼容投影，并补出可选的 `workspace_id` 字段。

## 7. 错误、恢复与安全

- 未认证：`UNAUTHENTICATED` / `ERROR_CODE_AUTH_REQUIRED`。
- 非 Workspace 成员、角色不足、个人 Workspace 被添加成员、Guest 被授予 Project Admin、跨 Workspace 访问：`PERMISSION_DENIED` / `ERROR_CODE_FORBIDDEN`；不得用 `NOT_FOUND` 暴露其他 Workspace 对象存在性。
- `CreateWorkspace` 使用已被占用的客户端 `workspace_id` 且不是同一成功命令的幂等重放：`ALREADY_EXISTS` / `ERROR_CODE_ALREADY_EXISTS`。
- 名称/颜色/limit/query/角色枚举非法：`INVALID_ARGUMENT` / `ERROR_CODE_INVALID_INPUT`。
- 最后 Owner 被降级/移除、活跃任务指派阻止成员移除、目标用户不在 Workspace、无效成员候选：`FAILED_PRECONDITION` / `ERROR_CODE_FAILED_PRECONDITION`。
- 邀请链接无效/已过期/已撤销/已接受/角色不允许：统一使用结构化错误；`ErrorDetail.workspace_invite_error` 分别携带 `NOT_FOUND`、`EXPIRED`、`REVOKED`、`ALREADY_ACCEPTED`、`ROLE_FORBIDDEN` 等稳定枚举，`NOT_FOUND` 不得泄露 Workspace 是否存在；原始 token 永不进入错误文案或审计。
- `expected_workspace_version` 或 Workspace 并发版本过期：`ABORTED` / `ERROR_CODE_CONFLICT`，`ErrorDetail.workspace_id` 返回当前 Workspace ID，`current_workspace_version` 返回当前版本；客户端必须刷新 Workspace 后重新操作。
- 幂等键重复但请求不一致：`ALREADY_EXISTS` / `ERROR_CODE_ALREADY_EXISTS`；成功重放返回原结果。
- 日志、审计、错误和 telemetry 不得包含凭据、接入 token、私有 GitHub 内容或跨 Workspace 对象摘要。

## 8. Capability、适配器与验收边界

新增 capability（均 `since=1`、`status=active`，实现后更新 `capabilities/catalog.v1.json` 与 reverse coverage）：

- `workspace.list`：`ListWorkspaces`，只读，可经 gRPC/Core/client/FFI/CLI/MCP 读取；MCP 只读。
- `workspace.snapshot`：`GetWorkspaceSnapshot`，只读，gRPC/Core/client/FFI 与 UI 使用；CLI/MCP `not_applicable`（成员目录不暴露给自动化）。
- `workspace.member_candidates.search`：旧客户端/内部兼容的已有用户搜索；保留 gRPC/Core/client/FFI 能力但新 UI 不得使用；CLI/MCP `not_applicable`。
- `workspace.create`、`workspace.update`、`workspace.member.upsert`、`workspace.member.remove`：gRPC/Core/client/FFI/UI 写入；MCP exposure 必须 `forbidden`；首期 CLI `not_applicable`（管理面由 UI 提供）；写命令必须有显式确认、幂等键和 Workspace 版本。
- `workspace.invite_link.create`、`workspace.invite_link.list`、`workspace.invite_link.revoke`、`workspace.invite_link.accept`：链接邀请的权威能力；create/revoke/list 仅 Owner/Admin，accept 仅已认证受邀者持有有效 token；MCP 全部 `forbidden`，CLI `not_applicable`（首批由 UI/深链调用），不暴露用户目录搜索；create/revoke 必须有确认、幂等键与 Workspace 版本，accept 使用 `(client_id, command_id)` 幂等。
- `workspace.projects.list`：`ListProjects(workspace_id)` 新 FFI 符号 `kshift_client_list_workspace_projects`；gRPC/Core/client/FFI/CLI/MCP/UI 只读。
- `workspace.project.create`：`ExecuteCommand(CreateProject with workspace_id)`；gRPC/Core/client/FFI/UI 写入，MCP forbidden，首期 CLI 可 `not_applicable`；旧 `project.create` 保留为无 workspace_id 的个人 Workspace 兼容入口。
- 既有 `project.list`（无 `workspace_id` 兼容入口）、`project.create`（无 `workspace_id` 兼容入口）、`project.snapshot`、`project.member.add` 的 ID 不改名；`project.list` 与 `project.create` 的 adapter schema 追加 optional `workspace_id`，`project.member.add` 请求形状不变但目标用户必须是项目所属 Workspace 的 active 成员且 Guest 不得被授予 Project Admin；实现必须保留旧输入兼容并补充测试。
- `capabilities/ui-map.v1.json` 至少保留 shared-swiftui 与 windows-gpui 的 Workspace Switcher/Management/Project List mapping，并新增 `swiftui.workspace.invite_link.*` 与 Sign in with Apple 登录/接受流程的 UI mapping；旧 `project.list` 与 member candidate mapping 保留兼容但不作为新邀请 UI 入口。
- 验收必须覆盖：migration/row-count、跨 Workspace 拒绝、角色矩阵、最后 Owner/成员移除、幂等重放/版本冲突、旧客户端省略 `workspace_id`、新客户端严格过滤、Workspace/项目/任务/GitHub cache 隔离、CLI/FFI/UI mapping/reverse coverage、macOS/iOS/Windows 构建与真实 App Light/Dark/Accessibility 3 + AX。

## 9. 关联文档

- [KS-DOMAIN](../specs/domain.md)：Workspace 领域规则。
- [KS-ARCH](../specs/architecture.md)：服务端、迁移、缓存和合同规则。
- [KS-UI](../specs/ui.md)：Workspace Switcher、管理面与跨端交互。
- [KS-INT](../specs/integration.md)：GitHub 权限、Workspace 外层门与本地优先账号边界。
- [Local-First Sync Contract](local-first-sync-v1.md)：Sign in with Apple、外部身份关联与设备会话。
- [Protocol Contract](protocol-v0.1.md)：既有 `kshift.v1` 通用协议规则。
