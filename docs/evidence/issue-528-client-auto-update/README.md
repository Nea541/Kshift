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
  - Settings
  - macOS
  - iOS
  - HIG
  - Security
description: 记录 Kshift 应用级自动更新链路、安全安装边界，以及按 Apple 原生设置结构重做的全 Settings 界面与真实 App 验证证据。
---

# Issue #528 — Kshift 客户端自动检查更新、下载验证与安全安装

## 结论

PASS（最终实现、全量 Swift 测试、macOS / iOS Debug build、真实 App 四分类走查、5 组真实 AX 审计与 15 张视觉夹具均已通过；等待 PR 合并与 #529 Acceptance 终态验收）。

本次完成两类工作：

1. 自动更新链路：启动、回到前台和 50 分钟节流自检 Stable Release；后台下载并验证 size / SHA-256 / 平台签名；macOS `.zip` 更新执行身份、版本与代码签名校验，安全自安装带备份和启动失败回滚；iOS 只打开已批准分发入口。
2. Settings 全量返工：按用户最终验收意见，把原有单列大卡片设置页重构为 Apple 原生设置结构——macOS 使用 `NavigationSplitView` 分类侧栏 + `Form(.grouped)` 详情，compact 使用 `NavigationStack` 分类导航；固定分为 `排期`、`更新`、`辅助功能`、`关于` 四类，使用系统 `LabeledContent`、`Slider`、`Toggle`、`Picker` 和原生按钮，不再使用自定义彩色/玻璃卡片、大圆角底板或混排控件。

## 根因与设计

1. 原 `KshiftUpdateService` / `AppModel.checkForUpdates` 只能由 Settings 手动触发；状态挂在单个项目 Tab 的 `AppModel` 上，多个 Tab 会各自持有易失状态，应用启动和前台恢复没有自检。
2. 原 `AppKitPlatformCapabilities.installUpdate` 只验证并打开下载包；`.zip` 更新没有完成应用替换、版本/身份校验、失败回滚或重新启动。
3. 新增 `KshiftUpdateController` 和 `KshiftUpdatePreferences`，以应用级共享对象统一管理自动检查、节流、后台下载、状态转换、偏好持久化和安装；`WorkspaceModel` 与所有项目 Tab 的 `AppModel` 共享同一个 controller。
4. 原 Settings 为单列 `Form` + 自定义 `VStack` 分区：大块浅色底板、强调色图标标题、`.controlSize(.large)` 全量控件和宽松间距并存，缺少 macOS 设置应有的分类侧栏、紧凑行与统一对齐，视觉上仍像 Web 卡片。
5. 新 `KshiftSettingsCategory` 固定四类，每类提供稳定 `settings-category-*` 与 `settings-pane-*` identifier；macOS 使用 `.listStyle(.sidebar)` + `NavigationSplitView`，compact 使用 `NavigationStack` 列表进入同一详情页。
6. 排期页使用 `LabeledContent` + 原生 `Slider` / 分段 `Picker`；Slider 采用原生 large control size 与 24pt 布局高度，确保 AX 命中区域达到至少 `20×20pt`；显示密度使用单色系统分段控件。更新页使用原生开关、状态行、版本行和系统按钮；辅助功能页是单一外部 handoff 行；关于页是分组 `LabeledContent`。
7. 人员排期工具栏的布局设置 popover 复用同一 `ScheduleLayoutSettingsSection`，不再维护第二套大卡片样式。
8. `docs/specs/ui.md` 同步重写 `UI-SET-001`、`UI-PPL-022`、`QA-UI-031`，明确 native split-view / grouped Form、compact fallback、禁止自定义 chrome 与 20pt 命中区要求。

## 实现结果

- `Sources/KshiftUI/Updates/KshiftUpdateController.swift`
  - 应用级单一状态源，支持启动检查、前台补检、50 分钟周期、手动检查、后台下载/验证、安装与失败重试；关闭自动检查后取消自动循环和排队检查。
- `Sources/KshiftUI/Updates/KshiftUpdatePreferences.swift`
  - 持久化 `automaticallyChecksForUpdates` 与 `lastCheckedAt`。
- `Sources/KshiftPresentation/Updates/KshiftUpdateModels.swift`
  - 状态机、busy / notice 辅助属性、macOS `.zip` 资产优先、统一下载校验与中文化错误。
- `Sources/KshiftAppKitAdapter/AppKitPlatformCapabilities.swift`
  - `.zip` 解压、bundle identifier / version 校验、代码签名校验、可写安装位置自替换与失败回滚；Debug / DerivedData / 只读位置安全回退；保留 `.dmg` / `.pkg` 既有路径。
- `Sources/KshiftUI/Settings/KshiftAppSettingsView.swift`
  - `KshiftSettingsCategory`：`排期`、`更新`、`辅助功能`、`关于`。
  - macOS `NavigationSplitView` + `.listStyle(.sidebar)`；compact `NavigationStack`；两侧复用 `SettingsPage` 的 `Form { ... }.formStyle(.grouped)`。
  - `KshiftScheduleLayoutSettingsRows`：原生 `LabeledContent`、`Slider`、分段 `Picker`；`KshiftUpdateStatusRow` 使用统一状态行；全部交互控件具备稳定 AX identifier。
  - 更新状态完整覆盖 idle / checking / available / downloading / ready / installing / opened / installed / no-update / incompatible / failed；主要状态使用系统语义图标与中文文案，不只靠颜色。
- `Sources/KshiftUI/PeopleSchedule/PeopleScheduleView.swift`
  - 排期布局 popover 复用 `ScheduleLayoutSettingsSection` 的原生 Form 版本。
- `Sources/KshiftUI/AppModel.swift` / `WorkspaceModel.swift` / `RuntimeEnvironment.swift` / `KshiftRootView.swift`
  - 应用级 controller 注入 Workspace 与所有 Tab；启动/前台生命周期接入；旧 `AppModel` API 保留为共享 controller 的转发入口。
- `capabilities/ui-exceptions.v1.json`、`docs/platform-capabilities.md`
  - 更新 `ui.shared.app-update` 的 reason / verification 与平台系统分类，仍不承载业务状态。

## Before / After

| 场景 | Before | After |
| --- | --- | --- |
| 全 Settings 结构 | 单列大卡片、自定义 `VStack` 标题与 `.large` 混排控件；[旧版设置页](before/legacy-settings-idle-light.png) | macOS 原生分类侧栏 + grouped Form，四类固定、无自定义卡片；[真实 App 排期](after/settings-schedule-light.png) |
| 更新页 | 旧版单列卡片与手动检查；[旧版更新页](before/legacy-settings-ready-light.png) | 原生版本、自动更新、状态分组；[真实 App Ready](after/settings-update-ready-light.png) |
| 辅助功能 | 自定义按钮行内嵌在 Form 中 | 原生 handoff 行 + 系统辅助功能说明；[真实 App Light](after/settings-accessibility-light.png) |
| 关于 | 混在单列设置的尾部 | 独立 `关于` 分类，应用与当前项目分组；[真实 App Light](after/settings-about-light.png) |
| 主窗口入口 | 设置齿轮无状态提示 | 有可用更新时显示克制圆点，AX 标签为“设置，有可用更新”；[真实 App 主窗口](after/main-settings-badge-light.png) |

Before 保留旧 Settings 截图用于对照；After 均为最终 Debug App 真实截图或最终固定窗口视觉夹具。

## 真实 App 走查

使用最终 macOS Debug App、bundled `DemoKshiftClient` 和默认 Stable release manifest：

| 操作 | 实际结果 |
| --- | --- |
| 点击 Sidebar 设置齿轮 | 打开 720×600 原生 Sheet；左侧 `排期 / 更新 / 辅助功能 / 关于` 四项，详情为 grouped Form。 |
| 选择“排期” | 显示人员列宽度、日期列宽度、显示密度与“布局设置按项目保存。”；滑杆与分段控件使用系统 accent，选中项为 `紧凑`。 |
| 选择“更新” | 自动检查开启并显示上次检查时间；真实 Stable manifest 被识别后在后台验证 `0.2.0`，状态显示“版本 0.2.0 已下载并验证”，提供“安装并重新启动”。 |
| 选择“辅助功能” | 单一“打开系统辅助功能设置”原生行与外部跳转图标；说明文字作为 Form footer。 |
| 选择“关于” | 分组显示应用名、版本、Build、当前项目 `Launch Room` 与时区 `Asia/Shanghai`。 |
| 点击“完成” | Sheet 关闭，主窗口保留更新圆点；任务和项目数据未变化。 |

## AX 审计

由最终 Debug App 的外部 AX tree 捕获（`scripts/audit-macos-accessibility.swift`）：

| 场景 | 元素数 | 交互元素 | 结果 |
| --- | ---: | ---: | --- |
| Settings · 排期 Light | 339 | 50 | PASS — 0 issues / 0 duplicate IDs / 0 missing IDs |
| Settings · 更新 Ready Light | 347 | 47 | PASS — 0 issues / 0 duplicate IDs / 0 missing IDs |
| Settings · 辅助功能 Light | 330 | 46 | PASS — 0 issues / 0 duplicate IDs / 0 missing IDs |
| Settings · 关于 Light | 345 | 45 | PASS — 0 issues / 0 duplicate IDs / 0 missing IDs |
| Main Window + Update Badge Light | 306 | 44 | PASS — 0 issues / 0 duplicate IDs / 0 missing IDs |

审计文件：`ax/settings-schedule-light.json`、`ax/settings-update-ready-light.json`、`ax/settings-accessibility-light.json`、`ax/settings-about-light.json`、`ax/main-settings-badge-light.json`。

## 视觉夹具

`KshiftUpdateSettingsVisualTests` 在固定窗口下渲染最终 Settings；macOS fixtures 为 `780×620`，compact 分支为 `390×700`：

- [settings-macos-schedule-light.png](after/fixture/settings-macos-schedule-light.png)
- [settings-macos-schedule-dark.png](after/fixture/settings-macos-schedule-dark.png)
- [settings-macos-schedule-accessibility3.png](after/fixture/settings-macos-schedule-accessibility3.png)
- [settings-macos-update-idle-light.png](after/fixture/settings-macos-update-idle-light.png)
- [settings-macos-update-idle-dark.png](after/fixture/settings-macos-update-idle-dark.png)
- [settings-macos-update-idle-accessibility3.png](after/fixture/settings-macos-update-idle-accessibility3.png)
- [settings-macos-update-available-light.png](after/fixture/settings-macos-update-available-light.png)
- [settings-macos-update-downloading-light.png](after/fixture/settings-macos-update-downloading-light.png)
- [settings-macos-update-ready-light.png](after/fixture/settings-macos-update-ready-light.png)
- [settings-macos-update-failed-light.png](after/fixture/settings-macos-update-failed-light.png)
- [settings-macos-accessibility-light.png](after/fixture/settings-macos-accessibility-light.png)
- [settings-macos-about-light.png](after/fixture/settings-macos-about-light.png)
- [settings-compact-categories-light.png](after/fixture/settings-compact-categories-light.png)
- [settings-compact-schedule-light.png](after/fixture/settings-compact-schedule-light.png)
- [settings-compact-update-light.png](after/fixture/settings-compact-update-light.png)

## 实际验证结果

| 检查 | 实际结果 |
| --- | --- |
| `make swift-test`（sanitized KSHIFT env） | PASS — FFI 5；Core 311（16 skipped，0 failures）；Adapter 11（8 + 3）；Swift Testing 7 |
| `swift test --filter KshiftUpdateControllerTests` | PASS — 10 tests / 0 failures（含更新界面 native 结构与 20pt 命中区回归） |
| `swift test --filter KshiftAdapterBoundaryTests` | PASS — 11 tests / 0 failures（含新增更新安全用例） |
| `swift test --filter KshiftUpdateSettingsVisualTests`（fixture dir） | PASS — 1 test / 15 张 Settings 夹具 |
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
- 未在系统级别切换 Dark / Accessibility 3 对真实 App 全分类重复审计；Dark 与 Accessibility 3 由 `KshiftUpdateSettingsVisualTests` 渲染夹具覆盖，真实 App AX 审计覆盖最终 Light 的四分类与主窗口徽标。
- 已下载/ready 状态当前保存在进程内，不跨应用重启持久化；退出应用后下次启动会重新检查并按需下载，不保留旧更新缓存。

## 工作区状态

- Worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-528-client-auto-update`
- Branch：`issue/528-client-auto-update`
- Base：`origin/main@0cb23a1f`
- Parent Feature：#527
- Acceptance：#529
- 清理状态：保留 Worktree 与 branch，等待 PR 合并、Acceptance 验收与 `@wyz541` 清理批准。
