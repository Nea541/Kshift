import KshiftCore
import KshiftPresentation
import SwiftUI

struct WorkTimelineLayout: View {
    @ObservedObject var model: AppModel
    @ObservedObject var session: WorkListSession
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private let labelWidth: CGFloat = 280
    private let dayWidth: CGFloat = 30
    private let rowHeight: CGFloat = 44

    private var rows: [WorkItemRow] { session.presentation.flatRows }

    var body: some View {
        ScrollView([.horizontal, .vertical]) {
            VStack(alignment: .leading, spacing: 0) {
                timelineHeader
                ForEach(rows) { row in
                    timelineRow(row)
                        .id(row.id)
                    Divider()
                }
                if rows.isEmpty {
                    ContentUnavailableView(
                        "没有可排期事项",
                        systemImage: "calendar.badge.exclamationmark",
                        description: Text("调整筛选或补充事项日期。")
                    )
                    .frame(width: labelWidth + chartWidth)
                    .frame(minHeight: 240)
                }
            }
            .scrollTargetLayout()
            .padding(.bottom, 12)
        }
        .modifier(WorkListScrollRestorationModifier(session: session, layout: .timeline))
        .background(.background)
        .accessibilityIdentifier("work-timeline-layout")
    }

    private var timelineHeader: some View {
        HStack(spacing: 0) {
            Text("事项")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: labelWidth, alignment: .leading)
                .padding(.horizontal, 12)
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(0..<dayCount, id: \.self) { offset in
                        Text(dayLabel(offset))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: dayWidth, alignment: .center)
                    }
                }
                if let todayOffset = todayOffset, todayOffset >= 0, todayOffset < dayCount {
                    Rectangle()
                        .fill(Color(hex: "#FF453A"))
                        .frame(width: 1, height: 46)
                        .offset(x: CGFloat(todayOffset) * dayWidth + dayWidth / 2)
                }
            }
            .frame(width: chartWidth, height: 46, alignment: .topLeading)
        }
        .frame(height: 46)
        .background(.bar)
    }

    private func timelineRow(_ row: WorkItemRow) -> some View {
        HStack(spacing: 0) {
            Button {
                session.select(row.id)
            } label: {
                HStack(spacing: 7) {
                    Color.clear.frame(width: CGFloat(row.depth) * 18)
                    Image(systemName: row.item.kind.symbol)
                        .foregroundStyle(row.item.kind.tint)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.item.title)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Text(row.item.source.provider.title)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    Spacer(minLength: 4)
                    if row.hasChildren, horizontalSizeClass != .compact {
                        WorkItemAggregateChips(aggregate: row.aggregate)
                    }
                }
                .frame(width: labelWidth, alignment: .leading)
                .padding(.horizontal, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("work-timeline-item-\(row.id.accessibilityKey)")

            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(0..<dayCount, id: \.self) { _ in
                        Rectangle()
                            .fill(.clear)
                            .frame(width: dayWidth, height: rowHeight)
                            .overlay(alignment: .trailing) {
                                Rectangle().fill(.quaternary.opacity(0.55)).frame(width: 0.5)
                            }
                    }
                }
                if let bar = barGeometry(for: row.item) {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(row.item.status.tint.opacity(row.item.status == .done ? 0.35 : 0.82))
                        .overlay(alignment: .leading) {
                            Text(bar.label)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                                .padding(.horizontal, 6)
                        }
                        .frame(width: bar.width, height: 24)
                        .offset(x: bar.offset, y: 10)
                }
                if let todayOffset, todayOffset >= 0, todayOffset < dayCount {
                    Rectangle()
                        .fill(Color(hex: "#FF453A").opacity(0.55))
                        .frame(width: 1, height: rowHeight)
                        .offset(x: CGFloat(todayOffset) * dayWidth + dayWidth / 2)
                }
            }
            .frame(width: chartWidth, height: rowHeight, alignment: .topLeading)
        }
        .frame(minHeight: rowHeight)
        .background(session.selectedItemID == row.id ? Color.accentColor.opacity(0.08) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture { session.select(row.id) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("work-timeline-row-\(row.id.accessibilityKey)")
    }

    private var allDates: [Date] {
        let timeZone = model.projectTimeZone
        let itemDates = rows.flatMap { row -> [Date] in
            [
                WorkListDate.date(from: row.item.startDate, timeZone: timeZone),
                WorkListDate.date(from: row.item.dueDate, timeZone: timeZone),
            ].compactMap { $0 }
        }
        return itemDates + [model.projectToday]
    }

    private var rangeStart: Date {
        let timeZone = model.projectTimeZone
        let minDate = allDates.min() ?? model.projectToday
        let proposed = WorkListDate.addingDays(-2, to: minDate, timeZone: timeZone)
        let maxStart = WorkListDate.addingDays(-90, to: rangeEndWithoutClamp, timeZone: timeZone)
        return max(proposed, maxStart)
    }

    private var rangeEndWithoutClamp: Date {
        allDates.max() ?? WorkListDate.addingDays(21, to: model.projectToday, timeZone: model.projectTimeZone)
    }

    private var rangeEnd: Date {
        let timeZone = model.projectTimeZone
        let maxDate = rangeEndWithoutClamp
        let proposed = WorkListDate.addingDays(2, to: maxDate, timeZone: timeZone)
        let maxEnd = WorkListDate.addingDays(90, to: rangeStart, timeZone: timeZone)
        return min(proposed, maxEnd)
    }

    private var dayCount: Int {
        max(WorkListDate.daysBetween(rangeStart, and: rangeEnd, timeZone: model.projectTimeZone) + 1, 1)
    }

    private var chartWidth: CGFloat {
        CGFloat(dayCount) * dayWidth
    }

    private var todayOffset: Int? {
        guard let today = WorkListDate.date(from: model.workItemToday, timeZone: model.projectTimeZone) else {
            return nil
        }
        return WorkListDate.daysBetween(rangeStart, and: today, timeZone: model.projectTimeZone)
    }

    private func dayLabel(_ offset: Int) -> String {
        let date = WorkListDate.addingDays(offset, to: rangeStart, timeZone: model.projectTimeZone)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = model.projectTimeZone
        let day = calendar.component(.day, from: date)
        let month = calendar.component(.month, from: date)
        return "\(month)/\(day)"
    }

    private func barGeometry(for item: WorkItem) -> (offset: CGFloat, width: CGFloat, label: String)? {
        let timeZone = model.projectTimeZone
        guard let start = WorkListDate.date(from: item.startDate ?? item.dueDate, timeZone: timeZone),
              let due = WorkListDate.date(from: item.dueDate, timeZone: timeZone)
        else { return nil }
        let startOffset = max(WorkListDate.daysBetween(rangeStart, and: min(start, due), timeZone: timeZone), 0)
        let endOffset = min(WorkListDate.daysBetween(rangeStart, and: max(start, due), timeZone: timeZone), dayCount - 1)
        let width = max(CGFloat(endOffset - startOffset + 1) * dayWidth - 5, 24)
        let label = startOffset == endOffset ? "1d" : "\(endOffset - startOffset + 1)d"
        return (CGFloat(startOffset) * dayWidth + 3, width, label)
    }
}
