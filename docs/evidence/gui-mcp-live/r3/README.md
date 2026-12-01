---
slug: /evidence/gui-mcp-live/r3
title: R3 GUI → 独立 MCP live 核验
type: report
status: review
updated: "2026-12-02"
keywords:
  - live E2E
  - 独立 MCP
  - 计划深度
description: 真实 macOS 与 iOS 写入、独立 MCP readback、过期冲突和预测证据。
---

# R3 GUI → 独立 MCP live 核验

2026-12-02，使用真实 PostgreSQL 18.6、TLS gRPC server、macOS Debug AX 驱动、iPhone 18 Pro iOS 27.0 Simulator XCTest、以及单独启动的 stdio MCP。两个平台分别使用自己的临时数据库；项目 UUID 固定，任务 UUID 由 server 分配。两个 run 的 `run.txt` 记录代码 commit 和环境。没有用进程内 MCP、模拟输出来代替 live 验收。

| revision | 操作 | 根任务 | 子任务 | 核验 |
| --- | --- | --- | --- | --- |
| 4 | 真实普通写入初始化夹具 | v1，11-26 至 11-28 | v1，11-26 至 11-28，待处理 | R3/普通读取、MCP 夹读基线 |
| 5 | GUI 选「保存改期」而非联动 | v2，11-27 至 11-29 | v1，日期不变 | GUI receipt 只有根 ID；只新增一条改期历史 |
| 6 | 普通 typed `UpdateTask` 修改子任务状态 | v2，日期保持 | v2，日期保持，受阻 | 随后拒绝旧联动预览、普通旧 revision 和普通旧 entity version；拒绝前后普通任务/审计与 R3 快照逐对象不变 |
| 7 | GUI 显式预览两个任务，随后确认 | v3，11-28 至 11-30 | v3，11-27 至 11-29，仍受阻 | 只有一个新 revision，新增两条改期历史；独立 MCP 两次读取 project revision，中间读取两个 `get_task`；两个 GUI 事实、R3/普通投影与 MCP 全部一致 |
| 8 | 普通 typed `UpdateTask` 再修改子任务状态 | v3，日期保持 | v4，日期保持，进行中 | 普通 → R3、R3 → 普通均保留同样日期、状态和版本 |

每个平台在 r6 的 watch 流真实断线，重启 server 后完成 GUI 联动，原 Rust client 回放 r7 的同一 command ID 和两条任务变更。以数据库终态交叉校验：outbox revision 连续 1…8，三条被拒绝的 command ID 无审计、幂等结果或 outbox 行。此处冲突的注入和断言通过真实独立 Rust 客户端完成，未把它说成 GUI 中实际点击旧预览的复测。此场景没有触发 `ResetRequired`；不可回放时的重建由同次真实 PostgreSQL 的 `legacy_plan_upgrade` 回归另行验证。

预测以服务器给出的 `as_of_date` 为基准验证三天含首尾完整工期的下界；只有 `planned_on` 的任务结果仍为 `invalid_plan_dates` / 「预计延期未知」。macOS 对 AX 树硬断言「延期 2 天」与「预计延期 3 天」是两条独立元素，预览与详情包含完整工期说明。iOS 对预测标签、未知原因、事实延期、预览和完整工期说明跑 XCTest，并采截图。

- macOS：[结果](macos/run-output.txt)、[联动 receipt](macos/linked/gui.json)、[回放](macos/linked/watch.jsonl)、[MCP](macos/linked/mcp-r3.jsonl)、[提交后 AX](macos/linked/macos-r3-committed-ax.json)、[预览 AX](macos/linked/macos-r3-preview-ax.json)、[outbox](macos/outbox.json)。本轮 Mac R3 只采 AX，没有新增 Mac R3 截图；#189 的 [历史真实截图](../../task-reschedule/issue-189/README.md) 不能代替本轮截图。
- iOS：[结果](ios/run-output.txt)、[联动 receipt](ios/linked/gui.json)、[回放](ios/linked/watch.jsonl)、[MCP](ios/linked/mcp-r3.jsonl)、[outbox](ios/outbox.json)、[预览](ios/linked/ios-r3-linked-preview.png)、[联动后](ios/linked/ios-r3-linked-committed.png)、[深色预测](ios/dark/ios-r3-prediction.png)、[XXXL 预测](ios/xxxl/ios-r3-prediction.png)、[截图校验](screenshots.sha256)。

## 重跑

```bash
# macOS：终端需有 Accessibility 授权
KSHIFT_LIVE_R3_PLATFORM=macos ./scripts/run-live-ui-e2e.sh mcp-r3
# iOS：用专用模拟器，脚本会切换其外观
KSHIFT_LIVE_UI_IOS_DEVICE=<simulator-udid> ./scripts/run-live-ui-e2e.sh mcp-r3
```

可用 `KSHIFT_LIVE_UI_ADMIN_URL` 指向专用 PostgreSQL 18 实例。#206 生效后，fixture auth 文件的路径各级不能被组或其他用户写入；使用默认 home scratch 或同等安全目录，不要用 `/tmp` 当作 `KSHIFT_LIVE_UI_SCRATCH_ROOT`。详情见上一层证据目录。Windows R3 GUI 不在发布范围。两端未人工运行 VoiceOver，因此证据只支持 AX 标签和层级，不支持实际听读验收。
