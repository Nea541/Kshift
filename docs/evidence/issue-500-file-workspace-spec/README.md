---
slug: /evidence/issue-500-file-workspace-spec
title: Issue #500 — 文件化待办、日历与笔记 Active Spec
type: evidence
status: review
updated: "2026-12-19"
owner: "@wyz541"
keywords:
  - Active Spec
  - 待办
  - 日历
  - 笔记
  - Markdown
  - 文件镜像
description: 记录 Feature #498 / Research #499 决策后的产品范围、文件化文档模型、服务端权威与本地镜像边界、三入口 UI 信息架构 Active Spec 更新与静态门禁结果。
---

# Issue #500 — 文件化待办、日历与笔记 Active Spec

## 结论

PASS（纯文档与规则更新；Spec governance、docs、R0 与关系审计通过，等待 PR 合并）。按 Research #499 的 Option A，在不改变任何运行时数据的前提下，把 Kshift 的产品中心更新为文件化待办、日历与笔记工作空间。

## 变更摘要

- `KS-CORE`：产品定义改为个人与团队共享的文件化日常工作空间；一级体验为待办 / 日历 / 笔记；项目、人员排期、看板、表格、交付链路与 GitHub 集成保留为次级能力；新增待办 / 时间块 / 随手记 / Workspace 切换 / Markdown 导入导出场景。
- `KS-DOMAIN`：新增 `FR-DOC-001` 至 `FR-DOC-009`，定义 Task / Note 统一 Markdown 文档、稳定 `document_id`、Workspace / Project 归属、Workspace 内唯一相对 `.md` 路径、frontmatter 投影、类型转换、创建 / 重命名 / 移动 / 删除的命令与版本边界；更新默认入口与搜索语义。
- `KS-ARCH`：新增 `ARC-DOC-001` 至 `ARC-DOC-008`，明确 PostgreSQL / Core Runtime 唯一权威、`kshift.v1` additive 文档扩展、原子写入与 revision / outbox、本地 `.md` 镜像的隔离 / 原子替换 / 冲突 / 权限清理边界；更新 `CACHE-006` 例外并新增 `CACHE-014`。
- `KS-UI`：新增 `UI-DOC-001` 至 `UI-DOC-010`，定义 macOS / iOS 一级导航仅待办 / 日历 / 笔记、高级视图次级可达、文件式列表与 Markdown 编辑器、快速捕获、个人 / 团队 Workspace 上下文、HIG 与无障碍；新增 `QA-UI-028`。
- `KS-INDEX`：同步 8 篇 Active Spec 的职责描述与更新时间。

## Before / After

Before：Kshift 的 `KS-CORE` 以项目管理协同为产品定义；`KS-DOMAIN` 只有 Task 语义，没有 Notes / 文件身份 / 相对路径；`KS-ARCH` 的缓存规则禁止业务数据写入磁盘；`KS-UI` 将人员排期、工作列表、看板、日历、表格并列为主导航。

After：产品主线为待办、日历、笔记；Task 与 Note 共享服务端权威 Markdown 文档合同；本地 `.md` 是可移植镜像而非第二写入路径；主导航聚焦三条日常主线，项目管理与 GitHub 能力作为次级入口保留。

本次为产品与架构规范变更，无运行时 UI 截图；视觉 Before/After 由后续 UI 交付子 Issue 在真实 App 中提供。

## 实际验证结果

| 检查 | 实际结果 |
| --- | --- |
| `python3 scripts/check_spec_governance.py` | PASS — 8 Active Specs；700 unique rule IDs；700 unique rule texts |
| `python3 scripts/check_docs.py` | PASS — 261 Markdown files；18 JSON files；258 unique slugs |
| `./scripts/check-r0.sh` | PASS — `R0 checks passed` |
| `python3 scripts/audit_issue_relations.py --repo Nea541/Kshift --issue 500` | PASS — 0 errors / 0 warnings |

## 证据边界与未运行项

- 本 Task 只更新 Active Spec，不包含代码、合同、迁移或 UI 实现；Rust / Swift build、runtime tests 与真实 App 验收未运行，分别由后续交付子 Issue 负责。
- `KS-CORE` 产品定位变化来自 Feature #498 与 Research #499；合同字段编号、命令命名与 migration 由合同 Task 在 Spec 门禁后确定。
- 无视觉变化，因此未生成 Before/After UI 截图。
