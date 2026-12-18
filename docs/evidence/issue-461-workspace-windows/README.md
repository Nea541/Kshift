---
slug: /evidence/issue-461-workspace-windows
title: Issue #461 — Windows Workspace 列表、切换、项目隔离与管理
type: evidence
status: review
updated: "2026-12-18"
owner: "@wyz541"
keywords:
  - Workspace
  - Windows
  - gpui
  - Capability
  - Accessibility
  - Evidence
description: 记录 Issue #461 的 Windows Workspace 模型、切换与项目隔离、管理面板、capability mapping、跨编译与测试结果。
---

# Issue #461 — Windows Workspace 列表、切换、项目隔离与管理

## 结论

通过（本地可运行范围）。Windows 客户端现已消费 `kshift-ffi::host::HostClient` 的 Workspace 列表、Workspace 快照、Workspace 项目列表、成员候选搜索与 Workspace 命令，支持个人空间置顶/默认恢复、按 `actorID` 持久化主动选择、原子切换清理、项目隔离、General/Members/Permissions 管理、Owner/Admin 与 Member/Guest 的只读语义、确认移除与中文错误恢复。

Windows x86_64 交叉检查与 gpui 测试已通过。真实 Windows 桌面 UI 截图、150% 缩放截图和 Windows UIA/Narrator 审计**未运行**：当前 macOS 主机不能启动原生 Windows 桌面，且锁定的 `gpui 0.2.2` 没有 AccessKit/Windows UIA 树；本 Issue 提供并测试唯一的语义 `id/role/label/value` 清单，但不把它伪报为实时 UIA。Windows GitHub Actions CI 需在 PR 打开后确认。

## 追踪

- Issue: [#461](https://github.com/Nea541/Kshift/issues/461)
- Parent Feature: [#457](https://github.com/Nea541/Kshift/issues/457)
- Decision: [#456](https://github.com/Nea541/Kshift/issues/456)
- Blockers: [#458](https://github.com/Nea541/Kshift/issues/458)、[#459](https://github.com/Nea541/Kshift/issues/459)（均已合并）
- Active Spec: [Spec Index](../../specs/index.md)、[Domain](../../specs/domain.md)、[Architecture](../../specs/architecture.md)、[Integration](../../specs/integration.md)、[UI](../../specs/ui.md)
- Contract: [Workspace Contract v1](../../contracts/workspace-v1.md)

## 实现证据

- **Workspace 模型与兼容解析**：`crates/kshift-windows/src/model.rs` 新增 `WorkspaceKind`、`WorkspaceRole`、`WorkspaceSummary`、`WorkspaceUser`、`WorkspaceMember`、`WorkspaceSnapshot`、`WorkspaceProjects`、`WorkspaceMemberCandidates`、`ProjectSummary`。`Project.workspace_id` 与 `ProjectSummary.workspace_id` 将缺失、`null` 和空字符串统一视为旧数据 `None`；Workspace 列表同时接受展平 `role` 与旧 `workspaces + access` 形状；角色兼容大小写和 `WORKSPACE_ROLE_*` 前缀；非 Owner/Admin 的成员目录不会向 UI 返回成员数据。
- **默认选择与本地恢复**：`WorkspaceState::load_workspaces` 将个人 Workspace 固定排在最前；无有效保存选择或保存 Workspace 不可访问时恢复个人空间。`WorkspacePreferences` 按 UUID `actorID` 保存用户主动选择的活动 Workspace 与每个 Workspace 的选中项目；`ViewPreferences` 按 `workspaceID + projectID` 保存视图模式并兼容旧项目视图文件。
- **原子切换与隔离**：`WorkspaceState::switch_workspace` 同步清空项目列表、选中项目、Workspace/项目快照；gpui `clear_planner_scope` 同步清空任务、成员、编辑器、搜索、筛选、表格焦点和旧 `project_id`；`generation` 让旧 Workspace/项目异步结果失效；切换旧 Workspace 时调用 `HostClient::clear_workspace_cache`。未加入项目的 Owner/Admin 行显示“未加入项目”，不发起 `snapshot_json` 任务读取。
- **角色与恢复语义**：`WorkspaceRole` 显示中文“所有者 / 管理员 / 成员 / 访客”与“可管理 / 只读”文本，不以颜色单独表达；客户端不裁决授权，所有写命令由服务端再次校验。`WorkspaceFailure::readable` 覆盖冲突、权限不足、最后 Owner、活跃任务指派阻止移除和服务器拒绝；冲突保留草稿并刷新 Workspace 版本。
- **gpui UI**：新增 44px Workspace Switcher（个人置顶、已激活标记、角色/类型文本、新建/管理入口）、Workspace 作用域项目导航、General（名称/颜色/类型/角色/版本）、Members（已有用户搜索、添加、角色变更、确认移除）、Permissions（只读矩阵与项目角色摘要）以及新建团队 Workspace 表单。Member/Guest 只读并显示“仅所有者/管理员可查看成员”；个人 Workspace 不提供添加成员。
- **Accessibility 元数据**：`crates/kshift-windows-gpui/src/accessibility.rs` 为每个 Workspace 渲染帧记录唯一的 `id / role / label / value`；`workspace_interaction_tests` 校验无重复、无空值和关键控件存在。该清单不等同于 Windows UIA 树，限制见“未运行项”。
- **Capability 与边界**：更新 `capabilities/catalog.v1.json` 中 8 个 Workspace capability 的 UI exposure 为 `active`（`workspace.project.create` 仍为 `planned`，Windows 未提供项目创建 UI）；新增 8 个 `windows.workspace.*` mapping，保留并更新 `windows.project.snapshot` marker；更新 `capabilities/platform-capabilities.v1.json` 的 Windows project management 说明（项目列表/切换已映射，项目创建仍是缺口）。
- **R0 衍生校验同步**：更新 `scripts/test_check_capability_catalog.py` 与 `scripts/test_check_platform_capabilities.py` 中已过期的 Workspace UI exposure/固定日期期望，并同步 `docs/evidence/runtime-performance/issue-393-navigation/navigation-transition-matrix.json` 的 catalog snapshot SHA-256（measurements 本身未重跑）。

## Capability 合同

受影响 capability ID：

- `workspace.list`
- `workspace.projects.list`
- `workspace.snapshot`
- `workspace.member_candidates.search`
- `workspace.create`
- `workspace.update`
- `workspace.member.upsert`
- `workspace.member.remove`

Catalog snapshot：`capabilities/catalog.v1.json @ 550fc67c8a408d12913e33ae445e44cd8c2fee27fc07e819566eaeb4920b9e45`。`check_capability_catalog.py` 通过：`78 capabilities, 54 RPCs`。

UI mapping：`capabilities/ui-map.v1.json` 新增 8 个 `windows.workspace.*` mapping，source 均为真实 gpui 调用点；写能力 adapter evidence 指向 `workspace_actions.rs`、`crates/kshift-ffi/src/host.rs` 的 `execute_workspace_command_json`、`crates/kshift-ffi/src/command.rs` 的 `workspace_command_from_json`，并按脚本要求包含 `Sources/KshiftCore/RustClient.swift` 中真实存在的 `public final class RustClient:` marker（#460 的 Swift Workspace 方法尚未合入本分支；并未向 Swift 文件写入伪造 marker）。

跨适配器边界：Windows 只通过 `kshift-ffi::host` 调用共享 client；`crates/kshift-windows` 和 `crates/kshift-windows-gpui` 未依赖 `kshift-client`、`tonic`、`sqlx` 或数据库类型；没有复制服务端权限规则。

## 实际检查

| 检查 | 命令 | 实际结果 |
| --- | --- | --- |
| Windows 模型/状态测试 | `cargo test -p kshift-windows` | **PASS**：52 passed，0 failed，0 ignored |
| Windows 模型/状态 clippy | `cargo clippy -p kshift-windows --all-targets -- -D warnings` | **PASS**，exit 0 |
| Workspace 格式 | `cargo fmt --all -- --check` | **PASS**，exit 0 |
| gpui Workspace 交互测试 | `cargo test --bin kshift-windows-gpui` | **PASS**：47 passed，0 failed，0 ignored（含 9 个 Workspace/访问性/对比度测试） |
| gpui clippy | 在 `crates/kshift-windows-gpui` 运行 `cargo clippy --all-targets -- -D warnings` | **PASS**，exit 0 |
| gpui 格式 | 在 `crates/kshift-windows-gpui` 运行 `cargo fmt --check` | **PASS**，exit 0 |
| Windows 库交叉检查 | `cargo check -p kshift-windows --target x86_64-pc-windows-msvc` | **PASS**，exit 0 |
| Windows gpui 交叉检查 | `cargo xwin check --target x86_64-pc-windows-msvc --all-targets` | **PASS**，exit 0（下载 MSVC CRT 后完成） |
| UI capability boundaries | `python3 scripts/check_ui_capability_boundaries.py` | **PASS**：2 platforms，70 mappings，15 exceptions |
| Platform boundaries | `./scripts/check-platform-boundaries.sh` | **PASS** |
| Platform capabilities | `python3 scripts/check_platform_capabilities.py` | **PASS**：19 classified surfaces，4 adapter utilities，15 UI exceptions |
| Capability catalog | `python3 scripts/check_capability_catalog.py` | **PASS**：78 capabilities，54 RPCs |
| Reverse coverage | `python3 scripts/check_reverse_coverage.py` | **PASS**：78 capabilities，54 RPCs，15 command variants，55 client methods，62 FFI symbols，21 utilities |
| CLI contract | `CARGO_NET_OFFLINE=true bash scripts/test-cli-contract.sh` | **PASS**（`CLI contract checks passed`，覆盖 `kshift-cli call workspace.list` 与 `workspace.projects.list`） |
| UI boundary 负向测试 | `python3 scripts/test_check_ui_capability_boundaries.py` | **PASS**：26 tests |
| Catalog 负向测试 | `python3 scripts/test_check_capability_catalog.py` | **PASS**：31 tests |
| Platform capability 负向测试 | `python3 scripts/test_check_platform_capabilities.py` | **PASS**：11 tests |
| R0 | `./scripts/check-r0.sh` | **PASS**（`R0 checks passed`） |
| Diff whitespace | `git diff --check` | **PASS**，exit 0 |

## 未运行项与限制

1. **Windows GitHub Actions CI**：未运行。当前是 macOS 主机；PR 创建后由 `windows-x86_64` workflow 验证。本次已用 `cargo check -p kshift-windows --target x86_64-pc-windows-msvc` 和 `cargo xwin check --target x86_64-pc-windows-msvc --all-targets` 做本地交叉编译证据。
2. **真实 Windows 桌面 UI**：未运行。无法在 macOS 启动 `kshift-windows-gpui.exe`；未伪造 Before/After 截图。1280×800 与 150% 缩放截图需在 Windows 桌面环境或 PR CI artifact 中补充。
3. **真实 Windows UIA/Narrator AX 审计**：未运行，且有实现限制。仓库锁定 `gpui 0.2.2`，该版本没有 AccessKit/Windows UIA 树；代码保留唯一语义 `id/role/label/value` 清单并通过单元/交互断言，但真实 Windows UIA 树仍需升级 gpui 或增加平台桥后才能验收。未把语义清单写成“UIA 已通过”。
4. **真实服务端 E2E/真实 Actor 会话**：未运行；事件流通过 `WorkspaceStub` 与 FFI host 交叉编译覆盖，未使用生产 Postgres/GitHub 凭据。`KSHIFT_ACTOR_ID` 为当前环境 bootstrap 提供的 actor 标识；缺少它时不写跨身份偏好并回退个人空间。
5. **Issue #460 的 SwiftUI/Swift Workspace 方法**：本分支按边界未修改 Swift 文件；写 capability mapping 的 `Sources/KshiftCore/RustClient.swift` marker 使用现有真实类入口。若 #460 合并后新增 Workspace 方法，应在 rebase 时把 marker 更新为具体 Workspace 方法并保留其 UI mappings。

## 证据文件

- [windows-lib-test.txt](windows-lib-test.txt)
- [windows-lib-clippy.txt](windows-lib-clippy.txt)
- [gpui-test.txt](gpui-test.txt)
- [gpui-clippy.txt](gpui-clippy.txt)
- [fmt-check.txt](fmt-check.txt)
- [windows-cross-check.txt](windows-cross-check.txt)
- [gpui-xwin-check.txt](gpui-xwin-check.txt)
- [ui-capability-boundaries.txt](ui-capability-boundaries.txt)
- [platform-boundaries.txt](platform-boundaries.txt)
- [platform-capabilities.txt](platform-capabilities.txt)
- [capability-catalog.txt](capability-catalog.txt)
- [reverse-coverage.txt](reverse-coverage.txt)
- [cli-contract.txt](cli-contract.txt)
- [test-ui-boundaries.txt](test-ui-boundaries.txt)
- [test-capability-catalog.txt](test-capability-catalog.txt)
- [test-platform-capabilities.txt](test-platform-capabilities.txt)
- [r0.txt](r0.txt)
- [diff-check.txt](diff-check.txt)
- [changed-files.txt](changed-files.txt)
- [ui-screenshots-not-run.md](ui-screenshots-not-run.md)
- [SHA256SUMS](SHA256SUMS)

## 运行身份与清理

- Base：`origin/main` `08aa98c3`
- Branch：`issue/461-workspace-windows`
- Worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-461-workspace-windows`
- 唯一证据已写入 `docs/evidence/issue-461-workspace-windows/`；未保留生成物、未删除 Worktree、未合并 PR、未关闭 Issue。
- PR 使用 `Part of #461`；最终关闭由 Issue owner 在证据迁移、清理与 `make close-issue ISSUE=461` 门禁中处理。
