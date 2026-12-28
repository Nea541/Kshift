---
slug: /evidence/issue-632-invite-apple-protocol
title: Issue #632 — Workspace 邀请链接与 Apple 身份协议实现
type: evidence
status: review
updated: "2026-12-28"
owner: "@Nea541"
keywords:
  - Workspace
  - Invitation Link
  - Sign in with Apple
  - Protobuf
  - C ABI
  - Capability Catalog
description: 交付 #631 合同中 Workspace 邀请链接与 Sign in with Apple 的 protobuf、domain/contract、Rust client、FFI/C ABI、Swift Core、capability catalog、fixtures 与自动化验证证据。
---

# Issue #632 — Workspace 邀请链接与 Apple 身份协议实现

## 结论

PASS（#632 协议、Core 类型、Client、FFI/C ABI、Swift Core、Capability 与测试证据完成）。服务端持久化/事务由 #634 落地，Apple JWKS/authorization code/会话服务端校验由 #633 落地，真实 UI 与 `ui-map` 激活由 #635 落地；本 Issue 不伪造这些下层的成功状态。

## 交付内容

- `proto/kshift/v1/kshift.proto`
  - 新增 `WorkspaceInviteStatus`、`WorkspaceInviteErrorCode`、`WorkspaceInviteLink`。
  - `ErrorDetail` additive 新增 field 11 `workspace_invite_error`。
  - 新增 `Create/List/Revoke/AcceptWorkspaceInviteLink` 四个 additive RPC 与 request/response。
  - 不修改 `WorkspaceCommandEnvelope` 旧 wire 语义；旧 `UpsertWorkspaceMember` 保留兼容。
- `proto/kshift/sync/v1/sync.proto`
  - 建立 `kshift.sync.v1.KshiftSyncService` 协议切片、`DevicePlatform`、`SessionCredentials`、`Identity`、`SignInWithAppleRequest/Response`。
- `kshift-domain` / `kshift-contract`
  - 新增邀请链接 metadata、request/result、错误码与严格的 7 天/非空/边界校验；invite token 与 URL 的 `Debug` 脱敏。
  - 新增 protobuf 双向转换、邀请 JSON 解析和结构化 `ErrorDetail.workspace_invite_error` 映射。
- `kshift-client`
  - 新增 `create_workspace_invite_link`、`list_workspace_invite_links`、`revoke_workspace_invite_link`、`accept_workspace_invite_link`、`sign_in_with_apple` typed 方法。
  - 邀请 create/list/revoke/accept 使用 `(client_id, command_id)` + deadline/cancel；create 仅响应携带 `invite_url`，list/revoke 类型上不存在明文 URL。
  - Apple assertion/code/nonce/session token 自动脱敏并在 drop 时 zeroize；Apple authorization code 不自动重试；显式账号关联携带已有 bearer，普通登录不携带 bearer。
- `kshift-ffi` / `include/kshift_ffi.h` / Swift FFI
  - 新增五个 C ABI JSON 边界和对应 `HostClient`、Swift `KshiftClient` wrapper。
  - 邀请错误 envelope 保留 `workspace_invite_error`；新增错误与输入校验均不输出 token。
- `Sources/KshiftCore`
  - `KshiftClientProtocol` 向后兼容新增 methods（默认 fallback 保持旧 conformer 可编译）。
  - 新增 `WorkspaceInvite*` 与 `AppleSignInRequest`、`SessionCredentials`、`AppleSignInResponse` 模型及脱敏描述。
  - `RustClient` 增加严格 JSON 编码/解码与结构化错误映射。
- `capabilities/`
  - 新增 `identity.apple.sign_in`、`workspace.invite_link.create/list/revoke/accept`，共 83 capabilities / 59 RPCs。
  - 五个能力的 `core=planned`、`ui=planned`；`cli=not_applicable`、`mcp=forbidden`；client/FFI/gRPC active。
  - 更新 migration ledger、JSON Schema 的 `apple_authentication` auth 值、FFI fixtures manifest 与九份 golden fixtures。
  - `workspace.member_candidates.search` 与旧 `workspace.member.upsert` 保留兼容，不作为新邀请 UI 路径。

## 合同与安全验证

| 场景 | 验证 |
| --- | --- |
| 邀请 token 仅创建响应返回一次 | Rust TLS test：create 返回 URL；list/revoke JSON 不含 `invite_url`/token；FFI fixtures 同形 |
| 幂等重放 | 相同 `(client_id, command_id)` 的 create/accept 返回相同结果；服务端 receive count 断言 |
| 错误 envelope | expired/revoked/already_accepted/not_found 经 `ErrorDetail.workspace_invite_error` 到 `ClientError::WorkspaceInvite`，文案不回显 token |
| 取消/超时 | 预取消 token 在发起 RPC 前返回 `Cancelled`；所有 RPC 使用 bounded deadline |
| Apple 失败/成功 | invalid assertion -> `Unauthenticated` 且只发送一次；成功返回 session；linking 无 bearer 时本地 fail closed，有 bearer 时返回 `apple_identity_linked=true` |
| Secret redaction | Rust/Swift `Debug`/`description` 不包含 Apple identity token、authorization code、nonce、session token、invite URL/token |
| 兼容性 | `buf breaking --against .git#branch=main` 通过；旧 WorkspaceCommandEnvelope/Upsert 成员语义未变 |

## 自动化结果

| 检查 | 实际结果 | 证据 |
| --- | --- | --- |
| Rust format | PASS | [cargo-fmt.txt](commands/cargo-fmt.txt) |
| Rust clippy | PASS（`-D warnings`） | [cargo-clippy.txt](commands/cargo-clippy.txt) |
| Rust workspace tests | PASS（含新 TLS/contract/FFI tests） | [cargo-test.txt](commands/cargo-test.txt) |
| Swift tests | PASS（含 `InviteAppleContractTests`；macOS package build） | [swift-test.txt](commands/swift-test.txt) |
| Swift C ABI smoke | PASS：`invite_create_bytes=405 invite_list_bytes=485 apple_bytes=375` | [swift-ffi-smoke.txt](commands/swift-ffi-smoke.txt) |
| CLI adapter contract | PASS | [cli-contract.txt](commands/cli-contract.txt) |
| R0 / JSON Schema | PASS（83 capabilities / 59 RPCs） | [check-r0.txt](commands/check-r0.txt) |
| Platform + capability + reverse | PASS（60 client methods / 67 FFI symbols / 21 utilities） | [contracts.txt](commands/contracts.txt) |
| PR capability evidence | PASS | [pr-evidence.txt](commands/pr-evidence.txt) |
| macOS / iOS / simulator staticlib | PASS：三个 release slice 与 XCFramework 生成 | [xcframework-build.txt](commands/xcframework-build.txt) |
| Issue relation audit | PASS：0 error / 0 warning | [governance-audit.txt](commands/governance-audit.txt) |

## 边界与未覆盖

- 真实 Apple Developer Team/Key/Service ID/JWKS、authorization code 交换、签名/issuer/audience/nonce/expiry 服务端校验：未在本 Issue 运行；由 #633 交付。
- 邀请表持久化、事务、角色矩阵、审计、并发接受与 Workspace 版本裁决：未在本 Issue 运行；由 #634 交付。
- 真实 macOS/iOS 邀请管理/深链接受 UI 与 `swiftui.workspace.invite_link.*` / Apple 登录 UI mapping：未在本 Issue 实现；能力保持 `ui=planned`，由 #635 激活。现有 `ui-map.v1.json` 边界检查通过。
- `scripts/verify-xcframework.sh` 在提交前因 tracked tree dirty 明确拒绝（`artifact was built from a dirty tracked tree`）；提交后由 CI 在 clean commit 上复验。未将本地 dirty artifact 冒充可通过的 provenance 证据。
- 未发布 Release，未替换本地 App；Worktree 与 branch 保留，清理需 `@Nea541` 明确批准。
