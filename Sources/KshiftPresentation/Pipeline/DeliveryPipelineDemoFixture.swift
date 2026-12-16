import Foundation

public enum DeliveryPipelineDemoFixture {
    public static let rulesetVersion: UInt32 = 1

    public static func snapshot(
        projectID: String,
        anchorObjectID: String,
        anchorKind: WorkItemKind,
        anchorStatus: WorkItemStatus,
        anchorTitle: String,
        externalObjectID: String,
        webURL: String?,
        sourceVersion: String,
        bindingID: String
    ) -> DeliveryPipelineSnapshot? {
        guard let objectKind = deliveryObjectKind(for: anchorKind),
              let effectiveNodeID = effectiveNodeID(for: anchorKind, status: anchorStatus),
              let effectiveNode = nodeSpecs.first(where: { $0.id == effectiveNodeID })
        else {
            return nil
        }

        let evaluatedAt = DeliveryPipelineTimestamp(seconds: 1_796_700_000)
        let resultVersion = "demo:\(anchorObjectID):\(anchorStatus.rawValue)"
        let nodeStates = Dictionary(
            uniqueKeysWithValues: nodeSpecs.map {
                ($0.id, nodeState(ordinal: $0.ordinal, effectiveOrdinal: effectiveNode.ordinal, status: anchorStatus))
            }
        )
        let evidence = DeliveryPipelineEvidenceRef(
            objectID: anchorObjectID,
            bindingID: bindingID,
            kind: objectKind,
            externalObjectID: externalObjectID,
            sourceVersion: sourceVersion,
            webURL: webURL ?? "https://github.com/wyz541/Kshift",
            freshness: .fresh,
            visibility: .visible,
            observedAt: evaluatedAt,
            sourceAuthority: .kshiftFact
        )
        let nodeSnapshots = nodeSpecs.map { spec in
            DeliveryPipelineNodeSnapshot(
                nodeID: spec.id,
                ordinal: spec.ordinal,
                stageID: spec.stageID,
                title: spec.title,
                description: "Demo 状态工作流节点：\(spec.title)。",
                state: nodeStates[spec.id] ?? .waiting,
                rules: ruleRecords(
                    for: spec,
                    state: nodeStates[spec.id] ?? .waiting,
                    status: anchorStatus,
                    evidence: evidence
                )
            )
        }
        let stageSnapshots = stageSpecs.map { stage in
            DeliveryPipelineStageSnapshot(
                stageID: stage.id,
                ordinal: stage.ordinal,
                title: stage.title,
                state: stageState(
                    for: stage,
                    nodeStates: nodeStates,
                    effectiveStageOrdinal: effectiveNode.ordinal
                ),
                nodeIDs: stage.nodeIDs
            )
        }
        let currentRules = nodeSnapshots.first(where: { $0.nodeID == effectiveNodeID })?.rules ?? []
        let blockerRules = anchorStatus == .review || anchorStatus == .blocked
            ? currentRules.filter { $0.severity == .blocker }
            : []
        let warningRules = anchorStatus == .review || anchorStatus == .blocked
            ? currentRules.filter { $0.severity == .warning }
            : []
        let nextRules = anchorStatus == .done ? [] : currentRules
        let templateNodes = nodeSpecs.map { spec in
            DeliveryPipelineNodeDefinition(
                nodeID: spec.id,
                ordinal: spec.ordinal,
                stageID: spec.stageID,
                title: spec.title,
                description: "Demo 状态工作流节点：\(spec.title)。",
                rules: ruleDefinitions(for: spec)
            )
        }
        let templateStages = stageSpecs.map { stage in
            let stageNodes = nodeSpecs.filter { $0.stageID == stage.id }
            return DeliveryPipelineStageDefinition(
                stageID: stage.id,
                ordinal: stage.ordinal,
                title: stage.title,
                nodeIDs: stage.nodeIDs,
                entryRuleCodes: stageNodes.first.map { ruleCodes(for: $0.id) } ?? [],
                exitRuleCodes: stageNodes.last.map { ruleCodes(for: $0.id) } ?? [],
                invariantRuleCodes: []
            )
        }
        let template = DeliveryPipelineTemplate(
            pin: DeliveryPipelineTemplatePin(
                key: "delivery_pipeline",
                version: 1,
                contentSHA256: digest("delivery_pipeline:v1")
            ),
            nodes: templateNodes,
            stages: templateStages,
            transitions: []
        )
        let ruleset = DeliveryPipelineRulesetPin(
            key: "delivery_pipeline_criteria",
            version: rulesetVersion,
            contentSHA256: digest("delivery_pipeline_criteria:v1")
        )
        let factsSource = DeliveryPipelineFactsSource(
            bindingID: bindingID,
            projectionRevision: 1,
            freshness: .fresh,
            lastSuccessAt: evaluatedAt,
            truncated: false
        )
        let anchor = DeliveryPipelineGraphObject(
            objectID: anchorObjectID,
            bindingID: bindingID,
            kind: objectKind,
            externalObjectID: externalObjectID,
            title: anchorTitle,
            sourceVersion: sourceVersion,
            webURL: webURL ?? "https://github.com/wyz541/Kshift",
            freshness: .fresh,
            visibility: .visible,
            isTruncated: false,
            lastSyncedAt: evaluatedAt,
            tombstonedAt: nil
        )
        let graph = DeliveryPipelineGraphSnapshot(
            anchorObjectID: anchorObjectID,
            objects: [anchor],
            edges: [],
            quarantined: [],
            truncated: false
        )

        return DeliveryPipelineSnapshot(
            projectID: projectID,
            anchorObjectID: anchorObjectID,
            template: template,
            ruleset: ruleset,
            factsRevision: 1,
            resultVersion: resultVersion,
            resultSHA256: digest(resultVersion),
            surfaceState: "Demo fixture · \(anchorKind.title) · \(anchorStatus.title)",
            inferredNodeID: effectiveNodeID,
            effectiveNodeID: effectiveNodeID,
            effectiveStageID: effectiveNode.stageID,
            compliance: compliance(for: anchorStatus),
            stages: stageSnapshots,
            nodes: nodeSnapshots,
            graph: graph,
            factsSources: [factsSource],
            blockers: blockerRules.map { DeliveryPipelineRuleRef(nodeID: $0.nodeID, ruleCode: $0.ruleCode) },
            warnings: warningRules.map { DeliveryPipelineRuleRef(nodeID: $0.nodeID, ruleCode: $0.ruleCode) },
            nextConditions: nextRules.map { rule in
                DeliveryPipelineNextCondition(
                    conditionID: "\(rule.nodeID):\(rule.ruleCode)",
                    nodeID: rule.nodeID,
                    ruleCode: rule.ruleCode,
                    kind: rule.kind == .freshness ? .prerequisiteGap : .factGap,
                    description: rule.nextAction
                )
            },
            evaluatedAt: evaluatedAt,
            blockedTransitionID: ""
        )
    }

    private static func deliveryObjectKind(for kind: WorkItemKind) -> DeliveryGitHubObjectKind? {
        switch kind {
        case .discussion: .discussion
        case .issue: .issue
        case .pullRequest: .pullRequest
        default: nil
        }
    }

    private static func effectiveNodeID(for kind: WorkItemKind, status: WorkItemStatus) -> String? {
        if status == .done {
            return "merge"
        }
        switch kind {
        case .discussion:
            return status == .todo ? "requirements_intake" : "requirements_review"
        case .issue:
            return status == .review ? "fix_review" : "issue_ticket"
        case .pullRequest:
            return "pr_review"
        default:
            return nil
        }
    }

    private static func compliance(for status: WorkItemStatus) -> DeliveryPipelineCompliance {
        switch status {
        case .done: .compliant
        case .review, .blocked: .blocked
        case .todo, .inProgress: .unknown
        }
    }

    private static func nodeState(
        ordinal: UInt32,
        effectiveOrdinal: UInt32,
        status: WorkItemStatus
    ) -> DeliveryPipelineNodeState {
        if ordinal < effectiveOrdinal {
            return .completed
        }
        if ordinal > effectiveOrdinal {
            return .waiting
        }
        switch status {
        case .done:
            return .completed
        case .review, .blocked:
            return .blocked
        case .todo, .inProgress:
            return .current
        }
    }

    private static func stageState(
        for stage: StageSpec,
        nodeStates: [String: DeliveryPipelineNodeState],
        effectiveStageOrdinal: UInt32
    ) -> DeliveryPipelineStageState {
        let states = stage.nodeIDs.compactMap { nodeStates[$0] }
        if states.contains(.blocked) {
            return .blocked
        }
        if states.contains(.current) {
            return .current
        }
        if !states.isEmpty, states.allSatisfy({ $0 == .completed }) {
            return .completed
        }
        return stage.ordinal < effectiveStageOrdinal ? .completed : .waiting
    }

    private static func ruleCodes(for nodeID: String) -> [String] {
        ["\(nodeID.uppercased())-01", "\(nodeID.uppercased())-02"]
    }

    private static func ruleDefinitions(for spec: NodeSpec) -> [DeliveryPipelineRuleDefinition] {
        ruleCodes(for: spec.id).enumerated().map { index, code in
            DeliveryPipelineRuleDefinition(
                ruleCode: code,
                nodeID: spec.id,
                kind: index == 0 ? .field : .freshness,
                severity: index == 0 ? .blocker : .warning,
                requirement: index == 0
                    ? "核对 \(spec.title) 的来源事实与可追溯证据。"
                    : "确认 \(spec.title) 的负责人和下一步条件。",
                source: "demo.fixture",
                nextAction: "补齐 \(spec.title) 的证据后重新读取裁决。",
                sourceAuthority: .kshiftFact
            )
        }
    }

    private static func ruleRecords(
        for spec: NodeSpec,
        state: DeliveryPipelineNodeState,
        status: WorkItemStatus,
        evidence: DeliveryPipelineEvidenceRef
    ) -> [DeliveryPipelineRuleResultRecord] {
        ruleDefinitions(for: spec).enumerated().map { index, definition in
            let result: DeliveryPipelineRuleResult
            switch state {
            case .completed:
                result = .pass
            case .blocked:
                result = index == 0 ? .fail : .unknown
            case .current:
                switch status {
                case .review:
                    result = .unknown
                case .todo, .inProgress:
                    result = index == 0 ? .unknown : .waiting
                case .blocked, .done:
                    result = .pass
                }
            case .waiting, .unspecified:
                result = .waiting
            }
            let observedValue: String
            switch state {
            case .completed:
                observedValue = "Demo fixture：节点已完成。"
            case .blocked:
                observedValue = "Demo fixture：当前节点存在未解决的阻塞。"
            case .current:
                observedValue = "Demo fixture：等待补齐当前节点证据。"
            case .waiting:
                observedValue = "Demo fixture：后续节点尚未开始。"
            case .unspecified:
                observedValue = "Demo fixture：尚未裁决。"
            }
            return DeliveryPipelineRuleResultRecord(
                ruleCode: definition.ruleCode,
                nodeID: definition.nodeID,
                kind: definition.kind,
                severity: definition.severity,
                result: result,
                requirement: definition.requirement,
                observedValue: observedValue,
                evidence: [evidence],
                nextAction: result == .pass ? "无需操作。" : definition.nextAction,
                waiver: nil,
                source: definition.source,
                sourceAuthority: definition.sourceAuthority
            )
        }
    }

    private static func digest(_ value: String) -> DeliveryPipelineBytes {
        var state = UInt64(0xcbf2_9ce4_8422_2325)
        for byte in value.utf8 {
            state = (state ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
        }
        let bytes = (0..<32).map { index -> UInt8 in
            state = (state &* 6_364_136_223_846_793_005) &+ 1_442_695_040_888_963_407
            return UInt8(truncatingIfNeeded: state >> UInt64((index % 8) * 8))
        }
        return DeliveryPipelineBytes(data: Data(bytes))
    }

    private struct NodeSpec {
        let id: String
        let ordinal: UInt32
        let stageID: String
        let title: String
    }

    private struct StageSpec {
        let id: String
        let ordinal: UInt32
        let title: String
        let nodeIDs: [String]
    }

    private static let nodeSpecs: [NodeSpec] = [
        NodeSpec(id: "requirements_intake", ordinal: 1, stageID: "requirements_intake", title: "需求补充"),
        NodeSpec(id: "auto_group", ordinal: 2, stageID: "requirements_intake", title: "自动建群"),
        NodeSpec(id: "requirements_review", ordinal: 3, stageID: "requirements_review", title: "需求评审"),
        NodeSpec(id: "solution_confirm", ordinal: 4, stageID: "development_plan", title: "方案确认"),
        NodeSpec(id: "responsibility_confirm", ordinal: 5, stageID: "development_plan", title: "责任确认"),
        NodeSpec(id: "permission_plan", ordinal: 6, stageID: "development_plan", title: "需求单与权限"),
        NodeSpec(id: "issue_ticket", ordinal: 7, stageID: "issue_work", title: "Issue 工单"),
        NodeSpec(id: "fix_review", ordinal: 8, stageID: "issue_work", title: "修复及 Review"),
        NodeSpec(id: "pr_review", ordinal: 9, stageID: "pr_acceptance", title: "PR 验收"),
        NodeSpec(id: "merge", ordinal: 10, stageID: "merge", title: "Merge"),
        NodeSpec(id: "build", ordinal: 11, stageID: "build", title: "构建"),
        NodeSpec(id: "artifact_acceptance", ordinal: 12, stageID: "build_acceptance", title: "构建产物验收"),
        NodeSpec(id: "publish", ordinal: 13, stageID: "delivery", title: "发布上传"),
        NodeSpec(id: "consistency_review", ordinal: 14, stageID: "consistency_review", title: "一致性复核与文档"),
        NodeSpec(id: "close", ordinal: 15, stageID: "archive", title: "归档关闭"),
    ]

    private static let stageSpecs: [StageSpec] = [
        StageSpec(id: "requirements_intake", ordinal: 1, title: "需求接收", nodeIDs: ["requirements_intake", "auto_group"]),
        StageSpec(id: "requirements_review", ordinal: 2, title: "需求评审", nodeIDs: ["requirements_review"]),
        StageSpec(id: "development_plan", ordinal: 3, title: "开发方案", nodeIDs: ["solution_confirm", "responsibility_confirm", "permission_plan"]),
        StageSpec(id: "issue_work", ordinal: 4, title: "Issue 工作", nodeIDs: ["issue_ticket", "fix_review"]),
        StageSpec(id: "pr_acceptance", ordinal: 5, title: "PR 验收", nodeIDs: ["pr_review"]),
        StageSpec(id: "merge", ordinal: 6, title: "合并", nodeIDs: ["merge"]),
        StageSpec(id: "build", ordinal: 7, title: "构建", nodeIDs: ["build"]),
        StageSpec(id: "build_acceptance", ordinal: 8, title: "构建验收", nodeIDs: ["artifact_acceptance"]),
        StageSpec(id: "delivery", ordinal: 9, title: "交付", nodeIDs: ["publish"]),
        StageSpec(id: "consistency_review", ordinal: 10, title: "一致性复核", nodeIDs: ["consistency_review"]),
        StageSpec(id: "archive", ordinal: 11, title: "归档", nodeIDs: ["close"]),
    ]
}
