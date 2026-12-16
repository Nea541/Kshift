import Foundation
import KshiftCore

/// Immutable task facts for one snapshot generation. Query/filter projections
/// reference this index instead of rebuilding data-level lookups per view body.
struct RuntimeTaskDataIndex: Sendable {
    let generation: UInt64
    let projectID: String
    let projectRevision: UInt64
    let people: [Person]
    let tasks: [TaskItem]
    let tasksByID: [String: TaskItem]

    init(snapshot: ProjectSnapshot?, generation: UInt64) {
        self.generation = generation
        projectID = snapshot?.project.id ?? ""
        projectRevision = snapshot?.project.revision ?? 0
        people = snapshot?.people ?? []
        tasks = snapshot?.tasks ?? []
        tasksByID = Dictionary(
            tasks.map { ($0.id, $0) },
            uniquingKeysWith: { first, _ in first }
        )
    }
}

struct RuntimeTaskQueryKey: Hashable, Sendable {
    let dataGeneration: UInt64
    let searchKey: String
    let assigneeIDs: [String]
    let statuses: [String]
    let priorities: [String]
    let tags: [String]
    let sortOption: String

    init(
        dataGeneration: UInt64,
        searchText: String,
        filter: TaskFilter,
        sortOption: TaskSortOption
    ) {
        self.dataGeneration = dataGeneration
        searchKey = PlannerQuery.searchKey(searchText)
        assigneeIDs = filter.assigneeIDs.sorted()
        statuses = filter.statuses.map(\.rawValue).sorted()
        priorities = filter.priorities.map(\.rawValue).sorted()
        tags = filter.tags.map(PlannerQuery.tagKey).sorted()
        self.sortOption = sortOption.rawValue
    }
}

/// One immutable materialization of a data revision plus query. The sorted
/// task array remains the source of truth; assignee/date dictionaries preserve
/// that same order for O(1) row and day lookups.
struct RuntimeFilteredTaskIndex: Sendable {
    let key: RuntimeTaskQueryKey
    let tasks: [TaskItem]
    let tasksByDueDate: [String: [TaskItem]]
    let tasksByAssignee: [String: [TaskItem]]
    let unassignedTasks: [TaskItem]

    init(
        dataIndex: RuntimeTaskDataIndex,
        searchText: String,
        filter: TaskFilter,
        sortOption: TaskSortOption
    ) {
        let queryKey = RuntimeTaskQueryKey(
            dataGeneration: dataIndex.generation,
            searchText: searchText,
            filter: filter,
            sortOption: sortOption
        )
        let selectedTags = Set(filter.tags.map(PlannerQuery.tagKey))
        let filtered = dataIndex.tasks.filter { task in
            if !queryKey.searchKey.isEmpty {
                let haystack = "\(task.title) \(task.notes) \(task.tags.joined(separator: " "))"
                guard PlannerQuery.matches(haystack, queryKey: queryKey.searchKey) else { return false }
            }
            if !filter.assigneeIDs.isEmpty {
                let matches =
                    task.assigneeIDs.isEmpty
                    ? filter.assigneeIDs.contains("unassigned")
                    : !filter.assigneeIDs.isDisjoint(with: task.assigneeIDs)
                guard matches else { return false }
            }
            if !filter.statuses.isEmpty, !filter.statuses.contains(task.status) {
                return false
            }
            if !filter.priorities.isEmpty, !filter.priorities.contains(task.priority) {
                return false
            }
            if !selectedTags.isEmpty,
                !task.tags.contains(where: { selectedTags.contains(PlannerQuery.tagKey($0)) })
            {
                return false
            }
            return true
        }
        let sorted = RuntimeTaskOrdering.sorted(filtered, by: sortOption)

        var byDate: [String: [TaskItem]] = [:]
        var byAssignee: [String: [TaskItem]] = [:]
        var unassigned: [TaskItem] = []
        byDate.reserveCapacity(min(sorted.count, 64))
        for task in sorted {
            byDate[task.dueDate, default: []].append(task)
            if task.assigneeIDs.isEmpty {
                unassigned.append(task)
            } else {
                for assigneeID in Set(task.assigneeIDs) {
                    byAssignee[assigneeID, default: []].append(task)
                }
            }
        }

        key = queryKey
        tasks = sorted
        tasksByDueDate = byDate
        tasksByAssignee = byAssignee
        unassignedTasks = unassigned
    }
}

/// Immutable Board columns for one filtered query, selected day, and project
/// time zone. The projection groups the selected day once instead of filtering
/// the full day for every person on every SwiftUI body evaluation.
struct RuntimeBoardProjection: Sendable {
    let key: RuntimeBoardProjectionKey
    let columns: [PersonColumn]
}

struct RuntimeBoardProjectionKey: Hashable, Sendable {
    let query: RuntimeTaskQueryKey
    let selectedDateString: String
    let projectTimeZoneIdentifier: String
}

/// UI-ready schedule rows for one data/query/range revision. Day cells are
/// pre-grouped and sorted once, so a matrix body evaluation does not rescan the
/// row's slices for every person × day intersection.
struct RuntimeScheduleRow: Identifiable, Sendable {
    let id: String
    let person: Person?
    let tasks: [TaskItem]
    let slices: [PeopleScheduleTaskSlice]
    let laneCount: Int
    let tasksByDayIndex: [[TaskItem]]

    func tasks(onDayIndex dayIndex: Int) -> [TaskItem] {
        guard tasksByDayIndex.indices.contains(dayIndex) else { return [] }
        return tasksByDayIndex[dayIndex]
    }

    var inProgressCount: Int {
        tasks.count { $0.status == .inProgress }
    }

    var urgentCount: Int {
        tasks.count { $0.priority == .urgent }
    }
}

struct RuntimeScheduleProjection: Sendable {
    let key: RuntimeScheduleProjectionKey
    let rows: [RuntimeScheduleRow]
}

struct RuntimeScheduleProjectionKey: Hashable, Sendable {
    let query: RuntimeTaskQueryKey
    let dayIDs: [String]
}

enum RuntimeTaskOrdering {
    static func sorted(_ tasks: [TaskItem], by option: TaskSortOption) -> [TaskItem] {
        switch option {
        case .manual:
            tasks.sorted(by: manual)
        case .priority:
            tasks.sorted {
                if $0.priority.sortOrder == $1.priority.sortOrder {
                    return manual($0, $1)
                }
                return $0.priority.sortOrder < $1.priority.sortOrder
            }
        case .title:
            PlannerQuery.byTitle(tasks, title: \.title)
        case .recentlyUpdated:
            PlannerQuery.recentlyUpdated(tasks, timestamp: \.updatedAt)
        }
    }

    static func manual(_ lhs: TaskItem, _ rhs: TaskItem) -> Bool {
        if lhs.position == rhs.position {
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
        return lhs.position < rhs.position
    }

    static func matrixCell(_ lhs: TaskItem, _ rhs: TaskItem) -> Bool {
        if lhs.priority.sortOrder != rhs.priority.sortOrder {
            return lhs.priority.sortOrder < rhs.priority.sortOrder
        }
        return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
    }
}

extension AppModel {
    var runtimeTaskDataIndex: RuntimeTaskDataIndex {
        if let runtimeTaskDataIndexCache,
            runtimeTaskDataIndexCache.generation == runtimeTaskDataGeneration,
            runtimeTaskDataIndexCache.projectID == (snapshot?.project.id ?? ""),
            runtimeTaskDataIndexCache.projectRevision == (snapshot?.project.revision ?? 0),
            runtimeTaskDataIndexCache.tasks.count == (snapshot?.tasks.count ?? 0)
        {
            return runtimeTaskDataIndexCache
        }
        let next = RuntimeTaskDataIndex(
            snapshot: snapshot,
            generation: runtimeTaskDataGeneration
        )
        runtimeTaskDataIndexCache = next
        runtimeTaskDataIndexBuildCount &+= 1
        return next
    }

    var runtimeFilteredTaskIndex: RuntimeFilteredTaskIndex {
        let dataIndex = runtimeTaskDataIndex
        let key = RuntimeTaskQueryKey(
            dataGeneration: dataIndex.generation,
            searchText: searchText,
            filter: filter,
            sortOption: sortOption
        )
        if let runtimeFilteredTaskIndexCache, runtimeFilteredTaskIndexCache.key == key {
            return runtimeFilteredTaskIndexCache
        }
        let next = RuntimeFilteredTaskIndex(
            dataIndex: dataIndex,
            searchText: searchText,
            filter: filter,
            sortOption: sortOption
        )
        runtimeFilteredTaskIndexCache = next
        runtimeFilteredTaskIndexBuildCount &+= 1
        return next
    }

    var runtimeBoardProjection: RuntimeBoardProjection {
        let filteredIndex = runtimeFilteredTaskIndex
        let key = RuntimeBoardProjectionKey(
            query: filteredIndex.key,
            selectedDateString: selectedDateString,
            projectTimeZoneIdentifier: projectTimeZone.identifier
        )
        if let runtimeBoardProjectionCache, runtimeBoardProjectionCache.key == key {
            return runtimeBoardProjectionCache
        }

        let people = runtimeTaskDataIndex.people
        var personIndicesByID: [String: [Int]] = [:]
        for (index, person) in people.enumerated() {
            personIndicesByID[person.id, default: []].append(index)
        }

        var tasksByPersonIndex = Array(repeating: [TaskItem](), count: people.count)
        var unassigned: [TaskItem] = []
        for task in filteredIndex.tasksByDueDate[key.selectedDateString] ?? [] {
            if task.assigneeIDs.isEmpty {
                unassigned.append(task)
                continue
            }

            var seenAssigneeIDs: Set<String> = []
            for assigneeID in task.assigneeIDs where seenAssigneeIDs.insert(assigneeID).inserted {
                for index in personIndicesByID[assigneeID] ?? [] {
                    tasksByPersonIndex[index].append(task)
                }
            }
        }

        var columns = people.indices.map { index in
            PersonColumn(
                id: people[index].id,
                person: people[index],
                tasks: tasksByPersonIndex[index].sorted(by: RuntimeTaskOrdering.manual)
            )
        }
        if !unassigned.isEmpty || filter.assigneeIDs.isEmpty {
            columns.append(
                PersonColumn(
                    id: "unassigned",
                    person: nil,
                    tasks: unassigned.sorted(by: RuntimeTaskOrdering.manual)
                )
            )
        }

        let next = RuntimeBoardProjection(key: key, columns: columns)
        runtimeBoardProjectionCache = next
        runtimeBoardProjectionBuildCount &+= 1
        return next
    }

    func runtimeScheduleRows() -> [RuntimeScheduleRow] {
        let filteredIndex = runtimeFilteredTaskIndex
        let days = scheduleDays
        let calendar = projectCalendar
        let key = RuntimeScheduleProjectionKey(
            query: filteredIndex.key,
            dayIDs: days.map { KshiftDate.isoString(from: $0, calendar: calendar) }
        )
        if let runtimeScheduleProjectionCache, runtimeScheduleProjectionCache.key == key {
            return runtimeScheduleProjectionCache.rows
        }

        var rows = runtimeTaskDataIndex.people.map { person in
            makeRuntimeScheduleRow(
                id: person.id,
                person: person,
                tasks: filteredIndex.tasksByAssignee[person.id] ?? [],
                days: days,
                calendar: calendar
            )
        }

        if !filteredIndex.unassignedTasks.isEmpty {
            let unassigned = makeRuntimeScheduleRow(
                id: "unassigned",
                person: nil,
                tasks: filteredIndex.unassignedTasks,
                days: days,
                calendar: calendar
            )
            if !unassigned.slices.isEmpty {
                rows.append(unassigned)
            }
        }

        runtimeScheduleProjectionCache = RuntimeScheduleProjection(key: key, rows: rows)
        runtimeScheduleProjectionBuildCount &+= 1
        return rows
    }

    func resetRuntimeIndexPerformanceCounters() {
        runtimeTaskDataIndexBuildCount = 0
        runtimeFilteredTaskIndexBuildCount = 0
        runtimeScheduleProjectionBuildCount = 0
        runtimeBoardProjectionBuildCount = 0
    }

    private func makeRuntimeScheduleRow(
        id: String,
        person: Person?,
        tasks: [TaskItem],
        days: [Date],
        calendar: Calendar
    ) -> RuntimeScheduleRow {
        let slices = PeopleScheduleLayout.slices(for: tasks, days: days, calendar: calendar)
        var seenTaskIDs: Set<String> = []
        let visibleTasks = slices.compactMap { slice -> TaskItem? in
            guard seenTaskIDs.insert(slice.task.id).inserted else { return nil }
            return slice.task
        }
        var tasksByDay = Array(repeating: [TaskItem](), count: days.count)
        for slice in slices {
            guard tasksByDay.indices.contains(slice.startIndex) else { continue }
            let endIndex = min(slice.endIndex, tasksByDay.count - 1)
            guard slice.startIndex <= endIndex else { continue }
            for dayIndex in slice.startIndex...endIndex {
                tasksByDay[dayIndex].append(slice.task)
            }
        }
        for index in tasksByDay.indices {
            tasksByDay[index].sort(by: RuntimeTaskOrdering.matrixCell)
        }
        return RuntimeScheduleRow(
            id: id,
            person: person,
            tasks: visibleTasks,
            slices: slices,
            laneCount: PeopleScheduleLayout.laneCount(for: slices),
            tasksByDayIndex: tasksByDay
        )
    }
}
