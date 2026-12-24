---
slug: /evidence/issue-568-arke-update-parity
title: Issue #568 — 对齐 Arke 的自动检测、后台下载与自动安装闭环
type: evidence
status: review
updated: "2026-12-24"
owner: "@wyz541"
keywords:
  - Auto Update
  - Arke
  - Quiet Update
  - Background Download
  - Restore
  - macOS
description: 记录 Issue #568 的根因、实现、单元与适配测试、真实隔离 App 自动更新走查、Settings Visual/AX 证据与验证命令结果。
---

# Issue #568 — 对齐 Arke 的自动检测、后台下载与自动安装闭环

## 结论

PASS（本地实现、单元/适配/视觉测试、macOS 与 iOS Debug build、R0 检查和真实隔离 `.app` 三轮验收均通过）。

本轮将客户端更新从“自动检查 + 后台下载后等待退出事件，且只恢复版本字符串”补齐为可观察、可恢复、无需手动点击安装的 Arke 式 quiet update 闭环：

1. 自动检查、自动下载与手动“检查更新”共用同一后台链路。
2. 下载使用 `URLSessionDownloadTask` 真流式进度与断点续传数据；失败按 1 分钟 / 10 分钟 / 1 小时退避，共 4 次尝试。
3. 下载校验完成后，把原始 manifest 与已验证载荷持久化到客户端更新目录。
4. macOS 在自然退出、最后一个可见窗口关闭并保持 60 秒空闲后自动替换；窗口重新打开会取消空闲安装，窗口打开期间绝不强制退出。
5. 异常退出后，下次启动直接从持久化载荷恢复 `ready` 并重新准备安装计划，不重复下载。
6. 设置页以原生线性进度条显示真实下载百分比；ready 状态明确表达退出/60 秒无窗口后自动安装。

## 根因

相对于 Koimsurai/Arke 的 `update.rs` / `update_quiet.rs` / `update_page.rs`，基线实现存在四处缺口：

1. **下载不是 Arke 式后台下载**：`KshiftUpdateService.downloadAndVerify` 一次性获取完整 `Data`，`KshiftUpdateState.downloading` 没有进度，主线程还存在校验/解压阻塞风险。
2. **下载完成不会自动安装**：AppKit 仅在 `NSApplication.willTerminateNotification` 启动 helper；用户只关闭最后一个窗口时应用仍驻留，更新不会安装。
3. **状态不可恢复**：偏好只保存 `pendingVersion`，没有 manifest、已验证载荷或 staged app；异常退出后重启会丢失已验证状态并重新下载。
4. **验收覆盖不足**：上一轮真实 App 走查需要打开设置并手动退出，没有验证“启动即自动检测/下载”“无手动点击自动安装”“异常退出后无重复下载恢复”三条 Arke 关键路径。

基线代码审计见 [before/code-audit.txt](before/code-audit.txt)。

## 实现结果

- `Sources/KshiftPresentation/Updates/KshiftUpdateModels.swift`
  - 新增 `KshiftUpdateDownloadProgress`（字节、总数、百分比、按 manifest 预期大小钳制）。
  - `KshiftUpdateState.downloading` 携带真实进度；`KshiftUpdateService` 增加可注入 `Download` 边界与 `restoreCandidate(manifestData:)`。
  - 自动与手动检查共用同一 candidate 解析、平台/架构/签名校验与下载验证逻辑。
- `Sources/KshiftAppKitAdapter/AppKitUpdateDownloader.swift`
  - 使用 `URLSessionDownloadTask` 流式下载、节流进度回调、HTTP 状态校验与持久化 resume data；恢复数据失败时自动回退到全新下载。
- `Sources/KshiftUI/Updates/KshiftUpdateStore.swift`
  - 在 `Application Support/Kshift/Updates` 以原子写入方式保存 `manifest.json` 与原始更新包，加载时重新校验版本、资产、大小与 SHA-256。
  - 取消、失败、关闭自动更新或 reset 时清理 Pending 与 Resume 内容。
- `Sources/KshiftUI/Updates/KshiftUpdateController.swift`
  - 下载后先持久化验证结果，再准备 quiet install；关闭自动更新会清理暂存并取消后台计划。
  - 启动/前台/开关开启/50 分钟节流继续自动检查；`pendingVersion` 存在时优先恢复；下载/校验/保存不阻塞主线程。
- `Sources/KshiftAppKitAdapter/AppKitPlatformCapabilities.swift`
  - 下载包解压、bundle 标识/版本与签名校验移到后台任务本体；主线程仅持有一个 `QuietInstallPlan`。
  - 新增窗口生命周期监听：最后可见窗口关闭后等待 60 秒空闲自动安装；窗口重新打开或应用重新激活时取消空闲安装；窗口打开时不会强制退出。
  - 自然退出与空闲安装启动 helper 时不额外拉起窗口；显式“立即重启安装”带 restart 参数启动新版本。
  - helper 保留旧 `.app` 备份、原子替换、失败回滚，且准备/自然退出/立即安装复用单一计划。
- `Sources/KshiftUI/Settings/KshiftAppSettingsView.swift` / `SettingsGearButton.swift`
  - 下载状态显示原生线性进度条与实际百分比；ready 文案说明退出及 60 秒无窗口后的自动安装行为；侧栏提示表达下载进度/自动安装状态。
- `Sources/KshiftUI/RuntimeEnvironment.swift` / `Apps/KshiftMacOS/KshiftMacOSApp.swift`
  - 生产路径接入流式下载；保留 `KSHIFT_UPDATE_STORE_ROOT` / `KSHIFT_UPDATE_IDLE_INSTALL_DELAY` 夹具覆盖，便于隔离 App 验收，不改变用户默认行为（60 秒）。

## 真实隔离 App 验收

使用当前 Debug 构建的隔离副本，修改为 `0.3.0 (300)` 并 ad-hoc 重签；本地 HTTP 服务提供 `0.3.1` manifest 与 zip；所有默认偏好与更新目录均指向独立临时路径，不修改 `~/Applications/Kshift.app` 或用户数据。三轮结果见 [commands/real-app-acceptance.json](commands/real-app-acceptance.json)：

| 场景 | 观测结果 |
| --- | --- |
| 启动自动更新 | 未点击任何按钮即请求 manifest 与 zip 各 1 次；窗口仍打开并等待 4.5 秒（大于夹具空闲阈值 3 秒）时版本保持 `0.3.0`，证明不会强制退出 |
| 关闭最后一个窗口后自动安装 | 关闭窗口后旧进程退出，helper 替换 `.app`；Info.plist 版本变为 `0.3.1`，fixture sentinel 为 `upstream-0.3.1` |
| 异常退出恢复 | `0.3.0` 下载并持久化后 `kill -9`；用同一 store/defaults 重启，manifest 与 zip 请求计数均保持 `1 → 1`，无重复下载；关闭窗口后自动安装为 `0.3.1` |
| 手动“检查更新”闭环 | 关闭启动自动检查后，通过 AX 打开 Settings → 更新 → 检查更新；真实下载期间 AX 观察到 `正在后台下载并验证 0.3.1… 3%`（`update-downloading-3%`），关闭设置与主窗口后自动下载/安装为 `0.3.1` |

## 视觉与 AX 证据

Before：[下载中仅显示不确定进度（无百分比）](before/settings-macos-update-downloading-before.png)、[原退出安装说明](before/settings-macos-update-scheduled-before.png)。

After：`KSHIFT_UPDATE_SETTINGS_VISUAL_DIR` 生成的 20 张原生设置夹具位于 [after/](after/)。重点截图：

- [下载进度：50% 线性进度条](after/settings-macos-update-downloading-light.png)
- [下载完成并安排自动安装（Light）](after/settings-macos-update-scheduled-light.png)
- [下载完成并安排自动安装（Dark）](after/settings-macos-update-scheduled-dark.png)
- [下载完成并安排自动安装（Accessibility 3）](after/settings-macos-update-scheduled-accessibility3.png)
- [已下载并验证](after/settings-macos-update-ready-light.png)
- [更新失败重试](after/settings-macos-update-failed-light.png)
- [Compact 更新页](after/settings-compact-update-light.png)

视觉测试保持原生 `NavigationSplitView` + `Form(.grouped)`，没有新增自定义卡片、玻璃底板或高饱和胶囊。测试结果见 [commands/visual-settings-tests.txt](commands/visual-settings-tests.txt)。

真实 App 外部 AX audit：[commands/settings-macos-update-ax.json](commands/settings-macos-update-ax.json)（`audit_passed: true`、0 issues、0 duplicate identifiers、10 个预期 identifier 全部存在）。

## 自动化验证

| 检查 | 实际结果 | 证据 |
| --- | --- | --- |
| `KshiftUpdateControllerTests` | 20 tests，0 failures；覆盖进度状态、重试、持久化恢复、取消/清理、手动检查自动下载、iOS handoff | [commands/swift-test.txt](commands/swift-test.txt) |
| `KshiftAdapterBoundaryTests` | 17 tests + 3 isolation tests，0 failures；覆盖后台 idle 自动安装、重开窗口取消、窗口打开不安装、自然退出不额外重启、立即安装重启、rollback、签名/DerivedData 门禁 | [commands/swift-test.txt](commands/swift-test.txt) |
| 完整 Swift tests | `KshiftCoreTests` 357 executed / 17 skipped / 0 failures；`KshiftAdapterBoundaryTests` 20 executed / 0 failures | [commands/swift-test.txt](commands/swift-test.txt) |
| `KshiftUpdateSettingsVisualTests` | 1 test，0 failures，20 screenshots | [commands/visual-settings-tests.txt](commands/visual-settings-tests.txt) |
| `./scripts/check-r0.sh` | `R0 checks passed` | [commands/check-r0.txt](commands/check-r0.txt) |
| `make mac-build` / `make ios-build` | 均 `BUILD SUCCEEDED` | [commands/build-summary.txt](commands/build-summary.txt) |

说明：首次完整 `make swift-test` 在本机继承到 `KSHIFT_ENDPOINT` 环境变量时执行了 live FFI 测试并因本地服务未启动失败；清除该外部环境变量后重新运行完整套件，357 个 Core 测试与 20 个 Adapter 测试全部通过。该外部环境问题与本次更新改动无关。

## 已知边界

- 空闲自动安装仅在 macOS 可自替换 `.zip` 构建启用；Debug、DerivedData、只读位置、`.dmg` / `.pkg` 继续回退到已签名安装程序或发布页，不伪造自动替换。
- 空闲自动安装阈值生产默认 60 秒；夹具通过环境变量覆盖为 2–3 秒仅用于自动化验收。
- 本轮未发布新版本，也未替换用户正在使用的 `~/Applications/Kshift.app`；验收使用 `/private/tmp/kshift-568-e2e-*` 隔离副本与本地 HTTP 服务。
