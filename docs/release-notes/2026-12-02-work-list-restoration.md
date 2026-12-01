---
slug: /release-notes/2026-12-02-work-list-restoration
title: Work List 阅读状态恢复
type: reference
status: active
updated: "2026-12-02"
keywords:
  - Work List
  - Project Tabs
  - Peek
  - scroll restoration
description: 记录 Work List 按项目 Tab 恢复选中项、Peek、真实滚动位置和失效状态的用户可见变化。
---

# Work List 阅读状态恢复

结论：Kshift 现在会在项目 Tab 内恢复 Work List 的选中事项、Peek 和真实滚动位置，并在应用重启后恢复仍然有效的阅读上下文。

## 用户可见变化

- 每个项目 Tab 独立保存 List、Table、Board 和 Timeline 的阅读状态。
- 滚动到底部后切换 Tab 或重启应用，返回时保留最后查看的位置。
- 关闭 Peek 后保留当前选中事项和列表位置，不会跳回顶部。
- Board 恢复可见状态列和各列滚动位置。
- 选中对象被删除、失去权限或不再可访问时，Kshift 清除无效 Peek 并显示可解释提示。
- 有效对象只是因为当前筛选而不可见时，恢复状态不会被删除。
- 关闭 Tab 或确认项目已删除时，清理对应的本地阅读状态。

## 兼容与限制

- Work List preferences 升级为 schema v2，并以 `tabID + projectID` 分区；旧的项目级 V1 数据会自动迁移。
- Work List 阅读状态只保存在本机，不写入 server、GitHub 或项目审计。
- Windows 仍需在 gpui Work List surface 实现等价的本地恢复；共享 FFI 合同没有改变。
- 本次不改变 Work Item 业务关系、GitHub 写入或 Source Reader 窗口恢复策略。

## 验证

- 单元测试覆盖 V1 迁移、Tab 隔离、选中/Peek/布局 anchor 恢复、对象消失降级、Tab/项目清理。
- iOS UI 测试实际执行“滚动到底部 → Peek → 第二个项目 Tab → 返回 → 终止 → 重启”，并验证底部位置和 Peek 恢复。
- macOS 和 iOS 均完成 Debug build；证据见 `docs/evidence/work-list-restoration/`。
