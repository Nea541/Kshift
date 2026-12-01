---
slug: /decisions/open-questions
title: Kshift 未决问题
type: reference
status: superseded
version: "0.2"
updated: "2026-12-01"
keywords:
  - 未决问题
  - owner
  - 截止日期
  - 风险
description: 记录 Kshift v1 尚未决定的问题、负责人、截止日期和影响。
---

# Kshift 未决问题

> 结论：所有未决项都有 owner、截止日期和影响范围。未决项关闭前，受影响实现暂停。

> 迁移状态：本文件自 Issue #34 起冻结为迁移来源。新决策进入 Issue，新规则进入 Active Spec。

## 1. 未决项

| ID | 问题 | Decision | Owner | 截止日期 | 影响范围 | 当前处理 | 状态 |
| --- | --- | --- | --- | --- | --- | --- | --- |
| `OQ-002` | macOS 使用 ad-hoc、Developer ID 或 notarization | `DEC-018` | `@wyz541` | `2026-11-20` | 打包、安装和 Stable | 不生成正式 macOS 资产 | 已过期；不在 #173 范围，未回写时另建 Issue |
| `OQ-003` | iOS 使用 TestFlight、企业分发或签名 IPA | `DEC-019` | `@wyz541` | `2026-11-20` | 安装和升级证据 | 不生成正式 iOS 资产 | 已过期；不在 #173 范围，未回写时另建 Issue |
| `OQ-007` | Server 使用 tar 包、安装脚本或其他格式 | `DEC-023` | `@wyz541` | `2026-11-20` | 部署、升级和回滚 | 不冻结 server 包装格式 | 已过期；不在 #173 范围，未回写时另建 Issue |
| `OQ-008` | 首版是否支持应用内更新 | `DEC-024` | `@wyz541` | `2026-11-27` | 更新检查和回滚 | 默认打开 Release 页面 | 已过期；不在 #173 范围，未回写时另建 Issue |
| `OQ-009` | 加密备份目标由谁提供 | `DEC-025` | `@wyz541` | `2026-12-18` | RPO、RTO 和恢复证据 | 只规定加密和离机复制 | `pending`；D 延期，[Owner 确认](https://github.com/wyz541/Kshift/issues/173#issuecomment-7309944491)、[#182](https://github.com/wyz541/Kshift/issues/182) |

> 状态标注（2026-12-01，Issue #173）：已关闭项见 §4；`OQ-009` 仍待决并已更新截止日期。`OQ-002`、`OQ-003`、`OQ-007` 和 `OQ-008` 不在 #173 范围，保留原状态。

## 2. 关闭条件

未决项关闭时必须满足以下条件。

1. Owner 写出最终选择。
2. Owner 写出被拒绝的备选方案。
3. Owner 写出迁移和回滚影响。
4. 更新 Active Spec。
5. 更新合同和检查。
6. 更新受影响 Issue 的 Spec 入口。
7. 回写来源 Discussion。

## 3. 过期处理

截止日期过后，问题仍未关闭时执行以下步骤。

1. 将状态标为 `overdue`。
2. 在 Issue #3 增加阻塞说明。
3. 暂停依赖该问题的实现。
4. 由 owner 重新设置截止日期。

禁止用默认实现替代未决决策。

## 4. 已关闭项

| ID | 结论 | Decision | 证据 |
| --- | --- | --- | --- |
| `OQ-001` | 已确认 A → [Active Spec](../specs/operations.md) | `DEC-017` | [Owner 确认](https://github.com/wyz541/Kshift/issues/173#issuecomment-7309944491) |
| `OQ-004` | 已确认 A → [Active Spec](../specs/release.md) | `DEC-020` | [Owner 确认](https://github.com/wyz541/Kshift/issues/173#issuecomment-7309944491) |
| `OQ-005` | 已确认 A → [Active Spec](../specs/release.md) | `DEC-021` | [Owner 确认](https://github.com/wyz541/Kshift/issues/173#issuecomment-7309944491) |
| `OQ-006` | 已确认 B → [Active Spec](../specs/release.md) | `DEC-022` | [Owner 确认](https://github.com/wyz541/Kshift/issues/173#issuecomment-7309944491) |
| `OQ-010` | 已确认 B → [Active Spec](../specs/core.md) | `DEC-026` | [Owner 确认](https://github.com/wyz541/Kshift/issues/173#issuecomment-7309944491) |
| `OQ-011` | request 1 MiB；response/snapshot 16 MiB；event 256 KiB；附件缓存项 256 MiB | `DEC-027` | [R0 Spec Review](../reviews/2026-11-13-r0-spec-review.md)、[Issue #16](https://github.com/wyz541/Kshift/issues/16) |
