import Foundation

/// Provider namespace for a work item. Provider-owned objects never lose their
/// origin when they are shown next to Kshift-owned tasks.
public enum WorkItemProvider: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case kshift
    case github

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .kshift: "Kshift"
        case .github: "GitHub"
        }
    }
}

/// The kind of object represented by a shared work item.
public enum WorkItemKind: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case task
    case issue
    case pullRequest = "pull_request"
    case discussion
    case commit
    case review
    case checkRun = "check_run"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .task: "Task"
        case .issue: "Issue"
        case .pullRequest: "Pull Request"
        case .discussion: "Discussion"
        case .commit: "Commit"
        case .review: "评审"
        case .checkRun: "Check"
        }
    }

    public var symbol: String {
        switch self {
        case .task: "checklist"
        case .issue: "exclamationmark.circle"
        case .pullRequest: "arrow.triangle.pull"
        case .discussion: "bubble.left.and.bubble.right"
        case .commit: "point.3.connected.trianglepath.dotted"
        case .review: "eye"
        case .checkRun: "checkmark.seal"
        }
    }
}

/// The stable identity of a work item inside one Kshift project.
///
/// The provider object ID is opaque. Callers must not infer repository or
/// database identity from it.
public struct WorkItemID: Codable, Hashable, Identifiable, Sendable, Comparable {
    public let projectID: String
    public let provider: WorkItemProvider
    public let kind: WorkItemKind
    public let objectID: String

    public init(
        projectID: String,
        provider: WorkItemProvider,
        kind: WorkItemKind,
        objectID: String
    ) {
        self.projectID = projectID
        self.provider = provider
        self.kind = kind
        self.objectID = objectID
    }

    public var id: String {
        "\(projectID)|\(provider.rawValue)|\(kind.rawValue)|\(objectID)"
    }

    public var accessibilityKey: String {
        "\(provider.rawValue)-\(kind.rawValue)-\(objectID)"
    }

    public static func < (lhs: WorkItemID, rhs: WorkItemID) -> Bool {
        lhs.id.localizedStandardCompare(rhs.id) == .orderedAscending
    }
}

/// Normalized status used for grouping and status-column boards. Provider
/// state remains available in `WorkItemSource.sourceVersion` and metadata.
public enum WorkItemStatus: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case todo
    case inProgress = "in_progress"
    case review
    case blocked
    case done

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .todo: "待处理"
        case .inProgress: "进行中"
        case .review: "评审中"
        case .blocked: "受阻"
        case .done: "已完成"
        }
    }

    public var symbol: String {
        switch self {
        case .todo: "circle"
        case .inProgress: "circle.lefthalf.filled"
        case .review: "eye.circle"
        case .blocked: "exclamationmark.octagon"
        case .done: "checkmark.circle.fill"
        }
    }

    public var order: Int {
        switch self {
        case .todo: 0
        case .inProgress: 1
        case .review: 2
        case .blocked: 3
        case .done: 4
        }
    }
}

public enum WorkItemPriority: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case none
    case low
    case medium
    case high
    case urgent

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .none: "无"
        case .low: "低"
        case .medium: "中"
        case .high: "高"
        case .urgent: "紧急"
        }
    }

    public var order: Int {
        switch self {
        case .urgent: 0
        case .high: 1
        case .medium: 2
        case .low: 3
        case .none: 4
        }
    }
}

/// Freshness belongs to the provider projection, not to the Kshift task state.
public enum WorkItemFreshness: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case fresh
    case backfilling
    case stale
    case unauthorized
    case error
    case disabled
    case unknown

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .fresh: "最新"
        case .backfilling: "回填中"
        case .stale: "已过期"
        case .unauthorized: "未授权"
        case .error: "同步错误"
        case .disabled: "已停用"
        case .unknown: "未知"
        }
    }

    public var isFresh: Bool { self == .fresh }
}

public enum WorkItemVisibility: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case visible
    case inaccessible
    case deleted
    case unknown

    public var id: String { rawValue }
}

public enum WorkItemReviewState: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case none
    case pending
    case approved
    case changesRequested = "changes_requested"
    case unknown

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .none: "无 Review"
        case .pending: "等待 Review"
        case .approved: "已批准"
        case .changesRequested: "需修改"
        case .unknown: "Review 未知"
        }
    }
}

public enum WorkItemCheckState: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case none
    case pending
    case passing
    case failing
    case unknown

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .none: "无检查"
        case .pending: "检查中"
        case .passing: "检查通过"
        case .failing: "检查失败"
        case .unknown: "检查未知"
        }
    }
}

/// Source-only metadata used to render status without copying raw provider
/// bodies into the work list projection.
public struct WorkItemSourceMetadata: Codable, Hashable, Sendable {
    public var number: Int?
    public var authorLogin: String?
    public var branch: String?
    public var shortSHA: String?
    public var rawState: String?
    public var isDraft: Bool
    public var reviewState: WorkItemReviewState
    public var checkState: WorkItemCheckState

    public init(
        number: Int? = nil,
        authorLogin: String? = nil,
        branch: String? = nil,
        shortSHA: String? = nil,
        rawState: String? = nil,
        isDraft: Bool = false,
        reviewState: WorkItemReviewState = .none,
        checkState: WorkItemCheckState = .none
    ) {
        self.number = number
        self.authorLogin = authorLogin
        self.branch = branch
        self.shortSHA = shortSHA
        self.rawState = rawState
        self.isDraft = isDraft
        self.reviewState = reviewState
        self.checkState = checkState
    }
}

/// Bounded source identity used to request the raw reader from #229.
public struct WorkItemSource: Codable, Hashable, Sendable {
    public var provider: WorkItemProvider
    public var displayName: String
    public var bindingID: String?
    public var objectID: String?
    public var externalObjectID: String?
    public var webURL: String?
    public var sourceVersion: String?
    public var externalUpdatedAt: Date?
    public var lastSyncedAt: Date?
    public var freshness: WorkItemFreshness
    public var isTruncated: Bool
    public var visibility: WorkItemVisibility
    public var metadata: WorkItemSourceMetadata

    public init(
        provider: WorkItemProvider,
        displayName: String,
        bindingID: String? = nil,
        objectID: String? = nil,
        externalObjectID: String? = nil,
        webURL: String? = nil,
        sourceVersion: String? = nil,
        externalUpdatedAt: Date? = nil,
        lastSyncedAt: Date? = nil,
        freshness: WorkItemFreshness = .fresh,
        isTruncated: Bool = false,
        visibility: WorkItemVisibility = .visible,
        metadata: WorkItemSourceMetadata = WorkItemSourceMetadata()
    ) {
        self.provider = provider
        self.displayName = displayName
        self.bindingID = bindingID
        self.objectID = objectID
        self.externalObjectID = externalObjectID
        self.webURL = webURL
        self.sourceVersion = sourceVersion
        self.externalUpdatedAt = externalUpdatedAt
        self.lastSyncedAt = lastSyncedAt
        self.freshness = freshness
        self.isTruncated = isTruncated
        self.visibility = visibility
        self.metadata = metadata
    }

    public var hasOpenableSource: Bool {
        provider == .github && objectID != nil && visibility == .visible
    }
}

/// One item in the shared list. Parent state is explicit; child progress is
/// derived by `WorkItemProjection` and never written back into this value.
public struct WorkItem: Codable, Identifiable, Hashable, Sendable {
    public var id: WorkItemID
    public var kind: WorkItemKind
    public var title: String
    public var summary: String
    public var status: WorkItemStatus
    public var priority: WorkItemPriority
    public var assigneeIDs: [String]
    public var labels: [String]
    public var startDate: String?
    public var dueDate: String?
    public var position: Int64
    public var updatedAt: Date?
    public var source: WorkItemSource

    public init(
        id: WorkItemID,
        kind: WorkItemKind,
        title: String,
        summary: String = "",
        status: WorkItemStatus = .todo,
        priority: WorkItemPriority = .none,
        assigneeIDs: [String] = [],
        labels: [String] = [],
        startDate: String? = nil,
        dueDate: String? = nil,
        position: Int64 = 0,
        updatedAt: Date? = nil,
        source: WorkItemSource
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.summary = summary
        self.status = status
        self.priority = priority
        self.assigneeIDs = assigneeIDs
        self.labels = labels
        self.startDate = startDate
        self.dueDate = dueDate
        self.position = position
        self.updatedAt = updatedAt
        self.source = source
    }
}

/// A hierarchy edge. `child` belongs to `parent`. Native GitHub sub-issue and
/// Kshift local parent/child links remain different relation kinds.
public enum WorkItemHierarchyKind: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case nativeSubIssue = "native_sub_issue"
    case localParentChild = "local_parent_child"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .nativeSubIssue: "GitHub 原生子 Issue"
        case .localParentChild: "Kshift 本地父子"
        }
    }
}

public struct WorkItemHierarchyLink: Codable, Hashable, Sendable {
    public var child: WorkItemID
    public var parent: WorkItemID
    public var kind: WorkItemHierarchyKind

    public init(child: WorkItemID, parent: WorkItemID, kind: WorkItemHierarchyKind) {
        self.child = child
        self.parent = parent
        self.kind = kind
    }
}

/// Non-hierarchy links. `blocks` and `blockedBy` are intentionally distinct.
public enum WorkItemLinkKind: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case blocks
    case blockedBy = "blocked_by"
    case relatesTo = "relates_to"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .blocks: "阻塞"
        case .blockedBy: "被阻塞"
        case .relatesTo: "关联"
        }
    }
}

public struct WorkItemLink: Codable, Hashable, Sendable {
    public var source: WorkItemID
    public var target: WorkItemID
    public var kind: WorkItemLinkKind

    public init(source: WorkItemID, target: WorkItemID, kind: WorkItemLinkKind) {
        self.source = source
        self.target = target
        self.kind = kind
    }
}

public struct WorkItemAggregate: Codable, Hashable, Sendable {
    public var total: Int
    public var done: Int
    public var blocked: Int
    public var overdue: Int
    public var review: Int
    public var stale: Int

    public init(
        total: Int = 0,
        done: Int = 0,
        blocked: Int = 0,
        overdue: Int = 0,
        review: Int = 0,
        stale: Int = 0
    ) {
        self.total = total
        self.done = done
        self.blocked = blocked
        self.overdue = overdue
        self.review = review
        self.stale = stale
    }

    public var remaining: Int { max(total - done, 0) }

    public var progress: Double {
        guard total > 0 else { return 0 }
        return Double(done) / Double(total)
    }

    public var hasAttention: Bool {
        blocked > 0 || overdue > 0 || review > 0 || stale > 0
    }
}

public enum WorkItemDiagnostic: Codable, Hashable, Sendable, Identifiable {
    case missingChild(item: WorkItemID, parent: WorkItemID, kind: WorkItemHierarchyKind)
    case missingParent(item: WorkItemID, parent: WorkItemID, kind: WorkItemHierarchyKind)
    case selfParent(item: WorkItemID, kind: WorkItemHierarchyKind)
    case multipleParents(item: WorkItemID, links: [WorkItemHierarchyLink])
    case cycle(itemIDs: [WorkItemID])
    case invalidDateRange(item: WorkItemID)

    public var id: String {
        switch self {
        case let .missingChild(item, parent, kind):
            "missing-child:\(item.id):\(parent.id):\(kind.rawValue)"
        case let .missingParent(item, parent, kind):
            "missing:\(item.id):\(parent.id):\(kind.rawValue)"
        case let .selfParent(item, kind):
            "self:\(item.id):\(kind.rawValue)"
        case let .multipleParents(item, links):
            "multiple:\(item.id):\(links.map(\.kind.rawValue).joined(separator: ","))"
        case let .cycle(items):
            "cycle:\(items.map(\.id).joined(separator: "|"))"
        case let .invalidDateRange(item):
            "dates:\(item.id)"
        }
    }

    public var title: String {
        switch self {
        case let .missingChild(item, _, kind):
            "\(kind.title)引用了不存在的子事项 \(item.objectID)"
        case let .missingParent(_, parent, kind):
            "\(kind.title)指向不存在的事项 \(parent.objectID)"
        case .selfParent:
            "父子关系不能指向自身"
        case .multipleParents:
            "同一事项存在多个父子关系"
        case let .cycle(items):
            "父子关系成环：\(items.map(\.objectID).joined(separator: " → "))"
        case .invalidDateRange:
            "开始日期晚于截止日期"
        }
    }
}

public struct WorkItemRow: Identifiable, Hashable, Sendable {
    public var item: WorkItem
    public var depth: Int
    public var hasChildren: Bool
    public var isExpanded: Bool
    public var isContextOnly: Bool
    public var aggregate: WorkItemAggregate

    public var id: WorkItemID { item.id }

    public init(
        item: WorkItem,
        depth: Int,
        hasChildren: Bool,
        isExpanded: Bool,
        isContextOnly: Bool = false,
        aggregate: WorkItemAggregate = WorkItemAggregate()
    ) {
        self.item = item
        self.depth = depth
        self.hasChildren = hasChildren
        self.isExpanded = isExpanded
        self.isContextOnly = isContextOnly
        self.aggregate = aggregate
    }
}

public struct WorkItemGroup: Identifiable, Hashable, Sendable {
    public var key: String
    public var title: String
    public var rows: [WorkItemRow]
    public var aggregate: WorkItemAggregate

    public var id: String { key }

    public init(key: String, title: String, rows: [WorkItemRow], aggregate: WorkItemAggregate) {
        self.key = key
        self.title = title
        self.rows = rows
        self.aggregate = aggregate
    }
}

public struct WorkItemPresentation: Hashable, Sendable {
    public var groups: [WorkItemGroup]
    public var diagnostics: [WorkItemDiagnostic]

    public var flatRows: [WorkItemRow] {
        groups.flatMap(\.rows)
    }

    public var aggregate: WorkItemAggregate {
        groups.reduce(WorkItemAggregate()) { partial, group in
            WorkItemAggregate(
                total: partial.total + group.aggregate.total,
                done: partial.done + group.aggregate.done,
                blocked: partial.blocked + group.aggregate.blocked,
                overdue: partial.overdue + group.aggregate.overdue,
                review: partial.review + group.aggregate.review,
                stale: partial.stale + group.aggregate.stale
            )
        }
    }

    public init(groups: [WorkItemGroup], diagnostics: [WorkItemDiagnostic]) {
        self.groups = groups
        self.diagnostics = diagnostics
    }

    static func combine(_ items: [WorkItem], today: String?) -> WorkItemAggregate {
        var total = 0
        var done = 0
        var blocked = 0
        var overdue = 0
        var review = 0
        var stale = 0
        for item in items {
            total += 1
            if item.status == .done { done += 1 }
            if item.status == .blocked { blocked += 1 }
            if let today, let due = item.dueDate,
               due < today, item.status != .done {
                overdue += 1
            }
            if item.status == .review
                || item.source.metadata.reviewState == .pending
                || item.source.metadata.reviewState == .changesRequested {
                review += 1
            }
            if !item.source.freshness.isFresh || item.source.isTruncated {
                stale += 1
            }
        }
        return WorkItemAggregate(
            total: total,
            done: done,
            blocked: blocked,
            overdue: overdue,
            review: review,
            stale: stale
        )
    }
}

public enum WorkListLayout: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case list
    case table
    case board
    case timeline

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .list: "List"
        case .table: "Table"
        case .board: "Board"
        case .timeline: "Timeline"
        }
    }

    public var symbol: String {
        switch self {
        case .list: "list.bullet.rectangle"
        case .table: "tablecells"
        case .board: "rectangle.3.group"
        case .timeline: "chart.bar.xaxis"
        }
    }
}

public enum WorkListGroupingMode: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case hierarchy
    case field

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .hierarchy: "层级优先"
        case .field: "字段优先"
        }
    }
}

public enum WorkListGroupField: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case status
    case priority
    case assignee
    case source

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .status: "状态"
        case .priority: "优先级"
        case .assignee: "负责人"
        case .source: "来源"
        }
    }
}

public enum WorkItemSortOption: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case manual
    case priority
    case title
    case dueDate = "due_date"
    case recentlyUpdated = "recently_updated"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .manual: "手动顺序"
        case .priority: "优先级"
        case .title: "标题"
        case .dueDate: "截止日期"
        case .recentlyUpdated: "最近更新"
        }
    }
}

public enum WorkListColumn: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case status
    case priority
    case assignee
    case dueDate = "due_date"
    case source
    case freshness
    case review

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .status: "状态"
        case .priority: "优先级"
        case .assignee: "负责人"
        case .dueDate: "日期"
        case .source: "来源"
        case .freshness: "新鲜度"
        case .review: "评审中"
        }
    }
}

public struct WorkItemFilter: Codable, Hashable, Sendable {
    public var searchText: String
    public var sourceKinds: Set<WorkItemKind>
    public var statuses: Set<WorkItemStatus>
    public var priorities: Set<WorkItemPriority>
    public var assigneeIDs: Set<String>
    public var labels: Set<String>
    public var onlyOverdue: Bool
    public var onlyStale: Bool
    public var onlyNeedsReview: Bool

    public init(
        searchText: String = "",
        sourceKinds: Set<WorkItemKind> = [],
        statuses: Set<WorkItemStatus> = [],
        priorities: Set<WorkItemPriority> = [],
        assigneeIDs: Set<String> = [],
        labels: Set<String> = [],
        onlyOverdue: Bool = false,
        onlyStale: Bool = false,
        onlyNeedsReview: Bool = false
    ) {
        self.searchText = searchText
        self.sourceKinds = sourceKinds
        self.statuses = statuses
        self.priorities = priorities
        self.assigneeIDs = assigneeIDs
        self.labels = labels
        self.onlyOverdue = onlyOverdue
        self.onlyStale = onlyStale
        self.onlyNeedsReview = onlyNeedsReview
    }

    public var isActive: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !sourceKinds.isEmpty
            || !statuses.isEmpty
            || !priorities.isEmpty
            || !assigneeIDs.isEmpty
            || !labels.isEmpty
            || onlyOverdue
            || onlyStale
            || onlyNeedsReview
    }

    public var activeConditionCount: Int {
        var count = 0
        if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { count += 1 }
        count += sourceKinds.count + statuses.count + priorities.count + assigneeIDs.count + labels.count
        if onlyOverdue { count += 1 }
        if onlyStale { count += 1 }
        if onlyNeedsReview { count += 1 }
        return count
    }

    public mutating func reset() {
        self = WorkItemFilter()
    }
}

public struct WorkItemQueryState: Codable, Hashable, Sendable {
    public var filter: WorkItemFilter
    public var groupingMode: WorkListGroupingMode
    public var groupField: WorkListGroupField
    public var sort: WorkItemSortOption
    public var layout: WorkListLayout
    public var visibleColumns: Set<WorkListColumn>

    public init(
        filter: WorkItemFilter = WorkItemFilter(),
        groupingMode: WorkListGroupingMode = .hierarchy,
        groupField: WorkListGroupField = .status,
        sort: WorkItemSortOption = .manual,
        layout: WorkListLayout = .list,
        visibleColumns: Set<WorkListColumn> = Set(WorkListColumn.allCases)
    ) {
        self.filter = filter
        self.groupingMode = groupingMode
        self.groupField = groupField
        self.sort = sort
        self.layout = layout
        self.visibleColumns = visibleColumns
    }

    /// Discussions are the canonical demand ticket in a GitHub-first project.
    /// Keep the generic default available for saved views, but start a fresh
    /// Work List with the demand source selected and no execution noise.
    public static var discussionFirst: WorkItemQueryState {
        WorkItemQueryState(
            filter: WorkItemFilter(sourceKinds: [.discussion]),
            groupingMode: .field,
            groupField: .source,
            sort: .recentlyUpdated
        )
    }
}

public struct WorkListSavedView: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var query: WorkItemQueryState
    public var expandedItemIDs: Set<WorkItemID>

    public init(
        id: UUID = UUID(),
        name: String,
        query: WorkItemQueryState,
        expandedItemIDs: Set<WorkItemID> = []
    ) {
        self.id = id
        self.name = name
        self.query = query
        self.expandedItemIDs = expandedItemIDs
    }
}

/// External projection boundary consumed by the presentation layer. The
/// source provider is responsible for synchronization, permissions and
/// freshness; this type only carries the already-authorized projection.
public enum WorkItemGitHubAccess: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case none
    case read
    case write
    case admin
    case unknown

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .none: "无访问权限"
        case .read: "只读"
        case .write: "可写"
        case .admin: "管理员"
        case .unknown: "权限未验证"
        }
    }

    public var canWrite: Bool {
        self == .write || self == .admin
    }
}

public struct WorkItemExternalProjection: Codable, Hashable, Sendable {
    public var items: [WorkItem]
    public var hierarchyLinks: [WorkItemHierarchyLink]
    public var links: [WorkItemLink]
    public var githubAccess: WorkItemGitHubAccess

    public init(
        items: [WorkItem] = [],
        hierarchyLinks: [WorkItemHierarchyLink] = [],
        links: [WorkItemLink] = [],
        githubAccess: WorkItemGitHubAccess = .unknown
    ) {
        self.items = items
        self.hierarchyLinks = hierarchyLinks
        self.links = links
        self.githubAccess = githubAccess
    }
}

public protocol WorkItemProjectionProviding: Sendable {
    func workItemProjection(projectID: String) async throws -> WorkItemExternalProjection
}
