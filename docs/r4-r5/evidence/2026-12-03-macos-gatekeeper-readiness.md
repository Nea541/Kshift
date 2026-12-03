---
slug: "/docs/r4-r5/evidence/2026-12-03-macos-gatekeeper-readiness"
title: "macOS Gatekeeper readiness evidence"
type: "report"
status: "review"
updated: "2026-12-03"
owner: "@wyz541"
keywords:
  - macOS
  - Gatekeeper
  - Issue 184
  - readiness
  - negative evidence
description: "记录 Issue #184 runner 的开发机 readiness tests 和 release fixture 校验；真实干净外部 Mac 验收仍为 NOT RUN。"
---

# macOS Gatekeeper readiness evidence

Issue: [#184](https://github.com/wyz541/Kshift/issues/184)

结论：runner、release identity 校验、篡改拒绝和 preflight fail-closed 已在开发机验证。开发机不是干净外部 Mac，因此首次打开、系统提示、安装、启动、退出、卸载和 `syspolicy` 真机证据仍为 **NOT RUN**。

## 开发机 preflight

命令：

```bash
scripts/run-macos-gatekeeper-acceptance.sh \
  --preflight-only \
  --policy release/policy.json \
  --host-attestation <machine-bound-attestation.json> \
  --evidence-dir <temporary-absent-directory>
```

实际结果：exit `3`，`status=blocked_by_preflight`，`acceptance_result=not_decided`，没有执行产品动作。Attestation 是机器绑定测试 fixture；它通过自身格式/硬件检查，但开发工具、签名身份和 Kshift 残留仍独立导致阻断，不能把 fixture 当作外部主机验收。

| 检查 | 结果 | 实际观察 |
| --- | --- | --- |
| 硬件身份 / hardware profile | PASS | MacBook Pro M1 Max，macOS 27.0.1，arm64；UUID/serial/model 只保存为 fingerprint |
| 非 CI / 非 VM / local attestation | PASS | 无已知 CI env；`kern.hv_vmm_present=0`；测试 attestation 与本机硬件绑定 |
| External-owner receipt | FAIL | 开发机没有真实 `@wyz541` immutable GitHub receipt；报告输出 attestation/host hashes，供真实主机走 receipt 流程 |
| Darwin / arm64 / 非 root / GUI user | PASS | 活动 console user，无需 sudo |
| Gatekeeper | PASS | `spctl --status` 为 `assessments enabled` |
| 无开发工具 | FAIL | 存在 `/Applications/Xcode.app/Contents/Developer` |
| 无开发签名身份 | FAIL | `security find-identity -v -p codesigning` 返回 2 个有效身份 |
| 无 Kshift 残留 | FAIL | `<home>/Applications/Kshift.app` 和运行中的 `com.wyz541.kshift.mac` 均存在 |

机器可读的脱敏摘要见 [`2026-12-03-macos-gatekeeper-preflight.json`](2026-12-03-macos-gatekeeper-preflight.json)。原始临时截图、用户名和进程 ID 未提交。

## Runner readiness tests

命令：

```bash
./scripts/test-macos-gatekeeper-acceptance.sh
```

实际结果：**59/59 PASS**。

- 严格 `X.Y[.Z]` 版本解析拒绝 `14.hello`、`14..2`、`14.0.0.0.1` 等 malformed 值。
- 机器绑定 attestation 要求 physical external、非开发、非 CI、非 VM 和自然浏览器/Finder provenance；CI、VM、错 serial、手工 quarantine 声明均 fail closed。
- External-owner receipt 是纯 JSON structured approval，必须由 `wyz541` 发布、未编辑、24 小时内，并逐字节匹配 runner 生成 canonical controlled-approval JSON，绑定 issue、attestation SHA-256、host fingerprint、nonce 和 approval window；错误作者、编辑、错 hash/nonce、stale receipt、显式 deny、带额外 rationale 的 approval-shaped denial、引用 token 的拒绝文本和 duplicate action keys（两种顺序）均 fail closed。
- 测试分别验证 copied artifact/app 在 mutation 前通过 hash/trust-anchor/tree/codesign baseline；pre-corrupted copies 被归类为 `tamper_baseline_failed` gate error，不会被计作成功 tamper rejection。只有 baseline 通过后才接受预期 SHA-256/signature-integrity 失败。
- Natural quarantine 使用 4 位 hex flags、hex timestamp、受控 browser agent 和合法 UUID；拒绝 decimal timestamp、`sharingd`、runner token，ZIP app 只额外接受 `com.apple.archiveutility`。
- `security find-identity` 命令失败、`lsappinfo`/process inventory 命令失败均 fail closed，不再把命令失败当成 0 个身份或 0 个残留。
- `spctl` 期望显式绑定签名状态：ad-hoc 的 exit 3 才是 reject；exit 127/工具错误 fail closed，不冒充 policy reject。
- syspolicy JSON 必须包含实际 `syspolicyd` `logEvent`，同一 event 的 timestamp、PID、subsystem 和 bundle/artifact/executable message identity 同时成立；header-only、非 event 字段中的 bundle 或人工 note 不被当成 PASS。
- 内置 Mach-O header parser 接受 thin arm64 execute，拒绝 x86_64 header；公开 `v0.2.0` 的真实 executable 也返回 `Mach-O 64-bit executable arm64` 并通过 parser。分析链不调用 `lipo`。
- DMG mount correlation 把 app 绑定到 artifact 的精确挂载点；Finder provenance 由 immutable receipt 记录，错误挂载点 fail closed。
- PID/path 只接受精确 app 路径，首次运行额外允许严格 macOS AppTranslocation；window JSON 必须绑定同一 PID 和 bundle，安装阶段只接受精确 `/Applications/Kshift.app` executable。
- 截图/free text 先写 private staging，确认后才发布；显式 INT/TERM handler 与 verification-test SIGTERM 中断路径均删除 partial logs/images/free text，只保留安全 `interrupted_or_failed` report/README/checksum。截图还需显式操作者确认；只接受 clean AppleEvent exit，SIGTERM 不通过。
- Release trust anchor 固定 tag、manifest、policy、artifact digest/size；runner 代码进一步固定 anchor SHA-256 `a26c70e...`，不可由 CLI 换路径且测试验证不存在 caller override。错误 anchor digest fail closed。
- 有效 Stable fixture 先通过 manifest、policy、byte count 和 SHA-256 基线，再用临时副本证明以预期 SHA-256 mismatch 失败；codesign tamper 只接受签名完整性失败，不接受 command/tool failure。
- 同文件名临时副本追加 byte 后，以 `SHA-256 mismatch` 失败。
- 缺少 `SHA256SUMS` 时 fail closed。
- `--expected-tag` 不匹配时 fail closed。
- 临时 app copy 修改后 hash 发生变化。
- 公开 `v0.2.0` app 的临时 copy 追加 byte 后，`codesign --verify --deep --strict` 从原件的 exit 0 变为 exit 1，报 `main executable failed strict validation`；脱敏原文见 [`2026-12-03-macos-gatekeeper-codesign-tamper.txt`](2026-12-03-macos-gatekeeper-codesign-tamper.txt)。
- 开发机 `--preflight-only` 写出 `report.json`、receipt request 和 `SHA256SUMS`，并以 `blocked_by_preflight` 退出。

这些是 readiness tests，不是 clean-host Gatekeeper 验收，也不能替代 skipped live/native checks。

## 当前 Stable 输入校验

使用公开发布的 `v0.2.0` ZIP、`release-manifest.json` 和 `SHA256SUMS` 在临时目录执行同一 library 校验：

```text
PASS real_v0.2.0 tag=v0.2.0
sha=971d25da1b0486cb0368793259fb56670058b06db3fa40a6b9e3ee7c028062cb
size=7237080
```

该检查只证明 release identity、policy、size 和 checksum 相互匹配，不是 Gatekeeper 真机结果。随后使用同一下载内容验证 `release/gatekeeper-approved-release.json` trust anchor：tag、manifest、policy、artifact digest 和 size 全部匹配，anchor SHA-256 为 `a26c70e1201fb8c94c122bbab334188c20edb7d64eb7b6a805e78212fc5b9d1b`。下载的临时资产已删除。

## NOT RUN

以下全部需要在真实、干净的外部 Mac 上执行：

- 首次打开和 Gatekeeper / 系统安全提示截图。
- 系统提示原文、`spctl --assess` 和同-event `syspolicy` 日志关联。
- `/Applications/Kshift.app` 安装、启动、退出和卸载。
- 真实截屏、PID/路径、进程、窗口和非空可关联 `syspolicy` event。
- 真实自然 DMG mount / ZIP extraction quarantine provenance。
- 真实 app copy 的 `codesign` 篡改拒绝。

因此 #184 状态仍为 **OPEN / Blocked**，不能把本页的 readiness 结果写成 Gatekeeper PASS。
