---
slug: /evidence/v0.4.0-release
title: Kshift v0.4.0 Stable runtime evidence
type: report
status: review
updated: "2026-12-24"
owner: "@wyz541"
keywords:
  - Kshift
  - v0.4.0
  - Stable
  - release
  - runtime evidence
  - macOS
  - PostgreSQL
description: Records Kshift v0.4.0 server and macOS runtime gate evidence generated from clean source commits on the internal Apple-silicon host.
---

# Kshift v0.4.0 Stable runtime evidence

Issue: [#572](https://github.com/Nea541/Kshift/issues/572)
Release: [v0.4.0](https://github.com/Nea541/Kshift/releases/tag/v0.4.0)

## 结论

`v0.4.0` Stable 已成功发布。Server、macOS 和 source 使用同一 source commit；Draft 验证通过后只 Promote 同一个 Draft。Stable runtime gates 全部通过，官方 macOS 发布包已校验、签名验证并确认版本 `0.4.0`。

Source commit：`6643f2b8ff495290347a9cb6a55376c20427e9b5`

## Release publication

| Stage | Run / result |
| --- | --- |
| Stable candidate | [51527701570](https://github.com/Nea541/Kshift/actions/runs/51527701570): PASS（source / server / macOS；iOS skipped） |
| Prepare Draft | [51529702217](https://github.com/Nea541/Kshift/actions/runs/51529702217): PASS |
| Verify Draft | [51530038784](https://github.com/Nea541/Kshift/actions/runs/51530038784): PASS |
| Promote same Draft | [51530385070](https://github.com/Nea541/Kshift/actions/runs/51530385070): PASS |
| GitHub Release | `v0.4.0`: non-draft，`prerelease=false`，`immutable=true`，Latest，published `2026-12-24T06:53:55Z` |
| Latest manifest | `release_status=promoted`，`version=0.4.0`，`channel=stable` |
| Promotion approval | `Nea541`，`2026-12-24T06:53:49Z`；按 #565 单一 owner release 决策，`can_admins_bypass=false` 保持禁用 |
| Manifest SHA-256 | `9da94d885e64279a1f218ca9bb249e6fb8387264177f740791118726830f09b4` |
| Release evidence SHA-256 | `de19c682d06acd77d1b9d70454b35f227bb9218069af3aa747a4823e499153cb` |

## Published assets

| Asset | SHA-256 |
| --- | --- |
| `kshift-0.4.0-macos-arm64.dmg` | `dc3a3bf2f25c6a0ee3a6b1e195538c1e1db617b7dcea7cef1c1aedb56f2ae09a` |
| `kshift-0.4.0-macos-arm64.zip` | `663686d056cdb34d4ec41565f139c429e3162683d6e616b539c45ac175413041` |
| `kshift-0.4.0-server-macos-arm64.tar.gz` | `ad0907b13bd3cc9713b451770719f48a2cfbca4df96bc4688c67998ebf9b542b` |
| `kshift-0.4.0-source.tar.gz` | `8fb71ceb88ecc71db5c667bcdaa452220ce4ea2ceef45f74e290e84958c466e0` |
| `kshift-0.4.0-macos-runtime-evidence.json` | `35d65d16157138650d2df17e80de4e039cef43445c7e746919d605b63c70fde0` |
| `kshift-0.4.0-server-runtime-evidence.json` | `9852b70e111908283950eaad01a6200c3adc571cb8afb6cc02f542cdcfad6c78` |
| `sbom.spdx.json` | `0390c0945c9c03b76fc95c777d973de32260286c775d8076e073ea3612c8e9cf` |
| `release-notes.md` | `ad52e827c0a9edcce1b2af59dcd073973be0a28fbc3ea27f5f3cd17ba0b400f4` |

完整发行附件（含 fragment、manifest、evidence）清单见 [`published-SHA256SUMS`](./published-SHA256SUMS) 与 [`release-manifest.json`](./release-manifest.json)。

## 源码绑定

| 平台 | Source commit | Input digest |
| --- | --- | --- |
| Server | `804a4efc4642d7765f20c1249903591cbdf99cff` | `2f09b1d8837b27e5b22be9e7c2aea6e6c41eeda05ef441dfe4ba88ae18878883` |
| macOS | `1aa0f6ca8bead7a9996651fac78e37436e96abc7` | `71f5c01d3452afedaf71e136cb2fac6cdd27c31a136e2786d2419d58b4f361dc` |

两个 commit 都是最终 `v0.4.0` candidate commit `6643f2b8` 的祖先；`kshift-runtime-inputs-v1` 在 candidate checkout 上校验平台源码输入摘要和构建身份，portable 验证由平台 workflow 完成。

## Runtime gates

| 平台 | Gate | 结果 |
| --- | --- | --- |
| Server | `health` | PASS — SERVING before/after restart，TLS |
| Server | `migration` | PASS — `v0.3.0` 升级，schema version 3，24 migrations，project rows preserved |
| Server | `backup-restore` | PASS — restore / rollback / project count / migration digest |
| Server | `startup-recovery` | PASS — LaunchAgent，SIGKILL，2 runs，event replay，revision advanced |
| Server | `logs` | PASS — stdout/stderr present，无敏感数据，无 panic，newsyslog config passed |
| macOS | `install` | PASS — Stable DMG，0.4.0 installed and launched |
| macOS | `upgrade` | PASS — `v0.3.0` → `0.4.0` |
| macOS | `uninstall` | PASS — isolated directory，process stopped |
| macOS | `rollback` | PASS — `v0.3.0` restored and launched |
| macOS | `liquid-glass` | PASS — light / dark / large-text / reduced transparency fallback |
| macOS | `accessibility` | PASS — 297 elements / 0 issues / unique identifiers |
| macOS | `performance` | PASS — 3 iterations，avg 1824.26 ms，max 1858.86 ms |

Runtime evidence：

- [`release/evidence/server-runtime.json`](../../../release/evidence/server-runtime.json)
- [`release/evidence/macos-runtime.json`](../../../release/evidence/macos-runtime.json)
- [`commands/server-runtime-gates.txt`](./commands/server-runtime-gates.txt)
- [`commands/macos-runtime-gates.txt`](./commands/macos-runtime-gates.txt)
- [`macos-accessibility-audit.json`](./macos-accessibility-audit.json)

## Official artifact verification

| 检查 | 结果 |
| --- | --- |
| 官方 macOS DMG / ZIP `codesign --verify --deep --strict` | 通过 |
| Bundle identifier / version / build | `com.wyz541.kshift.mac` / `0.4.0` / `0.4.0` |
| 官方下载附件 SHA-256 | macOS DMG/ZIP、server bundle、runtime evidence、fragments、SBOM、manifest、release evidence、notes 与 checksums 校验通过 |
| Server `BUILD_INFO.json` | `product=Kshift`，`version=0.4.0`，`channel=stable`，`source_commit=6643f2b8…`，PostgreSQL 18 |

## 发布就绪修复

- 恢复 full-height workspace toolbar 在 board / calendar / table 视图中的唯一 filter 入口（`mac-workspace-filter-button`），避免与 PeopleSchedule / WorkList 的视图级 filter 重复；外部 AX audit 验证唯一、无重复 identifier。
- 更新 server runtime gate fixture：当 previous Stable 已包含 Workspace schema 时先创建 `workspace` / `workspace_member` 再创建 fixture project；仍兼容无 Workspace schema 的旧 previous bundle。
- Before：[full-height 看板缺少唯一 filter 入口](./before/macos-board-missing-filter.png)
- After：[full-height 看板恢复唯一 filter 入口](./macos-liquid-glass-light.png)

## 证据文件

- [`release-manifest.json`](./release-manifest.json)
- [`release-evidence.json`](./release-evidence.json)
- [`published-SHA256SUMS`](./published-SHA256SUMS)
- [`SHA256SUMS`](./SHA256SUMS)
- [`commands/server-runtime-gates.txt`](./commands/server-runtime-gates.txt)
- [`commands/macos-runtime-gates.txt`](./commands/macos-runtime-gates.txt)
- [`macos-accessibility-audit.json`](./macos-accessibility-audit.json)

## 已知限制

- Runtime gates 在内部 Apple-silicon macOS host 上运行；macOS 产物为 ad-hoc 签名。
- Server 产物为内部 unsigned bundle，PostgreSQL 为 18.6 Homebrew。
- iOS 仅内部测试，Windows 仅 Preview；均不进入 Stable 资产。
