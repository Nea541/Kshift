import KshiftCore
import KshiftPresentation
import SwiftUI

struct WorkListRowView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var session: WorkListSession
    let row: WorkItemRow
    var compact = false

    @Environment(\.kshiftOpenSourceAction) private var openSource
    @Environment(\.workspaceGuideRecorder) private var guideRecorder
    @State private var isHovering = false

    var body: some View {
        Group {
            if row.item.kind == .discussion {
                demandCompactRow
            } else if compact {
                compactRow
            } else {
                regularRow
            }
        }
        .padding(.leading, compact ? 0 : CGFloat(row.depth) * 22)
        .padding(.horizontal, compact ? 12 : 10)
        .padding(.vertical, compact ? 10 : 7)
        .background(selectionBackground)
        .overlay(alignment: .leading) {
            if !compact && row.depth > 0 {
                Rectangle()
                    .fill(.quaternary)
                    .frame(width: 1)
                    .padding(.leading, CGFloat(row.depth) * 22 - 8)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .onHover { isHovering = $0 }
        .onTapGesture {
            if model.localTaskID(for: row.id) != nil {
                guideRecorder?(.quickEdit)
            }
            session.select(row.id)
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(.separator)
                .frame(height: 0.5)
                .opacity(session.selectedItemID == row.id ? 0 : 0.55)
                .accessibilityHidden(true)
        }
        .contextMenu {
            if let taskID = model.localTaskID(for: row.id), let task = model.task(withID: taskID) {
                Button("任务详情") { model.presentDetails(task) }
            }
            if row.item.source.hasOpenableSource {
                Button("打开原文") { requestSource() }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("work-item-\(row.id.accessibilityKey)")
        .accessibilityLabel(rowAccessibilityLabel)
        .accessibilityValue(rowAccessibilityValue)
        .accessibilityAddTraits(session.selectedItemID == row.id ? .isSelected : [])
    }

    private var regularRow: some View {
        HStack(spacing: 10) {
            disclosure
                .frame(width: 24)

            Image(systemName: row.item.kind.symbol)
                .font(.body.weight(.semibold))
                .foregroundStyle(row.item.kind.tint)
                .frame(width: 20)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 7) {
                    Text(row.item.title)
                        .font(.body.weight(row.depth == 0 ? .semibold : .medium))
                        .lineLimit(1)
                        .foregroundStyle(row.isContextOnly ? .secondary : .primary)
                    if row.item.source.metadata.isDraft {
                        Text("Draft")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    WorkItemFreshnessBadge(source: row.item.source)
                }
                HStack(spacing: 7) {
                    WorkItemAggregateChips(aggregate: row.aggregate)
                    if let number = row.item.source.metadata.number {
                        Text("#\(number)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.tertiary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .layoutPriority(1)

            WorkItemStatusBadge(status: row.item.status, compact: true)
                .frame(width: 104, alignment: .leading)

            WorkItemPriorityBadge(priority: row.item.priority)
                .frame(width: 54, alignment: .leading)

            WorkItemOwnerStack(model: model, item: row.item, compact: true)
                .frame(width: 132, alignment: .leading)

            Text(dueLabel)
                .font(.caption.monospacedDigit())
                .foregroundStyle(isOverdue ? Color(hex: "#FF453A") : .secondary)
                .frame(width: 88, alignment: .trailing)

            WorkItemSourceBadge(item: row.item)
                .frame(width: 112, alignment: .leading)
        }
        .frame(minHeight: 48)
    }

    private var demandCompactRow: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color(hex: "#FF9F0A").opacity(0.12))
                    Image(systemName: "bubble.left.and.bubble.right.fill")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(Color(hex: "#FF9F0A"))
                }
                .frame(width: 32, height: 32)
                .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(row.item.title)
                            .font(.body.weight(.semibold))
                            .lineLimit(2)
                            .foregroundStyle(row.isContextOnly ? .secondary : .primary)
                        Spacer(minLength: 6)
                        WorkItemFreshnessBadge(source: row.item.source)
                    }
                    HStack(spacing: 7) {
                        Label(
                            row.item.source.metadata.number.map { "需求单 #\($0)" } ?? "需求单",
                            systemImage: "bubble.left"
                        )
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Color(hex: "#FF9F0A"))

                        WorkItemStatusBadge(status: row.item.status, compact: true)

                        if row.aggregate.total > 0 {
                            Text("交付事项 \(row.aggregate.total)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .layoutPriority(1)

                if !compact {
                    WorkItemOwnerStack(model: model, item: row.item, compact: true)
                        .frame(width: 132, alignment: .leading)
                }

                if row.hasChildren {
                    disclosure
                        .frame(width: 24)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var compactRow: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 9) {
                disclosure
                    .frame(width: 28)

                Image(systemName: row.item.kind.symbol)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(row.item.kind.tint)
                    .frame(width: 22)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        Text(row.item.title)
                            .font(.body.weight(.semibold))
                            .lineLimit(2)
                            .foregroundStyle(row.isContextOnly ? .secondary : .primary)
                        Spacer(minLength: 4)
                        WorkItemFreshnessBadge(source: row.item.source)
                    }
                    WorkItemAggregateChips(aggregate: row.aggregate)
                }
                .layoutPriority(1)
            }

            HStack(spacing: 7) {
                WorkItemStatusBadge(status: row.item.status, compact: true)
                WorkItemPriorityBadge(priority: row.item.priority)
                Spacer(minLength: 6)
                WorkItemSourceBadge(item: row.item)
            }

            HStack(spacing: 8) {
                WorkItemOwnerStack(model: model, item: row.item, compact: true)
                Spacer(minLength: 6)
                Label(dueLabel, systemImage: "calendar")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(isOverdue ? Color(hex: "#FF453A") : .secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var disclosure: some View {
        if row.hasChildren {
            Button {
                session.toggleExpanded(row.id)
            } label: {
                Image(systemName: row.isExpanded ? "chevron.down" : "chevron.right")
                    .font(.caption.weight(.bold))
                    .frame(width: 24, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(row.isExpanded ? "折叠子事项" : "展开子事项")
            .accessibilityHint("子事项 \(row.aggregate.total) 项")
            .accessibilityIdentifier("work-item-disclosure-\(row.id.accessibilityKey)")
        } else {
            Color.clear
                .frame(width: 24, height: 28)
                .accessibilityHidden(true)
        }
    }

    private var selectionBackground: some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(selectionFill)
            .overlay {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(
                        session.selectedItemID == row.id ? Color.accentColor.opacity(0.38) : Color.clear,
                        lineWidth: 1
                    )
            }
    }

    private var selectionFill: AnyShapeStyle {
        if session.selectedItemID == row.id {
            return AnyShapeStyle(Color.accentColor.opacity(0.12))
        }
        if isHovering {
            return AnyShapeStyle(Color.secondary.opacity(0.055))
        }
        return AnyShapeStyle(Color.clear)
    }

    private var dueLabel: String {
        guard let dueDate = row.item.dueDate else { return "—" }
        return dueDate
    }

    private var isOverdue: Bool {
        guard row.item.status != .done, let due = row.item.dueDate else { return false }
        return due < model.workItemToday
    }

    private var rowAccessibilityLabel: String {
        var parts = [
            "\(row.item.source.provider.title) \(row.item.kind.title)",
            row.item.title,
            "层级 \(row.depth + 1)",
            "状态 \(row.item.status.title)",
        ]
        if let number = row.item.source.metadata.number {
            parts.append("编号 \(number)")
        }
        if row.hasChildren {
            parts.append("子事项 \(row.aggregate.done) 完成，共 \(row.aggregate.total)")
        }
        if isOverdue {
            parts.append("已逾期")
        }
        if !row.item.source.freshness.isFresh {
            parts.append(row.item.source.freshness.title)
        }
        return parts.joined(separator: "，")
    }

    private var rowAccessibilityValue: String {
        row.isExpanded ? "已展开" : "已折叠"
    }

    private func requestSource() {
        guard let objectID = row.item.source.objectID else { return }
        let request = KshiftOpenSourceRequest(
            itemID: row.item.id,
            projectID: row.item.id.projectID,
            bindingID: row.item.source.bindingID,
            objectID: objectID,
            webURL: row.item.source.webURL,
            sourceVersion: row.item.source.sourceVersion,
            freshness: row.item.source.freshness
        )
        openSource?(request)
    }
}

struct WorkListHierarchyList: View {
    @ObservedObject var model: AppModel
    @ObservedObject var session: WorkListSession
    var compact = false

    var body: some View {
        let presentation = session.presentation
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                diagnostics(presentation)
                if presentation.groups.allSatisfy({ $0.rows.isEmpty }) {
                    emptyState
                } else {
                    ForEach(presentation.groups) { group in
                        if group.key != "hierarchy" {
                            groupHeader(group)
                        }
                        ForEach(group.rows) { row in
                            WorkListRowView(
                                model: model,
                                session: session,
                                row: row,
                                compact: compact
                            )
                            .id(row.id)
                        }
                    }
                }
            }
            .scrollTargetLayout()
            .padding(.horizontal, compact ? 10 : 12)
            .padding(.vertical, 8)
        }
        .modifier(WorkListScrollRestorationModifier(session: session, layout: session.query.layout))
        .accessibilityIdentifier("work-hierarchy-list")
    }

    private func groupHeader(_ group: WorkItemGroup) -> some View {
        let isDemandGroup = !group.rows.isEmpty && group.rows.allSatisfy { $0.item.kind == .discussion }
        return HStack(alignment: .center, spacing: 12) {
            if isDemandGroup {
                VStack(alignment: .leading, spacing: 2) {
                    Label("待推进需求", systemImage: "bubble.left.and.bubble.right.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Text("来自 Discussion · 评审通过后进入 Issue 与 PR 交付")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } else {
                Text(group.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if isDemandGroup {
                WorkItemAggregateChips(aggregate: group.aggregate)
            }
            Text("\(group.rows.count) 项")
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.top, 14)
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private func diagnostics(_ presentation: WorkItemPresentation) -> some View {
        if !presentation.diagnostics.isEmpty {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Color(hex: "#FF9F0A"))
                Text("检测到 \(presentation.diagnostics.count) 个层级问题")
                    .font(.caption.weight(.semibold))
                Spacer()
                Text(presentation.diagnostics.first?.title ?? "")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(10)
            .background(Color(hex: "#FF9F0A").opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
            .padding(.bottom, 5)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("work-list-hierarchy-diagnostics")
        }
    }

    private var emptyState: some View {
        ContentUnavailableView(
            isDemandScope ? "当前没有需求单" : "没有匹配事项",
            systemImage: "line.3.horizontal.decrease.circle",
            description: Text(
                isDemandScope
                    ? "切换到「全部事项」查看 Issue、PR、Check 和 Commit 事实。"
                    : "调整搜索、来源或状态筛选。"
            )
        )
        .frame(maxWidth: .infinity, minHeight: 240)
    }

    private var isDemandScope: Bool {
        session.query.filter.sourceKinds == [.discussion]
    }
}
