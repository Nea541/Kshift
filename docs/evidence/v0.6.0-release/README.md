---
slug: /evidence/v0.6.0-release
title: Kshift v0.6.0 Stable runtime evidence
type: report
status: review
updated: "2026-12-27"
owner: "@wyz541"
keywords:
  - Kshift
  - v0.6.0
  - Stable
  - release
  - runtime evidence
  - macOS
  - PostgreSQL
  - onboarding
description: Records Kshift v0.6.0 server and macOS runtime gate evidence, same-Draft promotion, published assets and official local app replacement.
---

# Kshift v0.6.0 Stable runtime evidence

Issue: [#622](https://github.com/Nea541/Kshift/issues/622)

Release: [v0.6.0](https://github.com/Nea541/Kshift/releases/tag/v0.6.0)

## 结论

`v0.6.0` Stable 已成功发布，并已用官方 macOS Release 资产替换本机 `~/Applications/Kshift.app`。本版本将 `v0.5.1` 之后的左侧 Workspace 唯一入口、首次安装个人空间设置引导与 Notion 式页面操作指引带入 Stable。

Source commit：`9ca2c1b156a515eb08aab5fb62e385f8caf7ffc4`

## Release publication

| Stage | Run / result |
| --- | --- |
| Stable candidate | [52066029717](https://github.com/Nea541/Kshift/actions/runs/52066029717): PASS（source / server / macOS；iOS skipped） |
| Prepare Draft | [52066937041](https://github.com/Nea541/Kshift/actions/runs/52066937041): PASS |
| Verify Draft | [52067355114](https://github.com/Nea541/Kshift/actions/runs/52067355114): PASS |
| Promote same Draft | [52067517423](https://github.com/Nea541/Kshift/actions/runs/52067517423): PASS |
| GitHub Release | `v0.6.0`: non-draft，`prerelease=false`，`immutable=true`，Latest，published `2026-12-27T06:17:03Z` |
| Latest manifest | `release_status=promoted`，`version=0.6.0`，`channel=stable` |
| Promotion approval | `Nea541`，`2026-12-27T06:16:58Z`，Promote run `52067517423` |
| Verified Draft inventory | `verified-draft-attachments-1`，SHA-256 `6265049f3e5f7719f80de440bfd1dd80551a8af0b27ccacdffa4a0996ccf0aa6`（artifact ZIP SHA-256 `751dac5558db2d30557538f0d1f407109bbfb0b2bfae54c2ecee58cb246429ac`） |
| Verified Draft manifest SHA-256 | `b61e995b479bd7bc85ba128ab62f5c18060b85e1f9a1cd222c2a87f506239c83` |
| Promoted manifest SHA-256 | `6df454cdcab78d347b8a3e0e356c50940e0704b4aec71b4425d541ae3456fc54` |
| Release evidence SHA-256 | `b1dc2c28955b4c2c61aa9464ce8518baedf16724be7f23111ffed43800d67034` |
| Published SHA256SUMS SHA-256 | `552bbf11160c78813977bdeca014ec66b8208290ec9ed4a29d9f46d0d250c36d` |

完整已发布附件清单见 [`published-SHA256SUMS`](./published-SHA256SUMS)、[`official-assets-verification.txt`](./commands/official-assets-verification.txt)、[`release-manifest.json`](./release-manifest.json) 与 [`release-evidence.json`](./release-evidence.json)。

## Published assets

| Asset | SHA-256 |
| --- | --- |
| `kshift-0.6.0-macos-arm64.dmg` | `34073c7bf592fa830403f8674085ca92845d41a0d7006bc5672e79838f017d23` |
| `kshift-0.6.0-macos-arm64.zip` | `49d01e025bc0fcfca4c365eab7201bc5fb9f8377d1ed96d06ca0646d85b6efdf` |
| `kshift-0.6.0-server-macos-arm64.tar.gz` | `ee51af35cbdd16097082d0e5ed83bea634ae9a8bb3383c7aca99042db9641333` |
| `kshift-0.6.0-source.tar.gz` | `215826d6af7c874b8832a7a7e3783660f58fd36280e86724e4a28d219fa7bbe6` |
| `kshift-0.6.0-macos-runtime-evidence.json` | `031922cb31f38a31aa16c2daabdeb9fb00630f7c4db5ff79077cfac5476311a6` |
| `kshift-0.6.0-server-runtime-evidence.json` | `df55075519ae9c9d17c0c055b302a221706f3a87cba093fec8ee5921ccb4bf5d` |
| `sbom.spdx.json` | `bdf80e05ba5fba0e14d6d8096959c066ced12b7db921e8f955e9f80fe615dbb4` |
| `release-notes.md` | `5f07de0efcab0ae6cf24c40ddd31fc8528e1d8cd02a558ad1653c57770fb3045` |

发布共 14 个附件；`published-SHA256SUMS` 中 13 项本地 SHA-256 校验通过，全部 14 项均与 GitHub 不可变 digest 一致。macOS ZIP、server bundle 与 source archive 的 3/3 GitHub provenance attestation 验证通过。

## Runtime gates

| 平台 | Gate | 结果 |
| --- | --- | --- |
| Server | `health` | PASS — SERVING before/after restart，TLS |
| Server | `migration` | PASS — `v0.5.1` 升级，PostgreSQL 18.6，schema v3，project rows preserved |
| Server | `backup-restore` | PASS — restore / rollback / project count / migration digest |
| Server | `startup-recovery` | PASS — LaunchAgent，SIGKILL，event replay，revision advanced |
| Server | `logs` | PASS — stdout present，无敏感信息 / panic，newsyslog config passed（runtime 未执行） |
| macOS | `install` | PASS — Stable DMG，0.6.0 installed and launched |
| macOS | `upgrade` | PASS — `v0.5.1` → `v0.6.0` |
| macOS | `uninstall` | PASS — isolated directory，process stopped |
| macOS | `rollback` | PASS — `v0.5.1` restored and launched |
| macOS | `liquid-glass` | PASS — light / dark / large-text / reduced transparency fallback |
| macOS | `accessibility` | PASS — AX audit 257 elements / 0 issues |
| macOS | `performance` | PASS — 3 iterations，avg 1427.1ms，max 1447.6ms |

Runtime evidence：

- [`release/evidence/server-runtime.json`](../../../release/evidence/server-runtime.json)（`source.input_sha256=30e63962ab8fc6c4cad61f98345da2578b2e43bc92f270a8f00b9beeb5089ed4`）
- [`release/evidence/macos-runtime.json`](../../../release/evidence/macos-runtime.json)（`source.input_sha256=406c1499d3c8a9f3a40435e5db9dd1189edf30824b5221d88d53b8c85263ebaa`）
- [`commands/server-runtime-gates.txt`](./commands/server-runtime-gates.txt)
- [`commands/macos-runtime-gates.txt`](./commands/macos-runtime-gates.txt)
- [`commands/server-runtime-evidence-verification.json`](./commands/server-runtime-evidence-verification.json)
- [`commands/macos-runtime-evidence-verification.json`](./commands/macos-runtime-evidence-verification.json)
- [`macos-accessibility-audit.json`](./macos-accessibility-audit.json)

## Official artifact and local app verification

| 检查 | 结果 |
| --- | --- |
| 官方 macOS DMG / ZIP `codesign --verify --deep --strict` | 通过 |
| Bundle identifier / version / build / display name | `com.wyz541.kshift.mac` / `0.6.0` / `0.6.0` / `Kshift` |
| 官方附件 | 14/14 与 GitHub `immutable=true` digest 一致；13/13 `SHA256SUMS` 通过；3/3 attestation 通过 |
| 本机替换 | `~/Applications/Kshift.app` 已替换为官方 `v0.6.0`，旧 `v0.5.1` 备份至 `build/local-app-backups/Kshift-0.5.1-20261227-142416.app` |
| 本机启动 | 官方 `Kshift` 启动成功；首次个人空间引导与操作指南均可达 |
| 首次个人空间引导 AX | 240 elements / 8 interactive，0 issue、0 duplicate、0 missing；`personal-onboarding-*` 全部可达 |
| 操作指南 Popover AX | 288 elements / 25 interactive，0 issue、0 duplicate、0 missing；`workspace-guide-*` 全部可达 |
| 关闭指南后的上下文提示 AX | 257 elements / 16 interactive，0 issue、0 duplicate、0 missing；`workspace-guide-tip-personalLauncher` 可达 |
| 官方 App 证据 | [首次个人空间引导](official-macos-onboarding.png) / [AX JSON](official-macos-onboarding-ax.json) / [操作指南 Popover](official-macos-workspace-guide.png) / [AX JSON](official-macos-workspace-guide-ax.json) / [个人主页提示条](official-macos-personal-launcher-tip.png) / [AX JSON](official-macos-guide-tip-ax.json) |

官方 App 验收使用隔离 defaults suite 与 Demo client（`KSHIFT_DEMO_MODE=1`、`KSHIFT_USE_FFI=0`、`KSHIFT_ACTOR_ID=person-mia`、`KSHIFT_AUTO_UPDATE_CHECK=0`）；首次引导使用 `KSHIFT_PERSONAL_ONBOARDING=1`、`KSHIFT_WORKSPACE_GUIDE=0`，操作指南使用 `KSHIFT_PERSONAL_ONBOARDING=0`、`KSHIFT_WORKSPACE_GUIDE=1`。测试实例已在验收后退出。

## 本次变更

- 左侧 Workspace Switcher 成为唯一项目 / 工作区入口，移除重复 ProjectSwitcher；保留项目 Tab、`+` 与项目启动器承载项目操作（#616 / PR #617）。
- 新增首次安装个人空间设置引导，原生 grouped Form 支持名称、标识颜色与外观主题；名称保存后同步到 Switcher / Tab / titlebar / Settings，并按 actor 持久化本机完成态（#618 / PR #619）。
- 新增 Notion 式「快速上手 Kshift」Popover 操作清单、真实操作打勾、`?` 重开与页面级上下文提示；个人空间看板明确保持跨项目只读汇总语义（#620 / PR #621）。

## 已知限制

- Runtime gates 在内部 Apple-silicon macOS host 上运行；macOS 产物为 ad-hoc 签名，未做 Developer ID / notarization。
- Server 产物为内部 unsigned bundle，PostgreSQL 为 18.6 Homebrew。
- iOS 仅内部测试，Windows 仅 Preview；均不进入 Stable 资产。
- 首次引导和操作指引进度仅保存在当前设备与 actor，不参与云同步。
- 自动安装仅在 macOS 落地；其他平台打开经批准的 Release 页面。
