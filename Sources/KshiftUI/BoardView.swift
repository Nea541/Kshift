import KshiftCore
import SwiftUI

struct PlannerBoardColumn: Identifiable {
    let status: TaskStatus
    let tasks: [TaskItem]

    var id: TaskStatus { status }
}

enum PlannerBoardLayout {
    static let statusOrder: [TaskStatus] = [.todo, .inProgress, .blocked, .done]
    static let columnHorizontalPadding: CGFloat = 20
    static let columnSpacing: CGFloat = 10
    static let minimumColumnWidth: CGFloat = 280
    static let maximumColumnWidth: CGFloat = 360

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
        horizontalPadding: CGFloat = columnHorizontalPadding,
        spacing: CGFloat = columnSpacing
    ) -> CGFloat {
        let availableForColumns = max(availableWidth - horizontalPadding * 2, 0)
        for visibleCount in stride(from: statusOrder.count, through: 1, by: -1) {
            let gaps = spacing * CGFloat(visibleCount - 1)
            let candidate = (availableForColumns - gaps) / CGFloat(visibleCount)
            if candidate >= minimumColumnWidth {
                return min(candidate, maximumColumnWidth)
            }
        }
        return minimumColumnWidth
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
                LazyHStack(alignment: .top, spacing: PlannerBoardLayout.columnSpacing) {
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
                .padding(.vertical, 14)
            }
            .contentMargins(.horizontal, PlannerBoardLayout.columnHorizontalPadding, for: .scrollContent)
            .scrollTargetBehavior(.viewAligned)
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
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast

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
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(
                    reduceTransparency || forceReduceTransparency
                        ? AnyShapeStyle(.background)
                        : AnyShapeStyle(Color.primary.opacity(colorScheme == .dark ? 0.03 : 0.02))
                )
        )
        .overlay {
            if contrast == .increased {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(.primary, lineWidth: 1.5)
            }
        }
        .dropDestination(for: String.self) { taskIDs, _ in
            guard !model.isReadOnlyAggregate,
                  let taskID = taskIDs.first,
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
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)

            Spacer(minLength: 4)

            Text("\(column.tasks.count)")
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.05),
                    in: RoundedRectangle(cornerRadius: 5, style: .continuous)
                )
        }
        .padding(.horizontal, 2)
        .padding(.top, 1)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var cardList: some View {
        LazyVStack(spacing: 12) {
            ForEach(column.tasks) { task in
                TaskCard(
                    model: model,
                    task: task,
                    isSelected: model.selectedTaskIDs.contains(task.id)
                )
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
