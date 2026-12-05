import Foundation

/// Display-only boundary. Live mutation is deliberately not a fixture operation.
public protocol WorkflowCockpitBoundary: Sendable {
    func load() async throws -> WorkflowCockpitSnapshot
}

public protocol WorkflowCockpitDemoBoundary: WorkflowCockpitBoundary {
    func perform(_ request: WorkflowActionRequest) async throws -> WorkflowCockpitSnapshot
}

public protocol WorkflowCockpitReadBoundary: WorkflowCockpitBoundary {
    func readSource(_ reference: WorkflowSourceReference) async -> WorkflowProviderSource
}

public protocol WorkflowCockpitLiveBoundary: WorkflowCockpitReadBoundary {
    func preview(_ request: WorkflowActionRequest, reason: String?) async throws -> WorkflowTransitionPreview
    func execute(_ preview: WorkflowTransitionPreview) async throws
}

public protocol WorkflowCockpitReadProviding: Sendable {
    func readOnlyWorkflowCockpit(projectID: String, workflowID: UUID) -> any WorkflowCockpitReadBoundary
}

public protocol WorkflowCockpitProviding: Sendable {
    func workflowCockpit(projectID: String, workflowID: UUID) -> any WorkflowCockpitLiveBoundary
}

public struct WorkflowSourceReference: Hashable, Identifiable, Sendable {
    public let bindingID: String
    public let kind: Int
    public let externalID: String
    public let evidenceVersion: String?
    public var id: Self { self }
    public var title: String {
        switch kind {
        case 2: "Issue / Feature"
        case 3: "Discussion"
        case 4: "Pull Request"
        default: "GitHub 来源"
        }
    }

    public init(bindingID: String, kind: Int, externalID: String, evidenceVersion: String? = nil) {
        self.bindingID = bindingID
        self.kind = kind
        self.externalID = externalID
        self.evidenceVersion = evidenceVersion
    }
}

public struct WorkflowTransitionPreview: Identifiable, Sendable {
    public let id: UUID
    public let revision: Int
    public let title: String
    public let allowed: Bool
    public let reasons: [String]
    public let impacts: [String]
    public let gates: [String]

    public init(id: UUID, revision: Int, title: String, allowed: Bool, reasons: [String], impacts: [String], gates: [String]) {
        self.id = id
        self.revision = revision
        self.title = title
        self.allowed = allowed
        self.reasons = reasons
        self.impacts = impacts
        self.gates = gates
    }
}

public enum WorkflowCockpitError: LocalizedError, Equatable, Sendable {
    case conflict(Int?)
    case denied([String])
    case outcomeUnknown
    case unavailable(String)

    public var errorDescription: String? {
        switch self {
        case let .conflict(revision):
            "版本冲突\(revision.map { "（服务端 r\($0)）" } ?? "")。请刷新并重新预览。"
        case let .denied(reasons): reasons.joined(separator: "；") + "。请刷新，或联系相应负责人。"
        case .outcomeUnknown: "提交结果未知。仅可安全重试同一命令；不要新建命令或手动重发 Discussion 写回。"
        case let .unavailable(explanation): explanation
        }
    }
}

public enum WorkflowStage: String, CaseIterable, Identifiable, Sendable {
    case supplement, review, solution, issue, acceptance, merge, build, artifact, delivery, consistency, archive

    public var id: Self { self }
    public var title: String {
        switch self {
        case .supplement: "需求补充"
        case .review: "需求评审"
        case .solution: "方案确认"
        case .issue: "Issue 工单"
        case .acceptance: "PR 验收"
        case .merge: "Merge"
        case .build: "构建"
        case .artifact: "构建产物验收"
        case .delivery: "交付"
        case .consistency: "一致性复核"
        case .archive: "归档"
        }
    }
}

public enum WorkflowRailState: String, Sendable {
    case completed = "已完成"
    case active = "当前阶段"
    case locked = "锁定"
    case unavailable = "状态未知"

    public var isSelectable: Bool { self == .active || self == .completed }
}

public enum WorkflowItemStatus: String, CaseIterable, Sendable {
    case notStarted = "未开始"
    case draft = "草稿中"
    case pendingConfirmation = "待确认"
    case locked = "已锁定"
    case unknown = "未知"
}

public enum WorkflowPlatformScope: Equatable, Sendable {
    case general
    case provider(String)
    case targetPlatforms
    case target(String)

    public func labels(targetPlatforms: [String]) -> [String] {
        switch self {
        case .general: ["通用"]
        case let .provider(name), let .target(name): [name]
        case .targetPlatforms: targetPlatforms
        }
    }
}

public struct WorkflowMatrixItem: Identifiable, Sendable {
    public let id: String
    public let title: String
    public let platformScope: WorkflowPlatformScope
    public let content: String
    public let status: WorkflowItemStatus
    public let dri: String
    public let support: String?
    public let evidence: String

    public init(id: String, title: String, platformScope: WorkflowPlatformScope, content: String,
                status: WorkflowItemStatus, dri: String, support: String? = nil, evidence: String) {
        self.id = id
        self.title = title
        self.platformScope = platformScope
        self.content = content
        self.status = status
        self.dri = dri
        self.support = support
        self.evidence = evidence
    }
}

public struct WorkflowCockpitNode: Identifiable, Sendable {
    public let id: WorkflowStage
    public let railState: WorkflowRailState
    public let summary: String
    public let items: [WorkflowMatrixItem]
    public let source: WorkflowProviderSource
    public let action: WorkflowNodeAction
    public let sourceReferences: [WorkflowSourceReference]
    public let gateExplanations: [String]

    public init(id: WorkflowStage, railState: WorkflowRailState, summary: String, items: [WorkflowMatrixItem],
                source: WorkflowProviderSource, action: WorkflowNodeAction,
                sourceReferences: [WorkflowSourceReference] = [], gateExplanations: [String] = []) {
        self.id = id
        self.railState = railState
        self.summary = summary
        self.items = items
        self.source = source
        self.action = action
        self.sourceReferences = sourceReferences
        self.gateExplanations = gateExplanations
    }
}

public enum WorkflowNodeAction: Sendable {
    case none
    case unavailable(String)
    case allowed(WorkflowAction)
    case previewOptions([WorkflowAction])
}

public struct WorkflowAction: Identifiable, Sendable {
    public let id: String
    public let title: String

    public let requiresReason: Bool

    public init(id: String, title: String, requiresReason: Bool = false) {
        self.id = id
        self.title = title
        self.requiresReason = requiresReason
    }
}

public struct WorkflowActionRequest: Sendable {
    public let actionID: String
    public let expectedRevision: Int

    public init(actionID: String, expectedRevision: Int) {
        self.actionID = actionID
        self.expectedRevision = expectedRevision
    }
}

public struct WorkflowProviderSource: Sendable {
    public let label: String
    public let state: WorkflowSourceState
    public let metadata: [String]

    public init(label: String, state: WorkflowSourceState, metadata: [String] = []) {
        self.label = label
        self.state = state
        self.metadata = metadata
    }
}

public enum WorkflowSourceState: Sendable {
    case fresh(WorkflowSourceDocument)
    case stale(WorkflowSourceDocument, explanation: String)
    case loading
    case missing
    case error(String)
    case unknown(String)
    case permissionDenied
    case unauthorized

    public var document: WorkflowSourceDocument? {
        switch self {
        case let .fresh(document), let .stale(document, _): document
        default: nil
        }
    }
}

public struct WorkflowSourceDocument: Sendable {
    public let body: WorkflowSourceEntry
    /// Comments are ordered by the provider, not by the rendering view.
    public let comments: [WorkflowSourceEntry]

    public init(body: WorkflowSourceEntry, comments: [WorkflowSourceEntry]) {
        self.body = body
        self.comments = comments
    }
}

public struct WorkflowSourceEntry: Identifiable, Sendable {
    public let id: String
    public let author: String
    public let time: String
    public let text: String
    public let deepLink: String

    public init(id: String, author: String, time: String, text: String, deepLink: String) {
        self.id = id
        self.author = author
        self.time = time
        self.text = text
        self.deepLink = deepLink
    }
}

public struct WorkflowEvent: Identifiable, Sendable {
    public enum Kind: Sendable { case lifecycle, discussionWriteback }

    public let id: String
    public let stage: WorkflowStage
    public let kind: Kind
    public let title: String
    public let detail: String
    public let time: String

    public init(id: String, stage: WorkflowStage, kind: Kind, title: String, detail: String, time: String) {
        self.id = id
        self.stage = stage
        self.kind = kind
        self.title = title
        self.detail = detail
        self.time = time
    }
}

public enum WorkflowRepositoryBindingStatus: Int, Sendable {
    case unknown = 0, legacyOnly = 1, guiBound = 2

    public var label: String {
        switch self {
        case .unknown: "仓库绑定未核实"
        case .legacyOnly: "未通过 GUI 绑定"
        case .guiBound: "已通过 GUI 绑定"
        }
    }
}

public struct WorkflowCockpitSnapshot: Sendable {
    public let revision: Int
    public let title: String
    public let reference: String
    public let targetPlatforms: [String]
    public let activeStage: WorkflowStage?
    public let nodes: [WorkflowCockpitNode]
    /// Newest first; ties keep the ordering provided by the boundary.
    public let events: [WorkflowEvent]
    public let platformRevision: UInt64?
    public let baselineSummary: String?
    public let templateSummary: String?
    public let repositoryBindingStatus: WorkflowRepositoryBindingStatus?

    public init(revision: Int, title: String, reference: String, targetPlatforms: [String], activeStage: WorkflowStage?,
                nodes: [WorkflowCockpitNode], events: [WorkflowEvent], platformRevision: UInt64? = nil,
                baselineSummary: String? = nil, templateSummary: String? = nil,
                repositoryBindingStatus: WorkflowRepositoryBindingStatus? = nil) {
        self.revision = revision
        self.title = title
        self.reference = reference
        self.targetPlatforms = targetPlatforms
        self.activeStage = activeStage
        self.nodes = nodes
        self.events = events
        self.platformRevision = platformRevision
        self.baselineSummary = baselineSummary
        self.templateSummary = templateSummary
        self.repositoryBindingStatus = repositoryBindingStatus
    }

    public var latestWriteback: WorkflowEvent? { events.first { $0.kind == .discussionWriteback } }

    public var initialSelection: WorkflowStage? {
        activeStage ?? nodes.last(where: { $0.railState.isSelectable })?.id
    }

    public func node(for stage: WorkflowStage?) -> WorkflowCockpitNode? {
        nodes.first { $0.id == stage }
    }

    public func adjacentSelectableStage(to stage: WorkflowStage, offset: Int) -> WorkflowStage? {
        let selectable = nodes.filter { $0.railState.isSelectable }
        guard let index = selectable.firstIndex(where: { $0.id == stage }) else { return nil }
        // `offset` comes from keyboard navigation, not workflow sequencing.
        guard let target = selectable.index(index, offsetBy: offset,
                                            limitedBy: offset < 0 ? selectable.startIndex : selectable.endIndex),
              selectable.indices.contains(target) else { return nil }
        return selectable[target].id
    }
}
