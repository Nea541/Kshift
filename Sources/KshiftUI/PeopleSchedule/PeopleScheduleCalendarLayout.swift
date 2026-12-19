import Foundation
import KshiftCore

public struct PeopleScheduleCalendarDay: Identifiable, Hashable, Sendable {
    public let date: Date
    public let belongsToDisplayedMonth: Bool

    public var id: Date { date }

    public init(date: Date, belongsToDisplayedMonth: Bool) {
        self.date = date
        self.belongsToDisplayedMonth = belongsToDisplayedMonth
    }
}

public struct PeopleScheduleAgendaSection: Identifiable, Hashable, Sendable {
    public let date: Date
    public let tasks: [TaskItem]

    public var id: Date { date }

    public init(date: Date, tasks: [TaskItem]) {
        self.date = date
        self.tasks = tasks
    }
}

public enum PeopleScheduleCalendarLayout {
    public static let monthRowCount = 6
    public static let multiWeekCount = 4

    public static func monthStart(for date: Date, calendar: Calendar) -> Date {
        let start = calendar.dateInterval(of: .month, for: date)?.start ?? date
        return calendar.startOfDay(for: start)
    }

    public static func monthGridDays(
        for date: Date,
        calendar: Calendar
    ) -> [PeopleScheduleCalendarDay] {
        let start = monthStart(for: date, calendar: calendar)
        let weekday = calendar.component(.weekday, from: start)
        let leadingCount = (weekday - calendar.firstWeekday + 7) % 7
        let gridStart = calendar.date(byAdding: .day, value: -leadingCount, to: start) ?? start
        let displayedMonth = calendar.component(.month, from: start)
        let displayedYear = calendar.component(.year, from: start)

        return (0..<(monthRowCount * 7)).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: gridStart) else {
                return nil
            }
            let dayStart = calendar.startOfDay(for: day)
            let belongs = calendar.component(.month, from: dayStart) == displayedMonth
                && calendar.component(.year, from: dayStart) == displayedYear
            return PeopleScheduleCalendarDay(
                date: dayStart,
                belongsToDisplayedMonth: belongs
            )
        }
    }

    public static func monthStarts(
        inYearContaining date: Date,
        calendar: Calendar
    ) -> [Date] {
        guard let yearStart = calendar.dateInterval(of: .year, for: date)?.start else {
            return []
        }
        let start = calendar.startOfDay(for: yearStart)
        return (0..<12).compactMap { monthOffset in
            calendar.date(byAdding: .month, value: monthOffset, to: start)
                .map { calendar.startOfDay(for: $0) }
        }
    }

    public static func multiWeekDays(
        startingAt date: Date,
        calendar: Calendar
    ) -> [Date] {
        let start = PeopleScheduleLayout.weekStart(for: date, calendar: calendar)
        return (0..<(multiWeekCount * 7)).compactMap {
            calendar.date(byAdding: .day, value: $0, to: start)
                .map { calendar.startOfDay(for: $0) }
        }
    }

    /// Projects every task onto every covered natural day. A task spanning
    /// several days appears once in each day bucket. The caller's order is
    /// preserved so calendar views honor the shared `sortOption` projection.
    public static func tasksByDay(
        for tasks: [TaskItem],
        days: [Date],
        calendar: Calendar
    ) -> [[TaskItem]] {
        let dayStarts = days.map { calendar.startOfDay(for: $0) }
        guard !dayStarts.isEmpty else { return [] }
        var buckets = Array(repeating: [TaskItem](), count: dayStarts.count)

        for task in tasks {
            guard let taskStart = KshiftDate.date(from: task.scheduleStartDate, calendar: calendar),
                  let taskEnd = KshiftDate.date(from: task.scheduleEndDate, calendar: calendar)
            else { continue }
            let boundedStart = calendar.startOfDay(for: min(taskStart, taskEnd))
            let boundedEnd = calendar.startOfDay(for: max(taskStart, taskEnd))
            guard let startIndex = dayStarts.firstIndex(where: { $0 >= boundedStart }),
                  let endIndex = dayStarts.lastIndex(where: { $0 <= boundedEnd }),
                  startIndex <= endIndex
            else { continue }
            for dayIndex in startIndex...endIndex {
                buckets[dayIndex].append(task)
            }
        }
        return buckets
    }

    public static func agendaSections(
        for tasks: [TaskItem],
        days: [Date],
        calendar: Calendar
    ) -> [PeopleScheduleAgendaSection] {
        let buckets = tasksByDay(for: tasks, days: days, calendar: calendar)
        return zip(days, buckets).compactMap { date, dayTasks in
            guard !dayTasks.isEmpty else { return nil }
            return PeopleScheduleAgendaSection(
                date: calendar.startOfDay(for: date),
                tasks: dayTasks
            )
        }
    }

    public static func dayIdentifier(
        for date: Date,
        calendar: Calendar
    ) -> String {
        KshiftDate.isoString(from: date, calendar: calendar)
    }
}
