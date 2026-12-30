import KshiftCore
import SwiftUI

/// Local to a project session. Neither control changes the filters of other tabs.
struct MobileBoardScope: Equatable {
    var priority: TaskPriority?
    var status: TaskStatus?

    mutating func toggle(_ value: TaskPriority) {
        priority = priority == value ? nil : value
    }

    func apply(to draft: inout TaskDraft) {
        if let priority { draft.priority = priority }
        if let status, status != .done { draft.status = status }
    }

    mutating func revealCreatedTask(_ draft: TaskDraft) {
        // Keep "all" unrestricted, and follow explicit changes made in the composer.
        if priority != nil { priority = draft.priority }
        if status != nil { status = draft.status }
    }
}

struct MobileBoardProjection {
    static let priorities = TaskPriority.allCases.sorted { $0.sortOrder < $1.sortOrder }

    struct Summary {
        var count = 0
        var firstTitle: String?
    }

    private(set) var summaries: [TaskPriority: Summary] = [:]
    private(set) var tasks: [TaskItem] = []

    init(matches: [TaskItem], scope: MobileBoardScope) {
        // Preserve the shared sort order and show the other quadrants even while one is selected.
        for task in matches {
            if let status = scope.status, task.status != status { continue }
            if summaries[task.priority] == nil {
                summaries[task.priority] = Summary(firstTitle: task.title)
            }
            summaries[task.priority, default: Summary()].count += 1
            if scope.priority == nil || scope.priority == task.priority {
                tasks.append(task)
            }
        }
    }
}

struct MobileBoardView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let matches = model.filteredTasks
        let board = MobileBoardProjection(matches: matches, scope: model.mobileBoardScope)
        List {
            priorityGrid(board)
                .listRowInsets(EdgeInsets(top: 8, leading: 16, bottom: 4, trailing: 16))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)

            listHeading(count: board.tasks.count)
                .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 2, trailing: 16))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)

            if board.tasks.isEmpty {
                emptyBoard(matchCount: matches.count)
                    .listRowSeparator(.hidden)
            } else {
                ForEach(board.tasks) { task in
                    MobileTaskRow(model: model, task: task, metadataStyle: .board, showsTrailingMenu: true)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(MobileGroupedPageBackground())
        .refreshable { await model.refresh() }
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("mobile-board-task-list")
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mobile-board-view")
        .accessibilityLabel("优先级看板")
    }

    private func priorityGrid(_ board: MobileBoardProjection) -> some View {
        let line = Color.primary.opacity(contrast == .increased ? 0.48 : 0.23)
        let column = GridItem(.flexible(minimum: 0), spacing: 0)
        return LazyVGrid(columns: [column, column], spacing: 0) {
            ForEach(MobileBoardProjection.priorities) { priority in
                quadrant(priority, summary: board.summaries[priority] ?? .init())
            }
        }
        .background(.background)
        .overlay {
            ZStack {
                Rectangle().fill(line).frame(height: 1)
                Rectangle().fill(line).frame(width: 1)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mobile-board-priorities")
    }

    private func quadrant(_ priority: TaskPriority, summary: MobileBoardProjection.Summary) -> some View {
        let selected = model.mobileBoardScope.priority == priority
        let tint = priority.tint
        return Button {
            model.mobileBoardScope.toggle(priority)
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Image(systemName: selected ? "checkmark.circle.fill" : "flag.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(tint)
                        .accessibilityHidden(true)
                    Text(priority.code)
                        .font(.subheadline.weight(.semibold))
                    if !typeSize.isAccessibilitySize {
                        Text(priority.title)
                            .font(.subheadline.weight(.medium))
                    }
                    Spacer(minLength: 0)
                    Text("\(summary.count)")
                        .font(.title2.weight(.semibold).monospacedDigit())
                        .minimumScaleFactor(0.6)
                }
                .lineLimit(1)
                if typeSize.isAccessibilitySize {
                    Text(priority.title).font(.body.weight(.medium))
                } else {
                    Text(summary.firstTitle ?? "暂无任务")
                        .font(.footnote)
                        .foregroundStyle(Color.primary.opacity(0.68))
                        .lineLimit(1)
                }
            }
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .foregroundStyle(.primary)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(selected ? tint.opacity(0.16) : Color.clear)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(priority.code) \(priority.title)")
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(priority.code) \(priority.title)")
        .accessibilityValue("\(summary.count) 项")
        .accessibilityHint(selected ? "取消优先级筛选" : "只显示此优先级的任务")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("mobile-board-priority-\(priority.rawValue)")
    }

    private func listHeading(count: Int) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                listTitle(count: count).fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 0)
                statusMenu.fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 0) {
                listTitle(count: count)
                statusMenu
            }
        }
    }

    private func listTitle(count: Int) -> some View {
        HStack(spacing: 6) {
            if let priority = model.mobileBoardScope.priority {
                Button {
                    model.mobileBoardScope.priority = nil
                } label: {
                    HStack(spacing: 6) {
                        Text("\(priority.code) \(priority.title)")
                        Image(systemName: "xmark.circle.fill").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除优先级筛选")
                .accessibilityIdentifier("mobile-board-clear-priority")
            } else {
                Text("任务列表").accessibilityAddTraits(.isHeader)
            }
            Text("\(count)").font(.subheadline.monospacedDigit()).foregroundStyle(.secondary)
        }
        .font(.headline)
        .frame(minHeight: 44)
    }

    private var statusMenu: some View {
        let title = model.mobileBoardScope.status?.title ?? "全部状态"
        return MobileMenu("任务状态") {
            MobilePicker("任务状态", selection: $model.mobileBoardScope.status) {
                Text("全部状态").tag(Optional<TaskStatus>.none)
                ForEach(TaskStatus.allCases) { status in
                    Label(status.title, systemImage: status.symbol)
                        .tag(Optional(status))
                        .accessibilityIdentifier("mobile-board-status-\(status.rawValue)")
                }
            }
            .pickerStyle(.inline)
        } label: {
            HStack(spacing: 4) {
                Text(title).font(.subheadline.weight(.medium))
                Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
            }
            .foregroundStyle(Color.accentColor)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("任务状态")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .accessibilityLabel("任务状态")
        .accessibilityValue(title)
        .accessibilityIdentifier("mobile-board-status-picker")
    }

    @ViewBuilder
    private func emptyBoard(matchCount: Int) -> some View {
        if matchCount > 0 {
            VStack(spacing: 4) {
                Text("当前选择下没有任务")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("mobile-board-empty")
                Button {
                    model.mobileBoardScope = MobileBoardScope()
                } label: {
                    Text("查看全部 \(matchCount) 项")
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
                .accessibilityIdentifier("mobile-board-show-matches")
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 20)
        } else {
            MobileEmptyState(model: model, title: "暂无任务", symbol: "rectangle.3.group")
                .frame(maxWidth: .infinity, minHeight: 180)
        }
    }
}
