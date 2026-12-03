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

结论：仓库提供可在真实干净外部 Mac 上执行的审计 runner。开发机、CI runner、本机托管 VM 或伪造的 quarantine marker 不能替代 Issue 要求的外部主机和自然下载链路。runner 生成 `completed_pending_review` 时仍不表示 Issue #184 PASS。

## 前置条件

目标主机必须满足以下条件：

- 是未参与 Kshift 开发的外部物理 Mac；runner 要求一份[机器绑定 attestation](gatekeeper-host-attestation.example.json)，其中声明 `physical_external`、非开发机、非 CI、非 VM，并匹配本机 UUID、serial 和 model。
- runner 用户是登录图形会话的普通用户，不能使用 `sudo` 运行 runner。
- `CI`、`GITHUB_ACTIONS` 等 CI 环境变量不存在，`kern.hv_vmm_present=0`。
- 未安装 Xcode 或 Command Line Tools。
- `security find-identity -v -p codesigning` 成功返回 0 个有效身份；命令失败不能当成 0 个身份。
- `/Applications/Kshift.app`、`~/Applications/Kshift.app` 和运行中的 Kshift app 均不存在。
- `spctl --status` 返回 `assessments enabled`。runner 不修改该设置。
- Terminal 已获得截屏权限；运行前关闭无关应用。attestation 必须声明屏幕无无关敏感内容，每张保留截图仍需操作者逐张确认。
- 已通过 Safari/Chrome 等**浏览器自然下载**当前 Stable 的 DMG 或 ZIP、`release-manifest.json` 和 `SHA256SUMS`。
- 已通过 Finder 自然打开 DMG 并通过挂载卷中的 app，或通过 Finder 自然解压 ZIP；`--app` 指向该系统动作产生的 app。runner 不使用手工 quarantine、`xattr -w` 或 runner staging app 伪装自然下载。

## 执行

DMG 示例：

```bash
scripts/run-macos-gatekeeper-acceptance.sh \
  --artifact "$HOME/Downloads/kshift-0.2.0-macos-arm64.dmg" \
  --app "/Volumes/Kshift 0.2.0/Kshift-macOS.app" \
  --manifest "$HOME/Downloads/release-manifest.json" \
  --sha256sums "$HOME/Downloads/SHA256SUMS" \
  --host-attestation "$HOME/Downloads/kshift-host-attestation.json" \
  --policy release/policy.json \
  --expected-tag v0.2.0 \
  --evidence-dir "$HOME/Downloads/kshift-gatekeeper-evidence"
```

ZIP 示例：

```bash
scripts/run-macos-gatekeeper-acceptance.sh \
  --artifact "$HOME/Downloads/kshift-0.2.0-macos-arm64.zip" \
  --app "$HOME/Downloads/Kshift-macOS.app" \
  --manifest "$HOME/Downloads/release-manifest.json" \
  --sha256sums "$HOME/Downloads/SHA256SUMS" \
  --host-attestation "$HOME/Downloads/kshift-host-attestation.json" \
  --policy release/policy.json \
  --expected-tag v0.2.0 \
  --evidence-dir "$HOME/Downloads/kshift-gatekeeper-evidence"
```

`--evidence-dir` 必须不存在。DMG 和 ZIP 均可；一次运行验证一个自然下载应用资产。

如果 artifact 没有浏览器产生的 `com.apple.quarantine`，runner 直接 `natural_quarantine_required` 失败。没有“模拟 quarantine”开关。DMG 必须已经由 Finder 挂载，并且 `--app` 位于该 artifact 的挂载点；ZIP app 必须保留自然 quarantine xattr。runner 仍会把 ZIP 解到临时目录，只用于与自然 app 做 byte-tree 对比，不会启动临时 app。

只检查主机是否合规、不执行产品动作：

```bash
scripts/run-macos-gatekeeper-acceptance.sh \
  --preflight-only \
  --policy release/policy.json \
  --host-attestation "$HOME/Downloads/kshift-host-attestation.json" \
  --evidence-dir "$HOME/Downloads/kshift-gatekeeper-preflight"
```

开发机预期以 `blocked_by_preflight` 退出。当前开发机安装 Xcode、存在开发签名身份并保留 Kshift app，因此只能执行 mock/negative tests，不能执行 native acceptance。

## Runner 行为

1. 校验 Darwin、arm64、活动 GUI session、非 root、Gatekeeper enabled、非 CI、`kern.hv_vmm_present=0`、硬件身份、机器绑定 external-host attestation、无开发工具、无开发签名身份、无 Kshift 残留和截屏能力。`security`、`lsappinfo` 或进程 inventory 命令失败均 fail closed。
2. 校验 manifest schema、Stable channel、promoted status、tag、source commit、严格 `X.Y[.Z]` minimum macOS、macOS/arm64/application asset、policy 签名状态、manifest/SHA256SUMS/asset 的 byte 数与 SHA-256。
3. 只接受自然浏览器 quarantine。记录 quarantine hash、xattr 名称、DMG natural mount 或 ZIP natural extraction 证明；不写 runner quarantine，也不启动 runner 解压/复制出来的 app。
4. 用 `/usr/bin/file` 和内置 Mach-O header parser 验证 thin 64-bit arm64 executable，不调用 `lipo` 或其他 Apple developer-tool shim。再验证 bundle identity、`codesign --verify --deep --strict`、`codesign -dv` 和 `spctl --assess`。
5. `spctl` 使用签名状态的显式期望：`ad-hoc -> reject`，`signed|notarized -> allow`。结果不匹配直接 `gatekeeper_behavior_unexpected`。
6. 只用临时副本追加 byte，分别证明 artifact 的 SHA-256 校验失败，以及修改后的 app 被 `codesign` 拒绝。Release 原文件在运行前后重新计算 SHA-256。
7. 通过正常 LaunchServices 首次打开自然 app。runner 不点击系统提示、不修改 Gatekeeper 设置、不使用绕过命令。ad-hoc 必须观察到 blocked 提示；`unexpected`、`allowed`、未出现提示或只靠成功启动都不能通过。
8. 精确关联 PID、bundle ID 和实际进程路径；ZIP AppTranslocation 路径必须仍以同一 app bundle/executable 结尾。退出只接受成功的 AppleEvent quit 和进程消失，SIGTERM fallback 不作为 clean exit。
9. 首次运行和安装后运行截图必须成功，并由操作者逐张确认只包含预期界面和无无关敏感内容；未确认截图会从证据目录删除。
10. 在 `/Applications/Kshift.app` 安装、启动、记录进程/窗口、退出并卸载。任何失败都会停止后续步骤。
11. `log show --start <run-start> --info --debug --style compact --predicate 'subsystem == "com.apple.syspolicy"'` 必须返回非空 policy event line，并与 bundle/artifact/executable 关联；无事件或不能完成明确人工关联时 `native_evidence_incomplete`。
12. 生成脱敏的 `report.json`、`README.md`、文本日志、截图和 `SHA256SUMS`。原始 `launchctl print`、security identity inventory、host serial/UUID、environment 和完整 xattr value 不进入证据目录；home/host 文本会替换为占位符。

## 证据目录

| 文件 | 内容 |
| --- | --- |
| `report.json` | 机器可读的 checks、host fingerprint、attestation、release identity、quarantine provenance、PID/path、spctl、syspolicy、screenshot confirmation 和 tamper 结果 |
| `README.md` | 同一结果的 Markdown 摘要 |
| `commands.log` | 已替换 home/staging/evidence 路径的命令和退出码 |
| `logs/` | 脱敏后的 `codesign`、`spctl`、hdiutil、进程、窗口几何和 syspolicy 文本 |
| `screenshots/` | 操作者确认后的首次打开提示、首次运行和安装后运行截图 |
| `prompt-text.txt` | 操作者记录的 Gatekeeper / 系统安全提示原文 |
| `external-host-attestation.summary.json` | 机器绑定 attestation 的脱敏摘要；不含 serial/UUID 明文 |
| `release-manifest.json` | 输入 manifest 的副本 |
| `SHA256SUMS.release` | 输入 Release checksum 文件的副本 |
| `SHA256SUMS` | 证据目录自身清单 |

状态含义：

| 状态 | 含义 |
| --- | --- |
| `blocked_by_preflight` | 主机、attestation、CI/VM、工具或 inventory 不满足干净外部 Mac 前置条件；没有执行产品动作。 |
| `natural_quarantine_required` | artifact/app 没有自然浏览器 quarantine，或发现 runner-applied marker。 |
| `natural_mount_required` | DMG 不是 Finder 自然挂载，或 `--app` 不在该 artifact 的挂载点。 |
| `release_validation_failed` | 输入 release identity、严格版本、hash、size 或 policy 校验失败。 |
| `artifact_inspection_failed` | DMG/ZIP 不可验证、ZIP app byte-tree 不匹配、bundle 不唯一或不是 thin arm64 Mach-O。 |
| `signature_validation_failed` | 原始 app 的 `codesign` 校验失败。 |
| `gatekeeper_behavior_unexpected` | `spctl` 或首个系统提示不符合签名状态的显式期望。 |
| `tamper_rejection_failed` | 临时篡改副本没有被 hash 或签名检查拒绝。 |
| `screenshot_review_failed` | 截图为空或操作者未确认其只包含预期内容。 |
| `native_interaction_failed` | 正常系统提示后未启动、未 clean quit、安装/卸载失败。 |
| `native_evidence_incomplete` | 进程、窗口、PID/path、截图或非空且可关联的 syspolicy 证据不完整。 |
| `completed_pending_review` | 所有脚本步骤完成；仍需 Issue owner 人工评审，不能自动判 PASS。 |

## Issue #184 的最终判定

只有真实干净外部 Mac 运行生成的证据目录被人工审核，并确认以下内容后，Issue owner 才能更新 #184：

- 主机身份、attestation、非 CI/VM 和屏幕清洁声明符合前置条件。
- artifact/app 来自浏览器自然下载和 Finder 自然打开；没有 runner-applied quarantine。
- 首次打开截图与 `prompt-text.txt` 对应当前 Stable 资产，且符合签名状态期望。
- 非空 `syspolicy` event 与 bundle/artifact/executable 或明确人工说明关联。
- 进程 PID/path、窗口和截图均对齐，退出为 clean AppleEvent。
- 安装、启动、退出和卸载均完成。
- 原资产 hash 未变化，篡改副本被 hash 和签名校验拒绝。
- 报告没有把 `completed_pending_review` 改写成 PASS，也没有修改 Release 资产。

当前真实干净外部 Mac 结果仍为 **NOT RUN**。
