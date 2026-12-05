import Foundation
import KshiftFFI
import KshiftPresentation

enum WorkflowLiveProjection {
    typealias Wire = WorkflowWire

    struct Option {
        let action: WorkflowAction
        let code: Int
        let target: Int?
    }

    private static let stages: [WorkflowStage] = [
        .supplement, .review, .solution, .issue, .acceptance, .merge, .build, .artifact, .delivery, .consistency, .archive,
    ]
    private static func stage(_ code: Int) -> WorkflowStage? {
        (1...stages.count).contains(code) ? stages[code - 1] : nil
    }
    private static func attempt(_ value: Wire.Attempt) -> String {
        "\(stage(value.stage)?.title ?? "未知阶段") · 尝试 \(value.attempt)"
    }

    static func options(template: Wire.Template, instance: Wire.Instance) -> [Option] {
        guard let frontier = instance.state.active_attempts.last, stage(frontier.attempt.stage) != nil,
              !instance.locked_stages.contains(frontier.attempt.stage),
              let definition = template.stages.first(where: { $0.stage == frontier.attempt.stage }) else { return [] }
        return definition.transitions.filter { $0.from == frontier.status && (1...7).contains($0.action) }.flatMap { edge in
            let targets: [Int?] = edge.action == 7
                ? instance.state.active_attempts.filter { stage($0.attempt.stage) != nil }.map { $0.attempt.stage }
                : [nil]
            return targets.map { target in
                let title = target.flatMap(stage).map { "回退至\($0.title)" } ?? actionTitle(edge.action)
                return Option(action: .init(id: "\(edge.action):\(target ?? 0)", title: title, requiresReason: edge.guards.contains(7)),
                              code: edge.action, target: target)
            }
        }
    }

    static func snapshot(template: Wire.Template, instance: Wire.Instance, gates: Wire.Gates, options: [Option], readOnly: Bool = false) -> WorkflowCockpitSnapshot {
        let state = instance.state
        let frontier = state.active_attempts.last
        let history = instance.recent_history ?? []
        let discussion = WorkflowSourceReference(bindingID: state.discussion.binding_id, kind: 3, externalID: state.discussion.external_object_id)
        let baseline = baselineDescription(state.baseline)
        let nodes: [WorkflowCockpitNode] = template.stages.compactMap { definition in
            guard let id = stage(definition.stage) else { return nil }
            let node = state.active_attempts.first { $0.attempt.stage == definition.stage }
            let isFrontier = frontier?.attempt.stage == definition.stage
            if instance.locked_stages.contains(definition.stage) || node == nil {
                let locked = instance.locked_stages.contains(definition.stage)
                return .init(id: id, railState: locked ? .locked : .unavailable, summary: locked ? "下游阶段尚未解锁" : "服务端未返回阶段状态",
                             items: [], source: .init(label: "GitHub", state: .missing), action: .none)
            }
            guard let node else { return nil }
            let results = gates.gates.filter { $0.attempt == node.attempt }
            let items = definition.gates.map { gate in
                matrixItem(gate, node: node, requirements: gates.requirements, results: results)
            }
            var references: [WorkflowSourceReference] = []
            // The service returns references only for materialized attempts; match the full
            // identity so a rollback cannot attach invalidated evidence to the new attempt.
            for fact in (instance.active_sources ?? []).first(where: { $0.attempt == node.attempt })?.source_facts ?? [] where (2...7).contains(fact.kind) {
                let reference = WorkflowSourceReference(bindingID: fact.binding_id, kind: fact.kind,
                                                        externalID: fact.external_object_id, evidenceVersion: fact.source_version)
                if !references.contains(where: { $0.bindingID == reference.bindingID && $0.kind == reference.kind && $0.externalID == reference.externalID }) {
                    references.append(reference)
                }
            }
            if !references.contains(where: { $0.bindingID == discussion.bindingID && $0.kind == 3 && $0.externalID == discussion.externalID }) {
                if definition.stage <= 3 { references.insert(discussion, at: 0) } else { references.append(discussion) }
            }
            let label = [status(node.status), "尝试 \(node.attempt.attempt)",
                         node.intake_revision.map { "继承平台 r\($0)" }, node.baseline_version.map { "Baseline v\($0)" }]
                .compactMap { $0 }.joined(separator: " · ")
            let action: WorkflowNodeAction = !readOnly && isFrontier ? (options.isEmpty ? .unavailable("当前没有可预览的转换") : .previewOptions(options.map(\.action))) : .none
            return .init(id: id, railState: isFrontier && node.status != 4 ? .active : (node.status == 4 ? .completed : .unavailable),
                         summary: label, items: items, source: .init(label: "GitHub", state: .loading), action: action,
                         sourceReferences: references, gateExplanations: results.map(explanation))
        }
        var events = history.compactMap { event -> WorkflowEvent? in
            guard let source = event.source, let id = stage(source.stage) else { return nil }
            let destination = event.destination.map(attempt) ?? "未知目标"
            return .init(id: event.event_id, stage: id, kind: .lifecycle,
                         title: "r\(event.revision) · \(id.title) · \(actionTitle(event.action))",
                         detail: "\(attempt(source)) → \(destination)", time: time(event.occurred_at))
        }
        if let delivery = instance.writeback_delivery, let latest = events.first(where: { $0.id == delivery.event_id }) {
            events.insert(.init(id: "writeback:\(delivery.event_id)", stage: latest.stage, kind: .discussionWriteback,
                                title: deliveryTitle(delivery.operation_state), detail: deliveryDetail(delivery), time: latest.time), at: 0)
        }
        return .init(revision: state.revision, title: "交付链路", reference: "r\(state.revision)",
                     targetPlatforms: instance.inherited_platforms?.platform_keys ?? [], activeStage: frontier.flatMap { stage($0.attempt.stage) },
                     nodes: nodes, events: events, platformRevision: instance.inherited_platforms?.intake_revision,
                     baselineSummary: baseline, templateSummary: "\(template.key) v\(template.version)",
                     repositoryBindingStatus: WorkflowRepositoryBindingStatus(rawValue: instance.repository_binding_status ?? 0) ?? .unknown)
    }

    private static func matrixItem(_ gate: Wire.GateDefinition, node: Wire.Node, requirements: [Wire.EffectiveGate], results: [Wire.Gate]) -> WorkflowMatrixItem {
        let item = node.matrix_items.first { $0.gate_key == gate.key }
        let requirement = requirements.first { $0.stage == node.attempt.stage && $0.gate_key == gate.key }?.requirement
        let result = results.first { $0.gate_key == gate.key }
        let content = [item?.conclusion, requirement?.evidence_requirement, requirement?.routing_reason]
            .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        let evidence = (result?.evidence ?? item?.evidence ?? []).map { ref in
            ref.evidence_id + (ref.source_version.map { " @ \($0)" } ?? "")
        }
        let roles = item?.supporting_roles.map(role).joined(separator: "、")
        let status: WorkflowItemStatus = switch item?.status {
        case 1: .notStarted; case 2: .draft; case 3: .pendingConfirmation; case 4: .locked; default: .unknown
        }
        return .init(id: gate.key, title: gateTitle(gate.key), platformScope: gate.all_target_platforms ? .targetPlatforms : .general,
                     content: content.isEmpty ? "尚无已记录结论" : content, status: status,
                     dri: item?.dri.map { "\(role($0.role)) · \($0.actor_id)" } ?? "\(role(gate.dri_role)) · 未返回负责人",
                     support: roles?.isEmpty == false ? roles : nil,
                     evidence: requirement?.mode == 4 ? "按模板裁剪（不计入必过门禁）" : (evidence.isEmpty ? "无证据引用" : evidence.joined(separator: "、")))
    }

    static func preview(id: UUID, option: Option, decision: Wire.Decision, baseline: String) -> WorkflowTransitionPreview {
        var impacts = [baseline]
        if let destination = decision.destination { impacts.append("目标：\(attempt(destination)) · \(status(decision.edge?.to ?? 0))") }
        if let unlocked = decision.unlock_successor { impacts.append("解锁：\(attempt(unlocked))") }
        if decision.allowed, decision.edge?.guards.contains(5) == true, decision.destination?.stage == 2 {
            impacts.append("服务端将在完成需求评审时锁定 Baseline。")
        }
        if let rollback = decision.rollback {
            if let target = rollback.target_previous_attempt { impacts.append("替换：\(attempt(target))") }
            if !rollback.invalidated_downstream.isEmpty { impacts.append("失效：\(rollback.invalidated_downstream.map(attempt).joined(separator: "、"))") }
            if rollback.unfreeze_baseline { impacts.append("解冻 Baseline\(rollback.previous_locked_baseline_version.map { " v\($0)" } ?? "")") }
            if rollback.unlock_intake_metadata { impacts.append("解除需求补充与平台锁定") }
        }
        if decision.edge?.side_effects.contains(1) == true { impacts.append("执行后为 Discussion 创建写回意图；交付状态独立更新。") }
        return .init(id: id, revision: decision.current_revision, title: option.action.title, allowed: decision.allowed,
                     reasons: decision.reasons.map(reason), impacts: impacts, gates: decision.gates.map(explanation))
    }

    static func denial(_ decision: Wire.Decision) -> WorkflowCockpitError {
        if decision.reasons.contains("revision_conflict") { return .conflict(decision.current_revision) }
        return .denied(decision.reasons.isEmpty ? ["服务端未允许此转换"] : decision.reasons.map(reason))
    }

    static func error(_ error: Error) -> Error {
        if error is WorkflowCockpitError || error is CancellationError { return error }
        guard let ffi = error as? KshiftCFFIError else {
            return .unavailable("无法读取工作流数据。请检查连接配置后重试。") as WorkflowCockpitError
        }
        switch ffi.status {
        case KshiftFFIStatus.unauthenticated: return WorkflowCockpitError.unavailable("会话未授权。请检查登录或连接凭据后重试。")
        case KshiftFFIStatus.permissionDenied: return WorkflowCockpitError.denied(["当前项目权限不足"])
        case KshiftFFIStatus.notFound: return WorkflowCockpitError.unavailable("此项目中找不到此工作流。请核对 Workflow ID。")
        case KshiftFFIStatus.conflict where ffi.code == "revision_conflict" || ffi.currentRevision != nil:
            return WorkflowCockpitError.conflict(ffi.currentRevision.flatMap(Int.init(exactly:)))
        default: return WorkflowCockpitError.unavailable("工作流请求失败（\(ffi.code)）。请刷新后重试。")
        }
    }

    static func isDefinitiveRejection(_ error: Error) -> Bool {
        guard let error = error as? KshiftCFFIError else { return false }
        return [KshiftFFIStatus.unauthenticated, KshiftFFIStatus.permissionDenied, KshiftFFIStatus.notFound, KshiftFFIStatus.invalidArgument].contains(error.status)
    }

    // Labels only. The published template still supplies every row, role, and requirement.
    private static func gateTitle(_ key: String) -> String {
        switch key {
        case "current_baseline": "现状与基线"
        case "efficiency_and_benefit": "效率与收益"
        case "market_and_competition": "市场与竞品"
        case "experience_goals": "体验目标"
        case "demo": "Demo 原型"
        case "expected_effect_baseline": "预期效果 Baseline"
        case "net_benefit": "净收益与取舍"
        case "technical_feasibility": "技术可行性"
        case "development_route": "开发路线"
        case "architecture": "架构和依赖"
        case "contract_and_data": "合同与数据"
        case "platform_strategy": "平台策略"
        case "test_mapping": "测试与证据映射"
        case "risk_and_rollback": "风险与回滚"
        default: key
        }
    }

    private static func actionTitle(_ value: Int) -> String {
        switch value { case 1: "开始"; case 2: "提交核验"; case 3: "完成阶段"; case 4: "退回"; case 5: "取消阶段"; case 6: "重开"; case 7: "回退"; default: "未知动作" }
    }
    private static func status(_ value: Int) -> String {
        switch value { case 1: "未开始"; case 2: "进行中"; case 3: "待核验"; case 4: "已完成"; case 5: "已退回"; case 6: "已取消"; default: "状态未知" }
    }
    private static func role(_ value: Int) -> String {
        switch value { case 1: "Owner"; case 2: "Product"; case 3: "Design"; case 4: "Engineering"; case 5: "QA"; case 6: "Release"; case 7: "System"; default: "未知角色" }
    }
    private static func verdict(_ value: Int) -> String {
        switch value { case 1: "通过"; case 2: "未通过"; case 4: "过期"; default: "未知" }
    }
    private static func explanation(_ gate: Wire.Gate) -> String {
        (["\(gateTitle(gate.gate_key))：\(verdict(gate.verdict))", gate.explanation].compactMap { $0 } + gate.branch_results.map {
            "\($0.branch_key)：\(verdict($0.verdict))"
        }).joined(separator: " · ")
    }
    private static func reason(_ code: String) -> String {
        switch code {
        case "s3_confirmation_required": "此转换须在 macOS 的「工作流命令确认」窗口查看影响并验证身份。"
        case "role_denied": "当前角色未获准执行此动作"
        case "human_approval_required": "需要获授权的人类负责人确认"
        case "illegal_transition", "rollback_target_invalid": "当前状态不允许此迁移"
        case "reason_required": "此动作需要填写原因"
        case "gates_not_passed": "服务端门禁未全部通过"
        case "intake_lock_required": "需求补充元数据尚未锁定"
        case "baseline_guard", "baseline_lock_required": "Baseline 不满足此动作的条件"
        default: "服务端拒绝（\(code)）"
        }
    }
    private static func baselineDescription(_ baseline: Wire.Baseline?) -> String {
        guard let baseline else { return "Baseline：未返回" }
        let version = baseline.locked_versions.last
        let label: String = switch baseline.status {
        case 1: "草稿"; case 2: "已锁定"; case 3: "已解冻"; default: "状态未知"
        }
        let content = baseline.status == 2 ? version?.content : baseline.draft_content
        let details = [content?.target_metrics, content?.experience_boundaries, content?.acceptance_criteria].compactMap { $0 }.filter { !$0.isEmpty }
        return (["Baseline：\(label)" + (version.map { " · 历史锁定版本 v\($0.version)" } ?? "")] + details).joined(separator: "\n")
    }
    private static func time(_ timestamp: Wire.Timestamp?) -> String {
        guard let timestamp else { return "时间未知" }
        return Date(timeIntervalSince1970: Double(timestamp.seconds) + Double(timestamp.nanos) / 1_000_000_000).formatted(date: .abbreviated, time: .standard)
    }
    static func deliveryTitle(_ value: Int) -> String {
        switch value { case 1: "等待交付"; case 2: "已确认"; case 3: "交付失败"; case 4: "交付结果未知"; default: "尚无交付回执" }
    }
    static func deliveryDetail(_ delivery: Wire.Delivery) -> String {
        ([delivery.operation_id.map { "操作 ID：\($0)" }, delivery.handoff_error.map { "交接错误：\($0)" }].compactMap { $0 } + [
            delivery.operation_state == 4 ? "请让授权操作人员用该操作 ID 核对状态，不要重发。" : "刷新可读取最新交付状态，不会重发写回。",
        ]).joined(separator: " · ")
    }
}
