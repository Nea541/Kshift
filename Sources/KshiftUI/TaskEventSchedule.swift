import Foundation
import KshiftCore

/// Shared Apple Calendar-style event schedule rules for the task editor and day/week creation.
enum TaskEventSchedulePolicy {
    static let minuteStep = 15
    static let durationRange = 15...1_440
    static let defaultDurationMinutes = 60
    static let startTimeStep = minuteStep
    static let suggestedDurations = Array(stride(from: minuteStep, through: 1_440, by: minuteStep))

    static func snappedMinute(_ value: Int) -> Int {
        let bounded = min(max(value, 0), 23 * 60 + 59)
        let rounded = Int((Double(bounded) / Double(minuteStep)).rounded()) * minuteStep
        return min(max(rounded, 0), 23 * 60 + 45)
    }

    static func defaultTimedBlock(containingMinute: Int) -> TaskTimeBlock {
        TaskTimeBlock(
            startMinute: snappedMinute(containingMinute),
            durationMinutes: defaultDurationMinutes
        )
    }

    static func startTimeOptions(includingMinute currentMinute: Int? = nil) -> [Int] {
        var minutes = Set(stride(from: 0, through: 23 * 60 + 45, by: startTimeStep))
        if let currentMinute, (0..<1_440).contains(currentMinute) {
            minutes.insert(currentMinute)
        }
        return prioritizing(minutes.sorted(), selected: currentMinute)
    }

    static func endDurationOptions(includingMinutes currentDuration: Int? = nil) -> [Int] {
        var durations = Set(suggestedDurations)
        if let currentDuration, durationRange.contains(currentDuration) {
            durations.insert(currentDuration)
        }
        return prioritizing(durations.sorted(), selected: currentDuration)
    }

    private static func prioritizing(_ values: [Int], selected: Int?) -> [Int] {
        guard let selected,
              let index = values.firstIndex(of: selected)
        else { return values }
        return Array(values[index...]) + Array(values[..<index])
    }

    static func minuteOfDay(for date: Date, calendar: Calendar) -> Int {
        let components = calendar.dateComponents([.hour, .minute], from: date)
        return (components.hour ?? 0) * 60 + (components.minute ?? 0)
    }

    static func projectDateLabel(_ date: Date, calendar: Calendar) -> String {
        let components = calendar.dateComponents([.year, .month, .day], from: date)
        return String(
            format: "%04d/%02d/%02d",
            components.year ?? 0,
            components.month ?? 0,
            components.day ?? 0
        )
    }

    static func projectTimeLabel(_ date: Date, calendar: Calendar) -> String {
        let components = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", components.hour ?? 0, components.minute ?? 0)
    }

    static func inclusiveEndDay(
        for end: Date,
        calendar: Calendar
    ) -> Date {
        let components = calendar.dateComponents([.hour, .minute, .second], from: end)
        if components.hour == 0, components.minute == 0, components.second == 0,
           let previous = calendar.date(byAdding: .minute, value: -1, to: end) {
            return calendar.startOfDay(for: previous)
        }
        return calendar.startOfDay(for: end)
    }

    static func dateTime(
        on day: Date,
        minute: Int,
        calendar: Calendar
    ) -> Date {
        var components = calendar.dateComponents([.year, .month, .day], from: day)
        components.hour = minute / 60
        components.minute = minute % 60
        components.second = 0
        return calendar.date(from: components) ?? calendar.startOfDay(for: day)
    }

    static func startDateTime(
        for draft: TaskDraft,
        calendar: Calendar
    ) -> Date {
        if let block = draft.timeBlock {
            let day = draft.plannedDate ?? draft.startDate ?? draft.dueDate
            return dateTime(on: day, minute: block.startMinute, calendar: calendar)
        }
        let day = draft.startDate ?? draft.plannedDate ?? draft.dueDate
        return calendar.startOfDay(for: day)
    }

    static func endDateTime(
        for draft: TaskDraft,
        calendar: Calendar
    ) -> Date {
        if let block = draft.timeBlock {
            let start = startDateTime(for: draft, calendar: calendar)
            return calendar.date(
                byAdding: .minute,
                value: block.durationMinutes,
                to: start
            ) ?? start
        }
        return calendar.startOfDay(for: draft.dueDate)
    }

    static func eventEndDateTime(
        from start: Date,
        durationMinutes: Int,
        calendar: Calendar
    ) -> Date {
        calendar.date(byAdding: .minute, value: durationMinutes, to: start) ?? start
    }

    static func wallClockMinutes(
        from start: Date,
        to end: Date,
        calendar: Calendar
    ) -> Int {
        let startDay = calendar.startOfDay(for: start)
        let endDay = calendar.startOfDay(for: end)
        let dayDelta = calendar.dateComponents([.day], from: startDay, to: endDay).day ?? 0
        let startComponents = calendar.dateComponents([.hour, .minute], from: start)
        let endComponents = calendar.dateComponents([.hour, .minute], from: end)
        let startMinute = (startComponents.hour ?? 0) * 60 + (startComponents.minute ?? 0)
        let endMinute = (endComponents.hour ?? 0) * 60 + (endComponents.minute ?? 0)
        return dayDelta * 1_440 + endMinute - startMinute
    }
}
