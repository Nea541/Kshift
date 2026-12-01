---
slug: /evidence/task-reschedule/issue-189
title: Issue #189 联动改期与预测证据
type: report
status: review
updated: "2026-12-01"
keywords:
  - Gantt
  - linkage
  - prediction
  - evidence
description: Verification of shared task authority, linked rescheduling, read-only prediction, and UI accessibility labels.
---

# Issue #189 联动改期与预测证据

追踪：[Issue #189](https://github.com/wyz541/Kshift/issues/189)、[决策 #188](https://github.com/wyz541/Kshift/issues/188)、[协议](../../../contracts/protocol-v0.1.md#21-联动改期与预测的兼容边界)。

## GUI Before / After

2026-12-01，使用同一试验项目 `R3 Linkage Fixture`（UTC、管理员、原始 revision 1），真实本地 TLS gRPC server、PostgreSQL 18.6。根和未完成子任务各有明确起止日期；独立任务只有 `planned_on`。图片是当前工作树构建的测试输出，未使用演示数据替代实测。

| 平台 | 阶段 | 证据 |
| --- | --- | --- |
| iPhone 18 Pro Simulator、iOS 27.0、浅色 | Before：提交前 r1，预计与未知 | [甘特](ios-r3-prediction.png) |
| iOS | 确认前：列出两个任务及各自前后日期 | [预览](ios-r3-linked-preview.png) |
| iOS | After：确认后 r2，事实延期与预计延期独立 | [已提交](ios-r3-linked-committed.png) |
| macOS 27.0.1、深色 | After：以同一真实项目继续提交至 r3 | [已提交](macos-r3-linked-committed.png) |
| macOS | 下一次只读预览：核对前后日期，取消后仍为 r3 | [预览](macos-r3-linked-preview.png) |

[`SHA256SUMS`](SHA256SUMS) 固定截图内容。iOS 实测为 `KshiftPlanDepthUITests/testLiveLinkedPreviewAndPredictionLabels` 和旧流程无障碍审计，共 2 测试通过。macOS 手动操作了甘特、详情、预览、确认和取消，并检查 AX 树：根任务事实为 `延期 2 天`，另一 AX 元素单独读 `预计延期 2 天`；子任务为 `预计不延期`；无可信日期项为 `预计延期未知：缺少可信的计划起止日期`。数据库在 r3 读取到根 `2026-11-29…12-01`、子任务 `2026-12-01…12-02`，两者 `todo` / v3；其余任务仍 v1，r2 与 r3 各两条任务审计记录。

## 回归覆盖

- Rust domain：50/51 变化任务、完成中间节点的未完成后代、深宽树、双向自然日、忽略依赖改写，预测完整工期、DST/跨时区、缺数据、环、越界及未知传播。任务超过请求预算时客户端分批读取，不重算。
- PostgreSQL：并发普通/R3 写、两套投影字段对照、事务最后一步失败、丢响应后重启及 revision 前进的重放、同键绑定/撤权、watch 连续、预测只读及非状态编辑不会改变真实完成日。
- Swift：预测文案/AX 标签与事实分开，iOS/macOS 编译及真实 client→FFI→server 界面验证。

未覆盖：未手动开启 VoiceOver 听读，也未对本次新 UI 路径执行完整的超大字号×明暗交叉矩阵。独立 MCP 进程及多端发布验收由 #192/#193 收口；本 Issue 不将其算作通过。MCP 和 CLI 未新增入口。

## 独立评审修复：旧库升级

用 PostgreSQL 18.6 实际依次应用 `0001` / `0002`，通过旧 `PlanSnapshotStore` 提交 r3（普通 outbox 只到 r2），然后应用 `0003_github_sync`、`0004_github_write` 和 `0005_shared_plan_commit`。测试覆盖：

- 模拟旧响应丢失。新服务拒绝不可验证的旧请求、同 ID 内容篡改及换 `client_id`，有权限的其他 actor 也拿不到原结果，Viewer 先被拒权；revision、审计、结果、outbox 和历史行数不变。新格式成功记录的正常重放测试仍保留。
- 可证明的 r2 原始快照、r3 改期结果都可以回退：日期和历史链随目标恢复，普通任务标签和 nullable 日期不丢失，旧 Done 的 `updated_at` 不冒充真实完成时间。不可证明的历史目标明确拒绝，且不产生部分写入。
- 从 r1、r2、旧 head r3 重连均获 `ResetRequired`，从重建的 r4 快照恢复 watch 后可收到 r5 真实事件；另验无切换标记时缺尾的 outbox 页面也会正确 reset。

对应集成测试：`cargo test -p kshift-server --test legacy_plan_upgrade`（需 `TEST_DATABASE_URL` 指向 PostgreSQL 18 实例）。

第二轮追加：已验证同一 r3 若存在旧普通 outbox 或仅保留普通审计，迁移都拒绝，原 `blocked`、旧日期和 r3 不变。若旧 R3 把普通 `None` 显示为 `Low`，可信基线仍可恢复，并保留普通 `None`。watch 用真实 Rust TLS client 验证 reset、重建 r4、应用 r5；缓存中的项目、成员和全部任务字段与重新读取的 r5 快照相同（快照专属审计和生成时间不参与增量比较）。

第三轮追加：升级只接受已出现在原始 R3 seed 的普通 audit ID（并核对 actor/action），不根据事务内采样时间判断先后。夹具保留一个 seed 已见的 r2 普通审计，并复现 outbox 已清除、r3 普通审计及 `updated_at` 早于 seed、但 r3 改动在 seed 后可见的反例：迁移仍拒绝，`blocked` / `2026-11-15` / r3 不变。
