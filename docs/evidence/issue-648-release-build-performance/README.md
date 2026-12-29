---
slug: /evidence/issue-648-release-build-performance
title: Kshift 发布构建性能证据
type: report
status: review
updated: "2026-12-29"
owner: "@Nea541"
keywords:
  - release
  - build performance
  - Xcode compilation cache
  - Cargo cache
  - GitHub Actions
description: 记录 Issue #648 的发布构建基线、并发 FFI 与 Xcode/Cargo 缓存实现，以及本地冷热构建计时和自动化检查结果。
---

# Kshift 发布构建性能证据

Issue: [#648](https://github.com/Nea541/Kshift/issues/648)

> 结论：发布构建把 Rust FFI 编译移出 Xcode 的串行脚本阶段，与 Swift 包编译并发执行；同时接入 Xcode Compilation Caching（CAS）和按 lockfile/toolchain 绑定的 Cargo 缓存。GitHub Actions 实测中 macOS 构建步骤由基线 `8m29s` 降至热缓存 `3m11s`，CAS 命中 `136/136`；Cargo 缓存诊断发现除 target triple 产物外，还必须缓存宿主端 `target/release` 中的 build script / proc-macro 产物，并将 registry 缓存收敛为 `index` + `cache`。完整产物、签名、runtime evidence、manifest、checksum、attestation 和 same-Draft Promote 合同均未改变。

## 1. GitHub Actions 基线

基线来自 2026-12-28 的 Stable candidate run `52243523521`（`v0.7.0`，commit `d91de275`）：

| 范围 | 开始（UTC） | 结束（UTC） | 耗时 |
| --- | --- | --- | ---: |
| Release candidates 总时长 | 06:56:21 | 07:06:10 | 9m49s |
| macOS job | 06:56:48 | 07:06:09 | 9m21s |
| macOS `Build and package macOS app` | 06:57:23 | 07:05:52 | 8m29s |
| server job | 06:56:48 | 07:02:03 | 5m15s |
| server `Build server bundle` | 06:57:23 | 07:01:50 | 4m27s |
| source job | 06:56:52 | 06:57:37 | 0m45s |

关键日志：

- macOS 的 Cargo FFI 编译耗时 `2m 34s`，位于 Xcode 的 `Build Rust FFI` 串行脚本阶段；Xcode 使用临时 `DerivedData` 冷构建。
- server 的 Cargo 下载约 `3s`，优化编译耗时 `4m 24s`；job 之间没有跨 run 的构建缓存。
- 每个 macOS / iOS job 都额外执行 `brew install xcodegen`，但 `Kshift.xcodeproj` 已提交在仓库中。
- iOS Preview 只构建 `iphoneos`，workflow 仍安装 `aarch64-apple-ios-sim` Rust target。

## 2. 变更

1. `scripts/build-ffi.sh` 增加预构建握手：并行 FFI 进程通过状态文件报告退出码，Xcode `Build Rust FFI` 阶段等待状态并直接使用已验证产物，不再在 Xcode 环境中重复执行完整 Cargo 编译；状态缺失、非零退出或产物缺失均 fail closed。
2. `release/platform/build-macos.sh`、`release/platform/build-ios.sh` 在启动 Xcode 前并发构建 FFI，并把 `MACOSX_DEPLOYMENT_TARGET` / `IPHONEOS_DEPLOYMENT_TARGET` 统一到 `26.0`；构建后显式 `wait` 并传播前台/后台双方的退出码。
3. macOS 与 iOS 接入 Xcode Compilation Caching（`COMPILATION_CACHE_ENABLE_CACHING=YES`），使用固定 workspace DerivedData 路径和独立 CAS 目录。workflow 用 GitHub 官方 `actions/cache` 恢复 CAS，键绑定 runner、Xcode 版本、CAS 格式版本与 `source_commit`，以 `restore-keys` 恢复最近一次同版本缓存后写回新的源码快照。
4. macOS FFI、server、iOS FFI 分别缓存 target triple release 产物、宿主端 `target/release` 产物、`~/.cargo/registry/index` 与 `~/.cargo/registry/cache`，键绑定 runner、架构、Rust toolchain、`Cargo.lock`、`Cargo.toml` 和 `crates/**/Cargo.toml`；缓存缺失或键变化时回退到完整构建。GitHub Actions 实测发现同时缓存 `~/.cargo/registry/src` 仍会重编译，而只缓存 target triple 目录会丢失 `target/release` 中的 build script / proc-macro，因此缓存路径最终收敛为上述四组并升级缓存键到 v3。
5. 移除 release macOS / iOS workflow 中仓库已跟踪 Xcode 工程时不需要的 `brew install xcodegen`；iOS Rust target 缩减为实际使用的 `aarch64-apple-ios`。
6. `KS-RELEASE` 新增 `REL-018`，明确并发构建和缓存不得替代本次 source、签名、runtime evidence、manifest、checksum、SBOM、attestation 或 same-Draft Promote；缓存不可用时必须冷构建。

缓存只保存编译中间产物、Xcode CAS、Cargo target、Cargo registry index 和 crate cache，不包含 `dist/`、manifest、fragment、checksum、SBOM、attestation 或 runtime evidence。

## 3. 本地计时

环境：Apple Silicon、10 个逻辑核、Xcode 27.3、macOS 27.3 SDK；与 CI runner 型号和 Xcode 版本不同，仅用于验证优化机制和相对收益，不替代后续 GitHub Actions 实测。

| 场景 | 配置 | 结果 |
| --- | --- | ---: |
| macOS 最终代码冷 CAS | 固定 DerivedData、空 CAS、Cargo 已预热，`COMPILATION_CACHE_ENABLE_CACHING=YES` | `130.93s`；`0 hits / 144 cacheable tasks` |
| macOS 相同源码 CAS 命中 | 删除 DerivedData 后恢复相同固定路径，复用 CAS，源码 mtime 更新 | `16.36s`；`144 hits / 144 cacheable tasks` |
| macOS 单文件变更 | 修改一个 `KshiftUI` Swift 文件，删除 DerivedData，复用 CAS | `92.91s`；`143 hits / 144 cacheable tasks`，仅受影响模块重编译 |
| macOS 并发 FFI 验证 | 冷 Cargo FFI 后台编译 `37.52s`，Xcode 日志显示 `Using prebuilt Rust FFI` | 未重复执行 Cargo 编译 |
| iOS Preview 冷构建 | 固定 DerivedData、空 CAS、Cargo FFI 后台并发 | `131.24s`；`0 hits / 136 cacheable tasks`；FFI `34.31s` |
| iOS Preview CAS 命中 | 删除 DerivedData 后恢复相同固定路径，复用 CAS | `12.15s`；`136 hits / 136 cacheable tasks` |

说明：本地 CAS 命中测试刻意先删除 `DerivedData` 并更新源文件 mtime，以模拟 GitHub Actions checkout 后恢复 CAS 的场景。此前验证的普通 DerivedData 缓存会因为 mtime 变化触发全部 WMO 重编译，因此没有采用 DerivedData 缓存，避免无效的体积与恢复开销。

## 4. GitHub Actions 实测

2026-12-29 在 `main` 上执行 Preview candidate（`v0.7.1`、`build_macos=true`、`build_ios=true`），所有 run 均成功。基线为 2026-12-28 的 Stable candidate `52243523521`（无 iOS）。

| 指标 | Stable 基线 `52243523521` | 冷缓存 `52454740994` | v1 热缓存 `52455838115` | v2 seed `52458634788` | v2 热缓存 `52459390679` |
| --- | ---: | ---: | ---: | ---: | ---: |
| Release candidates 总时长 | 9m49s | 7m58s | 6m17s | 5m31s | 5m05s |
| macOS job | 9m21s | 6m06s | 4m16s | 4m16s | 4m22s |
| macOS `Build and package macOS app` | 8m29s | 5m05s | 3m11s | 3m02s | 3m21s |
| server job | 5m15s | 6m44s | 5m58s | 5m01s | 4m27s |
| server `Build server bundle` | 4m27s | 5m37s | 4m46s | 4m00s | 3m34s |
| iOS job | 未运行 | 7m28s | 4m37s | 2m59s | 3m42s |
| iOS `Build and package iOS app` | 未运行 | 6m19s | 3m30s | 2m05s | 2m44s |

关键日志与诊断：

- 热缓存 run `52455838115` 的 macOS `CompilationCacheMetrics` 为 `136 hits / 136 cacheable tasks (100%)`；iOS 为 `122 hits / 122 cacheable tasks (100%)`；Rust FFI 日志显示 `Using prebuilt Rust FFI`，没有重复 Cargo 编译。
- v1 server cache 虽然恢复成功，但 258 个 crate 全部重编译；v2 warm run 降为 226 个，仍包含 26 个带 `build.rs` 的 crate 及其依赖。对照日志发现：使用 `--target aarch64-apple-darwin` 时，build script / proc-macro 的宿主端产物位于 `target/release`，不在 `target/aarch64-apple-darwin/release`；只缓存后者会丢失这批宿主端产物，从而触发依赖级联重编译。
- 本地隔离模拟确认：同时恢复 target triple release 与 `target/release`、只保留 registry `index` + `cache` 并删除 `registry/src` 后，重建只出现 5 个 workspace crate 的 `Compiling` 行；仅恢复 target triple 时仍会重编译 build script / proc-macro 依赖。
- follow-up 已将 Cargo cache path 增加 `target/release` 并升级 key 到 v3。v3 合并后的真实 GitHub Actions 热缓存耗时待执行 Preview candidate 后追加。

说明：冷缓存 Preview run 同时构建 iOS，因此其总时长不能直接与跳过 iOS 的 Stable 基线比较；对比同一 Preview 配对，macOS 构建步骤从 `5m05s` 降到 `3m02s`，server 从 `5m37s` 降到 `3m34s`，iOS 从 `6m19s` 降到 `2m05s`。runner 负载会带来可见波动，以上均来自对应 run 的实际 step 时间。

## 5. 自动化检查

| 检查 | 结果 |
| --- | --- |
| `node --test release/test/release.test.mjs` | 通过；34 个测试（含 macOS/iOS 并发 FFI 失败传播、预构建握手和缓存门禁回归） |
| `./scripts/check-r4-r5.sh` | 通过 |
| `./scripts/check-r0.sh` | 通过 |
| `actionlint .github/workflows/*.yml` | 通过 |
| `zsh -n release/platform/*.sh scripts/build-ffi.sh ...` | 通过 |
| `release/platform/build-macos.sh`（Preview/ad-hoc 实构建） | 通过；产出 DMG、ZIP 和 SHA-256 |
| `release/platform/build-ios.sh`（Preview 实构建） | 通过；产出可校验 IPA |
| `release/test/release.test.mjs` 中 macOS / iOS 桩构建 | 通过；验证前台/后台退出码传播和缓存参数 |

## 6. 未运行项与后续证据

| 项目 | 状态 | 原因 |
| --- | --- | --- |
| Cargo v3 缓存热命中后的 server / iOS FFI 计时 | 待运行 | v3 增加宿主端 `target/release` 并升级 key；合并后执行 Preview candidate 记录真实耗时 |
| 新版本 runtime evidence 重新生成 | 未运行 | 本 Task 不发布新版本；下一次 Stable 发布前按 `REL-013` / `REL-014` 生成并提交对应源码输入摘要的证据 |
| Release Draft / verify-draft / Promote 实跑 | 未运行 | 本 Task 不触发发布、不移动 tag、不覆盖已发布资产 |
| 真机安装与签名验收 | 未运行 | 无新签名资产发布；签名与安装门禁未改动，下一次发布沿用现有流程 |

后续在 `main` 执行 v3 Preview candidate 后，应把真实 run ID 和 server 热缓存耗时追加到本节；如某项缓存恢复或保存开销抵消收益，可单独回退对应 `actions/cache` 步骤，不影响签名、证据和 Promote 门禁。
