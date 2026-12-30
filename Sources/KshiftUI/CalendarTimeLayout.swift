import Foundation
import KshiftCore

enum PlannerTimelineResizeEdge: Equatable {
    case start
    case end
}

struct PlannerTimedSegment: Identifiable, Hashable, Sendable {
    let id: String
    let task: TaskItem
    let date: Date
    let dayKey: String
    let visibleStartMinute: Int
    let visibleEndMinute: Int
    let isContinuation: Bool
    let fullDurationMinutes: Int
}

struct PlannerSegmentLayout: Identifiable, Hashable, Sendable {
    let segment: PlannerTimedSegment
    let lane: Int
    let laneCount: Int

    var id: String { segment.id }
}

struct PlannerCalendarTravelBlock: Identifiable, Hashable, Sendable {
    let id: String
    let task: TaskItem
    let date: Date
    let dayKey: String
    let visibleStartMinute: Int
    let visibleEndMinute: Int
    let configuredDurationMinutes: Int
    let isClipped: Bool
}

enum PlannerCalendarTravelLayout {
    static func block(for segment: PlannerTimedSegment) -> PlannerCalendarTravelBlock? {
        guard !segment.isContinuation,
              let block = segment.task.timeBlock,
              let travelMinutes = segment.task.travelMinutesBefore,
              travelMinutes > 0
        else { return nil }
        let visibleEnd = min(block.startMinute, PlannerCalendarTimeLayout.minutesPerDay)
        let rawStart = block.startMinute - travelMinutes
        let visibleStart = max(rawStart, 0)
        guard visibleEnd > visibleStart else { return nil }
        return PlannerCalendarTravelBlock(
            id: "travel-\(segment.task.id)-\(segment.dayKey)-\(visibleStart)-\(visibleEnd)",
            task: segment.task,
            date: segment.date,
            dayKey: segment.dayKey,
            visibleStartMinute: visibleStart,
            visibleEndMinute: visibleEnd,
            configuredDurationMinutes: travelMinutes,
            isClipped: rawStart < 0
        )
    }

    static func blocks(for segments: [PlannerTimedSegment]) -> [PlannerCalendarTravelBlock] {
        segments.compactMap(block(for:)).sorted { lhs, rhs in
            if lhs.dayKey != rhs.dayKey { return lhs.dayKey < rhs.dayKey }
            if lhs.visibleStartMinute != rhs.visibleStartMinute {
                return lhs.visibleStartMinute < rhs.visibleStartMinute
            }
            return lhs.task.id < rhs.task.id
        }
    }
}

struct PlannerCalendarOccurrence: Identifiable, Hashable, Sendable {
    let id: String
    let task: TaskItem
    let date: Date
    let dayKey: String
    let startMinute: Int?
    let durationMinutes: Int?
    let isContinuation: Bool
    let isTimed: Bool
    let fullDurationMinutes: Int?
}

struct PlannerCalendarTimeListEntry: Identifiable, Hashable, Sendable {
    let id: String
    let task: TaskItem
    let date: Date
    let dayKey: String
    let startMinute: Int?
    let durationMinutes: Int?
    var isAllDay: Bool { startMinute == nil }
}

struct PlannerCalendarTimeListSection: Identifiable, Hashable, Sendable {
    let date: Date
    let dayKey: String
    let entries: [PlannerCalendarTimeListEntry]

    var id: String { dayKey }
}

/// The month grid, year overview and schedule strip all pass consecutive local days.
/// Record just the two boundaries of a span so yearly work stays linear in days + tasks.
enum PlannerCalendarDayMarkers {
    static func counts(for tasks: [TaskItem], days: [Date], calendar: Calendar) -> [Date: Int] {
        guard let first = days.first, let last = days.last else { return [:] }
        let indices = Dictionary(uniqueKeysWithValues: days.enumerated().map { ($0.element, $0.offset) })
        var changes = Array(repeating: 0, count: days.count + 1)
        for task in tasks {
            guard let span = PlannerCalendarProjection.visibleDaySpan(for: task, calendar: calendar),
                  span.overlaps(first...last),
                  let start = indices[max(span.lowerBound, first)],
                  let end = indices[min(span.upperBound, last)] else { continue }
            changes[start] += 1
            changes[end + 1] -= 1
        }
        var total = 0
        var counts: [Date: Int] = [:]
        for (index, day) in days.enumerated() {
            total += changes[index]
            if total > 0 { counts[day] = total }
        }
        return counts
    }
}

enum PlannerCalendarTimeLayout {
    static let minutesPerDay = 1_440
    static let snapSize = 15

    static func snapStartMinute(_ rawMinute: Double) -> Int {
        let snapped = Int((rawMinute / Double(snapSize)).rounded()) * snapSize
        return min(max(snapped, 0), 23 * 60 + 45)
    }

    static func snapBoundaryMinute(_ rawMinute: Double) -> Int {
        let snapped = Int((rawMinute / Double(snapSize)).rounded()) * snapSize
        return min(max(snapped, 0), minutesPerDay)
    }

    static func resizedValues(
        visibleStartMinute: Int,
        fullDurationMinutes: Int,
        edge: PlannerTimelineResizeEdge,
        translationMinutes: Double
    ) -> (startMinute: Int, durationMinutes: Int) {
        let snappedDelta = Int((translationMinutes / Double(snapSize)).rounded()) * snapSize
        let originalEnd = visibleStartMinute + fullDurationMinutes

        switch edge {
        case .start:
            let minimumStart = max(0, originalEnd - 1_440)
            let maximumStart = min(23 * 60 + 45, originalEnd - 15)
            let newStart = min(
                max(visibleStartMinute + snappedDelta, minimumStart),
                maximumStart
            )
            let duration = min(max(originalEnd - newStart, 15), 1_440)
            return (newStart, duration)
        case .end:
            let proposedEnd = Int(
                ((Double(originalEnd) + translationMinutes) / Double(snapSize)).rounded()
            ) * snapSize
            let maximumEnd = min(visibleStartMinute + 1_440, 2_880)
            let newEnd = min(
                max(proposedEnd, visibleStartMinute + 15),
                maximumEnd
            )
            let duration = min(max(newEnd - visibleStartMinute, 15), 1_440)
            return (visibleStartMinute, duration)
        }
    }

    static func timedSegments(
        for tasks: [TaskItem],
        on day: Date,
        calendar: Calendar
    ) -> [PlannerTimedSegment] {
        let targetDay = calendar.startOfDay(for: day)
        let targetKey = dayKey(for: targetDay, calendar: calendar)
        var segments: [PlannerTimedSegment] = []

        for task in tasks {
            guard let block = task.timeBlock,
                  let anchor = KshiftDate.date(from: task.timeBlockDate, calendar: calendar)
            else { continue }
            let anchorDay = calendar.startOfDay(for: anchor)
            let totalEnd = block.startMinute + block.durationMinutes

            if calendar.isDate(anchorDay, inSameDayAs: targetDay) {
                let visibleEnd = min(totalEnd, minutesPerDay)
                guard visibleEnd > block.startMinute else { continue }
                segments.append(
                    PlannerTimedSegment(
                        id: "\(task.id)-\(targetKey)-\(block.startMinute)-\(visibleEnd)",
                        task: task,
                        date: targetDay,
                        dayKey: targetKey,
                        visibleStartMinute: block.startMinute,
                        visibleEndMinute: visibleEnd,
                        isContinuation: false,
                        fullDurationMinutes: block.durationMinutes
                    )
                )
            } else if totalEnd > minutesPerDay,
                      let nextDay = calendar.date(byAdding: .day, value: 1, to: anchorDay),
                      calendar.isDate(nextDay, inSameDayAs: targetDay) {
                let visibleEnd = totalEnd - minutesPerDay
                guard visibleEnd > 0 else { continue }
                segments.append(
                    PlannerTimedSegment(
                        id: "\(task.id)-\(targetKey)-0-\(visibleEnd)-continuation",
                        task: task,
                        date: targetDay,
                        dayKey: targetKey,
                        visibleStartMinute: 0,
                        visibleEndMinute: visibleEnd,
                        isContinuation: true,
                        fullDurationMinutes: block.durationMinutes
                    )
                )
            }
        }

        return segments.sorted { lhs, rhs in
            if lhs.visibleStartMinute != rhs.visibleStartMinute {
                return lhs.visibleStartMinute < rhs.visibleStartMinute
            }
            if lhs.visibleEndMinute != rhs.visibleEndMinute {
                return lhs.visibleEndMinute < rhs.visibleEndMinute
            }
            if lhs.task.position != rhs.task.position {
                return lhs.task.position < rhs.task.position
            }
            return lhs.task.id < rhs.task.id
        }
    }

    static func allDayTasks(
        for tasks: [TaskItem],
        on day: Date,
        calendar: Calendar
    ) -> [TaskItem] {
        let targetDay = calendar.startOfDay(for: day)
        return tasks.filter { task in
            guard task.timeBlock == nil,
                  let range = naturalRange(for: task, calendar: calendar)
            else { return false }
            return targetDay >= range.start && targetDay <= range.end
        }
    }

    static func overlapLayout(
        for segments: [PlannerTimedSegment]
    ) -> [PlannerSegmentLayout] {
        let sorted = segments.sorted { lhs, rhs in
            if lhs.visibleStartMinute != rhs.visibleStartMinute {
                return lhs.visibleStartMinute < rhs.visibleStartMinute
            }
            if lhs.visibleEndMinute != rhs.visibleEndMinute {
                return lhs.visibleEndMinute < rhs.visibleEndMinute
            }
            if lhs.task.position != rhs.task.position {
                return lhs.task.position < rhs.task.position
            }
            return lhs.task.id < rhs.task.id
        }

        var layouts: [PlannerSegmentLayout] = []
        var index = 0
        while index < sorted.count {
            var cluster = [sorted[index]]
            var clusterEnd = sorted[index].visibleEndMinute
            var nextIndex = index + 1
            while nextIndex < sorted.count,
                  sorted[nextIndex].visibleStartMinute < clusterEnd {
                cluster.append(sorted[nextIndex])
                clusterEnd = max(clusterEnd, sorted[nextIndex].visibleEndMinute)
                nextIndex += 1
            }

            var laneEnds: [Int] = []
            var assignments: [(PlannerTimedSegment, Int)] = []
            for segment in cluster {
                if let lane = laneEnds.firstIndex(where: { $0 <= segment.visibleStartMinute }) {
                    laneEnds[lane] = segment.visibleEndMinute
                    assignments.append((segment, lane))
                } else {
                    assignments.append((segment, laneEnds.count))
                    laneEnds.append(segment.visibleEndMinute)
                }
            }
            let laneCount = max(laneEnds.count, 1)
            for (segment, lane) in assignments {
                layouts.append(
                    PlannerSegmentLayout(
                        segment: segment,
                        lane: lane,
                        laneCount: laneCount
                    )
                )
            }
            index = nextIndex
        }
        return layouts
    }

    static func occurrences(
        on day: Date,
        from tasks: [TaskItem],
        calendar: Calendar
    ) -> [PlannerCalendarOccurrence] {
        let targetDay = calendar.startOfDay(for: day)
        let key = dayKey(for: targetDay, calendar: calendar)
        let allDay = allDayTasks(for: tasks, on: targetDay, calendar: calendar).map { task in
            PlannerCalendarOccurrence(
                id: "\(task.id)-\(key)-all-day",
                task: task,
                date: targetDay,
                dayKey: key,
                startMinute: nil,
                durationMinutes: nil,
                isContinuation: false,
                isTimed: false,
                fullDurationMinutes: nil
            )
        }
        let timed = timedSegments(for: tasks, on: targetDay, calendar: calendar).map { segment in
            PlannerCalendarOccurrence(
                id: segment.id,
                task: segment.task,
                date: targetDay,
                dayKey: key,
                startMinute: segment.visibleStartMinute,
                durationMinutes: segment.visibleEndMinute - segment.visibleStartMinute,
                isContinuation: segment.isContinuation,
                isTimed: true,
                fullDurationMinutes: segment.fullDurationMinutes
            )
        }
        return allDay + timed
    }

    static func listSections(
        for tasks: [TaskItem],
        days: [Date],
        calendar: Calendar
    ) -> [PlannerCalendarTimeListSection] {
        let orderedDays = days.map { calendar.startOfDay(for: $0) }
        let allowedKeys = Set(orderedDays.map { dayKey(for: $0, calendar: calendar) })
        var grouped: [String: (date: Date, entries: [PlannerCalendarTimeListEntry])] = [:]

        for task in tasks {
            let anchorString = task.timeBlock == nil
                ? (task.startsOn ?? task.plannedOn ?? task.dueDate)
                : task.timeBlockDate
            guard let anchor = KshiftDate.date(from: anchorString, calendar: calendar) else { continue }
            let anchorDay = calendar.startOfDay(for: anchor)
            let key = dayKey(for: anchorDay, calendar: calendar)
            guard allowedKeys.contains(key) else { continue }

            let entry = PlannerCalendarTimeListEntry(
                id: "\(task.id)-\(key)",
                task: task,
                date: anchorDay,
                dayKey: key,
                startMinute: task.timeBlock?.startMinute,
                durationMinutes: task.timeBlock?.durationMinutes
            )
            var bucket = grouped[key] ?? (date: anchorDay, entries: [])
            bucket.entries.append(entry)
            grouped[key] = bucket
        }

        return orderedDays.compactMap { day in
            let key = dayKey(for: day, calendar: calendar)
            guard var bucket = grouped[key], !bucket.entries.isEmpty else { return nil }
            bucket.entries.sort { lhs, rhs in
                if lhs.isAllDay != rhs.isAllDay { return lhs.isAllDay }
                let lhsStart = lhs.startMinute ?? 0
                let rhsStart = rhs.startMinute ?? 0
                if lhsStart != rhsStart { return lhsStart < rhsStart }
                if lhs.task.position != rhs.task.position {
                    return lhs.task.position < rhs.task.position
                }
                return lhs.task.id < rhs.task.id
            }
            return PlannerCalendarTimeListSection(
                date: day,
                dayKey: key,
                entries: bucket.entries
            )
        }
    }

    static func clockLabel(_ minute: Int) -> String {
        if minute == minutesPerDay { return "24:00" }
        let normalized = max(minute, 0)
        let dayOffset = normalized / minutesPerDay
        let inDay = normalized % minutesPerDay
        let base = String(format: "%02d:%02d", inDay / 60, inDay % 60)
        return dayOffset > 0 ? "次日 \(base)" : base
    }

    static func timeRangeLabel(startMinute: Int, durationMinutes: Int) -> String {
        "\(clockLabel(startMinute))–\(clockLabel(startMinute + durationMinutes))"
    }

    static func travelLabel(for task: TaskItem) -> String? {
        guard let minutes = task.travelMinutesBefore, minutes > 0 else { return nil }
        return durationLabel(minutes: minutes)
    }

    static func durationLabel(minutes: Int) -> String {
        let hours = minutes / 60
        let remainder = minutes % 60
        if hours > 0 && remainder > 0 {
            return "\(hours) 小时 \(remainder) 分钟"
        }
        if hours > 0 {
            return "\(hours) 小时"
        }
        return "\(remainder) 分钟"
    }

    static func compactDurationLabel(minutes: Int) -> String {
        let normalized = max(minutes, 0)
        let hours = normalized / 60
        let remainder = normalized % 60
        if hours > 0 {
            return remainder > 0 ? "\(hours)h\(remainder)m" : "\(hours)h"
        }
        return "\(remainder)m"
    }

    static func dayKey(for date: Date, calendar: Calendar) -> String {
        KshiftDate.isoString(from: date, calendar: calendar)
    }

    static func naturalRange(
        for task: TaskItem,
        calendar: Calendar
    ) -> (start: Date, end: Date)? {
        let startString = task.startsOn ?? task.plannedOn ?? task.dueDate
        guard let start = KshiftDate.date(from: startString, calendar: calendar),
              let end = KshiftDate.date(from: task.scheduleEndDate, calendar: calendar)
        else { return nil }
        return (
            calendar.startOfDay(for: min(start, end)),
            calendar.startOfDay(for: max(start, end))
        )
    }
}

/// Shared surface emphasis for calendar task cards. The plate belongs to the
/// task's priority; status stays on its icon/text. Selected and keyboard-focused
/// cards intentionally jump to at least 2x the resting fill opacity and a wider
/// left priority bar so focus is obvious without adding a system focus ring.
enum PlannerCalendarTaskSurface {
    static func fillOpacity(
        priority: TaskPriority,
        isSelectedOrFocused: Bool,
        isHovering: Bool,
        isDark: Bool,
        reduceTransparency: Bool
    ) -> Double {
        let isNeutral = priority == .low
        if reduceTransparency {
            if isSelectedOrFocused {
                return isNeutral ? 0.26 : 0.40
            }
            if isHovering {
                return isNeutral ? 0.17 : 0.24
            }
            return isNeutral ? 0.11 : 0.16
        }
        if isSelectedOrFocused {
            if isNeutral { return isDark ? 0.30 : 0.20 }
            return isDark ? 0.48 : 0.34
        }
        if isHovering {
            if isNeutral { return isDark ? 0.17 : 0.10 }
            return isDark ? 0.27 : 0.17
        }
        if isNeutral { return isDark ? 0.11 : 0.05 }
        return isDark ? 0.17 : 0.08
    }

    static func timeBlockSpineWidth(isSelectedOrFocused: Bool) -> CGFloat {
        isSelectedOrFocused ? 5 : 3
    }

    static func allDaySpineWidth(isSelectedOrFocused: Bool) -> CGFloat {
        isSelectedOrFocused ? 4 : 2.5
    }
}
