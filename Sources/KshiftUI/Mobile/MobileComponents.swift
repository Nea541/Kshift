import KshiftCore
import SwiftUI

enum MobileTaskMetadataStyle {
    case schedule
    case list
    case board
    case quadrant
}

struct MobileGroupedPageBackground: View {
    var body: some View {
        Rectangle().fill(.background.secondary)
    }
}

struct MobileEmptyState: View {
    @ObservedObject var model: AppModel
    let title: String
    let symbol: String

    var body: some View {
        if model.isLoading {
            ProgressView("正在刷新…")
        } else if !model.searchText.isEmpty {
            ContentUnavailableView {
                Label("没有匹配的任务", systemImage: "magnifyingglass")
            } description: {
                Text(model.filter.isActive ? "当前还应用了筛选条件。" : "试试其他关键词。")
            } actions: {
                Button { model.searchText = "" } label: {
                    Text("清除搜索").frame(minHeight: 44).contentShape(Rectangle())
                }
                .accessibilityIdentifier("mobile-empty-clear-search")
                if model.filter.isActive { clearFilterButton }
            }
        } else if model.filter.isActive {
            ContentUnavailableView {
                Label("没有符合筛选条件的任务", systemImage: "line.3.horizontal.decrease")
            } actions: {
                clearFilterButton
            }
        } else {
            ContentUnavailableView {
                Label(title, systemImage: symbol)
            } description: {
                if !model.isTaskReadOnly {
                    Text(model.viewMode == .board ? "轻点右下角的加号新建任务" : "轻点右上角的加号新建任务")
                }
            }
        }
    }
    private var clearFilterButton: some View {
        Button { model.filter.reset() } label: {
            Text("清除筛选").frame(minHeight: 44).contentShape(Rectangle())
        }
        .accessibilityIdentifier("mobile-empty-clear-filters")
    }
}

struct MobileTaskRow: View {
    @ObservedObject var model: AppModel
    let task: TaskItem
    var metadataStyle: MobileTaskMetadataStyle = .board
    var showsTrailingMenu: Bool = false
    var sectionID: String?

    // A single task may occur on multiple days or under multiple assignees.
    private var rowID: String {
        sectionID.map { "\(task.id)-\($0)" } ?? task.id
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.locale) private var locale

    @State private var changingStatus = false
    private var isDone: Bool { task.status == .done }
    private var completionTitle: String { isDone ? "恢复待处理" : "完成" }

    private func toggleCompletion() {
        guard !model.isTaskReadOnly, !changingStatus else { return }
        changingStatus = true
        Swift.Task {
            defer { changingStatus = false }
            await model.toggleDone(task)
        }
    }

    @ScaledMetric(relativeTo: .subheadline) private var quadrantFont: CGFloat = 14

    var body: some View {
        if metadataStyle == .quadrant {
            quadrantRow
        } else {
            fullRow
        }
    }

    /// Only the checkbox changes completion. The title opens the existing editor.
    private var quadrantRow: some View {
        HStack(alignment: .top, spacing: 0) {
            if model.isTaskReadOnly {
                square
                    .frame(width: 44, height: 44, alignment: .top)
                    .accessibilityHidden(true)
            } else {
                Button(action: toggleCompletion) {
                    if changingStatus {
                        ProgressView().controlSize(.small).frame(width: 44, height: 44)
                    } else {
                        square
                            .frame(width: 44, height: 44, alignment: .top)
                            .contentShape(Rectangle())
                    }
                }
                .buttonStyle(.plain)
                .disabled(changingStatus)
                .accessibilityLabel(isDone ? "标记为待处理" : "标记为已完成")
                .accessibilityValue("\(task.title)，\(task.status.title)")
                .accessibilityIdentifier("mobile-task-status-\(rowID)")
            }
            Button { model.presentDetails(task) } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(task.title)
                        .font(.system(size: quadrantFont, weight: .medium))
                        .foregroundStyle(isDone ? Color.secondary : Color.primary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if !isDone, !task.dueDate.isEmpty,
                       task.dueDate < KshiftDate.isoString(from: model.projectToday, calendar: model.projectCalendar),
                       let due = KshiftDate.date(from: task.dueDate, calendar: model.projectCalendar) {
                        Text(due.formatted(Date.FormatStyle(locale: locale, timeZone: model.projectTimeZone).month().day()))
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.red)
                    }
                }
                .multilineTextAlignment(.leading)
                .padding(.trailing, 8)
                .padding(.vertical, 5)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityHint("打开任务详情")
            .accessibilityIdentifier("mobile-task-row-\(rowID)")
        }
        .mobileContextMenu { rowActions }
    }

    private var square: some View {
        let tint = task.priority == .low ? Color.secondary : task.priority.boardStyle.tint
        let shape = RoundedRectangle(cornerRadius: 4, style: .continuous)
        return ZStack {
            if isDone {
                shape.fill(Color.secondary.opacity(0.35))
                Image(systemName: "checkmark")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.white)
            } else {
                shape.strokeBorder(tint, lineWidth: 1.5)
            }
        }
        .frame(width: 15, height: 15)
        .padding(.top, max(6, quadrantFont * 0.6 - 2))
    }

    private var fullRow: some View {
        let metadata = metadataLine
        return HStack(spacing: 4) {
            RoundedRectangle(cornerRadius: 1.5)
                .fill(task.priority.tint)
                .frame(width: 3, height: 30)
                .accessibilityHidden(true)

            statusControl

            Button {
                model.presentDetails(task)
            } label: {
                VStack(alignment: .leading, spacing: 3) {
                    Text(task.title)
                        .font(.body)
                        .foregroundStyle(Color.primary.opacity(isDone ? 0.68 : 1))
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: true)

                    if !metadata.isEmpty || hasNotes {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            Text(metadata)
                                .fixedSize(horizontal: false, vertical: true)
                            if hasNotes {
                                Image(systemName: "note.text")
                                    .accessibilityHidden(true)
                            }
                        }
                        .font(.footnote)
                        .foregroundStyle(Color.primary.opacity(0.68))
                        .multilineTextAlignment(.leading)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(accessibilityLabel)
            .accessibilityHint("打开任务详情")
            .accessibilityIdentifier("mobile-task-row-\(rowID)")

            if showsTrailingMenu, !model.isTaskReadOnly {
                taskMenu
            }
        }
        .padding(.vertical, 6)
        .padding(.leading, 10)
        .padding(.trailing, showsTrailingMenu ? 2 : 12)
        .frame(minHeight: 56)
        .listRowInsets(EdgeInsets())
        .contentShape(Rectangle())
        .mobileContextMenu { rowActions }
        .swipeActions(edge: .leading, allowsFullSwipe: true) {
            if !model.isTaskReadOnly {
                Button(completionTitle, systemImage: isDone ? "arrow.uturn.backward" : "checkmark") {
                    toggleCompletion()
                }
                .tint(isDone ? .orange : .green)
                .disabled(changingStatus)
                .accessibilityIdentifier("mobile-swipe-complete-\(rowID)")
            }
        }
        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
            if !model.isTaskReadOnly {
                Button("删除", systemImage: "trash", role: .destructive) {
                    model.requestDelete(task)
                }
                .tint(.red)
                .accessibilityIdentifier("mobile-swipe-delete-\(rowID)")
                Button("编辑", systemImage: "pencil") { model.presentDetails(task) }
                    .tint(.accentColor)
                    .accessibilityIdentifier("mobile-swipe-edit-\(rowID)")
            }
        }
    }

    @ViewBuilder
    private var rowActions: some View {
        MobileActionButton("打开详情", systemImage: "doc.text") { model.presentDetails(task) }
        if !model.isTaskReadOnly {
            Section("更改状态") {
                ForEach(TaskStatus.allCases) { status in
                    MobileActionButton {
                        Swift.Task { await model.setStatus(task, to: status) }
                    } label: {
                        Label(status.title, systemImage: status == task.status ? "checkmark" : status.symbol)
                    }
                    .disabled(status == task.status || changingStatus)
                    .accessibilityIdentifier("mobile-set-\(rowID)-\(status.rawValue)")
                }
            }
            Divider()
            MobileActionButton("删除", systemImage: "trash", role: .destructive) { model.requestDelete(task) }
        }
    }

    @ViewBuilder
    private var statusControl: some View {
        if model.isTaskReadOnly {
            Image(systemName: task.status.symbol)
                .font(.body)
                .foregroundStyle(task.status.tint)
                .frame(width: 44, height: 44)
                .accessibilityHidden(true)
        } else {
            Button(action: toggleCompletion) {
                Group {
                    if changingStatus {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: task.status.symbol)
                            .font(.title3)
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                            .foregroundStyle(task.status.tint)
                    }
                }
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(changingStatus)
            .help(isDone ? "标记为待处理" : "标记为已完成")
            .accessibilityLabel(isDone ? "标记为待处理" : "标记为已完成")
            .accessibilityValue("\(task.title)，\(task.status.title)")
            .accessibilityIdentifier("mobile-task-status-\(rowID)")
            .animation(reduceMotion ? nil : .snappy(duration: 0.18), value: task.status)
        }
    }

    private var taskMenu: some View {
        MobileMenu("任务操作") {
            rowActions
        } label: {
            Image(systemName: "ellipsis")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityLabel("更多操作，\(task.title)")
        .accessibilityIdentifier("mobile-task-more-\(rowID)")
    }

    private var hasNotes: Bool {
        !task.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var metadataLine: String {
        var parts: [String] = []
        if metadataStyle == .board && sectionID == nil { parts.append(task.priority.code) }
        let dateLabel = scheduleDateLabel
        let whenText = timeLabel
        if metadataStyle != .list || whenText == nil || (sectionID == nil &&
            task.timeBlockDate != KshiftDate.isoString(from: model.projectToday, calendar: model.projectCalendar)) {
            if !dateLabel.isEmpty { parts.append(dateLabel) }
        }
        if let whenText { parts.append(whenText) }

        if model.isReadOnlyAggregate, let project = model.aggregateProjectLookup[task.projectID] {
            parts.append(project.name)
        }
        if metadataStyle != .schedule, model.people.count > 1, let first = task.assigneeIDs.first {
            let name = model.actorName(for: first)
            parts.append(task.assigneeIDs.count == 1 ? name : "\(name) 等 \(task.assigneeIDs.count) 人")
        }

        return parts.joined(separator: " · ")
    }

    private var scheduleDateLabel: String {
        let calendar = model.projectCalendar
        let style = Date.FormatStyle(locale: locale, timeZone: model.projectTimeZone).month(.abbreviated).day()
        guard let start = KshiftDate.date(from: task.scheduleStartDate, calendar: calendar) else {
            return task.scheduleStartDate
        }
        guard let end = KshiftDate.date(from: task.scheduleEndDate, calendar: calendar),
              !calendar.isDate(start, inSameDayAs: end)
        else {
            return start.formatted(style)
        }
        if calendar.component(.month, from: start) == calendar.component(.month, from: end) {
            let day = calendar.component(.day, from: end)
            return "\(start.formatted(style))–\(day)"
        }
        return "\(start.formatted(style))–\(end.formatted(style))"
    }

    private var timeLabel: String? {
        guard let block = task.timeBlock else { return nil }
        let start = block.startMinute
        let end = start + block.durationMinutes
        let endLabel = end > 1440
            ? "次日 " + PlannerCalendarTimeLayout.clockLabel(end - 1440)
            : PlannerCalendarTimeLayout.clockLabel(end)
        return "\(PlannerCalendarTimeLayout.clockLabel(start))–\(endLabel)"
    }

    private var accessibilityLabel: String {
        [task.title, task.status.title, "\(task.priority.title)优先级", metadataLine, hasNotes ? "有备注" : ""]
            .filter { !$0.isEmpty }
            .joined(separator: "，")
    }
}

/// Keep the date legible when the controls and the full range no longer fit on one line.
struct MobileDateNavigation<MenuContent: View>: View {
    let title: String
    let range: [Date]
    let today: Date
    @Binding var selection: Date
    let calendar: Calendar
    let identifier: String
    let onStep: (Int) -> Void
    let onToday: () -> Void
    @ViewBuilder let presentationMenu: MenuContent

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 0) {
                dateButton.fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 4)
                controls
            }
            VStack(alignment: .leading, spacing: 4) {
                dateButton
                controls
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("\(identifier)-toolbar")
    }

    @Environment(\.locale) private var locale

    private var compactTitle: String {
        let style = Date.FormatStyle(locale: locale, timeZone: calendar.timeZone).month(.abbreviated).day()
        if range.count == 1 { return selection.formatted(style.weekday(.abbreviated)) }
        guard (2...14).contains(range.count), let first = range.first, let last = range.last else { return title }
        return "\(first.formatted(style)) – \(last.formatted(style))"
    }

    private var dateButton: some View {
        MobileRangeDatePickerButton(
            title: compactTitle, selection: $selection, calendar: calendar, today: today, identifier: "\(identifier)-date-picker"
        )
    }

    private var controls: some View {
        HStack(spacing: 4) {
            stepButton(-1)
            Button(action: onToday) {
                Text("今天")
                    .font(.body.weight(.medium))
                    .fixedSize()
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityIdentifier("\(identifier)-today")
            stepButton(1)
            presentationMenu
        }
        .buttonStyle(.plain)
        .foregroundStyle(Color.accentColor)
    }

    private func stepButton(_ offset: Int) -> some View {
        Button { onStep(offset) } label: {
            Image(systemName: offset < 0 ? "chevron.backward" : "chevron.forward")
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(offset < 0 ? "上一周期" : "下一周期")
        .accessibilityIdentifier("\(identifier)-\(offset < 0 ? "previous" : "next")")
    }
}

struct MobileRangeDatePickerButton: View {
    let title: String
    @Binding var selection: Date
    let calendar: Calendar
    let today: Date
    let identifier: String
    @Environment(\.locale) private var locale
    @State private var isPresentingCalendar = false

    private var spokenDate: Text {
        Text(verbatim: ProjectDatePickerPresentation.dateLabel(
            selection,
            calendar: calendar,
            locale: locale
        ))
    }

    var body: some View {
        Button {
            isPresentingCalendar = true
        } label: {
            HStack(spacing: 4) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("选择日期")
        .accessibilityValue(spokenDate)
        .accessibilityHint("打开日历")
        .accessibilityIdentifier(identifier)
        .mobilePopover(isPresented: $isPresentingCalendar, title: "选择日期", arrowEdge: .bottom) {
            MobileDateGrid(
                selection: $selection,
                calendar: calendar,
                identifier: "\(identifier)-calendar",
                today: today,
                onSelection: { isPresentingCalendar = false }
            ) {
                DatePicker(title, selection: $selection, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .modifier(ProjectDatePickerPresentation(
                        date: selection,
                        calendar: calendar,
                        usesMacProjectCalendar: true,
                        isPlaceholder: false
                    ))
                    .environment(\.calendar, calendar)
                    .environment(\.timeZone, calendar.timeZone)
                    .padding(12)
                    .accessibilityIdentifier("\(identifier)-calendar")
                    .presentationCompactAdaptation(.popover)
            }
        }
        .onChange(of: selection) { _, _ in
            isPresentingCalendar = false
        }
    }
}

/// Four context actions. The page switch and keyboard button never move.
struct MobileInputToolbar<Primary: View, Secondary: View>: View {
    let onDismiss: () -> Void
    var closesEditor = false
    @ViewBuilder var primary: Primary
    @ViewBuilder var secondary: Secondary
    @State private var expanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 1) {
            if expanded {
                secondary
            } else {
                primary
            }

            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.15)) {
                    expanded.toggle()
                }
            } label: {
                Image(systemName: expanded ? "chevron.backward" : "ellipsis")
                    .font(.title3)
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .foregroundStyle(expanded ? Color.accentColor : Color.secondary)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel(expanded ? "返回常用工具" : "更多工具")
            .accessibilityIdentifier(expanded ? "mobile-keyboard-back" : "mobile-keyboard-more-menu")

            Spacer(minLength: 0)
            if closesEditor {
                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel("取消编辑")
                .accessibilityIdentifier("close-quick-composer")
            } else {
                MobileKeyboardDismissButton(action: onDismiss)
            }
        }
        .menuIndicator(.hidden)
        .buttonStyle(.plain)
        .padding(.leading, 5)
        .frame(height: 52)
        .accessibilityElement(children: .contain)
    }
}

struct MobileKeyboardDismissButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "keyboard.chevron.compact.down")
                .foregroundStyle(.secondary)
                .font(.body)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("收起键盘")
        .accessibilityIdentifier("mobile-input-dismiss-keyboard")
    }
}

/// The same actions live in the system navigation bar on iOS and inside
/// the content area when a Mac window is using the compact layout.
struct MobileBarAction: View {
    let title: String
    let identifier: String
    var disabled = false
    let perform: () -> Void

    var body: some View {
        Button(action: perform) {
            Text(title)
                .lineLimit(1)
                .fixedSize()
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .disabled(disabled)
        .accessibilityIdentifier(identifier)
    }
}

struct MobileUtilityBar: View {
    let title: String
    var leading: MobileBarAction?
    let trailing: MobileBarAction

    var body: some View {
        HStack(spacing: 6) {
            Group {
                if let leading {
                    leading
                } else {
                    Color.clear.frame(width: 44, height: 44).accessibilityHidden(true)
                }
            }
            Text(title)
                .font(.headline)
                .foregroundStyle(Color.primary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)
            trailing.font(.body.weight(.semibold))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 4)
        .buttonStyle(.plain)
        .foregroundStyle(Color.accentColor)
        .accessibilityElement(children: .contain)
    }
}

struct MobileUtilityPage<Content: View>: View {
    let title: String
    let isMac: Bool
    var leading: MobileBarAction?
    let trailing: MobileBarAction
    @ViewBuilder var content: Content

    var body: some View {
        if isMac {
            VStack(spacing: 0) {
                MobileUtilityBar(title: title, leading: leading, trailing: trailing)
                content
            }
            .frame(idealWidth: 402, idealHeight: 610)
        } else {
            NavigationStack {
                content
                    .navigationTitle(title)
                    .toolbarTitleDisplayMode(.inline)
                    .toolbar {
                        if let leading {
                            ToolbarItem(placement: .cancellationAction) { leading }
                        }
                        ToolbarItem(placement: .confirmationAction) { trailing }
                    }
            }
        }
    }
}

struct MobileWorkspaceIdentity: View {
    let workspace: Workspace
    let role: WorkspaceRole?
    var compact = false

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: workspace.kind == .personal ? "person.fill" : "person.2.fill")
                .font(compact ? .body : .title2)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .foregroundStyle(.white)
                .frame(width: compact ? 36 : 48, height: compact ? 36 : 48)
                .background(Color(hex: workspace.colorHex), in: RoundedRectangle(cornerRadius: compact ? 10 : 14))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(workspace.name)
                    .font(compact ? .body.weight(.medium) : .title3.weight(.semibold))
                    .foregroundStyle(.primary)
                ViewThatFits(in: .horizontal) {
                    Text("\(workspace.kind.title) · \(role?.title ?? "角色未知")")
                        .fixedSize()
                    VStack(alignment: .leading, spacing: 2) {
                        Text(workspace.kind.title)
                        Text(role?.title ?? "角色未知")
                    }
                }
                .font(.subheadline)
                .foregroundStyle(.secondary)
            }
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
        }
        .frame(minHeight: 44, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
