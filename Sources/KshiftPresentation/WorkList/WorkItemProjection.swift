import Foundation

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
        for (child, childLinks) in groupedByChild {
            let uniqueParents = Set(childLinks.map(\.parent))
            if uniqueParents.count > 1 {
                diagnostics.append(.multipleParents(item: child, links: childLinks))
            }
            let ordered = childLinks.enumerated().sorted { lhs, rhs in
                let lhsPriority = lhs.element.kind == .nativeSubIssue ? 0 : 1
                let rhsPriority = rhs.element.kind == .nativeSubIssue ? 0 : 1
                if lhsPriority != rhsPriority { return lhsPriority < rhsPriority }
                return lhs.offset < rhs.offset
            }
            if let first = ordered.first?.element {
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
        for (child, parent) in effectiveParentByID {
            childrenByParentID[parent, default: []].append(child)
        }
        self.childrenByParentID = childrenByParentID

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
        (childrenByParentID[id] ?? []).sorted(by: manualOrder)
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
        var visited: Set<WorkItemID> = [id]
        let descendants = descendantItems(of: id, visited: &visited)
        return WorkItemPresentation.combine(descendants, today: today)
    }

    public func presentation(
        query: WorkItemQueryState,
        expandedItemIDs: Set<WorkItemID>,
        today: String?
    ) -> WorkItemPresentation {
        let matched = Set(items.lazy.filter { matches($0, filter: query.filter, today: today) }.map(\.id))
        if query.groupingMode == .hierarchy {
            return hierarchyPresentation(
                query: query,
                matchedItemIDs: matched,
                expandedItemIDs: expandedItemIDs,
                today: today
            )
        }
        return fieldPresentation(query: query, matchedItemIDs: matched, today: today)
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
        let matched = Set(items.lazy.filter { matches($0, filter: query.filter, today: today) }.map(\.id))
        return fieldPresentation(query: boardQuery, matchedItemIDs: matched, today: today)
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
        today: String?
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

        let roots = included
            .filter { effectiveParentByID[$0] == nil || !included.contains(effectiveParentByID[$0]!) }
            .sorted(by: sortComparator(query.sort))

        var rows: [WorkItemRow] = []
        func append(_ id: WorkItemID, depth: Int, path: Set<WorkItemID>) {
            var path = path
            guard let item = itemsByID[id], path.insert(id).inserted else { return }
            let allChildren = childIDs(of: id)
            let visibleChildren = allChildren.filter { included.contains($0) }
            let isExpanded = expandedItemIDs.contains(id)
            rows.append(
                WorkItemRow(
                    item: item,
                    depth: depth,
                    hasChildren: !allChildren.isEmpty,
                    isExpanded: isExpanded,
                    isContextOnly: !matchedItemIDs.contains(id),
                    aggregate: self.aggregate(for: id, today: today)
                )
            )
            guard isExpanded else { return }
            for child in visibleChildren.sorted(by: sortComparator(query.sort)) {
                append(child, depth: depth + 1, path: path)
            }
        }
        var rootPath: Set<WorkItemID> = []
        for root in roots {
            append(root, depth: 0, path: rootPath)
        }
        // Keep the cycle-breaking path scoped per branch.
        rootPath.removeAll(keepingCapacity: false)

        let aggregate = WorkItemPresentation.combine(included.compactMap { itemsByID[$0] }, today: today)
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
        matchedItemIDs: Set<WorkItemID>,
        today: String?
    ) -> WorkItemPresentation {
        let matchedItems = matchedItemIDs.compactMap { itemsByID[$0] }
        let grouped: [(key: String, title: String, items: [WorkItem])]
        switch query.groupField {
        case .status:
            grouped = WorkItemStatus.allCases.compactMap { status in
                let values = matchedItems.filter { $0.status == status }
                return values.isEmpty ? nil : (status.rawValue, status.title, values)
            }
        case .priority:
            grouped = WorkItemPriority.allCases.compactMap { priority in
                let values = matchedItems.filter { $0.priority == priority }
                return values.isEmpty ? nil : (priority.rawValue, priority.title, values)
            }
        case .assignee:
            var values: [(String, String, [WorkItem])] = []
            let assigned = Set(matchedItems.flatMap(\.assigneeIDs)).sorted()
            for assignee in assigned {
                let items = matchedItems.filter { $0.assigneeIDs.contains(assignee) }
                if !items.isEmpty { values.append((assignee, assignee, items)) }
            }
            let unassigned = matchedItems.filter(\.assigneeIDs.isEmpty)
            if !unassigned.isEmpty { values.append(("unassigned", "未分配", unassigned)) }
            grouped = values
        case .source:
            let keys = Set(matchedItems.map { "\($0.source.provider.rawValue).\($0.kind.rawValue)" })
                .sorted()
            grouped = keys.compactMap { key in
                let values = matchedItems.filter { "\($0.source.provider.rawValue).\($0.kind.rawValue)" == key }
                guard let first = values.first else { return nil }
                let title = first.source.provider == .kshift
                    ? "Kshift \(first.kind.title)"
                    : "GitHub \(first.kind.title)"
                return (key, title, values)
            }
        }

        let groups = grouped.map { group in
            let sorted = group.items.sorted(by: itemSortComparator(query.sort))
            return WorkItemGroup(
                key: group.key,
                title: group.title,
                rows: sorted.map { item in
                    WorkItemRow(
                        item: item,
                        depth: 0,
                        hasChildren: !childIDs(of: item.id).isEmpty,
                        isExpanded: false,
                        aggregate: aggregate(for: item.id, today: today)
                    )
                },
                aggregate: WorkItemPresentation.combine(sorted, today: today)
            )
        }
        return WorkItemPresentation(groups: groups, diagnostics: diagnostics)
    }

    private func matches(_ item: WorkItem, filter: WorkItemFilter, today: String?) -> Bool {
        guard item.source.visibility == .visible else { return false }
        if !filter.sourceKinds.isEmpty, !filter.sourceKinds.contains(item.kind) { return false }
        if !filter.statuses.isEmpty, !filter.statuses.contains(item.status) { return false }
        if !filter.priorities.isEmpty, !filter.priorities.contains(item.priority) { return false }
        if !filter.assigneeIDs.isEmpty {
            let matchesUnassigned = item.assigneeIDs.isEmpty && filter.assigneeIDs.contains("unassigned")
            if !matchesUnassigned && item.assigneeIDs.isEmpty { return false }
            if !item.assigneeIDs.isEmpty && Set(item.assigneeIDs).isDisjoint(with: filter.assigneeIDs) {
                return false
            }
        }
        if !filter.labels.isEmpty {
            let itemLabels = Set(item.labels.map(Self.normalized))
            let requested = Set(filter.labels.map(Self.normalized))
            if itemLabels.isDisjoint(with: requested) { return false }
        }
        if filter.onlyOverdue, !isOverdue(item, today: today) { return false }
        if filter.onlyStale, item.source.freshness.isFresh && !item.source.isTruncated { return false }
        if filter.onlyNeedsReview, !needsReview(item) { return false }
        let query = Self.normalized(filter.searchText)
        guard !query.isEmpty else { return true }
        let haystack = Self.normalized(
            [
                item.title,
                item.summary,
                item.source.displayName,
                item.labels.joined(separator: " "),
                item.source.metadata.authorLogin ?? "",
                item.source.metadata.branch ?? "",
                item.source.metadata.shortSHA ?? "",
            ].joined(separator: " ")
        )
        return haystack.contains(query)
    }

    private func descendantItems(
        of id: WorkItemID,
        visited: inout Set<WorkItemID>
    ) -> [WorkItem] {
        var result: [WorkItem] = []
        for child in childIDs(of: id) where visited.insert(child).inserted {
            if let item = itemsByID[child] { result.append(item) }
            result.append(contentsOf: descendantItems(of: child, visited: &visited))
        }
        return result
    }

    private func sortComparator(_ option: WorkItemSortOption) -> (WorkItemID, WorkItemID) -> Bool {
        { [itemsByID, inputRankByID] lhs, rhs in
            guard let left = itemsByID[lhs], let right = itemsByID[rhs] else { return lhs < rhs }
            switch option {
            case .manual:
                return Self.manualOrder(left, right, inputRankByID: inputRankByID)
            case .priority:
                if left.priority.order != right.priority.order { return left.priority.order < right.priority.order }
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
    }

    private func itemSortComparator(_ option: WorkItemSortOption) -> (WorkItem, WorkItem) -> Bool {
        { [inputRankByID] left, right in
            switch option {
            case .manual:
                return Self.manualOrder(left, right, inputRankByID: inputRankByID)
            case .priority:
                if left.priority.order != right.priority.order { return left.priority.order < right.priority.order }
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
    }

    private func manualOrder(_ lhs: WorkItemID, _ rhs: WorkItemID) -> Bool {
        guard let left = itemsByID[lhs], let right = itemsByID[rhs] else { return lhs < rhs }
        return Self.manualOrder(left, right, inputRankByID: inputRankByID)
    }

    private static func manualOrder(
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

    private static func normalized(_ value: String) -> String {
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
