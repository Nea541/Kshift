---
slug: /evidence/v0.8.0-release
title: Kshift v0.8.0 Stable runtime evidence
type: report
status: review
updated: "2026-12-29"
owner: "@Nea541"
keywords:
  - v0.8.0
  - Stable
  - release
  - runtime evidence
  - macOS
  - PostgreSQL
  - Liquid Glass
  - Mobile Shell
description: Records Kshift v0.8.0 server and macOS runtime gates, same-Draft promotion, published assets and official local app replacement.
---

# Kshift v0.8.0 Stable runtime evidence

Issue: [#653](https://github.com/Nea541/Kshift/issues/653)

Release: [v0.8.0](https://github.com/Nea541/Kshift/releases/tag/v0.8.0)

## 结论

`v0.8.0` Stable 已成功发布，并已用官方 macOS Release 资产替换本机 `/Users/wyz/Applications/Kshift.app`。本版本将容器驱动的自适应移动视口、独立 iOS 移动壳层、Liquid Glass 导航、移动任务编辑键盘工具栏与 release 构建性能优化带入 Stable。

Source commit：`a5399b23171c298526663a4c220267bc868d0c73`

## Release publication

| Stage | Run / result |
| --- | --- |
| Stable candidate | [52504427697](https://github.com/Nea541/Kshift/actions/runs/52504427697): PASS（attempt 2；source / server / macOS；iOS skipped） |
| Prepare Draft | [52507267029](https://github.com/Nea541/Kshift/actions/runs/52507267029): PASS |
| Verify Draft | [52507705761](https://github.com/Nea541/Kshift/actions/runs/52507705761): PASS |
| Promote same Draft | [52507988700](https://github.com/Nea541/Kshift/actions/runs/52507988700): PASS |
| GitHub Release | `v0.8.0`: non-draft，`prerelease=false`，`immutable=true`，Latest，published `2026-12-29T11:13:49Z` |
| Latest manifest | `release_status=promoted`，`version=0.8.0`，`channel=stable` |
| Promotion approval | `Nea541`，`2026-12-29T11:13:44Z`，Promote run `52507988700` |
| Verified Draft inventory | `verified-draft-attachments-1`，SHA-256 `ceab2024c3bfeb5e62cfd1905a378767ba44c6a834b593af5e90b4e7a7a3e364` |
| Verified Draft manifest SHA-256 | `1256bc5f1a673cf5a7056d182e807f104268ca9cbca84b9c14cd53b32f8a2252` |
| Promoted manifest SHA-256 | `bf9ade1a4c1a03f32505787f690a6dc726e90249745c998d2723a6bd8ca4e272` |
| Release evidence SHA-256 | `a72c2b6e1539991755c76a9b4c9266395943cb89cb674cbd986687686809d3c0` |
| Published SHA256SUMS SHA-256 | `b6336daeac92aeea3aa9bc2ec91aac3dfa79c46996b3519c63e5d60bb8e71017` |

候选 run 首次执行的 macOS packaging 步骤在 build/sign 完成后退出 1；同一 source commit 的 attempt 2 成功。服务端与 source 在 attempt 1 已成功。完整记录见 [`release-runs.txt`](./commands/release-runs.txt)。

完整已发布附件清单见 [`published-SHA256SUMS`](./published-SHA256SUMS)、[`official-assets-verification.txt`](./commands/official-assets-verification.txt)、[`release-manifest.json`](./release-manifest.json) 与 [`release-evidence.json`](./release-evidence.json)。

## Published manifest assets

| Asset | SHA-256 |
| --- | --- |
| `kshift-0.8.0-macos-arm64.dmg` | `62b14308244cf0561713b22f6dcf6a050715ea07a1dd11600c1d93ba166ad611` |
| `kshift-0.8.0-macos-arm64.zip` | `79ac8efb7acf591d48ae513770854bcc85991ce2f636aad163fc07fa5adf803d` |
| `kshift-0.8.0-macos-runtime-evidence.json` | `30207a07f9e5a535da29aa09f761a1b44b4e447e837e5c4e41948b5c1f834260` |
| `kshift-0.8.0-server-macos-arm64.tar.gz` | `027c116f50a7b2505b0b656ac4b083d14a2dc37f842efe99ea53081816f8c178` |
| `kshift-0.8.0-server-runtime-evidence.json` | `a578b0d8d02f021f44d66a946b02a04db22caf4bafc89930bec21cb30afce67a` |
| `kshift-0.8.0-source.tar.gz` | `2f2d5db7d4d4ddd77f23167b6a41714adf7bebba4acd9802f6664ed49761cafc` |
| `sbom.spdx.json` | `a504137f072031015fa52eea8c6dda570eb2b40c8608a8cade399156dde70fb4` |
| `release-notes.md` | `9cf955447cf9e1a532594438e0d4c84732a79e1923220bf27d7867d56ff3ac00` |

发布共 14 个附件。`verify-draft` / `promote` CI 对完整下载集合执行 `sha256sum -c SHA256SUMS`，13/13 通过；14/14 附件与 GitHub immutable digest 一致。本地复验了 12 个非 source 包附件（12/13，source 425 MiB 未重复下载，以 GitHub immutable digest 与 CI verify 结果为准）。macOS DMG/ZIP、server bundle 与 source archive 的 3/3 provenance attestation 通过；完整记录见 [`attestations.txt`](./commands/attestations.txt)。

## Runtime gates

| 平台 | Gate | 结果 |
| --- | --- | --- |
| Server | `health` | PASS — SERVING before/after restart，TLS |
| Server | `migration` | PASS — `v0.7.0` 升级，PostgreSQL 18.6，schema v3，24 migrations，project rows preserved |
| Server | `backup-restore` | PASS — restore / rollback / project count / migration digest |
| Server | `startup-recovery` | PASS — LaunchAgent，SIGKILL，event replay，revision advanced |
| Server | `logs` | PASS — stdout present，无敏感信息 / panic，newsyslog config passed（runtime 未执行） |
| macOS | `install` | PASS — Stable DMG，0.8.0 installed and launched |
| macOS | `upgrade` | PASS — `v0.7.0` → `v0.8.0` |
| macOS | `uninstall` | PASS — isolated directory，process stopped |
| macOS | `rollback` | PASS — `v0.7.0` restored and launched |
| macOS | `liquid-glass` | PASS — light / dark / large-text / reduced transparency fallback |
| macOS | `accessibility` | PASS — external AX audit 258 elements / 0 issues |
| macOS | `performance` | PASS — 3 iterations，avg 1674.1ms，max 1715.9ms |

Runtime evidence：

- [`release/evidence/server-runtime.json`](../../../release/evidence/server-runtime.json)（source `10bb9867145a4c27647296fce7a0b40069ff221c`，`source.input_sha256=7915a8a8af90078deda4106f3ff2f2615fb9e541bd07dfca9999eb1faada849d`）
- [`release/evidence/macos-runtime.json`](../../../release/evidence/macos-runtime.json)（source `367c8018305d76d12add90e028354eb50b056e24`，`source.input_sha256=1ece348bffde23649075e4b9fca9f0788e94db58fa2880dd34503e52c2e0bb5e`）
- `docs/evidence/v0.8.0-release/commands/`：runtime gate 命令、candidate 构建日志、exact 校验与 R0/R4-R5 预检

## Official artifact and local app verification

| 检查 | 结果 |
| --- | --- |
| 官方 macOS DMG / ZIP `codesign --verify --deep --strict` | 通过 |
| Bundle identifier / version / build / display name | `com.wyz541.kshift.mac` / `0.8.0` / `0.8.0` / `Kshift` |
| 官方附件 | 14/14 与 GitHub `immutable=true` digest 一致；CI 13/13 `SHA256SUMS` 通过；3/3 attestation 通过 |
| 本机替换 | `/Users/wyz/Applications/Kshift.app` 已替换为官方 `v0.8.0`，旧 `v0.7.0` 备份至 `build/local-app-backups/Kshift-0.7.0-20261229-191950.app` |
| 本机启动 | 官方 `Kshift` 启动成功；Demo 主视图 `model_loaded=true`，`screenshot_error=null`，ready 1320.2ms |
| 官方 App 证据 | [官方 App 启动截图](official-macos-launch.png) / [launch metrics](official-macos-launch-metrics.json) / [官方资产验证](commands/official-macos-verification.txt) |

官方 App 验收使用隔离 defaults suite（`com.wyz541.kshift.v080.release.verify`）与 Demo client（`KSHIFT_DEMO_MODE=1`、`KSHIFT_USE_FFI=0`、`KSHIFT_ACTOR_ID=person-mia`、`KSHIFT_AUTO_UPDATE_CHECK=0`），测试实例已在验收后退出。当前本机运行的是安装后的官方 `/Users/wyz/Applications/Kshift.app`。

## 本次变更

- 桌面窗口缩窄到 `≤768pt` 时锁定 `402×874pt` 标准移动视口并切换独立 iOS 壳层；`≥800pt` 恢复桌面，`769...799pt` 滞回。
- 新增移动四 Tab（待办 / 日历 / 看板 / 排期）、TickTick 式分组任务流、单列看板、人员排期日期条与 Calendar 五模式。
- 新增移动任务编辑 sheet、键盘上方上下文工具栏与一/二级菜单、Markdown 待办 / 有序待办 / 实时预览 / 源码命令。
- 顶部 Navigation Bar 左侧改为无底板单行项目身份（28pt 彩色圆角图标 + 名称 + chevron），右侧仅搜索与 Overflow 使用紧凑 Liquid Glass 操作胶囊；底部 Tab Bar 与页面顶部工具栏使用统一 Liquid Glass 层级。
- release candidate 构建并行化并复用 Cargo / Xcode Compilation Cache；修复 macOS 27 launchd gate 在 PID 发布后监听端口尚未就绪的等待窗口。
- `docs/evidence/v0.8.0-release/commands/` 完整记录 candidate 构建、runtime gate、R0/R4-R5、capability catalog、platform boundaries、reverse coverage、spec governance 与 Issue 关系审计。

## 已知限制

- Runtime gates 在内部 Apple-silicon macOS host 上运行；macOS 产物为 ad-hoc 签名，未做 Developer ID / notarization。
- Server 产物为内部 unsigned bundle，PostgreSQL 为 18.6 Homebrew。
- iOS 仅内部测试，Windows 仅 Preview；均不进入 Stable 资产。
- 桌面缩窗验收覆盖断点、布局、文本换行、弹层显隐与跨模式状态保留；真机 iOS 安全区、软键盘遮挡、真实触控手势、边缘返回、DPR/GPU 与 App Lifecycle 仍需真机验证。
- 自动安装仅在 macOS 落地；其他平台打开经批准的 Release 页面。

## Worktree

- Release prep worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-653-v080-stable-release`（branch `issue/653-v080-stable-release`）
- Release record worktree：`/Users/wyz/repo/_worktrees/Kshift/issue-653-v080-release-record`（branch `issue/653-v080-release-record`）
- 两个 Worktree 和 branch 均保留，等待 `@wyz541` 明确清理批准；Issue #653 暂不关闭。
