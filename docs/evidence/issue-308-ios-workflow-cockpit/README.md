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

**本地模拟器通过。** iOS 以当前项目和输入的已注册 Workflow ID，经 `KshiftClientFactory` → Swift Core → Rust FFI → TLS WorkflowService 读取迁移后的 PostgreSQL。r5 未发生转换：需求评审有 7 项，七个服务端门禁均显示 `通过 · passed`，继承 `ios`/`macos`，方案确认锁定，Baseline 仍为草稿，且尚无交付回执。原文正文和评论是测试 provider 的受控内容，由 GitHub source RPC 读取；没有调用真实 GitHub。界面没有动作预览、确认、提交或仓库绑定入口。

环境：2026-12-05（UTC+08:00），Xcode 27.2 (`27B52`)，iPhone 18 Pro / iOS 27.0 Simulator（402pt 宽，竖屏、亮色），PostgreSQL 18.6。Before 是 #295 固定基线 `8efb4e9`，After 是本 PR 实现，使用同一 r5 fixture 配方的独立运行。Before 和 After 都是启动真实服务项目后的画面，不是 SwiftUI Preview 或离线 Demo。

| 截图 | 证据 |
| --- | --- |
| [Before：已载入项目，无入口](ios-live-before.png) / [After：入口在项目标题右侧](ios-live-entry.png) | 同一 `GitHub writes` 测试项目布局 |
| [XXXL 的 live 入口](ios-live-entry-xxxl.png) | 实际项目标题与按钮同一行；日期不被按钮顶下去 |
| [注册 ID 入口](ios-live-registered-id.png) | 明示只读；不创建、不绑定、不载入样例 |
| [r5 驾驶舱](ios-live-r5.png) | 需求评审、7 项、继承平台及锁定的下一阶段 |
| [矩阵最右侧](ios-live-matrix-evidence.png) | 真正横滑到 DRI／门禁证据列，确认实际引用完整移入 402pt 视口，再返回第一列 |
| [门禁与 Baseline](ios-live-gates.png) | 明确断言七个门禁各为 `通过 · passed`，Baseline 为草稿而非锁定 |
| [提供方原文](ios-live-source.png) / [写回状态](ios-live-writeback.png) | `source-v1` 正文和评论；最新 Discussion 写回状态为尚无交付回执 |

[XCTest / Swift / server 摘录](results.txt) 包含动态 UI 树检查。XCTest 在实际模拟器上发现需求评审按钮，但 `workflow-stage-solution` 只以 `StaticText` 出现，带锁定文本，无同 ID 按钮。切换到另一授权项目 `Workflow empty` 后，旧 ID 不被预填；再输入该 ID，界面显式显示加载失败，不出现旧 revision、rail 或 Demo。另外验证普通 Planner Demo 无入口、显式驾驶舱 Demo 与 live 隔离、未加载项目无入口，以及 XXXL 标题行中 44pt 的 live 入口。动态 VoiceOver 播报、实体键盘操作和 iOS 真机仍须人工验证；不能以 XCTest 代替人工验收。当前切项目测试在第一次读取完成后执行；未使用可控延迟或在旧响应仍在途时切换项目，不将此结果视为竞态覆盖。

## 同机六项对照

旧 `make ios-test` 的 **UI target**：执行 51 项，39 通过、6 跳过、6 未通过；另有 host target 2 通过、1 跳过，合计 41 通过、7 跳过、6 未通过。与最初的五项不同，`testWorkListRestorationAcrossTabsAndRelaunch` 在旧完整轮次的 `KshiftIOSUITests.swift:975` 首次打开 `work-item-peek` 时失败，尚未进行 relaunch。该轮次[失败录屏截帧](work-list-full-before-fix.jpg)单独保留，不当作同机筛选轮次。

同机配对使用同一台专用 iPhone 18 Pro / iOS 27.0 (`24A434`)，Xcode 27.2 (`27B52`)，亮色、竖屏、不覆盖状态栏、禁止测试并行。同一套命令、每轮清除该专用模拟器的 Kshift 安装再安装；两侧的 `project.yml` 均用 `xcodegen generate`。执行顺序、未放宽的首次断言和判定见 [XCTest 摘录](paired-xctest.txt) 及 [同机对照截图](paired-simulator.jpg)。原始 `.xcresult` 和 `xcresulttool export attachments` 输出保留在 `build/issue-308/paired/`，未提交体积较大的结果包。

- 原 iOS host 把驾驶舱交互加入所有 Planner Demo，独立的玻璃按钮参与外层的文字基线对齐。旧 head 的紧凑标题 y 从 118 移到 125；XXXL 用例从基线的后续任务断言提前到找不到 Mia 行。修复将入口放进标题同一行，iOS Debug 入口另用 `KSHIFT_WORKFLOW_COCKPIT_DEMO=1` 显式开启；未启用的 Planner Demo 不改变布局。真实服务继续默认提供只读入口，并另验证标准字号和 XXXL 触控目标。
- Work List 的旧测试以整行中心点击，`isHittable` 不保证中心避开底部搜索覆盖区。只修布局时，同机仍录得首个 peek 未出现：AX 行 `y=728.0, h=106.7`（中心约 `781.4`），底部工具栏覆盖区从 `y=748.0` 开始，搜索栏可见区域边界 `y=798.0`；旧完整轮次的行中心约 `800.2`，直接落入搜索栏外框。用例改为点实际可见的标题文本，不改产品 Work List，不跳过打开、重启和切换标签页的恢复断言；基线的额外对照轮只应用同一处测试修正。

布局修正提交 `5a9fe1e` 上完整 `make ios-test`（两个 target）为 43 通过、8 环境跳过、5 未通过，Work List 恢复用例通过；五项首次失败与同机基线一致。本轮精确门禁／矩阵断言只修改了测试和证据，不改变布局。

复现配对：对 `8efb4e9` 保存干净副本，先运行未改测试的基线和 `aa7056a`；另对 `8efb4e9` 仅应用 `testWorkListRestorationAcrossTabsAndRelaunch` 的点击目标修正，与修正后的分支重复同一命令。每轮用新 `RESULT`，依次在相应源码目录执行。仅对专用模拟器清除 App 安装。

```bash
suite=Kshift-iOS-PlannerUITests/KshiftIOSUITests
args=()
for test in testAccessibilityTextSizeKeepsCoreActionsAvailable \
  testCompactLayoutHidesEmptyNavigationBarAndKeepsSearch \
  testCompactProjectAuditShowsEmptyStateForOtherProject \
  testCompactProjectAuditTwoTapAccessAndSnapshotContents \
  testCompactScheduleLastCardClearsFloatingAddButtonAtAccessibilitySize \
  testWorkListRestorationAcrossTabsAndRelaunch; do
  args+=("-only-testing:$suite/$test")
done
KSHIFT_CARGO_OFFLINE=1 xcodebuild -project Kshift.xcodeproj -scheme Kshift-iOS \
  -configuration Debug -destination "platform=iOS Simulator,id=$DEVICE_UDID" \
  -derivedDataPath build/DerivedData -parallel-testing-enabled NO \
  "${args[@]}" -resultBundlePath "$RESULT" test
xcrun xcresulttool export attachments --path "$RESULT" --output-path "${RESULT%.xcresult}-attachments"
```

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
