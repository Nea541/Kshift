import Foundation
import KshiftPresentation

struct WorkTimelineBarGeometry: Equatable, Sendable {
    let offset: CGFloat
    let width: CGFloat
    let label: String
}

struct WorkTimelineRowLayout: Identifiable, Sendable {
    let row: WorkItemRow
    let bar: WorkTimelineBarGeometry?

    var id: WorkItemID { row.id }
}

/// Immutable timeline geometry derived from one Work List presentation.
///
/// This owns only app-side date parsing, range calculation, labels, and bar
/// geometry. SwiftUI layout, accessibility-tree construction, and rendering
/// remain outside this projection.
struct WorkTimelineProjection: Sendable {
    let rows: [WorkTimelineRowLayout]
    let rangeStart: Date
    let rangeEnd: Date
    let dayCount: Int
    let dayWidth: CGFloat
    let chartWidth: CGFloat
    let dayLabels: [String]
    let todayOffset: Int?

    init(
        rows: [WorkItemRow],
        timeZone: TimeZone,
        projectToday: Date,
        workItemToday: String,
        dayWidth: CGFloat = 30
    ) {
        let itemDates = rows.flatMap { row -> [Date] in
            [
                WorkListDate.date(from: row.item.startDate, timeZone: timeZone),
                WorkListDate.date(from: row.item.dueDate, timeZone: timeZone),
            ].compactMap { $0 }
        }
        let allDates = itemDates + [projectToday]
        let rangeEndWithoutClamp = allDates.max() ?? WorkListDate.addingDays(
            21,
            to: projectToday,
            timeZone: timeZone
        )
        let minDate = allDates.min() ?? projectToday
        let proposedStart = WorkListDate.addingDays(-2, to: minDate, timeZone: timeZone)
        let maxStart = WorkListDate.addingDays(
            -90,
            to: rangeEndWithoutClamp,
            timeZone: timeZone
        )
        let rangeStart = max(proposedStart, maxStart)
        let proposedEnd = WorkListDate.addingDays(
            2,
            to: rangeEndWithoutClamp,
            timeZone: timeZone
        )
        let maxEnd = WorkListDate.addingDays(90, to: rangeStart, timeZone: timeZone)
        let rangeEnd = min(proposedEnd, maxEnd)
        let dayCount = max(
            WorkListDate.daysBetween(rangeStart, and: rangeEnd, timeZone: timeZone) + 1,
            1
        )

        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let dayLabels = (0..<dayCount).map { offset in
            let date = WorkListDate.addingDays(offset, to: rangeStart, timeZone: timeZone)
            let day = calendar.component(.day, from: date)
            let month = calendar.component(.month, from: date)
            return "\(month)/\(day)"
        }
        let todayOffset = WorkListDate.date(from: workItemToday, timeZone: timeZone).map {
            WorkListDate.daysBetween(rangeStart, and: $0, timeZone: timeZone)
        }

        self.rows = rows.map { row in
            WorkTimelineRowLayout(
                row: row,
                bar: Self.barGeometry(
                    for: row.item,
                    rangeStart: rangeStart,
                    dayCount: dayCount,
                    dayWidth: dayWidth,
                    timeZone: timeZone
                )
            )
        }
        self.rangeStart = rangeStart
        self.rangeEnd = rangeEnd
        self.dayCount = dayCount
        self.dayWidth = dayWidth
        self.chartWidth = CGFloat(dayCount) * dayWidth
        self.dayLabels = dayLabels
        self.todayOffset = todayOffset
    }

    private static func barGeometry(
        for item: WorkItem,
        rangeStart: Date,
        dayCount: Int,
        dayWidth: CGFloat,
        timeZone: TimeZone
    ) -> WorkTimelineBarGeometry? {
        guard let start = WorkListDate.date(
            from: item.startDate ?? item.dueDate,
            timeZone: timeZone
        ), let due = WorkListDate.date(from: item.dueDate, timeZone: timeZone) else {
            return nil
        }
        let startOffset = max(
            WorkListDate.daysBetween(rangeStart, and: min(start, due), timeZone: timeZone),
            0
        )
        let endOffset = min(
            WorkListDate.daysBetween(rangeStart, and: max(start, due), timeZone: timeZone),
            dayCount - 1
        )
        let width = max(CGFloat(endOffset - startOffset + 1) * dayWidth - 5, 24)
        let label = startOffset == endOffset ? "1d" : "\(endOffset - startOffset + 1)d"
        return WorkTimelineBarGeometry(
            offset: CGFloat(startOffset) * dayWidth + 3,
            width: width,
            label: label
        )
    }
}
