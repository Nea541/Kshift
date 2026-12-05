---
slug: /evidence/workflow/issue-304
title: macOS Workflow Repository Binding Evidence
type: report
status: active
updated: "2026-12-05"
keywords:
  - workflow
  - macOS
  - issue-304
description: Records the isolated repository binding transport and native visual checks for Issue 304.
---

# macOS Workflow Repository Binding Evidence

| 检查 | 结果 |
| --- | --- |
| Rust server/client/FFI/contract/MCP | PostgreSQL 18 隔离实例：`cargo test --offline --locked --no-fail-fast -p kshift-server -p kshift-client -p kshift-ffi -p kshift-contract -p kshift-mcp`：150 通过，1 个已有交互 fixture 忽略。 |
| 真实 TLS / PostgreSQL | Core import → TLS server → shared Rust client → PostgreSQL。覆盖两个真实导入项目/绑定的 Discussion 错配、权限/版本拒绝、重复与并发。同一命令提交后丢弃 ACK：新 Owner 和原账号的另一会话均拒绝；原操作者用原会话取回同一回执。旧 `CreateWorkflow` 仍能注册及重放已导入且可见的 Discussion，不签发新的绑定回执。真实 `apply_page` 与 TLS 提交按两个顺序交错；同步先到拒绝旧版本，绑定先到保留回执来源版本。 |
| C FFI 范围 | 在同一 TLS/PostgreSQL 测试中通过 C ABI 重放已提交回执。没有通过 FFI 单独运行列表 → 预览 → 首次提交（完整链路使用 shared Rust client）。GitHub probe 使用可控 fixture，无 GitHub 写入或 outbox。 |
| macOS Swift 与 Xcode | `KSHIFT_CARGO_OFFLINE=1 make swift-test`；`xcodebuild -project Kshift.xcodeproj -scheme Kshift-macOS -configuration Debug -destination 'platform=macOS' -derivedDataPath build/DerivedData build`：通过。Swift 套件 4 个既有环境/fixture 跳过；覆盖新会话无法打开原恢复记录、拒绝或未找到回执时保留记录，以及拒绝 actor/会话/workflow/command 不匹配的回执。 |
| R0 / catalog / 平台边界 / reverse | 通过；61 capabilities / 39 RPCs；56 UI mappings；可选 Mermaid 未配置。 |
| fmt / Clippy / Buf | `cargo fmt --all -- --check`、相关 crate 的 `cargo clippy --offline --locked --all-targets -- -D warnings`、`buf lint`、`buf breaking --against '.git#ref=93d1d0d'`：通过。 |

## Before / After

原生 `NSHostingView` 运行同一驾驶舱入口，分别不注入及注入 macOS 绑定 adapter；另用合成 wire fixture 渲染生产预览面板。测试不发网络请求、不执行提交、不代替真人确认。

- [Before：无绑定入口](304-before.png)
- [After：macOS 绑定入口](304-after.png)
- [After：来源、授权与影响预览](304-preview.png)

复现：设 `KSHIFT_BINDING_VISUAL_DIR` 为预先创建的输出目录后运行 `swift test --filter WorkflowBindingVisualTests`。离屏测试窗口未返回可用的动态 AX 控件树；未运行真人确认和实际部署的 GitHub 授权流。合并后由 #304 Owner 先完成本项交付验收、证据和关闭门禁，#295 再做整个 Feature 终验（包括真人、动态 AX 与实际授权场景）。本 PR 不部署、不启用 #294 S3、不合并或关闭 Issue。
