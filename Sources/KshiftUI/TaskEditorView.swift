import KshiftCore
import SwiftUI

enum TaskEditorPresentation {
    case sheet
    case popover
    case anchoredPopover
}

enum TaskDurationUnit: String, CaseIterable, Identifiable {
    case hours
    case days

    static let hoursPerDay = 8

    var id: String { rawValue }

    var title: String {
        switch self {
        case .hours: "小时"
        case .days: "天"
        }
    }

    func displayValue(days: Int) -> Int {
        switch self {
        case .days: days
        case .hours: days * Self.hoursPerDay
        }
    }

    func days(forDisplayValue value: Int) -> Int {
        switch self {
        case .days:
            max(value, 1)
        case .hours:
            max((value + Self.hoursPerDay - 1) / Self.hoursPerDay, 1)
        }
    }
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
    @State private var durationUnit: TaskDurationUnit = .days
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
                if scheduleLayout == .stacked {
                    startDateFormRow
                    dueDateFormRow
                    durationFormRow
                } else {
                    scheduleDurationRow
                }
                timeBlockFormRow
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

    private var startDateFormRow: some View {
        LabeledContent("开始日期") {
            startDatePickerControl
        }
    }

    private var dueDateFormRow: some View {
        LabeledContent("截止日期") {
            dueDatePickerControl
        }
    }

    private var startDatePickerControl: some View {
        formDatePicker(
            "开始日期",
            selection: Binding(
                get: { draft.startDate ?? draft.dueDate },
                set: { draft.startDate = $0 }
            ),
            isPlaceholder: draft.startDate == nil,
            identifier: "task-start-date"
        )
    }

    private var dueDatePickerControl: some View {
        formDatePicker(
            "截止日期",
            selection: $draft.dueDate,
            isPlaceholder: false,
            identifier: "task-due-date"
        )
    }

    private var scheduleDurationRow: some View {
        HStack(alignment: .center, spacing: 20) {
            classicInlineField("开始日期", labelWidth: formPrimaryLabelWidth) {
                startDatePickerControl
            }
            classicInlineField("截止日期", labelWidth: formPrimaryLabelWidth) {
                dueDatePickerControl
            }
            classicInlineField("工时", labelWidth: formShortLabelWidth) {
                durationControl
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func formDatePicker(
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

    private var durationFormRow: some View {
        LabeledContent("工时") {
            durationControl
        }
    }

    private var durationControl: some View {
        HStack(spacing: 6) {
            TextField("工时", value: durationDisplayBinding, format: .number)
                .textFieldStyle(.roundedBorder)
                .labelsHidden()
                .multilineTextAlignment(.trailing)
                .frame(width: 52)
                .accessibilityLabel("工时")
                .accessibilityValue("\(durationDisplayedValue) \(durationUnit.title)")
            Stepper("调整工时", value: durationDaysStepBinding, in: 1...365)
                .labelsHidden()
                .accessibilityLabel("调整工时")
                .accessibilityValue("\(durationDisplayedValue) \(durationUnit.title)")
            Picker("工时单位", selection: $durationUnit) {
                ForEach(TaskDurationUnit.allCases) { unit in
                    Text(unit.title).tag(unit)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .accessibilityLabel("工时单位")
            .accessibilityValue(durationUnit.title)
            .accessibilityIdentifier("task-duration-unit")
        }
        .help("1 天按 8 小时换算；保存为起止日期")
    }

    private var durationDisplayedValue: Int {
        durationUnit.displayValue(days: durationDays)
    }

    private var durationDisplayBinding: Binding<Int> {
        Binding(
            get: { durationDisplayedValue },
            set: { newValue in
                updateDurationDays(durationUnit.days(forDisplayValue: newValue))
            }
        )
    }

    private var durationDaysStepBinding: Binding<Int> {
        Binding(
            get: { durationDays },
            set: { updateDurationDays($0) }
        )
    }

    private var timeBlockFormRow: some View {
        LabeledContent("时间块") {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 10) {
                    timeBlockModeControl
                    if draft.timeBlock != nil {
                        timeBlockDatePicker
                        timeBlockStartPicker
                        timeBlockDurationControl
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    timeBlockModeControl
                    if draft.timeBlock != nil {
                        HStack(spacing: 10) {
                            timeBlockDatePicker
                            timeBlockStartPicker
                        }
                        timeBlockDurationControl
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("task-time-block-row")
        }
    }

    private var timeBlockModeControl: some View {
        Picker("时间块模式", selection: timeBlockModeBinding) {
            Text("全天").tag(false)
            Text("时间块").tag(true)
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .fixedSize()
        .accessibilityLabel("时间块模式")
        .accessibilityValue(draft.timeBlock == nil ? "全天" : "时间块")
        .accessibilityIdentifier("task-time-block-mode")
    }

    private var timeBlockModeBinding: Binding<Bool> {
        Binding(
            get: { draft.timeBlock != nil },
            set: { isTimed in
                if isTimed {
                    let day = draft.plannedDate ?? draft.startDate ?? draft.dueDate
                    draft.plannedDate = day
                    draft.timeBlock = rememberedTimeBlock
                        ?? TaskTimeBlock(startMinute: 540, durationMinutes: 60)
                } else {
                    rememberedTimeBlock = draft.timeBlock
                    draft.timeBlock = nil
                }
            }
        )
    }

    private var timeBlockDatePicker: some View {
        DatePicker(
            "时间块日期",
            selection: timeBlockDateBinding,
            displayedComponents: .date
        )
        .labelsHidden()
        .datePickerStyle(.compact)
        .modifier(ProjectDatePickerPresentation(
            date: timeBlockDate,
            calendar: model.projectCalendar,
            usesMacProjectCalendar: model.platformCapabilities.platform == .macOS
        ))
        .accessibilityLabel("时间块日期")
        .accessibilityIdentifier("task-time-block-date")
    }

    private var timeBlockDate: Date {
        draft.plannedDate ?? draft.startDate ?? draft.dueDate
    }

    private var timeBlockDateBinding: Binding<Date> {
        Binding(
            get: { timeBlockDate },
            set: { newValue in
                let day = KshiftDate.startOfDay(newValue, calendar: model.projectCalendar)
                draft.plannedDate = day
                if let start = draft.startDate, day < start {
                    draft.startDate = day
                }
                if day > draft.dueDate {
                    draft.dueDate = day
                }
            }
        )
    }

    private var timeBlockStartPicker: some View {
        DatePicker(
            "开始时间",
            selection: timeBlockStartBinding,
            displayedComponents: .hourAndMinute
        )
        .labelsHidden()
        .datePickerStyle(.compact)
        .environment(\.calendar, model.projectCalendar)
        .environment(\.timeZone, model.projectTimeZone)
        .accessibilityLabel("时间块开始时间")
        .accessibilityIdentifier("task-time-block-start")
    }

    private var timeBlockStartBinding: Binding<Date> {
        Binding(
            get: { timeBlockStartDate },
            set: { newValue in
                let components = model.projectCalendar.dateComponents(
                    [.hour, .minute],
                    from: newValue
                )
                let rawMinute = (components.hour ?? 9) * 60 + (components.minute ?? 0)
                let snapped = min(max(((rawMinute + 7) / 15) * 15, 0), 23 * 60 + 45)
                if draft.timeBlock == nil {
                    draft.timeBlock = TaskTimeBlock(
                        startMinute: snapped,
                        durationMinutes: 60
                    )
                } else {
                    draft.timeBlock?.startMinute = snapped
                }
            }
        )
    }

    private var timeBlockStartDate: Date {
        let day = timeBlockDate
        let minute = draft.timeBlock?.startMinute ?? 540
        var components = model.projectCalendar.dateComponents([.year, .month, .day], from: day)
        components.hour = minute / 60
        components.minute = minute % 60
        return model.projectCalendar.date(from: components) ?? day
    }

    private var timeBlockDurationWidth: CGFloat {
        dynamicTypeSize.isAccessibilitySize ? 220 : 160
    }

    private var timeBlockDurationControl: some View {
        Stepper(value: timeBlockDurationBinding, in: 15...1440, step: 15) {
            Text(timeBlockDurationText)
                .font(.callout.monospacedDigit())
                .frame(minWidth: 96, alignment: .leading)
        }
        .frame(width: timeBlockDurationWidth, alignment: .leading)
        .accessibilityLabel("时间块时长")
        .accessibilityValue(timeBlockDurationText)
        .accessibilityIdentifier("task-time-block-duration")
    }

    private var timeBlockDurationBinding: Binding<Int> {
        Binding(
            get: { draft.timeBlock?.durationMinutes ?? 60 },
            set: { newValue in
                let snapped = min(max(((newValue + 7) / 15) * 15, 15), 1440)
                if draft.timeBlock == nil {
                    draft.timeBlock = TaskTimeBlock(
                        startMinute: 540,
                        durationMinutes: snapped
                    )
                } else {
                    draft.timeBlock?.durationMinutes = snapped
                }
            }
        )
    }

    private var timeBlockDurationText: String {
        PlannerCalendarTimeLayout.durationLabel(
            minutes: draft.timeBlock?.durationMinutes ?? 60
        )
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

    private var durationDays: Int {
        let start = draft.startDate ?? draft.dueDate
        return max(
            KshiftDate.daysBetween(
                from: start,
                through: draft.dueDate,
                calendar: model.projectCalendar
            ) + 1,
            1
        )
    }

    private func updateDurationDays(_ value: Int) {
        let nextValue = max(value, 1)
        let start = draft.startDate ?? draft.dueDate
        draft.startDate = start
        draft.dueDate = KshiftDate.addingDays(
            nextValue - 1,
            to: start,
            calendar: model.projectCalendar
        )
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

    func body(content: Content) -> some View {
        content.popover(
            item: $draft,
            attachmentAnchor: .rect(.bounds),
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
        arrowEdge: Edge = .top
    ) -> some View {
        modifier(TaskEditorPopoverModifier(model: model, draft: draft, arrowEdge: arrowEdge))
    }
}
