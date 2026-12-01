import Combine
import Foundation
import KshiftCore
import KshiftPresentation

@MainActor
final class WorkListSession: ObservableObject {
    @Published var query = WorkItemQueryState()
    @Published var expandedItemIDs: Set<WorkItemID> = []
    @Published var selectedItemID: WorkItemID?
    @Published var checkedItemIDs: Set<WorkItemID> = []
    @Published var savedViews: [WorkListSavedView] = []
    @Published var activeSavedViewID: UUID?

    private let model: AppModel
    private let preferencesStore: WorkListPreferencesStore
    private let initialLayout: WorkListLayout?
    private let initialSelectedObjectID: String?
    private var loadedProjectID: String?
    private var knownParentIDs: Set<WorkItemID> = []
    private var appliedInitialSelectionProjectID: String?
    private var pendingInitialSelectedObjectID: String?
    private var didApplyEnvironmentConfiguration = false

    init(
        model: AppModel,
        preferencesStore: WorkListPreferencesStore = WorkListPreferencesStore(),
        initialLayout: WorkListLayout? = nil,
        initialSelectedObjectID: String? = nil
    ) {
        self.model = model
        self.preferencesStore = preferencesStore
        self.initialLayout = initialLayout
        self.initialSelectedObjectID = initialSelectedObjectID
    }

    var projection: WorkItemProjection {
        model.workItemProjection
    }

    var presentation: WorkItemPresentation {
        projection.presentation(
            query: query,
            expandedItemIDs: expandedItemIDs,
            today: model.workItemToday
        )
    }

    var boardPresentation: WorkItemPresentation {
        projection.boardPresentation(query: query, today: model.workItemToday)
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
            selectedItemID = item.id
            appliedInitialSelectionProjectID = projectID
        }
        if let selectedItemID, projection.item(selectedItemID) == nil {
            self.selectedItemID = nil
        }
        checkedItemIDs = checkedItemIDs.filter { projection.item($0) != nil }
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
                selectedItemID = item.id
                appliedInitialSelectionProjectID = projectID
            }
        }
    }

    func saveCurrentPreferences() {
        guard let loadedProjectID else { return }
        preferencesStore.save(
            WorkListPreferences(
                query: query,
                savedViews: savedViews,
                activeSavedViewID: activeSavedViewID
            ),
            projectID: loadedProjectID
        )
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
            selectedItemID = nil
            return
        }
        guard let selectedItemID,
              let index = rows.firstIndex(where: { $0.id == selectedItemID }) else {
            self.selectedItemID = delta < 0 ? rows.last?.id : rows.first?.id
            return
        }
        let next = min(max(index + delta, 0), rows.count - 1)
        self.selectedItemID = rows[next].id
    }

    func selectFirst() {
        selectedItemID = presentation.flatRows.first?.id
    }

    func clearSelection() {
        selectedItemID = nil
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
        loadedProjectID = projectID
        knownParentIDs = []
        selectedItemID = nil
        checkedItemIDs = []
        if let preferences = preferencesStore.load(projectID: projectID) {
            query = preferences.query
            savedViews = preferences.savedViews
            activeSavedViewID = preferences.activeSavedViewID
        } else {
            query = WorkItemQueryState()
            savedViews = []
            activeSavedViewID = nil
        }
        if let initialLayout {
            query.layout = initialLayout
            activeSavedViewID = nil
        }
        expandedItemIDs = []
        appliedInitialSelectionProjectID = nil
    }
}
