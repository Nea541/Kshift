---
slug: /evidence/issue-551-quiet-update
title: Issue #551 — Arke 对齐的静默更新、退出自动安装与恢复
type: evidence
status: review
updated: "2026-12-23"
owner: "@wyz541"
keywords:
  - Quiet Update
  - Auto Update
  - Update Installation
  - Settings
  - macOS
  - HIG
description: 记录 Kshift 自动检测、后台下载重试、退出自动安装、待安装版本恢复、Settings 状态和隔离 App 真实更新走查证据。
---

# Issue #551 — Arke 对齐的静默更新、退出自动安装与恢复

## 结论

PASS（Controller、AppKit/UIKit 边界、Settings 视觉夹具、隔离 `.app` 真实更新走查、AX audit、macOS/iOS Debug build 和治理检查均通过；等待 PR 合并与 #527 / #529 终态验收）。

本次把 Kshift 更新链路从“自动检查 + 后台下载，但仍需用户手动点击安装”推进到 Arke 式静默更新：

1. 启动、回到前台、重新打开自动更新开关以及 50 分钟节流后自动检查 Stable Release。
2. 自动更新开启时，发现新版本立即在后台下载并校验；失败按 1 分钟 / 10 分钟 / 1 小时退避重试，共 4 次尝试。
3. 下载验证后在 macOS 准备单一 quiet install 计划，Settings 原地显示“退出 Kshift 后将自动安装”，同时提供“立即重启安装”。
4. 用户自然退出时，由 `NSApplication.willTerminateNotification` 启动等待当前 PID 的 helper；helper 保留旧 `.app` 备份、替换、重启，失败回滚。
5. 关闭自动更新、发现更新被撤下/不兼容、重试耗尽、取消或 reset 时，取消计划并清理暂存内容。
6. 待安装版本写入本地偏好；异常退出后下次启动会跳过 50 分钟节流重新检查并恢复准备；新版本已生效时自动清理旧待安装记录。
7. iOS 保持 App Store / TestFlight 页面 handoff，不在客户端内下载或替换二进制。

## 根因与设计

1. #528 的 `.ready` 只保存进程内下载数据和 self-install 脚本，不会在自然退出时应用；退出后状态丢失。
2. 原自动下载失败直接进入 `.failed`，没有后台重试；手动 Check Update 且自动更新开启时也不会沿用自动重试策略。
3. 原平台能力只有同步“立即安装”入口，没有“准备 quiet install / 取消”边界，Controller 无法表达“已安排退出安装”或安全回退原因。
4. 原 Settings 所有 macOS `.ready` 都显示同一句“重新启动即可安装”和“安装并重新启动”，无法区分已安排退出安装与 Debug/DerivedData/.dmg/.pkg 的手动路径。
5. 本次在 `KshiftPlatformCapabilities` 增加 `prepareAutomaticInstall` 与 `cancelAutomaticInstall`，用 `.scheduled` 表示更新已铺陈但尚未替换运行中的应用；AppKit 持有唯一 `QuietInstallPlan`，避免重复 helper。
6. 平台仍执行既有安全边界：签名状态、SHA-256、解压后的 bundle identifier / version / code signature、`.zip` 资产、可写 `.app` 位置、非 DerivedData / `.build` / `Kshift Dev`。不满足时保留已验证更新并提供手动更新入口和原因。

## 实现结果

- `Sources/KshiftUI/Updates/KshiftUpdateController.swift`
  - 自动检查循环、立即检查、自动下载与可注入退避重试；关闭开关会取消循环、前台任务和后台计划。
  - `automaticInstallScheduled` / `automaticInstallUnavailableReason` 驱动 Settings 状态。
  - `pendingUpdateVersion` 在计划完成后持久化，重启恢复检查时优先于 50 分钟节流；已验证 `.ready` 不会因前台切换重复请求网络。
  - 立即安装复用已有计划；helper 失败报告 `.failed`，不会假装安装成功。
- `Sources/KshiftUI/Updates/KshiftUpdatePreferences.swift`
  - 新增 `kshift.update.pendingVersion` 本地持久化；不修改 `kshift.v1`、数据库或 Workspace 数据。
- `Sources/KshiftPresentation/Platform/KshiftPlatformCapabilities.swift`
  - 新增 `.scheduled`、quiet install 准备/取消接口与平台默认回退。
- `Sources/KshiftAppKitAdapter/AppKitPlatformCapabilities.swift`
  - 单例计划暂存解压后的 `.app`、注册 `willTerminateNotification`、取消时移除 observer 并清理临时目录。
  - 自然退出只启动一个等待 PID 的 helper；立即安装复用同一计划，不重复启动；helper 启动失败向 Controller 返回 rejected。
  - 保留旧 `.app` 备份、成功清理、替换或启动失败回滚脚本；继续拒绝 `.dmg` / `.pkg` 的退出自动替换。
- `Sources/KshiftUI/Settings/KshiftAppSettingsView.swift`
  - macOS 开关改为原生“自动更新”，footer 说明后台下载与退出自动安装。
  - `.ready` 区分“退出后自动安装”“当前构建需手动更新”“iOS handoff”，按钮分别为“立即重启安装”“继续更新”“前往更新”或既有手动安装。
  - 新增稳定 `update-ready-description` identifier；保持 `Form(.grouped)`、原生 Toggle/Button 和系统分组，无自定义材质或玻璃 chrome。
- `Sources/KshiftUI/Settings/SettingsGearButton.swift`
  - ready 且已安排退出安装时，VoiceOver/Tooltip 为“设置，更新将在退出后安装”。

## Settings 视觉对照

| 场景 | Before（#528） | After（#551） |
| --- | --- | --- |
| macOS 自动更新 ready | [下载并验证后仍要求手动重启](../issue-528-client-auto-update/after/settings-update-ready-light.png) | [Light：退出 Kshift 后自动安装 + 立即重启安装](after/settings-macos-update-scheduled-light.png) |
| Dark | #528 只有通用 ready 文案 | [Dark：原生系统层级与克制绿色状态图标](after/settings-macos-update-scheduled-dark.png) |
| Accessibility 3 | #528 ready 无自动退出语义 | [Accessibility 3：无裁切、无垂直折行](after/settings-macos-update-scheduled-accessibility3.png) |
| Debug/DerivedData/.dmg/.pkg 安全回退 | 无专门原因说明 | [手动更新原因与“继续更新”入口](after/settings-macos-update-unavailable-light.png) |
| 真实 App 验收 | 此前只能走 DerivedData 回退 | [真实隔离 App：版本 0.2.0 已下载并安排退出安装](after/real-app-scheduled.png) |

## 真实隔离 `.app` 更新走查

使用 Debug 构建副本，不修改 `/Applications` 或用户数据：

1. 复制当前构建为 `/private/tmp/kshift-quiet-acceptance-1797997827-96158/Applications/Kshift.app`，修改为 `0.1.0 (1)`、DisplayName `Kshift` 并 ad-hoc 重新签名。
2. 创建 `0.2.0 (2)` 更新 `.app`（含 `updated-v2` sentinel），打包为 `Kshift.zip`；本地 HTTP 提供 promoted Stable manifest，SHA-256 `e28032d3b635669cf7dea51b4080259f7d76e2a524c9f7a3c4c52440729da306`，大小 `25,412,529` bytes。
3. 以 `KSHIFT_AUTO_UPDATE_CHECK=1`、Demo 客户端与隔离 defaults suite 启动；未点击 Check Update，App 自动拉取 manifest 与 ZIP，解压验证到 `KshiftUpdate-29AE…/Extracted/Kshift.app`（0.2.0），`codesign --verify --deep --strict` 通过。
4. 真实 AX driver 打开 Settings 更新页，确认 `update-ready`、`update-ready-description`、退出自动安装文案和“立即重启安装”按钮；`audit-macos-accessibility.swift` 结果 `audit_passed=true`、`issue_count=0`、342 个元素、无缺失或重复 identifier。
5. 发送 AppleEvent `quit` 模拟用户自然退出。旧 PID `96243` 退出；helper 替换应用并启动新 PID `97424`；应用版本从 `0.1.0` 变为 `0.2.0`，sentinel 为 `updated-v2`，暂存目录已被 helper 清理，新 `.app` 签名验证通过。
6. 结束后自然退出更新后的验收 App，未留下运行中的验收进程。

机器可读结果：[real-app-acceptance.json](commands/real-app-acceptance.json)。夹具 manifest、服务器日志、driver 与 AX 结果分别见 [real-app-manifest.json](commands/real-app-manifest.json)、[real-app-server.txt](commands/real-app-server.txt)、[real-app-settings-driver.json](commands/real-app-settings-driver.json)、[settings-update-scheduled-light.json](ax/settings-update-scheduled-light.json)。

## 验证命令

| 命令 | 结果 |
| --- | --- |
| `swift test --filter 'KshiftUpdateControllerTests|KshiftAdapterBoundaryTests|KshiftUpdateSettingsVisualTests'` 对应分组 | PASS — Controller 17；Adapter 13 + Platform 3；Settings visual 1 / 21 张设置夹具 |
| `env -u KSHIFT_ENDPOINT -u KSHIFT_CA_PATH -u KSHIFT_TOKEN swift test` | PASS — FFI 5；Core 353（17 skipped，0 failures）；Adapter 16；Swift Testing 7 |
| `KSHIFT_UPDATE_SETTINGS_VISUAL_DIR=… swift test --filter KshiftUpdateSettingsVisualTests` | PASS — 1 test / 0 failures；包含 scheduled Light/Dark/Accessibility 3 与 unavailable 状态 |
| `KSHIFT_CARGO_OFFLINE=1 make mac-build` | PASS — `BUILD SUCCEEDED` |
| `KSHIFT_CARGO_OFFLINE=1 make ios-build` | PASS — `BUILD SUCCEEDED` |
| 隔离 `.app` 自动检查 → 下载 → 准备 → 自然退出 → 0.2.0 重启 | PASS — 见上方机器可读结果 |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| `python3 scripts/check_spec_governance.py` | PASS — 8 Active Specs / 741 rules |
| `python3 scripts/check_docs.py` | PASS — 280 Markdown / 18 JSON / 277 unique slugs |
| `python3 scripts/check_capability_catalog.py` | PASS — 78 capabilities / 54 RPCs |
| `python3 scripts/check_ui_capability_boundaries.py` | PASS — 2 platforms / 81 mappings / 15 exceptions |
| `python3 scripts/check_reverse_coverage.py` | PASS — 78 capabilities / 54 RPCs / 62 FFI symbols |
| `./scripts/test-cli-contract.sh` | PASS — `CLI contract checks passed` |
| `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 551` | PASS — 1 subject / 0 errors / 0 warnings |
| `git diff --check` | PASS |

逐项日志见 [commands/](commands/)。

## 未覆盖与边界

- iOS 仅完成 Simulator Debug build、Controller 不下载 iOS 二进制且只 handoff 的测试；未在物理设备走真实 App Store / TestFlight 安装。
- 本机自动更新走查使用 ad-hoc 隔离 `.app` 和本地 promoted Stable manifest；未修改真实 `/Applications/Kshift.app`，也未执行真实生产发布升级。
- 系统关机/电源关闭不在本轮独立自动化范围；自然退出与重启通知路径已实机走查，底层替换脚本的成功、失败回滚由 `KshiftAdapterBoundaryTests` 覆盖。
- 真实进程的“替换后启动失败”无法在不注入假 launcher 的情况下破坏测试环境；已通过 `selfInstallScript` + `/usr/bin/false` 回滚测试和 helper launch failure 测试覆盖。
- Debug / DerivedData / `.dmg` / `.pkg` 的安全回退由 Controller 与 AppKit 边界测试覆盖；真实走查针对可自替换 `.zip` 的成功路径。
- Arke 的 Windows 停用更新、驻留后台无窗口安装、系统关机枪口和计量网络策略不在 Kshift 本次平台范围；Kshift 以 macOS `willTerminate` 自然退出安装对齐核心体验。

## 工作区状态

- Worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-551-quiet-update`
- Branch：`issue/551-quiet-update`
- Base：`origin/main@84a77e33`
- Parent Feature：#527
- 清理状态：保留 Worktree 与 branch，等待 PR、CI、合并与 #529 终态验收；未删除任何 Worktree 或 branch。
