---
slug: /evidence/issue-206-token-lifecycle
title: Issue 206 本地凭据生命周期验证
type: report
status: active
updated: "2026-12-01"
owner: "@wyz541"
keywords:
  - TLS
  - 凭据轮换
  - 撤销
  - 验收证据
description: 记录非生产 PostgreSQL/TLS 环境的凭据轮换、撤销和订阅终止验证结果，不包含秘密。
---

# Issue 206 本地凭据生命周期验证

- 追踪：[Issue #206](https://github.com/wyz541/Kshift/issues/206)、[DEC-017 / #173](https://github.com/wyz541/Kshift/issues/173)、[KS-OPS](../specs/operations.md#4-安全与隐私)、[运行手册](../runbooks/local-bearer-tokens.md)。未更改 gRPC wire contract。
- 环境：macOS arm64、本机隔离 PostgreSQL `18.6`、loopback 上的真实 `kshift-server serve` 进程。进程间使用临时 CA 签发的 TLS 证书和每个身份独立生成的随机凭据；未连接生产服务。测试自身有 deadline，并在更短的窗口内断言订阅结束。

| 场景 | 实际结果 |
| --- | --- |
| 初次加载 | 实际读取由测试服务进程有效 UID 持有的精确 `0600` 文件；可使用经 CA 验证的 TLS，明文连接不能调用 RPC。 |
| 请求及订阅鉴权 | 有效凭据读取授予的项目且收到事件；无效凭据和已禁用用户的凭据均为 `UNAUTHENTICATED`；跨项目读和订阅均为 `PERMISSION_DENIED`。 |
| 常规轮换 | 旧 token 的打开订阅先收到事件；`SIGTERM` 后在自身 RPC deadline 前收到 EOF，旧进程正常退出。原子替换文件并重新启动，旧 token 的读请求及新订阅被拒；新 token 读取并可订阅。同实例的另一用户仍可认证。 |
| 撤销 | 使用新 token 已打开的订阅随停服结束；删除摘要并重启，撤销 token 的读和重新订阅均失败。撤销最后一条凭据后服务仍启动，但拒绝所有应用凭据。 |
| 失败时保持关闭 | `0644`、`0400`、group 可写父目录、符号链接、重复用户条目和无效 JSON 分别使真实 `serve` 进程非零退出，端口未监听。 |
| 脱敏 | 测试扫描所有运行的 stdout/stderr（含 trace 和故意把合成秘密放入错误字段的解析失败），未发现任何测试 token 或完整摘要。证据仅保留断言结果，不复制认证文件、原始日志或临时证书密钥。 |

## 命令与覆盖边界

- 以 `989854d` 为基线重新运行 `cargo test --locked --workspace`：161 项通过、无失败或忽略。设置 `TEST_DATABASE_URL` 和 `KSHIFT_TEST_DATABASE_URL` 指向专用临时集群；实际执行 Rust workspace、服务 PostgreSQL 集成、Plan Store PostgreSQL 持久化、CLI/Core/gRPC/FFI 一致性及 `token_lifecycle_over_tls_with_process_restart`。Plan Store 使用本机 PostgreSQL 等价测试入口，未走 Docker wrapper（本机 Docker daemon 未运行）。
- `cargo fmt --all -- --check`、`cargo clippy --workspace --all-targets --all-features -- -D warnings`、`buf format -d`、`buf lint`：通过。
- `./scripts/check-r0.sh`：通过；可选 Mermaid 解析因未设置 `MERMAID_EXTRACTOR` 而跳过。
- Capability catalog、UI capability boundaries 和 `bash scripts/test-cli-contract.sh`：通过；受测认证路径使用既有 `project.snapshot` / `event.watch`，未变更能力或 UI mapping。
- `python3 scripts/audit_issue_relations.py --repo wyz541/Kshift --issue 206 --pr 232`：通过，0 errors / 0 warnings。
- 实际 LaunchDaemon / 独立部署账号现场验收、macOS ACL 检查、图形客户端真人凭据注入与生产故障演练不在本次测试内。目标主机部署验收见 [#181](https://github.com/wyz541/Kshift/issues/181)。该方案无热重载，轮换/撤销会中断同一服务实例上所有订阅；已交付到客户端的数据不能收回。
