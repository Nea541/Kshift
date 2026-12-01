---
slug: /evidence/gui-mcp-live
title: GUI → 独立 MCP live 基线（#192）
type: report
status: review
updated: "2026-12-01"
keywords:
  - live E2E
  - MCP
  - SYNC-017
description: 记录普通 GUI 写入到独立只读 MCP 的真实进程基线，尚未完成 v0.3.0 发布验收。
---

# GUI → 独立 MCP live 基线（#192）

**结论：macOS 和 iOS 普通写入基线通过；不是 SYNC-017 的完整发布验收。** 这次在一个真实 PostgreSQL 数据库、TLS gRPC server 和实机 macOS / 模拟器 iOS Debug GUI 上依次执行了两次写入。每次写入均由两个独立 stdio `kshift-mcp` 进程验证读取及权限；MCP 进程未用 mock 或应用内 transport。

## 运行记录

- 2026-12-01，运行 commit `003afb5ec37f8c7625d1e0ba0f06a56bd6a70780`，当时工作区干净，基于 `f4cd181`。macOS 27.0.1 arm64、Xcode 27.2、iPhone 18 Pro / iOS 27.0 Simulator、PostgreSQL 18.6。见 [环境](run.txt)、[输出](run-output.txt)、[server 日志](server.jsonl) 和 [夹具](fixture.json)。原始 `*.xcresult` 和构建日志保留在本次 run 的 scratch 中，不提交认证文件、编译输出或数据库。
- Alpha 项目 ID `11111111-2222-4333-8444-555555555555`。写入者和第一个 MCP 是 Alpha owner（同时也是夹具引导 admin）；第二个 MCP 使用不同 token，仅是 Beta viewer、无 Alpha 成员资格。Beta 正控可读；Alpha 不出现在其 `list_projects` 中，按 ID 调 `get_project_overview` 和 `get_task` 均返回 `permission_denied`。
- 写入前，真实 Rust watch 客户端收到初始快照并打开流。终止并重启本次夹具 server；看到客户端报 `reconnecting` 后暂时暂停探针，确保 GUI 提交时它没有读到事件。随后恢复同一个探针，由 server 回放相邻 revision；校验 outbox 的 `command_id` 和任务 ID 都与 GUI 对应。
- GUI Debug receipt 记录普通命令成功后的 GUI 投影、随后一次成功刷新所得投影及 GUI 发出的 command ID。独立 MCP 串行执行 `get_project_overview → get_task → get_project_overview`，夹读期间没有写入。两次项目 ID/revision 必须与回放确认的 GUI 提交一致；任务 ID、标题、起止日期、状态、版本逐字段一致。另验证 `tools/list` 精确等于五个只读工具（无写入/提案工具），七个已知写工具名均返回 `read_only`。
- 初次故障注入发现，server 突然退出时，tonic 以带 HTTP/2 I/O 原因的 `Unknown` 返回，原客户端将其视为不可重试的 `protocol_error`。本次仅让 **watch** 重试带类型的 h2 I/O 错误；没有将远端同文字错误或 HTTP/2 协议违规标为可重试。修复后，两次都观察到真实断线和回放；这不等同于已测 `ResetRequired` 保留窗口分支。

| 平台／界面操作 | Alpha revision | 任务／起止日期／状态／版本 | 证据 |
| --- | --- | --- | --- |
| macOS 看板：将原有 `Shared roadmap task` 标为完成（`batch_update_tasks`） | 5 → 6 | `fc3080f2-4b75-420d-adb3-c25fbae9341e`；`null` → 到期 `2026-11-15`；`done`；v2 | [结果](macos/result.json)、[GUI](macos/gui.json)、[watch](macos/watch.jsonl)、[成员 MCP](macos/mcp-member.jsonl)、[非成员 MCP](macos/mcp-outsider.jsonl) |
| iOS 看板：通过 XCUITest 创建 `iOS live MCP task`（`create_task`） | 6 → 7 | `bf5e28c3-be21-4b5c-ad9e-aaed3e799002`；`2026-11-15` / `2026-11-15`；`todo`；v1 | [结果](ios/result.json)、[GUI](ios/gui.json)、[watch](ios/watch.jsonl)、[成员 MCP](ios/mcp-member.jsonl)、[非成员 MCP](ios/mcp-outsider.jsonl) |

## 界面与无障碍

- macOS：同一真实夹具在写入前后重新打开：[亮色前](macos/macos-before.png)、[亮色后](macos/macos-after.png)、[深色后](macos/macos-dark.png)、[大号文字后](macos/macos-large-text.png)。实际操作进程的 [AX 前](macos/macos-before-ax.json)／[AX 后](macos/macos-after-ax.json) 与 [驱动日志](macos/drive.txt) 可复核卡片从“待处理”变为“已完成”。
- iOS：XCUITest 的 [写入前](ios/ios-mcp-before.png)／[写入后](ios/ios-mcp-after.png) 显示当日任务数 3 → 4；[AX 树](ios/ios-mcp-ax.txt) 有新任务 ID、待处理和版本 1。这次只采了亮色常规字号。截图的完整性可用 [SHA-256 清单](screenshots.sha256) 复核。
- AX / XCTest 树并不证明 VoiceOver 实际朗读，**两端均未人工跑 VoiceOver**；iOS 深色和大号文字也未采。没有变更生产 UI；上述前/后截图是同一 build 内写入前后的状态，不是预测 UI 的版本对比。

## 重跑与范围

```bash
./scripts/run-live-ui-e2e.sh mcp
```

需要 Apple Silicon Mac、Xcode 和 iOS Simulator、Rust 工具链、`psql`、Python 3、macOS Accessibility 授权。默认用 Docker Compose 启动 PostgreSQL；也可设置 `KSHIFT_LIVE_UI_ADMIN_URL` 指向本机 PostgreSQL 18 的专用测试库（需能创建/删除临时数据库）。用 `KSHIFT_LIVE_UI_IOS_DEVICE=<UDID>` 选择专用模拟器，用 `KSHIFT_LIVE_UI_MCP_PLATFORM=macos` 或 `ios` 单独调试（单跑 revision 不同）。入口会打印 scratch 路径；默认 `p0` 入口保持原用途。不要对共享测试 GUI / 同一 worktree 并行运行两个脚本，构建和 GUI 需要独占。

仅本地运行，**未加入 CI**：需要 macOS GUI 权限、专用 iOS Simulator，以及允许中断的独立 server/数据库。#189 未合入时，未运行单任务改期、显式联动、多任务原子提交、普通/R3 交替写，以及 R3 过期编辑对任务/历史/revision/outbox 全无副作用的场景；也未验证预测与事实延期的视觉或朗读区分。这些仍是 #192/#193 的必需验收项，不能用普通写入基线替代。Windows 不在本版新增 R3 GUI 验收范围，未运行。

## 回归命令

| 命令 | 本次实际结果 |
| --- | --- |
| `TEST_DATABASE_URL=… ./scripts/rust-toolchain.sh run cargo test --locked --offline -p kshift-mcp -p kshift-client -p kshift-server` | 41 通过，包含真实 PostgreSQL server 集成测试 |
| `./scripts/build-ffi.sh macos` 后 `swift test` | 76 通过、3 个未配 live 环境的测试跳过、0 失败 |
| `KSHIFT_LIVE_UI_SKIP_CAPTURE=1 ./scripts/run-live-ui-e2e.sh p0` | 原入口回归通过：macOS 两个 live Swift 测试（[报告](legacy-macos-p0.json)）、iOS 一个 live hosted 测试和两个 XCUITest。此项单独跳过旧截图导出；本目录截图来自 `mcp` 入口 |
| `./scripts/check-r0.sh` | 通过；可选 Mermaid 提取器未配置 |
| `python3 scripts/audit_issue_relations.py --repo wyz541/Kshift --issue 192` | 通过；0 错误、0 警告；#192 仍阻挡 #193 |
