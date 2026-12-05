---
slug: /evidence/issue-308-ios-workflow-cockpit
title: iOS 只读工作流驾驶舱验收证据
status: active
type: report
updated: '2026-12-05'
keywords:
  - workflow
  - iOS
  - TLS
  - PostgreSQL
description: 记录 Issue 308 的 iOS 模拟器真实服务读取、可访问性与复现步骤。
---

# iOS 只读工作流驾驶舱验收证据

**本地模拟器通过。** iOS 以当前项目和输入的已注册 Workflow ID，经 `KshiftClientFactory` → Swift Core → Rust FFI → TLS WorkflowService 读取迁移后的 PostgreSQL。r5 未发生转换：需求评审有 7 项，继承 `ios`/`macos`，方案确认锁定，Baseline 仍为草稿，且尚无交付回执。原文正文和评论是测试 provider 的受控内容，由 GitHub source RPC 读取；没有调用真实 GitHub。界面没有动作预览、确认、提交或仓库绑定入口。

环境：2026-12-05（UTC+08:00），Xcode 27.2 (`27B52`)，iPhone 18 Pro / iOS 27.0 Simulator（402pt 宽，竖屏、亮色），PostgreSQL 18.6。Before 是 #295 固定基线 `8efb4e9`，After 是本 PR 实现，使用同一 r5 fixture 配方的独立运行。Before 和 After 都是启动真实服务项目后的画面，不是 SwiftUI Preview 或离线 Demo。

| 截图 | 证据 |
| --- | --- |
| [Before：已载入项目，无入口](ios-live-before.png) / [After：入口在项目标题右侧](ios-live-entry.png) | 同一 `GitHub writes` 测试项目布局 |
| [注册 ID 入口](ios-live-registered-id.png) | 明示只读；不创建、不绑定、不载入样例 |
| [r5 驾驶舱](ios-live-r5.png) | 需求评审、7 项、继承平台及锁定的下一阶段 |
| [门禁与 Baseline](ios-live-gates.png) | 服务端门禁解释，Baseline 草稿 |
| [提供方原文](ios-live-source.png) / [写回状态](ios-live-writeback.png) | `source-v1` 正文和评论；最新 Discussion 写回状态为尚无交付回执 |

[XCTest / Swift / server 摘录](results.txt) 包含动态 UI 树检查。XCTest 在实际模拟器上发现需求评审按钮，但 `workflow-stage-solution` 只以 `StaticText` 出现，带锁定文本，无同 ID 按钮。切换到另一授权项目 `Workflow empty` 后，旧 ID 不被预填；再输入该 ID，界面显式显示加载失败，不出现旧 revision、rail 或 Demo。另两个 UI 测试验证显式 Debug Demo 和未加载项目时的入口行为。动态 VoiceOver 播报、实体键盘操作和 iOS 真机仍须人工验证；不能以 XCTest 代替人工验收。

## 给 #295 的复现步骤

1. 选定与 macOS 验收相同的候选提交，启动 iPhone 18 Pro / iOS 27.0 Simulator。先运行 `KSHIFT_CARGO_OFFLINE=1 make ios-build`，避免首次编译占用 fixture 的六分钟窗口。准备一个独立 PostgreSQL 实例；不要使用共享或生产数据库。
2. 在终端 A 启动真实 TLS fixture。`TEST_DATABASE_URL` 指向隔离实例的维护数据库；fixture 会建并清理临时数据库。每次使用新目录。

   ```bash
   export TEST_DATABASE_URL='<isolated local PostgreSQL connection URL>'
   mkdir -p build/issue-308
   out=$(mktemp -d "$PWD/build/issue-308/replay.XXXXXX")
   export KSHIFT_WORKFLOW_FIXTURE_PATH="$out/workflow.json"
   printf 'Fixture: %s\n' "$KSHIFT_WORKFLOW_FIXTURE_PATH"
   ./scripts/rust-toolchain.sh run cargo test --offline --locked -p kshift-server \
     --test github_write_integration macos_cockpit_tls_fixture -- --ignored --nocapture
   ```

3. 在终端 B，设置相同的 `KSHIFT_WORKFLOW_FIXTURE_PATH`（终端 A 输出）。用 `xcrun simctl list devices booted` 得到 `DEVICE_UDID`。运行以下命令；保留输出和附件清单。该历史 fixture 名保留给 #300 复现，现供两端使用。

   ```bash
   export KSHIFT_CARGO_OFFLINE=1
   export TEST_RUNNER_KSHIFT_IOS_WORKFLOW_FIXTURE="$(cat "$KSHIFT_WORKFLOW_FIXTURE_PATH")"
   export TEST_RUNNER_KSHIFT_IOS_WORKFLOW_CA="$(cat fixtures/tls/ca.pem)"
   result="${KSHIFT_WORKFLOW_FIXTURE_PATH%/*}/ios.xcresult"
   xcodebuild -project Kshift.xcodeproj -scheme Kshift-iOS -configuration Debug \
     -destination "platform=iOS Simulator,id=$DEVICE_UDID" \
     -derivedDataPath build/DerivedData -parallel-testing-enabled NO \
     -only-testing:Kshift-iOS-PlannerTests/KshiftIOSTests \
     -only-testing:Kshift-iOS-PlannerUITests/KshiftIOSWorkflowCockpitUITests \
     -resultBundlePath "$result" test
   xcrun xcresulttool export attachments --path "$result" --output-path "${result%.xcresult}-attachments"
   touch "${KSHIFT_WORKFLOW_FIXTURE_PATH%.*}.stop"
   ```

4. 人工重走：以 `KSHIFT_DEMO_MODE=0`、fixture JSON 的 `KSHIFT_ENDPOINT`、`KSHIFT_CA_PEM`（`fixtures/tls/ca.pem` 内容）、`KSHIFT_TLS_DOMAIN=localhost` 和 fixture 专用令牌 `workflow-owner` 启动 App。选择 `GitHub writes`，从项目页头打开“交付链路”，载入 JSON 的 `workflowID`。检查 r5、需求评审、继承平台、锁定、可横向浏览的矩阵、下方的门禁／Baseline／原文／写回。关闭后切到 `Workflow empty`，用同一个 ID 验证失败无回退。模拟器启动环境变量使用 `SIMCTL_CHILD_` 前缀。
5. 运行 `KSHIFT_CARGO_OFFLINE=1 make swift-test` 时另外启动一个 r5 fixture 并导出其 `KSHIFT_WORKFLOW_FIXTURE_PATH`。Swift 集成最后会用**已有 macOS 写路径**进行隔离的 r5→r6 兼容回归；不要与 iOS 只读截图共用同一实例。

#295 仍需在同一候选提交完成真人、实体设备、受管签名／Keychain、独立管理员、GitHub sandbox 和最终一致性验收。这些证据不批准启用生产 S3 或关闭 Issue。
