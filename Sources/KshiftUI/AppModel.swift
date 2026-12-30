import KshiftCore
import KshiftPresentation
import Combine
import Foundation

public enum PlannerViewMode: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case peopleSchedule = "people_schedule"
    case workList = "work_list"
    case board
    case calendar

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .peopleSchedule: "人员排期"
        case .workList: "工作列表"
        case .board: "看板"
        case .calendar: "日历"
        }
    }

    public var symbol: String {
        switch self {
        case .peopleSchedule: "person.3.sequence.fill"
        case .workList: "list.bullet.rectangle"
        case .board: "rectangle.3.group"
        case .calendar: "calendar"
        }
    }
}

public enum SchedulePeriod: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case week
    case month

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .week: "周"
        case .month: "月"
        }
    }
}

public enum PeopleSchedulePresentation: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case timeline
    case matrix
    case year
    case month
    case week
    case day
    case agenda
    case multiDay
    case multiWeek

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .timeline: "时间轴"
        case .matrix: "负荷矩阵"
        case .year: "年"
        case .month: "月"
        case .week: "周"
        case .day: "日"
        case .agenda: "日程"
        case .multiDay: "多日"
        case .multiWeek: "多周"
        }
    }

    public var symbol: String {
        switch self {
        case .timeline: "calendar.day.timeline.left"
        case .matrix: "square.grid.3x3.fill"
        case .year: "calendar"
        case .month: "calendar"
        case .week: "calendar.day.timeline.left"
        case .day: "sun.max"
        case .agenda: "list.bullet"
        case .multiDay: "rectangle.split.3x1"
        case .multiWeek: "square.grid.3x3"
        }
    }

    /// The legacy people-schedule presentations keep their explicit week/month
    /// period switch. Calendar-style modes own their range and navigation step.
    public var usesSchedulePeriod: Bool {
        self == .timeline || self == .matrix
    }

    public var isCalendarStyle: Bool {
        !usesSchedulePeriod
    }
}

public enum ScheduleDensity: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case compact
    case standard
    case comfortable

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .compact: "紧凑"
        case .standard: "标准"
        case .comfortable: "宽松"
        }
    }
}

public enum ScheduleResizeEdge: Sendable {
    case start
    case end
}

public enum TaskSortOption: String, Codable, CaseIterable, Identifiable, Sendable {
    case manual
    case priority
    case title
    case recentlyUpdated

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .manual: "手动顺序"
        case .priority: "优先级"
        case .title: "标题"
        case .recentlyUpdated: "最近更新"
        }
    }
}

public struct TaskFilter: Codable, Equatable, Sendable {
    public var assigneeIDs: Set<String> = []
    public var statuses: Set<TaskStatus> = []
    public var priorities: Set<TaskPriority> = []
    public var tags: Set<String> = []

    public init() {}

    public var isActive: Bool {
        !assigneeIDs.isEmpty || !statuses.isEmpty || !priorities.isEmpty || !tags.isEmpty
    }

    public mutating func reset() {
        assigneeIDs.removeAll()
        statuses.removeAll()
        priorities.removeAll()
        tags.removeAll()
    }
}

public struct TaskDraft: Identifiable, Equatable {
    public let id = UUID()
    public let projectID: String
    public let taskID: String?
    public let expectedVersion: UInt64
    public var title: String
    public var notes: String
    public var status: TaskStatus
    public var priority: TaskPriority
    public var assigneeIDs: [String]
    public var startDate: Date?
    public var dueDate: Date
    public var plannedDate: Date?
    public var timeBlock: TaskTimeBlock?
    public var reminderMinutesBefore: Int?
    public var repeatRule: TaskRepeatRule?
    public var travelMinutesBefore: Int?
    public var tags: [String]
    public var parentTaskID: String?
    public var dependencyTaskIDs: [String]
    public var position: Int64

    public init(
        projectID: String,
        taskID: String? = nil,
        expectedVersion: UInt64 = 0,
        title: String = "",
        notes: String = "",
        status: TaskStatus = .todo,
        priority: TaskPriority = .medium,
        assigneeIDs: [String],
        startDate: Date? = nil,
        dueDate: Date,
        plannedDate: Date? = nil,
        timeBlock: TaskTimeBlock? = nil,
        reminderMinutesBefore: Int? = nil,
        tags: [String] = [],
        parentTaskID: String? = nil,
        dependencyTaskIDs: [String] = [],
        position: Int64 = 1024,
        repeatRule: TaskRepeatRule? = nil,
        travelMinutesBefore: Int? = nil
    ) {
        self.projectID = projectID
        self.taskID = taskID
        self.expectedVersion = expectedVersion
        self.title = title
        self.notes = notes
        self.status = status
        self.priority = priority
        self.assigneeIDs = assigneeIDs
        self.startDate = startDate
        self.dueDate = dueDate
        self.plannedDate = plannedDate
        self.timeBlock = timeBlock
        self.reminderMinutesBefore = reminderMinutesBefore
        self.repeatRule = repeatRule
        self.travelMinutesBefore = travelMinutesBefore
        self.tags = tags
        self.parentTaskID = parentTaskID
        self.dependencyTaskIDs = dependencyTaskIDs
        self.position = position
    }

    public var isNew: Bool { taskID == nil }
}

public struct PersonColumn: Identifiable, Sendable {
    public let id: String
    public let person: Person?
    public let tasks: [TaskItem]

    public var title: String { person?.name ?? "未分配" }
}

public struct ConflictNotice: Identifiable {
    public let id = UUID()
    public let message: String
    public let currentRevision: UInt64?
    public let currentTaskVersion: UInt64?
}

@MainActor
public final class AppModel: ObservableObject {
    @Published public private(set) var projects: [ProjectSummary] = []
    private(set) var workItemProjectionRevision: UInt64 = 0
    @Published public private(set) var snapshot: ProjectSnapshot? {
        didSet {
            invalidateWorkItemProjection()
            invalidateRuntimeTaskIndex()
            refreshReminderNotifications(requestAuthorization: false)
        }
    }
    @Published public var selectedProjectID: String? {
        didSet {
            if oldValue != selectedProjectID { mobileBoardScope = MobileBoardScope() }
        }
    }
    @Published public var selectedDate = KshiftDate.startOfDay(.now) {
        didSet {
            invalidateRuntimeBoardProjection()
            persistCurrentPreferences()
        }
    }
    // The board and the other destinations share one project session.
    @Published var mobileBoardScope = MobileBoardScope()
    @Published var boardGrouping: BoardGrouping? {
        didSet {
            guard boardGrouping != oldValue else { return }
            mobileBoardScope = MobileBoardScope()
            persistCurrentPreferences()
        }
    }
    var mobileBoardGrouping: BoardGrouping { boardGrouping ?? .priority }
    var desktopBoardGrouping: BoardGrouping { boardGrouping ?? .status }
    @Published public var viewMode: PlannerViewMode = .peopleSchedule {
        didSet { persistCurrentPreferences() }
    }
    @Published public var calendarPresentation: CalendarPresentation = .week {
        didSet { persistCurrentPreferences() }
    }
    @Published public var searchText = "" {
        didSet {
            invalidateRuntimeQueryIndex()
            persistCurrentPreferences()
        }
    }
    @Published public var filter = TaskFilter() {
        didSet {
            invalidateRuntimeQueryIndex()
            persistCurrentPreferences()
        }
    }
    @Published public var sortOption: TaskSortOption = .manual {
        didSet {
            invalidateRuntimeQueryIndex()
            persistCurrentPreferences()
        }
    }
    @Published public var schedulePeriod: SchedulePeriod = .week {
        didSet { persistCurrentPreferences() }
    }
    @Published public var schedulePresentation: PeopleSchedulePresentation = .timeline {
        didSet { persistCurrentPreferences() }
    }
    @Published public var scheduleDensity: ScheduleDensity = .compact {
        didSet { persistCurrentPreferences() }
    }
    @Published public var schedulePeopleColumnWidth: CGFloat = 196 {
        didSet { persistCurrentPreferences() }
    }
    @Published public var scheduleDateColumnWidth: CGFloat = 96 {
        didSet { persistCurrentPreferences() }
    }
    @Published public var scheduleScrollAnchorDayID: String? {
        didSet { persistCurrentPreferences() }
    }
    @Published public var collapsedSchedulePersonIDs: Set<String> = [] {
        didSet { persistCurrentPreferences() }
    }
    @Published public var selectedTaskIDs: Set<String> = [] {
        didSet { persistCurrentPreferences() }
    }
    @Published public var peekTaskID: String? {
        didSet { persistCurrentPreferences() }
    }
    @Published public var viewScrollAnchors: [PlannerViewMode: String] = [:] {
        didSet { persistCurrentPreferences() }
    }
    @Published public var editorDraft: TaskDraft?
    @Published public var detailTaskID: String?
    @Published public var taskPendingDeletion: TaskItem?
    @Published public var conflict: ConflictNotice?
    @Published public var errorMessage: String?
    @Published public private(set) var lastLoadError: KshiftClientError?
    @Published public private(set) var isLoading = false
    @Published public private(set) var hasLoaded = false
    @Published public internal(set) var externalWorkItems: [WorkItem] = [] {
        didSet { invalidateWorkItemProjection() }
    }
    @Published public internal(set) var externalWorkItemHierarchyLinks: [WorkItemHierarchyLink] = [] {
        didSet { invalidateWorkItemProjection() }
    }
    @Published public internal(set) var externalWorkItemLinks: [WorkItemLink] = [] {
        didSet { invalidateWorkItemProjection() }
    }
    @Published public internal(set) var externalGitHubAccess: WorkItemGitHubAccess = .unknown
    @Published public internal(set) var workItemProjectionError: String?

    public let client: any KshiftClientProtocol
    public let workspaceID: String?
    private let tabID: UUID?
    private let platform: any KshiftPlatformCapabilities
    private let userTimeZoneOverride: TimeZone?
    private let fallbackUserTimeZoneToProject: Bool
    private let nowProvider: () -> Date
    private let scheduleFirstWeekday: Int
    private let preferencesStore: PlannerViewPreferencesStore
    private let initialViewMode: PlannerViewMode?
    private let initialCalendarPresentation: CalendarPresentation?
    public let updateController: KshiftUpdateController
    private var hasBootstrapped = false
    private var isApplyingPreferences = false
    private var isWorkspaceAggregateModel = false
    var aggregateProjectLookup: [String: ProjectSummary] = [:]
    private var aggregateRefreshHandler: (@MainActor () async -> Void)?
    var runtimeTaskDataGeneration: UInt64 = 0
    var runtimeTaskDataIndexCache: RuntimeTaskDataIndex?
    var runtimeFilteredTaskIndexCache: RuntimeFilteredTaskIndex?
    var runtimeBoardProjectionCache: RuntimeBoardProjection?
    var runtimeScheduleProjectionCache: RuntimeScheduleProjection?
    var runtimeTaskDataIndexBuildCount = 0
    var runtimeFilteredTaskIndexBuildCount = 0
    var runtimeBoardProjectionBuildCount = 0
    var runtimeScheduleProjectionBuildCount = 0

    public init(
        client: any KshiftClientProtocol,
        platform: any KshiftPlatformCapabilities,
        workspaceID: String? = nil,
        tabID: UUID? = nil,
        userTimeZone: TimeZone? = nil,
        fallbackUserTimeZoneToProject: Bool = false,
        now: @escaping () -> Date = Date.init,
        scheduleFirstWeekday: Int = Calendar.current.firstWeekday,
        initialViewMode: PlannerViewMode? = nil,
        initialCalendarPresentation: CalendarPresentation? = nil,
        preferencesStore: PlannerViewPreferencesStore = PlannerViewPreferencesStore(),
        updateController: KshiftUpdateController? = nil
    ) {
        self.client = client
        self.workspaceID = workspaceID
        self.tabID = tabID
        self.platform = platform
        self.userTimeZoneOverride = userTimeZone
        self.fallbackUserTimeZoneToProject = fallbackUserTimeZoneToProject
        self.nowProvider = now
        self.scheduleFirstWeekday = (1...7).contains(scheduleFirstWeekday) ? scheduleFirstWeekday : 2
        self.initialViewMode = initialViewMode
        self.initialCalendarPresentation = initialCalendarPresentation
        self.preferencesStore = preferencesStore
        self.updateController = updateController ?? KshiftUpdateController(
            service: KshiftUpdateService(
                configuration: KshiftUpdateConfiguration.from(platform: platform.platform),
                fetch: platform.fetchReleaseResource,
                download: { url, progress in
                    try await platform.downloadReleaseResource(url, onProgress: progress)
                }
            ),
            platform: platform,
            allowsAutomaticChecks: false
        )
        self.viewMode = initialViewMode ?? .peopleSchedule
        self.calendarPresentation = initialCalendarPresentation ?? .week
    }

    public var platformCapabilities: any KshiftPlatformCapabilities {
        platform
    }

    /// Personal Workspace work views reuse the concrete project planner
    /// components with one read-only aggregate snapshot spanning accessible
    /// personal projects. All project-scoped writes are blocked in this mode.
    public var isReadOnlyAggregate: Bool {
        isWorkspaceAggregateModel
    }

    /// Missing roles are normal for legacy snapshots. The service remains authoritative.
    var isTaskReadOnly: Bool {
        isReadOnlyAggregate || selectedProject?.role == .viewer
    }

    func applyWorkspaceAggregate(
        workspaceID: String,
        workspaceName: String,
        workspaceColorHex: String,
        projects sourceProjects: [ProjectSummary],
        snapshots: [ProjectSnapshot],
        viewMode: PlannerViewMode,
        isLoading: Bool,
        refreshHandler: (@MainActor () async -> Void)? = nil
    ) {
        let wasAggregate = isWorkspaceAggregateModel
        isWorkspaceAggregateModel = true
        aggregateRefreshHandler = refreshHandler
        aggregateProjectLookup = Dictionary(
            uniqueKeysWithValues: sourceProjects.map { ($0.id, $0) }
        )

        let projectMemberIDs = Set(snapshots.flatMap(\.project.memberIDs))
        var seenPeople = Set<String>()
        let people = snapshots.flatMap(\.people).filter {
            projectMemberIDs.contains($0.id) && seenPeople.insert($0.id).inserted
        }
        var seenMembers = Set<String>()
        let memberIDs = snapshots.flatMap(\.project.memberIDs)
            .filter { seenMembers.insert($0).inserted }
        let aggregateID = "workspace-aggregate:\(workspaceID)"
        let timeZone = sourceProjects.first?.timeZone ?? TimeZone.current.identifier
        let revision = snapshots.reduce(UInt64(0)) { $0 &+ $1.project.revision }
        let aggregateProject = ProjectSummary(
            id: aggregateID,
            name: workspaceName,
            code: "PERSONAL",
            colorHex: workspaceColorHex,
            timeZone: timeZone,
            memberIDs: memberIDs,
            revision: revision,
            workspaceID: workspaceID,
            role: .viewer
        )
        let aggregateSnapshot = ProjectSnapshot(
            project: aggregateProject,
            people: people,
            tasks: snapshots.flatMap(\.tasks),
            audit: []
        )

        externalWorkItems = []
        externalWorkItemHierarchyLinks = []
        externalWorkItemLinks = []
        externalGitHubAccess = .unknown
        workItemProjectionError = nil
        projects = [aggregateProject]
        selectedProjectID = aggregateID
        snapshot = aggregateSnapshot
        if !wasAggregate {
            applyPreferences(for: aggregateID)
        }
        if self.viewMode != viewMode {
            self.viewMode = viewMode
        }
        self.isLoading = isLoading
        hasLoaded = true
    }

    public var tasks: [TaskItem] {
        snapshot?.tasks ?? []
    }

    public var people: [Person] {
        snapshot?.people ?? []
    }

    public var selectedProject: ProjectSummary? {
        guard let selectedProjectID else { return snapshot?.project }
        return projects.first(where: { $0.id == selectedProjectID }) ?? snapshot?.project
    }

    public var projectTimeZone: TimeZone {
        TimeZone(identifier: selectedProject?.timeZone ?? "UTC") ?? .gmt
    }

    // Calendar and people schedule share the user's first weekday. Task
    // dates remain Gregorian and use the project's time zone.
    public var projectCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = projectTimeZone
        calendar.firstWeekday = scheduleFirstWeekday
        return calendar
    }

    var scheduleCalendar: Calendar { projectCalendar }

    public var userTimeZone: TimeZone {
        userTimeZoneOverride
            ?? (fallbackUserTimeZoneToProject ? projectTimeZone : .current)
    }

    public var projectToday: Date {
        KshiftDate.startOfDay(nowProvider(), calendar: projectCalendar)
    }

    public var currentProjectMinuteOfDay: Int {
        let components = projectCalendar.dateComponents([.hour, .minute], from: nowProvider())
        return (components.hour ?? 0) * 60 + (components.minute ?? 0)
    }

    public var calendarDays: [Date] {
        if calendarPresentation == .month {
            return PlannerCalendarLayout.displayedDays(
                for: selectedDate,
                calendar: projectCalendar
            ).map(\.date)
        }
        return PlannerCalendarProjection.days(
            for: calendarPresentation,
            selectedDate: selectedDate,
            calendar: projectCalendar
        )
    }

    public var calendarRangeTitle: String {
        PlannerCalendarProjection.rangeTitle(
            for: calendarPresentation,
            selectedDate: selectedDate,
            timeZone: projectTimeZone,
            calendar: projectCalendar
        )
    }

    public var calendarVisibleTaskCount: Int {
        let calendar = projectCalendar
        let range: ClosedRange<Date>
        if calendarPresentation == .year {
            guard let year = calendar.dateInterval(of: .year, for: selectedDate),
                  let last = calendar.date(byAdding: .day, value: -1, to: year.end)
            else { return 0 }
            range = year.start...calendar.startOfDay(for: last)
        } else {
            let days = calendarDays
            guard let first = days.first, let last = days.last else { return 0 }
            range = first...last
        }
        var ids = Set<String>()
        for task in filteredTasks {
            guard let span = PlannerCalendarProjection.visibleDaySpan(for: task, calendar: calendar),
                  range.overlaps(span)
            else { continue }
            ids.insert(task.id)
        }
        return ids.count
    }

    public func setCalendarPresentation(_ presentation: CalendarPresentation) {
        guard calendarPresentation != presentation else { return }
        calendarPresentation = presentation
    }

    public func openCalendarMonth(_ monthStart: Date) {
        let calendar = projectCalendar
        let start = PlannerCalendarLayout.monthStart(for: monthStart, calendar: calendar)
        guard let lastDay = calendar.range(of: .day, in: .month, for: start)?.last else { return }
        let day = min(calendar.component(.day, from: selectedDate), lastDay)
        selectDate(KshiftDate.addingDays(day - 1, to: start, calendar: calendar))
        setCalendarPresentation(.month)
    }

    public func shiftCalendarRange(_ amount: Int) {
        selectDate(
            PlannerCalendarProjection.shift(
                selectedDate,
                presentation: calendarPresentation,
                by: amount,
                calendar: projectCalendar
            )
        )
    }

    public func selectCalendarToday() {
        selectToday()
    }

    public var selectedDateString: String {
        KshiftDate.isoString(from: selectedDate, calendar: projectCalendar)
    }

    public var filteredTasks: [TaskItem] {
        runtimeFilteredTaskIndex.tasks
    }

    public var selectedDateTasks: [TaskItem] {
        runtimeFilteredTaskIndex.tasksByDueDate[selectedDateString] ?? []
    }

    public var availableTags: [String] {
        PlannerQuery.tagOptions(tasks.flatMap(\.tags))
    }

    public var scheduleRangeStart: Date {
        let calendar = projectCalendar
        switch schedulePresentation {
        case .timeline, .matrix:
            switch schedulePeriod {
            case .week:
                return PeopleScheduleLayout.weekStart(for: selectedDate, calendar: scheduleCalendar)
            case .month:
                let start = calendar.dateInterval(of: .month, for: selectedDate)?.start ?? selectedDate
                return calendar.startOfDay(for: start)
            }
        case .year:
            let start = calendar.dateInterval(of: .year, for: selectedDate)?.start ?? selectedDate
            return calendar.startOfDay(for: start)
        case .month, .agenda:
            let start = calendar.dateInterval(of: .month, for: selectedDate)?.start ?? selectedDate
            return calendar.startOfDay(for: start)
        case .week, .multiWeek:
            return PeopleScheduleLayout.weekStart(for: selectedDate, calendar: scheduleCalendar)
        case .day, .multiDay:
            return calendar.startOfDay(for: selectedDate)
        }
    }

    private func scheduleDayCount(startingAt start: Date, calendar: Calendar) -> Int {
        switch schedulePresentation {
        case .timeline, .matrix:
            switch schedulePeriod {
            case .week: 7
            case .month: calendar.range(of: .day, in: .month, for: start)?.count ?? 30
            }
        case .year:
            calendar.range(of: .day, in: .year, for: start)?.count ?? 365
        case .month, .agenda:
            calendar.range(of: .day, in: .month, for: start)?.count ?? 30
        case .week:
            7
        case .day:
            1
        case .multiDay:
            3
        case .multiWeek:
            28
        }
    }

    public var scheduleRangeEnd: Date {
        let calendar = projectCalendar
        let start = scheduleRangeStart
        let lastOffset = scheduleDayCount(startingAt: start, calendar: calendar) - 1
        return PeopleScheduleLayout.dayStart(start, offsetBy: lastOffset, calendar: calendar) ?? start
    }

    public var scheduleDays: [Date] {
        let calendar = projectCalendar
        let start = scheduleRangeStart
        let count = scheduleDayCount(startingAt: start, calendar: calendar)
        return (0..<count).compactMap { PeopleScheduleLayout.dayStart(start, offsetBy: $0, calendar: calendar) }
    }

    public var scheduleVisibleTaskCount: Int {
        PeopleScheduleLayout.slices(
            for: filteredTasks,
            days: scheduleDays,
            calendar: projectCalendar
        ).count
    }

    public var scheduleRangeTitle: String {
        let start = scheduleRangeStart
        let end = scheduleDays.last ?? scheduleRangeEnd
        switch schedulePresentation {
        case .timeline, .matrix:
            switch schedulePeriod {
            case .week:
                return "\(formattedScheduleDate(start, includeYear: true)) – \(formattedScheduleDate(end))"
            case .month:
                return start.formatted(
                    Date.FormatStyle(timeZone: projectTimeZone).year().month(.wide)
                )
            }
        case .year:
            return "\(projectCalendar.component(.year, from: start))年"
        case .month, .agenda:
            return start.formatted(
                Date.FormatStyle(timeZone: projectTimeZone).year().month(.wide)
            )
        case .week, .multiDay, .multiWeek:
            return "\(formattedScheduleDate(start, includeYear: true)) – \(formattedScheduleDate(end))"
        case .day:
            let weekday = start.formatted(
                Date.FormatStyle(timeZone: projectTimeZone).weekday(.abbreviated)
            )
            return "\(formattedScheduleDate(start, includeYear: true)) \(weekday)"
        }
    }

    public var columns: [PersonColumn] {
        runtimeBoardProjection.columns
    }

    public var completedToday: Int {
        selectedDateTasks.filter { $0.status == .done }.count
    }

    public var blockedToday: Int {
        selectedDateTasks.filter { $0.status == .blocked }.count
    }

    public var selectedTasks: [TaskItem] {
        tasks.filter { selectedTaskIDs.contains($0.id) }
    }

    public var currentActor: Person? {
        people.first(where: { $0.id == client.actorID })
    }

    public func bootstrap(preferredProjectID: String? = nil) async {
        guard !hasBootstrapped else { return }
        hasBootstrapped = true
        await reloadProjects(selectFirst: preferredProjectID == nil, preferredProjectID: preferredProjectID)
    }

    public func reloadProjects(
        selectFirst: Bool = false,
        preferredProjectID: String? = nil
    ) async {
        isLoading = true
        defer { isLoading = false }
        lastLoadError = nil
        do {
            let loadedProjects: [ProjectSummary]
            if let workspaceID {
                loadedProjects = try await client.listWorkspaceProjects(workspaceID: workspaceID)
            } else {
                loadedProjects = try await client.projects()
            }
            projects = loadedProjects
            if let preferredProjectID {
                guard loadedProjects.contains(where: { $0.id == preferredProjectID }) else {
                    throw KshiftClientError.invalidResponse("项目不可访问：\(preferredProjectID)")
                }
                selectedProjectID = preferredProjectID
            } else if selectFirst
                || selectedProjectID == nil
                || !loadedProjects.contains(where: { $0.id == selectedProjectID }) {
                selectedProjectID = loadedProjects.first?.id
            }
            if let selectedProjectID {
                snapshot = try await client.snapshot(projectID: selectedProjectID)
                applyPreferences(for: selectedProjectID)
                await refreshExternalWorkItems(projectID: selectedProjectID)
                hasLoaded = true
            }
        } catch let error as KshiftClientError {
            lastLoadError = error
            errorMessage = error.localizedDescription
        } catch {
            lastLoadError = .transport(error.localizedDescription)
            errorMessage = error.localizedDescription
        }
    }

    public func selectProject(_ projectID: String) async {
        guard projects.contains(where: { $0.id == projectID }) else { return }
        guard projectID != snapshot?.project.id || snapshot == nil else { return }
        persistCurrentPreferences()
        isLoading = true
        externalWorkItems = []
        externalWorkItemHierarchyLinks = []
        externalWorkItemLinks = []
        workItemProjectionError = nil
        defer { isLoading = false }
        do {
            let loadedSnapshot = try await client.snapshot(projectID: projectID)
            selectedProjectID = projectID
            snapshot = loadedSnapshot
            replaceProjectSummary(loadedSnapshot.project)
            isApplyingPreferences = true
            searchText = ""
            filter = TaskFilter()
            sortOption = .manual
            selectedTaskIDs.removeAll()
            peekTaskID = nil
            detailTaskID = nil
            editorDraft = nil
            viewScrollAnchors = [:]
            isApplyingPreferences = false
            applyPreferences(for: projectID)
            await refreshExternalWorkItems(projectID: projectID)
            selectedTasksChanged()
            conflict = nil
            hasLoaded = true
        } catch let error as KshiftClientError {
            lastLoadError = error
            selectedProjectID = snapshot?.project.id ?? selectedProjectID
            errorMessage = error.localizedDescription
        } catch {
            lastLoadError = .transport(error.localizedDescription)
            selectedProjectID = snapshot?.project.id ?? selectedProjectID
            errorMessage = error.localizedDescription
        }
    }

    public var updateService: KshiftUpdateService {
        updateController.service
    }

    public var updateState: KshiftUpdateState {
        updateController.state
    }

    public func checkForUpdates() async {
        await updateController.checkForUpdates()
    }

    public func installAvailableUpdate() async {
        await updateController.installAvailableUpdate()
    }

    public func resetUpdateState() {
        updateController.reset()
    }

    public func refresh() async {
        if let aggregateRefreshHandler {
            await aggregateRefreshHandler()
            return
        }
        _ = await refreshCurrentProject()
    }

    @discardableResult
    private func refreshCurrentProject() async -> Bool {
        guard let projectID = validSelectedProjectID() else {
            await reloadProjects(selectFirst: true)
            return false
        }
        if projectID != selectedProjectID {
            selectedProjectID = projectID
        }
        isLoading = true
        defer { isLoading = false }
        do {
            snapshot = try await client.snapshot(projectID: projectID)
            if let project = snapshot?.project {
                replaceProjectSummary(project)
            }
            await refreshExternalWorkItems(projectID: projectID)
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    public func newTaskDraft(
        assigneeIDs: [String],
        date: Date? = nil,
        timeBlock: TaskTimeBlock? = nil
    ) -> TaskDraft? {
        guard !isTaskReadOnly,
              let projectID = selectedProject?.id
        else { return nil }
        let targetDate = KshiftDate.startOfDay(date ?? selectedDate, calendar: projectCalendar)
        let position = selectedDateTasks
            .filter { task in
                assigneeIDs.isEmpty
                    ? task.assigneeIDs.isEmpty
                    : !Set(task.assigneeIDs).isDisjoint(with: assigneeIDs)
            }
            .map(\.position)
            .max()
            .map { $0 + 1024 } ?? 1024
        return TaskDraft(
            projectID: projectID,
            assigneeIDs: assigneeIDs,
            startDate: targetDate,
            dueDate: targetDate,
            plannedDate: targetDate,
            timeBlock: timeBlock,
            position: position
        )
    }

    public func presentNewTask(
        assigneeIDs: [String],
        date: Date? = nil,
        timeBlock: TaskTimeBlock? = nil
    ) {
        guard !isTaskReadOnly else { return }
        editorDraft = newTaskDraft(
            assigneeIDs: assigneeIDs,
            date: date,
            timeBlock: timeBlock
        )
    }

    public func newCalendarEventDraft(
        assigneeIDs: [String],
        date: Date? = nil,
        forcedAllDay: Bool? = nil
    ) -> TaskDraft? {
        let defaultsToAllDay = forcedAllDay ?? calendarPresentation.newEventDefaultsToAllDay
        let timeBlock = defaultsToAllDay
            ? nil
            : TaskEventSchedulePolicy.defaultTimedBlock(
                containingMinute: currentProjectMinuteOfDay
            )
        return newTaskDraft(
            assigneeIDs: assigneeIDs,
            date: date,
            timeBlock: timeBlock
        )
    }

    public func presentNewCalendarEvent(
        assigneeIDs: [String],
        date: Date? = nil,
        forcedAllDay: Bool? = nil
    ) {
        editorDraft = newCalendarEventDraft(
            assigneeIDs: assigneeIDs,
            date: date,
            forcedAllDay: forcedAllDay
        )
    }

    public func presentNewTaskForCurrentView(assigneeIDs: [String]) {
        if viewMode == .calendar {
            presentNewCalendarEvent(assigneeIDs: assigneeIDs)
        } else {
            presentNewTask(assigneeIDs: assigneeIDs)
        }
    }

    public func newTaskDraftForCurrentView(
        assigneeIDs: [String],
        date: Date? = nil
    ) -> TaskDraft? {
        if viewMode == .calendar {
            return newCalendarEventDraft(assigneeIDs: assigneeIDs, date: date)
        }
        return newTaskDraft(assigneeIDs: assigneeIDs, date: date)
    }

    public func selectDate(_ date: Date) {
        selectedDate = KshiftDate.startOfDay(date, calendar: projectCalendar)
        scheduleScrollAnchorDayID = selectedDateString
    }

    public func selectToday() {
        selectedDate = projectToday
        scheduleScrollAnchorDayID = selectedDateString
    }

    public func addDaysToSelection(_ days: Int) {
        selectDate(KshiftDate.addingDays(days, to: selectedDate, calendar: projectCalendar))
    }

    public func setSchedulePeriod(_ period: SchedulePeriod) {
        guard schedulePeriod != period else { return }
        schedulePeriod = period
        scheduleScrollAnchorDayID = KshiftDate.isoString(
            from: scheduleRangeStart,
            calendar: projectCalendar
        )
    }

    public func moveSchedulePeriod(_ amount: Int) {
        let calendar = projectCalendar
        let component: Calendar.Component
        let value: Int
        switch schedulePresentation {
        case .timeline, .matrix:
            component = schedulePeriod == .week ? .weekOfYear : .month
            value = amount
        case .year:
            component = .year
            value = amount
        case .month, .agenda:
            component = .month
            value = amount
        case .week:
            component = .weekOfYear
            value = amount
        case .day:
            component = .day
            value = amount
        case .multiDay:
            component = .day
            value = amount * 3
        case .multiWeek:
            component = .day
            value = amount * 28
        }
        let nextDate = calendar.date(
            byAdding: component,
            value: value,
            to: selectedDate
        ) ?? selectedDate
        selectedDate = KshiftDate.startOfDay(nextDate, calendar: calendar)
        scheduleScrollAnchorDayID = KshiftDate.isoString(
            from: scheduleRangeStart,
            calendar: calendar
        )
    }

    public func selectScheduleToday() {
        selectToday()
    }

    public func setSchedulePresentation(_ presentation: PeopleSchedulePresentation) {
        guard schedulePresentation != presentation else { return }
        schedulePresentation = presentation
        scheduleScrollAnchorDayID = KshiftDate.isoString(
            from: scheduleRangeStart,
            calendar: projectCalendar
        )
    }

    public func openScheduleDay(_ date: Date) {
        selectDate(date)
        setSchedulePresentation(.day)
    }

    public func openScheduleMonth(_ date: Date) {
        selectDate(date)
        setSchedulePresentation(.month)
    }

    public func setScheduleScrollAnchor(_ date: Date) {
        let value = KshiftDate.isoString(from: date, calendar: projectCalendar)
        guard scheduleScrollAnchorDayID != value else { return }
        scheduleScrollAnchorDayID = value
    }

    public func setScheduleDateColumnWidth(_ width: CGFloat) {
        scheduleDateColumnWidth = min(max(width, 96), 360)
    }

    public func setSchedulePeopleColumnWidth(_ width: CGFloat) {
        schedulePeopleColumnWidth = min(max(width, 168), 320)
    }

    public func toggleSchedulePersonCollapsed(_ personID: String) {
        if collapsedSchedulePersonIDs.contains(personID) {
            collapsedSchedulePersonIDs.remove(personID)
        } else {
            collapsedSchedulePersonIDs.insert(personID)
        }
    }

    public func focusSchedule(on task: TaskItem) {
        let start = KshiftDate.date(
            from: task.scheduleStartDate,
            calendar: projectCalendar
        ) ?? selectedDate
        let end = KshiftDate.date(
            from: task.scheduleEndDate,
            calendar: projectCalendar
        ) ?? start
        if end < scheduleRangeStart || start > scheduleRangeEnd {
            selectDate(start)
        } else {
            setScheduleScrollAnchor(start)
        }
    }

    public func isProjectToday(_ date: Date) -> Bool {
        projectCalendar.isDate(date, inSameDayAs: projectToday)
    }

    public func presentDetails(_ task: TaskItem) {
        detailTaskID = task.id
    }

    public func task(withID id: String?) -> TaskItem? {
        guard let id else { return nil }
        return runtimeTaskDataIndex.tasksByID[id]
    }

    @discardableResult
    public func saveTask(_ draft: TaskDraft) async -> Bool {
        guard !isTaskReadOnly else { return false }
        guard draft.projectID == snapshot?.project.id else {
            errorMessage = "项目已切换，请返回原项目保存这份草稿。"
            return false
        }
        let dueDate = KshiftDate.isoString(from: draft.dueDate, calendar: projectCalendar)
        let startDate = draft.startDate.map {
            KshiftDate.isoString(from: $0, calendar: projectCalendar)
        }
        let plannedDate = KshiftDate.isoString(
            from: draft.plannedDate ?? draft.startDate ?? draft.dueDate,
            calendar: projectCalendar
        )
        let existingTask = task(withID: draft.taskID)
        let clearTimeBlock = draft.timeBlock == nil && existingTask?.timeBlock != nil
        let clearReminder = draft.reminderMinutesBefore == nil && existingTask?.reminderMinutesBefore != nil
        let clearRepeat = draft.repeatRule == nil && existingTask?.repeatRule != nil
        let clearTravel = draft.travelMinutesBefore == nil && existingTask?.travelMinutesBefore != nil
        let command: TaskCommand
        if let taskID = draft.taskID {
            command = .update(
                UpdateTaskCommand(
                    taskID: taskID,
                    expectedTaskVersion: draft.expectedVersion,
                    title: draft.title,
                    notes: draft.notes,
                    status: draft.status,
                    priority: draft.priority,
                    assigneeIDs: draft.assigneeIDs,
                    dueDate: dueDate,
                    position: draft.position,
                    startDate: startDate,
                    plannedDate: plannedDate,
                    tags: draft.tags,
                    parentTaskID: draft.parentTaskID,
                    dependencyTaskIDs: draft.dependencyTaskIDs,
                    timeBlock: draft.timeBlock,
                    clearTimeBlock: clearTimeBlock,
                    reminderMinutesBefore: draft.reminderMinutesBefore,
                    clearReminder: clearReminder,
                    repeatRule: draft.repeatRule,
                    clearRepeat: clearRepeat,
                    travelMinutesBefore: draft.travelMinutesBefore,
                    clearTravel: clearTravel
                )
            )
        } else {
            command = .create(
                CreateTaskCommand(
                    title: draft.title,
                    notes: draft.notes,
                    status: draft.status,
                    priority: draft.priority,
                    assigneeIDs: draft.assigneeIDs,
                    dueDate: dueDate,
                    position: draft.position,
                    startDate: startDate,
                    plannedDate: plannedDate,
                    tags: draft.tags,
                    parentTaskID: draft.parentTaskID,
                    dependencyTaskIDs: draft.dependencyTaskIDs,
                    timeBlock: draft.timeBlock,
                    reminderMinutesBefore: draft.reminderMinutesBefore,
                    repeatRule: draft.repeatRule,
                    travelMinutesBefore: draft.travelMinutesBefore
                )
            )
        }
        guard let response = await send(command, refreshNotifications: false) else { return false }
        if response.ok {
            refreshReminderNotifications(
                requestAuthorization: (draft.reminderMinutesBefore != nil
                    || draft.travelMinutesBefore != nil) && draft.status != .done
            )
        }
        return response.ok
    }

    public func requestDelete(_ task: TaskItem) {
        guard !isTaskReadOnly else { return }
        taskPendingDeletion = task
    }

    public func cancelDelete() {
        taskPendingDeletion = nil
    }

    public func deleteTask(_ task: TaskItem) async -> Bool {
        guard !isTaskReadOnly else { return false }
        guard let response = await send(
            .delete(taskID: task.id, expectedTaskVersion: task.version)
        ) else { return false }
        if response.ok {
            selectedTaskIDs.remove(task.id)
            detailTaskID = nil
            taskPendingDeletion = nil
        }
        return response.ok
    }

    private func refreshReminderNotifications(requestAuthorization: Bool) {
        guard !isReadOnlyAggregate else { return }
        guard NSClassFromString("XCTestCase") == nil else { return }
        guard ProcessInfo.processInfo.environment["KSHIFT_DISABLE_REMINDER_NOTIFICATIONS"] != "1" else { return }
        let tasks = snapshot?.tasks ?? []
        let calendar = projectCalendar
        Swift.Task { @MainActor in
            if requestAuthorization {
                _ = await TaskReminderScheduler.shared.requestAuthorizationIfNeeded()
            }
            await TaskReminderScheduler.shared.sync(tasks: tasks, calendar: calendar)
        }
    }

    public func reassignBoardTask(taskID: String, toAssigneeID assigneeID: String?) async {
        guard let task = task(withID: taskID) else { return }
        _ = await send(
            .reassign(
                TaskVersionRef(taskID: task.id, expectedTaskVersion: task.version),
                assigneeIDs: assigneeID.map { [$0] } ?? []
            )
        )
    }

    public func moveTask(
        taskID: String,
        assigneeIDs: [String],
        date: Date = .now,
        position: Int64
    ) async {
        guard let task = task(withID: taskID) else { return }
        let (start, end) = taskDateRange(task)
        let duration = KshiftDate.daysBetween(
            from: start,
            through: end,
            calendar: projectCalendar
        )
        let nextStart = KshiftDate.startOfDay(date, calendar: projectCalendar)
        let nextEnd = KshiftDate.addingDays(max(duration - 1, 0), to: nextStart, calendar: projectCalendar)
        _ = await send(
            .move(
                MoveTaskCommand(
                    taskID: taskID,
                    expectedTaskVersion: task.version,
                    assigneeIDs: assigneeIDs,
                    dueDate: KshiftDate.isoString(from: nextEnd, calendar: projectCalendar),
                    position: position,
                    startDate: KshiftDate.isoString(from: nextStart, calendar: projectCalendar)
                )
            )
        )
    }

    @discardableResult
    public func clearTimeBlock(taskID: String) async -> Bool {
        guard let task = task(withID: taskID) else { return false }
        let anchor = KshiftDate.date(from: task.timeBlockDate, calendar: projectCalendar)
            ?? selectedDate
        return await updateTaskTimeBlock(
            task,
            targetDate: anchor,
            timeBlock: nil,
            clear: true
        )
    }

    @discardableResult
    public func moveTimeBlock(
        taskID: String,
        toDate: Date,
        startMinute: Int
    ) async -> Bool {
        guard let task = task(withID: taskID),
              let duration = task.timeBlock?.durationMinutes
        else { return false }
        return await updateTaskTimeBlock(
            task,
            targetDate: toDate,
            timeBlock: TaskTimeBlock(
                startMinute: startMinute,
                durationMinutes: duration
            ),
            clear: false
        )
    }

    @discardableResult
    public func resizeTimeBlock(
        taskID: String,
        startMinute: Int,
        durationMinutes: Int
    ) async -> Bool {
        guard let task = task(withID: taskID) else { return false }
        let anchor = KshiftDate.date(from: task.timeBlockDate, calendar: projectCalendar)
            ?? selectedDate
        return await updateTaskTimeBlock(
            task,
            targetDate: anchor,
            timeBlock: TaskTimeBlock(
                startMinute: startMinute,
                durationMinutes: durationMinutes
            ),
            clear: false
        )
    }

    @discardableResult
    public func setTimeBlock(
        taskID: String,
        toDate: Date,
        startMinute: Int,
        durationMinutes: Int
    ) async -> Bool {
        guard let task = task(withID: taskID) else { return false }
        return await updateTaskTimeBlock(
            task,
            targetDate: toDate,
            timeBlock: TaskTimeBlock(
                startMinute: startMinute,
                durationMinutes: durationMinutes
            ),
            clear: false
        )
    }

    public func moveCalendarTask(taskID: String, toDate: Date) async {
        guard let task = task(withID: taskID) else { return }
        if let block = task.timeBlock {
            _ = await moveTimeBlock(
                taskID: taskID,
                toDate: toDate,
                startMinute: block.startMinute
            )
        } else {
            await moveTask(
                taskID: taskID,
                assigneeIDs: task.assigneeIDs,
                date: toDate,
                position: task.position
            )
        }
    }

    private func updateTaskTimeBlock(
        _ task: TaskItem,
        targetDate: Date,
        timeBlock: TaskTimeBlock?,
        clear: Bool
    ) async -> Bool {
        let calendar = projectCalendar
        let currentAnchor = KshiftDate.date(from: task.timeBlockDate, calendar: calendar)
            ?? KshiftDate.startOfDay(selectedDate, calendar: calendar)
        let currentDue = KshiftDate.date(from: task.dueDate, calendar: calendar)
            ?? currentAnchor
        let targetDay = KshiftDate.startOfDay(targetDate, calendar: calendar)
        let delta = calendar.dateComponents(
            [.day],
            from: KshiftDate.startOfDay(currentAnchor, calendar: calendar),
            to: targetDay
        ).day ?? 0
        let nextStart = task.startsOn
            .flatMap { KshiftDate.date(from: $0, calendar: calendar) }
            .map { KshiftDate.addingDays(delta, to: $0, calendar: calendar) }
        let nextDue = KshiftDate.addingDays(delta, to: currentDue, calendar: calendar)
        let command = TaskCommand.update(
            UpdateTaskCommand(
                taskID: task.id,
                expectedTaskVersion: task.version,
                title: task.title,
                notes: task.notes,
                status: task.status,
                priority: task.priority,
                assigneeIDs: task.assigneeIDs,
                dueDate: KshiftDate.isoString(from: nextDue, calendar: calendar),
                position: task.position,
                startDate: nextStart.map {
                    KshiftDate.isoString(from: $0, calendar: calendar)
                },
                plannedDate: KshiftDate.isoString(from: targetDay, calendar: calendar),
                tags: task.tags,
                parentTaskID: task.parentID,
                dependencyTaskIDs: task.dependencyTaskIDs,
                timeBlock: clear ? nil : timeBlock,
                clearTimeBlock: clear
            )
        )
        guard let response = await send(command) else { return false }
        return response.ok
    }

    public func moveScheduleTask(
        taskID: String,
        toAssigneeID assigneeID: String?,
        date: Date
    ) async {
        guard let task = task(withID: taskID) else { return }
        await moveTask(
            taskID: taskID,
            assigneeIDs: assigneeID.map { [$0] } ?? [],
            date: date,
            position: task.position
        )
    }

    public func resizeScheduleTask(
        taskID: String,
        edge: ScheduleResizeEdge,
        date: Date
    ) async {
        guard let task = task(withID: taskID) else { return }
        let (currentStart, currentEnd) = taskDateRange(task)
        let requestedDate = KshiftDate.startOfDay(date, calendar: projectCalendar)
        let nextStart: Date
        let nextEnd: Date
        switch edge {
        case .start:
            nextStart = min(requestedDate, currentEnd)
            nextEnd = currentEnd
        case .end:
            nextStart = currentStart
            nextEnd = max(requestedDate, currentStart)
        }
        _ = await send(
            .move(
                MoveTaskCommand(
                    taskID: taskID,
                    expectedTaskVersion: task.version,
                    assigneeIDs: task.assigneeIDs,
                    dueDate: KshiftDate.isoString(from: nextEnd, calendar: projectCalendar),
                    position: task.position,
                    startDate: KshiftDate.isoString(from: nextStart, calendar: projectCalendar)
                )
            )
        )
    }

    /// A cross-column drop changes only the field represented by the target.
    func moveOnBoard(_ task: TaskItem, to group: BoardGroup) async {
        guard !isTaskReadOnly, task.projectID == snapshot?.project.id,
              !group.contains(task) else { return }
        switch group {
        case .status(let status):
            await setStatus(task, to: status)
        case .priority(let priority):
            // Preserve optional dates verbatim: opening/saving a draft could supply defaults.
            _ = await send(.update(UpdateTaskCommand(
                taskID: task.id,
                expectedTaskVersion: task.version,
                title: task.title,
                notes: task.notes,
                status: task.status,
                priority: priority,
                assigneeIDs: task.assigneeIDs,
                dueDate: task.dueDate,
                position: task.position,
                startDate: task.startsOn,
                plannedDate: task.plannedOn,
                tags: task.tags,
                parentTaskID: task.parentID,
                dependencyTaskIDs: task.dependencyTaskIDs,
                timeBlock: task.timeBlock,
                reminderMinutesBefore: task.reminderMinutesBefore,
                repeatRule: task.repeatRule,
                travelMinutesBefore: task.travelMinutesBefore
            )))
        }
    }

    public func setStatus(_ task: TaskItem, to status: TaskStatus) async {
        guard task.status != status else { return }
        _ = await send(.setStatus(SetTasksStatusCommand(
            items: [TaskVersionRef(taskID: task.id, expectedTaskVersion: task.version)],
            status: status
        )))
    }

    public func toggleDone(_ task: TaskItem) async {
        let nextStatus: TaskStatus = task.status == .done ? .todo : .done
        _ = await send(.setStatus(SetTasksStatusCommand(
            items: [TaskVersionRef(taskID: task.id, expectedTaskVersion: task.version)],
            status: nextStatus
        )))
    }

    public func setStatusForSelection(_ status: TaskStatus) async {
        let items = selectedTasks.map {
            TaskVersionRef(taskID: $0.id, expectedTaskVersion: $0.version)
        }
        guard !items.isEmpty else { return }
        if let response = await send(
            .setStatus(SetTasksStatusCommand(items: items, status: status))
        ), response.ok {
            selectedTaskIDs.removeAll()
            selectedTasksChanged()
        }
    }

    public func toggleSelection(_ taskID: String) {
        if selectedTaskIDs.contains(taskID) {
            selectedTaskIDs.remove(taskID)
        } else {
            selectedTaskIDs.insert(taskID)
        }
        selectedTasksChanged()
    }

    public func clearSelection() {
        selectedTaskIDs.removeAll()
        selectedTasksChanged()
    }

    public func taskCount(on date: Date) -> Int {
        let key = KshiftDate.isoString(from: date, calendar: projectCalendar)
        return runtimeFilteredTaskIndex.tasksByDueDate[key]?.count ?? 0
    }

    public func actorName(for actorID: String) -> String {
        people.first(where: { $0.id == actorID })?.name ?? actorID
    }

    public func dismissConflict() {
        conflict = nil
    }

    public func resolveConflictByRefreshing() async {
        conflict = nil
        await refresh()
    }

    public func clearError() {
        errorMessage = nil
    }

    public func openAccessibilitySettings() async {
        let urlString =
            platform.platform == .macOS
            ? "x-apple.systempreferences:com.apple.Accessibility-Settings.extension"
            : "app-settings:"
        guard let url = URL(string: urlString) else { return }
        _ = await platform.openExternalURL(url)
    }

    private func validSelectedProjectID() -> String? {
        if let selectedProjectID,
           projects.contains(where: { $0.id == selectedProjectID }) {
            return selectedProjectID
        }
        return snapshot?.project.id ?? projects.first?.id
    }

    #if DEBUG
    // Opt-in fixture evidence: compare the GUI command response, not a second client
    // masquerading as the GUI. Never emit tokens, a full snapshot or task notes.
    private func recordLiveWrite(_ command: TaskCommand, postCommand: ProjectSnapshot, requestID: String) {
        let environment = ProcessInfo.processInfo.environment
        guard let title = environment["KSHIFT_E2E_GUI_TASK"],
              let path = environment["KSHIFT_E2E_GUI_RECEIPT"], !path.isEmpty,
              let refreshed = snapshot else { return }
        switch command {
        case let .create(create) where create.title == title:
            break
        case let .setStatus(change) where change.items.count == 1
            && postCommand.tasks.contains(where: { $0.title == title && $0.id == change.items[0].taskID }):
            break
        default:
            return
        }
        func projection(_ state: ProjectSnapshot) -> [String: Any] {
            [
                "project_id": state.project.id,
                "revision": state.project.revision,
                "tasks": state.tasks.filter { $0.title == title }.map { task -> [String: Any] in
                    [
                        "id": task.id,
                        "title": task.title,
                        "starts_on": task.startsOn.map { $0 as Any } ?? NSNull(),
                        "due_on": task.dueDate,
                        "status": task.status.rawValue,
                        "version": task.version,
                    ]
                },
            ]
        }
        let destination = path.hasPrefix("/")
            ? URL(fileURLWithPath: path)
            : FileManager.default.temporaryDirectory.appendingPathComponent(path)
        do {
            let data = try JSONSerialization.data(withJSONObject: [
                "actor_id": client.actorID,
                "command_id": requestID.lowercased(),
                "post_command": projection(postCommand),
                "refreshed": projection(refreshed),
            ], options: [.prettyPrinted, .sortedKeys])
            try data.write(to: destination, options: .atomic)
        } catch {
            print("Live GUI receipt could not be saved: \(error.localizedDescription)")
        }
    }
    #endif

    private func send(
        _ command: TaskCommand,
        refreshNotifications: Bool = true
    ) async -> CommandResponse? {
        guard !isTaskReadOnly else { return nil }
        guard let projectID = snapshot?.project.id, let revision = snapshot?.project.revision else {
            errorMessage = "项目尚未加载。"
            return nil
        }
        do {
            let response = try await client.execute(
                projectID: projectID,
                envelope: CommandEnvelope(
                    expectedRevision: revision,
                    actorID: client.actorID,
                    command: command
                )
            )
            if response.ok, let nextSnapshot = response.snapshot {
                snapshot = nextSnapshot
                replaceProjectSummary(nextSnapshot.project)
                conflict = nil
                platform.perform(.success)
                if await refreshCurrentProject() {
                    #if DEBUG
                    recordLiveWrite(command, postCommand: nextSnapshot, requestID: response.requestID)
                    #endif
                }
                if refreshNotifications {
                    refreshReminderNotifications(requestAuthorization: false)
                }
            } else if let error = response.error {
                if error.code == "version_conflict" || error.code == "revision_conflict" {
                    conflict = ConflictNotice(
                        message: error.message,
                        currentRevision: error.currentRevision,
                        currentTaskVersion: error.currentTaskVersion
                    )
                } else {
                    errorMessage = error.message
                }
            }
            return response
        } catch {
            errorMessage = error.localizedDescription
            return nil
        }
    }

    func editDraft(for task: TaskItem) -> TaskDraft {
        TaskDraft(
            projectID: task.projectID,
            taskID: task.id,
            expectedVersion: task.version,
            title: task.title,
            notes: task.notes,
            status: task.status,
            priority: task.priority,
            assigneeIDs: task.assigneeIDs,
            startDate: task.startsOn.flatMap { KshiftDate.date(from: $0, calendar: projectCalendar) },
            dueDate: KshiftDate.date(from: task.dueDate, calendar: projectCalendar) ?? selectedDate,
            plannedDate: KshiftDate.date(
                from: task.plannedOn ?? task.timeBlockDate,
                calendar: projectCalendar
            ),
            timeBlock: task.timeBlock,
            reminderMinutesBefore: task.reminderMinutesBefore,
            tags: task.tags,
            parentTaskID: task.parentID,
            dependencyTaskIDs: task.dependencyTaskIDs,
            position: task.position,
            repeatRule: task.repeatRule,
            travelMinutesBefore: task.travelMinutesBefore
        )
    }

    private func replaceProjectSummary(_ summary: ProjectSummary) {
        if let index = projects.firstIndex(where: { $0.id == summary.id }) {
            var merged = summary
            if merged.workspaceID == nil {
                merged.workspaceID = projects[index].workspaceID
            }
            if merged.role == nil {
                merged.role = projects[index].role
            }
            projects[index] = merged
        }
    }

    public func assigneeNames(for task: TaskItem) -> String {
        guard !task.assigneeIDs.isEmpty else { return "未分配" }
        return task.assigneeIDs.map(actorName).joined(separator: "、")
    }

    public func displayTimestamp(_ value: String) -> String {
        KshiftTime.formatTimestamp(value, timeZone: userTimeZone)
    }

    private func taskDateRange(_ task: TaskItem) -> (Date, Date) {
        let start = KshiftDate.date(
            from: task.scheduleStartDate,
            calendar: projectCalendar
        ) ?? selectedDate
        let end = KshiftDate.date(
            from: task.scheduleEndDate,
            calendar: projectCalendar
        ) ?? start
        return (min(start, end), max(start, end))
    }

    private func formattedScheduleDate(_ date: Date, includeYear: Bool = false) -> String {
        var style = Date.FormatStyle(timeZone: projectTimeZone).month(.abbreviated).day()
        if includeYear {
            style = style.year()
        }
        return date.formatted(style)
    }

    private func applyPreferences(for projectID: String) {
        isApplyingPreferences = true
        defer { isApplyingPreferences = false }

        let saved = preferencesStore.load(
            projectID: projectID,
            workspaceID: workspaceID,
            tabID: tabID
        )
        let preferences = saved ?? PlannerViewPreferences(
            viewMode: initialViewMode ?? .peopleSchedule,
            calendarPresentation: initialCalendarPresentation ?? .week,
            selectedDate: KshiftDate.isoString(from: projectToday, calendar: projectCalendar),
            schedulePeriod: .week,
            schedulePresentation: .timeline,
            scheduleDensity: .compact,
            schedulePeopleColumnWidth: 196,
            scheduleDateColumnWidth: 96,
            scheduleScrollAnchorDayID: KshiftDate.isoString(
                from: projectToday,
                calendar: projectCalendar
            )
        )

        viewMode = initialViewMode ?? preferences.viewMode
        boardGrouping = preferences.boardGrouping
        calendarPresentation = initialCalendarPresentation ?? preferences.calendarPresentation
        searchText = preferences.searchText
        filter = preferences.filter
        sortOption = preferences.sortOption
        selectedTaskIDs = Set(preferences.selectedTaskIDs.filter { taskID in
            tasks.contains(where: { $0.id == taskID })
        })
        peekTaskID = preferences.peekTaskID.flatMap { taskID in
            tasks.contains(where: { $0.id == taskID }) ? taskID : nil
        }
        viewScrollAnchors = preferences.viewScrollAnchors
        selectedDate = KshiftDate.date(
            from: preferences.selectedDate ?? "",
            calendar: projectCalendar
        ) ?? projectToday
        schedulePeriod = preferences.schedulePeriod
        schedulePresentation = preferences.schedulePresentation
        scheduleDensity = preferences.scheduleDensity
        schedulePeopleColumnWidth = min(max(preferences.schedulePeopleColumnWidth, 168), 320)
        scheduleDateColumnWidth = min(max(preferences.scheduleDateColumnWidth, 96), 360)
        scheduleScrollAnchorDayID = preferences.scheduleScrollAnchorDayID
            ?? KshiftDate.isoString(from: selectedDate, calendar: projectCalendar)
        collapsedSchedulePersonIDs = preferences.collapsedSchedulePersonIDs
    }

    private func persistCurrentPreferences() {
        guard !isApplyingPreferences, let projectID = snapshot?.project.id else { return }
        preferencesStore.save(
            PlannerViewPreferences(
                viewMode: viewMode,
                boardGrouping: boardGrouping,
                calendarPresentation: calendarPresentation,
                searchText: searchText,
                filter: filter,
                sortOption: sortOption,
                selectedTaskIDs: selectedTaskIDs,
                peekTaskID: peekTaskID,
                viewScrollAnchors: viewScrollAnchors,
                selectedDate: KshiftDate.isoString(from: selectedDate, calendar: projectCalendar),
                schedulePeriod: schedulePeriod,
                schedulePresentation: schedulePresentation,
                scheduleDensity: scheduleDensity,
                schedulePeopleColumnWidth: schedulePeopleColumnWidth,
                scheduleDateColumnWidth: scheduleDateColumnWidth,
                scheduleScrollAnchorDayID: scheduleScrollAnchorDayID,
                collapsedSchedulePersonIDs: collapsedSchedulePersonIDs
            ),
            projectID: projectID,
            workspaceID: workspaceID,
            tabID: tabID
        )
    }

    private func selectedTasksChanged() {
        if selectedTaskIDs.isEmpty {
            selectedTaskIDs.removeAll()
        }
    }

    private func invalidateWorkItemProjection() {
        workItemProjectionRevision &+= 1
    }

    private func invalidateRuntimeTaskIndex() {
        runtimeTaskDataGeneration &+= 1
        runtimeTaskDataIndexCache = nil
        invalidateRuntimeQueryIndex()
    }

    private func invalidateRuntimeQueryIndex() {
        runtimeFilteredTaskIndexCache = nil
        runtimeBoardProjectionCache = nil
        runtimeScheduleProjectionCache = nil
    }

    private func invalidateRuntimeBoardProjection() {
        runtimeBoardProjectionCache = nil
    }
}
