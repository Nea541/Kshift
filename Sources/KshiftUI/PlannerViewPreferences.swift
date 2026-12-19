import Foundation

public struct PlannerViewPreferences: Codable, Equatable, Sendable {
    public var viewMode: PlannerViewMode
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
        viewMode = try container.decodeIfPresent(PlannerViewMode.self, forKey: .viewMode) ?? .peopleSchedule
        calendarPresentation = try container.decodeIfPresent(
            CalendarPresentation.self,
            forKey: .calendarPresentation
        ) ?? .week
        searchText = try container.decodeIfPresent(String.self, forKey: .searchText) ?? ""
        filter = try container.decodeIfPresent(TaskFilter.self, forKey: .filter) ?? TaskFilter()
        sortOption = try container.decodeIfPresent(TaskSortOption.self, forKey: .sortOption) ?? .manual
        selectedTaskIDs = try container.decodeIfPresent(Set<String>.self, forKey: .selectedTaskIDs) ?? []
        peekTaskID = try container.decodeIfPresent(String.self, forKey: .peekTaskID)
        viewScrollAnchors = try container.decodeIfPresent(
            [PlannerViewMode: String].self,
            forKey: .viewScrollAnchors
        ) ?? [:]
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
