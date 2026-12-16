import KshiftCore
import KshiftPresentation
import SwiftUI

struct WorkTimelineLayout: View {
    @ObservedObject var model: AppModel
    @ObservedObject var session: WorkListSession
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private let labelWidth: CGFloat = 280
    private let rowHeight: CGFloat = 44

    var body: some View {
        let projection = session.timelineProjection
        ScrollView([.horizontal, .vertical]) {
            VStack(alignment: .leading, spacing: 0) {
                timelineHeader(projection)
                ForEach(projection.rows) { rowLayout in
                    timelineRow(rowLayout, projection: projection)
                        .id(rowLayout.id)
                    Divider()
                }
                if projection.rows.isEmpty {
                    ContentUnavailableView(
                        "没有可排期事项",
                        systemImage: "calendar.badge.exclamationmark",
                        description: Text("调整筛选或补充事项日期。")
                    )
                    .frame(width: labelWidth + projection.chartWidth)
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

    private func timelineHeader(_ projection: WorkTimelineProjection) -> some View {
        HStack(spacing: 0) {
            Text("事项")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: labelWidth, alignment: .leading)
                .padding(.horizontal, 12)
            ZStack(alignment: .topLeading) {
                HStack(spacing: 0) {
                    ForEach(Array(projection.dayLabels.enumerated()), id: \.offset) { _, label in
                        Text(label)
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: projection.dayWidth, alignment: .center)
                    }
                }
                if let todayOffset = projection.todayOffset,
                   todayOffset >= 0,
                   todayOffset < projection.dayCount {
                    Rectangle()
                        .fill(Color(hex: "#FF453A"))
                        .frame(width: 1, height: 46)
                        .offset(
                            x: CGFloat(todayOffset) * projection.dayWidth
                                + projection.dayWidth / 2
                        )
                }
            }
            .frame(width: projection.chartWidth, height: 46, alignment: .topLeading)
        }
        .frame(height: 46)
        .background(.bar)
    }

    private func timelineRow(
        _ rowLayout: WorkTimelineRowLayout,
        projection: WorkTimelineProjection
    ) -> some View {
        let row = rowLayout.row
        return HStack(spacing: 0) {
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
                    ForEach(0..<projection.dayCount, id: \.self) { _ in
                        Rectangle()
                            .fill(.clear)
                            .frame(width: projection.dayWidth, height: rowHeight)
                            .overlay(alignment: .trailing) {
                                Rectangle().fill(.quaternary.opacity(0.55)).frame(width: 0.5)
                            }
                    }
                }
                if let bar = rowLayout.bar {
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
                if let todayOffset = projection.todayOffset,
                   todayOffset >= 0,
                   todayOffset < projection.dayCount {
                    Rectangle()
                        .fill(Color(hex: "#FF453A").opacity(0.55))
                        .frame(width: 1, height: rowHeight)
                        .offset(
                            x: CGFloat(todayOffset) * projection.dayWidth
                                + projection.dayWidth / 2
                        )
                }
            }
            .frame(width: projection.chartWidth, height: rowHeight, alignment: .topLeading)
        }
        .frame(minHeight: rowHeight)
        .background(session.selectedItemID == row.id ? Color.accentColor.opacity(0.08) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture { session.select(row.id) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("work-timeline-row-\(row.id.accessibilityKey)")
    }
}
