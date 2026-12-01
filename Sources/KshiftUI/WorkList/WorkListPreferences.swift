import Foundation
import KshiftPresentation

struct WorkListPreferences: Codable, Equatable, Sendable {
    var query: WorkItemQueryState
    var savedViews: [WorkListSavedView]
    var activeSavedViewID: UUID?

    init(
        query: WorkItemQueryState = WorkItemQueryState(),
        savedViews: [WorkListSavedView] = [],
        activeSavedViewID: UUID? = nil
    ) {
        self.query = query
        self.savedViews = savedViews
        self.activeSavedViewID = activeSavedViewID
    }
}

final class WorkListPreferencesStore {
    private let defaults: UserDefaults
    private let keyPrefix: String
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    init(
        defaults: UserDefaults = .standard,
        keyPrefix: String = "kshift.work-list.v1"
    ) {
        self.defaults = defaults
        self.keyPrefix = keyPrefix
    }

    func load(projectID: String) -> WorkListPreferences? {
        guard let data = defaults.data(forKey: key(projectID: projectID)) else {
            return nil
        }
        return try? decoder.decode(WorkListPreferences.self, from: data)
    }

    func save(_ preferences: WorkListPreferences, projectID: String) {
        guard let data = try? encoder.encode(preferences) else { return }
        defaults.set(data, forKey: key(projectID: projectID))
    }

    func remove(projectID: String) {
        defaults.removeObject(forKey: key(projectID: projectID))
    }

    private func key(projectID: String) -> String {
        "\(keyPrefix).\(projectID)"
    }
}
