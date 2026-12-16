import Foundation
import KshiftCore

public struct PeopleScheduleTaskSlice: Identifiable, Hashable, Sendable {
    public let task: TaskItem
    public let lane: Int
    public let startIndex: Int
    public let endIndex: Int

    public var id: String { "\(task.id)-\(lane)" }
    public var dayCount: Int { endIndex - startIndex + 1 }

    public init(
        task: TaskItem,
        lane: Int,
        startIndex: Int,
        endIndex: Int
    ) {
        self.task = task
        self.lane = lane
        self.startIndex = startIndex
        self.endIndex = endIndex
    }
}

public struct PeopleScheduleWeekBucket: Identifiable, Hashable, Sendable {
    public let start: Date
    public let end: Date
    public let taskCount: Int

    public var id: Date { start }

    public init(start: Date, end: Date, taskCount: Int) {
        self.start = start
        self.end = end
        self.taskCount = taskCount
    }

    public func contains(_ date: Date) -> Bool {
        date >= start && date <= end
    }
}

public enum PeopleScheduleLayout {
    /// First day of the calendar week that contains `date`. Matches how
    /// `AppModel.scheduleRangeStart` computes the week scope.
    public static func weekStart(for date: Date, calendar: Calendar) -> Date {
        let start = calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? date
        return calendar.startOfDay(for: start)
    }

    /// Use the first valid instant on the target civil date. Adding calendar
    /// days preserves the source hour, so normalize again after a midnight gap.
    static func dayStart(_ date: Date, offsetBy days: Int, calendar: Calendar) -> Date? {
        calendar.date(byAdding: .day, value: days, to: date).map { calendar.startOfDay(for: $0) }
    }

    /// Groups tasks into the calendar weeks their schedule range overlaps.
    /// A task that spans several weeks counts once in each of those weeks.
    /// Weeks that contain a date in `alwaysInclude` appear even without
    /// tasks, so the current and selected weeks stay reachable.
    public static func weekBuckets(
        for tasks: [TaskItem],
        alwaysInclude: [Date],
        calendar: Calendar
    ) -> [PeopleScheduleWeekBucket] {
        var counts: [Date: Int] = [:]
        for date in alwaysInclude {
            let week = weekStart(for: date, calendar: calendar)
            if counts[week] == nil {
                counts[week] = 0
            }
        }
        for task in tasks {
            guard let taskStart = KshiftDate.date(from: task.scheduleStartDate, calendar: calendar),
                  let taskEnd = KshiftDate.date(from: task.scheduleEndDate, calendar: calendar)
            else { continue }
            let lastWeek = weekStart(for: max(taskStart, taskEnd), calendar: calendar)
            var week = weekStart(for: min(taskStart, taskEnd), calendar: calendar)
            while week <= lastWeek {
                counts[week, default: 0] += 1
                guard let next = dayStart(week, offsetBy: 7, calendar: calendar), next > week else { break }
                week = next
            }
        }
        return counts
            .map { start, count in
                PeopleScheduleWeekBucket(
                    start: start,
                    end: dayStart(start, offsetBy: 6, calendar: calendar) ?? start,
                    taskCount: count
                )
            }
            .sorted { $0.start < $1.start }
    }
    public static func slices(
        for tasks: [TaskItem],
        days: [Date],
        calendar: Calendar
    ) -> [PeopleScheduleTaskSlice] {
        // Clip against the actual columns, not the number of complete
        // days since the first column's potentially shifted midnight.
        let dayStarts = days.map { calendar.startOfDay(for: $0) }
        guard !dayStarts.isEmpty else { return [] }

        let candidates = tasks.compactMap { task -> Candidate? in
            guard let taskStart = KshiftDate.date(from: task.scheduleStartDate, calendar: calendar),
                  let taskEnd = KshiftDate.date(from: task.scheduleEndDate, calendar: calendar)
            else { return nil }
            let boundedStart = calendar.startOfDay(for: min(taskStart, taskEnd))
            let boundedEnd = calendar.startOfDay(for: max(taskStart, taskEnd))
            guard let startIndex = dayStarts.firstIndex(where: { $0 >= boundedStart }),
                  let endIndex = dayStarts.lastIndex(where: { $0 <= boundedEnd }),
                  startIndex <= endIndex else { return nil }

            return Candidate(task: task, startIndex: startIndex, endIndex: endIndex)
        }
        .sorted(by: candidateSort)

        var laneEnds: [Int] = []
        return candidates.map { candidate in
            let lane: Int
            if let reusable = laneEnds.firstIndex(where: { $0 < candidate.startIndex }) {
                lane = reusable
                laneEnds[reusable] = candidate.endIndex
            } else {
                lane = laneEnds.count
                laneEnds.append(candidate.endIndex)
            }
            return PeopleScheduleTaskSlice(
                task: candidate.task,
                lane: lane,
                startIndex: candidate.startIndex,
                endIndex: candidate.endIndex
            )
        }
    }

    public static func laneCount(for slices: [PeopleScheduleTaskSlice]) -> Int {
        (slices.map(\.lane).max() ?? -1) + 1
    }

    /// Distinct tasks that intersect one matrix column. A task spanning
    /// several days appears once in each intersecting day.
    public static func distinctTasks(
        on dayIndex: Int,
        in slices: [PeopleScheduleTaskSlice]
    ) -> [TaskItem] {
        var seen: Set<String> = []
        return slices.compactMap { slice in
            guard dayIndex >= slice.startIndex, dayIndex <= slice.endIndex else { return nil }
            guard seen.insert(slice.task.id).inserted else { return nil }
            return slice.task
        }
    }

    public static func hiddenSuccessorMarkers(
        in slices: [PeopleScheduleTaskSlice],
        visibleStartIndex: Int,
        visibleEndIndex: Int
    ) -> [Int: PeopleScheduleTaskSlice] {
        let byLane = Dictionary(grouping: slices, by: \.lane)
        var markers: [Int: PeopleScheduleTaskSlice] = [:]
        for (lane, laneSlices) in byLane {
            let hasVisibleTask = laneSlices.contains {
                $0.startIndex <= visibleEndIndex && $0.endIndex >= visibleStartIndex
            }
            guard !hasVisibleTask else { continue }
            if let successor = laneSlices
                .filter({ $0.startIndex > visibleEndIndex })
                .min(by: { $0.startIndex < $1.startIndex })
            {
                markers[lane] = successor
            }
        }
        return markers
    }

    public static func stickyTitleLeading(
        taskStartIndex: Int,
        dateColumnWidth: CGFloat,
        taskWidth: CGFloat,
        horizontalOffset: CGFloat,
        viewportWidth: CGFloat,
        inset: CGFloat = 8
    ) -> CGFloat {
        let taskX = CGFloat(taskStartIndex) * dateColumnWidth
        let visibleLeft = max(taskX, horizontalOffset)
        let visibleRight = min(taskX + taskWidth, horizontalOffset + viewportWidth)
        guard visibleRight > visibleLeft else { return inset }
        return max(inset, visibleLeft - taskX + inset)
    }

    public static func clippedTitleWidth(
        taskWidth: CGFloat,
        leadingInset: CGFloat,
        trailingInset: CGFloat = 8
    ) -> CGFloat {
        max(taskWidth - leadingInset - trailingInset, 0)
    }

    public static func statusSortWeight(_ status: TaskStatus) -> Int {
        switch status {
        case .blocked: 0
        case .inProgress: 1
        case .todo: 2
        case .done: 3
        }
    }

    private struct Candidate {
        let task: TaskItem
        let startIndex: Int
        let endIndex: Int
    }

    private static func candidateSort(_ lhs: Candidate, _ rhs: Candidate) -> Bool {
        if lhs.startIndex != rhs.startIndex {
            return lhs.startIndex < rhs.startIndex
        }
        if lhs.task.priority.sortOrder != rhs.task.priority.sortOrder {
            return lhs.task.priority.sortOrder < rhs.task.priority.sortOrder
        }
        let leftStatus = statusSortWeight(lhs.task.status)
        let rightStatus = statusSortWeight(rhs.task.status)
        if leftStatus != rightStatus {
            return leftStatus < rightStatus
        }
        if lhs.task.position != rhs.task.position {
            return lhs.task.position < rhs.task.position
        }
        return lhs.task.title.localizedStandardCompare(rhs.task.title) == .orderedAscending
    }
}
