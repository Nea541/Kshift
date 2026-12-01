import KshiftCore
import KshiftPresentation
import SwiftUI

struct WorkBoardLayout: View {
    @ObservedObject var model: AppModel
    @ObservedObject var session: WorkListSession
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var visibleStatus: WorkItemStatus?

    private var columnWidth: CGFloat {
        horizontalSizeClass == .compact ? 286 : 304
    }

    var body: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(WorkItemStatus.allCases) { status in
                    WorkBoardColumn(
                        model: model,
                        session: session,
                        status: status,
                        rows: rows(for: status),
                        width: columnWidth
                    )
                    .id(status)
                }
                Color.clear.frame(width: 1).accessibilityHidden(true)
            }
            .scrollTargetLayout()
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .scrollPosition(id: $visibleStatus, anchor: .center)
        .task(id: session.restorationRevision) {
            visibleStatus = session.boardVisibleStatus
                ?? session.selectedItem?.status
                ?? WorkItemStatus.allCases.first
        }
        .onChange(of: visibleStatus) { _, status in
            guard let status else { return }
            session.recordBoardVisibleStatus(status)
        }
        .scrollIndicators(.visible)
        .accessibilityIdentifier("work-board-layout")
    }

    private func rows(for status: WorkItemStatus) -> [WorkItemRow] {
        session.boardPresentation.groups
            .first(where: { $0.key == status.rawValue })?
            .rows ?? []
    }
}

private struct WorkBoardColumn: View {
    @ObservedObject var model: AppModel
    @ObservedObject var session: WorkListSession
    let status: WorkItemStatus
    let rows: [WorkItemRow]
    let width: CGFloat

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.kshiftForceReduceTransparency) private var forceReduceTransparency

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: status.symbol)
                    .foregroundStyle(status.tint)
                Text(status.title)
                    .font(.headline)
                Spacer()
                Text("\(rows.count)")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(.quaternary.opacity(0.5), in: Capsule())
            }

            ScrollView(.vertical) {
                LazyVStack(spacing: 10) {
                    ForEach(rows) { row in
                        WorkBoardCard(model: model, session: session, row: row)
                            .id(row.id)
                    }
                    if rows.isEmpty {
                        Text("此状态暂无事项")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 30)
                    }
                }
                .scrollTargetLayout()
            }
            .modifier(WorkBoardColumnRestorationModifier(session: session, status: status))
            .scrollIndicators(.hidden)
        }
        .padding(12)
        .frame(width: width)
        .frame(maxHeight: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(reduceTransparency || forceReduceTransparency ? AnyShapeStyle(.background) : AnyShapeStyle(.thinMaterial))
        )
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(status.title)，\(rows.count) 项")
    }
}

private struct WorkBoardCard: View {
    @ObservedObject var model: AppModel
    @ObservedObject var session: WorkListSession
    let row: WorkItemRow

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: row.item.kind.symbol)
                    .foregroundStyle(row.item.kind.tint)
                Text(row.item.title)
                    .font(.body.weight(.semibold))
                    .lineLimit(2)
                Spacer(minLength: 4)
                if row.hasChildren {
                    Image(systemName: row.isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                }
            }

            WorkItemAggregateChips(aggregate: row.aggregate)

            HStack(spacing: 6) {
                WorkItemPriorityBadge(priority: row.item.priority)
                WorkItemSourceBadge(item: row.item)
                Spacer(minLength: 2)
                WorkItemFreshnessBadge(source: row.item.source)
            }

            HStack(spacing: 8) {
                WorkItemOwnerStack(model: model, item: row.item, compact: true)
                Spacer(minLength: 4)
                if let due = row.item.dueDate {
                    Text(due)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(isOverdue ? Color(hex: "#FF453A") : .secondary)
                }
            }
        }
        .padding(11)
        .background(
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .fill(
                    session.selectedItemID == row.id
                        ? AnyShapeStyle(Color.accentColor.opacity(0.13))
                        : AnyShapeStyle(.background)
                )
        )
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .stroke(session.selectedItemID == row.id ? Color.accentColor.opacity(0.45) : .clear, lineWidth: 1)
        }
        .contentShape(Rectangle())
        .onTapGesture {
            session.select(row.id)
            if row.hasChildren {
                session.toggleExpanded(row.id)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("work-board-card-\(row.id.accessibilityKey)")
        .accessibilityLabel(cardAccessibilityLabel)
    }

    private var isOverdue: Bool {
        guard row.item.status != .done, let due = row.item.dueDate else { return false }
        return due < model.workItemToday
    }

    private var cardAccessibilityLabel: String {
        var parts = [
            row.item.title,
            row.item.status.title,
            row.item.source.provider.title,
            row.item.kind.title,
        ]
        if row.hasChildren {
            parts.append("子事项 \(row.aggregate.done) 完成，共 \(row.aggregate.total)")
        }
        if isOverdue { parts.append("已逾期") }
        return parts.joined(separator: "，")
    }
}
