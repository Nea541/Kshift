/// A display projection, not a workflow runtime or wire contract. The eventual Core adapter
/// supplies the same snapshot and allowed actions; SwiftUI owns only selection and focus.
public protocol WorkflowCockpitBoundary: Sendable {
    func load() async throws -> WorkflowCockpitSnapshot
    func perform(_ request: WorkflowActionRequest) async throws -> WorkflowCockpitSnapshot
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

    public var isSelectable: Bool { self != .locked }
}

public enum WorkflowItemStatus: String, CaseIterable, Sendable {
    case notStarted = "未开始"
    case draft = "草稿中"
    case pendingConfirmation = "待确认"
    case locked = "已锁定"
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

    public init(id: WorkflowStage, railState: WorkflowRailState, summary: String, items: [WorkflowMatrixItem],
                source: WorkflowProviderSource, action: WorkflowNodeAction) {
        self.id = id
        self.railState = railState
        self.summary = summary
        self.items = items
        self.source = source
        self.action = action
    }
}

public enum WorkflowNodeAction: Sendable {
    case none
    case unavailable(String)
    case allowed(WorkflowAction)
}

public struct WorkflowAction: Sendable {
    public let id: String
    public let title: String

    public init(id: String, title: String) {
        self.id = id
        self.title = title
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

    public init(label: String, state: WorkflowSourceState) {
        self.label = label
        self.state = state
    }
}

public enum WorkflowSourceState: Sendable {
    case fresh(WorkflowSourceDocument)
    case stale(WorkflowSourceDocument, explanation: String)
    case loading
    case missing
    case error(String)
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

public struct WorkflowCockpitSnapshot: Sendable {
    public let revision: Int
    public let title: String
    public let reference: String
    public let targetPlatforms: [String]
    public let activeStage: WorkflowStage?
    public let nodes: [WorkflowCockpitNode]
    /// Newest first; ties keep the ordering provided by the boundary.
    public let events: [WorkflowEvent]

    public init(revision: Int, title: String, reference: String, targetPlatforms: [String], activeStage: WorkflowStage?,
                nodes: [WorkflowCockpitNode], events: [WorkflowEvent]) {
        self.revision = revision
        self.title = title
        self.reference = reference
        self.targetPlatforms = targetPlatforms
        self.activeStage = activeStage
        self.nodes = nodes
        self.events = events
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
