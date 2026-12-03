---
slug: "/docs/r4-r5/known-limitations"
title: "R4/R5 已知限制"
type: "reference"
status: "review"
updated: "2026-12-03"
keywords:
  - 已知限制
  - 发布门禁
  - 运行证据
description: "列出 R4/R5 基座尚未完成的产品和发布能力。"
---

# R4/R5 已知限制

结论：当前代码是 R4/R5 基座，不是完整产品发布。

- R1、R2 和 R3 已有测试。`v0.1.0` Stable（#139）和 `v0.2.0` Stable（#167）已完成 candidate、Draft、same-Draft Promote 和发布验收。v1 开发者验收 #39 已于 2026-11-24 关闭。
- 已发布的 Stable 不覆盖下列未完成项：干净外部 Mac 的 Gatekeeper 验收、系统 LaunchDaemon 和 root 安装、开发机之外的加密备份、月度恢复演练和独立 release manager 实际批准。
- 100 个持久 gRPC 客户端和 64 个并发事件流已通过 30 分钟 loopback 容量测试。该测试不替代 release TLS bundle 或独立 server 安装包证据。
- Kshift server release bundle 已有用户 LaunchAgent 崩溃重启证据；系统 LaunchDaemon 和 root 安装尚未运行。
- 部署脚本的离线 readiness 已覆盖固定 root PATH、严格环境文件解析/ACL 拒绝/root staging、专用非共享组校验、LaunchDaemon plist 渲染、`O_NOFOLLOW` 日志创建、`newsyslog` 的 `GJN` 配置、按 PID 绑定 listener、服务用户健康检查、回滚健康门禁、安装事务恢复与卸载失败路径；这些测试不等于在目标 server 上执行系统安装或完成真实日志轮转。目标主机、root、重启恢复和系统级 `SIGKILL` 仍由 #181 保持 NOT RUN。
- macOS Stable DMG/ZIP 的安装、升级、卸载和回滚已通过；干净外部 Mac 的 Gatekeeper 验收尚未生成。仓库已有[受控 runner](gatekeeper-acceptance.md)、机器绑定 external-host attestation 和开发机 readiness tests；runner 拒绝 CI/VM、手工 quarantine、非自然 Finder mount/extraction 和未关联的 syspolicy 证据。真实 clean-host 结果仍为 `NOT RUN`，不能把 `completed_pending_review` 当作 PASS。
- Liquid Glass、无障碍和性能最终门禁已通过。
- macOS 使用 policy-approved `ad-hoc`；iOS 仅内部测试，不进入 Stable 分发。
- `release/policy.json` 的 `approved` 仅适用于 server、macOS、source Stable 签名与分发策略，不是独立审批或离机备份达标证明。Windows 仅 Preview。
- 当前没有开发机之外的加密备份存储。[#173](https://github.com/wyz541/Kshift/issues/173) 将 provider 决策延至 2026-12-18；本机加密备份只作暂行兜底，离机验收仍由 [#182](https://github.com/wyz541/Kshift/issues/182) 承接。
- 当前没有执行月度恢复演练。
- 远端 Stable server、macOS 和 source candidate、Draft、same-Draft Promote、attestation、latest manifest 和 Check for Updates 已通过。
- `release` environment 已禁止自审（`prevent_self_review=true`）和管理员直接绕过（`can_admins_bypass=false`）。受控 `prepare` run 在环境门禁处拒绝了触发者自审，并在运行发布步骤前取消。2026-12-02 复核确认仓库协作者、唯一组织成员、仓库/组织团队和 required reviewers 仍只有 `@wyz541`，本机两个 `gh` 凭据也解析为同一 user id；缺少第二位合格真人 reviewer，由非触发者成功批准并继续 Promote 的验收未运行。详见 [职责分离证据](evidence/2026-12-01-release-environment-separation.md) 和 [reviewer 可用性复验](evidence/2026-12-02-release-reviewer-revalidation.md)。
- `v*` tag update/deletion 和 immutable releases 已启用。2026-12-01 回归验证 published Preview 和 Stable 同名资产覆盖均返回 HTTP `422`，Stable `v0.2.0` 的 14 个资产 SHA-256 前后不变；临时 `v*` tag 的 update/delete 也均返回 HTTP `422`。详见 [证据](evidence/2026-12-01-immutable-release-asset-rejection.md)。
- `kshift_admin` 只提供固定管理视图，不提供在线 schema 编辑。
- SQL 备份方案的 RPO 和 RTO 初始目标均为 4 小时；本机证据不证明离机达标，也不提供高可用承诺。
