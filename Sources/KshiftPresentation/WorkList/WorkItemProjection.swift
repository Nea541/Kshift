import Foundation

private struct WorkItemSearchDocument: Sendable {
    let normalizedText: String
    let normalizedLabels: Set<String>
    let assigneeIDs: Set<String>
}

private struct WorkItemAggregateLookup: Sendable {
    let tinByID: [WorkItemID: Int]
    let subtreeSizeByID: [WorkItemID: Int]
    let donePrefix: [Int]
    let blockedPrefix: [Int]
    let reviewPrefix: [Int]
    let stalePrefix: [Int]
    let overduePrefix: [Int]?

    func aggregate(for id: WorkItemID) -> WorkItemAggregate {
        guard let tin = tinByID[id],
              let size = subtreeSizeByID[id],
              size > 1
        else {
            return WorkItemAggregate()
        }
        let start = tin + 1
        let end = tin + size
        let overdue = overduePrefix.map { $0[end] - $0[start] } ?? 0
        return WorkItemAggregate(
            total: end - start,
            done: donePrefix[end] - donePrefix[start],
            blocked: blockedPrefix[end] - blockedPrefix[start],
            overdue: overdue,
            review: reviewPrefix[end] - reviewPrefix[start],
            stale: stalePrefix[end] - stalePrefix[start]
        )
    }
}

private struct WorkItemSortIndex: Sendable {
    let order: [Int]
    let rankByID: [WorkItemID: Int]
}

/// Lazily materialized query indexes shared by value copies of one projection.
/// The immutable source arrays are captured at init; cached query products are
/// guarded so `WorkItemProjection` remains safe to share across tasks.
private final class WorkItemProjectionCache: @unchecked Sendable {
    private let lock = NSLock()
    private let uniqueItems: [WorkItem]
    private let inputRankByID: [WorkItemID: Int]
    private var sortIndexes: [WorkItemSortOption: WorkItemSortIndex] = [:]
    private var storedSearchDocuments: [WorkItemSearchDocument]?

    init(uniqueItems: [WorkItem], inputRankByID: [WorkItemID: Int]) {
        self.uniqueItems = uniqueItems
        self.inputRankByID = inputRankByID
    }

    func sortIndex(for option: WorkItemSortOption) -> WorkItemSortIndex {
        lock.lock()
        defer { lock.unlock() }
        if let existing = sortIndexes[option] {
            return existing
        }
        let ordered = Array(uniqueItems.indices).sorted { lhs, rhs in
            WorkItemProjection.compareForSort(
                uniqueItems[lhs],
                uniqueItems[rhs],
                option: option,
                inputRankByID: inputRankByID
            )
        }
        var ranks: [WorkItemID: Int] = [:]
        ranks.reserveCapacity(ordered.count)
        for (rank, index) in ordered.enumerated() {
            ranks[uniqueItems[index].id] = rank
        }
        let result = WorkItemSortIndex(order: ordered, rankByID: ranks)
        sortIndexes[option] = result
        return result
    }

    func searchDocuments() -> [WorkItemSearchDocument] {
        lock.lock()
        defer { lock.unlock() }
        if let storedSearchDocuments {
            return storedSearchDocuments
        }
        var documents: [WorkItemSearchDocument] = []
        documents.reserveCapacity(uniqueItems.count)
        for item in uniqueItems {
            let searchable = [
                item.title,
                item.summary,
                item.source.displayName,
                item.labels.joined(separator: " "),
                item.source.metadata.authorLogin ?? "",
                item.source.metadata.branch ?? "",
                item.source.metadata.shortSHA ?? "",
            ].joined(separator: " ")
            documents.append(
                WorkItemSearchDocument(
                    normalizedText: WorkItemProjection.normalized(searchable),
                    normalizedLabels: Set(item.labels.map(WorkItemProjection.normalized)),
                    assigneeIDs: Set(item.assigneeIDs)
                )
            )
        }
        storedSearchDocuments = documents
        return documents
    }
}

/// Pure hierarchy and relation projection over one already-authorized work
/// item page. It never mutates item state and never performs I/O.
public struct WorkItemProjection: Sendable {
    public let items: [WorkItem]
    public let hierarchyLinks: [WorkItemHierarchyLink]
    public let links: [WorkItemLink]
    public let diagnostics: [WorkItemDiagnostic]

    private let itemsByID: [WorkItemID: WorkItem]
    private let inputRankByID: [WorkItemID: Int]
    private let effectiveParentByID: [WorkItemID: WorkItemID]
    private let childrenByParentID: [WorkItemID: [WorkItemID]]
    private let hierarchyLinksByChildID: [WorkItemID: [WorkItemHierarchyLink]]
    private let linksBySourceID: [WorkItemID: [WorkItemLink]]
    private let linksByTargetID: [WorkItemID: [WorkItemLink]]
    private let cyclicItemIDs: Set<WorkItemID>
    private let uniqueItems: [WorkItem]
    private let lazyIndex: WorkItemProjectionCache
    private let eulerItems: [WorkItem]
    private let tinByID: [WorkItemID: Int]
    private let subtreeSizeByID: [WorkItemID: Int]
    private let donePrefix: [Int]
    private let blockedPrefix: [Int]
    private let reviewPrefix: [Int]
    private let stalePrefix: [Int]

    public init(
        items: [WorkItem],
        hierarchyLinks: [WorkItemHierarchyLink] = [],
        links: [WorkItemLink] = []
    ) {
        self.items = items
        self.hierarchyLinks = hierarchyLinks
        self.links = links

        var itemsByID: [WorkItemID: WorkItem] = [:]
        var inputRankByID: [WorkItemID: Int] = [:]
        for (index, item) in items.enumerated() {
            itemsByID[item.id] = item
            inputRankByID[item.id] = index
        }
        self.itemsByID = itemsByID
        self.inputRankByID = inputRankByID

        // Keep one canonical item per ID (the last occurrence, matching the
        // legacy itemsByID projection) in input order.
        let uniqueItems = items.enumerated().compactMap { index, item in
            inputRankByID[item.id] == index ? item : nil
        }
        self.uniqueItems = uniqueItems
        self.lazyIndex = WorkItemProjectionCache(
            uniqueItems: uniqueItems,
            inputRankByID: inputRankByID
        )

        var diagnostics: [WorkItemDiagnostic] = []
        var groupedByChild: [WorkItemID: [WorkItemHierarchyLink]] = [:]
        var hierarchyLinksByChildID: [WorkItemID: [WorkItemHierarchyLink]] = [:]
        for link in hierarchyLinks {
            hierarchyLinksByChildID[link.child, default: []].append(link)
            guard itemsByID[link.child] != nil else {
                diagnostics.append(.missingChild(item: link.child, parent: link.parent, kind: link.kind))
                continue
            }
            guard itemsByID[link.parent] != nil else {
                diagnostics.append(.missingParent(item: link.child, parent: link.parent, kind: link.kind))
                continue
            }
            guard link.child != link.parent else {
                diagnostics.append(.selfParent(item: link.child, kind: link.kind))
                continue
            }
            groupedByChild[link.child, default: []].append(link)
        }
        self.hierarchyLinksByChildID = hierarchyLinksByChildID

        var effectiveParentByID: [WorkItemID: WorkItemID] = [:]
        effectiveParentByID.reserveCapacity(groupedByChild.count)
        for (child, childLinks) in groupedByChild {
            // The native-sub-issue preference is the first matching link in
            // input order. Avoid allocating/sorting temporary collections for
            // the common one-link case.
            if childLinks.count == 1, let only = childLinks.first {
                effectiveParentByID[child] = only.parent
                continue
            }
            var uniqueParents = Set<WorkItemID>()
            uniqueParents.reserveCapacity(childLinks.count)
            for link in childLinks {
                uniqueParents.insert(link.parent)
            }
            if uniqueParents.count > 1 {
                diagnostics.append(.multipleParents(item: child, links: childLinks))
            }
            if let first = childLinks.first(where: { $0.kind == .nativeSubIssue }) ?? childLinks.first {
                effectiveParentByID[child] = first.parent
            }
        }

        let cycles = Self.detectCycles(
            itemsByID: itemsByID,
            parentByID: effectiveParentByID
        )
        let cyclicItemIDs = Set(cycles.flatMap { $0 })
        for cycle in cycles {
            diagnostics.append(.cycle(itemIDs: cycle))
        }
        // Cyclic nodes remain visible as roots. Their raw links stay available
        // for the Peek view and diagnostics, but the tree traversal must not
        // recurse forever.
        for itemID in cyclicItemIDs {
            effectiveParentByID[itemID] = nil
        }

        for item in items {
            if let start = item.startDate, let due = item.dueDate, start > due {
                diagnostics.append(.invalidDateRange(item: item.id))
            }
        }

        self.effectiveParentByID = effectiveParentByID
        self.cyclicItemIDs = cyclicItemIDs

        var childrenByParentID: [WorkItemID: [WorkItemID]] = [:]
        childrenByParentID.reserveCapacity(effectiveParentByID.count)
        for (child, parent) in effectiveParentByID {
            childrenByParentID[parent, default: []].append(child)
        }
        for parent in Array(childrenByParentID.keys) {
            childrenByParentID[parent]?.sort { lhs, rhs in
                guard let left = itemsByID[lhs], let right = itemsByID[rhs] else {
                    return lhs < rhs
                }
                return Self.manualOrder(left, right, inputRankByID: inputRankByID)
            }
        }
        let sortedChildrenByParentID = childrenByParentID
        self.childrenByParentID = sortedChildrenByParentID

        // Flatten the effective forest into DFS preorder. Every subtree is a
        // contiguous range, so per-row descendant aggregates become O(1) via
        // prefix sums instead of recursive rescans for every matrix row.
        let rootIDs = uniqueItems.compactMap { item -> WorkItemID? in
            effectiveParentByID[item.id] == nil ? item.id : nil
        }
        var visitedIDs: Set<WorkItemID> = []
        visitedIDs.reserveCapacity(itemsByID.count)
        var eulerOrder: [WorkItemID] = []
        eulerOrder.reserveCapacity(itemsByID.count)
        func appendSubtree(_ root: WorkItemID) {
            var stack: [WorkItemID] = [root]
            while let id = stack.popLast() {
                guard visitedIDs.insert(id).inserted else { continue }
                eulerOrder.append(id)
                if let children = sortedChildrenByParentID[id] {
                    stack.append(contentsOf: children.reversed())
                }
            }
        }
        for root in rootIDs {
            appendSubtree(root)
        }
        for item in uniqueItems where !visitedIDs.contains(item.id) {
            appendSubtree(item.id)
        }
        let eulerItems = eulerOrder.compactMap { itemsByID[$0] }
        var tinByID: [WorkItemID: Int] = [:]
        tinByID.reserveCapacity(eulerOrder.count)
        for (index, id) in eulerOrder.enumerated() {
            tinByID[id] = index
        }
        var subtreeSizeByID: [WorkItemID: Int] = [:]
        subtreeSizeByID.reserveCapacity(eulerOrder.count)
        for id in eulerOrder {
            subtreeSizeByID[id] = 1
        }
        for id in eulerOrder.reversed() {
            guard let parent = effectiveParentByID[id],
                  subtreeSizeByID[parent] != nil
            else {
                continue
            }
            subtreeSizeByID[parent, default: 0] += subtreeSizeByID[id, default: 0]
        }
        var donePrefix = [Int](repeating: 0, count: eulerItems.count + 1)
        var blockedPrefix = [Int](repeating: 0, count: eulerItems.count + 1)
        var reviewPrefix = [Int](repeating: 0, count: eulerItems.count + 1)
        var stalePrefix = [Int](repeating: 0, count: eulerItems.count + 1)
        for (index, item) in eulerItems.enumerated() {
            let next = index + 1
            donePrefix[next] = donePrefix[index] + (item.status == .done ? 1 : 0)
            blockedPrefix[next] = blockedPrefix[index] + (item.status == .blocked ? 1 : 0)
            let needsReview = item.status == .review
                || item.source.metadata.reviewState == .pending
                || item.source.metadata.reviewState == .changesRequested
            reviewPrefix[next] = reviewPrefix[index] + (needsReview ? 1 : 0)
            let isStale = !item.source.freshness.isFresh || item.source.isTruncated
            stalePrefix[next] = stalePrefix[index] + (isStale ? 1 : 0)
        }
        self.eulerItems = eulerItems
        self.tinByID = tinByID
        self.subtreeSizeByID = subtreeSizeByID
        self.donePrefix = donePrefix
        self.blockedPrefix = blockedPrefix
        self.reviewPrefix = reviewPrefix
        self.stalePrefix = stalePrefix

        var linksBySourceID: [WorkItemID: [WorkItemLink]] = [:]
        var linksByTargetID: [WorkItemID: [WorkItemLink]] = [:]
        for link in links {
            linksBySourceID[link.source, default: []].append(link)
            linksByTargetID[link.target, default: []].append(link)
        }
        self.linksBySourceID = linksBySourceID
        self.linksByTargetID = linksByTargetID

        self.diagnostics = diagnostics.sorted { $0.id < $1.id }
    }

    public func item(_ id: WorkItemID) -> WorkItem? {
        itemsByID[id]
    }

    public func effectiveParent(of id: WorkItemID) -> WorkItemID? {
        effectiveParentByID[id]
    }

    public func allHierarchyLinks(for id: WorkItemID) -> [WorkItemHierarchyLink] {
        hierarchyLinksByChildID[id] ?? []
    }

    public func childIDs(of id: WorkItemID) -> [WorkItemID] {
        childrenByParentID[id] ?? []
    }

    public func incomingLinks(for id: WorkItemID) -> [WorkItemLink] {
        linksByTargetID[id] ?? []
    }

    public func outgoingLinks(for id: WorkItemID) -> [WorkItemLink] {
        linksBySourceID[id] ?? []
    }

    public func relatedItems(for id: WorkItemID) -> [WorkItem] {
        let direct = (incomingLinks(for: id) + outgoingLinks(for: id))
            .filter { $0.kind == .relatesTo }
            .compactMap { link in
                item(link.source == id ? link.target : link.source)
            }
        return uniqueItems(direct)
    }

    public func blockedByItems(for id: WorkItemID) -> [WorkItem] {
        let outgoing = outgoingLinks(for: id)
            .filter { $0.kind == .blockedBy }
            .compactMap { link in item(link.target) }
        let incoming = incomingLinks(for: id)
            .filter { $0.kind == .blocks }
            .compactMap { link in item(link.source) }
        return uniqueItems(outgoing + incoming)
    }

    public func blockingItems(for id: WorkItemID) -> [WorkItem] {
        let outgoing = outgoingLinks(for: id)
            .filter { $0.kind == .blocks }
            .compactMap { link in item(link.target) }
        let incoming = incomingLinks(for: id)
            .filter { $0.kind == .blockedBy }
            .compactMap { link in item(link.source) }
        return uniqueItems(outgoing + incoming)
    }

    public func aggregate(for id: WorkItemID, today: String? = nil) -> WorkItemAggregate {
        guard let tin = tinByID[id],
              let size = subtreeSizeByID[id],
              size > 1
        else {
            return WorkItemAggregate()
        }
        let start = tin + 1
        let end = tin + size
        var overdue = 0
        if let today {
            for index in start..<end {
                let item = eulerItems[index]
                if item.status != .done, let due = item.dueDate, due < today {
                    overdue += 1
                }
            }
        }
        return WorkItemAggregate(
            total: end - start,
            done: donePrefix[end] - donePrefix[start],
            blocked: blockedPrefix[end] - blockedPrefix[start],
            overdue: overdue,
            review: reviewPrefix[end] - reviewPrefix[start],
            stale: stalePrefix[end] - stalePrefix[start]
        )
    }

    public func presentation(
        query: WorkItemQueryState,
        expandedItemIDs: Set<WorkItemID>,
        today: String?
    ) -> WorkItemPresentation {
        let aggregates = aggregateLookup(today: today)
        if query.groupingMode == .hierarchy {
            return hierarchyPresentation(
                query: query,
                matchedItemIDs: matchedItemIDs(for: query.filter, today: today),
                expandedItemIDs: expandedItemIDs,
                today: today,
                aggregates: aggregates
            )
        }
        return fieldPresentation(
            query: query,
            matchedItems: matchingItems(for: query.filter, sort: query.sort, today: today),
            today: today,
            aggregates: aggregates
        )
    }

    /// Board always uses status columns while sharing the same filter and sort
    /// semantics as List, Table and Timeline.
    public func boardPresentation(
        query: WorkItemQueryState,
        today: String?
    ) -> WorkItemPresentation {
        var boardQuery = query
        boardQuery.groupingMode = .field
        boardQuery.groupField = .status
        let aggregates = aggregateLookup(today: today)
        return fieldPresentation(
            query: boardQuery,
            matchedItems: matchingItems(for: query.filter, sort: query.sort, today: today),
            today: today,
            aggregates: aggregates
        )
    }

    public func parentIDs() -> Set<WorkItemID> {
        Set(childrenByParentID.keys)
    }

    public func isOverdue(_ item: WorkItem, today: String?) -> Bool {
        guard item.status != .done, let today, let due = item.dueDate else { return false }
        return due < today
    }

    public func needsReview(_ item: WorkItem) -> Bool {
        item.status == .review
            || item.source.metadata.reviewState == .pending
            || item.source.metadata.reviewState == .changesRequested
    }

    private func hierarchyPresentation(
        query: WorkItemQueryState,
        matchedItemIDs: Set<WorkItemID>,
        expandedItemIDs: Set<WorkItemID>,
        today: String?,
        aggregates: WorkItemAggregateLookup
    ) -> WorkItemPresentation {
        var included = matchedItemIDs
        for itemID in matchedItemIDs {
            var cursor = itemID
            var seen: Set<WorkItemID> = []
            while let parent = effectiveParentByID[cursor], seen.insert(parent).inserted {
                included.insert(parent)
                cursor = parent
            }
        }

        let ranks = lazyIndex.sortIndex(for: query.sort).rankByID
        let comparator: (WorkItemID, WorkItemID) -> Bool = { lhs, rhs in
            let leftRank = ranks[lhs] ?? Int.max
            let rightRank = ranks[rhs] ?? Int.max
            if leftRank != rightRank { return leftRank < rightRank }
            return lhs < rhs
        }
        let roots = included
            .filter { effectiveParentByID[$0] == nil || !included.contains(effectiveParentByID[$0]!) }
            .sorted(by: comparator)

        var rows: [WorkItemRow] = []
        var visiting: Set<WorkItemID> = []
        func append(_ id: WorkItemID, depth: Int) {
            guard let item = itemsByID[id], visiting.insert(id).inserted else { return }
            defer { visiting.remove(id) }
            let allChildren = childrenByParentID[id] ?? []
            let visibleChildren = allChildren.filter { included.contains($0) }
            let isExpanded = expandedItemIDs.contains(id)
            rows.append(
                WorkItemRow(
                    item: item,
                    depth: depth,
                    hasChildren: !allChildren.isEmpty,
                    isExpanded: isExpanded,
                    isContextOnly: !matchedItemIDs.contains(id),
                    aggregate: aggregates.aggregate(for: id)
                )
            )
            guard isExpanded else { return }
            for child in visibleChildren.sorted(by: comparator) {
                append(child, depth: depth + 1)
            }
        }
        for root in roots {
            append(root, depth: 0)
        }

        let aggregate = WorkItemPresentation.combine(
            included.compactMap { itemsByID[$0] },
            today: today
        )
        return WorkItemPresentation(
            groups: [
                WorkItemGroup(
                    key: "hierarchy",
                    title: "全部事项",
                    rows: rows,
                    aggregate: aggregate
                ),
            ],
            diagnostics: diagnostics
        )
    }

    private func fieldPresentation(
        query: WorkItemQueryState,
        matchedItems: [WorkItem],
        today: String?,
        aggregates: WorkItemAggregateLookup
    ) -> WorkItemPresentation {
        var grouped: [(key: String, title: String, items: [WorkItem])]
        switch query.groupField {
        case .status:
            var todo: [WorkItem] = []
            var inProgress: [WorkItem] = []
            var review: [WorkItem] = []
            var blocked: [WorkItem] = []
            var done: [WorkItem] = []
            for item in matchedItems {
                switch item.status {
                case .todo: todo.append(item)
                case .inProgress: inProgress.append(item)
                case .review: review.append(item)
                case .blocked: blocked.append(item)
                case .done: done.append(item)
                }
            }
            let buckets: [(WorkItemStatus, [WorkItem])] = [
                (.todo, todo),
                (.inProgress, inProgress),
                (.review, review),
                (.blocked, blocked),
                (.done, done),
            ]
            grouped = buckets.compactMap { status, items in
                items.isEmpty ? nil : (status.rawValue, status.title, items)
            }
        case .priority:
            var none: [WorkItem] = []
            var low: [WorkItem] = []
            var medium: [WorkItem] = []
            var high: [WorkItem] = []
            var urgent: [WorkItem] = []
            for item in matchedItems {
                switch item.priority {
                case .none: none.append(item)
                case .low: low.append(item)
                case .medium: medium.append(item)
                case .high: high.append(item)
                case .urgent: urgent.append(item)
                }
            }
            let buckets: [(WorkItemPriority, [WorkItem])] = [
                (.none, none),
                (.low, low),
                (.medium, medium),
                (.high, high),
                (.urgent, urgent),
            ]
            grouped = buckets.compactMap { priority, items in
                items.isEmpty ? nil : (priority.rawValue, priority.title, items)
            }
        case .assignee:
            var byAssignee: [String: [WorkItem]] = [:]
            var unassigned: [WorkItem] = []
            for item in matchedItems {
                if item.assigneeIDs.isEmpty {
                    unassigned.append(item)
                    continue
                }
                var seenAssignees: Set<String> = []
                for assignee in item.assigneeIDs where seenAssignees.insert(assignee).inserted {
                    byAssignee[assignee, default: []].append(item)
                }
            }
            grouped = byAssignee.keys.sorted().map { assignee in
                (assignee, assignee, byAssignee[assignee] ?? [])
            }
            if !unassigned.isEmpty {
                grouped.append(("unassigned", "未分配", unassigned))
            }
        case .source:
            var bySource: [String: [WorkItem]] = [:]
            for item in matchedItems {
                let key = "\(item.source.provider.rawValue).\(item.kind.rawValue)"
                bySource[key, default: []].append(item)
            }
            grouped = bySource.keys.sorted().compactMap { key in
                guard let values = bySource[key], let first = values.first else { return nil }
                let title = first.source.provider == .kshift
                    ? "Kshift \(first.kind.title)"
                    : "GitHub \(first.kind.title)"
                return (key, title, values)
            }
        }

        let groups = grouped.map { group in
            WorkItemGroup(
                key: group.key,
                title: group.title,
                rows: group.items.map { item in
                    WorkItemRow(
                        item: item,
                        depth: 0,
                        hasChildren: childrenByParentID[item.id]?.isEmpty == false,
                        isExpanded: false,
                        aggregate: aggregates.aggregate(for: item.id)
                    )
                },
                aggregate: WorkItemPresentation.combine(group.items, today: today)
            )
        }
        return WorkItemPresentation(groups: groups, diagnostics: diagnostics)
    }

    private struct MatchContext {
        let filter: WorkItemFilter
        let normalizedQuery: String
        let normalizedLabels: Set<String>

        var needsSearchDocuments: Bool {
            !normalizedQuery.isEmpty || !filter.labels.isEmpty || !filter.assigneeIDs.isEmpty
        }
    }

    private func matchContext(for filter: WorkItemFilter) -> MatchContext {
        MatchContext(
            filter: filter,
            normalizedQuery: Self.normalized(filter.searchText),
            normalizedLabels: Set(filter.labels.map(Self.normalized))
        )
    }

    private func matchedItemIDs(
        for filter: WorkItemFilter,
        today: String?
    ) -> Set<WorkItemID> {
        let context = matchContext(for: filter)
        let documents = context.needsSearchDocuments ? lazyIndex.searchDocuments() : nil
        var matched: Set<WorkItemID> = []
        matched.reserveCapacity(uniqueItems.count)
        for index in uniqueItems.indices {
            if matches(
                item: uniqueItems[index],
                document: documents?[index],
                context: context,
                today: today
            ) {
                matched.insert(uniqueItems[index].id)
            }
        }
        return matched
    }

    private func matchingItems(
        for filter: WorkItemFilter,
        sort: WorkItemSortOption,
        today: String?
    ) -> [WorkItem] {
        let context = matchContext(for: filter)
        let order = lazyIndex.sortIndex(for: sort).order
        let documents = context.needsSearchDocuments ? lazyIndex.searchDocuments() : nil
        var matched: [WorkItem] = []
        matched.reserveCapacity(uniqueItems.count)
        for index in order {
            let item = uniqueItems[index]
            if matches(
                item: item,
                document: documents?[index],
                context: context,
                today: today
            ) {
                matched.append(item)
            }
        }
        return matched
    }

    private func matches(
        item: WorkItem,
        document: WorkItemSearchDocument?,
        context: MatchContext,
        today: String?
    ) -> Bool {
        let filter = context.filter
        guard item.source.visibility == .visible else { return false }
        if !filter.sourceKinds.isEmpty, !filter.sourceKinds.contains(item.kind) { return false }
        if !filter.statuses.isEmpty, !filter.statuses.contains(item.status) { return false }
        if !filter.priorities.isEmpty, !filter.priorities.contains(item.priority) { return false }
        if !filter.assigneeIDs.isEmpty {
            if item.assigneeIDs.isEmpty {
                if !filter.assigneeIDs.contains("unassigned") { return false }
            } else {
                let assignees = document?.assigneeIDs ?? Set(item.assigneeIDs)
                if assignees.isDisjoint(with: filter.assigneeIDs) {
                    return false
                }
            }
        }
        if !filter.labels.isEmpty {
            guard let document,
                  !document.normalizedLabels.isDisjoint(with: context.normalizedLabels)
            else {
                return false
            }
        }
        if filter.onlyOverdue {
            guard item.status != .done, let today, let due = item.dueDate, due < today else {
                return false
            }
        }
        if filter.onlyStale, item.source.freshness.isFresh && !item.source.isTruncated {
            return false
        }
        if filter.onlyNeedsReview {
            let needsReview = item.status == .review
                || item.source.metadata.reviewState == .pending
                || item.source.metadata.reviewState == .changesRequested
            if !needsReview { return false }
        }
        if !context.normalizedQuery.isEmpty {
            guard let document,
                  document.normalizedText.contains(context.normalizedQuery)
            else {
                return false
            }
        }
        return true
    }

    private func aggregateLookup(today: String?) -> WorkItemAggregateLookup {
        var overduePrefix: [Int]?
        if let today {
            var prefix = [Int](repeating: 0, count: eulerItems.count + 1)
            for (index, item) in eulerItems.enumerated() {
                let overdue = item.status != .done
                    && item.dueDate.map { $0 < today } == true
                prefix[index + 1] = prefix[index] + (overdue ? 1 : 0)
            }
            overduePrefix = prefix
        }
        return WorkItemAggregateLookup(
            tinByID: tinByID,
            subtreeSizeByID: subtreeSizeByID,
            donePrefix: donePrefix,
            blockedPrefix: blockedPrefix,
            reviewPrefix: reviewPrefix,
            stalePrefix: stalePrefix,
            overduePrefix: overduePrefix
        )
    }

    fileprivate static func compareForSort(
        _ left: WorkItem,
        _ right: WorkItem,
        option: WorkItemSortOption,
        inputRankByID: [WorkItemID: Int]
    ) -> Bool {
        switch option {
        case .manual:
            return Self.manualOrder(left, right, inputRankByID: inputRankByID)
        case .priority:
            if left.priority.order != right.priority.order {
                return left.priority.order < right.priority.order
            }
            return Self.manualOrder(left, right, inputRankByID: inputRankByID)
        case .title:
            let result = left.title.localizedStandardCompare(right.title)
            if result != .orderedSame { return result == .orderedAscending }
            return Self.manualOrder(left, right, inputRankByID: inputRankByID)
        case .dueDate:
            let leftDue = left.dueDate ?? "9999-12-31"
            let rightDue = right.dueDate ?? "9999-12-31"
            if leftDue != rightDue { return leftDue < rightDue }
            return Self.manualOrder(left, right, inputRankByID: inputRankByID)
        case .recentlyUpdated:
            let leftDate = left.updatedAt ?? .distantPast
            let rightDate = right.updatedAt ?? .distantPast
            if leftDate != rightDate { return leftDate > rightDate }
            return Self.manualOrder(left, right, inputRankByID: inputRankByID)
        }
    }

    fileprivate static func manualOrder(
        _ left: WorkItem,
        _ right: WorkItem,
        inputRankByID: [WorkItemID: Int]
    ) -> Bool {
        if left.position != right.position { return left.position < right.position }
        let leftRank = inputRankByID[left.id] ?? Int.max
        let rightRank = inputRankByID[right.id] ?? Int.max
        if leftRank != rightRank { return leftRank < rightRank }
        return left.id < right.id
    }

    fileprivate static func normalized(_ value: String) -> String {
        value
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func uniqueItems(_ values: [WorkItem]) -> [WorkItem] {
        var seen: Set<WorkItemID> = []
        return values.filter { seen.insert($0.id).inserted }
    }

    private static func detectCycles(
        itemsByID: [WorkItemID: WorkItem],
        parentByID: [WorkItemID: WorkItemID]
    ) -> [[WorkItemID]] {
        enum VisitState { case visiting, visited }
        var state: [WorkItemID: VisitState] = [:]
        var path: [WorkItemID] = []
        var pathIndex: [WorkItemID: Int] = [:]
        var cycles: [[WorkItemID]] = []
        var seenCycles: Set<Set<WorkItemID>> = []

        func visit(_ id: WorkItemID) {
            switch state[id] {
            case .visited:
                return
            case .visiting:
                if let index = pathIndex[id] {
                    let cycle = Array(path[index...])
                    let cycleSet = Set(cycle)
                    if seenCycles.insert(cycleSet).inserted {
                        cycles.append(cycle)
                    }
                }
                return
            case nil:
                break
            }
            state[id] = .visiting
            pathIndex[id] = path.count
            path.append(id)
            if let parent = parentByID[id] {
                visit(parent)
            }
            path.removeLast()
            pathIndex[id] = nil
            state[id] = .visited
        }

        for itemID in itemsByID.keys where state[itemID] == nil {
            visit(itemID)
        }
        return cycles.sorted { lhs, rhs in
            lhs.map(\.id).joined(separator: "|") < rhs.map(\.id).joined(separator: "|")
        }
    }
}
