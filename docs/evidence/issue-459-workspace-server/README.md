---
slug: /evidence/issue-459-workspace-server
title: Issue #459 — Workspace 数据模型、迁移、服务端鉴权与跨适配器能力
type: evidence
status: review
updated: "2026-12-18"
owner: "@wyz541"
keywords:
  - Workspace
  - Migration
  - Authorization
  - Capability
  - FFI
  - Evidence
description: 记录 Issue #459 的 Workspace migration、服务端双层鉴权、幂等命令、客户端/FFI/CLI/MCP 适配、能力目录与实测结果。
---

# Issue #459 — Workspace 数据模型、迁移、服务端鉴权与跨适配器能力

## 结论

通过。Issue #459 在服务端落地 Workspace 一级租户边界、兼容迁移、双层鉴权、成员生命周期、幂等 Workspace 命令、GitHub 外层门与跨适配器读取能力；既有 `domain::SCHEMA_VERSION` 保持为 `3`，`kshift.v1` 只做 additive 扩展。未修改 SwiftUI、Swift client、Windows crates、Active Specs 或 `docs/contracts/workspace-v1.md`。

## 追踪

- Issue: [#459](https://github.com/Nea541/Kshift/issues/459)
- Parent Feature: [#457](https://github.com/Nea541/Kshift/issues/457)
- Decision: [#456](https://github.com/Nea541/Kshift/issues/456)
- Blocker: [#458](https://github.com/Nea541/Kshift/issues/458)
- Active Spec: [Spec Index](../../specs/index.md)、[Domain](../../specs/domain.md)、[Architecture](../../specs/architecture.md)、[Integration](../../specs/integration.md)、[UI](../../specs/ui.md)
- Contract: [Workspace Contract v1](../../contracts/workspace-v1.md)

## 实现证据

- **数据模型与迁移**：新增 `migrations/0020_workspace_boundary.sql`，创建 `workspace`、`workspace_member`、`workspace_audit_log`、`workspace_command_result`，为 `project` 增加非空 `workspace_id`、外键与索引；为每个 active 用户幂等回填个人空间，为现有项目创建“默认工作区”，按合同映射角色，包含 inactive 既有 `project_member`，并在无 active owner 时提升最早 active 用户；存在项目但无任何 active 用户时 fail closed。数据库触发器保护个人空间、最后 Owner、Guest 不得保留 Project Admin、ProjectMember 不得孤儿化。
- **兼容边界**：`domain::SCHEMA_VERSION` 仍为 `3`；新增 `WORKSPACE_SNAPSHOT_SCHEMA_VERSION = 1`。Proto 新增 Workspace 枚举/消息/4 个 RPC 及 additive 字段：`Project.workspace_id=7`、`ListProjectsRequest.workspace_id=1`、`ListProjectsResponse.access=2`、`CreateProjectCommand.workspace_id=3`、`ErrorDetail.workspace_id=9`、`ErrorDetail.current_workspace_version=10`。
- **服务端鉴权**：所有 project-scoped 内容读取同时要求 active Workspace 成员与 active ProjectMember；跨 Workspace 统一返回 `PERMISSION_DENIED`。Workspace Owner/Admin 可读取项目元数据并通过 `project.member.add` 管理项目成员，但没有 ProjectMember 时不能读取 Task、Audit、附件、Plan Depth、Workflow 或 GitHub 派生数据。旧的全局 `app_user.is_admin` 项目内容绕过已移除；GitHub 外层门复用 active Workspace + ProjectMember + repo permission + installation 授权，并在成员移除/降级时失效权限缓存与 pipeline cache，watch 每轮复核 ProjectMember。
- **Workspace 命令**：实现 `ExecuteWorkspaceCommand` 的 Create/Update/Upsert/Remove，支持 `(client_id, command_id)` 幂等、规范化请求摘要、`expected_workspace_version` 乐观并发、事务内审计与结果表、最后 Owner 保护、Guest/Project Admin 限制、活跃任务指派阻止移除、同事务清理该 Workspace 的全部 ProjectMember + WorkspaceMember，以及结构化 Workspace 版本冲突详情。 已完成任务在被移除成员后保留历史负责人；仅当负责人集合变化或任务从 `done` 重新激活时重新校验 active assignee，避免历史成员阻塞无关编辑。
- **跨适配器**：新增 client 的 `list_workspaces`、`get_workspace_snapshot`、`search_workspace_member_candidates`、`execute_workspace_command`、`list_workspace_projects`；缓存按 Workspace 分区清理/保留；FFI 新增 5 个 C ABI 符号及 header，严格 snake_case JSON；CLI 新增 `workspace.list` 与 `workspace.projects.list`，旧 `project.list` 保留并支持 optional `workspace_id`；MCP 新增只读 Workspace 列表/项目列表并保持 Workspace 写入 `forbidden`。
- **Capability**：登记 9 个新 Workspace capability，更新 `project.list`、`project.create`、`project.snapshot`、`project.member.add`，同步 `capabilities/migration.v1.json`、`capabilities/reverse-coverage.v1.json`、fixtures、schema/checker 与测试。Workspace UI exposure 全部为 `planned`，未添加 `capabilities/ui-map.v1.json` 映射。

## Capability 合同

新增 capability ID：

- `workspace.list`
- `workspace.snapshot`
- `workspace.member_candidates.search`
- `workspace.create`
- `workspace.update`
- `workspace.member.upsert`
- `workspace.member.remove`
- `workspace.projects.list`
- `workspace.project.create`

Catalog snapshot：`capabilities/catalog.v1.json @ 107fd882bc4665845a8ea662bb25232265041ac03a501c13388ad1e68ac181ee`。`check_capability_catalog.py` 通过：`78 capabilities, 54 RPCs`。

| Capability | CLI | MCP | UI | 说明 |
| --- | --- | --- | --- | --- |
| `workspace.list` | active | active | planned | 本 Issue 完成 gRPC/Core/client/FFI/CLI/MCP 读取；UI 由 #460/#461 交付 |
| `workspace.projects.list` | active | active | planned | 显式 Workspace 项目列表；旧 `project.list` 保留 optional `workspace_id` 兼容入口 |
| `workspace.snapshot` | not_applicable | not_applicable | planned | 成员目录不暴露给自动化；UI 由 #460/#461 交付 |
| `workspace.member_candidates.search` | not_applicable | not_applicable | planned | 仅内部/管理面使用；UI 由 #460/#461 交付 |
| `workspace.create` | not_applicable | forbidden | planned | 写命令由 UI 确认提交；MCP 只读 |
| `workspace.update` | not_applicable | forbidden | planned | 写命令由 UI 确认提交；MCP 只读 |
| `workspace.member.upsert` | not_applicable | forbidden | planned | 写命令由 UI 确认提交；MCP 只读 |
| `workspace.member.remove` | not_applicable | forbidden | planned | 写命令由 UI 确认提交；MCP 只读 |
| `workspace.project.create` | not_applicable | forbidden | planned | 通过 `ExecuteCommand(CreateProject)`；旧 `project.create` 保留个人空间兼容入口 |

UI mapping 不适用原因：本 Issue 按边界不修改 SwiftUI/Windows UI，catalog 中所有新 Workspace UI exposure 均为 `planned`，`#460/#461` 落地真实 UI source markers 后再更新 `capabilities/ui-map.v1.json`。未添加无实现来源的 UI mapping。

## 权限矩阵

合同矩阵已由 `workspace_integration.rs`、`migration_integration.rs`、client/FFI/CLI/MCP 测试和 catalog/boundary 检查覆盖。

| 操作 | Personal Owner | Team Owner | Team Admin | Team Member | Team Guest |
| --- | --- | --- | --- | --- | --- |
| `workspace.list` / 读取自身角色 | 允许 | 允许 | 允许 | 允许 | 允许 |
| 查看 Workspace 元数据 | 允许 | 允许 | 允许 | 允许（只读） | 允许（只读） |
| 查看成员目录 | 仅自己 | 允许 | 允许 | 禁止（snapshot 为空） | 禁止（snapshot 为空） |
| 改名/改色 | 允许 | 允许 | 允许 | 禁止 | 禁止 |
| 创建团队 Workspace | 普通用户可创建 | 允许 | 允许 | 允许 | 允许 |
| 创建项目于当前 Workspace | 允许 | 允许 | 允许 | 禁止 | 禁止 |
| 查看 Workspace 全部项目元数据 | 仅自己的项目 | 允许 | 允许 | 禁止 | 禁止 |
| 管理项目成员（`project.member.add`） | 仅自己的项目 | 允许（不绕过项目数据） | 允许（不绕过项目数据） | 仅自己有 Project Admin 的项目 | 禁止 |
| 读取项目任务/审计/附件/GitHub | 仅 ProjectMember | 仅 ProjectMember | 仅 ProjectMember | 仅 ProjectMember | 仅 ProjectMember |
| 添加/变更/移除成员 | 不允许 | 任意角色（至少保留一个 Owner） | Member/Guest | 禁止 | 禁止 |
| 删除 Workspace / 转移所有权 | 禁止 | 首期禁止 | 禁止 | 禁止 | 禁止 |

补充不变量均已验证：Guest 不得 Project Admin；Workspace Owner/Admin 未加入 Project 时不能读取任务、审计、Plan Depth 或 GitHub 数据，但可管理 ProjectMember 配置；ProjectMember 目标必须是 active Workspace 成员；移除成员有活跃任务指派时 fail closed；无活跃指派时同事务清理全部 ProjectMember 与 WorkspaceMember。

## 迁移前后行数校验

`workspace_0020_backfills_populated_database_without_losing_rows` 在迁移到 0019 的 populated database 上执行 0020，并断言关键表行数不变、既有 ID 与项目 revision 不变。

| 表/对象 | 迁移前 | 迁移后 | 断言 |
| --- | ---: | ---: | --- |
| `project` | 2 | 2 | ID、`current_revision` 保留，全部归入默认工作区 |
| `task` | 2 | 2 | ID 保留 |
| `audit_log` | 2 | 2 | ID 保留 |
| `plan_attachment` | 1 | 1 | 行数保留 |
| `github_project_binding` | 1 | 1 | ID 保留 |
| `workflow_instance` | 1 | 1 | ID 保留 |
| `project_member` | 5 | 5 | 行数保留，包含 inactive 既有成员 |
| `workspace`（personal） | 0 | 4 | 每个 active 用户一个 `个人空间` / `#0A84FF` |
| `workspace`（team） | 0 | 1 | `默认工作区` / `#5E5CE6` / version 1 |
| 孤儿 `project_member` | 0 | 0 | 全部拥有对应 `workspace_member` |

另验证：active global admin → owner、project admin/editor → member、viewer-only → guest、inactive 既有 project member 保留对应行、无 owner 时提升最早 active 用户、存在项目但无 active 用户时迁移 fail closed。结构化记录见 [migration-row-counts.json](migration-row-counts.json)。

## 实际运行结果

执行环境：macOS workspace、Rust toolchain from `rust-toolchain.toml`、PostgreSQL `18.6 (Homebrew)`。完整日志见文末证据清单。

| 检查 | 命令 | 实际结果 |
| --- | --- | --- |
| Format | `./scripts/rust-toolchain.sh run cargo fmt --all --check` | PASS，exit 0 |
| Clippy | `cargo clippy --workspace --all-targets --all-features -- -D warnings` | PASS，exit 0，无 warning |
| Workspace tests | `TEST_DATABASE_URL=postgres://wyz@localhost:5432/postgres cargo test --workspace --no-fail-fast` | PASS：47 个 test 结果段，417 passed，0 failed，6 intentional ignored |
| Migration + Workspace integration | `TEST_DATABASE_URL=postgres://wyz@localhost:5432/postgres ./scripts/rust-toolchain.sh run cargo test -p kshift-server --test workspace_integration --test migration_integration` | PASS：7 migration tests + 4 workspace tests，0 failed |
| Cross-adapter crates | `./scripts/rust-toolchain.sh run cargo test -p kshift-client -p kshift-ffi -p kshift-cli -p kshift-mcp` | PASS：72 passed，0 failed，2 intentional ignored |
| CLI contract | `bash scripts/test-cli-contract.sh` | PASS：`CLI contract checks passed`；覆盖 `workspace.list`、`workspace.projects.list`、旧 `project.list` filter、MCP read-only 与 write forbidden |
| Capability catalog | `python3 scripts/check_capability_catalog.py` | PASS：78 capabilities，54 RPCs |
| Reverse coverage | `python3 scripts/check_reverse_coverage.py` | PASS：78 capabilities，54 RPCs，15 command variants，55 client methods，62 FFI symbols，21 utilities |
| UI capability boundaries | `python3 scripts/check_ui_capability_boundaries.py` | PASS：2 platforms，62 mappings，15 exceptions |
| Platform boundaries | `bash scripts/check-platform-boundaries.sh` | PASS：19 classified surfaces，4 adapter utilities，15 UI exceptions；`Platform boundary check passed.` |
| R0 | `./scripts/check-r0.sh` | PASS：docs、spec、capability、UI/platform/reverse、release schema 全部通过；`R0 checks passed` |
| Diff whitespace | `git diff --check` | PASS，exit 0 |

### 跨适配器细节

- **Client**：`kshift-client` 测试覆盖 Workspace wire projection、legacy `list_projects` 兼容、显式 `workspace_id` 过滤、Workspace cache 清理/保留、Workspace conflict detail；`cargo test -p kshift-client` 为 13 unit + 5 TLS 通过（1 benchmark ignored）。
- **FFI**：新增 `kshift_client_list_workspaces`、`kshift_client_list_workspace_projects`、`kshift_client_get_workspace_snapshot`、`kshift_client_search_workspace_member_candidates`、`kshift_client_execute_workspace_command`，严格解析 snake_case JSON 并检查有界输入；18 tests 通过。
- **CLI**：`workspace.list` / `workspace.projects.list` 成功路径与 strict input 通过；旧 `project.list` 省略/显式 `workspace_id` 行为通过 `test-cli-contract.sh` 验证。
- **MCP**：`list_workspaces`、`list_workspace_projects`、`list_projects(workspace_id)` 与写工具拒绝通过 protocol tests 和 `test-cli-contract.sh` 验证。
- **UI**：本 Issue 不交付 UI；新 Workspace UI exposure 为 `planned`，`#460/#461` 负责 SwiftUI/Windows UI 与真实视觉/AX 证据。

## 复核补充

Lead 复核发现成员移除后，已完成任务若保留历史负责人，修改标题等非负责人字段会被全量 assignee 校验误拦。已在 `apply_update_task` 修复为仅在 `assignee_ids` 变更或任务从 `done` 重新激活时校验 active assignee，并在 `workspace_integration.rs` 增加“历史负责人不阻塞已完成任务编辑”和“已移除成员不能作为新指派”断言。复核后重新运行 fmt、workspace clippy 与完整 workspace tests：417 passed、0 failed、6 intentional ignored。

## 未运行项与边界

- SwiftUI/Swift client 构建与测试、macOS/iOS real App Light/Dark/Accessibility 3/AX 截图：未运行；本 Issue 按边界不修改 SwiftUI/Swift client，UI 由 #460 交付，最终验收由 #462 负责。
- Windows gpui 构建/测试与 UI 证据：未运行；本 Issue 不修改 `crates/kshift-windows*`，由 #461 交付。
- 真实 GitHub installation/repository、真实凭据的端到端 live soak：未运行；本环境无生产 GitHub 凭据。GitHub 权限缓存、watch membership 复核和派生数据外层门由本地 DB/fixture 集成测试与 cargo workspace 测试覆盖；#462 仍需独立验收。
- Worktree/PR 合并、Issue 关闭、Worktree 清理：未执行；按 #459 子代理边界保留给 Issue owner/review 及 `make close-issue ISSUE=459`。

## 证据文件

- [cargo-test.txt](cargo-test.txt) — 完整 `cargo test --workspace --no-fail-fast`
- [cargo-clippy.txt](cargo-clippy.txt) — workspace clippy
- [server-workspace-migration.txt](server-workspace-migration.txt) — migration/workspace 集成测试
- [cross-adapter.txt](cross-adapter.txt) — client/FFI/CLI/MCP 测试
- [cli-contract.txt](cli-contract.txt) — CLI 合同与 mock server 测试
- [capability-catalog.txt](capability-catalog.txt) — catalog 校验与 SHA-256
- [reverse-coverage.txt](reverse-coverage.txt) — reverse coverage 校验
- [ui-capability-boundaries.txt](ui-capability-boundaries.txt) — UI capability boundary 校验
- [platform-boundaries.txt](platform-boundaries.txt) — platform boundary 校验
- [fmt-check.txt](fmt-check.txt) — format check
- [r0.txt](r0.txt) — R0
- [diff-check.txt](diff-check.txt) — whitespace check
- [migration-row-counts.json](migration-row-counts.json) — 迁移前后行数与不变量
- [changed-files.txt](changed-files.txt) — 本次变更文件清单
- [SHA256SUMS](SHA256SUMS) — 证据文件 SHA-256

## 运行身份与清理

- Base：`origin/main` `77e240498f4d3a4edd2f27b25af231d8f56f0f64`
- Branch：`issue/459-workspace-server`
- Worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-459-workspace-server`
- Evidence migration：唯一证据已迁入 `docs/evidence/issue-459-workspace-server/`；未保留临时生成物。
- Cleanup result：未删除/清理 worktree 或 branch；等待 reviewer/Issue owner 明确批准后按工作流处理。
- Issue closure plan：PR 使用 `Part of #459`；最终通过 `make close-issue ISSUE=459` 关闭，不在本子代理中执行。
