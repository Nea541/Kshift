import Foundation

public enum BoardGrouping: String, Codable, CaseIterable, Sendable {
    case priority
    case status

    var title: String {
        switch self {
        case .priority: "优先级"
        case .status: "状态"
        }
    }
}

public struct PlannerViewPreferences: Codable, Equatable, Sendable {
    public var viewMode: PlannerViewMode
    /// No explicit choice keeps the original default of each layout.
    public var boardGrouping: BoardGrouping?
    public var calendarPresentation: CalendarPresentation
    public var searchText: String
    public var filter: TaskFilter
    public var sortOption: TaskSortOption
    public var selectedTaskIDs: Set<String>
    public var peekTaskID: String?
    public var viewScrollAnchors: [PlannerViewMode: String]
    public var selectedDate: String?
    public var schedulePeriod: SchedulePeriod
    public var schedulePresentation: PeopleSchedulePresentation
    public var scheduleDensity: ScheduleDensity
    public var schedulePeopleColumnWidth: CGFloat
    public var scheduleDateColumnWidth: CGFloat
    public var scheduleScrollAnchorDayID: String?
    public var collapsedSchedulePersonIDs: Set<String>

    public init(
        viewMode: PlannerViewMode = .peopleSchedule,
        boardGrouping: BoardGrouping? = nil,
        calendarPresentation: CalendarPresentation = .week,
        searchText: String = "",
        filter: TaskFilter = TaskFilter(),
        sortOption: TaskSortOption = .manual,
        selectedTaskIDs: Set<String> = [],
        peekTaskID: String? = nil,
        viewScrollAnchors: [PlannerViewMode: String] = [:],
        selectedDate: String? = nil,
        schedulePeriod: SchedulePeriod = .week,
        schedulePresentation: PeopleSchedulePresentation = .timeline,
        scheduleDensity: ScheduleDensity = .compact,
        schedulePeopleColumnWidth: CGFloat = 196,
        scheduleDateColumnWidth: CGFloat = 96,
        scheduleScrollAnchorDayID: String? = nil,
        collapsedSchedulePersonIDs: Set<String> = []
    ) {
        self.viewMode = viewMode
        self.boardGrouping = boardGrouping
        self.calendarPresentation = calendarPresentation
        self.searchText = searchText
        self.filter = filter
        self.sortOption = sortOption
        self.selectedTaskIDs = selectedTaskIDs
        self.peekTaskID = peekTaskID
        self.viewScrollAnchors = viewScrollAnchors
        self.selectedDate = selectedDate
        self.schedulePeriod = schedulePeriod
        self.schedulePresentation = schedulePresentation
        self.scheduleDensity = scheduleDensity
        self.schedulePeopleColumnWidth = schedulePeopleColumnWidth
        self.scheduleDateColumnWidth = scheduleDateColumnWidth
        self.scheduleScrollAnchorDayID = scheduleScrollAnchorDayID
        self.collapsedSchedulePersonIDs = collapsedSchedulePersonIDs
    }

    enum CodingKeys: String, CodingKey {
        case viewMode
        case boardGrouping
        case calendarPresentation
        case searchText
        case filter
        case sortOption
        case selectedTaskIDs
        case peekTaskID
        case viewScrollAnchors
        case selectedDate
        case schedulePeriod
        case schedulePresentation
        case scheduleDensity
        case schedulePeopleColumnWidth
        case scheduleDateColumnWidth
        case scheduleScrollAnchorDayID
        case collapsedSchedulePersonIDs
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        viewMode = Self.decodeViewMode(from: container)
        boardGrouping = try? container.decode(BoardGrouping.self, forKey: .boardGrouping)
        calendarPresentation = try container.decodeIfPresent(
            CalendarPresentation.self,
            forKey: .calendarPresentation
        ) ?? .week
        searchText = try container.decodeIfPresent(String.self, forKey: .searchText) ?? ""
        filter = try container.decodeIfPresent(TaskFilter.self, forKey: .filter) ?? TaskFilter()
        sortOption = try container.decodeIfPresent(TaskSortOption.self, forKey: .sortOption) ?? .manual
        selectedTaskIDs = try container.decodeIfPresent(Set<String>.self, forKey: .selectedTaskIDs) ?? []
        peekTaskID = try container.decodeIfPresent(String.self, forKey: .peekTaskID)
        viewScrollAnchors = Self.decodeViewScrollAnchors(from: container)
        selectedDate = try container.decodeIfPresent(String.self, forKey: .selectedDate)
        schedulePeriod = try container.decodeIfPresent(SchedulePeriod.self, forKey: .schedulePeriod) ?? .week
        schedulePresentation = try container.decodeIfPresent(
            PeopleSchedulePresentation.self,
            forKey: .schedulePresentation
        ) ?? .timeline
        scheduleDensity = try container.decodeIfPresent(ScheduleDensity.self, forKey: .scheduleDensity) ?? .compact
        schedulePeopleColumnWidth = try container.decodeIfPresent(
            CGFloat.self,
            forKey: .schedulePeopleColumnWidth
        ) ?? 196
        scheduleDateColumnWidth = try container.decodeIfPresent(
            CGFloat.self,
            forKey: .scheduleDateColumnWidth
        ) ?? 96
        scheduleScrollAnchorDayID = try container.decodeIfPresent(
            String.self,
            forKey: .scheduleScrollAnchorDayID
        )
        collapsedSchedulePersonIDs = try container.decodeIfPresent(
            Set<String>.self,
            forKey: .collapsedSchedulePersonIDs
        ) ?? []
    }

    private static func decodeViewMode(
        from container: KeyedDecodingContainer<CodingKeys>
    ) -> PlannerViewMode {
        guard let rawValue = try? container.decode(String.self, forKey: .viewMode),
              let mode = PlannerViewMode(rawValue: rawValue)
        else {
            return .peopleSchedule
        }
        return mode
    }

    private static func decodeViewScrollAnchors(
        from container: KeyedDecodingContainer<CodingKeys>
    ) -> [PlannerViewMode: String] {
        if let keyed = try? container.decode([String: String].self, forKey: .viewScrollAnchors) {
            return keyed.reduce(into: [:]) { result, pair in
                guard let mode = PlannerViewMode(rawValue: pair.key) else { return }
                result[mode] = pair.value
            }
        }

        guard let flat = try? container.decode([String].self, forKey: .viewScrollAnchors),
              flat.count.isMultiple(of: 2)
        else {
            return [:]
        }

        var anchors: [PlannerViewMode: String] = [:]
        for index in stride(from: 0, to: flat.count, by: 2) {
            guard let mode = PlannerViewMode(rawValue: flat[index]) else { continue }
            anchors[mode] = flat[index + 1]
        }
        return anchors
    }
}

public final class PlannerViewPreferencesStore {
    private let defaults: UserDefaults
    private let keyPrefix: String
    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()

    public init(
        defaults: UserDefaults = .standard,
        keyPrefix: String = "kshift.planner-view.v1"
    ) {
        self.defaults = defaults
        self.keyPrefix = keyPrefix
    }

    public func load(
        projectID: String,
        workspaceID: String? = nil,
        tabID: UUID? = nil
    ) -> PlannerViewPreferences? {
        guard let data = defaults.data(forKey: key(
            projectID: projectID,
            workspaceID: workspaceID,
            tabID: tabID
        )) else {
            return nil
        }
        return try? decoder.decode(PlannerViewPreferences.self, from: data)
    }

    public func save(
        _ preferences: PlannerViewPreferences,
        projectID: String,
        workspaceID: String? = nil,
        tabID: UUID? = nil
    ) {
        guard let data = try? encoder.encode(preferences) else { return }
        defaults.set(
            data,
            forKey: key(projectID: projectID, workspaceID: workspaceID, tabID: tabID)
        )
    }

    public func remove(
        projectID: String,
        workspaceID: String? = nil,
        tabID: UUID? = nil
    ) {
        defaults.removeObject(
            forKey: key(projectID: projectID, workspaceID: workspaceID, tabID: tabID)
        )
    }

    private func key(projectID: String, workspaceID: String?, tabID: UUID?) -> String {
        if let workspaceID, let tabID {
            return "\(keyPrefix).v2.\(workspaceID).\(tabID.uuidString).\(projectID)"
        }
        return "\(keyPrefix).\(projectID)"
    }
}
