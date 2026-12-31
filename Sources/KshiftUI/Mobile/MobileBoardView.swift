import KshiftCore
import SwiftUI

/// The list is an alternate presentation, local to the current project.
struct MobileBoardScope: Equatable {
    enum Mode: Equatable {
        case quadrants
        case list(TaskPriority?)
    }

    var mode: Mode = .quadrants
    var status: TaskStatus?

    var showsList: Bool { mode != .quadrants }

    func navigationTitle(for grouping: BoardGrouping) -> String {
        showsList ? "任务列表" : grouping.title
    }

    static func list(for group: BoardGroup) -> Self {
        switch group {
        case .priority(let priority): Self(mode: .list(priority))
        case .status(let status): Self(mode: .list(nil), status: status)
        }
    }

    func listTasks(in matches: [TaskItem]) -> [TaskItem] {
        matches.filter {
            (status == nil || $0.status == status) && (priority == nil || $0.priority == priority)
        }
    }

    var priority: TaskPriority? {
        guard case .list(let value) = mode else { return nil }
        return value
    }

    func apply(to draft: inout TaskDraft) {
        if let priority { draft.priority = priority }
        if let status, status != .done { draft.status = status }
    }

    mutating func revealCreatedTask(_ draft: TaskDraft) {
        if priority != nil { mode = .list(draft.priority) }
        if status != nil { status = draft.status }
    }
}

struct MobileBoardView: View {
    @ObservedObject var model: AppModel
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var contrast
    @ScaledMetric(relativeTo: .subheadline) private var headingSize: CGFloat = 13
    @ScaledMetric(relativeTo: .body) private var emptyTextSize: CGFloat = 15

    var body: some View {
        let matches = model.filteredTasks
        let scope = model.mobileBoardScope
        ZStack(alignment: .bottomTrailing) {
            if scope.showsList {
                taskList(scope.listTasks(in: matches), matchCount: matches.count)
            } else {
                boardGrid(PlannerBoardLayout.columns(from: matches, grouping: model.mobileBoardGrouping))
            }
            if !model.isTaskReadOnly {
                addButton
                    .padding(.trailing, 21)
                    .padding(.bottom, 16)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MobileBoardBackground())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mobile-board-view")
        .accessibilityLabel(scope.navigationTitle(for: model.mobileBoardGrouping))
    }

    private var addButton: some View {
        Button { create() } label: {
            Image(systemName: "plus")
                .font(.system(size: 25, weight: .medium))
                .foregroundStyle(.white)
                .frame(width: 58, height: 58)
                .background(Color.accentColor, in: Circle())
                .shadow(color: .black.opacity(0.13), radius: 5, y: 2)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("新建任务")
        .accessibilityIdentifier("mobile-add-task")
    }

    private func create(in group: BoardGroup? = nil) {
        guard var draft = model.newTaskDraft(assigneeIDs: []) else { return }
        let scope = group.map { MobileBoardScope.list(for: $0) } ?? model.mobileBoardScope
        scope.apply(to: &draft)
        model.editorDraft = draft
    }

    private func boardGrid(_ columns: [PlannerBoardColumn]) -> some View {
        GeometryReader { proxy in
            let gap: CGFloat = 10
            let width = max(1, (proxy.size.width - gap) / 2)
            let height = max(1, (proxy.size.height - gap) / 2)
            VStack(spacing: gap) {
                ForEach(0..<2, id: \.self) { row in
                    HStack(spacing: gap) {
                        ForEach(0..<2, id: \.self) { column in
                            let index = 2 * row + column
                            let bucket = columns[index]
                            quadrant(bucket, height: height, isLast: index == columns.count - 1)
                                .frame(width: width, height: height)
                                .id(bucket.group)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 10)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(model.mobileBoardGrouping == .priority ? "mobile-board-priorities" : "mobile-board-statuses")
    }

    private func quadrant(_ column: PlannerBoardColumn, height: CGFloat, isLast: Bool) -> some View {
        let group = column.group
        let tasks = column.tasks
        let shape = RoundedRectangle(cornerRadius: 12, style: .continuous)
        let hasAddButton = isLast && !model.isTaskReadOnly
        return VStack(spacing: 0) {
            Button {
                model.mobileBoardScope = .list(for: group)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    switch group {
                    case .priority(let priority):
                        let tint = priority.boardStyle.tint.mix(
                            with: .primary, by: contrast == .increased ? 0.36 : 0.15
                        )
                        Text(priority.code)
                            .font(.system(size: min(headingSize + 1, 19), weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(tint)
                            .fixedSize()
                        Text(priority.boardStyle.title)
                            .foregroundStyle(tint)
                    case .status(let status):
                        Image(systemName: status.symbol)
                            .foregroundStyle(status.tint)
                        Text(status.title)
                    }
                }
                .font(.system(size: min(headingSize, 18), weight: .semibold))
                .multilineTextAlignment(.leading)
                .lineLimit(2)
                .minimumScaleFactor(0.9)
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(group.title)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(group.title)
            .accessibilityValue("\(tasks.count) 项")
            .accessibilityHint("展开本组任务列表")
            .accessibilityIdentifier("mobile-board-\(model.mobileBoardGrouping.rawValue)-\(group.key)")

            if tasks.isEmpty {
                emptyQuadrant(group)
                    .padding(.trailing, hasAddButton && height < 216 ? 66 : 0)
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(tasks) { task in
                            MobileTaskRow(model: model, task: task, metadataStyle: .quadrant)
                        }
                    }
                    .padding(.bottom, 4)
                }
                // Reserve the button's footprint outside the scrollable hit region.
                .padding(.bottom, hasAddButton ? 68 : 2)
                .scrollDismissesKeyboard(.interactively)
                .scrollIndicators(.automatic)
                .accessibilityIdentifier("mobile-board-items-\(group.key)")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(colorScheme == .dark ? Color(white: 0.12) : .white)
        .clipShape(shape)
        .overlay {
            shape.strokeBorder(Color.primary.opacity(contrast == .increased ? 0.32 : 0.045), lineWidth: 1)
                .allowsHitTesting(false)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mobile-board-quadrant-\(group.key)")
    }

    private func emptyQuadrant(_ group: BoardGroup) -> some View {
        let filtered = !model.searchText.isEmpty || model.filter.isActive
        let label = Text(filtered ? "没有匹配" : "没有任务")
            .font(.system(size: min(22, emptyTextSize)))
            .foregroundStyle(Color.primary.opacity(0.46))
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        return Group {
            if model.isTaskReadOnly || filtered || group == .status(.done) {
                label
            } else {
                Button { create(in: group) } label: { label }
                    .buttonStyle(.plain)
                    .accessibilityLabel("\(group.title)，没有任务")
                    .accessibilityHint("在本组新建任务")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("mobile-board-empty-\(group.key)")
    }

    private func taskList(_ tasks: [TaskItem], matchCount: Int) -> some View {
        List {
            listHeading(count: tasks.count)
                .listRowInsets(EdgeInsets(top: 2, leading: 16, bottom: 2, trailing: 16))
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            if tasks.isEmpty {
                emptyBoard(matchCount: matchCount)
                    .listRowSeparator(.hidden)
            } else {
                ForEach(tasks) { task in
                    MobileTaskRow(model: model, task: task, metadataStyle: .board, showsTrailingMenu: true)
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .contentMargins(.bottom, model.isTaskReadOnly ? 0 : 80, for: .scrollContent)
        .refreshable { await model.refresh() }
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("mobile-board-task-list")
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
                    model.mobileBoardScope.mode = .list(nil)
                } label: {
                    HStack(spacing: 6) {
                        Text(priority.boardHeading)
                        Image(systemName: "xmark.circle.fill").font(.subheadline).foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除优先级筛选")
                .accessibilityValue(priority.boardHeading)
                .accessibilityIdentifier("mobile-board-clear-priority")
            } else {
                Text(model.mobileBoardScope.status == nil ? "全部任务" : "任务").accessibilityAddTraits(.isHeader)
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
                    model.mobileBoardScope = MobileBoardScope(mode: .list(nil))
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

struct MobileBoardBackground: View {
    @Environment(\.colorScheme) private var colorScheme
    var body: some View {
        (colorScheme == .dark ? Color.black : Color(red: 0.945, green: 0.949, blue: 0.969))
            .ignoresSafeArea()
    }
}
