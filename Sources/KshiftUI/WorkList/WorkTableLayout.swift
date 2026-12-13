import KshiftCore
import KshiftPresentation
import SwiftUI

struct WorkTableLayout: View {
    @ObservedObject var model: AppModel
    @ObservedObject var session: WorkListSession

    var body: some View {
        let rows = session.presentation.flatRows
        ScrollView([.horizontal, .vertical]) {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                Section {
                    if rows.isEmpty {
                        ContentUnavailableView(
                            "没有匹配事项",
                            systemImage: "line.3.horizontal.decrease.circle",
                            description: Text("调整搜索或字段筛选。")
                        )
                        .frame(minWidth: 900, minHeight: 260)
                    } else {
                        ForEach(rows) { row in
                            tableRow(row)
                                .id(row.id)
                            Divider()
                        }
                    }
                } header: {
                    tableHeader(rows)
                }
            }
            .scrollTargetLayout()
            .frame(minWidth: 940)
        }
        .modifier(WorkListScrollRestorationModifier(session: session, layout: .table))
        .background(.background)
        .accessibilityIdentifier("work-table-layout")
    }

    private func tableHeader(_ rows: [WorkItemRow]) -> some View {
        HStack(spacing: 0) {
            Button {
                if allVisibleChecked(in: rows) {
                    session.clearChecked()
                } else {
                    session.checkAllVisible(in: rows)
                }
            } label: {
                Image(systemName: allVisibleChecked(in: rows) ? "checkmark.square.fill" : "square")
                    .font(.title3)
                    .frame(width: 42, height: 42)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(allVisibleChecked(in: rows) ? "取消全选" : "全选当前事项")

            headerCell("事项", width: 360, alignment: .leading)
            if session.query.visibleColumns.contains(.status) {
                headerCell("状态", width: 112)
            }
            if session.query.visibleColumns.contains(.priority) {
                headerCell("优先级", width: 72)
            }
            if session.query.visibleColumns.contains(.assignee) {
                headerCell("负责人", width: 150)
            }
            if session.query.visibleColumns.contains(.dueDate) {
                headerCell("日期", width: 100)
            }
            if session.query.visibleColumns.contains(.source) {
                headerCell("来源", width: 124)
            }
            if session.query.visibleColumns.contains(.freshness) {
                headerCell("新鲜度", width: 94)
            }
            if session.query.visibleColumns.contains(.review) {
                headerCell("Review", width: 100)
            }
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 10)
        .background(.bar)
    }

    private func headerCell(
        _ title: String,
        width: CGFloat,
        alignment: Alignment = .center
    ) -> some View {
        Text(title)
            .frame(width: width, alignment: alignment)
            .padding(.horizontal, 8)
    }

    private func tableRow(_ row: WorkItemRow) -> some View {
        HStack(spacing: 0) {
            Button {
                session.toggleChecked(row.id)
            } label: {
                Image(systemName: session.checkedItemIDs.contains(row.id) ? "checkmark.square.fill" : "square")
                    .font(.title3)
                    .frame(width: 42, height: 50)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(session.checkedItemIDs.contains(row.id) ? "取消选择 \(row.item.title)" : "选择 \(row.item.title)")

            Button {
                session.select(row.id)
            } label: {
                HStack(spacing: 8) {
                    Color.clear.frame(width: CGFloat(row.depth) * 18)
                    Image(systemName: row.item.kind.symbol)
                        .foregroundStyle(row.item.kind.tint)
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(row.item.title)
                                .font(.body.weight(row.depth == 0 ? .semibold : .medium))
                                .lineLimit(1)
                            if row.hasChildren {
                                WorkItemAggregateChips(aggregate: row.aggregate)
                            }
                        }
                        if let author = row.item.source.metadata.authorLogin {
                            Text(author)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 4)
                }
                .frame(width: 360, alignment: .leading)
                .padding(.horizontal, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("work-table-item-\(row.id.accessibilityKey)")

            if session.query.visibleColumns.contains(.status) {
                WorkItemStatusBadge(status: row.item.status, compact: true)
                    .frame(width: 112)
            }
            if session.query.visibleColumns.contains(.priority) {
                WorkItemPriorityBadge(priority: row.item.priority)
                    .frame(width: 72)
            }
            if session.query.visibleColumns.contains(.assignee) {
                WorkItemOwnerStack(model: model, item: row.item, compact: true)
                    .frame(width: 150)
            }
            if session.query.visibleColumns.contains(.dueDate) {
                Text(row.item.dueDate ?? "—")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(isOverdue(row.item) ? Color(hex: "#FF453A") : .secondary)
                    .frame(width: 100)
            }
            if session.query.visibleColumns.contains(.source) {
                WorkItemSourceBadge(item: row.item)
                    .frame(width: 124)
            }
            if session.query.visibleColumns.contains(.freshness) {
                if row.item.source.freshness.isFresh && !row.item.source.isTruncated {
                    Text("Fresh")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color(hex: "#30D158"))
                        .frame(width: 94)
                } else {
                    WorkItemFreshnessBadge(source: row.item.source)
                        .frame(width: 94)
                }
            }
            if session.query.visibleColumns.contains(.review) {
                Text(reviewLabel(row.item))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(reviewTint(row.item))
                    .frame(width: 100)
            }
        }
        .padding(.horizontal, 10)
        .background(session.selectedItemID == row.id ? Color.accentColor.opacity(0.08) : Color.clear)
        .contentShape(Rectangle())
        .onTapGesture { session.select(row.id) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("work-table-row-\(row.id.accessibilityKey)")
    }

    private func allVisibleChecked(in rows: [WorkItemRow]) -> Bool {
        !rows.isEmpty && rows.allSatisfy { session.checkedItemIDs.contains($0.id) }
    }

    private func isOverdue(_ item: WorkItem) -> Bool {
        guard item.status != .done, let due = item.dueDate else { return false }
        return due < model.workItemToday
    }

    private func reviewLabel(_ item: WorkItem) -> String {
        item.source.metadata.reviewState.title
    }

    private func reviewTint(_ item: WorkItem) -> Color {
        switch item.source.metadata.reviewState {
        case .approved: Color(hex: "#30D158")
        case .pending: Color(hex: "#BF5AF2")
        case .changesRequested: Color(hex: "#FF9F0A")
        case .none, .unknown: .secondary
        }
    }
}
