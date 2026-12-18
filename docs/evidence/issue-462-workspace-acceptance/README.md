---
slug: /evidence/issue-462-workspace-acceptance
title: Issue #462 — Workspace 默认空间、隔离与成员权限独立验收
type: evidence
status: review
updated: "2026-12-18"
owner: "independent acceptance subagent"
keywords:
  - Acceptance
  - Workspace
  - 权限
  - 迁移
  - macOS
  - iOS
  - Windows
  - Evidence
description: Issue #462 独立验收的最终结论（PASS WITH EXCEPTIONS）、验收矩阵、实际命令与结果、真实 App 截图/AX、已解决阻断和未运行边界。
---

# Issue #462 — Workspace 默认空间、隔离与成员权限独立验收

## 结论

**唯一结论：PASS WITH EXCEPTIONS**

本次验收最终复核基线为 `origin/main` `cdc476c729b0ed1431c449db248a73a2dc5dcfa4`，包含交付 PR #463（#458）、#464（#459）、#465（#461）、#466（#460）以及修复 PR #468（#460）。所有可运行的验收矩阵项均通过；**先前真实 macOS 成员角色变更/移除确认失败已由 #468 修复并在本验收中重新实测通过**。

保留的例外均为明确记录的未运行边界，不计为通过：物理 iOS/iPadOS 设备 VoiceOver、真实 Windows 桌面 UI（含 1280×800 与 150% 缩放截图）、`gpui 0.2.2` 无 AccessKit/Windows UIA 桥导致的真实 Windows UIA/Narrator 限制、生产 GitHub App/OAuth/TLS live soak；2026-12-18 08:20 的 #468 之后本地只重跑了受影响的 macOS/iOS/Swift 构建与真实 macOS 确认流程，并复核了本次变更未触及的 Rust/DB/Windows 既有结果。

本次 Acceptance **没有修改产品实现、Active Spec、协议合同或其他 Worktree**；本分支新增内容仅位于 `docs/evidence/issue-462-workspace-acceptance/`。

## 先前阻断的发现与解决

- **发现（基线 f7f23603）**：在真实 macOS Debug App 中，Owner 添加候选 `Lin Zhou` 后，点击成员角色“改为访客”并确认、以及点击“移除 Lin Zhou”并确认，对话框关闭但成员仍为 `成员`、旧成功文案保留且无错误提示。原始失败证据保留在 [commands/68-failure-member-confirmation-noop.txt](commands/68-failure-member-confirmation-noop.txt)、[accessibility/ax-member-confirmation-noop.json](accessibility/ax-member-confirmation-noop.json)、[screenshots/macos-member-confirmation-noop.png](screenshots/macos-member-confirmation-noop.png)。
- **修复**：PR [#468](https://github.com/Nea541/Kshift/pull/468) 已合入 `cdc476c7`，在 `WorkspaceManagementView.swift` 中将 `.confirmationDialog` 的 presented `change` / `member` 直接传给 `confirmRoleChange(_:)` / `confirmRemoval(_:)`，并新增回归测试 `WorkspaceIsolationTests.testMemberConfirmationActionsUsePresentedTargetAfterDialogDismissal`。
- **重测（cdc476c7）**：重新构建并启动真实 macOS Debug App，独立使用 CUA/AX 重跑相同成员流程：
  - `Lin Zhou` 添加为成员后，角色改为 `访客` 并确认：AX 显示 `Lin Zhou 访客`，成功文案为 `Lin Zhou 的角色已更新为访客。`，审计 0 issues/0 duplicates。
  - 随后“移除 Lin Zhou”并确认：成员列表中 `workspace-member-role-person-lin` / `workspace-member-remove-person-lin` 数量为 0，静态文本 `Lin Zhou` 成员行为 0，`Lin Zhou` 重新出现在候选列表，成功文案为 `已将 Lin Zhou 移出工作区。`，审计 0 issues/0 duplicates。
  - 新回归测试定向运行 1/1 通过；完整 Swift 测试中 `KshiftCoreTests` 257 项（13 skipped）、其余测试全部通过；macOS 与 iOS Debug 构建均 `** BUILD SUCCEEDED **`。
- 因此先前失败为**已找到并已解决的历史阻断**，不是当前最终结论的阻断；最终结论为 **PASS WITH EXCEPTIONS**。

## 交付 PR、修复 PR 与 CI 核验

仓库实际 GitHub 归属为 `Nea541/Kshift`（原 `wyz541/Kshift` 重定向）。相关 PR 均已合并，merge commit 均为当前基线祖先：

| 交付/修复 Issue | PR | Merge commit | PR CI | 状态 |
| --- | --- | --- | --- | --- |
| #458 | [#463](https://github.com/Nea541/Kshift/pull/463) | `77e240498f4d3a4edd2f27b25af231d8f56f0f64` | 6 项检查全部 SUCCESS | 合入 main |
| #459 | [#464](https://github.com/Nea541/Kshift/pull/464) | `08aa98c3d9e55ff22011bd2fecac98b6adee4f93` | 7 项检查全部 SUCCESS | 合入 main |
| #461 | [#465](https://github.com/Nea541/Kshift/pull/465) | `99b01cd22cd41b71f97c023c102fe05fdabfc43d` | 8 项检查全部 SUCCESS | 合入 main |
| #460 | [#466](https://github.com/Nea541/Kshift/pull/466) | `f7f23603e2b0bc11442276ec86f56cc5bd87893d` | 6 项检查全部 SUCCESS | 合入 main |
| #460 修复 | [#468](https://github.com/Nea541/Kshift/pull/468) | `cdc476c729b0ed1431c449db248a73a2dc5dcfa4` | 4 项检查全部 SUCCESS | 合入 main；解决先前 macOS 确认阻断 |

`cdc476c7` 的 `git show --stat` 只改动 `WorkspaceManagementView.swift`、`WorkspaceIsolationTests.swift` 与 #460 evidence；Rust、Proto/合同、数据库迁移、Windows 实现均未变化。main push `cdc476c7` 的 Operations CI 为 SUCCESS。原始检查见 [交付 PR/CI 日志](commands/20-delivery-pr-ci.txt)、[main f7f23603 CI 日志](commands/24-main-push-ci.txt)、[PR #468 / cdc476c7 CI 日志](commands/76-pr-468-and-main-ci.txt)。

## 验收矩阵摘要

完整逐项矩阵、命令证据和观察结果见 [acceptance-matrix.md](acceptance-matrix.md)。

| # | 矩阵项 | 结果 | 关键证据 |
| --- | --- | --- | --- |
| 1 | Spec/Contract、Governance/R0、关系审计、SCHEMA_VERSION=3 | PASS | spec governance（8 specs/646 rules）、R0、Issue 关系 12 subjects/0 errors/0 warnings、静态断言与 proto 增量扫描 |
| 2 | 迁移、默认个人 Workspace、团队 Workspace、无数据丢失、无 active 用户 fail closed | PASS | 独立 PostgreSQL 18 填充库迁移（[migration-row-counts.json](migration-row-counts.json)）、[migration-fail-closed.json](migration-fail-closed.json)、migration integration 7/7 |
| 3 | 隔离/权限、Owner/Admin/Member/Guest、最后 Owner、成员移除事务清理 | PASS | Workspace integration 4/4、Workspace 命令/角色/身份/幂等断言、GitHub 外层门与缓存失效测试 |
| 4 | 旧客户端省略 `workspace_id`、新客户端严格过滤、幂等/摘要/版本冲突 | PASS | server/client TLS/CLI contract 测试与 `ErrorDetail` 断言 |
| 5 | macOS/iOS 真实 App、Switcher、创建/命名/颜色、成员/权限管理、Light/Dark/AX、Accessibility 3 | PASS（原 FAIL 已由 #468 解决） | 真实 macOS 默认/菜单/切换/隔离/创建/改名改色/只读/个人/成员确认固定流程；iOS/iPadOS 截图与 5/5 UI 回归；AX 0 issues/0 duplicates |
| 6 | Windows 模型/切换/隔离/管理面测试、Windows CI 构建 | PASS（桌面人工范围未运行） | kshift-windows 52/52、gpui 47/47、clippy/fmt、xwin check、Windows CI SUCCESS；真实桌面/UIA 见未运行项 |
| 7 | 跨适配器/capability：catalog、FFI、CLI、MCP、reverse、UI mapping、boundaries、R0、spec governance | PASS | catalog 78/54、reverse 78/54/15/55/62/21、UI 79 mappings、platform 19 surfaces、CLI contract、MCP 14/14 |
| 8 | 文档/证据迁移、Before/After、真实命令、未覆盖边界、Issue/Worktree 审计 | PASS（未运行边界已记录） | 交付证据 SHA-256 全部 OK；实际命令日志、截图、AX JSON、Issue 关系与 worktree 审计；未运行项见下 |

## 实际命令与结果（最终基线复核）

全部原始输出位于 [commands/](commands/)，每个日志均包含实际命令与退出码；修复后新增日志编号为 72–78。

| 检查 | 命令 | 实际结果 |
| --- | --- | --- |
| Spec governance | `python3 scripts/check_spec_governance.py` | PASS：8 active specs，646 unique rule IDs/texts |
| Capability catalog | `python3 scripts/check_capability_catalog.py` | PASS：78 capabilities，54 RPCs |
| Reverse coverage | `python3 scripts/check_reverse_coverage.py` | PASS：78 capabilities，54 RPCs，15 command variants，55 client methods，62 FFI symbols，21 utilities |
| UI boundaries | `python3 scripts/check_ui_capability_boundaries.py` | PASS：2 platforms，79 mappings，15 exceptions |
| Platform boundaries | `./scripts/check-platform-boundaries.sh` | PASS：19 classified surfaces，4 adapter utilities，15 UI exceptions |
| R0 | `./scripts/check-r0.sh` | PASS：`R0 checks passed` |
| CLI contract | `bash scripts/test-cli-contract.sh` | PASS：`CLI contract checks passed` |
| Proto | `buf lint` / `buf format -d` | `buf lint` exit 0；`buf format -d` exit 0 且仅提示 2 处新增 RPC 换行排版（非功能失败） |
| Rust format / lint | `cargo fmt --all -- --check`；`cargo clippy --locked --workspace --all-targets --all-features -- -D warnings` | PASS（exit 0，f7f23603 基线；cdc476c7 无 Rust 变更） |
| Rust full tests | `TEST_DATABASE_URL=postgres://wyz@127.0.0.1:5432/postgres cargo test --locked --workspace --no-fail-fast` | PASS（f7f23603 基线）：47 suites，436 passed，0 failures，6 ignored；cdc476c7 无 Rust 变更 |
| Server/Core/Client/FFI tests | 同上，`-p kshift-server -p kshift-core -p kshift-client -p kshift-ffi` | PASS（f7f23603 基线）：29 suites，261 passed，0 failures，5 ignored |
| Migration integration | `TEST_DATABASE_URL=... cargo test -p kshift-server --test migration_integration -- --nocapture` | PASS：7/7，包含 populated DB 回填、最早用户提升、无 active 用户 fail closed |
| Workspace integration | `TEST_DATABASE_URL=... cargo test -p kshift-server --test workspace_integration -- --nocapture` | PASS：4/4，覆盖默认个人空间、角色/候选/幂等、双层鉴权、最后 Owner/成员事务清理 |
| Independent populated migration | [commands/verify-populated-migration.sh](commands/verify-populated-migration.sh) | PASS：行数/ID/revision/任务/审计/附件/GitHub binding 不丢失；4 active 用户各 1 个个人空间；2 项目均进入 `默认工作区`；无孤儿 ProjectMember；无 active 用户时独立库回滚并 exit 3 |
| MCP tests | `cargo test --locked -p kshift-mcp` | PASS：14 passed，0 failures，1 ignored |
| Swift full tests after #468 | `CARGO_NET_OFFLINE=true make swift-test` | PASS：KshiftFFITests 5、KshiftCoreTests 257（13 skipped）、KshiftAdapterBoundaryTests 6、Swift Testing 7；0 failures |
| New regression test | `swift test --filter WorkspaceIsolationTests/testMemberConfirmationActionsUsePresentedTargetAfterDialogDismissal` | PASS：1 test，0 failures |
| macOS Debug build after #468 | `CARGO_NET_OFFLINE=true make mac-build` | PASS：`** BUILD SUCCEEDED **`；编译包含修复后的 `WorkspaceManagementView.swift` |
| iOS Debug build after #468 | `CARGO_NET_OFFLINE=true make ios-build` | PASS：`** BUILD SUCCEEDED **` |
| Real macOS confirmation flow | 真实 Debug App + CUA/AX，隔离 demo defaults | PASS：角色改为访客成功；移除 Lin Zhou 成功；AX 审计 0 issues/0 duplicates；详见 [75-macos-member-confirmation-fixed.txt](commands/75-macos-member-confirmation-fixed.txt) |
| iOS Project Tabs UI regression | `xcodebuild ... -only-testing:Kshift-iOS-PlannerUITests/KshiftProjectTabsUITests` | PASS（f7f23603 基线）：5 tests，0 failures；cdc476c7 未触及项目 Tab |
| Windows library tests | `cargo test --locked -p kshift-windows` | PASS：52 passed，0 failures |
| Windows gpui tests | `cargo test --bin kshift-windows-gpui`（standalone gpui workspace） | PASS：47 passed，0 failures |
| Windows lint/format/cross-check | `cargo fmt -p kshift-windows --check`、`cargo clippy -p kshift-windows --all-targets -- -D warnings`、gpui 对应命令、`cargo check --target x86_64-pc-windows-msvc`、`cargo xwin check --target x86_64-pc-windows-msvc --all-targets` | PASS（exit 0） |
| Delivery evidence integrity | 对 #458–#461 `SHA256SUMS` 运行 `shasum -a 256 -c` | PASS（#468 后重新校验）：所有条目 OK |
| Issue relations | `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 456 ... --pr 468` | PASS：12 subjects，0 errors，0 warnings |
| Worktree audit | `python3 scripts/audit_worktrees.py --repo . --expected-task-worktrees 17 --strict` | PASS（exit 0）：main clean；17 task worktrees；#462 active；#458–#461 仍登记，按 owner 清理流程处理 |
| PR capability evidence | `python3 scripts/check_pr_capability_evidence.py --body-file /tmp/issue-462-pr-body-final.md` | PASS：`PR capability evidence check passed.`（见 [commands/91-pr-capability-evidence-after-468.txt](commands/91-pr-capability-evidence-after-468.txt)） |

## 真实 App 与 Before/After 证据

### macOS Debug App

- 视觉与默认行为（f7f23603 采集，修复未改变视觉布局）：首次启动为 `个人空间`（个人 · 所有者），Switcher 置顶，菜单位于个人空间之上，外部 AX 审计 `audit_passed=true`、`issue_count=0`、无重复 identifier。
- 团队切换隔离：切换到 `Launch Team` 后 ProjectSwitcher 只显示 `Roadmap`、`Website Refresh`、`Archive`，不显示 `Launch Room` 等项目。
- 创建/命名/颜色：真实 CUA 完成 `Launch Team` → `Launch Team QA` / `#123456` 的保存；真实创建 `Release Ops QA`（`#00AABB`）并切换到空团队 Workspace。
- 只读/个人限制：`Client Review` Member 管理面显示 `只读`、`仅所有者/管理员可查看成员`、只读权限矩阵，成员写控件数 0；个人空间显示 `个人工作区不支持添加成员`，成员写控件数 0。
- **修复后真实确认流程（cdc476c7）**：
  - 添加 `Lin Zhou` → 成员列表出现 `Lin Zhou 成员`；
  - 角色改为访客并确认 → `Lin Zhou 访客`，成功文案 `Lin Zhou 的角色已更新为访客。`；AX 审计 `issue_count=0`，无重复 identifier；
  - 移除 `Lin Zhou` 并确认 → 成员列表无 Lin Zhou，候选列表重新出现 Lin Zhou，成功文案 `已将 Lin Zhou 移出工作区。`；AX 审计 `issue_count=0`，无重复 identifier。
- 修复后新鲜证据：[75-macos-member-confirmation-fixed.txt](commands/75-macos-member-confirmation-fixed.txt)、[ax-member-role-fixed.json](accessibility/ax-member-role-fixed.json)、[ax-member-confirmation-fixed.json](accessibility/ax-member-confirmation-fixed.json)、[ax-member-role-fixed-audit.json](accessibility/ax-member-role-fixed-audit.json)、[ax-member-confirmation-fixed-audit.json](accessibility/ax-member-confirmation-fixed-audit.json)、[screenshots/macos-member-role-fixed.png](screenshots/macos-member-role-fixed.png)、[screenshots/macos-member-confirmation-fixed.png](screenshots/macos-member-confirmation-fixed.png)。

| Before（交付 #460 基线） | After（本验收真实 App） | 结果 |
| --- | --- | --- |
| [before-macos-light.png](../issue-460-workspace-swiftui/before-macos-light.png) | [macos-light.png](screenshots/macos-light.png) | 个人 Workspace Switcher 置顶、可读 |
| [before-macos-dark.png](../issue-460-workspace-swiftui/before-macos-dark.png) | [macos-dark.png](screenshots/macos-dark.png) | Dark Mode 语义可读 |
| [before-macos-accessibility3.png](../issue-460-workspace-swiftui/before-macos-accessibility3.png) | [macos-accessibility3.png](screenshots/macos-accessibility3.png) | Accessibility 3 下 Switcher 无裁切 |
| [prior failure (f7f23603)](screenshots/macos-member-confirmation-noop.png) | [macos-member-role-fixed.png](screenshots/macos-member-role-fixed.png) | #468 修复后真实角色更新为访客 |
| [prior failure (f7f23603)](screenshots/macos-member-confirmation-noop.png) | [macos-member-confirmation-fixed.png](screenshots/macos-member-confirmation-fixed.png) | #468 修复后真实移除成员并重新出现在候选 |
| — | [macos-workspace-menu.png](screenshots/macos-workspace-menu.png) | 真实 Workspace 菜单 |
| — | [macos-team-workspace.png](screenshots/macos-team-workspace.png) | 切换到团队后的主窗口 |
| — | [macos-team-project-switcher.png](screenshots/macos-team-project-switcher.png) | 团队项目隔离 |
| — | [macos-team-management-updated.png](screenshots/macos-team-management-updated.png) | 真实命名/颜色更新 |
| — | [macos-created-empty-workspace.png](screenshots/macos-created-empty-workspace.png) | 创建并切换到空的新团队 |
| — | [macos-readonly-management.png](screenshots/macos-readonly-management.png) | Member 只读管理面 |
| — | [macos-personal-management.png](screenshots/macos-personal-management.png) | 个人 Workspace 限制 |

### iOS / iPadOS Simulator

- iPhone 18 Pro（iOS 27.0 Simulator）Light、Dark、Accessibility 3（系统 `content_size=accessibility-extra-large`）截图，以及 iPad Pro 11-inch (M5) regular 截图完成；Sidebar 顺序为 `Workspace Switcher → ProjectSwitcher`。
- `KshiftProjectTabsUITests` 5/5 通过（项目启动器、创建项目、GitHub 导入、重新授权、过期恢复）；#468 后重新执行 `make ios-build` 成功，证明修复后的共享 `WorkspaceManagementView` 在 iOS 目标可编译。
- 截图：[ios-light.png](screenshots/ios-light.png)、[ios-dark.png](screenshots/ios-dark.png)、[ios-accessibility3.png](screenshots/ios-accessibility3.png)、[ipados-regular.png](screenshots/ipados-regular.png)。

## 未运行项与边界

未运行项如实记录，不计为通过，也是最终结论使用 PASS WITH EXCEPTIONS 的原因：

| 未运行项 | 原因 | 影响 |
| --- | --- | --- |
| 物理 iOS/iPadOS 设备 VoiceOver | 本机只有 iOS Simulator 27.0，无物理设备 | 真机 VoiceOver 语音、手势、硬件布局与性能未验证；已运行 Simulator Light/Dark/Accessibility 3 截图、XCTest、iOS 构建与 macOS 外部 AX 审计 |
| iOS 成员确认路径独立 UI 点击 | 共享 SwiftUI 的相同流程在 macOS 真实 App 已由 #468 修复并通过；iOS 单独确认点击未重复运行 | iOS 构建与共享 Swift 测试通过，但 iOS 端确认交互未作为独立 UI 自动化证据；修复逻辑位于共享视图 |
| 真实 Windows 桌面 UI（1280×800、150% 缩放）、Windows 截图 | 当前主机为 macOS，不能启动 Windows 桌面客户端 | 原生 Windows 视觉、DPI 缩放、字体/窗口 chrome 未人工验收；Windows CI、xwin check、kshift-windows 与 gpui 测试已通过 |
| 真实 Windows UIA/Narrator 树 | 锁定的 `gpui 0.2.2` 没有 AccessKit/Windows UIA 桥；应用只提供语义 `id/role/label/value` 清单和交互测试 | 不能声称 Windows 原生 UIA 树或 Narrator 验收通过；该实现限制已由 #461 记录，需要升级 gpui 或增加平台桥后补验 |
| 生产/真实 GitHub App、OAuth、TLS 服务器的 live soak | 验收环境无生产服务端、GitHub App 安装/用户授权凭据 | 真实 provider 权限交集、token 轮换/撤销、长时稳定性未验证；已运行本地 PostgreSQL 18、TLS/mock、fixture、CI 集成测试 |

## 关系与 Worktree 审计

- Issue 关系审计：`#456 → #457 → (#458, #459, #460, #461) → #462`，包含 PR #463/#464/#465/#466/#468：12 subjects，0 errors，0 warnings；见 [commands/21-issue-relations-audit.txt](commands/21-issue-relations-audit.txt)。
- Worktree 基线：`origin/main` = `cdc476c729b0ed1431c449db248a73a2dc5dcfa4`，主检出 `/Users/wyz/repo/Kshift` 为 clean `main`。本验收仅运行在 `/Users/wyz/repo/_worktrees/Kshift/issue-462-workspace-acceptance` / `issue/462-workspace-acceptance`。
- Worktree 审计按预期记录 17 个 task worktree；#458–#461 等原始分支因 squash merge 不是 `origin/main` 的 Git 祖先，仍被审计标记为 manual-review，属于 owner 证据迁移/清理流程；本验收未执行删除或清理。

## 证据清单

- [acceptance-matrix.md](acceptance-matrix.md)：逐项矩阵、修复前后结果与未运行边界。
- [migration-row-counts.json](migration-row-counts.json)、[migration-fail-closed.json](migration-fail-closed.json)：独立填充库迁移结果。
- [commands/](commands/)：实际命令与退出码日志、CI 结果、Issue/Worktree 审计、历史失败日志、修复后确认日志和可复现迁移脚本。
- [screenshots/](screenshots/)：macOS 真实 Debug App、Workspace 菜单/管理/隔离/空态/修复后确认、iOS/iPadOS 截图与历史失败状态截图。
- [accessibility/](accessibility/)：外部 macOS AX 审计 JSON 与元素树转储（含 #468 修复前后）。
- [metrics/](metrics/)：macOS 截图运行 metrics（`model_loaded=true`、无 screenshot error）。
- [SHA256SUMS](SHA256SUMS)：本证据目录所有文件的 SHA-256 清单。

## 运行身份

- Issue：[#462](https://github.com/Nea541/Kshift/issues/462)
- Parent Feature：[#457](https://github.com/Nea541/Kshift/issues/457)
- Decision：[#456](https://github.com/Nea541/Kshift/issues/456)
- Base：`origin/main` `cdc476c729b0ed1431c449db248a73a2dc5dcfa4`
- Branch：`issue/462-workspace-acceptance`
- Worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-462-workspace-acceptance`
- 结论：**PASS WITH EXCEPTIONS**
