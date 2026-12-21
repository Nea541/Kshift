import KshiftCore
import SwiftUI

enum TaskEditorPresentation {
    case sheet
    case popover
    case anchoredPopover
}

private enum TaskEditorLayoutMode: String, CaseIterable, Identifiable {
    case compact
    case detail

    var id: String { rawValue }

    var title: String {
        switch self {
        case .compact: "简约"
        case .detail: "详情"
        }
    }

    var subtitle: String {
        switch self {
        case .compact: "核心字段"
        case .detail: "专注描述"
        }
    }
}

private enum TaskEditorScheduleLayout {
    case stacked
    case inline
}

struct TaskEditorView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .callout) private var macOSFormLabelWidth: CGFloat = 52
    @ScaledMetric(relativeTo: .callout) private var macOSShortFormLabelWidth: CGFloat = 32
    @ScaledMetric(relativeTo: .callout) private var iOSFormLabelWidth: CGFloat = 76
    @ScaledMetric(relativeTo: .callout) private var iOSShortFormLabelWidth: CGFloat = 40
    @State private var draft: TaskDraft
    @State private var markdownMode: MarkdownViewMode
    @State private var tagInput = ""
    @State private var validationMessage: String?
    @State private var isSaving = false
    @State private var layoutMode: TaskEditorLayoutMode = .compact
    @State private var isShowingHistory = false
    @State private var isDuplicating = false
    @State private var rememberedTimeBlock: TaskTimeBlock?
    private let presentation: TaskEditorPresentation

    init(
        model: AppModel,
        initialDraft: TaskDraft,
        presentation: TaskEditorPresentation = .sheet
    ) {
        self.model = model
        self.presentation = presentation
        _draft = State(initialValue: initialDraft)
        _markdownMode = State(initialValue: .livePreview)
        _rememberedTimeBlock = State(initialValue: initialDraft.timeBlock)
    }

    var body: some View {
        switch presentation {
        case .sheet:
            sheetBody
        case .popover, .anchoredPopover:
            popoverBody
        }
    }

    private var titleInput: some View {
        TextField(
            "任务标题",
            text: $draft.title,
            prompt: Text("任务标题"),
            axis: .vertical
        )
        .textFieldStyle(.plain)
        .labelsHidden()
        .lineLimit(1...3)
        .accessibilityLabel("任务标题")
        .accessibilityIdentifier("task-title")
    }

    private var sheetLayoutControl: some View {
        Picker("编辑模式", selection: Binding(
            get: { layoutMode },
            set: { nextMode in
                if reduceMotion {
                    layoutMode = nextMode
                } else {
                    withAnimation(.snappy(duration: 0.24)) {
                        layoutMode = nextMode
                    }
                }
            }
        )) {
            ForEach(TaskEditorLayoutMode.allCases) { mode in
                Text(mode.title).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        .frame(width: 144)
        .tint(.gray)
        .accessibilityLabel("任务编辑模式")
        .accessibilityIdentifier("task-editor-layout-mode")
    }

    private var classicTitlebar: some View {
        ZStack {
            titlebarDragSurface

            Text(titleText)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .frame(maxWidth: 280)
                .allowsHitTesting(false)
                .accessibilityIdentifier("task-detail")

            HStack(spacing: 12) {
                ClassicTitlebarCloseButton(action: dismiss.callAsFunction)
                .accessibilityIdentifier("close-task-editor")

                Spacer(minLength: 0)

                sheetLayoutControl
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 52)
        .background(.bar)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(.separator.opacity(0.75))
                .frame(height: 0.5)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("任务详情标题栏")
        .accessibilityIdentifier("task-panel-titlebar")
    }

    private var titlebarDragSurface: some View {
#if canImport(AppKit)
        Color.clear
            .contentShape(Rectangle())
            .gesture(WindowDragGesture())
#else
        Color.clear
#endif
    }

    private var compactSheetContent: some View {
        taskEditorForm(
            paneHeight: markdownPaneHeight,
            scheduleLayout: usesStackedFormRows ? .stacked : .inline
        )
    }

    private var popoverFormContent: some View {
        taskEditorForm(
            paneHeight: 96,
            scheduleLayout: usesStackedFormRows ? .stacked : .inline,
            showsValidationMessage: false
        )
    }

    private func taskEditorForm(
        paneHeight: CGFloat,
        scheduleLayout: TaskEditorScheduleLayout,
        showsValidationMessage: Bool = true
    ) -> some View {
        Form {
            Section {
                titleInput
                    .font(.title2.weight(.semibold))
                    .textFieldStyle(.plain)
                    .padding(.vertical, 4)
                descriptionWorkspace(paneHeight: paneHeight)
            }

            Section {
                if scheduleLayout == .stacked {
                    priorityFormRow
                    statusFormRow
                } else {
                    priorityStatusRow
                }
            }

            Section {
                assigneeFormRow
                allDayFormRow
                eventStartFormRow
                eventEndFormRow
            }

            Section("标签") {
                TaskTagEditor(tags: $draft.tags, input: $tagInput, showsContainer: false)
            }

            if model.conflict != nil || (showsValidationMessage && validationMessage != nil) {
                Section {
                    if showsValidationMessage {
                        editorStatusMessages
                    } else if let conflict = model.conflict {
                        ConflictInlineView(model: model, notice: conflict, dismiss: dismiss.callAsFunction)
                    }
                }
            }

            if draft.taskID != nil, let recentHistoryText {
                Section("最近历史") {
                    Text(recentHistoryText)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .accessibilityIdentifier("task-detail-history-summary")
                }
            }
        }
        .formStyle(.grouped)
        .labeledContentStyle(ClassicTaskFormRowStyle(labelWidth: formPrimaryLabelWidth))
        .scrollContentBackground(.hidden)
        .background(.background)
        .accessibilityIdentifier("task-editor-form")
    }

    private func descriptionWorkspace(paneHeight: CGFloat) -> some View {
        MarkdownEditorView(
            text: $draft.notes,
            mode: $markdownMode,
            title: "描述",
            paneHeight: paneHeight,
            showsBackground: false,
            modeControlStyle: model.platformCapabilities.platform == .macOS ? .menu : .segmented,
            toolbarMetrics: model.platformCapabilities.platform == .macOS ? .pointer : .touch,
            headerLeadingInset: 8
        )
    }

    private var priorityFormRow: some View {
        LabeledContent("优先级") {
            priorityPicker
        }
    }

    private var priorityPicker: some View {
        TaskPrioritySegmentedControl(
            selection: $draft.priority,
            priorities: orderedPriorities,
            usesExpandedTouchTarget: model.platformCapabilities.platform == .iOS || isCompactWidth
        )
        .fixedSize()
    }

    private var statusFormRow: some View {
        LabeledContent("状态") {
            statusPicker
        }
    }

    private var statusPicker: some View {
        TaskStatusSegmentedControl(
            selection: $draft.status,
            statuses: orderedStatuses,
            usesExpandedTouchTarget: model.platformCapabilities.platform == .iOS || isCompactWidth
        )
        .fixedSize()
    }

    private var priorityStatusRow: some View {
        HStack(alignment: .center, spacing: 20) {
            classicInlineField("优先级", labelWidth: formPrimaryLabelWidth) {
                priorityPicker
            }
            classicInlineField("状态", labelWidth: formShortLabelWidth) {
                statusPicker
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var formPrimaryLabelWidth: CGFloat {
        model.platformCapabilities.platform == .macOS ? macOSFormLabelWidth : iOSFormLabelWidth
    }

    private var formShortLabelWidth: CGFloat {
        model.platformCapabilities.platform == .macOS ? macOSShortFormLabelWidth : iOSShortFormLabelWidth
    }

    private func classicInlineField<Content: View>(
        _ title: String,
        labelWidth: CGFloat,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Text(title)
                .font(.callout)
                .foregroundStyle(.primary)
                .lineLimit(1)
                .multilineTextAlignment(.leading)
                .frame(width: labelWidth, alignment: .leading)
            content()
        }
    }

    private var assigneeFormRow: some View {
        LabeledContent("负责人") {
            Menu {
                Button {
                    draft.assigneeIDs.removeAll()
                } label: {
                    Label(
                        "未分配",
                        systemImage: draft.assigneeIDs.isEmpty
                            ? "checkmark"
                            : "person.crop.circle.badge.questionmark"
                    )
                }
                ForEach(model.people) { person in
                    Button {
                        toggleAssignee(person.id)
                    } label: {
                        Label(
                            person.name,
                            systemImage: draft.assigneeIDs.contains(person.id)
                                ? "checkmark.circle.fill"
                                : "circle"
                        )
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    assigneePickerAvatar
                    Text(assigneeSummary)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(assigneeSummary)
                .padding(.vertical, isCompactWidth ? 13 : 3)
                .contentShape(Rectangle())
                .frame(maxWidth: 320, alignment: .leading)
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .frame(minHeight: isCompactWidth ? 44 : 24, alignment: .leading)
            .accessibilityLabel("任务负责人")
            .accessibilityValue(assigneeSummary)
            .accessibilityIdentifier("task-assignee")
        }
    }

    private var allDayFormRow: some View {
        LabeledContent("全天") {
            allDayToggle
                .frame(
                    width: isCompactWidth ? 44 : 32,
                    height: isCompactWidth ? 44 : 32,
                    alignment: .leading
                )
                .contentShape(Rectangle())
                .accessibilityLabel("全天")
                .accessibilityValue(draft.timeBlock == nil ? "已勾选" : "未勾选")
                .accessibilityIdentifier("task-all-day")
        }
    }

    @ViewBuilder
    private var allDayToggle: some View {
#if canImport(AppKit)
        Toggle("全天", isOn: allDayBinding)
            .toggleStyle(.checkbox)
            .labelsHidden()
#else
        Toggle("全天", isOn: allDayBinding)
            .labelsHidden()
#endif
    }

    private var allDayBinding: Binding<Bool> {
        Binding(
            get: { draft.timeBlock == nil },
            set: { isAllDay in
                if isAllDay {
                    rememberedTimeBlock = draft.timeBlock
                    let startDay = calendar.startOfDay(
                        for: TaskEventSchedulePolicy.startDateTime(for: draft, calendar: calendar)
                    )
                    let endDay = TaskEventSchedulePolicy.inclusiveEndDay(
                        for: TaskEventSchedulePolicy.endDateTime(for: draft, calendar: calendar),
                        calendar: calendar
                    )
                    draft.startDate = min(startDay, endDay)
                    draft.dueDate = max(startDay, endDay)
                    draft.plannedDate = draft.startDate
                    draft.timeBlock = nil
                } else {
                    let startDay = calendar.startOfDay(
                        for: draft.startDate ?? draft.plannedDate ?? draft.dueDate
                    )
                    draft.startDate = startDay
                    draft.plannedDate = startDay
                    if draft.dueDate < startDay {
                        draft.dueDate = startDay
                    }
                    draft.timeBlock = rememberedTimeBlock
                        ?? TaskEventSchedulePolicy.defaultTimedBlock(
                            containingMinute: model.currentProjectMinuteOfDay
                        )
                    ensureDueDateCoversEventEnd()
                }
            }
        )
    }

    private var eventStartFormRow: some View {
        LabeledContent("开始") {
            eventDateTimeControl(
                dateSelection: eventStartDateBinding,
                timeSelection: eventStartTimeBinding,
                dateTitle: "开始日期",
                timeTitle: "开始时间",
                dateIdentifier: "task-start-date",
                timeIdentifier: "task-event-start-time",
                includesTime: draft.timeBlock != nil,
                isPlaceholder: draft.timeBlock == nil && draft.startDate == nil
            )
            .accessibilityIdentifier("task-event-start")
        }
    }

    private var eventEndFormRow: some View {
        LabeledContent("结束") {
            eventDateTimeControl(
                dateSelection: eventEndDateBinding,
                timeSelection: eventEndTimeBinding,
                dateTitle: "结束日期",
                timeTitle: "结束时间",
                dateIdentifier: "task-due-date",
                timeIdentifier: "task-event-end-time",
                includesTime: draft.timeBlock != nil,
                isPlaceholder: false
            )
            .accessibilityIdentifier("task-event-end")
        }
    }

    private var eventDateTimeLayout: AnyLayout {
        if dynamicTypeSize.isAccessibilitySize || isCompactWidth {
            AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
        } else {
            AnyLayout(HStackLayout(alignment: .center, spacing: 8))
        }
    }

    private func eventDateTimeControl(
        dateSelection: Binding<Date>,
        timeSelection: Binding<Date>,
        dateTitle: String,
        timeTitle: String,
        dateIdentifier: String,
        timeIdentifier: String,
        includesTime: Bool,
        isPlaceholder: Bool
    ) -> some View {
        eventDateTimeLayout {
            eventDatePicker(
                dateTitle,
                selection: dateSelection,
                isPlaceholder: isPlaceholder,
                identifier: dateIdentifier
            )
            if includesTime {
                eventTimePicker(
                    timeTitle,
                    selection: timeSelection,
                    identifier: timeIdentifier
                )
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func eventDatePicker(
        _ title: String,
        selection: Binding<Date>,
        isPlaceholder: Bool,
        identifier: String
    ) -> some View {
        DatePicker(title, selection: selection, displayedComponents: .date)
            .labelsHidden()
            .datePickerStyle(.compact)
            .modifier(ProjectDatePickerPresentation(
                date: selection.wrappedValue,
                calendar: model.projectCalendar,
                usesMacProjectCalendar: model.platformCapabilities.platform == .macOS,
                isPlaceholder: isPlaceholder
            ))
            .accessibilityIdentifier(identifier)
    }

    private func eventTimePicker(
        _ title: String,
        selection: Binding<Date>,
        identifier: String
    ) -> some View {
        DatePicker(title, selection: selection, displayedComponents: .hourAndMinute)
            .labelsHidden()
            .datePickerStyle(.compact)
            .environment(\.calendar, model.projectCalendar)
            .environment(\.timeZone, model.projectTimeZone)
            .environment(\.locale, Locale(identifier: "en_GB"))
            .accessibilityLabel(title)
            .accessibilityValue(formattedTime(selection.wrappedValue))
            .accessibilityIdentifier(identifier)
    }

    private func formattedTime(_ date: Date) -> String {
        let components = model.projectCalendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", components.hour ?? 0, components.minute ?? 0)
    }

    private var eventStartDateBinding: Binding<Date> {
        Binding(
            get: {
                calendar.startOfDay(
                    for: TaskEventSchedulePolicy.startDateTime(for: draft, calendar: calendar)
                )
            },
            set: { newValue in
                let newDay = calendar.startOfDay(for: newValue)
                guard draft.timeBlock != nil else {
                    draft.startDate = newDay
                    draft.plannedDate = newDay
                    if draft.dueDate < newDay {
                        draft.dueDate = newDay
                    }
                    return
                }
                let oldDay = calendar.startOfDay(
                    for: TaskEventSchedulePolicy.startDateTime(for: draft, calendar: calendar)
                )
                let delta = calendar.dateComponents([.day], from: oldDay, to: newDay).day ?? 0
                if delta != 0 {
                    if let startDate = draft.startDate {
                        draft.startDate = calendar.date(byAdding: .day, value: delta, to: startDate)
                            ?? startDate
                    }
                    draft.dueDate = calendar.date(byAdding: .day, value: delta, to: draft.dueDate)
                        ?? draft.dueDate
                }
                draft.plannedDate = newDay
                ensureDueDateCoversEventEnd()
            }
        )
    }

    private var eventStartTimeBinding: Binding<Date> {
        Binding(
            get: { TaskEventSchedulePolicy.startDateTime(for: draft, calendar: calendar) },
            set: { newValue in
                guard draft.timeBlock != nil else { return }
                let startDay = calendar.startOfDay(
                    for: TaskEventSchedulePolicy.startDateTime(for: draft, calendar: calendar)
                )
                let rawMinute = TaskEventSchedulePolicy.minuteOfDay(
                    for: newValue,
                    calendar: calendar
                )
                draft.plannedDate = startDay
                draft.timeBlock?.startMinute = TaskEventSchedulePolicy.snappedMinute(rawMinute)
                ensureDueDateCoversEventEnd()
            }
        )
    }

    private var eventEndDateBinding: Binding<Date> {
        Binding(
            get: {
                calendar.startOfDay(
                    for: TaskEventSchedulePolicy.endDateTime(for: draft, calendar: calendar)
                )
            },
            set: { newValue in
                let newDay = calendar.startOfDay(for: newValue)
                guard draft.timeBlock != nil else {
                    draft.dueDate = newDay
                    if let start = draft.startDate, start > newDay {
                        draft.startDate = newDay
                        draft.plannedDate = newDay
                    } else if draft.startDate == nil, (draft.plannedDate ?? newDay) > newDay {
                        draft.plannedDate = newDay
                    }
                    return
                }
                let start = TaskEventSchedulePolicy.startDateTime(for: draft, calendar: calendar)
                let currentEnd = TaskEventSchedulePolicy.endDateTime(for: draft, calendar: calendar)
                let endMinute = TaskEventSchedulePolicy.minuteOfDay(
                    for: currentEnd,
                    calendar: calendar
                )
                var end = TaskEventSchedulePolicy.dateTime(
                    on: newDay,
                    minute: endMinute,
                    calendar: calendar
                )
                if end <= start {
                    if calendar.isDate(end, inSameDayAs: start) {
                        end = calendar.date(byAdding: .day, value: 1, to: end) ?? end
                    } else {
                        end = calendar.date(byAdding: .minute, value: 15, to: start) ?? end
                    }
                }
                applyTimedEventEnd(end)
            }
        )
    }

    private var eventEndTimeBinding: Binding<Date> {
        Binding(
            get: { TaskEventSchedulePolicy.endDateTime(for: draft, calendar: calendar) },
            set: { newValue in
                guard draft.timeBlock != nil else { return }
                let start = TaskEventSchedulePolicy.startDateTime(for: draft, calendar: calendar)
                let currentEnd = TaskEventSchedulePolicy.endDateTime(for: draft, calendar: calendar)
                let currentEndDay = calendar.startOfDay(for: currentEnd)
                let rawMinute = TaskEventSchedulePolicy.minuteOfDay(for: newValue, calendar: calendar)
                var end = TaskEventSchedulePolicy.dateTime(
                    on: currentEndDay,
                    minute: TaskEventSchedulePolicy.snappedMinute(rawMinute),
                    calendar: calendar
                )
                if end <= start {
                    if calendar.isDate(end, inSameDayAs: start) {
                        end = calendar.date(byAdding: .day, value: 1, to: end) ?? end
                    } else {
                        end = calendar.date(byAdding: .minute, value: 15, to: start) ?? end
                    }
                }
                applyTimedEventEnd(end)
            }
        )
    }

    private func applyTimedEventEnd(_ end: Date) {
        guard draft.timeBlock != nil else { return }
        let start = TaskEventSchedulePolicy.startDateTime(for: draft, calendar: calendar)
        let minimumEnd = calendar.date(byAdding: .minute, value: 15, to: start) ?? start
        let maximumEnd = calendar.date(byAdding: .minute, value: 1_440, to: start) ?? start
        let boundedEnd = min(max(end, minimumEnd), maximumEnd)
        let rawDuration = TaskEventSchedulePolicy.wallClockMinutes(
            from: start,
            to: boundedEnd,
            calendar: calendar
        )
        let snappedDuration = min(max(((rawDuration + 7) / 15) * 15, 15), 1_440)
        draft.timeBlock?.startMinute = TaskEventSchedulePolicy.snappedMinute(
            TaskEventSchedulePolicy.minuteOfDay(for: start, calendar: calendar)
        )
        draft.timeBlock?.durationMinutes = snappedDuration
        ensureDueDateCoversEventEnd()
    }

    private func ensureDueDateCoversEventEnd() {
        guard draft.timeBlock != nil else { return }
        let end = TaskEventSchedulePolicy.endDateTime(for: draft, calendar: calendar)
        let endDay = TaskEventSchedulePolicy.inclusiveEndDay(for: end, calendar: calendar)
        if endDay > draft.dueDate {
            draft.dueDate = endDay
        }
    }

    private var selectedAssignees: [Person] {
        draft.assigneeIDs.compactMap { id in
            model.people.first(where: { $0.id == id })
        }
    }

    @ViewBuilder
    private var assigneePickerAvatar: some View {
        if let person = selectedAssignees.first {
            PersonAvatar(person: person, size: 18)
        } else {
            PersonAvatar(
                person: Person(
                    id: "unassigned",
                    name: "未分配",
                    initials: "—",
                    colorHex: "#8E8E93"
                ),
                size: 18
            )
        }
    }

    private var detailSheetContent: some View {
        Form {
            Section {
                descriptionWorkspace(paneHeight: isCompactWidth ? 360 : 448)
            }

            if hasEditorStatusMessages {
                Section {
                    editorStatusMessages
                }
            }
        }
        .formStyle(.grouped)
        .labeledContentStyle(ClassicTaskFormRowStyle(labelWidth: formPrimaryLabelWidth))
        .scrollContentBackground(.hidden)
        .background(.background)
        .accessibilityIdentifier("task-editor-form")
    }

    private var hasEditorStatusMessages: Bool {
        validationMessage != nil || model.conflict != nil
    }

    @ViewBuilder
    private var editorStatusMessages: some View {
        if let validationMessage {
            Label(validationMessage, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.red)
                .accessibilityIdentifier("task-validation")
        }

        if let conflict = model.conflict {
            ConflictInlineView(model: model, notice: conflict, dismiss: dismiss.callAsFunction)
        }
    }

    private var sheetFooter: some View {
        HStack(spacing: 8) {
            if currentTask != nil {
                Button {
                    isShowingHistory = true
                } label: {
                    Label("历史", systemImage: "clock.arrow.circlepath")
                }
                .buttonStyle(.bordered)
                .tint(.primary)
                .accessibilityIdentifier("task-history-button")

                Button {
                    duplicateTask()
                } label: {
                    if isDuplicating {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("复制", systemImage: "square.on.square")
                    }
                }
                .buttonStyle(.bordered)
                .tint(.primary)
                .disabled(isSaving || isDuplicating)
                .accessibilityIdentifier("duplicate-task")

                Button(role: .destructive) {
                    deleteCurrentTask()
                } label: {
                    Label("删除", systemImage: "trash")
                }
                .buttonStyle(.bordered)
                .tint(.red)
                .disabled(isSaving || isDuplicating)
                .accessibilityIdentifier("delete-task")
            }

            Spacer()

            Button("取消") { dismiss() }
                .buttonStyle(.bordered)
                .tint(.primary)
                .disabled(isSaving)
                .accessibilityIdentifier("cancel-task-editor")

            Button {
                save()
            } label: {
                if isSaving {
                    ProgressView().controlSize(.small)
                } else {
                    Text("保存")
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(isSaving || draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            .accessibilityIdentifier("save-task")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 10)
        .background(.bar)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(.separator.opacity(0.7))
                .frame(height: 0.5)
        }
    }

    private var taskHistoryPopover: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("任务历史")
                    .font(.headline.weight(.semibold))
                Spacer()
                Button("关闭") { isShowingHistory = false }
                    .buttonStyle(.bordered)
            }

            Divider()

            if let currentTask, !currentTask.history.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(currentTask.history.reversed())) { entry in
                            VStack(alignment: .leading, spacing: 3) {
                                Text(entry.summary)
                                    .font(.callout.weight(.medium))
                                Text("\(model.actorName(for: entry.actorID)) · revision \(entry.revision)")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(model.displayTimestamp(entry.occurredAt))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .accessibilityIdentifier("task-history-\(entry.id)")

                            if entry.id != currentTask.history.first?.id {
                                Divider()
                            }
                        }
                    }
                }
            } else {
                Text("暂无历史记录")
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .frame(minWidth: 380, maxWidth: 380, minHeight: 220, maxHeight: 420)
    }

    private var currentTask: TaskItem? {
        model.task(withID: draft.taskID)
    }

    private var recentHistoryText: String? {
        guard let entry = currentTask?.history.last else { return nil }
        return "\(entry.summary) · \(model.actorName(for: entry.actorID))"
    }

    private var orderedPriorities: [TaskPriority] {
        [.urgent, .high, .medium, .low]
    }

    private var orderedStatuses: [TaskStatus] {
        [.todo, .inProgress, .blocked, .done]
    }

    private func deleteCurrentTask() {
        guard let currentTask else { return }
        model.requestDelete(currentTask)
        dismiss()
    }

    private func duplicateTask() {
        guard draft.taskID != nil else { return }
        let copy = TaskDraft(
            projectID: draft.projectID,
            title: "\(draft.title) 副本",
            notes: draft.notes,
            status: draft.status,
            priority: draft.priority,
            assigneeIDs: draft.assigneeIDs,
            startDate: draft.startDate,
            dueDate: draft.dueDate,
            plannedDate: draft.plannedDate,
            timeBlock: draft.timeBlock,
            tags: draft.tags,
            position: draft.position
        )
        isDuplicating = true
        Swift.Task {
            let saved = await model.saveTask(copy)
            isDuplicating = false
            if saved {
                dismiss()
            }
        }
    }

    private var calendar: Calendar {
        model.projectCalendar
    }

    private var isCompactWidth: Bool {
        horizontalSizeClass == .compact
    }

    private var usesStackedFormRows: Bool {
        isCompactWidth || dynamicTypeSize.isAccessibilitySize
    }

    private var markdownPaneHeight: CGFloat {
        132
    }

    private var sheetBody: some View {
        VStack(spacing: 0) {
            classicTitlebar

            Group {
                if layoutMode == .compact {
                    compactSheetContent
                } else {
                    detailSheetContent
                }
            }
            .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: layoutMode)

            Divider()
            sheetFooter
        }
        .frame(
            width: isCompactWidth ? nil : 800,
            height: isCompactWidth ? nil : 720
        )
        .background(.background)
        .interactiveDismissDisabled(isSaving)
        .popover(isPresented: $isShowingHistory, arrowEdge: .bottom) {
            taskHistoryPopover
        }
    }

    private var titleText: String {
        draft.isNew ? "新建任务" : "修改任务"
    }

    private var popoverBody: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(draft.isNew ? "新建任务" : "编辑任务")
                    .font(.headline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.footnote.weight(.semibold))
                        .frame(width: isCompactWidth ? 44 : 30, height: isCompactWidth ? 44 : 30)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
                .foregroundStyle(.secondary)
                .accessibilityLabel("关闭任务编辑")
                .accessibilityIdentifier("close-task-editor")
            }
            .padding(.leading, 18)
            .padding(.trailing, 10)
            .padding(.vertical, 7)

            Divider()

            popoverFormContent

            Divider()

            popoverFooter
        }
        .frame(
            maxWidth: isCompactWidth ? .infinity : nil,
            maxHeight: isCompactWidth ? .infinity : nil
        )
        .frame(
            width: isCompactWidth ? (presentation == .anchoredPopover ? 320 : nil) : 640,
            height: isCompactWidth ? (presentation == .anchoredPopover ? 420 : nil) : 620
        )
        .background(.background)
        .interactiveDismissDisabled(isSaving)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("task-editor-popover")
    }

    private var popoverFooter: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let validationMessage {
                Label(validationMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("task-validation")
            }

            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button {
                    dismiss()
                } label: {
                    Text("取消")
                        .frame(minWidth: 48, minHeight: isCompactWidth ? 30 : 20)
                }
                .buttonStyle(.bordered)
                Button {
                    save()
                } label: {
                    saveButtonLabel
                        .frame(minWidth: 56, minHeight: isCompactWidth ? 30 : 20)
                }
                .buttonStyle(.borderedProminent)
                .disabled(isSaving || draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .accessibilityIdentifier("save-task")
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    @ViewBuilder
    private var saveButtonLabel: some View {
        if isSaving {
            ProgressView()
                .controlSize(.small)
                .accessibilityLabel("正在保存")
        } else {
            Text("保存")
        }
    }

    private var saveButton: some View {
        Button {
            save()
        } label: {
            saveButtonLabel
        }
        .buttonStyle(KshiftCompactAccentGlassButtonStyle())
        .disabled(isSaving || draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        .accessibilityIdentifier("save-task")
    }

    private func save() {
        let trimmedTitle = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else {
            validationMessage = "任务标题不能为空。"
            return
        }
        guard trimmedTitle.count <= 200 else {
            validationMessage = "任务标题不能超过 200 个字符。"
            return
        }
        if let startDate = draft.startDate, startDate > draft.dueDate {
            validationMessage = "开始日期不能晚于截止日期。"
            return
        }
        if let block = draft.timeBlock {
            let planned = draft.plannedDate ?? draft.startDate ?? draft.dueDate
            if let start = draft.startDate, planned < start {
                validationMessage = "时间块日期不能早于开始日期。"
                return
            }
            if planned > draft.dueDate {
                validationMessage = "时间块日期不能晚于截止日期。"
                return
            }
            let validStart = block.startMinute >= 0
                && block.startMinute < 1_440
                && block.startMinute % 15 == 0
            let validDuration = (15...1_440).contains(block.durationMinutes)
                && block.durationMinutes % 15 == 0
            if !validStart
                || !validDuration
                || block.startMinute + block.durationMinutes > 2_880 {
                validationMessage = "时间块必须使用 15 分钟步进，时长 15 分钟至 24 小时。"
                return
            }
        }
        validationMessage = nil
        isSaving = true
        var submitted = draft
        submitted.title = trimmedTitle
        submitted.tags = TaskTagValues.adding(tagInput, to: draft.tags)
        Swift.Task {
            let saved = await model.saveTask(submitted)
            isSaving = false
            if saved {
                draft = submitted
                dismiss()
            }
        }
    }

    private var assigneeSummary: String {
        guard !draft.assigneeIDs.isEmpty else { return "未分配" }
        return draft.assigneeIDs
            .compactMap { id in model.people.first(where: { $0.id == id })?.name }
            .joined(separator: "、")
    }

    private func toggleAssignee(_ id: String) {
        if draft.assigneeIDs.contains(id) {
            draft.assigneeIDs.removeAll { $0 == id }
        } else {
            draft.assigneeIDs.append(id)
        }
    }
}

private struct ClassicTitlebarCloseButton: View {
    let action: () -> Void

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var isHovered = false

    private var targetSize: CGFloat {
        horizontalSizeClass == .compact ? 44 : 28
    }

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .fill(Color.red)
                    .frame(width: 12, height: 12)

                if isHovered {
                    Image(systemName: "xmark")
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(.black.opacity(0.62))
                        .transition(.opacity)
                }
            }
            .frame(width: targetSize, height: targetSize)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("关闭")
        .onHover { hovered in
            withAnimation(.easeOut(duration: 0.1)) {
                isHovered = hovered
            }
        }
        .accessibilityLabel("关闭")
        .accessibilityHint("关闭任务详情面板")
    }
}

private struct TaskSegmentedOption<Value: Hashable>: Identifiable {
    let value: Value
    let label: String
    let tint: Color

    var id: Value { value }
}

private struct TaskFormSegmentedControl<Value: Hashable>: View {
    @Binding var selection: Value
    let options: [TaskSegmentedOption<Value>]
    let segmentWidth: CGFloat
    let segmentHeight: CGFloat
    let selectionAnimationID: String
    let accessibilityTitle: String
    let accessibilityValue: String
    let accessibilityIdentifier: String

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selectionNamespace

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options) { option in
                let isSelected = option.value == selection
                Button {
                    guard !isSelected else { return }
                    if reduceMotion {
                        selection = option.value
                    } else {
                        withAnimation(.snappy(duration: 0.18)) {
                            selection = option.value
                        }
                    }
                } label: {
                    Text(option.label)
                        .font(.callout.weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(option.tint)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .frame(width: segmentWidth, height: segmentHeight)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(option.tint.opacity(colorScheme == .dark ? 0.24 : 0.14))
                                    .overlay {
                                        RoundedRectangle(cornerRadius: 6, style: .continuous)
                                            .strokeBorder(
                                                option.tint.opacity(colorScheme == .dark ? 0.55 : 0.36),
                                                lineWidth: 0.75
                                            )
                                    }
                                    .padding(2)
                                    .matchedGeometryEffect(
                                        id: selectionAnimationID,
                                        in: selectionNamespace
                                    )
                            }
                        }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.06))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .strokeBorder(.separator.opacity(0.45), lineWidth: 0.5)
        }
        .accessibilityRepresentation {
            Picker(selection: $selection) {
                ForEach(options) { option in
                    Text(option.label).tag(option.value)
                }
            } label: {
                Text(accessibilityTitle)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: segmentWidth * CGFloat(options.count), height: segmentHeight)
            .accessibilityLabel(accessibilityTitle)
            .accessibilityValue(accessibilityValue)
            .accessibilityIdentifier(accessibilityIdentifier)
        }
    }
}

private struct TaskPrioritySegmentedControl: View {
    @Binding var selection: TaskPriority
    let priorities: [TaskPriority]
    let usesExpandedTouchTarget: Bool

    var body: some View {
        TaskFormSegmentedControl(
            selection: $selection,
            options: priorities.map {
                TaskSegmentedOption(value: $0, label: $0.code, tint: $0.tint)
            },
            segmentWidth: usesExpandedTouchTarget ? 36 : 40,
            segmentHeight: usesExpandedTouchTarget ? 44 : 24,
            selectionAnimationID: "priority-selection",
            accessibilityTitle: "优先级",
            accessibilityValue: selection.title,
            accessibilityIdentifier: "task-priority"
        )
    }
}

private struct TaskStatusSegmentedControl: View {
    @Binding var selection: TaskStatus
    let statuses: [TaskStatus]
    let usesExpandedTouchTarget: Bool

    var body: some View {
        TaskFormSegmentedControl(
            selection: $selection,
            options: statuses.map {
                TaskSegmentedOption(value: $0, label: $0.title, tint: $0.tint)
            },
            segmentWidth: usesExpandedTouchTarget ? 50 : 56,
            segmentHeight: usesExpandedTouchTarget ? 44 : 24,
            selectionAnimationID: "status-selection",
            accessibilityTitle: "状态",
            accessibilityValue: selection.title,
            accessibilityIdentifier: "task-status"
        )
    }
}

private struct ClassicTaskFormRowStyle: LabeledContentStyle {
    let labelWidth: CGFloat
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func makeBody(configuration: Configuration) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 4) {
                    configuration.label
                        .font(.callout)
                        .multilineTextAlignment(.leading)
                    configuration.content
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                HStack(alignment: .center, spacing: 8) {
                    configuration.label
                        .font(.callout)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .multilineTextAlignment(.leading)
                        .frame(width: labelWidth, alignment: .leading)
                    configuration.content
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }
}

private struct ConflictInlineView: View {
    @ObservedObject var model: AppModel
    let notice: ConflictNotice
    let dismiss: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label("任务已被其他编辑者修改", systemImage: "person.2.badge.gearshape")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.orange)
            Text(notice.message)
                .font(.callout)
            Text("当前草稿保留在编辑器中。刷新会载入最新版本。")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack {
                Button("保留草稿") { model.dismissConflict() }
                    .buttonStyle(.glass)
                Button("刷新并关闭") {
                    Swift.Task {
                        await model.resolveConflictByRefreshing()
                        dismiss()
                    }
                }
                .buttonStyle(.glassProminent)
            }
        }
        .padding(14)
        .background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("conflict-inline")
    }
}

struct TaskEditorPopoverModifier: ViewModifier {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ObservedObject var model: AppModel
    @Binding var draft: TaskDraft?
    let arrowEdge: Edge
    let attachmentAnchor: PopoverAttachmentAnchor

    func body(content: Content) -> some View {
        content.popover(
            item: $draft,
            attachmentAnchor: attachmentAnchor,
            arrowEdge: horizontalSizeClass == .compact && arrowEdge == .top ? .bottom : arrowEdge
        ) { draft in
            TaskEditorView(
                model: model,
                initialDraft: draft,
                presentation: .anchoredPopover
            )
            .presentationCompactAdaptation(.popover)
        }
    }
}

extension View {
    func taskEditorPopover(
        model: AppModel,
        draft: Binding<TaskDraft?>,
        arrowEdge: Edge = .top,
        attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds)
    ) -> some View {
        modifier(
            TaskEditorPopoverModifier(
                model: model,
                draft: draft,
                arrowEdge: arrowEdge,
                attachmentAnchor: attachmentAnchor
            )
        )
    }
}
