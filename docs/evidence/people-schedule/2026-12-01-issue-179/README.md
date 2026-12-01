---
slug: /evidence/people-schedule/2026-12-01-issue-179
title: 人员排期补证（#42 / #179）
type: report
status: review
updated: "2026-12-01"
keywords:
  - 人员排期
  - Instruments
  - 录屏
  - 证据
description: 记录第 179 号任务为人员排期补拍的拖拽、重启、无障碍和实测性能，以及剩余证据缺口。
---

# 人员排期补证（#42 / #179）

2026-12-01（Asia/Shanghai）；在 `f45e32c` Debug 上运行。macOS 是 MacBook Pro、Apple M1 Max、64 GiB、macOS 27.0.1 (26A434)；iOS 是 iPhone 18 Pro Simulator、iOS 27.0 (24A434)；Xcode / Instruments 27.2 (27B52)。交互与截图均使用本地 Demo 数据，不代表生产数据、实机测试或 owner 终态验收。

## macOS：拖拽、改期和路标

用 CoreGraphics 发送指针事件，用 AX 查看任务与人员行前后状态。用 `screencapture -x -C -v -V<秒数> -R299,93,1180,800 <path>` 录制应用窗口区域，转码成无音轨的 MP4。路标成功录像使用 AX `AXPress` 激活。

| 操作 | 观察结果 | 录屏 / 复核依据 |
| --- | --- | --- |
| 拖到其他人员 | `Review window` 从 Noah Li 移到 Mia Chen；落点是 11 月 29 日，日期由 11/28–11/30 变成 11/29–12/01，持续三天不变。 | [跨人及改期](macos-move-and-reschedule.mp4)；Mia 任务数 3→4、Noah 2→1 |
| 同一人员内跨日期拖动 | Mia 行的 `Review window` 变为 11/30–12/02，仍为三天。 | 同一段录屏的第二次拖动；AX 日期范围变化，人员计数不变 |
| 右边缘调整持续天数 | `Schedule launch window` 起始日保持 12/01，结束日从 12/04 延至 12/05。 | [右边缘延长](macos-resize-end.mp4)；AX 标签从 12/01–12/04 变为 12/01–12/05 |
| 路标定位 | 月视图 11/01 首屏可见 `更多任务：Review window`。AX 激活后日历横向跳到 11 月末，任务进入窗口范围（AX 左边界从屏幕坐标 x=3356 移到 x=1199），路标消失。首次指针点击未触发跳转；未记为鼠标点击通过。 | [AX 路标跳转](macos-roadmap-jump.mp4) |

录屏展示的是本地 Demo 客户端行为，不证明服务端写入。人工操作者拖拽和左边缘缩短没有在这一轮额外运行。

## macOS：实际应用性能

数据：50 人 × 2026 年 11 月（30 个自然日）× 每人 20 项任务，共 1,000 项。每人的任务从每月第 1–20 日依次开始，持续 1–4 日，全部归属该人员；任务在日历内有重叠。选用原生 SwiftUI 月视图、紧凑密度；[设置截图](macos-performance-fixture.png)显示 `1,000 项任务 · 50 人` 和已选 `月`。未访问网络。

使用仅用于采样构建的 [Demo 数据补丁](perf-fixture.patch)，由环境变量 `KSHIFT_179_PERF_FIXTURE=1` 启用；没有提交产品改动。复现时对 `f45e32c` 临时应用补丁、在固定 `build/DerivedData` 构建，使用 `KSHIFT_DEMO_MODE=1 KSHIFT_NOW=2026-11-01T04:00:00Z KSHIFT_RESET_PLANNER_VIEW_STATE=1` 加上该变量启动，点击 `月`，等视图稳定后 attach：

```bash
xcrun xctrace record --template 'Time Profiler' --time-limit 28s \
  --attach "$pid" --no-prompt --output "$scratch/perf-time.trace"
xcrun xctrace export --input "$scratch/perf-time.trace" --toc
xcrun xctrace export --input "$scratch/perf-time.trace" \
  --xpath '/trace-toc/run[@number="1"]/data/table[@schema="time-profile"]'
xcrun xctrace export --input "$scratch/perf-time.trace" \
  --xpath '/trace-toc/run[@number="1"]/data/table[@schema="potential-hangs"]'
```

单次 Time Profiler 记录持续 **28.682 秒**（设定 28 秒）。记录中注入 **3 轮**横、纵轮滚输入，每轮为横向前进 6 个事件（−90 px）、纵向下移 6 个（−100 px）、横向返回和纵向返回各 6 个；事件相隔约 100 ms，每个方向间隔约 500 ms。卡顿时不保证每个输入都独立被界面处理；这不是三次独立跑分。

| 指标 | 观测值 |
| --- | --- |
| Time Profiler 采样间隔（trace 配置） | 1,000 μs |
| `time-profile` 线程样本行 | 19,490 行，包括 19,438 行主线程；均为 `Running` |
| Instruments `potential-hangs`（工具阈值 250 ms） | 10 次：7 次 `Hang`，3 次 `Severe Hang` |
| 最长卡顿 | 5.307 秒；三次 `Severe Hang` 分别约 4.235、5.262、5.307 秒 |

[脱敏指标及逐条卡顿](time-profiler-summary.json)只保留设备型号、版本和表格指标，不发布包含环境变量与本机标识的 trace。采样行数不是帧数，样本权重也不是 CPU 用时。单机 Debug 运行观察到明显卡顿，因此**不能宣称性能达标**，也不能据此推断 Release 性能或回归归因。`SwiftUI` 模板另行启动并达到 28 秒采样上限，但归档未完成，导出报错；停止该进程后仍无可用 trace，因此 **SwiftUI 模板指标未取得**。FPS、掉帧率和 Release 构建指标未测量。

## 逐项处理 2026-11-14 的未运行项

| 原缺口 | 本轮结果与边界 |
| --- | --- |
| macOS 人工拖拽录屏 | 用上述自动输入及录屏补进实际 App 路径；如原要求必须由人手操作，人工复跑未运行。 |
| iOS 人工拖拽和边缘缩放录屏 | iPhone 18 Pro Simulator：临时 XCUITest `testIssue179CompactScheduleDrag` 1 项通过。长按 `VoiceOver` 从 Noah 拖到 Mia，两个 AX 分组标签变化，任务日期标签不变；`simctl io <id> recordVideo --codec=h264` 的[录屏](ios-reassign.mp4)展示归属变化。人工复跑未运行。当前 iPhone 紧凑列表没有桌面时间轴边缘手柄；iPad/实机边缘缩放未运行。 |
| Instruments 性能 | Time Profiler 已记录，如上；SwiftUI 模板未取得有效输出。 |
| 完整 `make verify` | `CARGO_NET_OFFLINE=true make verify` 实际开始运行，Rust fmt、Clippy、workspace tests 到达并通过（99 项 Cargo 测试通过）；`postgres-test` 因 OrbStack 的 Docker socket 不可用而失败。从该次命令看，后续 Swift / Xcode 阶段未运行，整项不通过。独立 `CARGO_NET_OFFLINE=true make swift-test` 成功；两套 XCTest 合计 76 项执行、73 项通过、3 项跳过、0 失败（其中两项 live）。 |
| live server 的负责人和日期写入 E2E | 未运行。未配置隔离的 live 测试端点，预设本地 PostgreSQL 无响应，Docker fixture 无法启动。上面的 Demo 更新与 Swift 模型测试不能替代数据库持久化 E2E。 |
| 跨重启截图对比 | iOS 模拟器临时 XCUITest `testIssue179SchedulePeriodRestoresAfterRestart` 1 项通过。跳到 2026-12-15 的空周，`app.terminate()` 后重新 `app.launch()`；[重启前](ios-restart-before.png)和[重启后](ios-restart-after.png)均显示同一日期、`12/13–19`、0 项任务。仅覆盖周期，不覆盖 macOS／滚动位置／列宽或密度跨重启。 |
| Dark Mode、Increase Contrast、Reduce Transparency 截图集 | iOS 模拟器补拍：[Dark](ios-schedule-dark.png)、[Increase Contrast](ios-schedule-increase-contrast.png)、[Reduce Transparency](ios-schedule-reduced-transparency.png)。前两个使用 `simctl ui <id> appearance dark` / `increase_contrast enabled`；最后一个通过 `SIMCTL_CHILD_KSHIFT_FORCE_REDUCE_TRANSPARENCY=1` 启动以验证应用的不透明回退，不代表 iOS 系统设置覆盖。`simctl io <id> screenshot` 采集。未运行 macOS 同范围的三模式排期截图集。 |

依上述描述复跑重启测试时，不使用 `KSHIFT_RESET_PLANNER_VIEW_STATE`（该变量会为每次启动分配新偏好域）。使用与 [Popover 补拍](../glass-task-bar/README.md#2026-12-01-补拍筛选与排序-popover103--179) 相同的 `xcodebuild` 目的地和 `.xcresult` 导出方式，`-only-testing` 后缀为 `testIssue179SchedulePeriodRestoresAfterRestart`。测试插桩没有提交。

## 待 owner 确认的范围决定（均未批准）

- #42：如要把上述尚未运行的实机/人工交互、辅助模式、完整 verify 或 live E2E 作为「不补」关闭，需 `@wyz541` 对具体条目和理由逐项确认。目前保留为证据缺口，不建议把环境阻塞当作通过。
- #100：[iOS Stable distribution handoff 不补建议](../../stable-v0.1.0-final/README.md#2026-12-01-补记ios-distribution-handoff100--179)待 `@wyz541` 确认。该建议不适用于 #103 的 iOS 内部构建界面证据。
