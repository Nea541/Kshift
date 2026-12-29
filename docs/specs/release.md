---
slug: /specs/release
title: KS-RELEASE Kshift 质量与发布规范
type: standard
status: active
updated: "2026-12-29"
owner: "@wyz541"
keywords:
  - 质量门禁
  - Release
  - 签名
  - provenance
  - 回滚
description: 定义 Kshift 的 Rust 质量门禁、Release JSON Schema、单一 orchestrator、Draft Promote 和回滚规则。
---

# KS-RELEASE Kshift 质量与发布规范

> 结论：一个版本只使用一个标签、一个 manifest 和一个 GitHub Release。平台 workflow 只构建和验证。单一 orchestrator 只提升已验证的同一个 Draft。

## 1. 适用范围

本 Spec 约束 Rust 质量门禁、Release JSON Schema、Release manifest、fragment、Draft、Promote、签名、provenance 和回滚。

UI 门禁见 [KS-UI](ui.md)。数据库和备份证据见 [KS-OPS](operations.md)。协议兼容规则见 [KS-ARCH](architecture.md)。

## 2. Rust 质量门禁

- `QA-RUST-001`：使用 `rust-toolchain.toml` 固定 toolchain。
- `QA-RUST-002`：提交并校验 `Cargo.lock`。
- `QA-RUST-003`：`cargo fmt --check` 通过。
- `QA-RUST-004`：`cargo clippy --all-targets --all-features -- -D warnings` 通过。
- `QA-RUST-005`：单元测试通过。
- `QA-RUST-006`：PostgreSQL 集成测试通过。
- `QA-RUST-007`：`buf lint` 通过。
- `QA-RUST-008`：buf breaking-change 检查通过。
- `QA-RUST-009`：`cargo deny check advisories bans licenses sources` 通过。
- `QA-RUST-010`：生成代码必须可重现。
- `QA-RUST-011`：Release 必须包含依赖 SBOM。

## 3. Release 合同

| 合同 | 文件 | 版本 |
| --- | --- | --- |
| Release manifest | [`release-manifest.schema.json`](../../schemas/release-manifest.schema.json) | `1` |
| Release fragment | [`release-fragment.schema.json`](../../schemas/release-fragment.schema.json) | `1` |

- `CTR-006`：JSON Schema 只允许兼容扩展。
- `CTR-007`：Release fixture 必须通过 schema 校验。

详细规则见 [Release Contract](../contracts/release-v0.1.md)。

## 4. 单一写入者和 Promote

下图展示单一写入者的发布流程。

```mermaid
flowchart TD
  C["Release candidate"] --> B["macOS / iOS / Server fragments"]
  B --> V{"Manifest and gates"}
  V -- "失败" --> C
  V -- "通过" --> D["Draft Release"]
  D --> G{"Signature / install / digest"}
  G -- "失败" --> D
  G -- "通过" --> P["Promote same Draft"]
```

- `REL-001`：一个版本只使用一个标签、一个 manifest 和一个 GitHub Release。
- `REL-002`：所有平台资产使用同一 source commit。
- `REL-003`：平台 workflow 只构建和验证，不写 Release。
- `REL-004`：`Nea541/Kshift` 是唯一发布权威仓库；只有该仓库 `main` 的 release orchestrator 可以写 Release。既有标签、资产和下载入口不迁移（[#173](https://github.com/wyz541/Kshift/issues/173)，DEC-020；canonical name 决策见 [#557](https://github.com/Nea541/Kshift/issues/557)）。
- `REL-005`：Draft 验证通过后只提升同一个 Draft。`verify-draft` 必须将全部 GitHub Release 附件的名称、大小及 SHA-256 写入同一 workflow run 的独立 artifact，并固定该清单的摘要；附件包括 manifest 未列出的 fragment、发布证据及 `SHA256SUMS`。审批后、任何改写或上传之前，Promote 必须核对固定清单和 manifest 摘要、重新校验 manifest 所列资产，并比较实际下载的完整附件集。清单缺失，或附件新增、缺失、不匹配时不得提升。
- `REL-006`：已发布标签和同名 Stable 资产禁止覆盖。
- `REL-007`：Stable 禁止包含 debug 或 unsigned application 资产。macOS Stable 允许通过 `codesign` 验证的 `ad-hoc` 签名；Developer ID 和 notarization 可选，不是 Promote 的必需条件。
- `REL-008`：Promote 必须在受保护的 `release` environment 获得配置的真人 Release manager 的批准。仓库只有一个 owner 且 owner 在 Issue 中明确决策时，允许该 owner 作为配置 reviewer 批准其触发的 `prepare` / `promote`，不要求第二位真人；当前 `Nea541` 为唯一配置 reviewer（[#557](https://github.com/Nea541/Kshift/issues/557)）。环境必须保持 required reviewers、允许配置 reviewer 审批自身触发运行（`prevent_self_review=false`），并禁止管理员直接绕过（`can_admins_bypass=false`）。
- `REL-009`：macOS 和 iOS 的最低系统版本必须写入 manifest 和 Release notes。
- `REL-011`：Windows 资产仅可进入 Preview。Windows Stable 签名与分发未获批准，不得列入 Stable 资产、平台或签名白名单。将来开启须有新的 Research/Task 决策、实际签名和安装生命周期验证，并更新 policy（[#173](https://github.com/wyz541/Kshift/issues/173)，Windows C）。
- `REL-010`：Release 必须包含 SHA-256、SBOM、provenance、attestation 和 gate 证据。
- `REL-012`：没有 Apple Developer Program 分发环境时，iOS 只允许作为内部测试构建，不得成为 Stable required platform 或 Stable 资产。新增 iOS Stable 分发能力必须通过新的 Research/Task 决策并更新 policy。
- `REL-013`：Stable 的 server 和 macOS 运行时 gate 必须由机器可读证据驱动。证据必须绑定平台独立的 `kshift-runtime-inputs-v1` 源码输入摘要；证据 host 上还必须校验实际二进制或应用摘要。平台 workflow 重建制品时使用 portable 校验：源码输入摘要、版本和平台构建身份必须一致，具体 CI 制品摘要由 fragment 独立记录。证据缺失、输入不匹配、身份不匹配或 gate 不完整时，平台 workflow、merge 和 Promote 必须 fail closed。
- `REL-014`：Stable runtime evidence 固定保存在 `release/evidence/server-runtime.json` 和 `release/evidence/macos-runtime.json`，并作为对应 fragment 的 `evidence` 资产进入 Draft。平台 workflow 不得把 `skipped` 改写为 `passed`。
- `REL-015`：Client update feed 只能读取已 Promote 的 Stable Release；Preview 不得占用 Stable latest。自动检查在应用启动、回到前台、打开自动更新开关及距上次持久化检查至少 50 分钟后触发，用户可在 Settings 关闭自动检查和后台准备；关闭后立即取消自动检查、待执行的后台下载、重试和已安排的自动安装并清理暂存，但仍保留显式手动检查。自动更新开启时，找到可用 Stable 版本必须直接从 checking 进入后台下载，不得停留在需要手动下载的 available 中间态；下载状态必须以真实进度或字节数更新 UI，并在失败后按 1 分钟 / 10 分钟 / 1 小时退避重试，共 4 次尝试（测试可注入零延迟），重试必须尽可能复用已下载字节或断点续传数据，耗尽后回退到可重试的手动入口。下载、校验、解压、签名验证与安装准备必须在后台执行，不得阻塞主线程或弹出模态提示。下载验证完成后，macOS 可自替换 `.zip` 必须持久化 manifest、已验证载荷与 quiet install 计划，并在用户自然退出或应用无可见窗口且空闲 60 秒后自动安装；等待期间重新打开窗口必须取消本次空闲安装并继续等待，窗口打开期间不得强制退出。显式“立即重启安装”复用同一计划且不得产生重复 helper。待安装更新必须跨正常和异常退出保留，下次启动直接从持久化载荷恢复 `.ready` 与安装计划，不得因最近检查时间吞掉更新，也不得重复下载；新版本已安装、自动更新关闭、更新被撤下或不兼容时必须清理旧暂存。更新结果、上次检查时间、进度和暂存元数据只保存在客户端本地，不改变项目、任务或 Workspace 数据。
- `REL-016`：自动下载和 macOS 自替换必须按当前平台、架构、最低系统版本和允许的签名状态选择 manifest 资产；后台下载必须流式写入客户端本地更新暂存目录，任何解压或替换前必须校验精确字节数与 SHA-256，替换前还必须校验解压后的 `.app` bundle identifier、版本与代码签名。只有当前应用是位于可写安装位置的非 DerivedData、非 `Kshift Dev` `.app` 且更新资产为 `.zip` 时才允许 quiet install；准备阶段只验证并铺陈更新，不得在用户仍有可见窗口或正在工作时替换或强制退出。quiet install 必须监听自然退出与窗口生命周期：自然退出时启动等待当前 PID 的 helper 完成替换，且不额外拉起用户未要求的窗口；最后可见窗口关闭并连续 60 秒无可见窗口时可自动替换并退出旧进程，用户重开窗口必须取消；手动“立即重启安装”立即应用并启动新版本。helper 必须保留旧 `.app` 备份、原子替换、启动或替换失败时回滚旧 `.app`；准备、自然退出与立即安装共用单一计划，禁止重复 helper。Debug、DerivedData、只读位置、`.dmg`、`.pkg` 或校验失败时必须保持当前应用可用，取消并清理暂存内容，回退到已签名安装程序或发布页且明确显示原因，不得伪造自动安装成功。iOS 不得下载或安装应用二进制；更新动作只能打开 manifest 指定的已批准 App Store / TestFlight 分发 URL。更新检查、下载和安装不得上传项目/任务/Workspace 数据；取消、离线、校验失败或安装器拒绝都必须保留当前已安装版本、清理失效计划并提供可重试入口。
- `REL-017`：iOS 客户端不得下载或安装应用二进制；更新动作只能打开 manifest 指定的已批准 App Store / TestFlight 分发 URL。更新检查、下载和安装不得上传项目/任务/Workspace 数据；取消、离线、校验失败或安装器拒绝都必须保留当前已安装版本和可重试入口。
- `REL-018`：Release 构建必须在保持候选源码、签名、runtime evidence、manifest、fragment、checksum、SBOM、attestation 和 same-Draft Promote 合同的前提下，并行执行相互独立的编译任务并缓存可复用编译产物。缓存键必须绑定 runner/Xcode、Rust toolchain、target/profile、架构和锁定依赖；缓存只允许复用构建中间对象与第三方依赖，不得生成或替代本次 Manifest、fragment、checksum、SBOM、attestation 或 runtime evidence；缓存缺失、损坏或键不匹配时必须透明回退到完整冷构建，构建结果不得依赖缓存命中。

DEC-022 的决策见 [#173](https://github.com/wyz541/Kshift/issues/173)，配置回读和审批演练见 [#183](https://github.com/wyz541/Kshift/issues/183)。当前仓库由 `Nea541` 作为唯一配置 release reviewer；[#557](https://github.com/Nea541/Kshift/issues/557) 明确单一 owner 足以批准发布，执行 `prepare` / `promote` 时保持 `prevent_self_review=false` 且 `can_admins_bypass=false`。

平台 workflow 使用 `contents: read`。平台 workflow 只上传 fragment。release orchestrator 的 `prepare`、`verify-draft` 和 `promote` 均在受保护的 `release` environment 中运行；`verify-draft` 需要 `contents: write` 才能读取 Draft Release 资产，但只能下载、校验并上传 workflow artifact，不得修改 Release；`promote` 才允许提升 Draft。

## 5. 通道和回滚

| 通道 | 版本格式 | GitHub Release | Stable 资产 |
| --- | --- | --- | --- |
| Preview | `0.x.y-preview.n` | Prerelease | 不适用 |
| Stable | `x.y.z` | 正式 Release | 必须符合 policy 允许的签名状态 |

- 仅开放 Preview 与 Stable 两个发布通道。`hotfix` 保留为 v1 schema 兼容值，不得通过发布工作流 prepare、verify-draft 或 Promote；启用前须经新决策并验证同等级门禁和已安装客户端更新兼容性（[#173](https://github.com/wyz541/Kshift/issues/173)，DEC-021）。
- Update feed 只读取 Stable Release；Preview 不得占用 Stable latest。
- 已发布 Stable 的修复发布为新的 `stable` patch。首轮试用不设业务阈值不改变任何工程发布门禁；复盘见 [KS-CORE §3.1](core.md#31-p0-用户场景)。
- 已发布 Stable 的回滚使用新 patch Release。
- 回滚禁止移动已发布标签。
- 回滚禁止覆盖同名 Stable 资产。
- 失败 Draft 不提升。修复后重新准备 Draft。

## 6. Release 证据

Release 必须保留以下证据。

- Draft 和 Promote 的 workflow run ID，以及同一 Promote run 的审批前附件清单 artifact 名称与摘要。
- Manifest、fragment、checksums、SBOM 和 attestation。
- 平台构建日志和 gate 结果。
- runtime evidence 的源码输入摘要、制品摘要、目标主机、PostgreSQL 版本和逐 gate 观测结果。
- macOS 安装、升级、卸载和回滚记录。
- iOS 内部测试构建和模拟器记录（仅保留为非 Stable 证据；没有时写明原因）。
- Windows 安装、升级、卸载和回滚记录。Windows 首版只要求 Preview 通道记录。
- Server 启动、健康、日志和恢复记录。
- PostgreSQL 版本、schema 和 migration digest。
- 备份和恢复演练记录。
- 并发、revision gap 和 2 倍负载结果。
- UI 复用、Liquid Glass、无障碍和性能记录；证据必须来自候选源码和候选制品。
- GitHub `release` environment 的批准记录：关联 run ID，并记录实际 reviewer 和批准时间；workflow 触发者不能替代审批人记录。

触发账号、无法追溯到实际审批的 manifest 字段或 `release/policy.json` 的 `decision_status` 均不能替代 environment 审批记录。

## 7. 验收入口

- Release 单元测试：`node --test release/test/release.test.mjs`
- 构建性能与缓存合同：`node --test release/test/release.test.mjs` 与 `zsh -n release/platform/*.sh`
- Release 检查：`./scripts/check-r4-r5.sh`
- Schema 检查：`./scripts/check-r0.sh`
- 迁移来源：[ADR-0007](../adr/0007-github-release-orchestrator.md)

## 8. 变更和回滚

改变 Release 通道、manifest、fragment、Promote 或 Stable 回滚规则时，必须先建立 Research 或 Task Issue。

回滚使用 Git 中上一版 Active Spec。已发布 Release 的修复使用新 patch Release。禁止回退标签或覆盖资产。
