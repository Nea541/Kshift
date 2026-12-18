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
description: Issue #462 独立验收的最终结论、验收矩阵、实际命令与结果、真实 App 截图/ AX、未运行边界和失败回链。
---

# Issue #462 — Workspace 默认空间、隔离与成员权限独立验收

## 结论

**唯一结论：FAIL**

本次验收独立复核了已合并到 `main` `f7f23603e2b0bc11442276ec86f56cc5bd87893d` 的交付 PR #463（#458）、#464（#459）、#465（#461）、#466（#460），并重新运行了数据库迁移集成、服务端/客户端/FFI/MCP/CLI/Windows/Swift 测试、macOS/iOS 构建、真实 Debug App 截图与外部 AX 审计，以及真实 macOS 成员管理交互。

阻断开源在交付 **Issue #460 / PR #466**：真实 macOS Debug App 中，Workspace 成员角色变更和成员移除的确认对话框可以打开、按钮可点击，但点击确认后对话框关闭且**没有执行服务端命令**。已加入成员仍保留原角色/成员身份，界面只保留旧的“已将 Lin Zhou 添加为成员。”成功文案，没有错误提示。该行为违反了 `UI-WS-016`、#460 验收标准和 #462 验收矩阵第 5 项的“成员/权限管理”要求，因此不能给出 PASS 或 PASS WITH EXCEPTIONS。详细复现与代码位置见 [验收矩阵](acceptance-matrix.md#5-macosios) 和 [失败日志](commands/68-failure-member-confirmation-noop.txt)。

其余可运行矩阵项均通过：Spec/Contract 治理、SCHEMA_VERSION=3 兼容、已填充数据库迁移与 fail-closed、服务端双层鉴权/角色矩阵/最后 Owner/活跃指派清理、旧客户端兼容、新客户端显式 Workspace 过滤、幂等重放/摘要冲突/版本冲突、能力目录/FFI/CLI/MCP/reverse/UI/platform 边界、macOS/iOS/Windows 构建与测试，以及交付证据迁移和 SHA-256 完整性。

本次 Acceptance **没有修改产品实现、Active Spec、协议合同或其他 Worktree**；唯一新增内容为 `docs/evidence/issue-462-workspace-acceptance/` 下的验收证据和报告。

## 交付 PR 与 CI 核验

仓库的实际 GitHub 归属为 `Nea541/Kshift`（原 `wyz541/Kshift` 重定向）。四个交付 PR 均已合并，且 merge commit 均为当前 `HEAD` 的祖先：

| 交付 Issue | PR | Merge commit | PR CI | 结论 |
| --- | --- | --- | --- | --- |
| #458 | [#463](https://github.com/Nea541/Kshift/pull/463) | `77e240498f4d3a4edd2f27b25af231d8f56f0f64` | 6 项检查全部 SUCCESS | 合入 main |
| #459 | [#464](https://github.com/Nea541/Kshift/pull/464) | `08aa98c3d9e55ff22011bd2fecac98b6adee4f93` | 7 项检查全部 SUCCESS | 合入 main |
| #461 | [#465](https://github.com/Nea541/Kshift/pull/465) | `99b01cd22cd41b71f97c023c102fe05fdabfc43d` | 8 项检查全部 SUCCESS | 合入 main |
| #460 | [#466](https://github.com/Nea541/Kshift/pull/466) | `f7f23603e2b0bc11442276ec86f56cc5bd87893d` | 6 项检查全部 SUCCESS | 合入 main；存在本报告阻断项 |

`main` push CI（sha `f7f23603e2b0bc11442276ec86f56cc5bd87893d`）的 4 个 workflow 均已完成并成功：Operations CI、R1 client FFI、Windows client、R1 service。原始检查结果见 [交付 PR/CI 日志](commands/20-delivery-pr-ci.txt) 和 [main push CI 日志](commands/24-main-push-ci.txt)。

## 验收矩阵摘要

完整逐项矩阵、命令证据和观察结果见 [acceptance-matrix.md](acceptance-matrix.md)。

| # | 矩阵项 | 结果 | 关键证据 |
| --- | --- | --- | --- |
| 1 | Spec/Contract、Governance/R0、关系审计、SCHEMA_VERSION=3 | PASS | `check_spec_governance.py`（8 specs/646 rules）、`check-r0.sh`、Issue 关系 11 subjects/0 errors/0 warnings、静态断言与 proto 增量扫描 |
| 2 | 迁移、默认个人 Workspace、团队 Workspace、无数据丢失、无 active 用户 fail closed | PASS | 独立 PostgreSQL 18 填充库迁移（[migration-row-counts.json](migration-row-counts.json)）、[migration-fail-closed.json](migration-fail-closed.json)、migration integration 7/7 |
| 3 | 隔离/权限、Owner/Admin/Member/Guest、最后 Owner、成员移除事务清理 | PASS | Workspace integration 4/4、Workspace 命令/角色/身份/幂等断言、GitHub 外层门与缓存失效代码/测试 |
| 4 | 旧客户端省略 `workspace_id`、新客户端严格过滤、幂等/摘要/版本冲突 | PASS | server/client TLS/CLI contract 测试与 `ErrorDetail` 断言 |
| 5 | macOS/iOS 真实 App、Switcher、创建/命名/颜色、成员/权限管理、Light/Dark/AX、Accessibility 3 | **FAIL** | 真实 App 交互截图与 AX 审计已完成；成员角色变更/移除确认后**未执行变更**（#460 / PR #466） |
| 6 | Windows 模型/切换/隔离/管理面测试、Windows CI 构建 | PASS | kshift-windows 52/52、gpui 47/47、clippy/fmt、xwin check、Windows CI success；真实 Windows 桌面/UIA 列为未运行 |
| 7 | 跨适配器/capability：catalog、FFI、CLI、MCP、reverse、UI mapping、boundaries、R0、spec governance | PASS | catalog 78/54、reverse 78/54/15/55/62/21、UI 79 mappings、platform 19 surfaces、CLI contract、MCP 14/14 |
| 8 | 文档/证据迁移、Before/After、真实命令、未覆盖边界、Issue/Worktree 审计 | PASS（记录未运行边界） | 交付证据 SHA-256 全部 OK；实际命令日志、截图、AX JSON、Issue 关系与 worktree 审计；未运行项见下 |

## 真实 App 与 Before/After 证据

### macOS Debug App（本验收重新运行）

- 默认入口：隔离 demo defaults 首次启动为 `个人空间`（个人 · 所有者），Workspace Switcher 位于 ProjectSwitcher 上方；外部 AX 树 `audit_passed=true`、`issue_count=0`、无重复 identifier。
- Workspace 菜单：个人空间置顶并带激活态；列出 `Client Review`（团队 · 成员）与 `Launch Team`（团队 · 所有者）；包含新建/管理入口。
- 切换隔离：切换到团队后，ProjectSwitcher 只显示当前团队项目 `Roadmap`、`Website Refresh`、`Archive`，`Launch Team` 上下文可见，个人项目 `Launch Room` 不出现；AX 文本匹配计数为 0。
- 管理面：Team Owner 管理打开原生 grouped Form，包含 General / Members / Permissions；真实输入完成了 Workspace 命名（`Launch Team QA`）和颜色（`#123456`），真实创建了新团队 `Release Ops QA`（颜色 `#00AABB`）并自动切换到空的 Workspace。
- 只读/个人限制：`Client Review` 作为团队 Member 显示 `workspace-readonly-banner`、`仅所有者/管理员可查看成员`，无可写成员控件；个人空间管理显示 `个人工作区不支持添加成员`，无添加/移除成员控件。
- **失败路径**：Owner 在 `Launch Team QA` 中实际添加候选成员 `Lin Zhou` 成功；随后实际尝试将 `Lin Zhou` 改为 Guest 并确认，以及实际尝试移除 `Lin Zhou` 并确认，两次确认对话框均关闭但成员仍为 `成员`，没有执行变更，仍显示旧成功文案。证据：[失败日志](commands/68-failure-member-confirmation-noop.txt)、[AX 状态](accessibility/ax-member-confirmation-noop.json)、[截图](screenshots/macos-member-confirmation-noop.png)。

静态 Light / Dark / Accessibility 3 截图由真实 Debug App 通过 `KSHIFT_CAPTURE_PNG` 直接生成，metrics 均记录 `model_loaded=true` 且 `screenshot_error=null`：

| Before（交付 #460 基线） | After（本验收真实 App） | 结果 |
| --- | --- | --- |
| [before-macos-light.png](../issue-460-workspace-swiftui/before-macos-light.png) | [macos-light.png](screenshots/macos-light.png) | 个人 Workspace Switcher 置顶、可读 |
| [before-macos-dark.png](../issue-460-workspace-swiftui/before-macos-dark.png) | [macos-dark.png](screenshots/macos-dark.png) | Dark Mode 语义可读 |
| [before-macos-accessibility3.png](../issue-460-workspace-swiftui/before-macos-accessibility3.png) | [macos-accessibility3.png](screenshots/macos-accessibility3.png) | Accessibility 3 下 Switcher 无裁切 |
| — | [macos-workspace-menu.png](screenshots/macos-workspace-menu.png) | 真实 Workspace 菜单 |
| — | [macos-team-workspace.png](screenshots/macos-team-workspace.png) | 切换到团队后的主窗口 |
| — | [macos-team-project-switcher.png](screenshots/macos-team-project-switcher.png) | 团队项目隔离 |
| — | [macos-team-management.png](screenshots/macos-team-management.png) | Team Owner 管理面 |
| — | [macos-team-management-updated.png](screenshots/macos-team-management-updated.png) | 真实命名/颜色更新 |
| — | [macos-create-workspace.png](screenshots/macos-create-workspace.png) | 新建团队 Workspace sheet |
| — | [macos-created-empty-workspace.png](screenshots/macos-created-empty-workspace.png) | 创建并切换到空的新团队 |
| — | [macos-readonly-management.png](screenshots/macos-readonly-management.png) | Member 只读管理面 |
| — | [macos-personal-management.png](screenshots/macos-personal-management.png) | 个人 Workspace 限制 |

### iOS / iPadOS Simulator（本验收重新运行）

- iPhone 18 Pro（iOS 27.0 Simulator）重新安装本验收构建的 `Kshift-iOS.app`，以隔离 demo defaults 启动并截图：Light、Dark、Accessibility 3（系统 `content_size=accessibility-extra-large`）。
- iPad Pro 11-inch (M5)（iPadOS 27.0 Simulator）以 regular 布局启动并截图：Sidebar 中 `Workspace Switcher → ProjectSwitcher` 顺序可见。
- `KshiftProjectTabsUITests` 重新执行 5 项，全部通过（项目启动器、创建项目、GitHub 导入、重新授权、过期恢复）。

截图：[ios-light.png](screenshots/ios-light.png)、[ios-dark.png](screenshots/ios-dark.png)、[ios-accessibility3.png](screenshots/ios-accessibility3.png)、[ipados-regular.png](screenshots/ipados-regular.png)。

## 实际命令与结果

全部原始输出位于 [commands/](commands/)，下面列出关键结果；每个日志均包含实际命令与退出码。

| 检查 | 命令 | 实际结果 |
| --- | --- | --- |
| Spec governance | `python3 scripts/check_spec_governance.py` | PASS：8 active specs，646 unique rule IDs/texts |
| Capability catalog | `python3 scripts/check_capability_catalog.py` | PASS：78 capabilities，54 RPCs |
| Reverse coverage | `python3 scripts/check_reverse_coverage.py` | PASS：78 capabilities，54 RPCs，15 command variants，55 client methods，62 FFI symbols，21 utilities |
| UI boundaries | `python3 scripts/check_ui_capability_boundaries.py` | PASS：2 platforms，79 mappings，15 exceptions |
| Platform boundaries | `./scripts/check-platform-boundaries.sh` | PASS：19 classified surfaces，4 adapter utilities，15 UI exceptions |
| R0 | `./scripts/check-r0.sh` | PASS：docs/JSON/spec/capability/UI/platform/reverse/release schema 检查通过，`R0 checks passed` |
| CLI contract | `bash scripts/test-cli-contract.sh` | PASS：`CLI contract checks passed` |
| Proto | `buf lint` / `buf format -d` | `buf lint` exit 0；`buf format -d` 报出 2 处 RPC 换行排版差异但退出 0（非功能合同失败，见日志） |
| Rust format | `./scripts/rust-toolchain.sh run cargo fmt --all -- --check` | PASS（exit 0） |
| Rust clippy | `./scripts/rust-toolchain.sh run cargo clippy --locked --workspace --all-targets --all-features -- -D warnings` | PASS（exit 0） |
| Rust full tests | `TEST_DATABASE_URL=postgres://wyz@127.0.0.1:5432/postgres ./scripts/rust-toolchain.sh run cargo test --locked --workspace --no-fail-fast` | PASS：47 suites，436 passed，0 failed，6 ignored |
| Server/Core/Client/FFI tests | 同上，`-p kshift-server -p kshift-core -p kshift-client -p kshift-ffi` | PASS：29 suites，261 passed，0 failed，5 ignored |
| Migration integration | `TEST_DATABASE_URL=... cargo test -p kshift-server --test migration_integration -- --nocapture` | PASS：7/7，包含 populated DB 回填、最早用户提升、无 active 用户 fail closed |
| Workspace integration | `TEST_DATABASE_URL=... cargo test -p kshift-server --test workspace_integration -- --nocapture` | PASS：4/4，覆盖默认个人空间、角色/候选/幂等、双层鉴权、最后 Owner/成员事务清理 |
| Independent populated migration | `commands/verify-populated-migration.sh` | PASS：行数/ID/revision/任务/审计/附件/GitHub binding 不丢失；4 个 active 用户各 1 个个人空间；2 个项目均进入 `默认工作区`；无孤儿 ProjectMember；无 active 用户时独立库回滚并退出 3 |
| MCP tests | `./scripts/rust-toolchain.sh run cargo test --locked -p kshift-mcp` | PASS：14 passed，0 failed，1 ignored |
| Swift tests | `CARGO_NET_OFFLINE=true make swift-test` | PASS：KshiftFFITests 5、KshiftCoreTests 256（13 skipped）、KshiftAdapterBoundaryTests 6、Swift Testing 7；0 failures |
| macOS build | `CARGO_NET_OFFLINE=true make mac-build` | PASS：`** BUILD SUCCEEDED **` |
| iOS build | `CARGO_NET_OFFLINE=true make ios-build` | PASS：`** BUILD SUCCEEDED **` |
| iOS UI regression | `xcodebuild ... test -only-testing:Kshift-iOS-PlannerUITests/KshiftProjectTabsUITests` | PASS：5 tests，0 failures |
| Windows library tests | `cargo test --locked -p kshift-windows` | PASS：52 passed，0 failed |
| Windows gpui tests | `cargo test --bin kshift-windows-gpui`（standalone gpui workspace） | PASS：47 passed，0 failed |
| Windows lint/format | `cargo fmt -p kshift-windows --check`、`cargo clippy -p kshift-windows --all-targets -- -D warnings`、gpui 对应命令 | PASS（exit 0） |
| Windows cross check | `cargo check --locked -p kshift-windows --target x86_64-pc-windows-msvc`；gpui `cargo xwin check --target x86_64-pc-windows-msvc --all-targets` | PASS（exit 0） |
| Delivery evidence integrity | 对 #458–#461 的 `SHA256SUMS` 运行 `shasum -a 256 -c` | PASS：所有清单条目 OK |
| Issue relations | `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 456 ... --pr 466` | PASS：11 subjects，0 errors，0 warnings |
| Worktree audit | `python3 scripts/audit_worktrees.py --repo . --expected-task-worktrees 17 --strict` | PASS（exit 0）：main clean；17 task worktrees；#462 为 active；#458–#461 仍登记在 worktree 审计中，等待 owner 清理流程 |
| PR capability evidence | `python3 scripts/check_pr_capability_evidence.py --body-file /tmp/issue-462-pr-body.md` | PASS：`PR capability evidence check passed.` |

> 诊断说明：`commands/62-macos-color-update.txt` 和 `commands/63-macos-color-update-retry.txt` 保留的是直接 `AXUIElementSetAttributeValue` 设置 SwiftUI 颜色输入框失败的过程日志（该 AX 元素的 value 被报告为 non-settable），不是最终验收结果。最终真实交互见 `commands/64-macos-name-color-final.txt`：使用原生 CUA 键盘输入将颜色改为 `#123456`，保存成功并重新读取到持久值，AX 审计通过。

## 未运行项与边界

未运行项如实记录，不计为通过：

| 未运行项 | 原因 | 影响 |
| --- | --- | --- |
| 物理 iOS/iPadOS 设备 VoiceOver | 本机只有 iOS Simulator 27.0，无物理设备 | 真机 VoiceOver 语音、手势、硬件布局与性能未验证；已运行 Simulator Light/Dark/Accessibility 3 截图、XCTest 与 macOS 外部 AX 审计 |
| 真实 Windows 桌面 UI（1280×800、150% 缩放）、Windows 截图 | 当前主机为 macOS，不能启动 Windows 桌面客户端 | 原生 Windows 视觉、DPI 缩放、字体/窗口 chrome 未人工验收；Windows CI、xwin check、kshift-windows 与 gpui 测试已通过 |
| 真实 Windows UIA/Narrator 树 | 锁定的 `gpui 0.2.2` 没有 AccessKit/Windows UIA 桥；应用只提供语义 `id/role/label/value` 清单和交互测试 | 不能声称 Windows 原生 UIA 树或 Narrator 验收通过；该实现限制已由 #461 记录，需要升级 gpui 或增加平台桥后补验 |
| 生产/真实 GitHub App、OAuth、TLS 服务器的 live soak | 验收环境无生产服务端、GitHub App 安装/用户授权凭据 | 真实 provider 权限交集、token 轮换/撤销、长时稳定性未验证；已运行本地 PostgreSQL 18、TLS/mock、fixture、CI 集成测试 |
| iOS 成员角色/移除确认的真实 UI 点击路径 | 本验收在 macOS 共享 SwiftUI 实现上完成了真实确认路径并发现阻断失败；iOS 单独确认路径未重复运行 | 共享 `WorkspaceManagementView` 的失败已足以判定 FAIL；修复后应同时补 macOS 与 iOS 真机/模拟器确认路径回归 |
| 完整运行中的 macOS 管理确认弹窗 NSAlert 自动点击（交付 #460 阶段） | #460 原证据只记录外部 AXPress 返回 `kAXErrorCannotComplete`；本验收用原生 CUA 实际完成了确认点击 | 本验收已验证确认按钮可被用户点击，并观察到无变更结果，因此将其记录为真实产品 FAIL，而非未运行 |

## 关系与 Worktree 审计

- Issue 关系审计：`#456 → #457 → (#458, #459, #460, #461) → #462`，11 个 subject，0 error / 0 warning。原始输出见 [commands/21-issue-relations-audit.txt](commands/21-issue-relations-audit.txt)。
- Worktree 基线：`origin/main` = `f7f23603e2b0bc11442276ec86f56cc5bd87893d`，主检出 `/Users/wyz/repo/Kshift` 为 clean `main`。本验收仅运行在 `/Users/wyz/repo/_worktrees/Kshift/issue-462-workspace-acceptance` / `issue/462-workspace-acceptance`。
- Worktree 审计按预期记录 17 个 task worktree；#458–#461 的原始分支 HEAD 因 squash merge 不是 `origin/main` 的 Git 祖先，仍被审计标记为 `manual-review`，属于 owner 证据迁移/清理流程，不在本验收中执行删除或清理。

## 证据清单

- [acceptance-matrix.md](acceptance-matrix.md)：逐项矩阵、失败复现和详细结果。
- [migration-row-counts.json](migration-row-counts.json)、[migration-fail-closed.json](migration-fail-closed.json)：独立填充库迁移结果。
- [commands/](commands/)：实际命令与退出码日志、CI 结果、Issue/Worktree 审计、失败日志和可复现迁移脚本。
- [screenshots/](screenshots/)：macOS 真实 Debug App、Workspace 菜单/管理/隔离/空态、iOS/iPadOS 截图与失败状态截图。
- [accessibility/](accessibility/)：外部 macOS AX 审计 JSON 与元素树转储。
- [metrics/](metrics/)：macOS 截图运行 metrics（`model_loaded=true`、无 screenshot error）。
- [SHA256SUMS](SHA256SUMS)：本证据目录所有文件的 SHA-256 清单。

## 运行身份

- Issue：[#462](https://github.com/Nea541/Kshift/issues/462)
- Parent Feature：[#457](https://github.com/Nea541/Kshift/issues/457)
- Decision：[#456](https://github.com/Nea541/Kshift/issues/456)
- Base：`origin/main` `f7f23603e2b0bc11442276ec86f56cc5bd87893d`
- Branch：`issue/462-workspace-acceptance`
- Worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-462-workspace-acceptance`
- 结论：**FAIL**
