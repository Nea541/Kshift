---
slug: /evidence/github-integration-boundaries
title: GitHub Integration Decision Evidence
type: report
status: active
version: "1.0"
updated: "2026-12-01"
keywords:
  - GitHub App
  - 出站轮询
  - 事实源
  - 权限交集
  - Decision Record
description: 记录 Issue #225 的 GitHub 集成认证、同步、权限、仓库映射、读取和写入决策证据。
---

# GitHub Integration Decision Evidence

> 结论：选择 GitHub App + 用户 GitHub 授权 + 服务端出站轮询/周期对账作为基线；GitHub.com 首版先完成只读闭环，GHES 保持兼容，Webhook relay 后置且只作触发增强。Kshift 保存有界 projection，不成为 GitHub 的代码、历史或权限副本。

## 1. 决策记录

| 项目 | 值 |
| --- | --- |
| Issue | [#225](https://github.com/wyz541/Kshift/issues/225) |
| 来源 Discussion | [#211](https://github.com/wyz541/Kshift/discussions/211) |
| Owner / Decision owner | `@wyz541` |
| 日期 | `2026-12-01` |
| 类型 | Research / Decision Record |
| 最终选择 | A. GitHub App installation + user authorization + outbound polling/reconciliation baseline |
| Active Spec | [KS-INT](../specs/integration.md) |
| Integration contract | [GitHub Integration Contract v1](../contracts/github-integration-v1.md) |
| 下游交付 | [#226](https://github.com/wyz541/Kshift/issues/226)、[#227](https://github.com/wyz541/Kshift/issues/227)、[#228](https://github.com/wyz541/Kshift/issues/228)、[#229](https://github.com/wyz541/Kshift/issues/229)、[#230](https://github.com/wyz541/Kshift/issues/230)、[#231](https://github.com/wyz541/Kshift/issues/231) |

### 1.1 Decision problem

在 Kshift server 保持内网、GitHub.com 无法依赖回调内网服务、既有 Active Spec 禁止外部平台泛化导入的前提下，首版应采用哪种 GitHub 身份、数据采集、仓库映射、权限和写入模型，才能保证：

- GitHub 自有字段不被 Kshift 静默改写；
- 服务端 App 凭据不会造成用户越权；
- Webhook 漏投、重复、乱序或不可达时仍能收敛；
- Issue 原生 sub-issues 与 Kshift 本地父子任务不混淆；
- Source Reader 能显示原文而不是加工结果；
- 首版实现范围可被 #226-#231 独立消费和验收。

## 2. 选项比较

| 选项 | 优点 | 主要问题 | 结论 |
| --- | --- | --- | --- |
| A. GitHub App installation + user authorization + outbound polling | 仓库级安装、最小权限、short-lived installation token；用户授权可做权限交集和用户归因写入；不需要公网入站 | 需要管理 App、用户授权和两类 token；用户访问校验与缓存需严格实现 | **采纳** |
| B. 只用用户 OAuth token + polling | 用户归因直接；实现初期成本较低 | 多用户 refresh/revoke、配额、后台同步和离线授权复杂；不能天然提供稳定的 installation 级服务身份 | 不采纳为基线；保留为 A 的用户授权层 |
| C. Fine-grained PAT + polling | 单仓库试点最快 | 长期共享 token 面大、轮换和审计弱、难以表达用户权限交集 | 仅允许诊断/迁移，不进入产品认证 |
| D. Public webhook 直连 Kshift server | 延迟最低 | 与内网部署冲突，扩大攻击面；仍无法解决漏投和乱序 | 不采纳 |
| E. Webhook relay + direct event projection | 可缩短延迟并集中验证 | relay 增加运维和可信边界；直接投影会重蹈 delivery 不完整问题 | 仅允许后续受控 relay 作为拉取触发器 |

## 3. 官方约束依据

### 3.1 GitHub App installation token

GitHub 官方说明 installation access token 用于代表 App installation 执行仓库访问，由 App JWT 换取，响应包含 expiry、permissions 和可访问 repository；默认有效期为 1 小时。它适合服务端后台轮询，但 token 权限仍受 App 安装授权范围限制。

来源：[Generating an installation access token for a GitHub App](https://docs.github.com/en/apps/creating-github-apps/authenticating-with-a-github-app/generating-an-installation-access-token-for-a-github-app)。

结论：使用 installation token 作为 **服务端仓库级传输身份**，但不把 installation token 当作最终用户身份，也不让它绕过用户的 GitHub repository access 检查。

### 3.2 GitHub App user access token

GitHub 官方说明 user access token 可以代表用户并以该用户身份归因 App 活动，且可通过 refresh token 更新。用户授权流程还可能受 expiring token 配置和 primary email 验证约束。

来源：[Generating a user access token for a GitHub App](https://docs.github.com/en/apps/creating-github-apps/authenticating-with-a-github-app/generating-a-user-access-token-for-a-github-app)。

结论：要求访问 GitHub-backed 项目的用户完成 user authorization。读取阶段用于验证用户仓库访问；未来写入阶段使用该用户 token 和明确 actor 归因。

### 3.3 权限模型

GitHub App 的 installation permissions 由 App 配置和安装授权共同决定，且 installation token 不能获得 App 本身未被授予的权限。

来源：[Choosing permissions for a GitHub App](https://docs.github.com/en/apps/creating-github-apps/registering-a-github-app/choosing-permissions-for-a-github-app)。

结论：App 只申请首版读取所需的 repository metadata、issues、discussions、pull requests、checks、contents read 权限；写入权限在 #230 通过独立门禁启用，不提前扩大安装面。

### 3.4 Rate limit

GitHub App 的 REST/GraphQL primary limits 因使用 user access token 还是 installation access token、App 所属组织形态和 installation 范围而异，还可能叠加 secondary limits。

来源：[Rate limits for GitHub Apps](https://docs.github.com/en/apps/creating-github-apps/registering-a-github-app/rate-limits-for-github-apps)、[Rate limits for the REST API](https://docs.github.com/en/rest/using-the-rest-api/rate-limits-for-the-rest-api)。

结论：同步器必须读取 response headers 和 pinned API 行为，按剩余配额、reset time 和 `Retry-After` 自限速；不得用固定无界并发或固定 sleep 代替真实限流。

### 3.5 REST 使用和条件请求

GitHub 建议对可缓存资源使用 conditional requests、分页和适当的 Accept/API version，并避免无界请求风暴。

来源：[Best practices for using the REST API](https://docs.github.com/en/rest/using-the-rest-api/best-practices-for-using-the-rest-api)。

结论：增量同步采用 ETag/Last-Modified/cursor/`since` 等 provider-supported 机制；完整对账使用分页枚举，不用“增量页没有该对象”推断删除。

### 3.6 Webhook 验证

GitHub 官方要求使用 webhook secret 和 `X-Hub-Signature-256`（HMAC-SHA256）验证 delivery，且 payload/header 在验证前不得被代理修改。

来源：[Validating webhook deliveries](https://docs.github.com/en/webhooks/using-webhooks/validating-webhook-deliveries)。

结论：即使未来启用 relay，delivery 也只作为“触发拉取”信号；先验证签名并按 delivery id 去重，再由 outbound API 拉取事实。

### 3.7 GHES

GitHub Enterprise Server 是自托管的企业版本；GitHub Apps、API 版本、webhook 和可用字段随 GHES 版本变化。

来源：[About GitHub Enterprise Server](https://docs.github.com/en/enterprise-server@3.18/admin/overview/about-github-enterprise-server)。

结论：域模型使用可配置 web/REST/GraphQL base 和 API capability profile，从而保持 GHES 兼容。设计兼容基线为 GHES 3.18；首版只验证 GitHub.com，GHES 仍需要独立版本、origin 和 capability 验收，不能宣称自动兼容所有 GHES。

### 3.8 对象覆盖

首版读取范围使用 GitHub 官方公开的 Issue、sub-issue、Discussion、Pull Request、Commit 和 Check API/object 作为能力上限；实际可用字段、分页和 API version 必须在 #228 按 host capability 探测，不允许假设所有 GHES 版本一致。

- [REST API endpoints for issues](https://docs.github.com/en/rest/issues/issues)
- [REST API endpoints for sub-issues](https://docs.github.com/en/rest/issues/sub-issues)
- [GraphQL Discussion object](https://docs.github.com/en/graphql/reference/objects#discussion)
- [REST API endpoints for pull requests](https://docs.github.com/en/rest/pulls/pulls)
- [REST API endpoints for commits](https://docs.github.com/en/rest/commits/commits)
- [REST API endpoints for check runs](https://docs.github.com/en/rest/checks/runs)

## 4. 最终决策

### 4.1 认证

- 默认采用 GitHub App installation token 做服务端仓库访问。
- 每个使用 GitHub-backed 项目的用户必须完成 GitHub App user authorization。
- 有效权限取 Kshift 项目权限、用户 GitHub repository permission 和 App installation operation permission 的交集。
- expiring user token 使用 single-flight refresh 和原子 refresh-token rotation；失效后要求重新授权。
- installation token 只在服务端使用；用户令牌用于访问校验和未来用户归因写入。
- PAT 不作为长期产品凭据。

### 4.2 同步和网络

- GitHub.com 首版使用 outbound polling + periodic reconciliation。
- 不开放 Kshift server 公网入站，不直接依赖 GitHub webhook 回调内网。
- Webhook/relay 需要单独批准；启用后只触发拉取，不作为事实源。
- 同步正确性由增量拉取、完整对账、幂等 application 和可恢复 checkpoint 保证。
- 限流预算按 credential/identity/rate-limit resource 全局协调，不按 binding 各自计算。

### 4.3 仓库映射

- 纯本地项目允许没有 repository。
- v1 一个项目最多绑定一个 repository；一个 repository 在部署内最多绑定一个项目。
- 重复 import 复用已有 binding/project。
- Identity 使用 logical host + GitHub numeric repository ID，改名和转移不破坏绑定；web、REST 和 GraphQL base 分开配置。
- v1 不导入 GitHub Projects/Project fields；Kshift workflow status、priority 和 rank 是本地 overlay。

### 4.4 事实源和展示

- GitHub authority：GitHub 自有 metadata、正文、状态、comments、原生 sub-issue、review/check、commit。
- Kshift authority：项目成员、项目角色、本地任务、本地父子关系、link/dependency、视图、同步 cursor、write request、audit。
- Source Reader 的正文来自 GitHub 原文；Kshift 摘要、优先级和关系必须单独显示。
- Kshift 只保存有界 projection，不成为 Git/GitHub 的完整镜像或备份。

### 4.5 Read/write scope

- 首版只读：repository、Issue/sub-issues、Discussion、PR/review/check、Commit metadata、有限文件摘要。
- #230 之后才允许低风险用户归因写入：create Issue/Discussion、comment、label、assignee、milestone、close/reopen；PR 创建单独门禁。
- Merge、删除、branch rewrite、force push、权限/仓库设置写入保持拒绝。
- 所有未来写入必须有 idempotency、expected source version、用户确认、`unknown` 结果处理和 append-only audit。

## 5. 不采纳结论

- **不使用 PAT 作为产品默认认证**：共享/长期 token 无法提供可靠的多用户权限交集，且泄漏影响面过大。
- **不让 installation token 成为事实上的用户授权**：这会让服务端凭据成为越权路径。
- **不把 Kshift 设计成 General Connector 市场**：首版只做 GitHub，GHES 是同一 provider 的 host 变体。
- **不以 Webhook 作为唯一同步机制**：GitHub.com 无法保证回调到内网，漏投、重复和乱序无法自行证伪。
- **不克隆完整 Git 历史或 Discussion/Issue archive**：超出首版项目视图需求，增加存储、隐私和一致性负担。
- **不把 GitHub 原生 sub-issue 和 Kshift 本地父子任务混为一谈**：关系 authority 必须可显示、可审计。
- **不在 #225 先加 wire 桩**：合同先冻结语义和身份，RPC/FFI 在 #228-#230 的实现 PR 中按兼容规则新增。

## 6. 采纳后的实施顺序

| 顺序 | Issue | 消费的决策 |
| --- | --- | --- |
| 1 | [#226](https://github.com/wyz541/Kshift/issues/226) | 项目 Tab、项目切换、custom project、GitHub import 和 stable binding |
| 2 | [#227](https://github.com/wyz541/Kshift/issues/227) | 共享 Work List、Issue 原生 sub-issues、Kshift local parent/child authority |
| 3 | [#228](https://github.com/wyz541/Kshift/issues/228) | App/user auth、outbound polling、backfill/reconciliation、rate limit、freshness |
| 4 | [#229](https://github.com/wyz541/Kshift/issues/229) | 原文 Source Reader、multi-instance modeless window、raw/derived separation |
| 5 | [#230](https://github.com/wyz541/Kshift/issues/230) | 受控写入、权限交集、idempotency、unknown result、audit |
| 6 | [#231](https://github.com/wyz541/Kshift/issues/231) | end-to-end acceptance 和证据 |

## 7. 当前验证和未覆盖

本次研究实际执行了文档 digest、官方 URL 可达性、R0 文档门禁和 Spec 治理检查。结果如下。

```text
$ sha256sum docs/workflow.drawio
9defce4eb388cf58089ee43e8da4791fd4169676d4c1fd0959bac1889d8f2055  docs/workflow.drawio

$ python3 scripts/check_docs.py
docs: 95 Markdown files checked
json: 4 JSON files parsed
slugs: 92 unique slugs

$ python3 scripts/check_spec_governance.py
Spec-first governance: OK
Active specs: 8
Unique rule IDs: 404
Unique rule texts: 404
Historical ADRs: 10 superseded

$ ./scripts/check-r0.sh
R0 checks passed

$ urls=$(rg -o 'https://docs\.github\.com/[^) ]+' docs/evidence/github-integration-boundaries.md | sort -u)
$ failed=0
$ while IFS= read -r u; do
    code=$(curl -L -s -o /dev/null -w '%{http_code}' "$u")
    test "$code" = 200 || failed=1
  done <<< "$urls"
$ test "$failed" -eq 0
# exit 0；14/14 GitHub Docs URL 返回 HTTP 200
```

`./scripts/check-r0.sh` 中的 Mermaid extractor 因未设置 `MERMAID_EXTRACTOR` 被脚本明确跳过。URL 探测在 `2026-12-01` 执行，14 个链接全部返回 HTTP 200。

| 未运行项 | 原因 |
| --- | --- |
| GitHub App live installation / token exchange | 本 Issue 是 Research，不创建或使用生产 App 凭据 |
| GitHub.com private/public repository PoC | 由 #228 在实现/验收环境完成 |
| GHES compatibility PoC | 首版不作为发布门禁 |
| Webhook relay reachability | 设计上后置，需独立批准 |
| Rate-limit/soak/stale convergence | 由 #228 和 #231 用真实 API/故障注入证明 |

## 8. 风险与回滚

| 风险 | 控制 | 回滚 |
| --- | --- | --- |
| App private key 泄漏 | secret store、0600、轮换、最小权限、audit | 撤销 App credential，失效 token cache，不恢复旧 secret |
| 用户失去仓库权限但仍看到旧投影 | 5 分钟 access cache上限、401/403 立即失效、断开订阅 | 立即隐藏 GitHub-derived 数据并要求重新授权 |
| rate limit 导致长时间 stale | 70% 配额预算、backoff、reset等待、stale 显示 | 停止主动拉取，保留最后成功 projection，等待 reset |
| Webhook relay 被伪造/重放 | HMAC-SHA256、delivery dedupe、trigger-only | 禁用 relay，继续 polling；不信任 delivery payload |
| GitHub 对象被删除或改名 | stable numeric identity、完整对账、tombstone | 隐藏 active row，保留审计；禁止按标题自动重绑定 |
| Write 超时后重复评论/Issue | idempotency key、expected version、read-after-timeout | 标记 unknown；人工或 provider identity 确认前不重试 |

Active Spec 回滚使用 Git 中上一版 [KS-INT](../specs/integration.md)。合同回滚必须保留已发生的 write audit、tombstone 和 secret revocation 记录。
