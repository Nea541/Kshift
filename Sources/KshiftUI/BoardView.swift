import KshiftCore
import SwiftUI

/// Importance and urgency are display names for the four existing priorities.
/// A deadline never moves a task between quadrants.
extension TaskPriority {
    var boardHeading: String { "\(code) \(boardStyle.title)" }

    var boardStyle: (title: String, tint: Color) {
        switch self {
        case .urgent: ("重要且紧急", Color(red: 0.98, green: 0.38, blue: 0.54))
        case .high: ("重要不紧急", Color(red: 1, green: 0.64, blue: 0.03))
        case .medium: ("不重要但紧急", Color(red: 0.27, green: 0.43, blue: 0.97))
        case .low: ("不重要不紧急", Color(red: 0.06, green: 0.74, blue: 0.57))
        }
    }
}

enum BoardGroup: Hashable {
    case priority(TaskPriority)
    case status(TaskStatus)

    var title: String {
        switch self {
        case .priority(let priority): priority.boardHeading
        case .status(let status): status.title
        }
    }

    var key: String {
        switch self {
        case .priority(let priority): priority.rawValue
        case .status(let status): status.rawValue
        }
    }

    func contains(_ task: TaskItem) -> Bool {
        switch self {
        case .priority(let priority): task.priority == priority
        case .status(let status): task.status == status
        }
    }
}

extension BoardGrouping {
    var groups: [BoardGroup] {
        switch self {
        case .priority: PlannerBoardLayout.priorityOrder.map(BoardGroup.priority)
        case .status: PlannerBoardLayout.statusOrder.map(BoardGroup.status)
        }
    }
}

struct PlannerBoardColumn: Identifiable {
    let group: BoardGroup
    let tasks: [TaskItem]
    var id: BoardGroup { group }
}

/// The compact Mac uses in-window action rows. Native menus use a single-choice picker.
struct BoardGroupingPicker: View {
    @ObservedObject var model: AppModel
    let fallback: BoardGrouping
    @Environment(\.usesMobileWindow) private var inside

    private var selection: Binding<BoardGrouping> {
        Binding(get: { model.boardGrouping ?? fallback }, set: { model.boardGrouping = $0 })
    }

    var body: some View {
        if inside {
            Text("看板分组")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.top, 6)
            ForEach(BoardGrouping.allCases, id: \.self) { option in
                let selected = selection.wrappedValue == option
                MobileActionButton {
                    selection.wrappedValue = option
                } label: {
                    HStack {
                        Text("按\(option.title)")
                        Spacer()
                        if selected {
                            Image(systemName: "checkmark").foregroundStyle(Color.accentColor)
                        }
                    }
                    .accessibilityElement(children: .combine)
                }
                .accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("board-grouping-\(option.rawValue)")
            }
        } else {
            Section("看板分组") {
                Picker("看板分组", selection: selection) {
                    ForEach(BoardGrouping.allCases, id: \.self) { option in
                        Text("按\(option.title)")
                            .tag(option)
                            .accessibilityIdentifier("board-grouping-\(option.rawValue)")
                    }
                }
                .labelsHidden()
                .pickerStyle(.inline)
            }
        }
    }
}

enum PlannerBoardLayout {
    static let priorityOrder: [TaskPriority] = [.urgent, .high, .medium, .low]
    static let statusOrder: [TaskStatus] = [.todo, .inProgress, .blocked, .done]
    static let columnHorizontalPadding: CGFloat = 20
    static let columnSpacing: CGFloat = 10
    static let minimumColumnWidth: CGFloat = 280
    static let maximumColumnWidth: CGFloat = 360

    static func columns(from tasks: [TaskItem], grouping: BoardGrouping) -> [PlannerBoardColumn] {
        let buckets = Dictionary(grouping: tasks) { task -> BoardGroup in
            switch grouping {
            case .priority: .priority(task.priority)
            case .status: .status(task.status)
            }
        }
        return grouping.groups.map { group in
            let items = buckets[group] ?? []
            // Preserve the chosen sort within active and completed tasks in each priority.
            let rows = grouping == .priority
                ? items.filter { $0.status != .done } + items.filter { $0.status == .done }
                : items
            return PlannerBoardColumn(group: group, tasks: rows)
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
        PlannerBoardLayout.columns(from: model.filteredTasks, grouping: model.desktopBoardGrouping)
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
                .accessibilityIdentifier("board-column-\(column.group.key)")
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
            guard !model.isTaskReadOnly,
                  let taskID = taskIDs.first,
                  let task = model.task(withID: taskID), !column.group.contains(task)
            else { return false }
            Swift.Task { await model.moveOnBoard(task, to: column.group) }
            return true
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(column.group.title)，\(column.tasks.count) 项任务")
    }

    private var columnHeader: some View {
        HStack(spacing: 8) {
            switch column.group {
            case .status(let status):
                Image(systemName: status.symbol)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(status.tint)
                    .frame(width: 20)
                Text(status.title).font(.headline.weight(.semibold))
            case .priority(let priority):
                Text(priority.code)
                    .font(.system(.headline, design: .rounded, weight: .bold))
                    .foregroundStyle(priority.boardStyle.tint)
                    .fixedSize()
                Text(priority.boardStyle.title)
                    .font(.headline.weight(.semibold))
                    .lineLimit(2)
            }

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

    private var emptyMessage: String {
        switch column.group {
        case .status(.done): "还没有已完成任务"
        case .status(let status): "暂无\(status.title)任务"
        case .priority: "暂无任务"
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: column.group == .status(.done) ? "checkmark.circle" : "tray")
                .font(.title3)
                .foregroundStyle(.tertiary)
            Text(emptyMessage)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
        .accessibilityElement(children: .combine)
    }
}
