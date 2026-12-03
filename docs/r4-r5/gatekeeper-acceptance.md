---
slug: "/docs/r4-r5/gatekeeper-acceptance"
title: "macOS Gatekeeper 干净主机验收"
type: "reference"
status: "review"
updated: "2026-12-03"
keywords:
  - macOS
  - Gatekeeper
  - Stable
  - release
  - acceptance
description: "定义 Issue #184 在干净外部 Mac 上执行 Stable DMG/ZIP 首次打开、安装、启动、退出、卸载和篡改拒绝的单一命令与证据格式。"
---

# macOS Gatekeeper 干净主机验收

Issue: [#184](https://github.com/wyz541/Kshift/issues/184)

结论：仓库提供可在真实干净外部 Mac 上执行的审计 runner。开发机、GitHub Actions runner 或本机托管的 macOS VM 不能替代 Issue 要求的外部主机。runner 生成 `completed_pending_review` 时仍不表示 Issue #184 PASS。

## 前置条件

目标主机必须满足以下条件：

- 是未参与 Kshift 开发的外部 Mac。
- runner 用户是登录图形会话的普通用户，不能使用 `sudo` 运行 runner。
- 未安装 Xcode 或 Command Line Tools。
- `security find-identity -v -p codesigning` 返回 0 个有效身份。
- `/Applications/Kshift.app`、`~/Applications/Kshift.app` 和运行中的 Kshift app 均不存在。
- `spctl --status` 返回 `assessments enabled`。runner 不修改该设置。
- Terminal 已获得截屏所需权限；如果系统要求授权，先完成授权再重新运行。
- 已从 GitHub Release 下载当前 Stable 的 DMG 或 ZIP、`release-manifest.json` 和 `SHA256SUMS`。

## 执行

```bash
scripts/run-macos-gatekeeper-acceptance.sh \
  --artifact "$HOME/Downloads/kshift-0.2.0-macos-arm64.dmg" \
  --manifest "$HOME/Downloads/release-manifest.json" \
  --sha256sums "$HOME/Downloads/SHA256SUMS" \
  --policy release/policy.json \
  --expected-tag v0.2.0 \
  --evidence-dir "$HOME/Downloads/kshift-gatekeeper-evidence"
```

`--evidence-dir` 必须不存在。DMG 和 ZIP 均可；一次运行验证一个已下载应用资产。

如果浏览器下载的资产没有 `com.apple.quarantine`，runner 会拒绝把它当作正常下载行为。确需模拟下载时，可以增加 `--apply-quarantine`。runner 会在临时副本上附加 quarantine marker，并在报告中记录 `runner_applied_quarantine=true`；原始下载文件不变。人工评审时应把该模式与浏览器自然下载区分开。

只检查主机是否合规、不执行产品动作：

```bash
scripts/run-macos-gatekeeper-acceptance.sh \
  --preflight-only \
  --policy release/policy.json \
  --evidence-dir "$HOME/Downloads/kshift-gatekeeper-preflight"
```

开发机预期以 `blocked_by_preflight` 退出。当前开发机安装 Xcode、存在开发签名身份，并保留 Kshift app，因此只能执行 mock/negative tests，不能执行 native acceptance。

## Runner 行为

1. 校验 Darwin、arm64、活动 GUI session、Gatekeeper enabled、无开发工具、无开发签名身份、无 Kshift 残留和截屏能力。
2. 校验 manifest schema、Stable channel、promoted status、tag、source commit、minimum macOS、macOS/arm64/application asset、policy 允许的签名状态、manifest/SHA256SUMS/asset 的 byte 数与 SHA-256。
3. 记录 artifact quarantine、xattr、DMG verify/mount 或 ZIP extraction、bundle identity、`codesign --verify --deep --strict`、`codesign -dv` 和 `spctl --assess` 原文。
4. 只用临时副本追加 byte，分别证明 artifact 的 SHA-256 校验失败，以及修改后的 app 被 `codesign` 拒绝。Release 原文件在运行前后重新计算 SHA-256。DMG 挂载中的 app 通常不继承 artifact 的 quarantine xattr；runner 会把 app byte-copy 到 staging，并把同一 marker 写到该临时副本，报告记录 `quarantine_source=dmg_artifact_marker_copied_to_staged_app`，原始 DMG 不变。
5. 通过正常 LaunchServices 首次打开。runner 不点击系统提示、不修改 Gatekeeper 设置、不使用绕过命令。操作者负责截图时点、系统提示文本和正常系统动作。
6. 在 `/Applications/Kshift.app` 安装、启动、记录进程与窗口信息、退出并卸载。任何失败都会停止后续步骤。
7. 记录 `log show --predicate 'subsystem == "com.apple.syspolicy"'`，生成 `report.json`、`README.md`、原始日志、截图和 `SHA256SUMS`。

`--apply-quarantine` 以外，runner 不修改输入资产。它只会删除自己创建的 `/Applications/Kshift.app` 和临时 staging 目录。

## 证据目录

| 文件 | 内容 |
| --- | --- |
| `report.json` | 机器可读的检查、状态、release/asset identity、quarantine、prompt、launch、install 和 tamper 结果 |
| `README.md` | 同一结果的 Markdown 摘要 |
| `commands.log` | 命令和退出码 |
| `logs/` | `codesign`、`spctl`、`hdiutil`、进程、窗口、syspolicy 等原文 |
| `screenshots/` | 首次打开提示、首次打开运行、安装后运行等原始截图 |
| `prompt-text.txt` | 操作者记录的 Gatekeeper / 系统安全提示原文 |
| `release-manifest.json` | 输入 manifest 的副本 |
| `SHA256SUMS.release` | 输入 Release checksum 文件的副本 |
| `SHA256SUMS` | 证据目录自身清单 |

状态含义：

| 状态 | 含义 |
| --- | --- |
| `blocked_by_preflight` | 主机不满足干净外部 Mac 前置条件；没有执行产品动作。 |
| `release_validation_failed` | 输入 release identity、hash、size、quarantine 或 policy 校验失败。 |
| `artifact_inspection_failed` | DMG/ZIP 不可验证、无法挂载/解压，或 app bundle 不唯一。 |
| `signature_validation_failed` | 原始 app 的 `codesign` 校验失败。 |
| `tamper_rejection_failed` | 临时篡改副本没有被 hash 或签名检查拒绝。 |
| `native_interaction_failed` | 正常系统提示后未启动、安装/退出/卸载失败。 |
| `native_evidence_incomplete` | 已启动，但窗口或 `syspolicy` 等必要原生证据未采集成功。 |
| `completed_pending_review` | 所有脚本步骤完成；仍需 Issue owner 人工评审，不能自动判 PASS。 |

## Issue #184 的最终判定

只有真实干净外部 Mac 运行生成的证据目录被人工审核，并确认以下内容后，Issue owner 才能更新 #184：

- 主机身份和清洁状态符合前置条件。
- 首次打开截图与 `prompt-text.txt` 对应当前 Stable 资产。
- `syspolicy` 日志与截图时序一致。
- 安装、启动、退出和卸载均完成。
- 原资产 hash 未变化，篡改副本被 hash 和签名校验拒绝。
- 报告没有把 `completed_pending_review` 改写成 PASS，也没有修改 Release 资产。

当前真实干净外部 Mac 结果仍为 **NOT RUN**。
