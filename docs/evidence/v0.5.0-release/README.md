---
slug: /evidence/v0.5.0-release
title: Kshift v0.5.0 Stable runtime evidence
type: report
status: review
updated: "2026-12-24"
owner: "@wyz541"
keywords:
  - Kshift
  - v0.5.0
  - Stable
  - release
  - runtime evidence
  - macOS
  - PostgreSQL
description: Records Kshift v0.5.0 server and macOS runtime gate evidence, same-Draft promotion, published assets and official local app replacement.
---

# Kshift v0.5.0 Stable runtime evidence

Issue: [#586](https://github.com/Nea541/Kshift/issues/586)

Release: [v0.5.0](https://github.com/Nea541/Kshift/releases/tag/v0.5.0)

## 结论

`v0.5.0` Stable 已成功发布，并已用官方 macOS Release 资产替换本机 `~/Applications/Kshift.app`。本版本将看板任务卡 Quick Edit Popover 修复（#582 / PR #583）与顶层规划视图「表格」模式删除（#584 / PR #585）带入 Stable。

Source commit：`93f0df1505937bd25f5154cbf271e3c0ddeef931`

## Release publication

| Stage | Run / result |
| --- | --- |
| Stable candidate | [51569385806](https://github.com/Nea541/Kshift/actions/runs/51569385806): PASS（source / server / macOS；iOS skipped） |
| Prepare Draft | [51570702669](https://github.com/Nea541/Kshift/actions/runs/51570702669): PASS |
| Verify Draft | [51570994564](https://github.com/Nea541/Kshift/actions/runs/51570994564): PASS |
| Promote same Draft | [51571251304](https://github.com/Nea541/Kshift/actions/runs/51571251304): PASS |
| GitHub Release | `v0.5.0`: non-draft，`prerelease=false`，`immutable=true`，Latest，published `2026-12-24T11:08:13Z` |
| Latest manifest | `release_status=promoted`，`version=0.5.0`，`channel=stable` |
| Promotion approval | `Nea541`，`2026-12-24T11:08:07Z`，Promote run `51571251304` |
| Manifest SHA-256 | `204e86b80e922a5e00de34351c0b345d89f11efb98064b6ba19b796ff1fd438d` |
| Release evidence SHA-256 | `9396ff55fb9920872b2fe5f74dbb46ebc59b7b9ff3f57b794cfc3158c9dd5fc0` |

## Published assets

| Asset | SHA-256 |
| --- | --- |
| `kshift-0.5.0-macos-arm64.dmg` | `7f5d096ea9f990c29f1382f390f5a3a71627a5d097d3e5477b1a2ecccef1e981` |
| `kshift-0.5.0-macos-arm64.zip` | `28fe73e13082d2a21dcaf3cf63f679d72f95cbca3a094983b3fac968dd9c380c` |
| `kshift-0.5.0-server-macos-arm64.tar.gz` | `b45ce2950aabb87aa9bf049929afae7f5fa923b4adb872ef031c7af64a7302ad` |
| `kshift-0.5.0-source.tar.gz` | `c8098ff560d5936cfa7737a4157955eb1419f4803a705aa24e54ea5bb7e49b9e` |
| `kshift-0.5.0-macos-runtime-evidence.json` | `b5cf55d0c99cfc825bb9be5d59b93ae5fcbef059fb7d04d5851359c8095ff697` |
| `kshift-0.5.0-server-runtime-evidence.json` | `dab5454f0b7eab51cffde646e9eb80d32f45cf7b932e15d6fa8793fb7abf4c81` |
| `sbom.spdx.json` | `baf8436a005ca5d4607a30eec122f599804254ab45998844ba0664612770a9f0` |
| `release-notes.md` | `379672f53c27e54e63a56f771d004b78c385fba0aef7d9d67ccf77b87cfce197` |

完整已发布附件清单见 [`published-SHA256SUMS`](./published-SHA256SUMS)、[`release-manifest.json`](./release-manifest.json) 与 [`release-evidence.json`](./release-evidence.json)。

## Runtime gates

| 平台 | Gate | 结果 |
| --- | --- | --- |
| Server | `health` | PASS — SERVING before/after restart，TLS |
| Server | `migration` | PASS — `v0.4.1` 升级，project rows preserved，PostgreSQL 18.6，schema v3 |
| Server | `backup-restore` | PASS — restore / rollback / project count / migration digest |
| Server | `startup-recovery` | PASS — LaunchAgent，SIGKILL，event replay，revision advanced |
| Server | `logs` | PASS — stdout present，无敏感信息 / panic，newsyslog config passed |
| macOS | `install` | PASS — Stable DMG，0.5.0 installed and launched |
| macOS | `upgrade` | PASS — `v0.4.1` → `v0.5.0` |
| macOS | `uninstall` | PASS — isolated directory，process stopped |
| macOS | `rollback` | PASS — `v0.4.1` restored and launched |
| macOS | `liquid-glass` | PASS — light / dark / large-text / reduced transparency fallback |
| macOS | `accessibility` | PASS — AX audit 292 elements / 0 issues |
| macOS | `performance` | PASS — 3 iterations，avg 1513.5ms，max 1548.1ms |

Runtime evidence：

- [`release/evidence/server-runtime.json`](../../../release/evidence/server-runtime.json)
- [`release/evidence/macos-runtime.json`](../../../release/evidence/macos-runtime.json)
- [`commands/server-runtime-gates.txt`](./commands/server-runtime-gates.txt)
- [`commands/macos-runtime-gates.txt`](./commands/macos-runtime-gates.txt)
- [`macos-accessibility-audit.json`](./macos-accessibility-audit.json)

## Official artifact and local app verification

| 检查 | 结果 |
| --- | --- |
| 官方 macOS DMG / ZIP `codesign --verify --deep --strict` | 通过 |
| Bundle identifier / version / build | `com.wyz541.kshift.mac` / `0.5.0` / `0.5.0` |
| 官方附件 SHA-256 | DMG、ZIP、runtime evidence、server bundle、fragments、SBOM、manifest、release evidence、notes 与 checksums 校验通过；source asset 由 GitHub immutable digest 核对一致 |
| 本机替换 | `~/Applications/Kshift.app` 已替换为官方 `v0.5.0`，备份旧 `v0.4.1` 至 `build/local-app-backups/Kshift-0.4.1-20261224-191231.app` |
| 本机启动 | 官方 `Kshift` 启动成功；侧栏仅 4 个工作视图（无「表格」）；官方 Demo 实例单击看板卡片打开锚定 Quick Edit Popover |
| 官方 App 证据 | [table-removal](official-macos-table-removal.json) / [demo table-removal](official-macos-demo-table-removal.json) / [board popover JSON](official-macos-board-popover.json) / [board popover screenshot](official-macos-board-popover.png) |

## 本次变更

- 看板任务卡单击与默认辅助功能动作打开锚定 Quick Edit Popover；显式详情入口保留（#582 / PR #583）。
- 删除顶层「表格」规划视图模式、`TaskTableView`、表格专用批量栏与 macOS 菜单/快捷键入口；旧偏好回退 `.peopleSchedule` 并过滤旧 `table` anchors（#584 / PR #585）。
- Work List 内部 Table 展示形态与服务端批量更新能力保留。

完整 UI Before/After 证据见 [`issue-582-board-card-popover`](../issue-582-board-card-popover/README.md) 与 [`issue-584-remove-planner-table`](../issue-584-remove-planner-table/README.md)。

## 已知限制

- Runtime gates 在内部 Apple-silicon macOS host 上运行；macOS 产物为 ad-hoc 签名。
- Server 产物为内部 unsigned bundle，PostgreSQL 为 18.6 Homebrew。
- iOS 仅内部测试，Windows 仅 Preview；均不进入 Stable 资产。
