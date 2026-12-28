---
slug: /capability-catalog
title: Kshift capability catalog
type: reference
status: active
updated: "2026-12-28"
keywords:
  - capability
  - CLI
  - MCP
  - FFI
  - Core API
description: 说明 Kshift capability catalog 的 canonical source、binding、门禁和迁移记录。
---

# Kshift capability catalog

> 结论：`capabilities/catalog.v1.json` 是跨适配器能力语义的 canonical manifest，也是版本化机器可读 snapshot。`kshift.v1` protobuf 继续是 wire schema authority。

[#294 S3 合同](contracts/workflow-v1.md#6-s3-transition-handoff-contract-294) 登记独立的 `workflow.transition.draft` 只读 MCP binding。`workflow.transition.execute`、`workflow.transition.s3.challenge`、`workflow.transition.s3.commit` 的 MCP exposure 为 `forbidden`；新 macOS UI binding 不会为未启用项目授权。

[#632](https://github.com/Nea541/Kshift/issues/632) 登记链接邀请与 Apple 身份协议能力：`workspace.invite_link.create`、`.list`、`.revoke`、`.accept` 与 `identity.apple.sign_in`。邀请写能力使用 Workspace 版本或 `(client_id, command_id)` 幂等键，MCP 全部 `forbidden`、CLI 均为 `not_applicable`；`identity.apple.sign_in` 使用 `auth=apple_authentication`，普通登录不需要 bearer，显式关联已有账号时才要求有效 bearer，并且不自动重试一次性 Apple authorization code。服务端 Core 交易由 #633/#634 接入，UI mapping 保持 `planned` 并由 #635 激活。

[#311 Automation Authorization](contracts/workflow-v1.md#8-workflow-automation-authorization-311) 预登记 `workflow.transition.automation.prepare`、`.execute` 和 `.recover`。三者使用 `auth=automation_workload`、`confirmation.automation=policy_required`，MCP 全部 `forbidden`；`.recover` 是 write，首次无 intent Recover 持久化带 server first-seen/TTL 的 observation，之后才可能持久化唯一 terminal tombstone，并使用同一 command 幂等键。gRPC/Core/client exposure 已由 #312 激活；项目仍默认未启用，policy 必须显式创建，MCP 仍为 `forbidden`。

## 文件

| 文件 | 作用 |
| --- | --- |
| [`catalog.v1.json`](../capabilities/catalog.v1.json) | capability id、Schema、effects、auth、errors、revision、recovery、exposure 和 bindings |
| [`capability-catalog.schema.json`](../schemas/capability-catalog.schema.json) | catalog 的 JSON Schema Draft 2019-09 |
| [`migration.v1.json`](../capabilities/migration.v1.json) | 现有能力迁移状态、下一步和复核日期 |
| [`adapter-utilities.v1.json`](../capabilities/adapter-utilities.v1.json) | FFI/client 本地工具分类，禁止伪装业务 capability |
| [`reverse-coverage.v1.json`](../capabilities/reverse-coverage.v1.json) | Plan 内部命令折叠和 MCP denied-tool 显式映射 |
| [`ui-map.v1.json`](../capabilities/ui-map.v1.json) | macOS/iOS SwiftUI 与 Windows gpui UI surface 到 capability id 的机器可读映射 |
| [`ui-exceptions.v1.json`](../capabilities/ui-exceptions.v1.json) | 只允许纯呈现或平台系统状态的例外登记 |
| [`ui-capability-map.schema.json`](../schemas/ui-capability-map.schema.json) | UI platform、root、禁止依赖和 mapping 的 JSON Schema |
| [`ui-exceptions.schema.json`](../schemas/ui-exceptions.schema.json) | UI-only 例外字段、枚举、owner 和复核时间 Schema |
| [`platform-capabilities.v1.json`](../capabilities/platform-capabilities.v1.json) | 平台系统、本地偏好、future capability、Windows 不适用项、local utility 和 debug/evidence harness 分类 |
| [`platform-capabilities.schema.json`](../schemas/platform-capabilities.schema.json) | 平台分类 manifest 的 JSON Schema Draft 2019-09 |
| [`fixtures/manifest.v1.json`](../capabilities/fixtures/manifest.v1.json) | adapter 与 canonical payload 的 golden fixture 清单 |

`kshift-contract` 通过 `capability_catalog()` 提供 typed loader。MCP 工具定义从 catalog 派生；CLI 按 catalog 做显式 typed dispatch。当前 CLI 开放 `project.list`、`project.overview`、`project.audit`、`task.search`、`task.get`、`task.history`、`mindmap.get`，以及要求显式 `--confirm` 的 `project.create`、`project.member.add`、`task.create`、`task.update`、`task.delete` 和 `task.batch_update`，具体用法见 [CLI 文档](cli.md)。

## 门禁

```sh
python3 scripts/check_capability_catalog.py
python3 scripts/test_check_reverse_coverage.py
python3 scripts/check_reverse_coverage.py
python3 scripts/test_check_platform_capabilities.py -v
python3 scripts/check_platform_capabilities.py
python3 scripts/test_check_capability_catalog.py
scripts/test-cli-contract.sh
python3 scripts/check_ui_capability_boundaries.py
python3 scripts/test_check_ui_capability_boundaries.py
python3 scripts/check_platform_capabilities.py
python3 scripts/test_check_platform_capabilities.py
python3 scripts/check_pr_capability_evidence.py --body-file <pr-body.md>
python3 scripts/test_check_pr_capability_evidence.py
./scripts/check-platform-boundaries.sh
```

平台分类检查已接入 R0、Ops CI 和 reverse coverage gate。

检查内容包括：

- capability id 唯一、排序稳定。
- 每个 capability 的必填字段完整。
- 写能力有 idempotency 和 confirmation 元数据。
- MCP 不暴露写能力。
- gRPC RPC 和 command variant 存在于 `buf build` descriptor set。
- Core API 和 FFI binding 指向实际方法、导出和 C header 符号。
- `adapter_schemas` 和 golden fixtures 覆盖与 canonical payload 不同的 adapter 载荷。
- MCP 工具名称存在于真实 dispatch match。
- active CLI exposure 的 `cli_dispatch` 存在且与 capability id 一致。
- migration 引用的 capability 存在。
- UI mapping 与 catalog 必须双向一致：每个 mapping 只能引用已登记的 UI-active capability，每个 UI-active capability 也必须有 mapping。
- mapping 的 platform、source 和 marker 必须存在；source 不得越出声明平台 root。
- 写能力的 mapping 必须通过 `adapter_evidence` 固定实际 Swift Core 调用点和类别对应的 FFI adapter：任务命令用 `command.rs`，GitHub 写操作用 `github.rs`。实时 workflow 写入用 `workflow.rs`，额外固定 macOS host、Swift FFI 符号和 `confirmation.ui=required`；不把 Debug fixture 计为能力。Rust `kshift-client` crate 不是 Swift UI 的直接依赖。
- `automation_workload` capability 必须使用项目 policy confirmation，`ui`/`cli` 为 `not_applicable`，MCP 为 `forbidden`；不得借用普通 bearer、GUI 会话、普通 CLI 或 S3 challenge。
- `shared-swiftui` 和 `windows-gpui` 固定存在；每个平台必须声明 Swift import、Swift source pattern、Rust module、Rust source pattern 和 Cargo dependency 禁止策略，且不能删除 `URLSession` / `URLRequest` / `import KshiftClient`、`kshift_client` / `tonic` / `sqlx`、HTTP/DB 等核心 token。
- 五个禁止策略数组必须与 canonical token 集完全相等；Cargo 依赖通过 `tomllib` 解析，并同时检查 dependency key、`value.package` alias、workspace 和 target dependencies。
- Windows mapping 必须指向 `crates/kshift-windows-gpui/**` 的真实 gpui call site，不得指向共享 helper。
- SwiftUI `TaskCommand` / `CommandEnvelope` 调用面必须逐一映射到 `task.create`、`task.update`、`task.delete` 或 `task.batch_update`。
- macOS/iOS SwiftUI 与 Windows gpui 不得直接依赖 client、gRPC、HTTP 或 DB。
- UI-only 例外不承载业务状态或网络/持久化 marker，路径不越界、未过期，且有 owner、替代验收和不超过 180 天的复核日期。
- 平台系统、本地偏好、future capability 和 not_applicable 面由独立 platform manifest 分类；平台系统/本地偏好必须有匹配 UI exception，future/not_applicable 不得伪造 exception 或 UI mapping。
- 平台分类 manifest 明确 token update/clear 和 session bootstrap 的 `local_utility` 身份，排除 debug/evidence harness，不把 Windows 缺失产品面伪装成已映射能力。
- PR 的 `## Capability 合同` 由 `pr-governance.yml` 自动校验 capability id、catalog snapshot、CLI 路径、跨适配器测试、UI mapping 和 UI-only 例外；不适用项必须有原因。

## UI mapping 规则

- `platform` 只登记 `shared-swiftui` 和 `windows-gpui`；前者 targets 固定为 macOS/iOS，后者固定为 Windows。
- 每个 `mapping` 对应一个实际 UI surface，例如编辑保存、拖动、批量状态、计划深度加载或报告生成。
- 从已加载 snapshot 派生的本地搜索和详情可以作为 `derived` capability 映射，但不得复制权限、冲突、幂等或状态机。
- 删除 catalog 能力但保留 mapping 时，边界检查失败。
- 未登记到 catalog 的 UI command 不得伪造 mapping；必须先由 catalog owner 登记 capability。
- UI-only 例外只登记 `ephemeral`、`local_preference` 或 `platform_system`，不能作为缺失业务 capability 的逃生口。
- 从 PR body 读取的 capability 证据是交付门禁；历史 PR 不批量追溯，后续 `pull_request` 事件均执行。

## 修改规则

- 不重命名已发布的 capability id。
- 改变 effect、auth、confirmation、recovery 或公开 Schema 语义时，提升 catalog major 或新增 capability id。
- 破坏性 protobuf 变化仍必须新增 package major。
- 已知边界缺口使用 `known_gap`，记录 owner、原因和不超过 180 天的复核日期。
- 不新增内容重复的第二份 capability snapshot。
- 新增 UI command surface 时，同一个 PR 更新 catalog、`ui-map.v1.json` 和跨适配器测试。

The `workflow.binding.sources`, `workflow.binding.preview` and `workflow.binding.commit` capabilities are wired only to the macOS host UI. All three require a separate operator session in addition to the account bearer, and none are available via MCP or CLI. See [Workflow Contract §7](contracts/workflow-v1.md#7-macos-imported-repository-binding-304).
