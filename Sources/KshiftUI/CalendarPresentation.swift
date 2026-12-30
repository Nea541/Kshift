import Foundation
import KshiftCore

public enum CalendarPresentation: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case day
    case threeDay = "three_day"
    case week
    case month
    case year
    case list

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .day: "日"
        case .threeDay: "三日"
        case .week: "周"
        case .month: "月"
        case .year: "年"
        case .list: "列表"
        }
    }

    public var symbol: String {
        switch self {
        case .day: "calendar.day.timeline.left"
        case .threeDay: "rectangle.split.3x1"
        case .week: "calendar"
        case .month: "calendar.circle"
        case .year: "square.grid.3x3"
        case .list: "list.bullet"
        }
    }

    public var navigationStep: String {
        switch self {
        case .day: "前一天 / 后一天"
        case .threeDay: "前三天 / 后三天"
        case .week: "上一周 / 下一周"
        case .month: "上个月 / 下个月"
        case .year: "上一年 / 下一年"
        case .list: "前十四天 / 后十四天"
        }
    }

    /// Generic new-event entry points default to all-day for week and coarser views.
    /// Day and three-day grids default to a timed block at the selected/current time.
    public var newEventDefaultsToAllDay: Bool {
        switch self {
        case .day, .threeDay: false
        case .week, .month, .year, .list: true
        }
    }
}

struct PlannerCalendarDayProjection: Identifiable, Hashable, Sendable {
    let date: Date
    let dayKey: String
    let tasks: [TaskItem]

    var id: String { dayKey }
}

public enum PlannerCalendarProjection {
    public static let listDayCount = 14
    static let weekDayCount = 7
    static let threeDayCount = 3

    static func days(
        for presentation: CalendarPresentation,
        selectedDate: Date,
        calendar: Calendar
    ) -> [Date] {
        let selected = calendar.startOfDay(for: selectedDate)
        switch presentation {
        case .day:
            return [selected]
        case .threeDay:
            return (0..<threeDayCount).compactMap {
                calendar.date(byAdding: .day, value: $0, to: selected)
                    .map { calendar.startOfDay(for: $0) }
            }
        case .week:
            return weekDays(containing: selected, calendar: calendar)
        case .month:
            return []
        case .year:
            guard let start = calendar.dateInterval(of: .year, for: selected)?.start,
                  let count = calendar.range(of: .day, in: .year, for: selected)?.count
            else { return [] }
            return (0..<count).compactMap {
                calendar.date(byAdding: .day, value: $0, to: start)
                    .map { calendar.startOfDay(for: $0) }
            }
        case .list:
            return (0..<listDayCount).compactMap {
                calendar.date(byAdding: .day, value: $0, to: selected)
                    .map { calendar.startOfDay(for: $0) }
            }
        }
    }

    static func weekDays(containing date: Date, calendar: Calendar) -> [Date] {
        let day = calendar.startOfDay(for: date)
        let weekday = calendar.component(.weekday, from: day)
        let leading = (weekday - calendar.firstWeekday + 7) % 7
        let start = calendar.date(byAdding: .day, value: -leading, to: day) ?? day
        return (0..<weekDayCount).compactMap {
            calendar.date(byAdding: .day, value: $0, to: start)
                .map { calendar.startOfDay(for: $0) }
        }
    }

    static func shift(
        _ selectedDate: Date,
        presentation: CalendarPresentation,
        by amount: Int,
        calendar: Calendar
    ) -> Date {
        let day = calendar.startOfDay(for: selectedDate)
        switch presentation {
        case .day:
            return calendar.date(byAdding: .day, value: amount, to: day) ?? day
        case .threeDay:
            return calendar.date(byAdding: .day, value: amount * threeDayCount, to: day) ?? day
        case .week:
            return calendar.date(byAdding: .day, value: amount * weekDayCount, to: day) ?? day
        case .month:
            return PlannerCalendarLayout.shiftMonth(from: day, by: amount, calendar: calendar)
        case .year:
            // Calendar arithmetic clamps Feb 29 to Feb 28 in a common year.
            return calendar.date(byAdding: .year, value: amount, to: day) ?? day
        case .list:
            return calendar.date(byAdding: .day, value: amount * listDayCount, to: day) ?? day
        }
    }

    static func rangeTitle(
        for presentation: CalendarPresentation,
        selectedDate: Date,
        timeZone: TimeZone,
        calendar: Calendar
    ) -> String {
        switch presentation {
        case .day:
            return selectedDate.formatted(
                Date.FormatStyle(timeZone: timeZone)
                    .month(.abbreviated)
                    .day()
                    .weekday(.abbreviated)
            )
        case .threeDay, .week, .list:
            let range = days(for: presentation, selectedDate: selectedDate, calendar: calendar)
            guard let start = range.first, let end = range.last else { return "" }
            let sameYear = calendar.component(.year, from: start) == calendar.component(.year, from: end)
            let startStyle = sameYear
                ? Date.FormatStyle(timeZone: timeZone).month(.abbreviated).day()
                : Date.FormatStyle(timeZone: timeZone).year().month(.abbreviated).day()
            let endStyle = Date.FormatStyle(timeZone: timeZone).year().month(.abbreviated).day()
            return "\(start.formatted(startStyle)) – \(end.formatted(endStyle))"
        case .month:
            return PlannerCalendarLayout.monthStart(for: selectedDate, calendar: calendar)
                .formatted(Date.FormatStyle(timeZone: timeZone).year().month(.wide))
        case .year:
            return "\(calendar.component(.year, from: selectedDate))年"
        }
    }

    /// Timed tasks occupy their planned block only. A block ending exactly
    /// at midnight has no occurrence on the following day.
    static func visibleDaySpan(for task: TaskItem, calendar: Calendar) -> ClosedRange<Date>? {
        guard let block = task.timeBlock else {
            guard let span = PlannerCalendarTimeLayout.naturalRange(for: task, calendar: calendar)
            else { return nil }
            return span.start...span.end
        }
        guard let anchor = KshiftDate.date(from: task.timeBlockDate, calendar: calendar),
              block.durationMinutes > 0, block.startMinute < PlannerCalendarTimeLayout.minutesPerDay
        else { return nil }
        let start = calendar.startOfDay(for: anchor)
        guard block.endMinute > PlannerCalendarTimeLayout.minutesPerDay,
              let next = calendar.date(byAdding: .day, value: 1, to: start)
        else { return start...start }
        return start...calendar.startOfDay(for: next)
    }

    static func dayProjections(
        for tasks: [TaskItem],
        days: [Date],
        calendar: Calendar
    ) -> [PlannerCalendarDayProjection] {
        days.map { day in
            PlannerCalendarDayProjection(
                date: day,
                dayKey: KshiftDate.isoString(from: day, calendar: calendar),
                tasks: PlannerCalendarLayout.tasks(on: day, from: tasks, calendar: calendar)
            )
        }
    }

    static func listSections(
        for tasks: [TaskItem],
        days: [Date],
        calendar: Calendar
    ) -> [PlannerCalendarDayProjection] {
        dayProjections(for: tasks, days: days, calendar: calendar)
            .filter { !$0.tasks.isEmpty }
    }

    static func taskSpanLabel(for task: TaskItem, calendar: Calendar) -> String? {
        guard let start = KshiftDate.date(from: task.scheduleStartDate, calendar: calendar),
              let end = KshiftDate.date(from: task.scheduleEndDate, calendar: calendar)
        else { return nil }
        let first = calendar.startOfDay(for: min(start, end))
        let last = calendar.startOfDay(for: max(start, end))
        guard !calendar.isDate(first, inSameDayAs: last) else { return nil }
        let style = Date.FormatStyle(timeZone: calendar.timeZone).month(.abbreviated).day()
        return "\(first.formatted(style)) – \(last.formatted(style))"
    }
}

enum PlannerCalendarMetrics {
    static func minimumColumnWidth(
        for presentation: CalendarPresentation,
        accessibility: Bool,
        compact: Bool = false
    ) -> CGFloat {
        switch presentation {
        case .day:
            if compact { return accessibility ? 440 : 0 }
            return accessibility ? 440 : 360
        case .threeDay:
            if compact { return accessibility ? 3 * 160 + 60 : 0 }
            return accessibility ? 960 : 3 * 224
        case .week:
            if compact { return accessibility ? 7 * 132 + 60 : 7 * 96 + 50 }
            return accessibility ? 7 * 132 : 7 * 128
        case .month, .year, .list:
            return accessibility ? 760 : 700
        }
    }

    static func monthCellHeight(
        presentation: CalendarPresentation,
        accessibility: Bool
    ) -> CGFloat {
        accessibility ? 148 : 104
    }
}
