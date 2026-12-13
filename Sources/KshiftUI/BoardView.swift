import KshiftCore
import SwiftUI

struct PlannerBoardColumn: Identifiable {
    let status: TaskStatus
    let tasks: [TaskItem]

    var id: TaskStatus { status }
}

enum PlannerBoardLayout {
    static let statusOrder: [TaskStatus] = [.todo, .inProgress, .blocked, .done]

    static func columns(from tasks: [TaskItem]) -> [PlannerBoardColumn] {
        statusOrder.map { status in
            PlannerBoardColumn(
                status: status,
                tasks: tasks.filter { $0.status == status }
            )
        }
    }

    static func columnWidth(
        availableWidth: CGFloat,
        horizontalPadding: CGFloat = 16,
        spacing: CGFloat = 12
    ) -> CGFloat {
        let gaps = spacing * CGFloat(statusOrder.count - 1)
        let contentWidth = max(availableWidth - horizontalPadding * 2 - gaps, 0)
        return min(max(contentWidth / CGFloat(statusOrder.count), 220), 360)
    }
}

struct BoardView: View {
    @ObservedObject var model: AppModel
    var scrollsWithinColumns = true

    private var columns: [PlannerBoardColumn] {
        PlannerBoardLayout.columns(from: model.filteredTasks)
    }

    var body: some View {
        GeometryReader { proxy in
            let width = PlannerBoardLayout.columnWidth(availableWidth: proxy.size.width)

            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(columns) { column in
                        PlannerBoardColumnView(
                            model: model,
                            column: column,
                            width: width,
                            scrollsWithinColumn: scrollsWithinColumns
                        )
                    }
                    Color.clear
                        .frame(width: 1)
                        .accessibilityHidden(true)
                }
                .scrollTargetLayout()
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
            }
            .scrollIndicators(.visible)
        }
        .accessibilityIdentifier("board-view")
    }
}

private struct PlannerBoardColumnView: View {
    @ObservedObject var model: AppModel
    let column: PlannerBoardColumn
    let width: CGFloat
    let scrollsWithinColumn: Bool

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.kshiftForceReduceTransparency) private var forceReduceTransparency

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            columnHeader

            if scrollsWithinColumn {
                ScrollView(.vertical) {
                    cardList
                }
                .scrollIndicators(.hidden)
                .frame(maxHeight: .infinity)
                .accessibilityIdentifier("board-column-\(column.status.rawValue)")
            } else {
                cardList
            }
        }
        .padding(10)
        .frame(width: width)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(
                    reduceTransparency || forceReduceTransparency
                        ? AnyShapeStyle(.background)
                        : AnyShapeStyle(Color.primary.opacity(0.035))
                )
        )
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.separator.opacity(0.45), lineWidth: 0.5)
        }
        .dropDestination(for: String.self) { taskIDs, _ in
            guard let taskID = taskIDs.first,
                  let task = model.task(withID: taskID)
            else { return false }
            Swift.Task { await model.setStatus(task, to: column.status) }
            return true
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(column.status.title)，\(column.tasks.count) 项任务")
    }

    private var columnHeader: some View {
        HStack(spacing: 8) {
            Image(systemName: column.status.symbol)
                .font(.callout.weight(.semibold))
                .foregroundStyle(column.status.tint)
                .frame(width: 20)

            Text(column.status.title)
                .font(.headline.weight(.semibold))

            Spacer(minLength: 4)

            Text("\(column.tasks.count)")
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(.quaternary.opacity(0.55), in: Capsule())
        }
        .padding(.horizontal, 2)
        .padding(.top, 1)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var cardList: some View {
        LazyVStack(spacing: 9) {
            ForEach(column.tasks) { task in
                PlannerBoardCard(model: model, task: task)
                    .id(task.id)
            }

            if column.tasks.isEmpty {
                emptyState
            }
        }
        .padding(.bottom, 2)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: column.status == .done ? "checkmark.circle" : "tray")
                .font(.title3)
                .foregroundStyle(.tertiary)
            Text(column.status == .done ? "还没有已完成任务" : "暂无\(column.status.title)任务")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .accessibilityElement(children: .combine)
    }
}

private struct PlannerBoardCard: View {
    @ObservedObject var model: AppModel
    let task: TaskItem

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button {
            model.presentDetails(task)
        } label: {
            cardContent
        }
        .buttonStyle(.plain)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .draggable(task.id)
        .contextMenu {
            Button("查看详情") { model.presentDetails(task) }
            Menu("移动到") {
                ForEach(PlannerBoardLayout.statusOrder) { status in
                    Button(status.title) {
                        Swift.Task { await model.setStatus(task, to: status) }
                    }
                    .disabled(task.status == status)
                }
            }
            Divider()
            Button(task.status == .done ? "标记为待处理" : "标记为已完成") {
                Swift.Task { await model.toggleDone(task) }
            }
            Button("删除", role: .destructive) { model.requestDelete(task) }
        }
        .accessibilityLabel(
            "\(task.title)，\(task.status.title)，\(task.priority.code)，\(assigneeNames)，\(dateRangeLabel)"
        )
        .accessibilityHint("打开任务详情。拖拽到其他状态列可更新状态。")
        .accessibilityIdentifier("board-card-\(task.id)")
    }

    private var cardContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Circle()
                    .fill(task.status.tint)
                    .frame(width: 7, height: 7)
                    .padding(.top, 6)
                    .accessibilityHidden(true)

                Text(task.title)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: 6) {
                Text(task.priority.code)
                    .font(.caption2.monospaced().weight(.bold))
                    .foregroundStyle(task.priority.tint)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(task.priority.tint.opacity(colorScheme == .dark ? 0.18 : 0.11), in: Capsule())

                if !task.tags.isEmpty {
                    Text(task.tags[0])
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.quaternary.opacity(0.5), in: Capsule())
                }

                Spacer(minLength: 4)

                AssigneeAvatarStack(people: assignees, size: 22)
                    .accessibilityHidden(true)
            }

            HStack(spacing: 5) {
                Image(systemName: "calendar")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                Text(dateRangeLabel)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(isOverdue ? Color.orange : .secondary)
                    .lineLimit(1)
                Spacer(minLength: 2)
                if isOverdue {
                    Text("逾期")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.orange)
                }
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, minHeight: 104, alignment: .topLeading)
        .kshiftGlassCard()
    }

    private var assignees: [Person] {
        task.assigneeIDs.compactMap { id in
            model.people.first(where: { $0.id == id })
        }
    }

    private var assigneeNames: String {
        task.assigneeIDs.isEmpty ? "未分配" : model.assigneeNames(for: task)
    }

    private var isOverdue: Bool {
        task.status != .done && task.dueDate < model.workItemToday
    }

    private var dateRangeLabel: String {
        guard let startDate = KshiftDate.date(from: task.scheduleStartDate, calendar: model.projectCalendar),
              let dueDate = KshiftDate.date(from: task.scheduleEndDate, calendar: model.projectCalendar)
        else { return task.scheduleEndDate }

        let style = Date.FormatStyle(timeZone: model.projectTimeZone).month(.abbreviated).day()
        if model.projectCalendar.isDate(startDate, inSameDayAs: dueDate) {
            return dueDate.formatted(style)
        }
        return "\(startDate.formatted(style))–\(dueDate.formatted(style))"
    }
}
