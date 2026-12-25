import Combine
import Foundation
import KshiftCore
import KshiftPresentation

private struct WorkListProjectionCacheKey: Hashable {
    let projectID: String?
    let revision: UInt64
}

private struct WorkListPresentationQueryKey: Hashable {
    let filter: WorkItemFilter
    let groupingMode: WorkListGroupingMode
    let groupField: WorkListGroupField
    let sort: WorkItemSortOption

    init(_ query: WorkItemQueryState) {
        filter = query.filter
        groupingMode = query.groupingMode
        groupField = query.groupField
        sort = query.sort
    }
}

private struct WorkListPresentationCacheKey: Hashable {
    let projection: WorkListProjectionCacheKey
    let query: WorkListPresentationQueryKey
    let expandedItemIDsRevision: UInt64
    let today: String
}

private struct WorkListBoardPresentationCacheKey: Hashable {
    let projection: WorkListProjectionCacheKey
    let filter: WorkItemFilter
    let sort: WorkItemSortOption
    let today: String
}

private struct WorkListTimelineProjectionCacheKey: Hashable {
    let presentation: WorkListPresentationCacheKey
    let timeZoneIdentifier: String
    let workItemToday: String
}

private struct WorkListBoardPresentationCache {
    let key: WorkListBoardPresentationCacheKey
    let presentation: WorkItemPresentation
    let rowsByStatus: [WorkItemStatus: [WorkItemRow]]
}

@MainActor
final class WorkListSession: ObservableObject {
    @Published var query = WorkItemQueryState()
    private(set) var expandedItemIDsRevision: UInt64 = 0
    @Published var expandedItemIDs: Set<WorkItemID> = [] {
        didSet { expandedItemIDsRevision &+= 1 }
    }
    @Published var selectedItemID: WorkItemID?
    @Published var checkedItemIDs: Set<WorkItemID> = []
    @Published var savedViews: [WorkListSavedView] = []
    @Published var activeSavedViewID: UUID?
    @Published private(set) var isPeekPresented = false
    @Published private(set) var scrollAnchors: [WorkListLayout: WorkListScrollAnchor] = [:]
    @Published private(set) var boardColumnAnchors: [WorkItemStatus: WorkListScrollAnchor] = [:]
    @Published private(set) var boardVisibleStatus: WorkItemStatus?
    @Published private(set) var restorationNotice: String?
    @Published private(set) var restorationRevision = 0

    private let model: AppModel
    private let tabID: UUID
    private let workspaceID: String?
    private let preferencesStore: WorkListPreferencesStore
    private let initialLayout: WorkListLayout?
    private let initialSelectedObjectID: String?
    private let initialQuery: WorkItemQueryState?
    private var loadedProjectID: String?
    private var knownParentIDs: Set<WorkItemID> = []
    private var appliedInitialSelectionProjectID: String?
    private var pendingInitialSelectedObjectID: String?
    private var didApplyEnvironmentConfiguration = false
    private var isLoadingPreferences = false
    private var cancellables: Set<AnyCancellable> = []
    private var cachedProjectionKey: WorkListProjectionCacheKey?
    private var cachedProjection: WorkItemProjection?
    private var cachedPresentationKey: WorkListPresentationCacheKey?
    private var cachedPresentation: WorkItemPresentation?
    private var cachedPreviewPresentationKey: WorkListPresentationCacheKey?
    private var cachedPreviewPresentation: WorkItemPresentation?
    private var cachedBoardPresentation: WorkListBoardPresentationCache?
    private var cachedTimelineProjectionKey: WorkListTimelineProjectionCacheKey?
    private var cachedTimelineProjection: WorkTimelineProjection?
    private var cachedTodayProjectDate: Date?
    private var cachedTodayValue: String?

    private(set) var projectionBuildCount = 0
    private(set) var presentationBuildCount = 0
    private(set) var previewPresentationBuildCount = 0
    private(set) var boardPresentationBuildCount = 0
    private(set) var timelineProjectionBuildCount = 0
    private(set) var projectionReadCount = 0
    private(set) var presentationReadCount = 0
    private(set) var previewPresentationReadCount = 0
    private(set) var boardPresentationReadCount = 0
    private(set) var timelineProjectionReadCount = 0

    init(
        model: AppModel,
        tabID: UUID = UUID(),
        workspaceID: String? = nil,
        preferencesStore: WorkListPreferencesStore = WorkListPreferencesStore(),
        initialLayout: WorkListLayout? = nil,
        initialSelectedObjectID: String? = nil,
        initialQuery: WorkItemQueryState? = nil
    ) {
        self.model = model
        self.tabID = tabID
        self.workspaceID = workspaceID
        self.preferencesStore = preferencesStore
        self.initialLayout = initialLayout
        self.initialSelectedObjectID = initialSelectedObjectID
        self.initialQuery = initialQuery
        observePersistedState()
    }

    var projection: WorkItemProjection {
        projectionReadCount += 1
        let key = projectionCacheKey
        if cachedProjectionKey == key, let cachedProjection {
            return cachedProjection
        }
        let projection = model.workItemProjection
        cachedProjectionKey = key
        cachedProjection = projection
        projectionBuildCount += 1
        return projection
    }

    var presentation: WorkItemPresentation {
        presentationReadCount += 1
        // Selection is intentionally absent from this key: row highlighting and
        // Peek state do not change the immutable presentation.
        let key = presentationCacheKey(for: query)
        if cachedPresentationKey == key, let cachedPresentation {
            return cachedPresentation
        }
        let presentation = projection.presentation(
            query: query,
            expandedItemIDs: expandedItemIDs,
            today: currentWorkItemToday()
        )
        cachedPresentationKey = key
        cachedPresentation = presentation
        presentationBuildCount += 1
        return presentation
    }

    /// Used by the filter popover while its draft differs from the applied query.
    /// It has a separate one-entry cache so live filter editing does not evict the
    /// presentation consumed by the list below it.
    func previewPresentation(for previewQuery: WorkItemQueryState) -> WorkItemPresentation {
        previewPresentationReadCount += 1
        let key = presentationCacheKey(for: previewQuery)
        if cachedPreviewPresentationKey == key, let cachedPreviewPresentation {
            return cachedPreviewPresentation
        }
        let presentation = projection.presentation(
            query: previewQuery,
            expandedItemIDs: expandedItemIDs,
            today: currentWorkItemToday()
        )
        cachedPreviewPresentationKey = key
        cachedPreviewPresentation = presentation
        previewPresentationBuildCount += 1
        return presentation
    }

    var boardPresentation: WorkItemPresentation {
        boardPresentationReadCount += 1
        return boardPresentationCache().presentation
    }

    var boardRowsByStatus: [WorkItemStatus: [WorkItemRow]] {
        boardPresentationReadCount += 1
        return boardPresentationCache().rowsByStatus
    }

    var timelineProjection: WorkTimelineProjection {
        timelineProjectionReadCount += 1
        let timeZone = model.projectTimeZone
        let workItemToday = currentWorkItemToday()
        // Layout and selection are intentionally absent from this key. Timeline
        // geometry changes only when the presentation inputs or project day do.
        let key = WorkListTimelineProjectionCacheKey(
            presentation: presentationCacheKey(for: query),
            timeZoneIdentifier: timeZone.identifier,
            workItemToday: workItemToday
        )
        if cachedTimelineProjectionKey == key, let cachedTimelineProjection {
            return cachedTimelineProjection
        }

        let projection = WorkTimelineProjection(
            rows: presentation.flatRows,
            timeZone: timeZone,
            projectToday: model.projectToday,
            workItemToday: workItemToday
        )
        cachedTimelineProjectionKey = key
        cachedTimelineProjection = projection
        timelineProjectionBuildCount += 1
        return projection
    }

    var aggregate: WorkItemAggregate {
        presentation.aggregate
    }

    var selectedItem: WorkItem? {
        selectedItemID.flatMap(projection.item)
    }

    var hasExternalProjectionError: Bool {
        model.workItemProjectionError != nil
    }

    private func currentWorkItemToday() -> String {
        let projectDate = model.projectToday
        if cachedTodayProjectDate == projectDate, let cachedTodayValue {
            return cachedTodayValue
        }
        let value = model.workItemToday
        cachedTodayProjectDate = projectDate
        cachedTodayValue = value
        return value
    }

    private var projectionCacheKey: WorkListProjectionCacheKey {
        WorkListProjectionCacheKey(
            projectID: model.snapshot?.project.id,
            revision: model.workItemProjectionRevision
        )
    }

    private func presentationCacheKey(for query: WorkItemQueryState) -> WorkListPresentationCacheKey {
        WorkListPresentationCacheKey(
            projection: projectionCacheKey,
            query: WorkListPresentationQueryKey(query),
            expandedItemIDsRevision: expandedItemIDsRevision,
            today: currentWorkItemToday()
        )
    }

    private func boardPresentationCache() -> WorkListBoardPresentationCache {
        let key = WorkListBoardPresentationCacheKey(
            projection: projectionCacheKey,
            filter: query.filter,
            sort: query.sort,
            today: currentWorkItemToday()
        )
        if let cachedBoardPresentation, cachedBoardPresentation.key == key {
            return cachedBoardPresentation
        }

        let presentation = projection.boardPresentation(query: query, today: currentWorkItemToday())
        var rowsByStatus: [WorkItemStatus: [WorkItemRow]] = [:]
        for status in WorkItemStatus.allCases {
            rowsByStatus[status] = presentation.groups
                .first(where: { $0.key == status.rawValue })?
                .rows ?? []
        }
        let cache = WorkListBoardPresentationCache(
            key: key,
            presentation: presentation,
            rowsByStatus: rowsByStatus
        )
        cachedBoardPresentation = cache
        boardPresentationBuildCount += 1
        return cache
    }

    func synchronizeWithProject() {
        guard let projectID = model.selectedProjectID else { return }
        if loadedProjectID != projectID {
            load(projectID: projectID)
        }
        let currentParentIDs = projection.parentIDs()
        let newlyDiscoveredParentIDs = currentParentIDs.subtracting(knownParentIDs)
        if !newlyDiscoveredParentIDs.isEmpty {
            expandedItemIDs.formUnion(newlyDiscoveredParentIDs)
            knownParentIDs.formUnion(currentParentIDs)
        }
        let requestedInitialObjectID = pendingInitialSelectedObjectID ?? initialSelectedObjectID
        if appliedInitialSelectionProjectID != projectID,
           let requestedInitialObjectID,
           let item = projection.items.first(where: { $0.id.objectID == requestedInitialObjectID }) {
            select(item.id)
            appliedInitialSelectionProjectID = projectID
        }
        sanitizeRestoration()
        checkedItemIDs = checkedItemIDs.filter { projection.item($0) != nil }
        restorationRevision += 1
    }

    func applyInitialConfiguration(layout: WorkListLayout?, selectedObjectID: String?) {
        guard !didApplyEnvironmentConfiguration else { return }
        didApplyEnvironmentConfiguration = true
        if let layout {
            query.layout = layout
            activeSavedViewID = nil
        }
        if let selectedObjectID {
            pendingInitialSelectedObjectID = selectedObjectID
            if let projectID = loadedProjectID,
               let item = projection.items.first(where: { $0.id.objectID == selectedObjectID }) {
                select(item.id)
                appliedInitialSelectionProjectID = projectID
            }
        }
    }

    func saveCurrentPreferences() {
        guard let loadedProjectID else { return }
        preferencesStore.save(
            makePreferences(),
            tabID: tabID,
            projectID: loadedProjectID,
            workspaceID: workspaceID
        )
    }

    func select(_ itemID: WorkItemID) {
        selectedItemID = itemID
        isPeekPresented = true
        saveCurrentPreferences()
    }

    func closePeek() {
        isPeekPresented = false
        saveCurrentPreferences()
    }

    func clearSelection() {
        selectedItemID = nil
        isPeekPresented = false
    }

    func dismissRestorationNotice() {
        restorationNotice = nil
    }

    func recordScrollAnchor(_ itemID: WorkItemID?, for layout: WorkListLayout) {
        guard let itemID else { return }
        let rows = scrollRows(for: layout)
        let fallbackIndex = rows.firstIndex(where: { $0.id == itemID }) ?? 0
        scrollAnchors[layout] = WorkListScrollAnchor(
            itemID: itemID,
            fallbackIndex: fallbackIndex
        )
        saveCurrentPreferences()
    }

    func resolvedScrollAnchorID(for layout: WorkListLayout) -> WorkItemID? {
        let rows = scrollRows(for: layout)
        guard !rows.isEmpty else { return nil }
        guard let anchor = scrollAnchors[layout] else {
            return selectedItemID.flatMap { selected in
                rows.first(where: { $0.id == selected })?.id
            }
        }
        if rows.contains(where: { $0.id == anchor.itemID }) {
            return anchor.itemID
        }
        let fallback = min(max(anchor.fallbackIndex, 0), rows.count - 1)
        return rows[fallback].id
    }

    func recordBoardVisibleStatus(_ status: WorkItemStatus) {
        boardVisibleStatus = status
        saveCurrentPreferences()
    }

    func recordBoardColumnAnchor(_ itemID: WorkItemID?, for status: WorkItemStatus) {
        guard let itemID else { return }
        let rows = boardRows(for: status)
        let fallbackIndex = rows.firstIndex(where: { $0.id == itemID }) ?? 0
        boardColumnAnchors[status] = WorkListScrollAnchor(
            itemID: itemID,
            fallbackIndex: fallbackIndex
        )
        saveCurrentPreferences()
    }

    func resolvedBoardColumnAnchorID(for status: WorkItemStatus) -> WorkItemID? {
        let rows = boardRows(for: status)
        guard !rows.isEmpty else { return nil }
        guard let anchor = boardColumnAnchors[status] else {
            return selectedItemID.flatMap { selected in
                rows.first(where: { $0.id == selected })?.id
            }
        }
        if rows.contains(where: { $0.id == anchor.itemID }) {
            return anchor.itemID
        }
        let fallback = min(max(anchor.fallbackIndex, 0), rows.count - 1)
        return rows[fallback].id
    }

    func boardRows(contain itemID: WorkItemID, in status: WorkItemStatus) -> Bool {
        boardRows(for: status).contains { $0.id == itemID }
    }

    func applyFilter(_ filter: WorkItemFilter) {
        query.filter = filter
        activeSavedViewID = nil
    }

    func resetFilter() {
        query.filter.reset()
        activeSavedViewID = nil
    }

    func toggleExpanded(_ itemID: WorkItemID) {
        if expandedItemIDs.contains(itemID) {
            expandedItemIDs.remove(itemID)
        } else {
            expandedItemIDs.insert(itemID)
        }
    }

    func collapseAll() {
        expandedItemIDs.removeAll()
    }

    func expandAll() {
        expandedItemIDs.formUnion(projection.parentIDs())
    }

    func selectNext(_ delta: Int) {
        let rows = presentation.flatRows
        guard !rows.isEmpty else {
            clearSelection()
            return
        }
        guard let selectedItemID,
              let index = rows.firstIndex(where: { $0.id == selectedItemID }) else {
            select(delta < 0 ? rows.last!.id : rows.first!.id)
            return
        }
        let next = min(max(index + delta, 0), rows.count - 1)
        select(rows[next].id)
    }

    func selectFirst() {
        guard let itemID = presentation.flatRows.first?.id else { return }
        select(itemID)
    }

    func toggleChecked(_ itemID: WorkItemID) {
        if checkedItemIDs.contains(itemID) {
            checkedItemIDs.remove(itemID)
        } else {
            checkedItemIDs.insert(itemID)
        }
    }

    func checkAllVisible() {
        checkedItemIDs.formUnion(presentation.flatRows.map(\.id))
    }

    func checkAllVisible(in rows: [WorkItemRow]) {
        checkedItemIDs.formUnion(rows.map(\.id))
    }

    func clearChecked() {
        checkedItemIDs.removeAll()
    }

    func saveView(named rawName: String) {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        let name = trimmed.isEmpty ? "视图 \(savedViews.count + 1)" : trimmed
        let view = WorkListSavedView(
            name: name,
            query: query,
            expandedItemIDs: expandedItemIDs
        )
        savedViews.append(view)
        activeSavedViewID = view.id
        saveCurrentPreferences()
    }

    func applySavedView(_ id: UUID) {
        guard let view = savedViews.first(where: { $0.id == id }) else { return }
        query = view.query
        expandedItemIDs = view.expandedItemIDs
        activeSavedViewID = view.id
        saveCurrentPreferences()
    }

    func deleteSavedView(_ id: UUID) {
        savedViews.removeAll { $0.id == id }
        if activeSavedViewID == id {
            activeSavedViewID = nil
        }
        saveCurrentPreferences()
    }

    private func load(projectID: String) {
        isLoadingPreferences = true
        loadedProjectID = projectID
        knownParentIDs = []
        selectedItemID = nil
        isPeekPresented = false
        checkedItemIDs = []
        restorationNotice = nil
        if let preferences = preferencesStore.load(
            tabID: tabID,
            projectID: projectID,
            workspaceID: workspaceID
        ) {
            query = preferences.query
            savedViews = preferences.savedViews
            activeSavedViewID = preferences.activeSavedViewID
            expandedItemIDs = preferences.expandedItemIDs
            selectedItemID = preferences.selectedItemID
            isPeekPresented = preferences.isPeekPresented
            scrollAnchors = preferences.scrollAnchors
            boardColumnAnchors = preferences.boardColumnAnchors
            boardVisibleStatus = preferences.boardVisibleStatus
        } else {
            query = initialQuery ?? .discussionFirst
            savedViews = []
            activeSavedViewID = nil
            expandedItemIDs = []
            scrollAnchors = [:]
            boardColumnAnchors = [:]
            boardVisibleStatus = nil
        }
        if let initialLayout {
            query.layout = initialLayout
            activeSavedViewID = nil
        }
        appliedInitialSelectionProjectID = nil
        restorationRevision += 1
        isLoadingPreferences = false
    }

    private func sanitizeRestoration() {
        if let selectedItemID {
            guard let selected = projection.item(selectedItemID) else {
                if !model.isLoading {
                    clearInvalidSelection(
                        "上次查看的事项已不存在或当前用户无权访问；已清除选中项和 Peek。"
                    )
                }
                return
            }
            if selected.source.visibility != .visible {
                clearInvalidSelection(
                    "上次查看的事项已不可访问；GitHub 原文和 Peek 已隐藏。"
                )
                return
            }
        } else {
            isPeekPresented = false
        }

        let allItems = Set(projection.items.map(\.id))
        scrollAnchors = scrollAnchors.filter { allItems.contains($0.value.itemID) }
        boardColumnAnchors = boardColumnAnchors.filter { allItems.contains($0.value.itemID) }
        if let boardVisibleStatus,
           boardRows(for: boardVisibleStatus).isEmpty {
            self.boardVisibleStatus = nil
        }
    }

    private func clearInvalidSelection(_ message: String) {
        if let selectedItemID {
            scrollAnchors = scrollAnchors.filter { $0.value.itemID != selectedItemID }
            boardColumnAnchors = boardColumnAnchors.filter { $0.value.itemID != selectedItemID }
        }
        selectedItemID = nil
        isPeekPresented = false
        restorationNotice = message
    }

    private func scrollRows(for layout: WorkListLayout) -> [WorkItemRow] {
        switch layout {
        case .board:
            return boardPresentation.flatRows
        case .list, .table, .timeline:
            return presentation.flatRows
        }
    }

    private func boardRows(for status: WorkItemStatus) -> [WorkItemRow] {
        boardRowsByStatus[status] ?? []
    }

    private func makePreferences() -> WorkListPreferences {
        WorkListPreferences(
            query: query,
            savedViews: savedViews,
            activeSavedViewID: activeSavedViewID,
            expandedItemIDs: expandedItemIDs,
            selectedItemID: selectedItemID,
            isPeekPresented: isPeekPresented,
            scrollAnchors: scrollAnchors,
            boardColumnAnchors: boardColumnAnchors,
            boardVisibleStatus: boardVisibleStatus
        )
    }

    private func observePersistedState() {
        $query
            .sink { [weak self] _ in self?.persistIfReady() }
            .store(in: &cancellables)
        $expandedItemIDs
            .sink { [weak self] _ in self?.persistIfReady() }
            .store(in: &cancellables)
        $selectedItemID
            .sink { [weak self] _ in self?.persistIfReady() }
            .store(in: &cancellables)
        $isPeekPresented
            .sink { [weak self] _ in self?.persistIfReady() }
            .store(in: &cancellables)
        $savedViews
            .sink { [weak self] _ in self?.persistIfReady() }
            .store(in: &cancellables)
        $activeSavedViewID
            .sink { [weak self] _ in self?.persistIfReady() }
            .store(in: &cancellables)
        $scrollAnchors
            .sink { [weak self] _ in self?.persistIfReady() }
            .store(in: &cancellables)
        $boardColumnAnchors
            .sink { [weak self] _ in self?.persistIfReady() }
            .store(in: &cancellables)
        $boardVisibleStatus
            .sink { [weak self] _ in self?.persistIfReady() }
            .store(in: &cancellables)
    }

    private func persistIfReady() {
        guard !isLoadingPreferences else { return }
        saveCurrentPreferences()
    }
}
