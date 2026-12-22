---
slug: /evidence/issue-528-client-auto-update
title: Issue #528 — Kshift 客户端自动检查更新、下载验证与安全安装
type: evidence
status: review
updated: "2026-12-22"
owner: "@wyz541"
keywords:
  - Auto Update
  - Release Manifest
  - macOS
  - iOS
  - HIG
  - Security
description: 记录 Kshift 应用级自动更新控制器、启动/周期自检、后台下载验证、macOS 安全替换回滚、iOS 分发 handoff 与 Settings 原生更新界面的测试和真实 App 证据。
---

# Issue #528 — Kshift 客户端自动检查更新、下载验证与安全安装

## 结论

PASS（实现、完整 Swift 测试、macOS / iOS Debug build、真实 App fixture 走查、视觉夹具与 AX 审计均已通过；等待 PR 合并与 #529 Acceptance 终态验收）。

本次把原有“在 Settings 手动点击 Check for Updates”的局部实现升级为应用级自动更新链路，参考 [Arke 的更新实现](https://github.com/Koimsurai/Arke) 的关键原则：

- 启动、回到前台和 50 分钟节流自检 Stable Release；用户可在 Settings 关闭自动检查。
- 发现更新后后台下载并验证 size、SHA-256、平台签名/代码签名，准备完成后不打断当前工作，等待用户确认安装/重启。
- macOS 对 `.zip` 更新包解压 `.app`，验证 bundle identifier、版本与代码签名；只在可写且非 DerivedData/Debug 的已安装 `.app` 上执行自替换，带旧版本备份与启动失败回滚；否则回退到签名安装器或发布页。
- iOS 遵守 Apple 分发边界，只打开已批准的更新分发 URL，不在客户端内下载或安装二进制。
- Settings 使用原生 grouped Form，显示当前版本/Build、自动检查开关、上次检查时间、available / downloading / ready / failed / incompatible 等状态与发布说明入口；侧边栏设置入口在可用更新时显示克制圆点提示。

## 根因与设计

1. 原 `KshiftUpdateService` / `AppModel.checkForUpdates` 只能由 Settings 手动触发；状态挂在单个项目 Tab 的 `AppModel` 上，多个 Tab 会各自持有易失状态，应用启动和前台恢复没有自检。
2. 原 `AppKitPlatformCapabilities.installUpdate` 只验证并打开下载包；`.zip` 更新没有完成应用替换、版本/身份校验、失败回滚或重新启动。
3. 新增 `KshiftUpdateController` 和 `KshiftUpdatePreferences`，以应用级共享对象统一管理自动检查、节流、后台下载、状态转换、偏好持久化与安装；`WorkspaceModel` 与所有项目 Tab 的 `AppModel` 共享同一个 controller。
4. 新增 `KshiftUpdateState.downloading` / `.ready` / `.opened` / `.installed` 与 `KshiftUpdateService` 的 macOS `.zip` 优先选择、可复用的下载数据校验。
5. `AppKitPlatformCapabilities` 增加安全自安装：解压、应用身份/版本校验、代码签名校验、仅在可写已安装 `.app` 上执行；使用位置参数 shell helper 等待当前进程退出，备份旧 `.app`，复制新版本并启动；失败时恢复旧 `.app`。
6. 更新 `docs/specs/release.md`（`REL-015`、`REL-016`、`REL-017`）与 `docs/specs/ui.md`（`UI-SET-001`、`QA-UI-031`），并更新平台能力分类说明与 `ui.shared.app-update` exception。

## 实现结果

- `Sources/KshiftUI/Updates/KshiftUpdateController.swift`
  - `@MainActor ObservableObject`，应用级单一状态源，支持启动检查、前台补检、50 分钟周期、手动检查、后台下载/验证、安装与失败重试。
  - 关闭自动检查后取消自动循环和排队的自动检查；手动检查仍可用。
  - 自动检查发现 macOS 更新后下载并验证到 `.ready`；iOS 不下载二进制，只在用户确认后打开分发 URL。
- `Sources/KshiftUI/Updates/KshiftUpdatePreferences.swift`
  - 持久化 `automaticallyChecksForUpdates` 与 `lastCheckedAt`。
- `Sources/KshiftPresentation/Updates/KshiftUpdateModels.swift`
  - 增加状态机状态、busy/notice 辅助属性；macOS 应用资产优先选择 `.zip`；提供统一 `verifyDownloadedData`；用户可见错误与不兼容原因中文化。
- `Sources/KshiftAppKitAdapter/AppKitPlatformCapabilities.swift`
  - `.zip` 更新解压、bundle identifier/version 校验、代码签名校验；可写安装位置的自替换 + 备份/回滚；Debug/DerivedData/只读位置回退到发布页或签名安装程序；保留 `.dmg` / `.pkg` 既有路径。
- `Sources/KshiftUI/Settings/KshiftAppSettingsView.swift` + `SettingsGearButton.swift`
  - 原生 grouped `Form`；`自动检查更新` 开关；状态、版本、Build、上次检查、发布说明、下载/安装/重试动作；可用更新时设置齿轮显示克制圆点。
- `Sources/KshiftUI/AppModel.swift` / `WorkspaceModel.swift` / `RuntimeEnvironment.swift` / `KshiftRootView.swift`
  - 应用级 controller 注入 Workspace 与所有 Tab；启动/前台生命周期接入；旧 `AppModel` API 保留为共享 controller 的转发入口。
- `capabilities/ui-exceptions.v1.json`、`docs/platform-capabilities.md`
  - 更新 `ui.shared.app-update` 的 reason/verification 与平台系统分类，仍不承载业务状态。

## Before / After

Before 证据来自仓库已有 Stable `v0.2.0` 手动检查截图 [`docs/evidence/v0.2.0-release/macos-update-check-0.2.0.png`](../v0.2.0-release/macos-update-check-0.2.0.png)，展示旧版英文手动 `Check for Updates`，没有自动检查、上次检查或后台下载/准备状态。

| 场景 | Before | After |
| --- | --- | --- |
| Settings 更新区 | 手动检查、英文状态、无自动开关；[Before](before/manual-only-update-settings.png) | 原生 grouped Form、中文状态、自动检查开关、上次检查与 ready 安装动作；[真实 App Ready](after/settings-update-ready-light.png) |
| 主窗口入口 | 齿轮无更新提示 | 设置齿轮显示克制蓝点且 AX 标签变为“设置，有可用更新”；[真实 App 主窗口](after/main-settings-badge-light.png) |
| 安装/回退结果 | 安装器打开后状态较粗 | 区分“已就绪并重启”和“已打开安装程序或更新页面”；[真实 App Opened](after/settings-update-opened-light.png) |

## 真实 App 走查

使用最终 macOS Debug App + bundled `DemoKshiftClient` + 本地 HTTP fixture（`KSHIFT_UPDATE_MANIFEST_URL=http://127.0.0.1:8765/release-manifest.json`，`KSHIFT_APP_VERSION=1.0.0`，fixture 发布 `1.1.0` promoted Stable）：

| 操作 | 实际结果 |
| --- | --- |
| 启动应用 | `KshiftRootView` 调用 `updateController.activateAutomaticChecks()`；本地 fixture 收到 `GET /release-manifest.json`，随后后台下载并验证 `v1.1.0` zip，Settings 齿轮 AX 标签为“设置，有可用更新”。 |
| 打开 Settings | 原生 grouped Form 显示当前版本 `1.0.0`、Build `100`、自动检查开关开启、上次检查时间、`版本 1.1.0 已下载并验证` 与 `安装并重新启动`。 |
| 点击“安装并重新启动” | 出现原生 confirmation dialog；确认后 macOS 检测当前运行位置为 DerivedData/Debug，不替换当前 `.app`，打开 `http://127.0.0.1:8765/tag/v1.1.0/` 发布页（fixture 返回 HTTP 200）。 |
| 安装/回退后 | 当前 Debug App 仍在运行且未被替换；Settings 显示 `已打开安装程序或更新页面`，并保留“检查更新”入口。 |
| fixture 失败路径 | 视觉夹具覆盖 `available`、`downloading`、`ready`、`failed`；自动化测试覆盖无效 manifest、离线、size/SHA-256 不匹配、签名/身份不匹配和重试。 |

## AX 审计

由最终 Debug App 的外部 AX tree 捕获（`scripts/audit-macos-accessibility.swift`）：

| 场景 | 元素数 | 交互元素 | 结果 |
| --- | ---: | ---: | --- |
| Settings Ready Light | 366 | 57 | PASS — 0 issues / 0 duplicate IDs / 0 missing IDs |
| Settings Opened Light | 364 | 57 | PASS — 0 issues / 0 duplicate IDs / 0 missing IDs |
| Main Window + Update Badge Light | 304 | 44 | PASS — 0 issues / 0 duplicate IDs / 0 missing IDs |

审计文件：`ax/settings-update-ready-light.json`、`ax/settings-update-opened-light.json`、`ax/main-settings-badge-light.json`。

## 视觉夹具

`KshiftUpdateSettingsVisualTests` 在固定窗口下渲染最终 Settings 更新区，覆盖可用、下载中、就绪、失败、Light / Dark / Accessibility 3：

- [settings-update-idle-light.png](after/fixture/settings-update-idle-light.png)
- [settings-update-idle-dark.png](after/fixture/settings-update-idle-dark.png)
- [settings-update-idle-accessibility3.png](after/fixture/settings-update-idle-accessibility3.png)
- [settings-update-available-light.png](after/fixture/settings-update-available-light.png)
- [settings-update-downloading-light.png](after/fixture/settings-update-downloading-light.png)
- [settings-update-ready-light.png](after/fixture/settings-update-ready-light.png)
- [settings-update-failed-light.png](after/fixture/settings-update-failed-light.png)

## 实际验证结果

| 检查 | 实际结果 |
| --- | --- |
| `make swift-test`（sanitized KSHIFT env） | PASS — FFI 5；Core 311（16 skipped，0 failures）；Adapter 11（8 + 3）；Swift Testing 7 |
| `swift test --filter 'KshiftUpdateTests|KshiftUpdateControllerTests'` | PASS — 24 tests / 0 failures |
| `swift test --filter KshiftAdapterBoundaryTests` | PASS — 11 tests / 0 failures（含 5 个新增更新安全用例） |
| `swift test --filter KshiftUpdateSettingsVisualTests`（fixture dir） | PASS — 1 test / 7 张状态与主题夹具 |
| `KSHIFT_CARGO_OFFLINE=1 make mac-build` | PASS — `BUILD SUCCEEDED` |
| `KSHIFT_CARGO_OFFLINE=1 make ios-build` | PASS — `BUILD SUCCEEDED` |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| `python3 scripts/check_spec_governance.py` | PASS — 8 Active Specs / 712 rules |
| `python3 scripts/check_docs.py` | PASS — 271 Markdown / 18 JSON / 268 unique slugs（README 更新后复跑） |
| `python3 scripts/check_capability_catalog.py` | PASS — 78 capabilities / 54 RPCs |
| `python3 scripts/check_ui_capability_boundaries.py` | PASS — 2 platforms / 81 mappings / 15 exceptions |
| `python3 scripts/check_reverse_coverage.py` | PASS — 78 capabilities / 54 RPCs |
| `./scripts/test-cli-contract.sh` | PASS — `CLI contract checks passed` |
| `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 527 --issue 528 --issue 529` | PASS — 3 subjects / 0 errors / 0 warnings |
| `git diff --check` | PASS |

逐项命令日志见 [commands/verification-summary.txt](commands/verification-summary.txt)、[commands/swift-test.txt](commands/swift-test.txt)、[commands/update-controller-tests.txt](commands/update-controller-tests.txt)、[commands/adapter-boundary-tests.txt](commands/adapter-boundary-tests.txt)、[commands/settings-visual-tests.txt](commands/settings-visual-tests.txt)、[commands/macos-build.txt](commands/macos-build.txt)、[commands/ios-build.txt](commands/ios-build.txt)。

## 未覆盖与边界

- 未在真实 `/Applications/Kshift.app` 上执行“替换安装包并真实重新启动”：当前验收 App 位于 DerivedData，按安全策略必须走回退路径；自替换脚本的备份/替换/清理与失败恢复已用隔离临时 `.app` 和假 PID 的单测验证。真实安装版发布后仍需在可写安装位置做一次实际自更新验收。
- 未在 iOS 物理设备执行 App Store / TestFlight 真实 handoff；iOS Simulator Debug build 通过，controller 测试验证 iOS 不下载二进制且只调用平台 handoff。
- 真实 PostgreSQL + FFI live 集成未在本轮单独运行；完整 `make swift-test` 中 live 用例按环境跳过。
- Windows 更新器不在本 Issue 范围；沿用 `REL-011`/平台 manifest 的 `not_applicable` 边界。
- 参考 Arke 的周期性后台检查、后台下载、签名校验、准备就绪与启动失败回滚均已吸收；Kshift 继续使用现有 Release manifest + SHA-256 + macOS 代码签名信任模型，未引入 Arke 的 Windows 专用代理路由与独立 minisign 密钥体系。
- 未在系统级别切换 Light/Dark/Accessibility 3 外观实机审计全部状态；Dark 与 Accessibility 3 由 `KshiftUpdateSettingsVisualTests` 渲染夹具覆盖，真实 App AX 审计覆盖最终 Light Ready / Opened 与主窗口徽标。
- 已下载/ready 状态当前保存在进程内，不跨应用重启持久化；退出应用后下次启动会重新检查并按需下载，不保留旧更新缓存。

## 工作区状态

- Worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-528-client-auto-update`
- Branch：`issue/528-client-auto-update`
- Base：`origin/main@0cb23a1f`
- Parent Feature：#527
- Acceptance：#529
- 清理状态：保留 Worktree 与 branch，等待 PR 合并、Acceptance 验收与 `@wyz541` 清理批准。
