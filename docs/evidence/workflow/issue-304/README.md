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
| 真实 TLS / PostgreSQL | `imported_workflow_binding_tls_postgres_and_ffi`：使用 Core import、TLS server、shared Rust client、C ABI 和 PostgreSQL。覆盖普通 bearer、未导入、隐藏/缺失对象、跨项目/绑定、版本/新鲜度、权限撤销、会话过期、未确认、篡改。模拟提交成功后丢弃回执；同命令恢复原回执，不同命令并发仅一个注册成功。拒绝无部分业务写；服务端 GitHub probe 使用可控 fixture，无 GitHub 写入或 outbox。 |
| macOS Swift 与 Xcode | `KSHIFT_CARGO_OFFLINE=1 make swift-test`；`xcodebuild -project Kshift.xcodeproj -scheme Kshift-macOS -configuration Debug -destination 'platform=macOS' -derivedDataPath build/DerivedData build`：通过。Swift 套件 4 个既有环境/fixture 跳过；包含 journal 在重开后继续原命令、拒绝覆盖和 scope 隔离的测试。 |
| R0 / catalog / 平台边界 / reverse | 通过；61 capabilities / 39 RPCs；56 UI mappings；可选 Mermaid 未配置。 |
| fmt / Clippy / Buf | `cargo fmt --all -- --check`、相关 crate 的 `cargo clippy --offline --locked --all-targets -- -D warnings`、`buf lint`、`buf breaking --against '.git#ref=93d1d0d'`：通过。 |

## Before / After

原生 `NSHostingView` 运行同一驾驶舱入口，分别不注入及注入 macOS 绑定 adapter；另用合成 wire fixture 渲染生产预览面板。测试不发网络请求、不执行提交、不代替真人确认。

- [Before：无绑定入口](304-before.png)
- [After：macOS 绑定入口](304-after.png)
- [After：来源、授权与影响预览](304-preview.png)

复现：设 `KSHIFT_BINDING_VISUAL_DIR` 为预先创建的输出目录后运行 `swift test --filter WorkflowBindingVisualTests`。离屏测试窗口未返回可用的动态 AX 控件树；动态 AX、真人确认和实际配置的 GitHub 授权端到端留给 #295。没有部署生产服务、启用 #294 S3、合并或关闭 Issue。
