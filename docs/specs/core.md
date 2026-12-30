---
slug: /specs/core
title: KS-CORE Kshift 产品核心规范
type: standard
status: active
updated: "2026-12-25"
owner: "@wyz541"
keywords:
  - 产品范围
  - 场景
  - 路线
  - 待办
  - 日历
  - 笔记
  - Markdown
  - 本地优先
description: 定义 Kshift 文件化待办、日历与笔记工作空间的产品目标、用户、场景、范围、非目标和交付路线。
---

# KS-CORE Kshift 产品核心规范

> 结论：Kshift 是面向个人与小团队的文件化日常工作空间，以 macOS、iOS 和 Windows 提供共享的待办清单、日历与笔记。默认游客个人空间在本地加密保存，登录后可选同步到云端；团队 Workspace 继续以服务端为权威。每个任务或笔记都是 Markdown 文档，项目管理、GitHub 聚合与人员排期作为次级能力保留。

## 1. 适用范围

本 Spec 约束产品目标、用户、场景、首版范围、非目标和路线。

本 Spec 不定义任务字段、同步算法、运行安全、UI 材质或 Release 程序。领域规则见 [Active Spec 索引](index.md)。

本文使用三个规范词。

| 规范词 | 含义 |
| --- | --- |
| 必须 | 验收前必须满足 |
| 禁止 | 不得实施；需要例外时先修改 Spec |
| 可以 | 允许实施；不影响必需验收 |

## 2. 产品定义

Kshift 把个人日常记录与小团队项目协作放进同一套文件化工作空间。用户每天打开 Kshift，应能立即看到自己的待办、排期与随手笔记，而不必先理解复杂的项目管理工作台。每个清单项、时间任务或随手记都对应一份可独立打开、可命名、可移动、可移植的 Markdown 文档。

当前问题有六项。

1. 待办、排期、随手记、聊天和项目资料分散在不同工具中。
2. 个人 Workspace 与团队 Workspace 的日常体验割裂，个人内容难以自然升级为团队协作。
3. 普通任务工具缺少 Markdown 文件语义，笔记工具又缺少可靠的日期、时间块、负责人和并发协作。
4. 纯本地文件库难以保证团队权限、 revision、冲突和日历查询的一致性。
5. 现有项目管理入口过多，日常使用时信息架构与视觉层级过重。
6. macOS、iOS 与 Windows 对同一业务事实的语义不一致。

Kshift 的目标如下。

- 提供以「待办 / 日历 / 笔记」为一级入口的个人与团队日常使用体验。
- 让 Task 与 Note 共享稳定文档身份、Workspace / Project 归属、相对 `.md` 路径、Markdown 正文、版本与事件投影。
- 保持 PostgreSQL / Core Runtime 为团队协作的唯一权威，同时让个人空间默认可离线使用：游客文档加密保存在本机，登录后可选同步到个人云端 vault；本地 Markdown 文件仍作为可移植镜像与显式导入导出形态。
- 提供个人 Workspace 与团队 Workspace 的自然切换、权限隔离和幂等共享协作。
- 继续保留既有项目、人员排期、看板、交付链路与 GitHub 只读项目上下文，但将其放入次级入口。

Kshift 继续对齐既有的可观察用户能力与内部交付门禁；Kshift 不复制参考产品的源码或技术栈。

## 3. 用户与场景

| 用户 | 主要目标 | 首版权限 |
| --- | --- | --- |
| Viewer | 查看计划、搜索任务和导出只读结果 | 只读 |
| Editor | 创建、编辑、移动和删除任务 | 项目读写 |
| Admin | 管理成员、数据库运维和备份恢复 | 全部管理权限 |

角色实施属于 R4。R2 可以先用受控测试身份。服务端必须保留最终鉴权边界。

### 3.1 P0 用户场景

| ID | 场景 | 结果 |
| --- | --- | --- |
| `SCN-001` | 用户切换到授权项目 | 只看到该项目数据 |
| `SCN-002` | 用户按人员和自然日期查看人员排期 | 任务出现在正确人员行和日期位置 |
| `SCN-003` | 用户新建或编辑任务 | 服务端提交新 revision |
| `SCN-004` | 用户拖拽任务到其他人员或日期 | 任务和事件原子更新 |
| `SCN-005` | 两名用户编辑同一任务 | 过期写入被拒绝 |
| `SCN-006` | 用户按状态、优先级或负责人筛选 | 结果保持项目隔离 |
| `SCN-007` | 个人游客断网 / 团队 Workspace 断网 | 个人空间继续本地读写并显示待同步；团队 Workspace 只读展示已授权内存快照并提示重连 |
| `SCN-008` | Admin 创建备份并恢复测试库 | 数据通过不变量检查 |
| `SCN-009` | 用户导入 GitHub repository 并打开项目 | 只看到该项目仓库对象；GitHub 原文与 Kshift 派生视图可区分 |
| `SCN-010` | 用户创建待办清单项或时间任务 | 生成一份具有稳定 ID、相对路径与 Markdown 正文的文件，并出现在待办 / 日历对应投影中 |
| `SCN-011` | 用户在日历中安排时间块 | 同一文件更新权威时间块与自然日期，日历、列表与本地镜像一致刷新 |
| `SCN-012` | 用户随手记录笔记 | 生成一份 Note 文件，可在笔记视图中预览 / 编辑 Markdown，也可被显式转换为任务文档 |
| `SCN-013` | 用户在个人与团队 Workspace 间切换 | 个人内容保持私有，团队文件按 Workspace / Project 权限共享或隐藏 |
| `SCN-014` | 用户导出或导入本地 Markdown 文件 | 正文与 frontmatter 往返一致；冲突 / 权限 / 非法路径显式失败，不静默覆盖 |
| `SCN-015` | 新安装用户启动、登录并同步个人空间 | 未配置服务端也可进入游客个人空间；登录后显式确认才上传，离线、冲突和设备撤销均有真实状态 |
| `SCN-016` | 团队 Owner 分享邀请链接，受邀者用 Apple 登录并接受 | 链接 7 天有效、单次、可撤销且不依赖联网检索；Apple 身份验证成功后才写入团队成员关系 |

首轮内网试用不设采用率、节省时间等量化业务成功指标：当前没有可靠基线、样本和测量周期（[#173](https://github.com/wyz541/Kshift/issues/173)，DEC-026）。试用后按上表记录已覆盖场景及完成结果、阻断、反馈和样本限制，由产品 owner 复盘并决定是否立独立量化指标 Issue。只收集所需的脱敏记录；不得以通过工程门禁宣称业务目标达成。发布判断见 [KS-RELEASE](release.md)。

## 4. 范围与非目标

首版范围如下。

- macOS、iOS 和 Windows 客户端；Windows 客户端使用 Rust 和 gpui，首版只进入 Preview 通道。
- Rust server、Rust client、PostgreSQL 18 共享数据库与统一 Core Runtime。
- 一级产品体验：待办清单、日历（日 / 三日 / 周 / 月 / 年 / 列表与时间块）、笔记。
- 统一文件化文档：Task 与 Note 的稳定 ID、Workspace / Project 归属、相对 `.md` 路径、Markdown 正文、可读 frontmatter 投影、版本与审计。
- 个人 Workspace 默认私有且默认游客本地加密存储；登录后可显式开启云同步；团队 Workspace 支持 7 天链接邀请（Sign in with Apple 登录后接受）、成员权限、项目、并发编辑和 revision 同步。
- 本地 Markdown 文件镜像、显式导入导出、冲突检测与恢复入口；镜像不成为第二写入路径。
- 搜索、筛选、排序、批量处理、冲突提示、子任务、依赖、甘特、历史、附件与报告。
- 次级项目管理能力：人员排期、人员与日期看板、看板、基础统计、交付链路与项目审计。
- Viewer、Editor 和 Admin 角色；受限数据库管理；备份、恢复、服务和日志管理。
- GitHub 内网 Release；GitHub.com repository import、Issue/sub-issues、Discussion、PR、review/check 和 Commit 的只读项目视图。

以下内容状态为 `rejected`。

- Web 产品。
- Android 客户端。
- 除 GitHub 以外的通用外部平台导入或 Connector 市场。
- 公网部署。
- 团队 Workspace 在无版本前置条件、离线冲突处理或权限校验时的离线写入。
- 未加密的本地业务数据落盘或默认静默上传。
- 把任意本地文件系统当作团队协作的唯一事实源；本地个人 store 仅按 Local-First Sync Contract 拥有游客个人文档权威性。
- 在没有 typed command、版本冲突和权限校验的情况下从外部队列静默写回。
- 客户端直接连接 PostgreSQL。
- SwiftUI UI 直接调用 HTTP。
- 平台各自复制产品页面和状态机。
- 自绘玻璃材质。
- 静默覆盖并发写入。
- 无界队列和无限重试。

新增平台或新增同步模型时，必须先建立 Research 或 Task Issue，并修改本 Spec。

## 5. 产品路线

每个阶段只在上游门禁通过后启动。

```mermaid
flowchart LR
  R0["R0 Active Spec / Decision Issue / Contract"] --> R1["R1 Rust Core / PostgreSQL"]
  R1 --> R2["R2 macOS + iOS MVP"]
  R2 --> R3["R3 Plan Depth / Reports"]
  R3 --> R4["R4 Operations / Backup"]
  R4 --> R5["R5 Internal Release"]
```

| 阶段 | 产品结果 | 退出条件 | Issue |
| --- | --- | --- | --- |
| R0 | 可评审的 Active Spec、Decision Issue 和合同 | Active Spec 和 Decision Issue 已建立 | [#3](https://github.com/wyz541/Kshift/issues/3) |
| R1 | 可运行的共享服务核心 | 并发、迁移和合同测试通过 | [#4](https://github.com/wyz541/Kshift/issues/4)、[#5](https://github.com/wyz541/Kshift/issues/5) |
| R2 | 文件化待办、日历与笔记 MVP（保留项目管理次级入口） | P0 E2E、文件往返、复用和 Liquid Glass 门禁通过 | [#6](https://github.com/wyz541/Kshift/issues/6)、[#7](https://github.com/wyz541/Kshift/issues/7) |
| R3 | 计划深度与复盘 | 验收数据集通过 | [#8](https://github.com/wyz541/Kshift/issues/8)、[#42](https://github.com/wyz541/Kshift/issues/42) |
| R4 | 可运营的内网产品 | 权限、备份和恢复演练通过 | [#9](https://github.com/wyz541/Kshift/issues/9) |
| R5 | 可发布的内网产品 | 安装、升级、签名和回滚证据通过 | [#9](https://github.com/wyz541/Kshift/issues/9) |

## 6. 关联 Spec 和合同

| 领域 | Active Spec |
| --- | --- |
| 项目、成员、任务、日期和历史 | [KS-DOMAIN](domain.md) |
| 运行时边界、同步、缓存和数据库 | [KS-ARCH](architecture.md) |
| GitHub 认证、事实源、仓库映射和同步边界 | [KS-INT](integration.md) |
| 安全、容量、备份和部署 | [KS-OPS](operations.md) |
| 平台、共享 UI、Liquid Glass 和无障碍 | [KS-UI](ui.md) |
| 质量门禁和 Release | [KS-RELEASE](release.md) |
| Issue、PR、标签和 Project | [KS-GOV](governance.md) |

本 Spec 不直接定义接口。产品范围约束 [Protocol Contract](../contracts/protocol-v0.1.md)、[Local-First Sync Contract](../contracts/local-first-sync-v1.md)、[GitHub Integration Contract](../contracts/github-integration-v1.md) 和 [Release Contract](../contracts/release-v0.1.md)。

## 7. 验收入口

- 产品目标、用户和场景：[Traceability](../spec/traceability.md)
- 正式评审：[R0 Spec Review](../reviews/2026-11-13-r0-spec-review.md)
- 总目标：[Issue #2](https://github.com/wyz541/Kshift/issues/2)
- 本地优先与加密同步：[Feature #598](https://github.com/wyz541/Kshift/issues/598)
- 来源讨论：[Discussion #1](https://github.com/wyz541/Kshift/discussions/1)

## 8. 变更和回滚

产品范围变化必须建立 Research 或 Task Issue。本 Spec 的变化必须同步检查下游领域 Spec、合同和 Issue 入口。

回滚此产品聚焦不能删除用户已导出的本地 Markdown 文件或既有项目数据；只能关闭新入口、恢复旧导航并保留兼容读取。

回滚使用 Git 中上一版 Active Spec。回滚不删除历史决策证据。回滚不改变已写入的产品数据。
