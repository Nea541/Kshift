---
slug: /evidence/issue-462-workspace-acceptance/matrix
title: Issue #462 — Workspace 验收矩阵
type: report
status: review
updated: "2026-12-18"
owner: "independent acceptance subagent"
keywords:
  - Acceptance
  - Workspace
  - Matrix
  - Resolution
  - Evidence
description: Issue #462 八项验收矩阵的独立实际结果、命令证据、已解决阻断和未运行边界。
---

# Issue #462 — Workspace 验收矩阵

基线：`origin/main` `cdc476c729b0ed1431c449db248a73a2dc5dcfa4`。
结论：**PASS WITH EXCEPTIONS**（所有可运行项通过；先前真实 macOS 成员确认阻断已由 #468 修复并重测通过；未运行边界如实保留）。
证据根目录：[`docs/evidence/issue-462-workspace-acceptance/`](README.md)。

## 1. Spec / Contract、治理与兼容版本

**结果：PASS**

- 复核 #458/PR #463 对 `docs/specs/domain.md`、`architecture.md`、`ui.md`、`integration.md` 与 `docs/contracts/workspace-v1.md` 的变更；合同覆盖 Workspace 类型/角色、个人默认空间、团队角色矩阵、项目双层鉴权、迁移、旧客户端兼容、幂等/乐观锁、`ErrorDetail` 和适配器边界。
- `python3 scripts/check_spec_governance.py`：PASS，8 Active specs，646 unique rule IDs，646 unique rule texts。
- `./scripts/check-r0.sh`：PASS，docs 247、JSON 18、slugs 244、spec 646 rules、capability/UI/platform/reverse/release schema 全部通过，`R0 checks passed`。
- Issue 关系审计：12 subjects（#456、#457、#458–#462、PR #463–#466、#468），0 errors，0 warnings。Feature #457 的原生 sub-issues 为 #458–#462；#462 blocked_by #458–#461；交付 PR 使用 `Part of #N`。
- 兼容版本：`crates/kshift-domain/src/lib.rs` 的 `SCHEMA_VERSION: u32 = 3` 未提升；`WORKSPACE_SNAPSHOT_SCHEMA_VERSION = 1`。Proto diff 仅删除 3 条注释和空 `ListProjectsRequest {}` 声明（展开为带 optional 字段的兼容 message）；没有删除/重编号任何字段号或已有 message/enum/service。`buf lint` exit 0；`buf format -d` exit 0，仅提示 2 处新增 RPC 换行排版差异（非功能失败）。
- 日志：[spec governance](commands/10-spec-governance.txt)、[R0](commands/15-r0.txt)、[Issue relations](commands/21-issue-relations-audit.txt)、[静态合同断言](commands/18-static-contract-assertions.txt)、[buf](commands/17-buf-lint-format.txt)。

## 2. 迁移、默认空间与数据完整性

**结果：PASS**

- `TEST_DATABASE_URL=postgres://wyz@127.0.0.1:5432/postgres ./scripts/rust-toolchain.sh run cargo test -p kshift-server --test migration_integration -- --nocapture`：7/7 passed，覆盖 populated DB 升级、最早 active 用户提升为 owner、无 active 用户 fail closed、迁移摘要不一致阻断等。
- 独立填充库脚本（[`commands/verify-populated-migration.sh`](commands/verify-populated-migration.sh)）在全新 PostgreSQL 18 数据库上按顺序应用 0001–0019，写入 5 用户（4 active、1 inactive）、2 项目、5 ProjectMember、2 任务、2 审计、1 附件、1 GitHub binding 与 1 Workflow，再以单事务应用 `0020_workspace_boundary.sql`：
  - 前后行数完全一致：projects=2、project_members=5、tasks=2、audit_logs=2、plan_attachments=1、github_bindings=1、workflow_instances=1；users=5、active_users=4。
  - 项目 ID/名称/current_revision 完全保持（Migration A revision=4，Migration B revision=7）；Task/Audit/Workflow ID 与附件投影不变；GitHub binding 的 ID、目标 project、repository_uuid 不变。
  - 每个 active 用户恰好拥有一个 personal Workspace（4/4），每个个人空间都有其唯一 owner 成员。
  - 存在现有项目时恰好创建一个 `默认工作区`（team，`#5E5CE6`），2 个项目均归属于它，无 `workspace_id IS NULL` 项目。
  - 迁移团队角色映射：active admin → owner；editor/admin 项目成员 → member；仅 viewer → guest；inactive 既有 ProjectMember 也保留对应 WorkspaceMember；无项目成员且非 admin 的 active 用户仅在个人空间。
  - 孤儿 ProjectMember = 0；GitHub binding 通过 project 继承迁移团队 Workspace。
  - 独立 fail-closed 数据库（只有 inactive 用户 + 一个项目）运行 0020：exit 3，错误 `workspace migration cannot create an owner for existing projects`；失败后 `kshift.workspace` 表为 NULL，project=1、user=1 均回滚保留。
- 证据：[migration-row-counts.json](migration-row-counts.json)、[migration-fail-closed.json](migration-fail-closed.json)、[migration integration log](commands/31-migration-integration.txt)、[独立迁移命令日志](commands/34-independent-populated-migration.txt)。

## 3. 隔离、权限与成员生命周期（服务端）

**结果：PASS（服务端与数据层）**

- `workspace_integration.rs`：4/4 passed：
  - 默认个人 Workspace 读请求幂等创建并始终排在首位；
  - Workspace Create/Update/Upsert/Remove 的角色矩阵：Owner 可管理任意角色，Admin 只能管理 Member/Guest 且不能改 Owner/Admin，Member/Guest 写操作被拒绝；
  - Member/Guest snapshot 不返回成员目录；Owner/Admin 返回完整目录；非成员统一 `PERMISSION_DENIED`，不区分存在性；
  - 候选人搜索有界（limit >50 InvalidArgument、personal FailedPrecondition）、NFC/大小写-insensitive；
  - 最后 Owner 降级/移除 fail closed；Admin 不能移除 Owner/Admin/自身；活跃任务指派阻止移除（返回 FailedPrecondition 且不修改任何表）；完成后可移除并在同一事务删除 WorkspaceMember 与全部该 Workspace 下 ProjectMember；历史负责人保留在已完成任务，不阻塞无关字段编辑，但不能作为新指派；pipeline/GitHub permission cache 失效、审计记录写入；
  - 跨 Workspace project/task/task history/plan depth 读取被拒绝；Workspace Owner/Admin 未加入 Project 时 snapshot/get_task/history/plan depth/ProjectMember 内容均被拒绝；Workspace Owner/Admin 仍可通过 `project.member.add` 管理项目成员配置（不读取任务/GitHub）；Guest 被授予 Project Admin 返回 PermissionDenied；跨 Workspace GitHub `project_role` 查询拒绝。
- `cargo test --locked --workspace --no-fail-fast`（PostgreSQL enabled，f7f23603 基线）：47 suites，436 passed，0 failures，6 ignored（含 server 74 unit、workspace 4、migration 7、GitHub sync/webhook/write 等）。`cdc476c7` 的修复 diff 不触及 Rust/server/DB。
- 源码复核：`access.rs` 所有 project 读取通过 `workspace_member + app_user.is_active + project_member` 联合查询；`service.rs` 的 snapshot/task/history/plan depth/audit/watch 路径使用 `load_authorized_project` 或同等 SQL；GitHub service 的 `authorize_binding`/`authorize_github_capability` 调用 `repository::project_role`，watch 每轮复核 project role；Workspace 成员移除调用 `invalidate_workspace_github_permissions` 与 `invalidate_workspace_pipeline_cache`。
- 日志：[workspace integration](commands/32-workspace-integration.txt)、[server/core/client/ffi targeted tests](commands/36-server-core-client-ffi-tests.txt)、[full workspace tests](commands/33-cargo-test-workspace.txt)。

## 4. 旧客户端兼容、新客户端过滤、幂等与冲突

**结果：PASS**

- `domain::SCHEMA_VERSION=3`；旧客户端省略 `workspace_id` 的 `ListProjects` 仍只返回 active ProjectMember 可访问的项目（不因 Workspace Owner/Admin 扩大任务/GitHub 数据）；旧 `CreateProject` 在调用者个人 Workspace 创建。新客户端显式 `workspace_id` 列表严格限定 Workspace：Owner/Admin 可看元数据（未加入项目为 `PROJECT_ROLE_UNSPECIFIED`），Member/Guest 仅见显式加入项目；非法/cross-Workspace 请求被拒绝。
- Server workspace integration 验证同 `(client_id, command_id)` 成功重放返回原结果且只写一条审计、不同请求摘要/不同 actor 返回 `AlreadyExists`、Workspace 版本过期返回 `Aborted` 并带 `ErrorDetail.workspace_id`/`current_workspace_version`、Create expected version 非 0 返回 `InvalidArgument`、复用 workspace_id 返回 `AlreadyExists`。
- Client TLS mock test `workspace_protocol_projections_and_cache_partitions_work` 验证 Workspace/Projects/Snapshot/candidates/command JSON projection 与按 Workspace 清理 cache；legacy `list_projects` 仍只返回一项目。
- CLI contract（`bash scripts/test-cli-contract.sh`）覆盖 `kshift-cli call workspace.list`、`workspace.projects.list` 与旧 `project.list` 的省略/显式 `workspace_id`、非法 null/nil 输入，exit 0（cdc476c7 上重新运行）。
- 日志：[full workspace tests](commands/33-cargo-test-workspace.txt)、[CLI contract](commands/16-cli-contract.txt)。

## 5. macOS/iOS

**结果：PASS（先前 FAIL 已由 #468 修复并重测）**

### 修复前（历史记录）

在 f7f23603 基线的真实 macOS Debug App 中，Owner 添加候选 `Lin Zhou` 后：

1. 点击角色改为 Guest 并确认：确认框关闭，但 `Lin Zhou` 仍为 `成员`，旧成功文案仍在，无错误。
2. 点击移除并确认：确认框关闭，但 `Lin Zhou` 仍在成员列表中，无错误。

该行为记录于历史失败日志 [commands/68-failure-member-confirmation-noop.txt](commands/68-failure-member-confirmation-noop.txt)、[accessibility/ax-member-confirmation-noop.json](accessibility/ax-member-confirmation-noop.json)、[screenshots/macos-member-confirmation-noop.png](screenshots/macos-member-confirmation-noop.png)。该历史失败随后由交付修复 Issue **#460 / PR #468** 处理。

### 修复与重测（cdc476c7）

- PR [#468](https://github.com/Nea541/Kshift/pull/468) 合并到 `main` `cdc476c7`，修复 `WorkspaceManagementView.swift` 中 confirmation dialog 的 presented 参数传递，并新增 `WorkspaceIsolationTests.testMemberConfirmationActionsUsePresentedTargetAfterDialogDismissal`。
- 新回归测试定向运行：`swift test --filter WorkspaceIsolationTests/testMemberConfirmationActionsUsePresentedTargetAfterDialogDismissal` → 1 test，0 failures（[commands/73-new-regression-test.txt](commands/73-new-regression-test.txt)）。
- 完整 Swift 测试（#468 后）：`CARGO_NET_OFFLINE=true make swift-test` → KshiftFFITests 5、KshiftCoreTests 257（13 skipped）、KshiftAdapterBoundaryTests 6、Swift Testing 7，全部 0 failures（[commands/72-swift-test-after-468.txt](commands/72-swift-test-after-468.txt)）。
- 新建并启动修复后的真实 macOS Debug App（隔离 demo defaults）重跑同一路径：
  - 添加 `Lin Zhou` 为成员成功；
  - 角色改为访客并确认：AX 显示 `Lin Zhou 访客`，成功文案 `Lin Zhou 的角色已更新为访客。`，审计 0 issues / 0 duplicates；
  - 移除 `Lin Zhou` 并确认：成员控件/行数量 0，静态文本 `Lin Zhou` 成员行 0，候选 `Lin Zhou` 重新可用，成功文案 `已将 Lin Zhou 移出工作区。`，审计 0 issues / 0 duplicates。
- 修复后新鲜证据：[commands/75-macos-member-confirmation-fixed.txt](commands/75-macos-member-confirmation-fixed.txt)、[accessibility/ax-member-role-fixed.json](accessibility/ax-member-role-fixed.json)、[accessibility/ax-member-confirmation-fixed.json](accessibility/ax-member-confirmation-fixed.json)、[accessibility/ax-member-role-fixed-audit.json](accessibility/ax-member-role-fixed-audit.json)、[accessibility/ax-member-confirmation-fixed-audit.json](accessibility/ax-member-confirmation-fixed-audit.json)、[screenshots/macos-member-role-fixed.png](screenshots/macos-member-role-fixed.png)、[screenshots/macos-member-confirmation-fixed.png](screenshots/macos-member-confirmation-fixed.png)。

### 其余 macOS/iOS 验证

- 真实 Debug App（f7f23603 基线，修复未改变视觉布局）首次启动进入 `个人空间`（个人 · 所有者）；外部 AX 审计 `audit_passed=true`、`element_count=304`、`issue_count=0`、无重复 identifier；Workspace Switcher 位于 ProjectSwitcher 上方。
- Workspace 菜单：个人空间置顶并激活；`Client Review`（团队 · 成员）、`Launch Team`（团队 · 所有者）随后；新建/管理入口存在；菜单外部 AX 审计 0 issues / 0 duplicates。
- 真实切换：切换到 `Launch Team` 后，ProjectSwitcher 只显示 `Roadmap`、`Website Refresh`、`Archive`，不显示个人项目 `Launch Room`。
- 创建/命名/颜色：真实 CUA 输入 + 提交创建 `Release Ops QA`（`#00AABB`）并切换到空 Workspace；Team Owner 管理面真实更新名称为 `Launch Team QA`、颜色为 `#123456`，重新打开仍保持。
- 只读/个人：`Client Review` Member 管理面显示 `只读`、`仅所有者/管理员可查看成员`、只读权限矩阵，成员写控件数 0；个人空间显示 `个人工作区不支持添加成员`，成员写控件数 0。
- Light / Dark / Accessibility 3：macOS Debug App 真实窗口截图（2284×1690，metrics 均 `model_loaded=true`、`screenshot_error=null`）；iOS Simulator Light/Dark/Accessibility 3（1206×2622）及 iPad regular（1668×2420）截图完成；iOS `KshiftProjectTabsUITests` 5/5 通过；#468 后 `CARGO_NET_OFFLINE=true make ios-build` 成功。
- 证据：[macOS main AX](accessibility/ax-main.json)、[Workspace menu AX](accessibility/ax-workspace-menu.json)、[team workspace AX](accessibility/ax-team-workspace.json)、[team management AX](accessibility/ax-team-management.json)、[readonly AX](accessibility/ax-readonly-management.json)、[personal AX](accessibility/ax-personal-management.json)、[create AX](accessibility/ax-create-workspace.json)、[created empty AX](accessibility/ax-created-empty-workspace.json)、[macOS static captures](commands/55-macos-static-captures.txt)、[iOS captures](commands/54-ios-visual-captures.txt)、[macOS build after #468](commands/74-macos-build-after-468.txt)、[iOS build after #468](commands/78-ios-build-after-468.txt)。

### 未运行边界（第 5 项）

- 物理 iOS/iPadOS 设备 VoiceOver：未运行；本机只有 iOS Simulator 27.0。影响：真机 VoiceOver 语音/手势/硬件布局未验证；已运行 Simulator 截图、XCTest、iOS 构建与 macOS 外部 AX。
- iOS 成员确认路径独立 UI 点击：未单独运行；共享 SwiftUI 的相同流程已在 macOS 真实 App 修复后通过，且 iOS 构建通过；后续可在物理设备/模拟器补 UI 自动化。

## 6. Windows

**结果：PASS（本地可运行范围 + CI；桌面人工范围未运行）**

- `cargo test --locked -p kshift-windows`：52 passed，0 failures（模型兼容解析、个人默认、项目隔离、角色只读、管理面/错误/偏好/回滚）。
- `CARGO_HOME=/tmp/kite-cargo-home.jUhbvo cargo test --bin kshift-windows-gpui`（独立 gpui workspace）：47 passed，0 failures；含 9 个 Workspace/访问性/对比度交互测试、Workspace 切换清理、只读、空态、管理冲突、添加/改角色/移除确认、Owner 活跃指派错误路径。
- `cargo fmt -p kshift-windows --check`、`cargo clippy --locked -p kshift-windows --all-targets -- -D warnings`、gpui `cargo fmt --check`、`cargo clippy --all-targets -- -D warnings`、`cargo check -p kshift-windows --target x86_64-pc-windows-msvc`、`cargo xwin check --target x86_64-pc-windows-msvc --all-targets` 均 exit 0。
- GitHub Actions：PR #465/#466 的 `windows-x86_64` check 为 SUCCESS；main push `f7f23603` 的 `Windows client` workflow 及 `windows-x86_64` job 均 SUCCESS；#468 未触及 Windows。
- 日志：[Windows lib tests](commands/37-windows-lib-tests.txt)、[gpui tests](commands/38-windows-gpui-tests.txt)、[lib fmt/clippy](commands/39-windows-lib-fmt-clippy.txt)、[cross check](commands/40-windows-cross-check.txt)、[gpui fmt/clippy](commands/41-windows-gpui-fmt-clippy.txt)、[gpui xwin check](commands/42-windows-gpui-xwin-check.txt)、[main push CI](commands/24-main-push-ci.txt)。

**未运行项**

- 真实 Windows 桌面 UI 截图（含 1280×800 和 150% 缩放）：未运行；macOS 主机不能启动 Windows 可执行程序。影响：原生窗口 chrome、DPI/字体/缩放和人工视觉验收未覆盖；CI 构建与交叉检查通过不能代替人工截图。
- 真实 Windows UIA/Narrator 树：未运行；锁定 `gpui 0.2.2` 无 AccessKit/Windows UIA 桥。影响：语义 `id/role/label/value` 清单有单元/交互测试，但不是实时 UIA 树，不能宣称 Narrator/UIA 通过。

## 7. 跨适配器、Capability 与治理检查

**结果：PASS**

- `python3 scripts/check_capability_catalog.py`：PASS，78 capabilities，54 RPCs；新 `workspace.*` 9 个 capability 均为 active，读写 exposure 与合同一致，MCP write 全部 `forbidden`；旧 `project.list`/`project.create`/`project.snapshot`/`project.member.add` 保留并追加 optional `workspace_id`。
- `python3 scripts/check_reverse_coverage.py`：PASS，78 capabilities，54 RPCs，15 command variants，55 client methods，62 FFI symbols，21 utilities。
- `python3 scripts/check_ui_capability_boundaries.py`：PASS，2 platforms，79 mappings，15 exceptions；Workspace UI mapping 17 项（9 shared-swiftui + 8 windows-gpui），旧 project.list mapping 保留。
- `./scripts/check-platform-boundaries.sh`：PASS，19 classified surfaces，4 adapter utilities，15 exceptions；`check_platform_capabilities.py` 通过。
- `bash scripts/test-cli-contract.sh`：PASS；FFI client 18 tests、client TLS 5 tests、MCP 14 passed/1 ignored、reverse coverage 与 UI/platform boundaries 均通过。
- `./scripts/check-r0.sh`、`python3 scripts/check_spec_governance.py`：均 PASS。
- 日志：[capability catalog](commands/11-capability-catalog.txt)、[reverse coverage](commands/12-reverse-coverage.txt)、[UI boundaries](commands/13-ui-capability-boundaries.txt)、[platform boundaries](commands/14-platform-boundaries.txt)、[R0](commands/15-r0.txt)、[CLI contract](commands/16-cli-contract.txt)、[MCP](commands/43-mcp-tests.txt)、[server/core/client/ffi](commands/36-server-core-client-ffi-tests.txt)。

## 8. 文档、证据、关系与 Worktree

**结果：PASS（未运行边界已记录）**

- 交付 Issue #458–#461 的证据均位于 `docs/evidence/issue-458-workspace-spec/`、`issue-459-workspace-server/`、`issue-460-workspace-swiftui/`、`issue-461-workspace-windows/`；#468 后对每个 `SHA256SUMS` 运行 `shasum -a 256 -c`，全部条目 OK。见 [delivery evidence integrity after #468](commands/77-delivery-evidence-integrity-after-468.txt)。
- Before/After：Before 基线引用交付证据中的 `docs/evidence/issue-460-workspace-swiftui/before-*`；After 证据包含本验收独立重新生成的真实 App 截图、metrics、AX JSON，以及 #468 修复后的成员确认角色/移除截图与 AX。所有未运行项均在 README/本矩阵中写明原因与影响，没有写成通过。
- Issue 关系审计：12 subjects，0 errors，0 warnings（[commands/21-issue-relations-audit.txt](commands/21-issue-relations-audit.txt)）。
- Worktree 审计：`python3 scripts/audit_worktrees.py --repo . --expected-task-worktrees 17 --strict` exit 0；main clean，当前 #462 worktree active；#458–#461 等历史 worktree 的 manual-review 状态已记录，本验收未删除、清理或修改任何 Worktree。
- PR body capability evidence：`python3 scripts/check_pr_capability_evidence.py --body-file /tmp/issue-462-pr-body-final.md` PASS（[commands/91-pr-capability-evidence-after-468.txt](commands/91-pr-capability-evidence-after-468.txt)）。
- 日志：[Worktree audit](commands/22-worktree-audit.txt)、[delivery evidence integrity](commands/77-delivery-evidence-integrity-after-468.txt)、[SHA256SUMS](SHA256SUMS)。

## 未运行总表

| 项目 | 原因 | 影响 |
| --- | --- | --- |
| 物理 iOS/iPadOS VoiceOver | 无物理设备，仅有 Simulator 27.0 | 真机语音/手势/硬件布局未验证；Simulator 截图、XCTest、iOS 构建与 macOS 外部 AX 已运行 |
| iOS 成员确认路径独立 UI 点击 | 共享 SwiftUI 在 macOS 真实 App 已通过；iOS 未重复确认点击 | iOS 共享实现构建通过，但独立 iOS UI 确认自动化仍可后续补充 |
| Windows 原生桌面 UI / 1280×800 / 150% | macOS 主机无法运行 Windows 桌面应用 | 原生视觉、DPI、字体/窗口 chrome 未人工验收；CI/xwin/单元交互测试已运行 |
| Windows 真实 UIA/Narrator | `gpui 0.2.2` 无 AccessKit/Windows UIA 桥 | 语义清单不等于实时 UIA 树；需升级 gpui 或平台桥后补验 |
| 生产 GitHub App/OAuth/TLS live soak | 无生产服务端与真实 GitHub 凭据 | provider 权限交集、token 轮换/撤销与长时稳定性未验证；本地 Postgres/TLS/mock/fixture 与 CI 已运行 |
