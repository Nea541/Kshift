---
slug: /evidence/ios-project-audit-177
title: iPhone 项目审计（#177）
type: report
status: review
updated: "2026-12-01"
keywords:
  - iPhone
  - 项目审计
  - 人员排期
  - 无障碍
description: 同机对比 compact iOS 的项目审计入口、文字缩放及与 macOS 快照的一致性。
---

# iPhone 项目审计（#177）

从「人员排期」点现有的「更多操作（…）」→「项目审计」。不新增工具栏按钮、行高或周条占用。项目审计只读，iOS 和 macOS 复用 `ProjectAuditView`、`ProjectSnapshot.audit` 与最新在前的顺序。

- [交互方案](https://github.com/wyz541/Kshift/issues/177#issuecomment-7310261709) · [Owner 确认](https://github.com/wyz541/Kshift/issues/177#issuecomment-7310381827)
- [界面规范 UI-PPL-021](../../specs/ui.md) · [FR-HIS-005](../../specs/domain.md#7-历史与审计) · [SHA-256 清单](SHA256SUMS)

## 同机 Before / After

2026-12-01，iPhone 18 Pro（iOS Simulator 27.0，24A434，竖屏），Xcode 27.2（27B52）。均由 `XCTAttachment(screenshot: app.screenshot())` 采集，经 `xcrun xcresulttool export attachments` 导出原始 PNG。Before 来自基线 `e8fde397e4f161c03b152985f234978b3e71ce2e` 的 App（临时 UI 测试仅打开原菜单和截图，不改变产品代码）。Before 没有项目审计页可拍。标准字号为系统 `large`；大号字号为 `Accessibility XXXL`。深浅模式由 `simctl ui ... appearance` 设置。

| 模式 | 人员排期（菜单关闭） | 人员排期（菜单打开） | 审计面板（第二次点击） |
| --- | --- | --- | --- |
| 浅色 / 标准 | [Before](before-light-standard-schedule.png) · [After](after-light-standard-schedule.png) | [Before](before-light-standard-menu.png) · [After](after-light-standard-menu.png) | [After](after-light-standard-audit.png) |
| 深色 / 标准 | [Before](before-dark-standard-schedule.png) · [After](after-dark-standard-schedule.png) | [Before](before-dark-standard-menu.png) · [After](after-dark-standard-menu.png) | [After](after-dark-standard-audit.png) |
| 浅色 / XXXL | [Before](before-light-large-schedule.png) · [After](after-light-large-schedule.png) | [Before](before-light-large-menu.png) · [After](after-light-large-menu.png) | [After](after-light-large-audit.png) |
| 深色 / XXXL | [Before](before-dark-large-schedule.png) · [After](after-dark-large-schedule.png) | [Before](before-dark-large-menu.png) · [After](after-dark-large-menu.png) | [After](after-dark-large-audit.png) |

菜单关闭时，四组 Before / After 的排期 PNG 均经 `cmp` 验证为字节一致。

## 与 macOS 对照

在 macOS 27.0.1 的 Debug App 打开 Launch Room 的原有工具栏审计按钮，核对 [macOS 审计](macos-audit.png) 与 iPhone 的 Accessibility 树及画面。两端使用同一个 Demo 快照：`r8`（Noah Li / `update_task` / Ship brief / `2026-01-19T09:30:00Z`）在 `r7`（Mia Chen / `create_task` / Ship brief / `2026-01-19T08:00:00Z`）之前。切换到 Customer Follow-up 时，iOS UI test 核对空状态且不显示 Launch Room 的记录。未连接线上项目。

## 自动检查与限制

- UI test 通过稳定的 Accessibility ID 和可见标签定位「更多操作」「项目审计」和面板关闭控件；断言两次点击、至少 44pt 的入口、记录文本和顺序、关闭返回，以及 XXXL 下条目变高并可滚动读完。辅助功能审计针对元素识别、标签、裁切和对比度。`dynamicType` 检查会把 SwiftUI 合并后的只读记录节点报告为不缩放；改用实际 XXXL 启动、行框尺寸断言和深浅截图验证文字缩放。
- 未跑实体 iPhone 的 VoiceOver 朗读、焦点手势；Accessibility 树与自动审计不是人工 VoiceOver 验收。regular iPad 未运行；新入口由 iOS 平台和 compact 尺寸同时限定。
- 无服务端或合同变更；未运行 live server E2E、完整 iOS UI 套件、合并后 CD/UX 验收。

### 复测

```sh
# 使用 Xcode 已启动的 iPhone 18 Pro；以 light、dark 分别运行。
xcrun simctl ui booted appearance light
xcrun simctl ui booted content_size large
xcodebuild -project Kshift.xcodeproj -scheme Kshift-iOS -configuration Debug \
  -destination 'platform=iOS Simulator,name=iPhone 18 Pro' \
  -derivedDataPath build/DerivedData -parallel-testing-enabled NO \
  -only-testing:Kshift-iOS-PlannerUITests/KshiftIOSUITests/testCompactProjectAuditTwoTapAccessAndSnapshotContents \
  -only-testing:Kshift-iOS-PlannerUITests/KshiftIOSUITests/testCompactProjectAuditAtAccessibilityTextSize \
  -only-testing:Kshift-iOS-PlannerUITests/KshiftIOSUITests/testCompactProjectAuditShowsEmptyStateForOtherProject test
(cd docs/evidence/ios-project-audit-177 && shasum -a 256 -c SHA256SUMS)
```
