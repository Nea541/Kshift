---
slug: /evidence/v0.4.1-release
title: Kshift v0.4.1 Stable runtime evidence
type: report
status: review
updated: "2026-12-24"
owner: "@wyz541"
keywords:
  - Kshift
  - v0.4.1
  - Stable
  - release
  - runtime evidence
  - macOS
  - PostgreSQL
description: Records Kshift v0.4.1 server and macOS runtime gate evidence, same-Draft promotion, published assets and official local app replacement.
---

# Kshift v0.4.1 Stable runtime evidence

Issue: [#579](https://github.com/Nea541/Kshift/issues/579)  
Release: [v0.4.1](https://github.com/Nea541/Kshift/releases/tag/v0.4.1)

## 结论

`v0.4.1` Stable 已成功发布，并已用官方 macOS Release 资产替换本机 `~/Applications/Kshift.app`。本版本将个人空间修复（#575 / PR #576）与人员排期矩阵/结束时间菜单修复（#577 / PR #578）带入 Stable。

Source commit：`e01c642a6d3d922f78be16ee4d138d26c21afb8d`

## Release publication

| Stage | Run / result |
| --- | --- |
| Stable candidate | [51550874518](https://github.com/Nea541/Kshift/actions/runs/51550874518): PASS（source / server / macOS；iOS skipped） |
| Prepare Draft | [51552418857](https://github.com/Nea541/Kshift/actions/runs/51552418857): PASS |
| Verify Draft | [51552871663](https://github.com/Nea541/Kshift/actions/runs/51552871663): PASS |
| Promote same Draft | [51553294550](https://github.com/Nea541/Kshift/actions/runs/51553294550): PASS |
| GitHub Release | `v0.4.1`: non-draft，`prerelease=false`，`immutable=true`，Latest，published `2026-12-24T09:16:49Z` |
| Latest manifest | `release_status=promoted`，`version=0.4.1`，`channel=stable` |
| Promotion approval | `Nea541`，`2026-12-24T09:16:43Z`，Promote run `51553294550` |
| Manifest SHA-256 | `388b68f495dd1823afbc14a7796b0155c0e029e126e1fdc13ca4c5a09bd62819` |
| Release evidence SHA-256 | `d7a207a95d6ffa22a875fa79d7d8e732a0108ba41be0c0c71f99ba0a367eeda2` |

## Published assets

| Asset | SHA-256 |
| --- | --- |
| `kshift-0.4.1-macos-arm64.dmg` | `4ef7fd1f1ef68010d76e695b1a05dee1595ec3b8009ffc778e6364e4dcaff50d` |
| `kshift-0.4.1-macos-arm64.zip` | `8402d6791b398e209fbcedb7ecfb6539e2c69b7e459fe02f0a78b27e94835d01` |
| `kshift-0.4.1-server-macos-arm64.tar.gz` | `26c952d40888c8a264b8d7145a9ea4dc9d051f9c37f1700fdc9f511feef3c6c4` |
| `kshift-0.4.1-source.tar.gz` | `18f3d89e8792a253e5462bbfbaf83d76f13f500b65ffe89d76d2834289c94373` |
| `kshift-0.4.1-macos-runtime-evidence.json` | `0f79963e2c0f7216f3f910be5af2f24bf9fb2868372194cec4480d14de6c6425` |
| `kshift-0.4.1-server-runtime-evidence.json` | `70973afbdcf03398ac8af039a6f05a74dca97ace66fb9521826e60584d7fb16f` |
| `sbom.spdx.json` | `574dca78f4988c1ea90f4061fda161a795e98ad56d2a8bd969dd98109abdc15e` |
| `release-notes.md` | `ff2895d622518c5ce63f5e5c434a4fa9bc93f80e1a4896a4cc7da1fbebf4a57d` |

完整已发布附件清单见 [`published-SHA256SUMS`](./published-SHA256SUMS)、[`release-manifest.json`](./release-manifest.json) 与 [`release-evidence.json`](./release-evidence.json)。

## Runtime gates

| 平台 | Gate | 结果 |
| --- | --- | --- |
| Server | `health` | PASS — SERVING before/after restart，TLS |
| Server | `migration` | PASS — `v0.4.0` 升级，workspace/project rows preserved |
| Server | `backup-restore` | PASS — restore / rollback / project count / migration digest |
| Server | `startup-recovery` | PASS — LaunchAgent，SIGKILL，event replay，revision advanced |
| Server | `logs` | PASS — stdout/stderr present，无敏感信息/异常 |
| macOS | `install` | PASS — Stable DMG，0.4.1 installed and launched |
| macOS | `upgrade` | PASS — `v0.4.0` → `v0.4.1` |
| macOS | `uninstall` | PASS — isolated directory，process stopped |
| macOS | `rollback` | PASS — `v0.4.0` restored and launched |
| macOS | `liquid-glass` | PASS — light / dark / large-text / reduced transparency fallback |
| macOS | `accessibility` | PASS — AX audit 0 issues |
| macOS | `performance` | PASS — 3 iterations，avg 2113.7ms，max 2119.4ms |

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
| Bundle identifier / version / build | `com.wyz541.kshift.mac` / `0.4.1` / `0.4.1` |
| 官方附件 SHA-256 | DMG、ZIP、runtime evidence、server bundle、fragments、SBOM、manifest、release evidence、notes 与 checksums 校验通过；source asset 由 GitHub immutable digest 核对一致 |
| 本机替换 | `~/Applications/Kshift.app` 已替换为官方 `v0.4.1`，备份旧 `v0.4.0` 至 `build/local-app-backups/Kshift-0.4.0-20261224-172329.app` |
| 本机启动 | 官方 `Kshift` 启动成功；个人空间 Sidebar、负荷矩阵顶部对齐、结束时间菜单仅 `HH:mm` 均实际确认 |

## 本次修复

- 个人空间默认工作视图、项目列表和个人设置入口（#575 / PR #576）。
- 负荷矩阵顶部留白与结束时间菜单重复时长（#577 / PR #578）。

完整 UI Before/After 证据见 [`issue-575-personal-workspace`](../issue-575-personal-workspace/README.md) 与 [`issue-577-schedule-redundant-layout`](../issue-577-schedule-redundant-layout/README.md)。

## 已知限制

- Runtime gates 在内部 Apple-silicon macOS host 上运行；macOS 产物为 ad-hoc 签名。
- Server 产物为内部 unsigned bundle，PostgreSQL 为 18.6 Homebrew。
- iOS 仅内部测试，Windows 仅 Preview；均不进入 Stable 资产。
