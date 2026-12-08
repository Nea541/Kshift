import Foundation

public protocol DeliveryPipelineProviding: Sendable {
    func deliveryPipeline(
        projectID: String,
        anchorObjectID: String,
        rulesetVersion: String?
    ) async throws -> DeliveryPipelineSnapshot
}

public enum DeliveryPipelineError: LocalizedError, Equatable, Sendable {
    case unauthenticated(String)
    case permissionDenied(String)
    case invalidAnchor(String)
    case unsupportedRuleset(String)
    case rulesetChanged(String)
    case unavailable(String)
    case invalidResponse(String)
    case cancelled

    public var errorDescription: String? {
        switch self {
        case let .unauthenticated(message): "需要重新登录：\(message)"
        case let .permissionDenied(message): "无权查看此工单流水线：\(message)"
        case let .invalidAnchor(message): "主工单锚点无效：\(message)"
        case let .unsupportedRuleset(message): "规则版本不可用：\(message)"
        case let .rulesetChanged(message): "已锁定规则版本发生变化：\(message)"
        case let .unavailable(message): "流水线服务暂不可用：\(message)"
        case let .invalidResponse(message): "流水线响应无效：\(message)"
        case .cancelled: "读取已取消。"
        }
    }

    public var isPermissionDenied: Bool {
        switch self {
        case .unauthenticated, .permissionDenied: true
        default: false
        }
    }

    public var invalidatesSnapshot: Bool {
        if isPermissionDenied { return true }
        if case .invalidAnchor = self { return true }
        return false
    }
}

public protocol DeliveryPipelineWireEnum: Codable, CaseIterable, Sendable, RawRepresentable where RawValue == Int {
    static var fallback: Self { get }
    static var wireNames: [String: Int] { get }
}

public extension DeliveryPipelineWireEnum {
    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let value: Int
        if let number = try? container.decode(Int.self) {
            value = number
        } else {
            let name = try container.decode(String.self)
            guard let number = Self.wireNames[name] else {
                throw DecodingError.dataCorruptedError(
                    in: container,
                    debugDescription: "Unknown \(Self.self) value: \(name)"
                )
            }
            value = number
        }
        self = Self(rawValue: value) ?? Self.fallback
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }
}

public enum DeliveryPipelineCompliance: Int, CaseIterable, Sendable, DeliveryPipelineWireEnum {
    case unspecified = 0
    case compliant = 1
    case blocked = 2
    case unknown = 3
    case stale = 4

    public static var fallback: DeliveryPipelineCompliance { .unspecified }
    public static let wireNames = [
        "PIPELINE_COMPLIANCE_UNSPECIFIED": 0,
        "PIPELINE_COMPLIANCE_COMPLIANT": 1,
        "PIPELINE_COMPLIANCE_BLOCKED": 2,
        "PIPELINE_COMPLIANCE_UNKNOWN": 3,
        "PIPELINE_COMPLIANCE_STALE": 4,
    ]

    public var title: String {
        switch self {
        case .unspecified: "未裁决"
        case .compliant: "Compliant"
        case .blocked: "Blocked"
        case .unknown: "Unknown"
        case .stale: "Stale"
        }
    }

    public var explanation: String {
        switch self {
        case .unspecified: "Core 未返回有效裁决。"
        case .compliant: "当前有效节点内没有未豁免 Blocker。"
        case .blocked: "存在未豁免的硬性阻塞。"
        case .unknown: "缺少可证明事实，不能视为通过。"
        case .stale: "事实已过期，必须刷新后重新裁决。"
        }
    }
}

public enum DeliveryPipelineNodeState: Int, CaseIterable, Sendable, DeliveryPipelineWireEnum {
    case unspecified = 0
    case completed = 1
    case current = 2
    case waiting = 3
    case blocked = 4

    public static var fallback: DeliveryPipelineNodeState { .unspecified }
    public static let wireNames = [
        "PIPELINE_NODE_STATE_UNSPECIFIED": 0,
        "PIPELINE_NODE_STATE_COMPLETED": 1,
        "PIPELINE_NODE_STATE_CURRENT": 2,
        "PIPELINE_NODE_STATE_WAITING": 3,
        "PIPELINE_NODE_STATE_BLOCKED": 4,
    ]

    public var title: String {
        switch self {
        case .unspecified: "未裁决"
        case .completed: "已完成"
        case .current: "当前"
        case .waiting: "等待"
        case .blocked: "阻塞"
        }
    }
}

public enum DeliveryPipelineStageState: Int, CaseIterable, Sendable, DeliveryPipelineWireEnum {
    case unspecified = 0
    case completed = 1
    case current = 2
    case waiting = 3
    case blocked = 4

    public static var fallback: DeliveryPipelineStageState { .unspecified }
    public static let wireNames = [
        "PIPELINE_STAGE_STATE_UNSPECIFIED": 0,
        "PIPELINE_STAGE_STATE_COMPLETED": 1,
        "PIPELINE_STAGE_STATE_CURRENT": 2,
        "PIPELINE_STAGE_STATE_WAITING": 3,
        "PIPELINE_STAGE_STATE_BLOCKED": 4,
    ]

    public var title: String {
        switch self {
        case .unspecified: "未裁决"
        case .completed: "已完成"
        case .current: "当前"
        case .waiting: "等待"
        case .blocked: "阻塞"
        }
    }
}

public enum DeliveryPipelineTransitionKind: Int, CaseIterable, Sendable, DeliveryPipelineWireEnum {
    case unspecified = 0
    case forward = 1
    case rollback = 2
    case close = 3

    public static var fallback: DeliveryPipelineTransitionKind { .unspecified }
    public static let wireNames = [
        "PIPELINE_TRANSITION_KIND_UNSPECIFIED": 0,
        "PIPELINE_TRANSITION_KIND_FORWARD": 1,
        "PIPELINE_TRANSITION_KIND_ROLLBACK": 2,
        "PIPELINE_TRANSITION_KIND_CLOSE": 3,
    ]

    public var title: String {
        switch self {
        case .unspecified: "未定义"
        case .forward: "前进"
        case .rollback: "回退"
        case .close: "关闭"
        }
    }
}

public enum DeliveryPipelineRuleKind: Int, CaseIterable, Sendable, DeliveryPipelineWireEnum {
    case unspecified = 0
    case field = 1
    case text = 2
    case crossEntity = 3
    case temporal = 4
    case freshness = 5
    case graph = 6

    public static var fallback: DeliveryPipelineRuleKind { .unspecified }
    public static let wireNames = [
        "PIPELINE_RULE_KIND_UNSPECIFIED": 0,
        "PIPELINE_RULE_KIND_FIELD": 1,
        "PIPELINE_RULE_KIND_TEXT": 2,
        "PIPELINE_RULE_KIND_CROSS_ENTITY": 3,
        "PIPELINE_RULE_KIND_TEMPORAL": 4,
        "PIPELINE_RULE_KIND_FRESHNESS": 5,
        "PIPELINE_RULE_KIND_GRAPH": 6,
    ]

    public var title: String {
        switch self {
        case .unspecified: "未定义"
        case .field: "字段"
        case .text: "文本"
        case .crossEntity: "跨实体"
        case .temporal: "时序"
        case .freshness: "Freshness"
        case .graph: "图谱"
        }
    }
}

public enum DeliveryPipelineRuleSeverity: Int, CaseIterable, Sendable, DeliveryPipelineWireEnum {
    case unspecified = 0
    case blocker = 1
    case warning = 2

    public static var fallback: DeliveryPipelineRuleSeverity { .unspecified }
    public static let wireNames = [
        "PIPELINE_RULE_SEVERITY_UNSPECIFIED": 0,
        "PIPELINE_RULE_SEVERITY_BLOCKER": 1,
        "PIPELINE_RULE_SEVERITY_WARNING": 2,
    ]

    public var title: String {
        switch self {
        case .unspecified: "未定义"
        case .blocker: "Blocker"
        case .warning: "Warning"
        }
    }
}

public enum DeliveryPipelineRuleResult: Int, CaseIterable, Sendable, DeliveryPipelineWireEnum {
    case unspecified = 0
    case pass = 1
    case fail = 2
    case unknown = 3
    case stale = 4
    case waiting = 5

    public static var fallback: DeliveryPipelineRuleResult { .unspecified }
    public static let wireNames = [
        "PIPELINE_RULE_RESULT_UNSPECIFIED": 0,
        "PIPELINE_RULE_RESULT_PASS": 1,
        "PIPELINE_RULE_RESULT_FAIL": 2,
        "PIPELINE_RULE_RESULT_UNKNOWN": 3,
        "PIPELINE_RULE_RESULT_STALE": 4,
        "PIPELINE_RULE_RESULT_WAITING": 5,
    ]

    public var title: String {
        switch self {
        case .unspecified: "未定义"
        case .pass: "PASS"
        case .fail: "FAIL"
        case .unknown: "UNKNOWN"
        case .stale: "STALE"
        case .waiting: "WAITING"
        }
    }
}

public enum DeliveryPipelineSourceAuthority: Int, CaseIterable, Sendable, DeliveryPipelineWireEnum {
    case unspecified = 0
    case githubFact = 1
    case kshiftFact = 2
    case externalCapabilityGap = 3

    public static var fallback: DeliveryPipelineSourceAuthority { .unspecified }
    public static let wireNames = [
        "PIPELINE_SOURCE_AUTHORITY_UNSPECIFIED": 0,
        "PIPELINE_SOURCE_AUTHORITY_GITHUB_FACT": 1,
        "PIPELINE_SOURCE_AUTHORITY_KSHIFT_FACT": 2,
        "PIPELINE_SOURCE_AUTHORITY_EXTERNAL_CAPABILITY_GAP": 3,
    ]

    public var title: String {
        switch self {
        case .unspecified: "未定义"
        case .githubFact: "GitHub Fact"
        case .kshiftFact: "Kshift Fact"
        case .externalCapabilityGap: "外部能力 GAP"
        }
    }
}

public enum DeliveryPipelineConditionKind: Int, CaseIterable, Sendable, DeliveryPipelineWireEnum {
    case unspecified = 0
    case factGap = 1
    case prerequisiteGap = 2
    case flowViolation = 3
    case stateConflict = 4
    case refreshRequired = 5
    case graphIsolation = 6

    public static var fallback: DeliveryPipelineConditionKind { .unspecified }
    public static let wireNames = [
        "PIPELINE_CONDITION_KIND_UNSPECIFIED": 0,
        "PIPELINE_CONDITION_KIND_FACT_GAP": 1,
        "PIPELINE_CONDITION_KIND_PREREQUISITE_GAP": 2,
        "PIPELINE_CONDITION_KIND_FLOW_VIOLATION": 3,
        "PIPELINE_CONDITION_KIND_STATE_CONFLICT": 4,
        "PIPELINE_CONDITION_KIND_REFRESH_REQUIRED": 5,
        "PIPELINE_CONDITION_KIND_GRAPH_ISOLATION": 6,
    ]

    public var title: String {
        switch self {
        case .unspecified: "未定义"
        case .factGap: "信息缺口"
        case .prerequisiteGap: "前置缺口"
        case .flowViolation: "流转违规"
        case .stateConflict: "状态冲突"
        case .refreshRequired: "需刷新"
        case .graphIsolation: "图谱隔离"
        }
    }
}

public enum DeliveryPipelineGraphIsolationReason: Int, CaseIterable, Sendable, DeliveryPipelineWireEnum {
    case unspecified = 0
    case orphan = 1
    case multipleAnchors = 2
    case duplicateRelation = 3
    case crossBinding = 4
    case missingTarget = 5
    case cycle = 6
    case depthOrNodeLimit = 7
    case inaccessible = 8
    case truncatedSource = 9

    public static var fallback: DeliveryPipelineGraphIsolationReason { .unspecified }
    public static let wireNames = [
        "PIPELINE_GRAPH_ISOLATION_REASON_UNSPECIFIED": 0,
        "PIPELINE_GRAPH_ISOLATION_REASON_ORPHAN": 1,
        "PIPELINE_GRAPH_ISOLATION_REASON_MULTIPLE_ANCHORS": 2,
        "PIPELINE_GRAPH_ISOLATION_REASON_DUPLICATE_RELATION": 3,
        "PIPELINE_GRAPH_ISOLATION_REASON_CROSS_BINDING": 4,
        "PIPELINE_GRAPH_ISOLATION_REASON_MISSING_TARGET": 5,
        "PIPELINE_GRAPH_ISOLATION_REASON_CYCLE": 6,
        "PIPELINE_GRAPH_ISOLATION_REASON_DEPTH_OR_NODE_LIMIT": 7,
        "PIPELINE_GRAPH_ISOLATION_REASON_INACCESSIBLE": 8,
        "PIPELINE_GRAPH_ISOLATION_REASON_TRUNCATED_SOURCE": 9,
    ]

    public var title: String {
        switch self {
        case .unspecified: "未定义"
        case .orphan: "孤儿实体"
        case .multipleAnchors: "多主工单冲突"
        case .duplicateRelation: "重复关联"
        case .crossBinding: "跨绑定引用"
        case .missingTarget: "目标缺失"
        case .cycle: "循环引用"
        case .depthOrNodeLimit: "图遍历达到上限"
        case .inaccessible: "不可访问"
        case .truncatedSource: "来源截断"
        }
    }
}

public enum DeliveryGitHubFreshness: Int, CaseIterable, Sendable, DeliveryPipelineWireEnum {
    case unspecified = 0
    case backfilling = 1
    case fresh = 2
    case stale = 3
    case unauthorized = 4
    case error = 5
    case disabled = 6

    public static var fallback: DeliveryGitHubFreshness { .unspecified }
    public static let wireNames = [
        "GIT_HUB_FRESHNESS_UNSPECIFIED": 0,
        "GIT_HUB_FRESHNESS_BACKFILLING": 1,
        "GIT_HUB_FRESHNESS_FRESH": 2,
        "GIT_HUB_FRESHNESS_STALE": 3,
        "GIT_HUB_FRESHNESS_UNAUTHORIZED": 4,
        "GIT_HUB_FRESHNESS_ERROR": 5,
        "GIT_HUB_FRESHNESS_DISABLED": 6,
    ]

    public var title: String {
        switch self {
        case .unspecified: "未知"
        case .backfilling: "回填中"
        case .fresh: "Fresh"
        case .stale: "Stale"
        case .unauthorized: "未授权"
        case .error: "错误"
        case .disabled: "已停用"
        }
    }
}

public enum DeliveryGitHubObjectKind: Int, CaseIterable, Sendable, DeliveryPipelineWireEnum {
    case unspecified = 0
    case repository = 1
    case issue = 2
    case discussion = 3
    case pullRequest = 4
    case commit = 5
    case review = 6
    case checkRun = 7

    public static var fallback: DeliveryGitHubObjectKind { .unspecified }
    public static let wireNames = [
        "GIT_HUB_OBJECT_KIND_UNSPECIFIED": 0,
        "GIT_HUB_OBJECT_KIND_REPOSITORY": 1,
        "GIT_HUB_OBJECT_KIND_ISSUE": 2,
        "GIT_HUB_OBJECT_KIND_DISCUSSION": 3,
        "GIT_HUB_OBJECT_KIND_PULL_REQUEST": 4,
        "GIT_HUB_OBJECT_KIND_COMMIT": 5,
        "GIT_HUB_OBJECT_KIND_REVIEW": 6,
        "GIT_HUB_OBJECT_KIND_CHECK_RUN": 7,
    ]

    public var title: String {
        switch self {
        case .unspecified: "对象"
        case .repository: "Repository"
        case .issue: "Issue"
        case .discussion: "Discussion"
        case .pullRequest: "Pull Request"
        case .commit: "Commit"
        case .review: "Review"
        case .checkRun: "Check"
        }
    }
}

public enum DeliveryGitHubVisibility: Int, CaseIterable, Sendable, DeliveryPipelineWireEnum {
    case unspecified = 0
    case visible = 1
    case inaccessible = 2
    case deleted = 3
    case unknown = 4

    public static var fallback: DeliveryGitHubVisibility { .unspecified }
    public static let wireNames = [
        "GIT_HUB_OBJECT_VISIBILITY_UNSPECIFIED": 0,
        "GIT_HUB_OBJECT_VISIBILITY_VISIBLE": 1,
        "GIT_HUB_OBJECT_VISIBILITY_INACCESSIBLE": 2,
        "GIT_HUB_OBJECT_VISIBILITY_DELETED": 3,
        "GIT_HUB_OBJECT_VISIBILITY_UNKNOWN": 4,
    ]

    public var title: String {
        switch self {
        case .unspecified: "未知"
        case .visible: "可见"
        case .inaccessible: "不可访问"
        case .deleted: "已删除"
        case .unknown: "未知"
        }
    }
}

public struct DeliveryPipelineTimestamp: Codable, Hashable, Sendable {
    public let seconds: Int64
    public let nanos: Int32

    public init(seconds: Int64, nanos: Int32 = 0) {
        self.seconds = seconds
        self.nanos = nanos
    }

    public var date: Date {
        Date(timeIntervalSince1970: TimeInterval(seconds) + TimeInterval(nanos) / 1_000_000_000)
    }

    private enum CodingKeys: String, CodingKey { case seconds, nanos }

    public init(from decoder: Decoder) throws {
        if let single = try? decoder.singleValueContainer(),
           let value = try? single.decode(String.self) {
            let formatter = ISO8601DateFormatter()
            let fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            guard let date = formatter.date(from: value) ?? fractional.date(from: value) else {
                throw DecodingError.dataCorruptedError(
                    in: single,
                    debugDescription: "Invalid pipeline timestamp: \(value)"
                )
            }
            seconds = Int64(date.timeIntervalSince1970)
            nanos = 0
            return
        }
        let container = try decoder.container(keyedBy: CodingKeys.self)
        seconds = try container.decodeIfPresent(Int64.self, forKey: .seconds) ?? 0
        nanos = try container.decodeIfPresent(Int32.self, forKey: .nanos) ?? 0
    }
}

public struct DeliveryPipelineBytes: Codable, Hashable, Sendable {
    public let data: Data

    public init(data: Data) {
        self.data = data
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let values = try? container.decode([UInt8].self) {
            data = Data(values)
        } else if let base64 = try? container.decode(String.self),
                  let value = Data(base64Encoded: base64) {
            data = value
        } else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Expected byte array or base64 string"
            )
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode([UInt8](data))
    }

    public var hex: String {
        data.map { String(format: "%02x", $0) }.joined()
    }

    public var shortHex: String {
        let value = hex
        return value.count > 16 ? "\(value.prefix(12))…\(value.suffix(6))" : value
    }
}

public struct DeliveryPipelineTemplatePin: Codable, Hashable, Sendable {
    public let key: String
    public let version: UInt32
    public let contentSHA256: DeliveryPipelineBytes

    private enum CodingKeys: String, CodingKey {
        case key, version
        case contentSHA256 = "content_sha256"
    }
}

public struct DeliveryPipelineRulesetPin: Codable, Hashable, Sendable {
    public let key: String
    public let version: UInt32
    public let contentSHA256: DeliveryPipelineBytes

    private enum CodingKeys: String, CodingKey {
        case key, version
        case contentSHA256 = "content_sha256"
    }
}

public struct DeliveryPipelineRuleDefinition: Codable, Hashable, Sendable, Identifiable {
    public let ruleCode: String
    public let nodeID: String
    public let kind: DeliveryPipelineRuleKind
    public let severity: DeliveryPipelineRuleSeverity
    public let requirement: String
    public let source: String
    public let nextAction: String
    public let sourceAuthority: DeliveryPipelineSourceAuthority

    public var id: String { "\(nodeID):\(ruleCode)" }

    private enum CodingKeys: String, CodingKey {
        case ruleCode = "rule_code"
        case nodeID = "node_id"
        case kind, severity, requirement, source
        case nextAction = "next_action"
        case sourceAuthority = "source_authority"
    }
}

public struct DeliveryPipelineNodeDefinition: Codable, Hashable, Sendable, Identifiable {
    public let nodeID: String
    public let ordinal: UInt32
    public let stageID: String
    public let title: String
    public let description: String
    public let rules: [DeliveryPipelineRuleDefinition]

    public var id: String { nodeID }

    private enum CodingKeys: String, CodingKey {
        case nodeID = "node_id"
        case ordinal
        case stageID = "stage_id"
        case title, description, rules
    }
}

public struct DeliveryPipelineStageDefinition: Codable, Hashable, Sendable, Identifiable {
    public let stageID: String
    public let ordinal: UInt32
    public let title: String
    public let nodeIDs: [String]
    public let entryRuleCodes: [String]
    public let exitRuleCodes: [String]
    public let invariantRuleCodes: [String]

    public var id: String { stageID }

    private enum CodingKeys: String, CodingKey {
        case stageID = "stage_id"
        case ordinal, title
        case nodeIDs = "node_ids"
        case entryRuleCodes = "entry_rule_codes"
        case exitRuleCodes = "exit_rule_codes"
        case invariantRuleCodes = "invariant_rule_codes"
    }
}

public struct DeliveryPipelineTransitionDefinition: Codable, Hashable, Sendable, Identifiable {
    public let transitionID: String
    public let fromNodeID: String
    public let toNodeID: String
    public let kind: DeliveryPipelineTransitionKind
    public let requiredRuleCodes: [String]

    public var id: String { transitionID }

    private enum CodingKeys: String, CodingKey {
        case transitionID = "transition_id"
        case fromNodeID = "from_node_id"
        case toNodeID = "to_node_id"
        case kind
        case requiredRuleCodes = "required_rule_codes"
    }
}

public struct DeliveryPipelineTemplate: Codable, Hashable, Sendable {
    public let pin: DeliveryPipelineTemplatePin?
    public let nodes: [DeliveryPipelineNodeDefinition]
    public let stages: [DeliveryPipelineStageDefinition]
    public let transitions: [DeliveryPipelineTransitionDefinition]
}

public struct DeliveryPipelineWaiver: Codable, Hashable, Sendable {
    public let reason: String
    public let approver: String
    public let issuedAt: DeliveryPipelineTimestamp
    public let expiresAt: DeliveryPipelineTimestamp
    public let rulesetVersion: String

    private enum CodingKeys: String, CodingKey {
        case reason, approver
        case issuedAt = "issued_at"
        case expiresAt = "expires_at"
        case rulesetVersion = "ruleset_version"
    }
}

public struct DeliveryPipelineFactsSource: Codable, Hashable, Sendable, Identifiable {
    public let bindingID: String
    public let projectionRevision: UInt64
    public let freshness: DeliveryGitHubFreshness
    public let lastSuccessAt: DeliveryPipelineTimestamp?
    public let truncated: Bool

    public var id: String { "\(bindingID):\(projectionRevision)" }

    private enum CodingKeys: String, CodingKey {
        case bindingID = "binding_id"
        case projectionRevision = "projection_revision"
        case freshness
        case lastSuccessAt = "last_success_at"
        case truncated
    }
}

public struct DeliveryPipelineRuleRef: Codable, Hashable, Sendable, Identifiable {
    public let nodeID: String
    public let ruleCode: String

    public var id: String { "\(nodeID):\(ruleCode)" }

    private enum CodingKeys: String, CodingKey {
        case nodeID = "node_id"
        case ruleCode = "rule_code"
    }
}

public struct DeliveryPipelineNextCondition: Codable, Hashable, Sendable, Identifiable {
    public let conditionID: String
    public let nodeID: String
    public let ruleCode: String
    public let kind: DeliveryPipelineConditionKind
    public let description: String

    public var id: String { conditionID }

    private enum CodingKeys: String, CodingKey {
        case conditionID = "condition_id"
        case nodeID = "node_id"
        case ruleCode = "rule_code"
        case kind, description
    }
}

public struct DeliveryPipelineEvidenceRef: Codable, Hashable, Sendable, Identifiable {
    public let objectID: String
    public let bindingID: String
    public let kind: DeliveryGitHubObjectKind
    public let externalObjectID: String
    public let sourceVersion: String
    public let webURL: String
    public let freshness: DeliveryGitHubFreshness
    public let visibility: DeliveryGitHubVisibility
    public let observedAt: DeliveryPipelineTimestamp?
    public let sourceAuthority: DeliveryPipelineSourceAuthority

    public var id: String { "\(bindingID):\(objectID)" }

    private enum CodingKeys: String, CodingKey {
        case objectID = "object_id"
        case bindingID = "binding_id"
        case kind
        case externalObjectID = "external_object_id"
        case sourceVersion = "source_version"
        case webURL = "web_url"
        case freshness, visibility
        case observedAt = "observed_at"
        case sourceAuthority = "source_authority"
    }
}

public struct DeliveryPipelineRuleResultRecord: Codable, Hashable, Sendable, Identifiable {
    public let ruleCode: String
    public let nodeID: String
    public let kind: DeliveryPipelineRuleKind
    public let severity: DeliveryPipelineRuleSeverity
    public let result: DeliveryPipelineRuleResult
    public let requirement: String
    public let observedValue: String
    public let evidence: [DeliveryPipelineEvidenceRef]
    public let nextAction: String
    public let waiver: DeliveryPipelineWaiver?
    public let source: String
    public let sourceAuthority: DeliveryPipelineSourceAuthority

    public var id: String { "\(nodeID):\(ruleCode)" }

    private enum CodingKeys: String, CodingKey {
        case ruleCode = "rule_code"
        case nodeID = "node_id"
        case kind, severity, result, requirement
        case observedValue = "observed_value"
        case evidence
        case nextAction = "next_action"
        case waiver, source
        case sourceAuthority = "source_authority"
    }
}

public struct DeliveryPipelineNodeSnapshot: Codable, Hashable, Sendable, Identifiable {
    public let nodeID: String
    public let ordinal: UInt32
    public let stageID: String
    public let title: String
    public let description: String
    public let state: DeliveryPipelineNodeState
    public let rules: [DeliveryPipelineRuleResultRecord]

    public var id: String { nodeID }

    private enum CodingKeys: String, CodingKey {
        case nodeID = "node_id"
        case ordinal
        case stageID = "stage_id"
        case title, description, state, rules
    }
}

public struct DeliveryPipelineStageSnapshot: Codable, Hashable, Sendable, Identifiable {
    public let stageID: String
    public let ordinal: UInt32
    public let title: String
    public let state: DeliveryPipelineStageState
    public let nodeIDs: [String]

    public var id: String { stageID }

    private enum CodingKeys: String, CodingKey {
        case stageID = "stage_id"
        case ordinal, title, state
        case nodeIDs = "node_ids"
    }
}

public struct DeliveryPipelineGraphObject: Codable, Hashable, Sendable, Identifiable {
    public let objectID: String
    public let bindingID: String
    public let kind: DeliveryGitHubObjectKind
    public let externalObjectID: String
    public let title: String
    public let sourceVersion: String
    public let webURL: String
    public let freshness: DeliveryGitHubFreshness
    public let visibility: DeliveryGitHubVisibility
    public let isTruncated: Bool
    public let lastSyncedAt: DeliveryPipelineTimestamp?
    public let tombstonedAt: DeliveryPipelineTimestamp?

    public var id: String { objectID }

    private enum CodingKeys: String, CodingKey {
        case objectID = "object_id"
        case bindingID = "binding_id"
        case kind
        case externalObjectID = "external_object_id"
        case title
        case sourceVersion = "source_version"
        case webURL = "web_url"
        case freshness, visibility
        case isTruncated = "is_truncated"
        case lastSyncedAt = "last_synced_at"
        case tombstonedAt = "tombstoned_at"
    }
}

public struct DeliveryPipelineGraphEdge: Codable, Hashable, Sendable, Identifiable {
    public let edgeID: String
    public let sourceObjectID: String
    public let targetObjectID: String
    public let relationKind: String
    public let authority: String

    public var id: String { edgeID }

    private enum CodingKeys: String, CodingKey {
        case edgeID = "edge_id"
        case sourceObjectID = "source_object_id"
        case targetObjectID = "target_object_id"
        case relationKind = "relation_kind"
        case authority
    }
}

public struct DeliveryPipelineQuarantinedObject: Codable, Hashable, Sendable, Identifiable {
    public let objectID: String
    public let externalObjectID: String
    public let reason: String
    public let reasonKind: DeliveryPipelineGraphIsolationReason

    public var id: String { objectID }

    private enum CodingKeys: String, CodingKey {
        case objectID = "object_id"
        case externalObjectID = "external_object_id"
        case reason
        case reasonKind = "reason_kind"
    }
}

public struct DeliveryPipelineGraphSnapshot: Codable, Hashable, Sendable {
    public let anchorObjectID: String
    public let objects: [DeliveryPipelineGraphObject]
    public let edges: [DeliveryPipelineGraphEdge]
    public let quarantined: [DeliveryPipelineQuarantinedObject]
    public let truncated: Bool

    private enum CodingKeys: String, CodingKey {
        case anchorObjectID = "anchor_object_id"
        case objects, edges, quarantined, truncated
    }
}

public struct DeliveryPipelineSnapshot: Codable, Hashable, Sendable {
    public let projectID: String
    public let anchorObjectID: String
    public let template: DeliveryPipelineTemplate?
    public let ruleset: DeliveryPipelineRulesetPin?
    public let factsRevision: UInt64
    public let resultVersion: String
    public let resultSHA256: DeliveryPipelineBytes
    public let surfaceState: String
    public let inferredNodeID: String
    public let effectiveNodeID: String
    public let effectiveStageID: String
    public let compliance: DeliveryPipelineCompliance
    public let stages: [DeliveryPipelineStageSnapshot]
    public let nodes: [DeliveryPipelineNodeSnapshot]
    public let graph: DeliveryPipelineGraphSnapshot
    public let factsSources: [DeliveryPipelineFactsSource]
    public let blockers: [DeliveryPipelineRuleRef]
    public let warnings: [DeliveryPipelineRuleRef]
    public let nextConditions: [DeliveryPipelineNextCondition]
    public let evaluatedAt: DeliveryPipelineTimestamp?
    public let blockedTransitionID: String

    public var allRules: [DeliveryPipelineRuleResultRecord] {
        nodes.flatMap(\.rules)
    }

    public func node(id: String) -> DeliveryPipelineNodeSnapshot? {
        nodes.first { $0.nodeID == id }
    }

    public func rule(nodeID: String, ruleCode: String) -> DeliveryPipelineRuleResultRecord? {
        allRules.first { $0.nodeID == nodeID && $0.ruleCode == ruleCode }
    }

    private enum CodingKeys: String, CodingKey {
        case projectID = "project_id"
        case anchorObjectID = "anchor_object_id"
        case template, ruleset
        case factsRevision = "facts_revision"
        case resultVersion = "result_version"
        case resultSHA256 = "result_sha256"
        case surfaceState = "surface_state"
        case inferredNodeID = "inferred_node_id"
        case effectiveNodeID = "effective_node_id"
        case effectiveStageID = "effective_stage_id"
        case compliance, stages, nodes, graph
        case factsSources = "facts_sources"
        case blockers, warnings
        case nextConditions = "next_conditions"
        case evaluatedAt = "evaluated_at"
        case blockedTransitionID = "blocked_transition_id"
    }
}

public struct DeliveryPipelineResponse: Codable, Hashable, Sendable {
    public let snapshot: DeliveryPipelineSnapshot

    public init(snapshot: DeliveryPipelineSnapshot) {
        self.snapshot = snapshot
    }
}
