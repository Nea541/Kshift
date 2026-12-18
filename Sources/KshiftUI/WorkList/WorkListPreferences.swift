import Foundation
import KshiftPresentation

/// A stable row anchor used to restore a layout after the SwiftUI scroll
/// container is recreated. The fallback index avoids jumping to the top when
/// the anchored object is removed or filtered out.
struct WorkListScrollAnchor: Codable, Equatable, Sendable {
    var itemID: WorkItemID
    var fallbackIndex: Int

    init(itemID: WorkItemID, fallbackIndex: Int) {
        self.itemID = itemID
        self.fallbackIndex = max(0, fallbackIndex)
    }
}

struct WorkListPreferences: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 3

    var schemaVersion: Int
    var query: WorkItemQueryState
    var savedViews: [WorkListSavedView]
    var activeSavedViewID: UUID?
    var expandedItemIDs: Set<WorkItemID>
    var selectedItemID: WorkItemID?
    var isPeekPresented: Bool
    var scrollAnchors: [WorkListLayout: WorkListScrollAnchor]
    var boardColumnAnchors: [WorkItemStatus: WorkListScrollAnchor]
    var boardVisibleStatus: WorkItemStatus?

    init(
        schemaVersion: Int = WorkListPreferences.currentSchemaVersion,
        query: WorkItemQueryState = WorkItemQueryState(),
        savedViews: [WorkListSavedView] = [],
        activeSavedViewID: UUID? = nil,
        expandedItemIDs: Set<WorkItemID> = [],
        selectedItemID: WorkItemID? = nil,
        isPeekPresented: Bool = false,
        scrollAnchors: [WorkListLayout: WorkListScrollAnchor] = [:],
        boardColumnAnchors: [WorkItemStatus: WorkListScrollAnchor] = [:],
        boardVisibleStatus: WorkItemStatus? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.query = query
        self.savedViews = savedViews
        self.activeSavedViewID = activeSavedViewID
        self.expandedItemIDs = expandedItemIDs
        self.selectedItemID = selectedItemID
        self.isPeekPresented = isPeekPresented
        self.scrollAnchors = scrollAnchors
        self.boardColumnAnchors = boardColumnAnchors
        self.boardVisibleStatus = boardVisibleStatus
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case query
        case savedViews
        case activeSavedViewID
        case expandedItemIDs
        case selectedItemID
        case isPeekPresented
        case scrollAnchors
        case boardColumnAnchors
        case boardVisibleStatus
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let decodedSchemaVersion = try container.decodeIfPresent(Int.self, forKey: .schemaVersion)
            ?? 1
        schemaVersion = decodedSchemaVersion
        query = try container.decodeIfPresent(WorkItemQueryState.self, forKey: .query)
            ?? WorkItemQueryState()
        savedViews = try container.decodeIfPresent([WorkListSavedView].self, forKey: .savedViews)
            ?? []
        activeSavedViewID = try container.decodeIfPresent(UUID.self, forKey: .activeSavedViewID)
        expandedItemIDs = try container.decodeIfPresent(Set<WorkItemID>.self, forKey: .expandedItemIDs)
            ?? []
        selectedItemID = try container.decodeIfPresent(WorkItemID.self, forKey: .selectedItemID)
        isPeekPresented = try container.decodeIfPresent(Bool.self, forKey: .isPeekPresented)
            ?? false
        scrollAnchors = try container.decodeIfPresent(
            [WorkListLayout: WorkListScrollAnchor].self,
            forKey: .scrollAnchors
        ) ?? [:]
        boardColumnAnchors = try container.decodeIfPresent(
            [WorkItemStatus: WorkListScrollAnchor].self,
            forKey: .boardColumnAnchors
        ) ?? [:]
        boardVisibleStatus = try container.decodeIfPresent(
            WorkItemStatus.self,
            forKey: .boardVisibleStatus
        )
        if decodedSchemaVersion < 3, query.filter.sourceKinds.isEmpty {
            query.filter.sourceKinds = [.discussion]
        }
        schemaVersion = WorkListPreferences.currentSchemaVersion
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(WorkListPreferences.currentSchemaVersion, forKey: .schemaVersion)
        try container.encode(query, forKey: .query)
        try container.encode(savedViews, forKey: .savedViews)
        try container.encodeIfPresent(activeSavedViewID, forKey: .activeSavedViewID)
        try container.encode(expandedItemIDs, forKey: .expandedItemIDs)
        try container.encodeIfPresent(selectedItemID, forKey: .selectedItemID)
        try container.encode(isPeekPresented, forKey: .isPeekPresented)
        try container.encode(scrollAnchors, forKey: .scrollAnchors)
        try container.encode(boardColumnAnchors, forKey: .boardColumnAnchors)
        try container.encodeIfPresent(boardVisibleStatus, forKey: .boardVisibleStatus)
    }
}

public final class WorkListPreferencesStore {
    private let defaults: UserDefaults
    private let keyPrefix: String
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(
        defaults: UserDefaults = .standard,
        keyPrefix: String = "kshift.work-list"
    ) {
        self.defaults = defaults
        self.keyPrefix = keyPrefix
    }

    func load(
        tabID: UUID,
        projectID: String,
        workspaceID: String? = nil
    ) -> WorkListPreferences? {
        let currentKey = key(tabID: tabID, projectID: projectID, workspaceID: workspaceID)
        if let data = defaults.data(forKey: currentKey),
           let preferences = try? decoder.decode(WorkListPreferences.self, from: data) {
            return preferences
        }

        if workspaceID != nil {
            let unscopedKey = key(tabID: tabID, projectID: projectID, workspaceID: nil)
            if let data = defaults.data(forKey: unscopedKey),
               let preferences = try? decoder.decode(WorkListPreferences.self, from: data) {
                save(
                    preferences,
                    tabID: tabID,
                    projectID: projectID,
                    workspaceID: workspaceID
                )
                return preferences
            }
        }

        let legacyKey = legacyKey(projectID: projectID)
        guard let data = defaults.data(forKey: legacyKey),
              let legacy = try? decoder.decode(WorkListPreferences.self, from: data)
        else {
            return nil
        }
        save(legacy, tabID: tabID, projectID: projectID, workspaceID: workspaceID)
        return legacy
    }

    func save(
        _ preferences: WorkListPreferences,
        tabID: UUID,
        projectID: String,
        workspaceID: String? = nil
    ) {
        guard !projectID.isEmpty,
              let data = try? encoder.encode(preferences)
        else { return }
        defaults.set(
            data,
            forKey: key(tabID: tabID, projectID: projectID, workspaceID: workspaceID)
        )
    }

    func remove(
        tabID: UUID,
        projectID: String,
        workspaceID: String? = nil
    ) {
        defaults.removeObject(
            forKey: key(tabID: tabID, projectID: projectID, workspaceID: workspaceID)
        )
        if workspaceID == nil {
            defaults.removeObject(forKey: legacyKey(projectID: projectID))
        }
    }

    func removeAll(tabID: UUID, workspaceID: String? = nil) {
        let tabFragment = "\(tabID.uuidString)."
        let workspaceFragment = workspaceID.map { ".\($0).\(tabFragment)" }
        for key in defaults.dictionaryRepresentation().keys where key.contains(tabFragment) {
            if let workspaceFragment {
                if key.contains(workspaceFragment) {
                    defaults.removeObject(forKey: key)
                }
            } else if key.contains(".v2.\(tabFragment)") {
                defaults.removeObject(forKey: key)
            }
        }
    }

    func hasStoredPreferences(
        tabID: UUID,
        projectID: String,
        workspaceID: String? = nil
    ) -> Bool {
        defaults.data(
            forKey: key(tabID: tabID, projectID: projectID, workspaceID: workspaceID)
        ) != nil
    }

    private func key(tabID: UUID, projectID: String, workspaceID: String?) -> String {
        if let workspaceID {
            return "\(keyPrefix).v3.\(workspaceID).\(tabID.uuidString).\(projectID)"
        }
        return "\(keyPrefix).v2.\(tabID.uuidString).\(projectID)"
    }

    private func legacyKey(projectID: String) -> String {
        "\(keyPrefix).v1.\(projectID)"
    }
}
