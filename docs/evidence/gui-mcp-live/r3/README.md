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
description: 真实两端 GUI 写入、独立 MCP 回读、过期预览冲突及预测证据。
---

# R3 GUI → 独立 MCP live 核验

2026-12-02，真实 PostgreSQL 18.6、TLS gRPC server、macOS 27.0.1 Debug AX 驱动、iPhone 18 Pro / iOS 27.0 Simulator XCTest，以及独立 stdio MCP。两端分别使用临时数据库；项目 UUID 固定，任务 UUID 由 Rust fixture client 生成并从提交事件确认，不应跨 run 混用。`run.txt` 记录生成下列证据的代码和环境。

| revision | 实际操作 | 核验 |
| --- | --- | --- |
| 5 | 普通 typed RPC 初始化 | 根、子均 v1、待处理、11-26 至 11-28；另有缺可信日期项和普通写入对照任务 |
| 6 | GUI 选「保存改期」而非联动 | 根 v2（11-27 至 11-29）；子仍 v1 日期不变，只有一条改期历史 |
| 7 | 同项目另一普通 GUI 写入 | 对照任务标为完成 v2；两条改期目标未被普通操作更改 |
| 8 | GUI 显式预览两个任务并确认 | 根 v3（11-28 至 11-30）、子 v2（11-27 至 11-29），均待处理；一次提交、两条历史和两条任务变更 |
| 9 | 同项目普通 GUI 再写入 | 对照任务改回待处理 v3；根子日期、状态和版本保持 |

每步以独立 MCP 跨进程夹读 revision 并逐项比对共享任务事实，普通 GUI 和 R3 GUI 各自产生 receipt。两端都在 r7 真实断开 watch，重启后由原 Rust 客户端回放同一个 r8 command 和两条任务变更。两端另有独立 Rust client 的旧普通 revision／实体版本冲突，均无部分提交。此 R3 GUI fixture 走连续回放；另见真实数据库 `legacy_plan_upgrade` 的 `ResetRequired` 恢复。

**macOS 实际过期预览**：第一个 GUI 在 r6 打开联动预览；第二个同项目 GUI 将对照任务标为完成、提交 r7；第一个 GUI 点击原预览「确认联动改期」。观察到真实冲突提示及刷新到 r7。[冲突 receipt](macos/stale/gui.json)、[提示 AX](macos/stale/macos-r3-conflict-ax.json)、[拒绝前](macos/between/checkpoint.json) 与 [拒绝后](macos/stale/checkpoint.json) 的任务、历史、审计和 revision 一致。[数据库终态](macos/outbox.json) 证明冲突 command 没有审计、幂等结果或 outbox 写入；outbox 连续 1…9。

**预测与事实**：用服务端 `as_of_date` 对照三天含首尾的完整计划工期下界；缺可信起止日期保持 `invalid_plan_dates`。macOS AX 对根与子检查各自事实延期与独立预测，iOS 对比不同节点与截图。

- macOS：[运行](macos/run-output.txt)、[联动 receipt](macos/linked/gui.json)、[回放](macos/linked/watch.jsonl)、[MCP](macos/linked/mcp-r3.jsonl)、[提交前](macos/linked/macos-r3-light-before.png)、[预览](macos/linked/macos-r3-light-preview.png)、[提交后](macos/linked/macos-r3-light-committed.png)、[深色](macos/dark/macos-r3-predictions.png)、[大号字](macos/large/macos-r3-predictions.png)、[根/子 AX](macos/linked/macos-r3-committed-ax.json)。
- iOS：[运行](ios/run-output.txt)、[联动 receipt](ios/linked/gui.json)、[回放](ios/linked/watch.jsonl)、[MCP](ios/linked/mcp-r3.jsonl)、[数据库终态](ios/outbox.json)、[预览](ios/linked/ios-r3-linked-preview.png)、[联动后](ios/linked/ios-r3-linked-committed.png)、[深色](ios/dark/ios-r3-prediction.png)、[XXXL](ios/xxxl/ios-r3-prediction.png)、[完整未知原因](ios/dark/ios-r3-unknown-visible.png)。
- **VoiceOver 未完整验收**：[iOS 真实 caption 探针](voiceover/README.md) 已取得 Kshift 板面加载、R3 live `预计延期 3 天` 与事实 `延期 2 天` 的真实 caption；macOS [实际探针](voiceover-probe.txt) 未得到 Kshift 朗读文本或语音。Mac 的 VoiceOver 已启用，但 Utility 的 AppleScript 控制未获授权，`last phrase` 和 caption property 返回 `-1728`；没有可捕获的实时字幕面板。需要在获授权的 macOS 桌面开启 VoiceOver AppleScript 控制，或由人工在语音/字幕可见的会话中逐项录制。iOS Simulator 的 `simctl ui` 无 VoiceOver 入口，直接启动也返回错误，且无已连接的物理测试设备；需可用的真机并录制原生 VoiceOver。上述 AX 和截图不代替朗读验收。

## 重跑与离线复核

```bash
# macOS：授权 Accessibility 和 Screen Recording。
KSHIFT_LIVE_R3_PLATFORM=macos ./scripts/run-live-ui-e2e.sh mcp-r3
# iOS：使用专用模拟器；脚本会切换外观。
KSHIFT_LIVE_UI_IOS_DEVICE=<simulator-udid> ./scripts/run-live-ui-e2e.sh mcp-r3
# 复算归档 JSON-RPC、revision、截图、AX 与数据库见证；不重新连接 MCP。
python3 scripts/check-live-r3.py --archive docs/evidence/gui-mcp-live/r3
(cd docs/evidence/gui-mcp-live/r3 && shasum -a 256 -c screenshots.sha256)
```

可用 `KSHIFT_LIVE_UI_ADMIN_URL` 指向专用 PostgreSQL 18。鉴权文件路径须在安全目录；使用默认 home scratch 或同等路径，不要用 `/tmp` 作为 `KSHIFT_LIVE_UI_SCRATCH_ROOT`。Windows R3 GUI 不在范围。#193 还不能将本次 AX 证据算作实际 VoiceOver。

## iOS 实际过期预览

在完成普通／R3 GUI 交替并到 r9 后，XCUITest 打开 r9 联动预览。宿主仅监听 loopback：收到 XCTest 的 ready 后，独立 Rust 客户端向真实 TLS server 普通更新对照任务，提交 r10 并读取比较快照；HTTP 204 是继续信号。预览仍在屏幕上，XCUITest 点击原「确认联动改期」，观察到冲突提示且预览关闭。GUI 收据记录预览 r9、刷新 r10。比较竞争写后、点击后两套内容：任务、历史、审计和 revision 一致；独立数据库检查证明旧 GUI command 无审计、幂等结果和 outbox 行，outbox 1…10 连续。

[预览](ios/stale/ios-r3-linked-preview.png) · [冲突截图](ios/stale/ios-r3-stale-conflict.png) · [GUI receipt](ios/stale/gui.json) · [竞争写后](ios/stale/competing.json) · [拒绝后](ios/stale/checkpoint.json) · [数据库终态](ios/outbox.json)。竞争写不是 GUI 动作，不影响 r6–r9 全为 GUI 写入的交替证据。

macOS 最后尝试勾选 VoiceOver Utility 的 AppleScript 控制开关，点击与复核都超时，无法确认设定生效；随后 caption property 仍返回 `-1728`。没有输入认证凭据，没有保存任何 AX 内容作为朗读。[记录](voiceover-probe.txt)。
