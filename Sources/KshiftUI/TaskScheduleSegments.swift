import Foundation
import KshiftCore

/// Shared temporal-segment rules used by day, three-day and week schedule entry points.
enum TaskScheduleSegmentPolicy {
    static let durationStepMinutes = 15
    static let durationRange = 15...1_440
    static let defaultTimeBlock = TaskTimeBlock(startMinute: 9 * 60, durationMinutes: 60)

    static func dayCount(
        startDate: Date?,
        dueDate: Date,
        calendar: Calendar
    ) -> Int {
        let start = startDate ?? dueDate
        return max(
            KshiftDate.daysBetween(
                from: start,
                through: dueDate,
                calendar: calendar
            ),
            1
        )
    }

    static func clampedPlannedDate(
        plannedDate: Date?,
        startDate: Date?,
        dueDate: Date,
        calendar: Calendar
    ) -> Date {
        let lower = KshiftDate.startOfDay(startDate ?? dueDate, calendar: calendar)
        let upper = KshiftDate.startOfDay(dueDate, calendar: calendar)
        let normalized = KshiftDate.startOfDay(plannedDate ?? lower, calendar: calendar)
        guard lower <= upper else { return normalized }
        return min(max(normalized, lower), upper)
    }

    static func restoredTimeBlock(remembered: TaskTimeBlock?) -> TaskTimeBlock {
        remembered ?? defaultTimeBlock
    }

    static func snappedStartMinute(_ value: Int) -> Int {
        min(
            max(((value + durationStepMinutes - 1) / durationStepMinutes) * durationStepMinutes, 0),
            23 * 60 + 45
        )
    }

    static func snappedDuration(_ value: Int) -> Int {
        min(
            max(
                ((value + durationStepMinutes - 1) / durationStepMinutes) * durationStepMinutes,
                durationRange.lowerBound
            ),
            durationRange.upperBound
        )
    }

    static func rangeSummary(for block: TaskTimeBlock) -> String {
        PlannerCalendarTimeLayout.timeRangeLabel(
            startMinute: block.startMinute,
            durationMinutes: block.durationMinutes
        )
    }
}
