import KshiftCore
import SwiftUI

enum BoardTaskCardPriorityTone: Equatable {
    case neutral
    case urgent
}

struct BoardTaskCardPresentation: Equatable {
    let priorityCode: String?
    let priorityTone: BoardTaskCardPriorityTone
    let showsNotes: Bool
    let sharedAssigneeNames: [String]

    init(task: TaskItem, columnAssigneeID: String?, people: [Person]) {
        if task.priority == .low {
            priorityCode = nil
            priorityTone = .neutral
        } else {
            priorityCode = task.priority.code
            priorityTone = task.priority == .urgent ? .urgent : .neutral
        }

        showsNotes = !task.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty

        var seen = Set<String>()
        var names: [String] = []
        for id in task.assigneeIDs where id != columnAssigneeID && seen.insert(id).inserted {
            names.append(people.first(where: { $0.id == id })?.name ?? id)
        }
        sharedAssigneeNames = names
    }

    var hasMetadata: Bool {
        priorityCode != nil || showsNotes || !sharedAssigneeNames.isEmpty
    }
}

enum BoardTaskCardLayout {
    static let touchHitTarget: CGFloat = 44
    static let pointerHitTarget: CGFloat = 32
    static let hitTarget: CGFloat = touchHitTarget
    static let macOSHeadlineLineHeight: CGFloat = 16
    static let iOSHeadlineLineHeight: CGFloat = 22
    static let horizontalPadding: CGFloat = 10
    static let verticalPadding: CGFloat = 8

    static func actionTarget(isMacOSPointer: Bool, isAccessibilitySize: Bool) -> CGFloat {
        isMacOSPointer && !isAccessibilitySize ? pointerHitTarget : touchHitTarget
    }

    static func titleTopInset(
        forLineHeight lineHeight: CGFloat,
        actionTarget: CGFloat = touchHitTarget
    ) -> CGFloat {
        max(0, (actionTarget - lineHeight) / 2)
    }
}

struct TaskCard: View {
    @ObservedObject var model: AppModel
    let task: TaskItem
    let isSelected: Bool
    let assigneeContext: Person?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.workspaceGuideRecorder) private var guideRecorder
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @ScaledMetric(relativeTo: .headline) private var scaledMacOSHeadlineLineHeight: CGFloat = BoardTaskCardLayout.macOSHeadlineLineHeight
    @ScaledMetric(relativeTo: .headline) private var scaledIOSHeadlineLineHeight: CGFloat = BoardTaskCardLayout.iOSHeadlineLineHeight
    @State private var editDraft: TaskDraft?
    @State private var showsNotes = false
    @State private var isHovering = false
    @FocusState private var isMoreActionsFocused: Bool

    init(
        model: AppModel,
        task: TaskItem,
        isSelected: Bool,
        assigneeContext: Person? = nil
    ) {
        self.model = model
        self.task = task
        self.isSelected = isSelected
        self.assigneeContext = assigneeContext
    }

    @ViewBuilder
    var body: some View {
        if model.isTaskReadOnly {
            cardContent
        } else {
            cardContent.draggable(task.id)
        }
    }

    private var cardContent: some View {
        ZStack(alignment: .topTrailing) {
            HStack(alignment: .top, spacing: 0) {
                completionButton

                VStack(alignment: .leading, spacing: 4) {
                    Text(task.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, titleTopInset)
                        .padding(.trailing, actionTarget)
                        .accessibilityHidden(true)

                    if presentation.hasMetadata || model.desktopBoardGrouping == .priority {
                        metadataRow
                    } else {
                        HStack(spacing: 0) {
                            scheduleLabel
                            Spacer(minLength: 0)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, BoardTaskCardLayout.horizontalPadding)
            .padding(.vertical, BoardTaskCardLayout.verticalPadding)
            .frame(maxWidth: .infinity, alignment: .topLeading)

            moreActionsMenu
                .opacity(showsMoreActions ? 1 : 0)
                .allowsHitTesting(showsMoreActions)
                .padding(.top, 2)
                .padding(.trailing, 2)
                .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: showsMoreActions)
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .kshiftBoardTaskCardSurface(isSelected: isSelected)
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .onHover { hovering in
            if reduceMotion {
                isHovering = hovering
            } else {
                withAnimation(.easeOut(duration: 0.12)) {
                    isHovering = hovering
                }
            }
        }
        .onTapGesture {
            if model.isTaskReadOnly {
                model.presentDetails(task)
            } else {
                openQuickEditor()
            }
        }
        .contextMenu {
            if model.isTaskReadOnly {
                Button("查看详情") { model.presentDetails(task) }
            } else {
                Button("编辑") { openQuickEditor() }
                Button("查看历史和详情") { model.presentDetails(task) }
                Menu("移动到") {
                    ForEach(model.desktopBoardGrouping.groups, id: \.self) { group in
                        Button(group.title) {
                            Swift.Task { await model.moveOnBoard(task, to: group) }
                        }
                        .disabled(group.contains(task))
                    }
                }
                Button(task.status == .done ? "标记为待处理" : "标记为已完成") {
                    Swift.Task { await model.toggleDone(task) }
                }
                Divider()
                Button("删除", role: .destructive) { model.requestDelete(task) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(task.title)，\(task.status.title)，\(task.priority.title)优先级")
        .accessibilityValue("负责人 \(assigneeNames)，计划 \(planDateLabel)，版本 \(task.version)\(presentation.showsNotes ? "，有备注" : "")")
        .accessibilityHint(model.isTaskReadOnly
            ? "打开只读任务详情"
            : "打开任务快速编辑浮层；使用“查看详情”打开任务详情")
        .accessibilityAction {
            if model.isTaskReadOnly {
                model.presentDetails(task)
            } else {
                openQuickEditor()
            }
        }
        .accessibilityAction(named: Text("查看详情")) {
            model.presentDetails(task)
        }
        .accessibilityIdentifier("task-\(task.id)")
        .taskEditorPopover(model: model, draft: $editDraft)
        .sheet(isPresented: $showsNotes) {
            NavigationStack {
                ScrollView {
                    KshiftMarkdownText(source: task.notes)
                        .padding()
                }
                .accessibilityIdentifier("board-task-notes")
                .navigationTitle("任务备注")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("关闭") { showsNotes = false }
                    }
                }
            }
            .frame(minWidth: 300, minHeight: 300)
        }
    }

    private func openQuickEditor() {
        guideRecorder?(.quickEdit)
        editDraft = model.editDraft(for: task)
    }

    private var presentation: BoardTaskCardPresentation {
        BoardTaskCardPresentation(
            task: task,
            columnAssigneeID: assigneeContext?.id,
            people: model.people
        )
    }

    private var actionTarget: CGFloat {
        BoardTaskCardLayout.actionTarget(
            isMacOSPointer: isMacOSPointerPresentation,
            isAccessibilitySize: dynamicTypeSize.isAccessibilitySize
        )
    }

    private var titleTopInset: CGFloat {
        BoardTaskCardLayout.titleTopInset(
            forLineHeight: isMacOSPointerPresentation
                ? scaledMacOSHeadlineLineHeight
                : scaledIOSHeadlineLineHeight,
            actionTarget: actionTarget
        )
    }

    private var isMacOSPointerPresentation: Bool {
        model.platformCapabilities.platform == .macOS && horizontalSizeClass == .regular
    }

    private var showsMoreActions: Bool {
        !isMacOSPointerPresentation || isHovering || isMoreActionsFocused
    }

    @ViewBuilder
    private var completionButton: some View {
        if model.isTaskReadOnly {
            completionIcon
                .accessibilityHidden(true)
        } else {
            Button {
                Swift.Task {
                    let completing = task.status != .done
                    await model.toggleDone(task)
                    if completing, model.task(withID: task.id)?.status == .done {
                        guideRecorder?(.completeTodo)
                    }
                }
            } label: {
                completionIcon
            }
            .buttonStyle(.plain)
            .accessibilityLabel(task.status == .done ? "标记为待处理" : "标记为已完成")
            .accessibilityHint("更新共享任务状态")
            .accessibilityIdentifier("toggle-task-\(task.id)")
        }
    }

    private var completionIcon: some View {
        Image(systemName: task.status == .done ? "checkmark.circle.fill" : "circle")
            .font(.system(size: 18, weight: .semibold))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(task.status == .done ? completionTint : .secondary)
            .frame(width: actionTarget, height: actionTarget)
            .contentShape(Rectangle())
    }

    @ViewBuilder
    private var metadataRow: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                metadataGroupingDetail
                scheduleLabel
                metadataAssigneeFixed
                metadataNotes
            }
            .fixedSize(horizontal: true, vertical: false)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    metadataGroupingDetail
                    scheduleLabel
                    Spacer(minLength: 0)
                }
                if !presentation.sharedAssigneeNames.isEmpty || presentation.showsNotes {
                    HStack(spacing: 6) {
                        metadataAssigneeFixed
                        metadataNotes
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder
    private var metadataGroupingDetail: some View {
        if model.desktopBoardGrouping == .priority {
            if task.status != .done {
                Text(task.status.title)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(task.status.tint)
                    .fixedSize()
            }
        } else if let priorityCode = presentation.priorityCode {
            priorityBadge(priorityCode)
        }
    }

    @ViewBuilder
    private var metadataAssigneeFixed: some View {
        if !presentation.sharedAssigneeNames.isEmpty {
            sharedAssigneeLabel
                .fixedSize(horizontal: true, vertical: false)
        }
    }

    @ViewBuilder
    private var metadataNotes: some View {
        if presentation.showsNotes {
            notesButton
        }
    }

    private func priorityBadge(_ code: String) -> some View {
        let urgent = presentation.priorityTone == .urgent
        return HStack(spacing: 3) {
            Image(systemName: "flag")
                .font(.system(size: 10, weight: .semibold))
                .symbolRenderingMode(.monochrome)

            Text(code)
                .font(.caption2.monospaced().weight(.semibold))
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
        }
        .foregroundStyle(urgent ? Color.red : Color.secondary)
        .padding(.horizontal, 7)
        .padding(.vertical, 4)
        .background(
            urgent
                ? Color.red.opacity(colorScheme == .dark ? 0.16 : 0.10)
                : Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06),
            in: Capsule(style: .continuous)
        )
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityHidden(true)
    }

    private var sharedAssigneeLabel: some View {
        Label(sharedAssigneeSummary, systemImage: "person.2")
            .font(.caption2.weight(.medium))
            .symbolRenderingMode(.monochrome)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .truncationMode(.tail)
            .accessibilityHidden(true)
    }

    private var sharedAssigneeSummary: String {
        let names = presentation.sharedAssigneeNames
        if names.isEmpty { return "" }
        if names.count <= 2 { return names.joined(separator: "、") }
        return "\(names[0]) 等 \(names.count) 人"
    }

    private var notesButton: some View {
        let target = actionTarget
        return Button {
            showsNotes = true
        } label: {
            Image(systemName: "note.text")
                .font(.system(size: 13, weight: .medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(.secondary)
                .frame(width: target, height: target)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("查看备注")
        .accessibilityLabel("查看备注")
        .accessibilityHint("打开任务备注")
        .accessibilityIdentifier("task-notes-\(task.id)")
    }

    private var moreActionsMenu: some View {
        Menu {
            if model.isTaskReadOnly {
                Button {
                    guideRecorder?(.quickEdit)
                    model.presentDetails(task)
                } label: {
                    Label("查看详情", systemImage: "eye")
                }
            } else {
                Button {
                    openQuickEditor()
                } label: {
                    Label("编辑", systemImage: "pencil")
                }
                Button {
                    guideRecorder?(.quickEdit)
                    model.presentDetails(task)
                } label: {
                    Label("查看历史和详情", systemImage: "clock")
                }
                Divider()
                Button(role: .destructive) {
                    model.requestDelete(task)
                } label: {
                    Label("删除", systemImage: "trash")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(.secondary)
                .frame(width: actionTarget, height: actionTarget)
                .background {
                    if isMacOSPointerPresentation && isHovering {
                        Circle()
                            .fill(Color.primary.opacity(0.07))
                            .frame(width: 24, height: 24)
                    }
                }
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .focused($isMoreActionsFocused)
        .accessibilityLabel("任务操作")
    }

    private var completionTint: Color {
        colorScheme == .dark ? Color(hex: "#5FDD8B") : Color(hex: "#116B2C")
    }

    private var scheduleLabel: some View {
        Label(
            isOverdue ? "\(planDateLabel) 逾期" : planDateLabel,
            systemImage: "calendar"
        )
        .font(.caption2.monospacedDigit())
        .symbolRenderingMode(.monochrome)
        .foregroundStyle(isOverdue ? Color.orange : Color.secondary)
        .lineLimit(1)
        .truncationMode(.tail)
        .fixedSize(horizontal: true, vertical: false)
        .accessibilityHidden(true)
    }

    private var planDateLabel: String {
        guard let startDate = KshiftDate.date(
            from: task.scheduleStartDate,
            calendar: model.projectCalendar
        ), let dueDate = KshiftDate.date(
            from: task.scheduleEndDate,
            calendar: model.projectCalendar
        ) else {
            return task.scheduleEndDate
        }

        let style = Date.FormatStyle(timeZone: model.projectTimeZone)
            .month(.abbreviated)
            .day()
        if model.projectCalendar.isDate(startDate, inSameDayAs: dueDate) {
            return dueDate.formatted(style)
        }
        return "\(startDate.formatted(style))–\(dueDate.formatted(style))"
    }

    private var isOverdue: Bool {
        task.status != .done && task.scheduleEndDate < model.workItemToday
    }

    private var assigneeNames: String {
        task.assigneeIDs.isEmpty ? "未分配" : model.assigneeNames(for: task)
    }
}

struct AssigneeAvatarStack: View {
    let people: [Person]
    let size: CGFloat

    var body: some View {
        if people.isEmpty {
            PersonAvatar(
                person: Person(id: "unassigned", name: "未分配", initials: "—", colorHex: "#8E8E93"),
                size: size
            )
        } else {
            HStack(spacing: -6) {
                ForEach(Array(people.prefix(3))) { person in
                    PersonAvatar(person: person, size: size)
                }
                if people.count > 3 {
                    Text("+\(people.count - 3)")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 8)
                }
            }
        }
    }
}

struct CompactTaskRow: View {
    @ObservedObject var model: AppModel
    let task: TaskItem
    @State private var editDraft: TaskDraft?

    var body: some View {
        Button {
            if model.isReadOnlyAggregate {
                model.presentDetails(task)
            } else {
                editDraft = model.editDraft(for: task)
            }
        } label: {
            HStack {
                Image(systemName: task.status.symbol)
                    .foregroundStyle(task.status.tint)
                Text(task.title)
                    .lineLimit(1)
                Spacer()
                Text(task.priority.title)
                    .font(.caption)
                    .foregroundStyle(task.priority.tint)
            }
            .padding(.vertical, 7)
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button("查看历史和详情") { model.presentDetails(task) }
        }
        .accessibilityHint(model.isReadOnlyAggregate ? "打开只读任务详情" : "编辑任务")
        .accessibilityIdentifier("compact-task-\(task.id)")
        .taskEditorPopover(model: model, draft: $editDraft)
    }
}
