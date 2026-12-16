import KshiftCore
import SwiftUI

enum BoardTaskCardPriorityTone: Equatable {
    case neutral
    case urgent
}

struct BoardTaskCardStatusPresentation: Equatable {
    enum Tone: Equatable {
        case progress
        case blocked
    }

    let title: String
    let tone: Tone
}

struct BoardTaskCardPresentation: Equatable {
    let priorityCode: String?
    let priorityTone: BoardTaskCardPriorityTone
    let status: BoardTaskCardStatusPresentation?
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

        switch task.status {
        case .inProgress:
            status = BoardTaskCardStatusPresentation(title: task.status.title, tone: .progress)
        case .blocked:
            status = BoardTaskCardStatusPresentation(title: task.status.title, tone: .blocked)
        case .todo, .done:
            status = nil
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
        priorityCode != nil || status != nil || showsNotes || !sharedAssigneeNames.isEmpty
    }
}

enum BoardTaskCardLayout {
    static let hitTarget: CGFloat = 44
    static let defaultTitleLineHeight: CGFloat = 22
    static let horizontalPadding: CGFloat = 10
    static let verticalPadding: CGFloat = 8
    static let trailingActionInset: CGFloat = 44

    static func titleTopInset(forLineHeight lineHeight: CGFloat) -> CGFloat {
        max(0, (hitTarget - lineHeight) / 2)
    }
}

struct TaskCard: View {
    @ObservedObject var model: AppModel
    let task: TaskItem
    let isSelected: Bool
    let assigneeContext: Person?

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .headline) private var titleLineHeight: CGFloat = BoardTaskCardLayout.defaultTitleLineHeight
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

    var body: some View {
        ZStack(alignment: .topTrailing) {
            HStack(alignment: .top, spacing: 0) {
                completionButton

                VStack(alignment: .leading, spacing: 4) {
                    Text(task.title)
                        .font(.headline)
                        .strikethrough(task.status == .done)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, titleTopInset)
                        .padding(.trailing, BoardTaskCardLayout.trailingActionInset)
                        .accessibilityHidden(true)

                    if presentation.hasMetadata {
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
            model.presentDetails(task)
        }
        .draggable(task.id)
        .contextMenu {
            Button("编辑") { editDraft = model.editDraft(for: task) }
            Button("查看历史和详情") { model.presentDetails(task) }
            Menu("移动到") {
                ForEach(TaskStatus.allCases) { status in
                    Button(status.title) {
                        Swift.Task { await model.setStatus(task, to: status) }
                    }
                    .disabled(task.status == status)
                }
            }
            Button(task.status == .done ? "标记为待处理" : "标记为已完成") {
                Swift.Task { await model.toggleDone(task) }
            }
            Divider()
            Button("删除", role: .destructive) { model.requestDelete(task) }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(task.title)，\(task.status.title)，\(task.priority.title)优先级")
        .accessibilityValue("负责人 \(assigneeNames)，计划 \(planDateLabel)，版本 \(task.version)\(presentation.showsNotes ? "，有备注" : "")")
        .accessibilityHint("打开任务详情")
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

    private var presentation: BoardTaskCardPresentation {
        BoardTaskCardPresentation(
            task: task,
            columnAssigneeID: assigneeContext?.id,
            people: model.people
        )
    }

    private var titleTopInset: CGFloat {
        BoardTaskCardLayout.titleTopInset(forLineHeight: titleLineHeight)
    }

    private var isMacOSPointerPresentation: Bool {
        model.platformCapabilities.platform == .macOS
    }

    private var showsMoreActions: Bool {
        !isMacOSPointerPresentation || isHovering || isMoreActionsFocused
    }

    private var completionButton: some View {
        Button {
            Swift.Task { await model.toggleDone(task) }
        } label: {
            Image(systemName: task.status == .done ? "checkmark.circle.fill" : "circle")
                .font(.system(size: 18, weight: .semibold))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(task.status == .done ? completionTint : .secondary)
                .frame(width: BoardTaskCardLayout.hitTarget, height: BoardTaskCardLayout.hitTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(task.status == .done ? "标记为待处理" : "标记为已完成")
        .accessibilityHint("更新共享任务状态")
        .accessibilityIdentifier("toggle-task-\(task.id)")
    }

    @ViewBuilder
    private var metadataRow: some View {
        HStack(spacing: 6) {
            if let priorityCode = presentation.priorityCode {
                priorityBadge(priorityCode)
            }

            if let status = presentation.status {
                statusLabel(status)
            }

            scheduleLabel

            if !presentation.sharedAssigneeNames.isEmpty {
                Label(
                    presentation.sharedAssigneeNames.joined(separator: "、"),
                    systemImage: "person.2"
                )
                .font(.caption2.weight(.medium))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .accessibilityHidden(true)
            }

            if presentation.showsNotes {
                notesButton
            }

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func priorityBadge(_ code: String) -> some View {
        let urgent = presentation.priorityTone == .urgent
        return HStack(spacing: 3) {
            Image(systemName: "flag")
                .font(.system(size: 10, weight: .semibold))
                .symbolRenderingMode(.monochrome)

            Text(code)
                .font(.caption2.monospaced().weight(.semibold))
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
        .accessibilityHidden(true)
    }

    private func statusLabel(_ status: BoardTaskCardStatusPresentation) -> some View {
        Text(status.title)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(status.tone == .blocked ? Color.orange : Color.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(
                status.tone == .blocked
                    ? Color.orange.opacity(colorScheme == .dark ? 0.16 : 0.10)
                    : Color.primary.opacity(colorScheme == .dark ? 0.08 : 0.06),
                in: Capsule(style: .continuous)
            )
            .accessibilityHidden(true)
    }

    private var notesButton: some View {
        Button {
            showsNotes = true
        } label: {
            Image(systemName: "note.text")
                .font(.system(size: 13, weight: .semibold))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(.secondary)
                .frame(
                    width: BoardTaskCardLayout.hitTarget,
                    height: BoardTaskCardLayout.hitTarget,
                    alignment: .leading
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("查看备注")
        .accessibilityIdentifier("task-notes-\(task.id)")
    }

    private var moreActionsMenu: some View {
        Menu {
            Button {
                editDraft = model.editDraft(for: task)
            } label: {
                Label("编辑", systemImage: "pencil")
            }
            Button {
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
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .semibold))
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(.secondary)
                .frame(width: BoardTaskCardLayout.hitTarget, height: BoardTaskCardLayout.hitTarget)
                .background {
                    if isMacOSPointerPresentation && isHovering {
                        Circle().fill(Color.primary.opacity(0.07))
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
            editDraft = model.editDraft(for: task)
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
        .accessibilityHint("编辑任务")
        .accessibilityIdentifier("compact-task-\(task.id)")
        .taskEditorPopover(model: model, draft: $editDraft)
    }
}
