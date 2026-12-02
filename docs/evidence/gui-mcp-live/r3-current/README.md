---
slug: /evidence/gui-mcp-live/r3-current
title: 当前 Core 基线的 GUI → 独立 MCP live 复验
type: report
status: review
updated: "2026-12-02"
keywords:
  - live E2E
  - Core authority
  - 独立 MCP
description: 真实两端 GUI、PostgreSQL 18.6、TLS server 和独立 stdio MCP 的当前基线复验证据。
---

# 当前 Core 基线的 GUI → 独立 MCP live 复验

**2026-12-02，测试源码为 `origin/main` `f5758bb0d60940c4a523a1b5e14b5153b1907f8a`**，包含 #261（Plan authority）、#262（Core watch、GitHub 和 attachment 边界）、#265 和 #268。对应 [#192](https://github.com/wyz541/Kshift/issues/192) 和 [KS-ARCH `ARC-016` / `SYNC-016/017`](../../../specs/architecture.md)。[早期 #233 归档](../r3/README.md) 用于追溯，不是本次结果来源。本次没有改产品或测试脚本，构建时有未提交的证据文档修改，见各 `run.txt`。

## 普通写入基线：两个实际 GUI 写入

| GUI 写入 | 同项目提交 | MCP 回读结果 |
| --- | --- | --- |
| macOS AX 点击状态按钮 | Alpha r5 → r6 | `Shared roadmap task`，无起始日，截止 2026-11-15，完成，v2 |
| iOS XCTest 点击添加、填写标题并保存 | Alpha r6 → r7 | `iOS live MCP task`，起止均为 2026-11-15，待处理，v1 |

Alpha UUID：`11111111-2222-4333-8444-555555555555`。两步使用同一临时数据库；GUI actor `11111111-1111-4111-8111-111111111111` 是项目 Owner，同时也是夹具管理员。独立 MCP 成员进程使用该身份；另一个独立进程使用 `33333333-3333-4333-8333-333333333333`（非管理员、仅 Beta Viewer）。每端均实测两次 `get_project_overview` 把 `get_task` 夹在同一项目及 revision 内，字段与 GUI 写后及刷新收据一致；watch 断线后回放 GUI 的同一个 command ID。

两端 `tools/list` 均只有 `list_projects`、`get_project_overview`、`search_tasks`、`get_task`、`get_mind_map`，无写入或提案工具；已知写工具 `create_project`、`add_project_member`、`create_task`、`update_task`、`delete_task`、`batch_update_tasks`、`set_task_status` 全部返回 `read_only`。Beta Viewer 正常列出和读取 Beta，却看不到 Alpha；直接读取 Alpha overview 和任务均返回 `permission_denied`。

- macOS：[收据](ordinary/macos/gui.json) · [成员 JSON-RPC](ordinary/macos/mcp-member.jsonl) · [非成员 JSON-RPC](ordinary/macos/mcp-outsider.jsonl) · [断线回放](ordinary/macos/watch.jsonl) · [写前](ordinary/macos/macos-before.png) / [写后](ordinary/macos/macos-after.png)
- iOS：[收据](ordinary/ios/gui.json) · [成员 JSON-RPC](ordinary/ios/mcp-member.jsonl) · [非成员 JSON-RPC](ordinary/ios/mcp-outsider.jsonl) · [断线回放](ordinary/ios/watch.jsonl) · [写前](ordinary/ios/ios-mcp-before.png) / [写后](ordinary/ios/ios-mcp-after.png) · [XCTest 摘要](ordinary/ios/test-summary.json)

## R3：同 revision 内容一致、拒绝旧预览、断线回放

两端各使用独立临时数据库。R3 项目 `55555555-6666-4777-8888-999999999999` 由同一夹具 Owner / 管理员操作；具体任务 UUID 每次生成：[macOS 夹具](macos/r3-fixture.json)，[iOS 夹具](ios/r3-fixture.json)。不能跨数据库拼接同名项目的任务和 command ID。

| 写入前 → 已提交 revision | 实际写入 | 普通快照、Plan 快照及独立 stdio MCP 对照 |
| --- | --- | --- |
| 初始化 → r5 | typed client 建立夹具 | 根、子 v1 待处理；普通对照任务 v1 待处理；另有缺可信日期项 |
| r5 → r6 | GUI 默认「保存改期」 | 根 v2、起止顺延一天；子仍 v1，状态/日期不变；仅根新增一条改期历史 |
| r6 → r7 | GUI 普通写入 | 对照任务完成 v2，根和子日期、状态、版本均不变 |
| r7 → r8 | GUI 显式预览并确认联动 | 根 v3、子 v2，均待处理，各顺延一天；一次提交、两条任务变更、两条改期历史 |
| r8 → r9 | GUI 再次普通写入 | 对照任务改回待处理 v3；根、子内容保持 |

每端五个检查点的 `checkpoint.json` / `mcp-r3.jsonl` 记录项目、同一已提交 revision 和根、子、普通对照任务的 ID、标题、起止自然日、状态、版本。独立 MCP 进程用 `overview → get_task×3 → overview` 夹读；同时用 typed client 对照普通与 Plan 快照、改期历史和预测，夹读期间没有并发写入。r7 watch 实际连通后断开 TLS server，保留 PostgreSQL；GUI 在重启的 server 上提交 r8，然后恢复原 watch 客户端，回放同一 command ID 和两个 upsert。GUI live 走连续回放；独立 PostgreSQL 集成测试另覆盖 `ResetRequired` 与快照续接，两者不混算。

- macOS：[r8 检查点](macos/linked/checkpoint.json) · [独立 MCP](macos/linked/mcp-r3.jsonl) · [watch](macos/linked/watch.jsonl) · [提交前](macos/linked/macos-r3-light-before.png) / [联动预览](macos/linked/macos-r3-light-preview.png) / [提交后](macos/linked/macos-r3-light-committed.png)。第一个 GUI 在 r6 打开联动预览；第二个 GUI 提交 r7 后，第一个 GUI 再点击确认。[冲突收据](macos/stale/gui.json) 和 [AX 提示](macos/stale/macos-r3-conflict-ax.json) 显示拒绝并刷新到 r7；比较 [r7 提交后](macos/between/checkpoint.json) 和 [拒绝后](macos/stale/checkpoint.json)，任务、历史、审计、revision 均一致。
- iOS：[r8 检查点](ios/linked/checkpoint.json) · [独立 MCP](ios/linked/mcp-r3.jsonl) · [watch](ios/linked/watch.jsonl) · [联动预览](ios/linked/ios-r3-linked-preview.png) / [提交后](ios/linked/ios-r3-linked-committed.png)。XCTest 在 r9 打开预览，宿主 loopback rendezvous 令独立 typed client 仅更新对照任务到 r10；XCTest 点击留在屏幕上的旧预览。[冲突收据](ios/stale/gui.json) 和 [冲突截图](ios/stale/ios-r3-stale-conflict.png) 显示拒绝并刷新到 r10；比较 [竞争写后](ios/stale/competing.json) 和 [拒绝后](ios/stale/checkpoint.json)，任务、历史、审计、revision 均一致。该竞争写用于构造冲突，不计入 r5→r9 的 GUI 交替写。
- PostgreSQL 终态见 [macOS outbox](macos/outbox.json) / [iOS outbox](ios/outbox.json)：旧 GUI command 和 typed 普通 stale probes 的审计、幂等结果、outbox 行均为 0；项目 outbox 分别连续到 r9、r10。

## 环境、命令和原始证据

| 场景 | 启动命令（省略共同环境变量） | 实际结果 |
| --- | --- | --- |
| 普通双端 | `KSHIFT_LIVE_UI_MCP_PLATFORM=both ./scripts/run-live-ui-e2e.sh mcp` | [exit 0](ordinary/run-output.txt)，两端实跑 |
| macOS R3 | `KSHIFT_LIVE_R3_PLATFORM=macos ./scripts/run-live-ui-e2e.sh mcp-r3` | [exit 0](macos/run-output.txt)，原生 Debug App + AX，真实 Rust FFI |
| iOS R3 | `KSHIFT_LIVE_R3_PLATFORM=ios ./scripts/run-live-ui-e2e.sh mcp-r3` | [exit 0](ios/run-output.txt)，Debug App + XCUITest，真实 Rust FFI |
| Core Plan / 迁移 / TLS Watch | `TEST_DATABASE_URL=… ./scripts/rust-toolchain.sh run cargo test --locked --offline -p kshift-server --test plan_depth_transport --test legacy_plan_upgrade --test watch_tls_transport -- --nocapture` | [12 通过，0 失败](core-plan-watch-tests.txt)；含 Core TLS change/reset 与迁移 `ResetRequired` 后的快照恢复 |

macOS 27.0.1 (26A434)、Xcode 27.2 (27B52)、Apple Silicon；iOS 27.0 (24A434) iPhone 18 Pro 专用 Simulator，UDID 见 XCTest 摘要。共同变量 `KSHIFT_LIVE_UI_ADMIN_URL` 指向用 Homebrew `initdb` / `pg_ctl` 启动的 [PostgreSQL 18.6](postgres-version.txt)，只监听回环，高位端口、一次性测试数据库，每轮由脚本创建/迁移/删除。`KSHIFT_LIVE_UI_SCRATCH_ROOT` 为受限 home 目录；`KSHIFT_LIVE_UI_IOS_DEVICE` 选专用模拟器。脚本启动 `target/debug/kshift-server serve`（本地 fixture CA 与 TLS，见各 `server.jsonl`），以 `target/debug/examples/live_ui_fixture` 初始化、夹具探针和 watch。`check-live-mcp.py` 与 `check-live-r3.py` 以 `subprocess.Popen` 启动真实独立 `target/debug/kshift-mcp`，JSON-RPC 原文含进程 PID、角色、请求/响应，不使用 mock 或进程内 transport。

第一次普通双端运行在已有 iOS 模拟器失败（exit 65）：macOS 已通过，iOS 点击后未找到 `task-title`。[失败摘要](attempts/ordinary-existing-sim/test-summary.json)与[日志摘录](attempts/ordinary-existing-sim/test-log-extract.txt)留存，未确定失败根因。改用新建专用模拟器，未改产品或测试脚本，再跑完整双端通过。私有原始运行（含失败 `.xcresult`、完整日志和成功结果）留在 `$HOME/workspace/scratch/kshift-192-current/session.x2mp1o`；归档日志中的 `<scratch>` 是该目录的 `runs` 子目录。不提交认证文件、私钥、构建目录或 `.xcresult`。iOS 截图和 AX 文件为 XCTest 导出原字节，按附件名称归档。

## 离线复核与边界

从仓库根目录执行。普通场景复算只读归档，不启动 GUI、server 或 MCP，也不需要令牌；`diff` 无输出表示两端的结果逐字节匹配 [归档复算记录](ordinary/replay-check.txt)。R3 检查使用单独的入口。

```bash
python3 scripts/replay-ordinary.py docs/evidence/gui-mcp-live/r3-current/ordinary \
  | diff -u docs/evidence/gui-mcp-live/r3-current/ordinary/replay-check.txt -
python3 scripts/check-live-r3.py --archive docs/evidence/gui-mcp-live/r3-current
(cd docs/evidence/gui-mcp-live/r3-current && shasum -a 256 -c SHA256SUMS)
(cd docs/evidence/gui-mcp-live/r3/voiceover/macos && shasum -a 256 -c SHA256SUMS)
```

当前 R3 运行重采了 macOS 深色/大号字、iOS 深色/XXXL 和 AX；本轮未重跑实际 VoiceOver 朗读、Windows、CLI、GitHub 或附件 live、发布构建以及发布后的 UX。现有 VoiceOver 字幕证据仍单独有效；本 PR 只纠正 macOS 预测字幕的来源时间：`system-events-nav.png` 首次观察为 18:27:17，归档源 `live-prediction-caption.png` 的 birth/mtime/ctime 均为 18:27:52（UTC+08:00）。两帧与归档 PNG 的 SHA-256 相同，字幕内容不变，详见[来源记录](../r3/voiceover/macos/provenance.json)。本轮依赖交互式 macOS Accessibility / Screen Recording、专用 iOS Simulator、可中断的独立 server，仍仅在本机运行。此文档不代替 #193 的发布终态验收。
