import Foundation

public enum WorkflowFixtureScenario: String, CaseIterable, Identifiable, Sendable {
    case fresh = "最新"
    case stale = "过期"
    case loading = "加载中"
    case missing = "无原文"
    case error = "读取失败"
    case permissionDenied = "权限不足"
    case unauthorized = "未授权"

    public var id: Self { self }
}

public enum WorkflowFixtureError: LocalizedError, Equatable {
    case obsoleteRevision, actionNotAllowed

    public var errorDescription: String? {
        switch self {
        case .obsoleteRevision: "样例版本已更新，请重新载入。"
        case .actionNotAllowed: "当前样例不允许此操作。"
        }
    }
}

/// In-memory data for the macOS preview only. No provider reads, writes or persistence.
public actor WorkflowCockpitFixture: WorkflowCockpitDemoBoundary {
    private let scenario: WorkflowFixtureScenario
    private let targetPlatforms: [String]
    private var activeIndex = 1
    private var revision = 1
    private var events = [
        WorkflowEvent(id: "seed-writeback", stage: .supplement, kind: .discussionWriteback,
                      title: "需求补充已写回 Discussion", detail: "样例 · Tier 和目标平台已记录。", time: "10:42"),
        WorkflowEvent(id: "seed-review", stage: .review, kind: .lifecycle,
                      title: "进入需求评审", detail: "样例 · 已提交商业与体验门禁。", time: "10:41"),
        WorkflowEvent(id: "seed-start", stage: .supplement, kind: .lifecycle,
                      title: "建立交付链路", detail: "样例 · 链路由需求补充开始。", time: "09:30")
    ]

    public init(scenario: WorkflowFixtureScenario = .fresh,
                targetPlatforms: [String] = ["macOS", "iOS", "Windows", "Server"]) {
        self.scenario = scenario
        self.targetPlatforms = targetPlatforms
    }

    public func load() -> WorkflowCockpitSnapshot { snapshot() }

    public func perform(_ request: WorkflowActionRequest) throws -> WorkflowCockpitSnapshot {
        guard request.expectedRevision == revision else { throw WorkflowFixtureError.obsoleteRevision }
        let stages = WorkflowStage.allCases
        guard let active = stages.indices.contains(activeIndex) ? stages[activeIndex] : nil,
              case let .allowed(action) = action(for: active), request.actionID == action.id else {
            throw WorkflowFixtureError.actionNotAllowed
        }

        activeIndex += 1
        revision += 1
        let time = "10:\(41 + revision)"
        let next = stages.indices.contains(activeIndex) ? "下一节点：\(stages[activeIndex].title)" : "样例链路已完成"
        events.insert(WorkflowEvent(
            id: "transition-\(revision)", stage: active, kind: .lifecycle, title: "\(active.title)已完成",
            detail: "样例 · \(next)。", time: time
        ), at: 0)
        events.insert(WorkflowEvent(
            id: "writeback-\(revision)", stage: active, kind: .discussionWriteback,
            title: "\(active.title)已写回 Discussion",
            detail: active == .review
                ? "样例 · 预期效果基线 v1 已锁定；未联系 GitHub。"
                : "样例 · 完成结果已记录；未联系 GitHub。",
            time: time
        ), at: 0)
        return snapshot()
    }

    private func snapshot() -> WorkflowCockpitSnapshot {
        let stages = WorkflowStage.allCases
        return WorkflowCockpitSnapshot(
            revision: revision, title: "统一交付工作流", reference: "RFC #288 · 交互样例", targetPlatforms: targetPlatforms,
            activeStage: stages.indices.contains(activeIndex) ? stages[activeIndex] : nil,
            nodes: stages.enumerated().map { index, stage in
                let state: WorkflowRailState = index < activeIndex ? .completed : index == activeIndex ? .active : .locked
                let template = template(for: stage)
                return WorkflowCockpitNode(
                    id: stage, railState: state, summary: template.summary,
                    items: template.rows.enumerated().map { offset, row in
                        WorkflowMatrixItem(
                            id: "\(stage.rawValue)-\(offset)", title: row.title, platformScope: row.platform,
                            content: row.content, status: itemStatus(state, row: row), dri: row.dri,
                            support: row.support, evidence: row.evidence
                        )
                    },
                    source: source(for: stage, label: template.provider),
                    action: state == .active ? action(for: stage) : .none
                )
            }, events: events
        )
    }

    private func action(for stage: WorkflowStage) -> WorkflowNodeAction {
        switch scenario {
        case .permissionDenied: return .unavailable("当前角色没有推进样例的权限。")
        case .unauthorized: return .unavailable("提供方未授权；不能推进此样例。")
        case .fresh, .stale, .loading, .missing, .error: break
        }
        let title = stage == .review ? "模拟通过评审" : "模拟完成\(stage.title)"
        return .allowed(WorkflowAction(id: "complete-\(stage.rawValue)", title: title))
    }

    private func itemStatus(_ state: WorkflowRailState, row: Row) -> WorkflowItemStatus {
        switch state {
        case .locked: .notStarted
        case .active: row.activeStatus
        case .completed: .locked
        case .unavailable: .unknown

        }
    }

    private func source(for stage: WorkflowStage, label: String) -> WorkflowProviderSource {
        let identity = "https://example.invalid/workflow-sample/\(stage.rawValue)"
        let quote = stage == .review
            ? "验证统一工作区能否减少来回切换。先确认现状、体验目标和 Demo，再冻结预期效果基线。"
            : "此条目用于演示「\(stage.title)」阶段的来源阅读。它不是提供方的真实记录。"
        let document = WorkflowSourceDocument(
            body: WorkflowSourceEntry(id: "body", author: "样例 · 陈默", time: "10:30", text: quote, deepLink: identity),
            comments: [
                WorkflowSourceEntry(id: "comment-1", author: "样例 · 林澄", time: "10:35",
                                    text: "验收材料留在节点内，方便按证据复核。", deepLink: identity + "#comment-1"),
                WorkflowSourceEntry(id: "comment-2", author: "样例 · 周允", time: "10:40",
                                    text: "阶段完成后由样例自动记录写回。", deepLink: identity + "#comment-2")
            ]
        )
        let state: WorkflowSourceState = switch scenario {
        case .fresh: .fresh(document)
        case .stale: .stale(document, explanation: "显示 10:40 缓存样例；未确认最新内容。")
        case .loading: .loading
        case .missing: .missing
        case .error: .error("样例提供方请求超时；没有可展示的原文。")
        case .permissionDenied: .permissionDenied
        case .unauthorized: .unauthorized
        }
        return WorkflowProviderSource(label: label, state: state)
    }
}

extension WorkflowCockpitFixture {
    private struct Row {
        let title: String
        let platform: WorkflowPlatformScope
        let content: String
        let activeStatus: WorkflowItemStatus
        let dri: String
        let support: String?
        let evidence: String

        init(_ title: String, _ content: String, _ dri: String, _ evidence: String,
             platform: WorkflowPlatformScope = .general, status: WorkflowItemStatus = .pendingConfirmation,
             support: String? = nil) {
            self.title = title
            self.platform = platform
            self.content = content
            self.activeStatus = status
            self.dri = dri
            self.support = support
            self.evidence = evidence
        }
    }

    private func template(for stage: WorkflowStage) -> (summary: String, provider: String, rows: [Row]) {
        switch stage {
        case .supplement:
            ("把背景、范围和边界整理成可评审的需求。", "GitHub Discussion", [
                Row("分级路由", "L1 · 战略 / 新特性，使用完整门禁。", "产品负责人", "Tier profile"),
                Row("目标平台", "后续阶段继承此处的平台清单。", "产品负责人", "Target Platforms", platform: .targetPlatforms),
                Row("背景与目标", "记录受众、现状、痛点和可衡量的业务目标。", "产品负责人", "需求背景", support: "数据分析"),
                Row("核心流程与规则", "明确用户路径、权限、状态流转和原型。", "产品负责人", "流程与 Demo"),
                Row("边界与兜底", "列出异常恢复和本次不做的范围。", "技术负责人", "异常与范围清单")
            ])
        case .review:
            ("判断收益与体验，验证 Demo，再锁定预期效果。", "GitHub Discussion · 评审", [
                Row("现状基线", "记录现有流程、效率、成本与体验。", "产品负责人", "Baseline snapshot", status: .locked, support: "数据分析"),
                Row("效率与收益", "对照现状：操作步骤减少 30%，人工耗时下降 40%。", "产品负责人", "效率 / 收益对比"),
                Row("市场与竞品", "核对用户需求、竞品做法、差异与商业约束。", "产品负责人", "调研纪要"),
                Row("体验目标", "明确关键体验与不可接受的边界。", "设计负责人", "体验说明"),
                Row("Demo 原型", "用 Demo v2 验证关键路径与平台差异。", "Demo DRI", "Demo v2", platform: .targetPlatforms),
                Row("预期效果基线", "冻结目标指标、体验边界与最终验收口径。", "决策负责人", "Expected Effect Baseline v1"),
                Row("净收益结论", "记录采纳或驳回结论及成本、风险判断。", "决策负责人", "Decision record")
            ])
        case .solution:
            ("把预期效果基线变成可实现、可验证的开发方案。", "GitHub Discussion · 方案", [
                Row("技术可行性 / 基准", "验证关键假设、技术限制与性能基准。", "技术负责人", "Tech spike / benchmark", status: .draft),
                Row("开发路线", "把预期效果基线分解为交付步骤。", "技术负责人", "路线说明"),
                Row("架构 / 模块", "对比架构备选，明确接口与依赖边界。", "架构负责人", "架构说明"),
                Row("合同 / 数据", "列出 Core API、事件及迁移影响。", "后端负责人", "合同变更"),
                Row("平台实现策略", "记录平台差异、共用边界与平台负责人。", "平台负责人", "平台方案", platform: .targetPlatforms),
                Row("测试 / 验收映射", "把基线映射到测试与验收证据。", "QA 负责人", "Traceability Matrix"),
                Row("风险 / 回滚", "记录监控、降级及不可逆副作用。", "技术负责人", "风险清单")
            ])
        case .issue:
            ("在同一工作区查看父 Feature、子工单和平台实现事项。", "GitHub Issue", [
                Row("Feature", "父 Feature · 统一交付链路", "产品负责人", "样例 Feature"),
                Row("原生 Sub-issue", "子工单 · 实现驾驶舱与来源阅读", "客户端负责人", "样例父子关系"),
                Row("任务项", "提交实现、边界测试和视觉证据。", "客户端负责人", "样例验收清单")
            ] + platformRows("实现能力", "实现并记录平台差异。", "平台负责人", "工单验收"))
        case .acceptance:
            ("汇总 PR Review、Checks 和各平台运行验收。", "GitHub · Review / Checks", [
                Row("PR Checks", "检查构建、测试和必需检查。", "CI 负责人", "Checks", platform: .provider("GitHub")),
                Row("Review", "复核代码和批准结论。", "评审负责人", "Review", platform: .provider("GitHub"))
            ] + platformRows("运行验收", "验证关键路径和异常恢复。", "QA 负责人", "运行证据"))
        case .merge:
            ("确认合并条件，并记录实际合并对象。", "GitHub Pull Request", [
                Row("合并门禁", "复核批准记录和必需检查。", "合并负责人", "合并结论"),
                Row("Merge commit", "记录合并提交及关联 PR。", "合并负责人", "合并提交", platform: .provider("GitHub"))
            ])
        case .build:
            ("按目标平台跟踪构建结果和产物。", "CI · Build", platformRows("构建产物", "记录构建结果、产物版本与摘要。", "构建负责人", "构建记录"))
        case .artifact:
            ("检查真实构建产物是否满足预期效果基线。", "CI · Artifacts", platformRows("产物验收", "复核安装、核心行为和产物摘要。", "QA 负责人", "产物验收记录"))
        case .delivery:
            ("记录各平台渠道的交付结果。", "Release · Delivery", platformRows("发布渠道", "确认渠道、版本及可获取性。", "发布负责人", "交付回执"))
        case .consistency:
            ("人工复核实际交付和冻结基线是否一致。", "GitHub Discussion · 复核", [
                Row("一致性报告", "汇总预期效果、交付证据与差异。", "交付负责人", "一致性报告", platform: .targetPlatforms),
                Row("人工签核", "负责人确认一致性结论与已知偏离。", "决策负责人", "签核记录")
            ])
        case .archive:
            ("沉淀交付证据，核对清理与关闭记录。", "GitHub Discussion · 归档", [
                Row("证据迁移", "保存唯一验收证据及索引。", "交付负责人", "证据归档"),
                Row("文档与清理", "记录规范更新、清理审批和关闭结果。", "工单负责人", "归档清单")
            ])
        }
    }

    private func platformRows(_ title: String, _ content: String, _ dri: String, _ evidence: String) -> [Row] {
        targetPlatforms.map { Row(title, content, dri, evidence, platform: .target($0)) }
    }
}
