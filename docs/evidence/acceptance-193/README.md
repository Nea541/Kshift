---
slug: /evidence/acceptance-193
title: v0.3.0 独立验收记录
type: report
status: review
updated: "2026-12-02"
keywords:
  - release acceptance
  - GUI MCP
  - VoiceOver
description: Final independent review of the v0.3.0 acceptance matrix, including native VoiceOver caption evidence on macOS and iOS.
---

# v0.3.0 独立验收记录

**PASS — #193 验收矩阵的必需项证据齐备。** PR #270 在当前 Core 基线上重跑双端普通 GUI 与 R3 → 独立 MCP，满足 `SYNC-017`；PR #268 已补齐 macOS 的实际 VoiceOver 字幕。这是对合并后源码和真实运行证据的验收结论，不表示已发布、已关闭事项或已合并本记录的 PR。

**范围与基线。** 父事项 #187，Decision Issue #188，Acceptance #193。按顺序读取 `docs/workflow.drawio` 第 3 页、工作流镜像、KS-GOV 和 CONTRIBUTING；工作流图 SHA-256 与登记值 `9defce4eb388cf58089ee43e8da4791fd4169676d4c1fd0959bac1889d8f2055` 一致。2026-12-02 在 `issue/193-v030-acceptance` 从 `origin/main` `565e5bc22dac728e7a030740d2fb1b40a91a954c`（#270 合并提交）复核。#270 的 GUI live 取证源码是 `f5758bb0d60940c4a523a1b5e14b5153b1907f8a`，已含 #261/#262 的 Core 变更；合并仅增加或修订证据及 MCP 复算脚本，未改产品代码。VoiceOver 保持各自 #265/#268 的独立取证基线。验收规则见 [KS-ARCH](../../specs/architecture.md)、[KS-DOMAIN](../../specs/domain.md)、[KS-UI](../../specs/ui.md) 与 [Protocol Contract §2.1](../../contracts/protocol-v0.1.md#21-联动改期与预测的兼容边界)。

## 验收矩阵

| #193 必需项 | 结论 | 复核证据 |
| --- | --- | --- |
| 决策与兼容合同（#188） | PASS | 核对 owner 于 2026-12-01 确认本版范围 A，后续才考虑 S3/N1；PR #207 → `f4cd181`。`ARC-016`、`SYNC-016/017`、`FR-R3-026～029`、`UI-R3-013/014`、`PROTO-013` 已入 main。#207 未更改 wire 或 ABI；#235 对旧 protobuf 为兼容新增，`buf breaking` 对合并前合同通过。 |
| 显式联动（#189） | PASS | PR #235 → `3dba9aa`。[联动与旧库证据](../task-reschedule/issue-189/README.md)及本次回归覆盖默认仅改根、显式确认后按自然日整段平移、跳过已完成后代本身但继续遍历、50/51 含根上限、不沿依赖改写、冲突时整笔拒绝及审计历史。双端 r6 只改根；r8 一次联动提交使根和子各增一个版本并新增一条历史。 |
| 可解释只读预测（#189） | PASS | 双端 [当前 R3 r8](../gui-mcp-live/r3-current/README.md) 均为 `source_revision=8`、UTC `as_of_date=2026-12-02`、`natural-day-critical-path/v1`；含首尾三天工期，最早完成 12 月 4 日，比 12 月 1 日期限晚 3 天；缺可信完整日期返回 `invalid_plan_dates`。`predictions_use_trusted_completion_and_never_write` 在真实 PostgreSQL 实跑通过，涵盖可信完成日及预测不写事实。 |
| 普通/R3 权威提交（#189） | PASS | PostgreSQL 18.6 实跑 `plan_depth_transport` 5/5、`legacy_plan_upgrade` 6/6、`watch_tls_transport` 1/1（共 12 项）。覆盖普通/R3 并发、同 revision 的字段一致、outbox 末步故障全回滚、丢响应后跨重启幂等与重新鉴权、旧库升级、`ResetRequired` 后重建，以及 Core TLS 端口的 watch change/reset。双端当前归档 r6→r9 为 R3 单任务 → 普通状态更新 → R3 联动 → 普通状态更新。 |
| GUI → 独立 MCP live（#192 / `SYNC-017`） | PASS | [#270 当前基线真实运行](../gui-mcp-live/r3-current/README.md)，证据合并 `565e5bc`，运行源码 `f5758bb`。在隔离 PostgreSQL 18.6、真实 TLS Core server、macOS AX / iOS XCTest GUI 和独立 stdio `kshift-mcp` 上，两端普通写分别提交 Alpha r6 `done`/v2、r7 `todo`/v1；R3 各端 r5–r9 五个检查点均为 `overview → get_task×3 → overview`，同项目、同 revision，ID、起止日期、状态和实体版本逐字段吻合 GUI 收据与普通/Plan 快照。[#233 / `9740814`](../gui-mcp-live/r3/README.md) 是历史参照，不作为当前基线的通过依据。 |
| 过期无部分写、watch、只读与隔离（#192） | PASS | #270 当前运行：macOS 的 r6 预览被 r7 写入抢先；iOS 的 r9 预览被 r10 抢先。再次确认均冲突并刷新；竞争写后和拒绝后的任务、历史、审计及 revision 一致，两个拒绝命令均无审计/幂等结果/outbox 行。outbox 分别连续 1–9 / 1–10。双端 watch 在 r7 断开后重放同一 r8 command 和两项变更。原始 `tools/list` 只有 5 个读工具；7 个已知写工具名返回 `read_only`，只属于 Beta 的身份读取 Alpha 项目或任务均获 `permission_denied`。 |
| 视觉与 AX（#189/#192） | PASS | [当前双端截图与 AX](../gui-mcp-live/r3-current/README.md)覆盖联动前/预览/后、浅色/深色、macOS 大号字与 iOS XXXL；iOS 暗色详情显示完整未知原因。macOS 根/子事实延期和单独的预测 AX 均核对，iOS XCTest 附件核对通过。XXXL 下部分标题和日期缩略，预计与事实延期仍可区分。视觉与 AX 不计作实际语音证据。 |
| 实际 VoiceOver（#192） | PASS | [iOS #265 / `07be88b` 与 macOS #268 / `f5758bb`](../gui-mcp-live/r3/voiceover/README.md)均留存原生系统 Caption Panel，不是 app 截图或 AX 树。iOS live r3 实际显示「预计延期 3 天」和「延期 2 天」；macOS live r6 实际显示「延期 1 天」「预计延期 4 天」「预计延期未知：缺少可信的计划起止日期」。归属与重算见下节。 |
| 后续范围（#190/#191） | N/A | MCP 写入/提案、原生导图编辑和自由节点不纳入 v0.3.0；Windows 新 R3 GUI 也不在范围。只读回归仍实跑，含 MCP 导图、权限隔离。 |

## 原生 VoiceOver 归属与复算

**macOS。** macOS 27.0.1、Xcode 27.2，`Kshift Dev` 使用隔离的本机 TLS 服务及 PostgreSQL 18；专用 probe 从 r5 直接联动到 r6，不是全量 GUI/MCP 档案的 r6 单任务场景。目读三张 [VoiceOver 窗口字幕](../gui-mcp-live/r3/voiceover/README.md#macos-live-r3-run)，逐字节对照本地原图。系统 VoiceOver 窗口 `5546` 与 Kshift 窗口 `5554` 在同一前台会话；[同屏脱敏图](../gui-mcp-live/r3/voiceover/macos/predicted-delay-in-context-redacted.png)的窄焦点框落在 `A Root` 正下方的预计标签，而非也预计四天的 `B Child`。以本地未发布原图复核了 [provenance](../gui-mcp-live/r3/voiceover/macos/provenance.json) 的原图 SHA-256，按声明的裁剪和遮罩重算，脱敏成图逐像素相同且不含元数据；不把未脱敏源图或原始服务日志加入仓库。#270 修正了两份字节相同的预测字幕原件时间：首次观察 `system-events-nav.png` 为 18:27:17；归档源 `live-prediction-caption.png` 为 18:27:52（UTC+08:00）。已按本地原件时间和 SHA-256 复核，字幕内容不变。

将 [GUI receipt](../gui-mcp-live/r3/voiceover/macos/gui-receipt.json)、[typed-client checkpoint](../gui-mcp-live/r3/voiceover/macos/r3-checkpoint-extract.json) 和 provenance 对照本地原始记录：两个 HTTPS/HTTP/2 快照均对应同一项目 `55555555-6666-4777-8888-999999999999` / r6。`A Root` 当前 11 月 28 日–30 日，原截止 11 月 29 日，事实晚 1 天；UTC 2026-12-02 加三天含首尾工期，最早完成 12 月 4 日，预估比当前截止晚 4 天。`C Missing dates` 的起止均是回退值，不能用于预测；实际字幕读出原因。历史 `-1728` 是独立 AppleScript 查询失败；此次系统窗口截取不依赖该接口或变更该授权。Caption Panel 是系统朗读文本证据，不是音频录制。

**iOS。** iPhone 18 Pro Simulator / iOS 27.0 (`24A434`) 的 demo、live 两个原始 `.xcresult` 重新提取后，各为 1 passed / 0 failed / 0 skipped；归档的两份 summary、四张导出附件逐字节匹配，#268 未改动 iOS 证据。live r3 的根任务现排 11 月 29 日–12 月 1 日，UTC 2026-12-02 起按三天工期最早于 12 月 4 日完成，预计晚 3 天；比原截止日 11 月 29 日晚 2 天，和两段系统字幕分别一致。iOS 未知原因的证据是 UI/AX；未知原因的实际字幕由 macOS 案例直接证明。

## 本次检查与剩余事项

- `./scripts/check-r0.sh` 通过（未配置可选 `MERMAID_EXTRACTOR`，跳过 Mermaid 解析）。`buf breaking` 对 #235 合并前合同快照通过。UI capability/platform boundary 检查通过。
- `audit_issue_relations.py --repo wyz541/Kshift --issue <编号>`：#187、#192、#193 各 0 错误、0 警告。#187 原生子项 #188/#189/#192/#193；#193 仍原生依赖 #188/#189/#192。#187/#192/#193 的 GitHub 状态未更改（复核时均 Open / Blocked）。严格只读 worktree 审计按当时登记的 9 个 task worktree 通过，不作清理批准。
- Rust 1.99.1，`cargo test --locked --offline -p kshift-domain -p kshift-mcp`：16 项 domain、9 项 MCP 通过。`cargo test --locked --offline -p kshift-server --test plan_depth_transport --test legacy_plan_upgrade --test watch_tls_transport -- --nocapture`：独立 loopback PostgreSQL 18.6，12 项通过，临时数据库服务已停止。
- 普通 GUI/MCP：`python3 scripts/replay-ordinary.py docs/evidence/gui-mcp-live/r3-current/ordinary`，输出与 `ordinary/replay-check.txt`（使用 `diff -u`）逐字节一致。当前与历史 R3 分别以 `python3 scripts/check-live-r3.py --archive docs/evidence/gui-mcp-live/r3-current` 与 `python3 scripts/check-live-r3.py --archive docs/evidence/gui-mcp-live/r3` 复算：各 10 个检查点，两个归档的双端 stale、outbox、watch、截图和 AX 均通过。
- SHA-256：在 `r3-current` 和 `r3/voiceover/macos` 分别执行 `shasum -a 256 -c SHA256SUMS`，150 项当前证据 + 9 项 macOS 字幕/来源，共 **159/159** 一致；另重验 iOS 四张字幕截图。
- #233 合并后的四个 main push 工作流均成功；#235 merge 的 Windows main run 为 `cancelled`，该 PR head 和 #233 merge 的 Windows run 则成功；#265 和 #268 合并后的 Operations CI 成功。绿色 CI 不替代真实桌面验收。
- 未重新启动完整 GUI/MCP E2E 或两平台 VoiceOver UI 测试；本次独立复核 #270 的当前基线真实运行与 #233 的历史归档，另核对原始 Caption Panel 与 iOS `.xcresult`；没有把离线复算或早期历史证据当作本次桌面实跑。#270 保留了首次复用 iOS 模拟器失败（未找到 `task-title`）的记录；不改产品/脚本，切换新专用模拟器后完整普通双端运行通过，根因未确定。未运行正式发布包的 UX 验收，未出包、打 tag、发布或关单。iOS 证据 README 仍误称 live 参数可选；当前脚本实际要求 endpoint、token、actor 与 CA PEM，且脚本 PASS 不等于人工判读系统字幕。此项不影响已归档证据。
