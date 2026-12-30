import KshiftCore
import KshiftPresentation
import SwiftUI

enum TaskEditorPresentation {
    case sheet
    case popover
    case anchoredPopover
}

enum TaskEditorLayoutMode: String, CaseIterable, Identifiable {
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

private enum TaskEventTimeKind {
    case start
    case end
}

private struct TaskEventTimeMenuOption: Identifiable {
    let id: Int
    let title: String
}

private enum TaskEditorMobileInputContext {
    case title
    case notes
}

private enum TaskCalendarOptionCustomKind: String, Identifiable {
    case repeatRule
    case travelTime
    case reminder

    var id: String { rawValue }

    var title: String {
        switch self {
        case .repeatRule: "自定义重复"
        case .travelTime: "自定义行程时间"
        case .reminder: "自定义提醒"
        }
    }
}

extension EnvironmentValues {
    @Entry var mobileTaskWorkspace: Workspace? = nil
}

struct TaskEditorView: View {
    @Environment(\.mobileTaskWorkspace) private var mobileTaskWorkspace
    @ObservedObject var model: AppModel
    @MobileDismiss private var systemDismiss
    @Environment(\.mobilePageCovered) private var mobilePageCovered
    private let onQuickDismiss: (() -> Void)?
    private var dismiss: () -> Void {
        guard let onQuickDismiss else { return systemDismiss.callAsFunction }
        return {
            // Resign the first responder while it is still mounted in the overlay.
            endMobileInput()
            DispatchQueue.main.async { onQuickDismiss() }
        }
    }
    @State private var expandedEditor = false
    @State private var quickDate: Date?
    @State private var confirmDiscard = false
    @State private var pendingMobileDeletion: TaskItem?
    @State private var isDeleting = false
    @State private var originalDraft: TaskDraft
    @ScaledMetric(relativeTo: .body) private var quickNotesHeight: CGFloat = 48
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.kshiftAdaptiveLayoutMode) private var adaptiveLayoutMode
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.workspaceGuideRecorder) private var guideRecorder
    @ScaledMetric(relativeTo: .callout) private var macOSFormLabelWidth: CGFloat = 52
    @ScaledMetric(relativeTo: .callout) private var iOSFormLabelWidth: CGFloat = 76
    @State private var draft: TaskDraft
    @State private var markdownMode: MarkdownViewMode
    @State private var validationMessage: String?
    @State private var customCalendarOption: TaskCalendarOptionCustomKind?
    @State private var isSaving = false
    @State private var layoutMode: TaskEditorLayoutMode = .compact
    @State private var isShowingHistory = false
    @State private var isDuplicating = false
    @State private var rememberedTimeBlock: TaskTimeBlock?
    @FocusState private var isMobileTitleFocused: Bool
    @State private var isMobileMarkdownFocused = false
    @State private var mobileMarkdownDismissRequest = false
    @State private var isAddingMobileTag = false
    @State private var newMobileTag = ""
    @State private var mobileMarkdownActiveFormats: Set<MarkdownFormattingCommand> = []
    @State private var pendingMobileMarkdownCommand: MarkdownFormattingCommand?
    private let presentation: TaskEditorPresentation
    private let explicitlyReadOnly: Bool
    private var isReadOnly: Bool {
        explicitlyReadOnly || (isCompactWidth && model.isTaskReadOnly)
    }

    init(
        model: AppModel,
        initialDraft: TaskDraft,
        presentation: TaskEditorPresentation = .sheet,
        layoutMode: TaskEditorLayoutMode = .compact,
        isReadOnly: Bool = false,
        onQuickDismiss: (() -> Void)? = nil
    ) {
        self.model = model
        self.onQuickDismiss = onQuickDismiss
        _originalDraft = State(initialValue: initialDraft)
        self.presentation = presentation
        self.explicitlyReadOnly = isReadOnly
        _draft = State(initialValue: initialDraft)
        _markdownMode = State(initialValue: .livePreview)
        _layoutMode = State(initialValue: layoutMode)
        _rememberedTimeBlock = State(initialValue: initialDraft.timeBlock)
    }

    var body: some View {
        switch presentation {
        case .sheet:
            if isCompactWidth {
                mobileEditorSurface
            } else {
                sheetBody
            }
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

    private var layoutModeBinding: Binding<TaskEditorLayoutMode> {
        Binding(
            get: { layoutMode },
            set: { nextMode in
                guard nextMode != layoutMode else { return }
                if reduceMotion {
                    layoutMode = nextMode
                } else {
                    withAnimation(.snappy(duration: 0.24)) {
                        layoutMode = nextMode
                    }
                }
            }
        )
    }

    private func editorLayoutControl(width: CGFloat) -> some View {
        Picker("编辑模式", selection: layoutModeBinding) {
            ForEach(TaskEditorLayoutMode.allCases) { mode in
                Text(mode.title).tag(mode)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .controlSize(.small)
        .frame(width: width)
        .accessibilityLabel("任务编辑模式")
        .accessibilityValue(layoutMode.title)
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
                ClassicTitlebarCloseButton(action: dismiss)
                .accessibilityIdentifier("close-task-editor")

                Spacer(minLength: 0)

                editorLayoutControl(width: 132)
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
            paneHeight: layoutMode == .compact ? (isCompactWidth ? 96 : 144) : (isCompactWidth ? 360 : 448)
        )
    }

    private var popoverFormContent: some View {
        taskEditorForm(
            paneHeight: layoutMode == .compact ? (isCompactWidth ? 64 : 120) : (isCompactWidth ? 220 : 280),
            showsValidationMessage: false
        )
    }

    private func taskEditorForm(
        paneHeight: CGFloat,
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
                priorityFormRow
                statusFormRow
            }

            Section {
                assigneeFormRow
                if usesInlineScheduleRow {
                    inlineScheduleRow
                } else {
                    allDayFormRow
                    eventStartFormRow
                    eventEndFormRow
                }
                if usesInlineCalendarOptionsRow {
                    inlineCalendarOptionsRow
                } else {
                    repeatFormRow
                    travelTimeFormRow
                    reminderFormRow
                }
                tagFormRow
            }

            if model.conflict != nil || (showsValidationMessage && validationMessage != nil) {
                Section {
                    if showsValidationMessage {
                        editorStatusMessages
                    } else if let conflict = model.conflict {
                        ConflictInlineView(model: model, notice: conflict, dismiss: dismiss)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .labeledContentStyle(ClassicTaskFormRowStyle(labelWidth: formPrimaryLabelWidth))
        .scrollContentBackground(.hidden)
        .background(.background)
        .accessibilityIdentifier("task-editor-form")
        .popover(
            item: $customCalendarOption,
            attachmentAnchor: .rect(.bounds),
            arrowEdge: .bottom
        ) { kind in
            TaskCalendarOptionCustomEditorView(
                kind: kind,
                draft: $draft,
                onClose: { customCalendarOption = nil }
            )
            .presentationCompactAdaptation(.popover)
        }
    }

    private func descriptionWorkspace(paneHeight: CGFloat) -> some View {
        MarkdownEditorView(
            text: $draft.notes,
            mode: $markdownMode,
            title: "描述",
            showsHeader: layoutMode == .detail,
            showsToolbar: true,
            paneHeight: paneHeight,
            showsBackground: false,
            modeControlStyle: usesMacOSPointerLayout ? .menu : .segmented,
            toolbarMetrics: usesMacOSPointerLayout ? .pointer : .touch,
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

    private var formPrimaryLabelWidth: CGFloat {
        usesMacOSPointerLayout ? macOSFormLabelWidth : iOSFormLabelWidth
    }

    private var tagFormRow: some View {
        LabeledContent("标签") {
            TaskTagPicker(tags: $draft.tags, availableTags: model.availableTags)
        }
    }

    private var assigneeFormRow: some View {
        LabeledContent("负责人") {
            MobileMenu("负责人") {
                MobileActionButton {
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
                    MobileActionButton {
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

    private var repeatFormRow: some View {
        LabeledContent("重复") {
            repeatMenu(showsChevron: true)
        }
    }

    private var travelTimeFormRow: some View {
        LabeledContent("路程时间") {
            travelTimeMenu(showsChevron: true)
        }
    }

    private var reminderFormRow: some View {
        LabeledContent("提醒") {
            reminderMenu(compactSummary: false, showsChevron: true)
        }
    }

    private var usesInlineCalendarOptionsRow: Bool {
        !isCompactWidth && !dynamicTypeSize.isAccessibilitySize
    }

    private var inlineCalendarOptionsRow: some View {
        HStack(spacing: 0) {
            repeatMenu(showsChevron: false)

            Divider()
                .frame(height: 16)
                .padding(.horizontal, 6)

            travelTimeMenu(showsChevron: false)

            Divider()
                .frame(height: 16)
                .padding(.horizontal, 6)

            reminderMenu(compactSummary: true, showsChevron: false)

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("task-calendar-options-row")
    }

    private func repeatMenu(showsChevron: Bool) -> some View {
        let isActive = draft.repeatRule != nil
        let fullSummary = TaskRepeatPolicy.title(for: draft.repeatRule)
        return MobileMenu("重复") {
            repeatOptions
        } label: {
            calendarOptionLabel(
                systemName: "arrow.2.squarepath",
                activeSystemName: "arrow.2.squarepath",
                isActive: isActive,
                summary: fullSummary,
                showsChevron: showsChevron
            )
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .frame(
            maxWidth: showsChevron ? 320 : nil,
            minHeight: isCompactWidth ? 44 : 24,
            alignment: .leading
        )
        .help("重复：\(fullSummary)")
        .accessibilityLabel("重复")
        .accessibilityValue(fullSummary)
        .accessibilityIdentifier("task-repeat")
    }

    @ViewBuilder
    private var repeatOptions: some View {
        let isCustom = draft.repeatRule?.isCustom == true
        ForEach(TaskRepeatPolicy.options) { option in
            Toggle(option.title, isOn: Binding(
                get: { draft.repeatRule == option.rule },
                set: { isSelected in
                    guard isSelected, draft.repeatRule != option.rule else { return }
                    draft.repeatRule = option.rule
                }
            ))
        }
        Divider()
        MobileActionButton {
            customCalendarOption = .repeatRule
        } label: {
            Label("自定义…", systemImage: isCustom ? "checkmark" : "square.and.pencil")
        }
    }

    private func travelTimeMenu(showsChevron: Bool) -> some View {
        let isActive = draft.travelMinutesBefore != nil
        let fullSummary = TaskTravelPolicy.title(for: draft.travelMinutesBefore)
        return MobileMenu("行程时间") {
            travelTimeOptions
        } label: {
            calendarOptionLabel(
                systemName: "car",
                activeSystemName: "car.fill",
                isActive: isActive,
                summary: fullSummary,
                showsChevron: showsChevron
            )
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .frame(
            maxWidth: showsChevron ? 320 : nil,
            minHeight: isCompactWidth ? 44 : 24,
            alignment: .leading
        )
        .help("路程时间：\(fullSummary)")
        .accessibilityLabel("路程时间")
        .accessibilityValue(fullSummary)
        .accessibilityIdentifier("task-travel-time")
    }

    @ViewBuilder
    private var travelTimeOptions: some View {
        let isCustom = draft.travelMinutesBefore.map { minutes in
            !TaskTravelPolicy.options.contains { $0.minutesBefore == minutes }
        } ?? false
        ForEach(TaskTravelPolicy.options) { option in
            Toggle(option.title, isOn: Binding(
                get: { draft.travelMinutesBefore == option.minutesBefore },
                set: { isSelected in
                    guard isSelected, draft.travelMinutesBefore != option.minutesBefore else { return }
                    draft.travelMinutesBefore = option.minutesBefore
                }
            ))
        }
        Divider()
        MobileActionButton {
            customCalendarOption = .travelTime
        } label: {
            Label("自定义…", systemImage: isCustom ? "checkmark" : "square.and.pencil")
        }
    }

    private func reminderMenu(compactSummary: Bool, showsChevron: Bool) -> some View {
        let isActive = draft.reminderMinutesBefore != nil
        let fullSummary = TaskReminderPolicy.title(for: draft.reminderMinutesBefore)
        let summary = compactSummary
            ? TaskReminderPolicy.compactTitle(for: draft.reminderMinutesBefore)
            : fullSummary
        return MobileMenu("提醒") {
            reminderOptions
        } label: {
            calendarOptionLabel(
                systemName: "bell",
                activeSystemName: "bell.fill",
                isActive: isActive,
                summary: summary,
                showsChevron: showsChevron
            )
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .frame(
            maxWidth: showsChevron ? 320 : nil,
            minHeight: isCompactWidth ? 44 : 24,
            alignment: .leading
        )
        .help("提醒：\(fullSummary)")
        .accessibilityLabel("提醒")
        .accessibilityValue(fullSummary)
        .accessibilityIdentifier("task-reminder")
    }

    @ViewBuilder
    private var reminderOptions: some View {
        let isCustom = draft.reminderMinutesBefore.map { minutes in
            !TaskReminderPolicy.options.contains { $0.minutesBefore == minutes }
        } ?? false
        ForEach(TaskReminderPolicy.options) { option in
            Toggle(option.title, isOn: Binding(
                get: { draft.reminderMinutesBefore == option.minutesBefore },
                set: { isSelected in
                    guard isSelected, draft.reminderMinutesBefore != option.minutesBefore else { return }
                    selectReminder(option.minutesBefore)
                }
            ))
        }
        Divider()
        MobileActionButton {
            customCalendarOption = .reminder
        } label: {
            Label("自定义…", systemImage: isCustom ? "checkmark" : "square.and.pencil")
        }
    }

    private func calendarOptionLabel(
        systemName: String,
        activeSystemName: String,
        isActive: Bool,
        summary: String,
        showsChevron: Bool
    ) -> some View {
        HStack(spacing: 4) {
            Image(systemName: isActive ? activeSystemName : systemName)
                .symbolRenderingMode(.monochrome)
                .foregroundStyle(isActive ? Color.accentColor : Color.secondary)
                .accessibilityHidden(true)
            Text(summary)
                .foregroundStyle(isActive ? Color.primary : Color.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
                .truncationMode(.tail)
            if showsChevron {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
        }
        .padding(.horizontal, isCompactWidth ? 8 : 4)
        .padding(.vertical, isCompactWidth ? 0 : 2)
        .frame(minHeight: isCompactWidth ? 44 : nil)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
    }

    private func selectReminder(_ minutes: Int?) {
        draft.reminderMinutesBefore = minutes
    }

    private var allDayControl: some View {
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

    private var allDayFormRow: some View {
        LabeledContent("全天") {
            allDayControl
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

    private var eventStartControl: some View {
        eventDateTimeControl(
            dateSelection: eventStartDateBinding,
            startTimeSelection: eventStartTimeBinding,
            timeKind: .start,
            dateTitle: "开始日期",
            timeTitle: "开始时间",
            dateIdentifier: "task-start-date",
            timeIdentifier: "task-event-start-time",
            includesTime: draft.timeBlock != nil,
            isPlaceholder: draft.timeBlock == nil && draft.startDate == nil
        )
        .accessibilityIdentifier("task-event-start")
    }

    private var eventStartFormRow: some View {
        LabeledContent("开始") {
            eventStartControl
        }
    }

    private var eventEndControl: some View {
        eventDateTimeControl(
            dateSelection: eventEndDateBinding,
            startTimeSelection: nil,
            timeKind: .end,
            dateTitle: "结束日期",
            timeTitle: "结束时间",
            dateIdentifier: "task-due-date",
            timeIdentifier: "task-event-end-time",
            includesTime: draft.timeBlock != nil,
            isPlaceholder: false
        )
        .accessibilityIdentifier("task-event-end")
    }

    private var eventEndFormRow: some View {
        LabeledContent("结束") {
            eventEndControl
        }
    }

    private var usesInlineScheduleRow: Bool {
        !isCompactWidth && !dynamicTypeSize.isAccessibilitySize
    }

    private var inlineScheduleRow: some View {
        HStack(spacing: 4) {
            HStack(spacing: 0) {
                Text("全天")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                allDayControl
            }

            Divider()
                .frame(height: 20)

            eventStartControl
                .fixedSize()

            scheduleDurationMarker

            eventEndControl
                .fixedSize()

            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("task-detail-schedule-row")
    }

    @ViewBuilder
    private var scheduleDurationMarker: some View {
        if let timeBlock = draft.timeBlock {
            Text(PlannerCalendarTimeLayout.compactDurationLabel(minutes: timeBlock.durationMinutes))
                .font(.caption.monospacedDigit().weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
                .accessibilityLabel("时长")
                .accessibilityValue(PlannerCalendarTimeLayout.durationLabel(minutes: timeBlock.durationMinutes))
                .accessibilityIdentifier("task-event-duration")
        } else {
            Image(systemName: "arrow.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
        }
    }

    private var eventDateTimeLayout: AnyLayout {
        if dynamicTypeSize.isAccessibilitySize || isCompactWidth {
            AnyLayout(VStackLayout(alignment: .leading, spacing: 6))
        } else {
            AnyLayout(HStackLayout(alignment: .center, spacing: 4))
        }
    }

    private func eventDateTimeControl(
        dateSelection: Binding<Date>,
        startTimeSelection: Binding<Date>?,
        timeKind: TaskEventTimeKind,
        dateTitle: String,
        timeTitle: String,
        dateIdentifier: String,
        timeIdentifier: String,
        includesTime: Bool,
        isPlaceholder: Bool
    ) -> some View {
        eventDateTimeLayout {
            TaskEventDateButton(
                title: dateTitle,
                selection: dateSelection,
                calendar: model.projectCalendar,
                usesTouchMetrics: model.platformCapabilities.platform == .iOS || isCompactWidth,
                isPlaceholder: isPlaceholder,
                identifier: dateIdentifier
            )
            if includesTime {
                eventTimeMenu(
                    timeTitle,
                    kind: timeKind,
                    startTimeSelection: startTimeSelection,
                    identifier: timeIdentifier
                )
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func eventTimeMenu(
        _ title: String,
        kind: TaskEventTimeKind,
        startTimeSelection: Binding<Date>?,
        identifier: String
    ) -> some View {
        let startTime = TaskEventSchedulePolicy.startDateTime(for: draft, calendar: calendar)
        let endTime = TaskEventSchedulePolicy.endDateTime(for: draft, calendar: calendar)
        let startMinute = TaskEventSchedulePolicy.minuteOfDay(
            for: startTime,
            calendar: calendar
        )
        let currentStartMinute = TaskEventSchedulePolicy.minuteOfDay(
            for: startTimeSelection?.wrappedValue ?? startTime,
            calendar: calendar
        )
        let currentDuration = draft.timeBlock?.durationMinutes
            ?? TaskEventSchedulePolicy.defaultDurationMinutes

        let options: [TaskEventTimeMenuOption]
        let selectedID: Int
        let displayValue: String
        let accessibilityValue: String
        let onSelect: (Int) -> Void

        switch kind {
        case .start:
            options = TaskEventSchedulePolicy.startTimeOptions(includingMinute: currentStartMinute)
                .map { minute in
                    TaskEventTimeMenuOption(
                        id: minute,
                        title: PlannerCalendarTimeLayout.clockLabel(minute)
                    )
                }
            selectedID = currentStartMinute
            displayValue = formattedTime(startTime)
            accessibilityValue = displayValue
            onSelect = { minute in
                guard let startTimeSelection else { return }
                let startDay = calendar.startOfDay(for: startTime)
                startTimeSelection.wrappedValue = TaskEventSchedulePolicy.dateTime(
                    on: startDay,
                    minute: minute,
                    calendar: calendar
                )
            }

        case .end:
            options = TaskEventSchedulePolicy.endDurationOptions(includingMinutes: currentDuration)
                .map { duration in
                    let target = PlannerCalendarTimeLayout.clockLabel(startMinute + duration)
                    return TaskEventTimeMenuOption(
                        id: duration,
                        title: target
                    )
                }
            selectedID = currentDuration
            displayValue = formattedTime(endTime)
            accessibilityValue = "\(displayValue)，\(PlannerCalendarTimeLayout.durationLabel(minutes: currentDuration))"
            onSelect = { duration in
                applyTimedEventDuration(duration)
            }
        }

        return MobileMenu(title) {
            ForEach(options) { option in
                Toggle(option.title, isOn: Binding(
                    get: { option.id == selectedID },
                    set: { isSelected in
                        guard isSelected, option.id != selectedID else { return }
                        onSelect(option.id)
                    }
                ))
            }
        } label: {
            HStack(spacing: 4) {
                Text(displayValue)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .accessibilityElement(children: .ignore)
            .padding(.vertical, model.platformCapabilities.platform == .iOS || isCompactWidth ? 10 : 2)
            .contentShape(Rectangle())
            .frame(
                minHeight: model.platformCapabilities.platform == .iOS || isCompactWidth ? 44 : 32,
                alignment: .leading
            )
            // Keep the full pointer/touch target in SwiftUI's AX frame.
            .background(
                Color.clear,
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .frame(
            minHeight: model.platformCapabilities.platform == .iOS || isCompactWidth ? 44 : 32,
            alignment: .leading
        )
        .contentShape(Rectangle())
        .accessibilityLabel(title)
        .accessibilityValue(accessibilityValue)
        .accessibilityIdentifier(identifier)
    }

    private func applyTimedEventDuration(_ minutes: Int) {
        guard draft.timeBlock != nil else { return }
        let bounded = min(
            max(minutes, TaskEventSchedulePolicy.durationRange.lowerBound),
            TaskEventSchedulePolicy.durationRange.upperBound
        )
        draft.timeBlock?.durationMinutes = bounded
        ensureDueDateCoversEventEnd()
    }

    private func formattedTime(_ date: Date) -> String {
        TaskEventSchedulePolicy.projectTimeLabel(date, calendar: model.projectCalendar)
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

    @ViewBuilder
    private var editorStatusMessages: some View {
        if let validationMessage {
            Label(validationMessage, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.red)
                .accessibilityIdentifier("task-validation")
        }

        if let conflict = model.conflict {
            ConflictInlineView(model: model, notice: conflict, dismiss: dismiss)
        }
    }

    @ViewBuilder
    private var sheetFooter: some View {
        if isReadOnly {
            HStack(spacing: 8) {
                Spacer()
                Button("关闭") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("close-task-editor")
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)
            .background(.bar)
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(.separator.opacity(0.7))
                    .frame(height: 0.5)
            }
        } else {
            editableSheetFooter
        }
    }

    private var editableSheetFooter: some View {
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
                Button { isShowingHistory = false } label: {
                    Text("关闭")
                        .frame(minWidth: isCompactWidth ? 44 : nil, minHeight: isCompactWidth ? 44 : nil)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("task-history-close")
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
        .frame(
            minWidth: isCompactWidth ? nil : 380,
            idealWidth: 380,
            maxWidth: isCompactWidth ? .infinity : 380,
            minHeight: 220,
            idealHeight: 420,
            maxHeight: isCompactWidth ? .infinity : 420,
            alignment: .top
        )
    }

    private var currentTask: TaskItem? {
        model.task(withID: draft.taskID)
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
            reminderMinutesBefore: draft.reminderMinutesBefore,
            tags: draft.tags,
            position: draft.position,
            repeatRule: draft.repeatRule,
            travelMinutesBefore: draft.travelMinutesBefore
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
        horizontalSizeClass == .compact || adaptiveLayoutMode == .mobile
    }

    private var usesMacOSPointerLayout: Bool {
        model.platformCapabilities.platform == .macOS && horizontalSizeClass == .regular
    }

    private var sheetBody: some View {
        VStack(spacing: 0) {
            classicTitlebar

            compactSheetContent
                .disabled(isReadOnly)
                .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: layoutMode)

            Divider()
            sheetFooter
        }
        .frame(
            width: isCompactWidth ? nil : (layoutMode == .detail ? 900 : 680),
            height: isCompactWidth ? nil : (layoutMode == .detail ? 760 : 720)
        )
        .background(.background)
        .interactiveDismissDisabled(isSaving)
        .popover(isPresented: $isShowingHistory, arrowEdge: .bottom) {
            taskHistoryPopover
        }
    }

    private var isQuickEntry: Bool { onQuickDismiss != nil && !expandedEditor && !isReadOnly }

    private var mobileEditorSurface: some View {
        Group {
            if isQuickEntry {
                quickComposer
            } else {
                mobileSheetBody
            }
        }
        .disabled(isDeleting)
        .mobileAlert("新建标签", isPresented: $isAddingMobileTag) {
            TextField("标签名称", text: $newMobileTag)
            MobileActionButton("取消", role: .cancel) {}
            MobileActionButton("添加") {
                draft.tags = TaskTagValues.adding(newMobileTag, to: draft.tags)
            }
            .disabled(TaskTagValues.normalized(newMobileTag).isEmpty)
        }
        .mobileSheet(item: $customCalendarOption) { kind in
            TaskCalendarOptionCustomEditorView(
                kind: kind,
                draft: $draft,
                onClose: { customCalendarOption = nil },
                compact: true
            )
            .presentationDetents([.medium, .large])
        }
        .mobileSheet(isPresented: Binding(
            get: { quickDate != nil },
            set: { if !$0 { quickDate = nil } }
        )) {
            quickDatePicker
        }
        .mobileAlert(
            "删除任务？",
            isPresented: Binding(
                get: { pendingMobileDeletion != nil },
                set: { if !$0 { pendingMobileDeletion = nil } }
            ),
            presenting: pendingMobileDeletion
        ) { task in
            MobileActionButton("删除", role: .destructive) {
                deleteMobileTask(task)
            }
            .accessibilityIdentifier("task-delete-confirm")
            MobileActionButton("取消", role: .cancel) {}
                .accessibilityIdentifier("task-delete-cancel")
        } message: { task in
            Text("删除“\(task.title)”后无法撤销。")
        }
        .mobileConfirmationDialog("放弃未保存的更改？", isPresented: $confirmDiscard, titleVisibility: .visible) {
            MobileActionButton("放弃更改", role: .destructive) { dismiss() }
                .accessibilityIdentifier("discard-task-changes")
            MobileActionButton("继续编辑", role: .cancel) {}
        }
    }

    private func deleteMobileTask(_ task: TaskItem) {
        guard !isReadOnly, !isDeleting, !isSaving, !isDuplicating else { return }
        isDeleting = true
        Swift.Task {
            defer { isDeleting = false }
            if await model.deleteTask(task) {
                dismiss()
            }
        }
    }

    private func cancelQuickEntry() {
        guard !isSaving && !isDuplicating else { return }
        if isReadOnly || draft == originalDraft {
            dismiss()
        } else {
            confirmDiscard = true
        }
    }

    private func endMobileInput() {
        isMobileTitleFocused = false
        if isMobileMarkdownFocused { mobileMarkdownDismissRequest.toggle() }
    }

    private func expandEditor() {
        endMobileInput()
        expandedEditor = true
    }

    private var quickComposer: some View {
        VStack(spacing: 0) {
            Button(action: cancelQuickEntry) {
                Color.clear.contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(isSaving)
            .accessibilityLabel("取消编辑")
            .accessibilityIdentifier("cancel-task-editor")
            .keyboardShortcut(mobilePageCovered ? nil : .cancelAction)

            VStack(spacing: 0) {
                TextField(dynamicTypeSize.isAccessibilitySize ? "任务标题" : "例如：今晚读一本好书", text: $draft.title, axis: .vertical)
                    .font(.body.weight(.medium))
                    .textFieldStyle(.plain)
                    .lineLimit(1...2)
                    .focused($isMobileTitleFocused)
                    .frame(minHeight: 44)
                    .padding(.horizontal, 20)
                    .accessibilityLabel("任务标题")
                    .accessibilityIdentifier("task-title")

                mobileNotes(compact: true)
                    .padding(.horizontal, 15)
                if validationMessage != nil || model.conflict != nil {
                    editorStatusMessages.padding(.horizontal, 16)
                }
                HStack(spacing: 0) {
                    mobileKeyboardAccessoryBar
                    if !draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Button(action: save) {
                            if isSaving {
                                ProgressView()
                            } else {
                                Image(systemName: "arrow.up.circle.fill")
                                    .font(.title)
                                    .foregroundStyle(Color.accentColor)
                                    .frame(width: 44, height: 44)
                                    .contentShape(Rectangle())
                            }
                        }
                        .buttonStyle(.plain)
                        .keyboardShortcut(mobilePageCovered ? nil : KeyboardShortcut("s", modifiers: .command))
                        .accessibilityLabel("保存任务")
                        .accessibilityIdentifier("save-task")
                    }
                }
            }
            .padding(.trailing, 2)
            .disabled(isSaving)
            .padding(.top, 6)
            .frame(maxWidth: .infinity)
            .background {
                let panel = UnevenRoundedRectangle(topLeadingRadius: 20, topTrailingRadius: 20)
                Group {
                    if colorScheme == .dark {
                        panel.fill(.background.secondary)
                    } else {
                        panel.fill(.background)
                    }
                }
                .ignoresSafeArea(.container, edges: .bottom)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("mobile-quick-composer")
            .accessibilityAction(named: "展开任务详情") { expandEditor() }
            .accessibilityAction(.escape) { cancelQuickEntry() }
            .onAppear { isMobileTitleFocused = true }
        }
        .background(Color.black.opacity(0.20).ignoresSafeArea())
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
    }

    private var mobileSheetBody: some View {
        NavigationStack {
            mobileEditorContent
                .disabled(isReadOnly)
                .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: layoutMode)
                .toolbarTitleDisplayMode(.inline)
                .toolbar {
                    if model.platformCapabilities.platform == .iOS {
                        mobileEditorNavigationBar
                    }
                }
                .safeAreaInset(edge: .top, spacing: 0) {
                    // The in-window Mac editor provides its own navigation actions.
                    if model.platformCapabilities.platform == .macOS {
                        HStack(spacing: 8) {
                            mobileCancel
                            Spacer(minLength: 0)
                            mobileTitle
                            Spacer(minLength: 0)
                            if currentTask != nil { mobileMore.labelStyle(.iconOnly) }
                            if !isReadOnly { mobileSave.buttonStyle(.borderedProminent) }
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 4)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("task-editor-navigation-bar")
                    }
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    if !isReadOnly, mobileInputContext != nil {
                        mobileKeyboardAccessoryBar
                            .background(.bar)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(reduceMotion ? nil : .snappy(duration: 0.22), value: mobileInputContext)
                .interactiveDismissDisabled(isSaving || isDuplicating || isDeleting || (!isReadOnly && draft != originalDraft))
                .mobileSheet(isPresented: $isShowingHistory) {
                    taskHistoryPopover
                        .presentationDetents([.medium, .large])
                }
                .onAppear {
                    if onQuickDismiss == nil { focusNewTaskTitleIfNeeded() }
                }
        }
        .frame(idealWidth: 402, idealHeight: 680)
    }

    @ToolbarContentBuilder
    private var mobileEditorNavigationBar: some ToolbarContent {
        ToolbarItem(placement: .cancellationAction) { mobileCancel }
        ToolbarItem(placement: .principal) { mobileTitle }
        if currentTask != nil {
            ToolbarItem(placement: .primaryAction) { mobileMore }
        }
        if !isReadOnly {
            ToolbarItem(placement: .confirmationAction) { mobileSave }
        }
    }

    private var mobileCancel: some View {
        Button { cancelQuickEntry() } label: {
            Text(isReadOnly ? "关闭" : "取消")
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .disabled(isSaving || isDuplicating)
        .keyboardShortcut(mobilePageCovered ? nil : .cancelAction)
        .accessibilityIdentifier(isReadOnly ? "close-task-editor" : "cancel-task-editor")
    }

    private var mobileTitle: some View {
        Text(titleText)
            .font(.headline)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("task-detail")
    }

    private var mobileMore: some View {
        MobileMenu("更多操作") {
            MobileActionButton("历史", systemImage: "clock.arrow.circlepath") { isShowingHistory = true }
                .accessibilityIdentifier("task-history-button")
            if !isReadOnly {
                MobileActionButton(isDuplicating ? "复制中…" : "复制", systemImage: "square.on.square") {
                    duplicateTask()
                }
                .disabled(isSaving || isDuplicating)
                .accessibilityIdentifier("duplicate-task")
                Divider()
                MobileActionButton("删除", systemImage: "trash", role: .destructive) {
                    pendingMobileDeletion = currentTask
                }
                .disabled(isSaving || isDuplicating)
                .accessibilityIdentifier("delete-task")
            }
        } label: {
            Label("更多操作", systemImage: "ellipsis")
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("task-editor-more")
    }

    private var mobileSave: some View {
        Button(action: save) {
            if isSaving {
                ProgressView().controlSize(.small)
            } else {
                Text("保存")
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
            }
        }
        .disabled(isSaving || isDuplicating || draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        .keyboardShortcut(mobilePageCovered ? nil : KeyboardShortcut("s", modifiers: .command))
        .accessibilityIdentifier("save-task")
    }

    // MARK: - Mobile editor surface

    private var mobileInputContext: TaskEditorMobileInputContext? {
        if isMobileTitleFocused { return .title }
        if isMobileMarkdownFocused { return .notes }
        return isQuickEntry ? .title : nil
    }

    private var mobileEditorContent: some View {
        Form {
            mobileInputSection
            mobileStatusSection
            mobilePropertySection
            mobileScheduleSection
        }
        .formStyle(.grouped)
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("task-editor-form")
    }

    private var mobileProject: ProjectSummary? {
        if model.isReadOnlyAggregate { return model.aggregateProjectLookup[draft.projectID] }
        if let project = model.selectedProject, project.id == draft.projectID { return project }
        return model.projects.first { $0.id == draft.projectID }
    }

    private func mobileNotes(compact: Bool) -> some View {
        MarkdownEditorView(
            text: $draft.notes,
            mode: $markdownMode,
            title: "描述",
            showsHeader: false,
            showsToolbar: false,
            paneHeight: compact ? max(48, quickNotesHeight) : (layoutMode == .compact ? 132 : 300),
            isQuickEntry: compact,
            showsBackground: false,
            modeControlStyle: .menu,
            toolbarMetrics: .touch,
            headerLeadingInset: 0,
            activeFormatsBinding: $mobileMarkdownActiveFormats,
            formatCommandBinding: $pendingMobileMarkdownCommand,
            dismissFocusRequest: mobileMarkdownDismissRequest,
            onFocusChange: { focused in
                isMobileMarkdownFocused = focused
            }
        )
    }

    private var mobileInputSection: some View {
        Section {
            titleInput
                .font(.title2.weight(.semibold))
                .focused($isMobileTitleFocused)
                .frame(minHeight: 44)

            mobileNotes(compact: false)
        } header: {
            HStack(spacing: 8) {
                if let project = mobileProject {
                    let workspaceName = mobileTaskWorkspace.flatMap {
                        $0.id == (project.workspaceID ?? model.workspaceID) ? $0.name : nil
                    }
                    Label {
                        HStack(spacing: 5) {
                            if let workspaceName, !dynamicTypeSize.isAccessibilitySize {
                                Text(workspaceName).lineLimit(1)
                                Image(systemName: "chevron.forward").font(.caption2)
                            }
                            Text(project.name).fontWeight(.medium).layoutPriority(1)
                        }
                    } icon: {
                        Image(systemName: "folder")
                    }
                    .font(.subheadline)
                    .foregroundStyle(Color.primary.opacity(0.72))
                    .textCase(nil)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("所属项目")
                    .accessibilityValue([workspaceName, project.name].compactMap { $0 }.joined(separator: "，"))
                    .accessibilityIdentifier("mobile-task-project")
                }
                Spacer(minLength: 0)
                if onQuickDismiss != nil && !isReadOnly {
                    Button {
                        endMobileInput()
                        expandedEditor = false
                    } label: {
                        Image(systemName: "rectangle.compress.vertical")
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("返回快速编辑")
                    .accessibilityIdentifier("mobile-input-collapse")
                }
                Button {
                    layoutModeBinding.wrappedValue = layoutMode == .compact ? .detail : .compact
                } label: {
                    Image(systemName: layoutMode == .compact
                        ? "arrow.up.left.and.arrow.down.right" : "arrow.down.right.and.arrow.up.left")
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(layoutMode == .compact ? "展开描述" : "收起描述")
                .accessibilityIdentifier("task-editor-layout-mode")
            }
        }
    }

    private var mobilePropertySection: some View {
        Section {
            MobilePicker("优先级", selection: $draft.priority) {
                ForEach(orderedPriorities) { priority in
                    Label(priority.title, systemImage: "flag.fill").tag(priority)
                }
            }
            .pickerStyle(.menu)
            .frame(minHeight: 44)
            .accessibilityIdentifier("task-priority")

            MobilePicker("状态", selection: $draft.status) {
                ForEach(orderedStatuses) { status in
                    Label(status.title, systemImage: status.symbol).tag(status)
                }
            }
            .pickerStyle(.menu)
            .frame(minHeight: 44)
            .accessibilityIdentifier("task-status")

            assigneeFormRow
            tagFormRow
        }
    }

    private var mobileScheduleSection: some View {
        Section("日程") {
            allDayFormRow
            eventStartFormRow
            eventEndFormRow
            repeatFormRow
            travelTimeFormRow
            reminderFormRow
        }
    }

    @ViewBuilder
    private var mobileStatusSection: some View {
        if validationMessage != nil || model.conflict != nil {
            Section {
                editorStatusMessages
            }
        }
    }

    @ViewBuilder
    private var mobileKeyboardAccessoryBar: some View {
        switch mobileInputContext {
        case .title:
            mobileTitleKeyboardToolbar
        case .notes:
            MobileMarkdownKeyboardToolbar(
                activeFormats: mobileMarkdownActiveFormats,
                mode: markdownMode,
                onCommand: { command in
                    pendingMobileMarkdownCommand = command
                },
                onModeChange: { markdownMode = $0 },
                onDismiss: { mobileMarkdownDismissRequest.toggle() }
            )
        case .none:
            EmptyView()
        }
    }

    private var mobileTitleKeyboardToolbar: some View {
        MobileInputToolbar(onDismiss: {
            if isMobileTitleFocused {
                isMobileTitleFocused = false
            } else {
                cancelQuickEntry()
            }
        }, closesEditor: !isMobileTitleFocused) {
            mobileScheduleQuickMenu
            mobilePriorityQuickMenu
            mobileTagQuickMenu
            mobileAssigneeQuickMenu
        } secondary: {
            mobileSecondaryInputMenu
        }
        .id(isMobileTitleFocused)
        .accessibilityIdentifier("mobile-keyboard-task-toolbar")
    }

    private var mobilePriorityQuickMenu: some View {
        MobileMenu("优先级") {
            ForEach(orderedPriorities) { priority in
                MobileActionButton {
                    draft.priority = priority
                } label: {
                    Label(
                        "\(priority.code) \(priority.title)\(draft.priority == priority ? " ✓" : "")",
                        systemImage: "flag.fill"
                    )
                }
                .accessibilityIdentifier("mobile-input-priority-\(priority.rawValue)")
            }
        } label: {
            mobileAccessoryMenuLabel(
                systemName: draft.priority == .medium ? "flag" : "flag.fill",
                iconColor: draft.priority == .medium ? .secondary : draft.priority.tint,
                accessibilityLabel: "优先级",
                accessibilityValue: draft.priority.title
            )
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityIdentifier("mobile-input-priority-menu")
    }

    private var mobileStatusQuickMenu: some View {
        MobileMenu("状态") {
            ForEach(orderedStatuses) { status in
                MobileActionButton {
                    draft.status = status
                } label: {
                    Label(
                        "\(status.title)\(draft.status == status ? " ✓" : "")",
                        systemImage: status.symbol
                    )
                }
                .accessibilityIdentifier("mobile-input-status-\(status.rawValue)")
            }
        } label: {
            mobileAccessoryMenuLabel(
                systemName: draft.status.symbol,
                iconColor: draft.status.tint,
                accessibilityLabel: "状态",
                accessibilityValue: draft.status.title
            )
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityIdentifier("mobile-input-status-menu")
    }

    private var mobileScheduleQuickMenu: some View {
        MobileMenu("日程") {
            Section(mobileQuickScheduleSummary) {
                MobileActionButton("今天") {
                    setMobileQuickScheduleDate(model.projectToday)
                }
                .accessibilityIdentifier("mobile-input-schedule-today")
                MobileActionButton("明天") {
                    setMobileQuickScheduleDate(
                        calendar.date(byAdding: .day, value: 1, to: model.projectToday)
                            ?? model.projectToday
                    )
                }
                .accessibilityIdentifier("mobile-input-schedule-tomorrow")
                MobileActionButton("一周后") {
                    setMobileQuickScheduleDate(
                        calendar.date(byAdding: .day, value: 7, to: model.projectToday)
                            ?? model.projectToday
                    )
                }
                .accessibilityIdentifier("mobile-input-schedule-next-week")
                MobileActionButton("选择日期…", systemImage: "calendar") {
                    quickDate = quickScheduleDay
                }
                .accessibilityIdentifier("mobile-input-schedule-date")
            }

            if draft.timeBlock == nil {
                MobileActionButton("添加时间块") {
                    allDayBinding.wrappedValue = false
                }
                .accessibilityIdentifier("mobile-input-schedule-timed")
            } else {
                MobileActionButton("改为全天") {
                    allDayBinding.wrappedValue = true
                }
                .accessibilityIdentifier("mobile-input-schedule-all-day")
            }
            if isQuickEntry {
                MobileMenu("行程时间", systemImage: "car") { travelTimeOptions }
                MobileActionButton("完整日程…", systemImage: "calendar.badge.clock", action: expandEditor)
            }
        } label: {
            mobileAccessoryMenuLabel(
                systemName: draft.timeBlock == nil ? "calendar" : "clock",
                iconColor: draft.dueDate == originalDraft.dueDate && draft.timeBlock == nil ? .secondary : .accentColor,
                accessibilityLabel: "日程",
                accessibilityValue: mobileQuickScheduleSummary
            )
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityIdentifier("mobile-input-schedule-menu")
    }

    private var mobileAssigneeQuickMenu: some View {
        MobileMenu("负责人") {
            MobileActionButton {
                draft.assigneeIDs.removeAll()
            } label: {
                Label("未分配", systemImage: draft.assigneeIDs.isEmpty ? "checkmark" : "person.crop.circle")
            }
            .accessibilityIdentifier("mobile-input-assignee-unassigned")

            ForEach(model.people) { person in
                MobileActionButton {
                    toggleAssignee(person.id)
                } label: {
                    Label(
                        person.name,
                        systemImage: draft.assigneeIDs.contains(person.id) ? "checkmark" : "person"
                    )
                }
                .accessibilityIdentifier("mobile-input-assignee-\(person.id)")
            }
        } label: {
            mobileAccessoryMenuLabel(
                systemName: "person.crop.circle",
                iconColor: draft.assigneeIDs.isEmpty ? .secondary : .accentColor,
                accessibilityLabel: "负责人",
                accessibilityValue: mobileQuickAssigneeSummary
            )
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .accessibilityIdentifier("mobile-input-assignee-menu")
    }

    @ViewBuilder
    private var mobileSecondaryInputMenu: some View {
        MobileMenu("重复") {
            repeatOptions
        } label: {
            mobileAccessoryMenuLabel(
                systemName: "repeat",
                iconColor: draft.repeatRule == nil ? .primary : .accentColor,
                accessibilityLabel: "重复", accessibilityValue: TaskRepeatPolicy.title(for: draft.repeatRule)
            )
        }
        .accessibilityIdentifier("mobile-input-repeat")
        mobileStatusQuickMenu
        MobileMenu("提醒") {
            reminderOptions
        } label: {
            mobileAccessoryMenuLabel(
                systemName: draft.reminderMinutesBefore == nil ? "bell" : "bell.fill",
                iconColor: draft.reminderMinutesBefore == nil ? .primary : .accentColor,
                accessibilityLabel: "提醒", accessibilityValue: TaskReminderPolicy.title(for: draft.reminderMinutesBefore)
            )
        }
        .accessibilityIdentifier("mobile-input-reminder")
        if isQuickEntry {
            Button(action: expandEditor) {
                Image(systemName: "arrow.up.left.and.arrow.down.right")
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("展开任务详情")
            .accessibilityIdentifier("mobile-input-expand")
        } else {
            mobileTravelMenu
        }
    }

    private var mobileTravelMenu: some View {
        MobileMenu("行程时间") {
            travelTimeOptions
        } label: {
            Label("行程时间", systemImage: "car").labelStyle(.iconOnly)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityIdentifier("mobile-input-travel")
    }

    private var mobileTagQuickMenu: some View {
        MobileMenu("标签") {
            MobileActionButton("新建标签…", systemImage: "plus") {
                newMobileTag = ""
                isAddingMobileTag = true
            }
            Divider()
            ForEach(TaskTagValues.options(available: model.availableTags, selected: draft.tags), id: \.self) { tag in
                Toggle(tag, isOn: Binding(
                    get: { TaskTagValues.contains(tag, in: draft.tags) },
                    set: { enabled in
                        if TaskTagValues.contains(tag, in: draft.tags) != enabled {
                            draft.tags = TaskTagValues.toggling(tag, in: draft.tags)
                        }
                    }
                ))
            }
        } label: {
            mobileAccessoryMenuLabel(
                systemName: draft.tags.isEmpty ? "tag" : "tag.fill",
                iconColor: draft.tags.isEmpty ? .secondary : .accentColor,
                accessibilityLabel: "标签", accessibilityValue: draft.tags.isEmpty ? "无标签" : draft.tags.joined(separator: "、")
            )
        }
        .accessibilityIdentifier("mobile-input-tags")
    }

    private func mobileAccessoryMenuLabel(
        systemName: String,
        iconColor: Color,
        accessibilityLabel: String,
        accessibilityValue: String
    ) -> some View {
        Image(systemName: systemName)
            .font(.body.weight(.medium))
            .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            .foregroundStyle(iconColor)
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .accessibilityLabel(accessibilityLabel)
            .accessibilityValue(accessibilityValue)
    }

    private var quickScheduleDay: Date {
        draft.timeBlock == nil ? draft.dueDate : (draft.plannedDate ?? draft.startDate ?? draft.dueDate)
    }

    private var mobileQuickScheduleSummary: String {
        let day = quickScheduleDay
        let date: String
        if calendar.isDate(day, inSameDayAs: model.projectToday) {
            date = "今天"
        } else if let tomorrow = calendar.date(byAdding: .day, value: 1, to: model.projectToday),
                  calendar.isDate(day, inSameDayAs: tomorrow) {
            date = "明天"
        } else {
            date = TaskEventSchedulePolicy.projectDateLabel(day, calendar: calendar)
        }
        guard let block = draft.timeBlock else { return date }
        let end = block.startMinute + block.durationMinutes
        let nextDay = end >= 1_440 ? "次日 " : ""
        return "\(date) \(PlannerCalendarTimeLayout.clockLabel(block.startMinute))–\(nextDay)\(PlannerCalendarTimeLayout.clockLabel(end % 1_440))"
    }

    private var quickDatePicker: some View {
        MobileUtilityPage(
            title: "选择日期", isMac: model.platformCapabilities.platform == .macOS,
            leading: MobileBarAction(title: "取消", identifier: "mobile-date-cancel") { quickDate = nil },
            trailing: MobileBarAction(title: "完成", identifier: "mobile-date-apply") {
                if let day = quickDate { setMobileQuickScheduleDate(day) }
                quickDate = nil
            }
        ) {
            ScrollView {
                let selection = Binding<Date>(
                    get: { quickDate ?? quickScheduleDay },
                    set: { quickDate = $0 }
                )
                MobileDateGrid(
                    selection: selection,
                    calendar: calendar,
                    identifier: "mobile-date-calendar",
                    today: model.projectToday
                ) {
                    DatePicker("日程日期", selection: selection, displayedComponents: .date)
                        .datePickerStyle(.graphical)
                        .labelsHidden()
                        .environment(\.calendar, calendar)
                        .environment(\.timeZone, model.projectTimeZone)
                        .padding(.horizontal, 12)
                        .accessibilityIdentifier("mobile-date-calendar")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private var mobileQuickAssigneeSummary: String {
        if draft.assigneeIDs.isEmpty { return "负责人" }
        if draft.assigneeIDs.count == 1 {
            return model.actorName(for: draft.assigneeIDs[0])
        }
        return "\(draft.assigneeIDs.count) 人"
    }

    private func setMobileQuickScheduleDate(_ date: Date) {
        draft.moveMobileSchedule(to: date, calendar: calendar)
        if draft.timeBlock != nil { ensureDueDateCoversEventEnd() }
    }

    private func focusNewTaskTitleIfNeeded() {
        guard draft.isNew, !isReadOnly else { return }
        Swift.Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(220))
            guard !Task.isCancelled else { return }
            isMobileTitleFocused = true
        }
    }


    private var titleText: String {
        if isReadOnly { return "查看任务" }
        return draft.isNew ? "新建任务" : "修改任务"
    }

    private var popoverBody: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Text(isReadOnly ? "查看任务" : (draft.isNew ? "新建任务" : "编辑任务"))
                    .font(.headline.weight(.semibold))
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: 8)
                editorLayoutControl(width: isCompactWidth ? 112 : 132)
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
                .disabled(isReadOnly)

            Divider()

            popoverFooter
        }
        .frame(
            maxWidth: isCompactWidth ? .infinity : nil,
            maxHeight: isCompactWidth ? .infinity : nil
        )
        .frame(
            width: isCompactWidth ? (presentation == .anchoredPopover ? 320 : nil) : (layoutMode == .detail ? 720 : 420),
            height: isCompactWidth ? (presentation == .anchoredPopover ? 520 : nil) : (layoutMode == .detail ? 720 : 680)
        )
        .background(.background)
        .interactiveDismissDisabled(isSaving)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("task-editor-popover")
    }

    @ViewBuilder
    private var popoverFooter: some View {
        if isReadOnly {
            HStack {
                Spacer()
                Button("关闭") { dismiss() }
                    .buttonStyle(.bordered)
                    .accessibilityIdentifier("close-task-editor")
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
        } else {
            editablePopoverFooter
        }
    }

    private var editablePopoverFooter: some View {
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
        guard !isReadOnly, !isSaving, !isDuplicating else { return }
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
        if onQuickDismiss != nil { endMobileInput() }
        isSaving = true
        let createsTask = draft.isNew
        var submitted = draft
        submitted.title = trimmedTitle
        Swift.Task {
            let saved = await model.saveTask(submitted)
            isSaving = false
            if saved {
                if createsTask {
                    if onQuickDismiss != nil, model.viewMode == .board {
                        model.mobileBoardScope.revealCreatedTask(submitted)
                    }
                    guideRecorder?(.createTodo)
                }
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

extension TaskDraft {
    /// Move the entire span in project-local calendar days. A one-day task can
    /// move either way, even when its previous start was later than the choice.
    mutating func moveMobileSchedule(to date: Date, calendar: Calendar) {
        let anchor = timeBlock == nil ? dueDate : (plannedDate ?? startDate ?? dueDate)
        let target = calendar.startOfDay(for: date)
        let delta = calendar.dateComponents([.day], from: calendar.startOfDay(for: anchor), to: target).day ?? 0
        guard delta != 0 else { return }
        func shifted(_ day: Date) -> Date {
            calendar.date(byAdding: .day, value: delta, to: calendar.startOfDay(for: day)) ?? target
        }
        startDate = startDate.map(shifted)
        dueDate = shifted(dueDate)
        plannedDate = plannedDate.map(shifted) ?? startDate ?? target
    }
}

private struct TaskCalendarOptionCustomEditorView: View {
    let kind: TaskCalendarOptionCustomKind
    let compact: Bool
    @Binding var draft: TaskDraft
    let onClose: () -> Void

    @State private var repeatInterval: Int
    @State private var repeatUnit: TaskRepeatUnit
    @State private var travelMinutes: Int
    @State private var reminderMinutes: Int

    init(
        kind: TaskCalendarOptionCustomKind,
        draft: Binding<TaskDraft>,
        onClose: @escaping () -> Void,
        compact: Bool = false
    ) {
        self.compact = compact
        self.kind = kind
        self._draft = draft
        self.onClose = onClose
        let current = draft.wrappedValue
        let repeatSeed = Self.repeatSeed(for: current.repeatRule)
        _repeatInterval = State(initialValue: repeatSeed.interval)
        _repeatUnit = State(initialValue: repeatSeed.unit)
        _travelMinutes = State(initialValue: current.travelMinutesBefore ?? 30)
        _reminderMinutes = State(initialValue: current.reminderMinutesBefore ?? 15)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(kind.title)
                    .font(.headline.weight(.semibold))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 6)

            Form {
                switch kind {
                case .repeatRule:
                    repeatFields
                case .travelTime:
                    minuteFields(
                        title: "提前",
                        minutes: $travelMinutes,
                        range: 5...1_440,
                        identifier: "task-travel-custom-minutes",
                        helper: "5–1440 分钟，5 分钟步进"
                    )
                case .reminder:
                    minuteFields(
                        title: "提前",
                        minutes: $reminderMinutes,
                        range: 0...10_080,
                        identifier: "task-reminder-custom-minutes",
                        helper: "0 表示开始时；5–10080 分钟，5 分钟步进"
                    )
                }

                Section {
                    Text(helperText)
                        .font(.caption)
                        .foregroundStyle(isValid ? Color.secondary : Color.red)
                        .accessibilityIdentifier("task-calendar-option-custom-help")
                }
            }
            .formStyle(.grouped)
            .scrollContentBackground(.hidden)

            Divider()
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Button(action: onClose) {
                    Text("取消").frame(minWidth: compact ? 44 : nil, minHeight: compact ? 44 : nil)
                }
                .keyboardShortcut(.cancelAction)
                Button(action: save) {
                    Text("设置").frame(minWidth: compact ? 44 : nil, minHeight: compact ? 44 : nil)
                }
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
                .disabled(!isValid)
                .accessibilityIdentifier("task-calendar-option-custom-save")
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
        }
        .frame(width: compact ? nil : 300, height: compact ? nil : (kind == .repeatRule ? 250 : 200))
        .frame(idealWidth: compact ? 380 : nil, idealHeight: compact ? 350 : nil)
        .background(.background)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("task-calendar-option-custom-editor")
    }

    @ViewBuilder
    private var repeatFields: some View {
        Section {
            LabeledContent("间隔") {
                HStack(spacing: 8) {
                    TextField("", value: $repeatInterval, format: .number)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 64)
                        .accessibilityLabel("重复间隔")
                        .accessibilityIdentifier("task-repeat-custom-interval")
                    Stepper(
                        "",
                        value: $repeatInterval,
                        in: TaskRepeatRule.minimumCustomInterval...TaskRepeatRule.maximumCustomInterval
                    )
                    .labelsHidden()
                    .accessibilityLabel("调整重复间隔")
                }
            }
            LabeledContent("单位") {
                Picker("单位", selection: $repeatUnit) {
                    ForEach(TaskRepeatUnit.allCases) { unit in
                        Text(unit.title).tag(unit)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityIdentifier("task-repeat-custom-unit")
            }
        }
    }

    @ViewBuilder
    private func minuteFields(
        title: String,
        minutes: Binding<Int>,
        range: ClosedRange<Int>,
        identifier: String,
        helper: String
    ) -> some View {
        Section {
            LabeledContent(title) {
                HStack(spacing: 8) {
                    TextField("", value: minutes, format: .number)
                        .labelsHidden()
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 72)
                        .accessibilityLabel("分钟数")
                        .accessibilityHint(helper)
                        .accessibilityIdentifier(identifier)
                    Stepper("", value: minutes, in: range, step: 5)
                        .labelsHidden()
                        .accessibilityLabel("调整分钟数")
                    Text("分钟")
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var isValid: Bool {
        switch kind {
        case .repeatRule:
            (TaskRepeatRule.minimumCustomInterval...TaskRepeatRule.maximumCustomInterval)
                .contains(repeatInterval)
        case .travelTime:
            (5...1_440).contains(travelMinutes) && travelMinutes % 5 == 0
        case .reminder:
            (0...10_080).contains(reminderMinutes) && reminderMinutes % 5 == 0
        }
    }

    private var helperText: String {
        switch kind {
        case .repeatRule:
            isValid
                ? "每 \(repeatInterval) \(repeatUnit.title)"
                : "重复间隔必须为 1–99"
        case .travelTime:
            "5–1440 分钟，5 分钟步进"
        case .reminder:
            "0 表示开始时；5–10080 分钟，5 分钟步进"
        }
    }

    private func save() {
        guard isValid else { return }
        switch kind {
        case .repeatRule:
            draft.repeatRule = repeatInterval == 1
                ? TaskRepeatRule.preset(for: repeatUnit)
                : .every(interval: repeatInterval, unit: repeatUnit)
        case .travelTime:
            draft.travelMinutesBefore = travelMinutes
        case .reminder:
            draft.reminderMinutesBefore = reminderMinutes
        }
        onClose()
    }

    private static func repeatSeed(
        for rule: TaskRepeatRule?
    ) -> (interval: Int, unit: TaskRepeatUnit) {
        switch rule {
        case nil:
            return (2, .week)
        case .daily?:
            return (1, .day)
        case .weekly?:
            return (1, .week)
        case .monthly?:
            return (1, .month)
        case .yearly?:
            return (1, .year)
        case let .every(interval, unit)?:
            return (interval, unit)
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

private struct TaskEventDateButton: View {
    let title: String
    @Binding var selection: Date
    let calendar: Calendar
    let usesTouchMetrics: Bool
    let isPlaceholder: Bool
    let identifier: String

    @Environment(\.locale) private var locale
    @State private var isPresentingCalendar = false

    private var formattedDate: String {
        TaskEventSchedulePolicy.projectDateLabel(selection, calendar: calendar)
    }

    private var spokenDate: Text {
        let dateLabel = ProjectDatePickerPresentation.dateLabel(
            selection,
            calendar: calendar,
            locale: locale
        )
        return isPlaceholder
            ? Text("未设置；选择器显示 \(dateLabel)")
            : Text(verbatim: dateLabel)
    }

    var body: some View {
        Button {
            isPresentingCalendar = true
        } label: {
            Text(formattedDate)
                .font(.callout.monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .padding(.vertical, usesTouchMetrics ? 10 : 2)
                .frame(minHeight: usesTouchMetrics ? 44 : 32, alignment: .leading)
                // Keep the full pointer/touch target in SwiftUI's AX frame.
                .background(
                    Color.clear,
                    in: RoundedRectangle(cornerRadius: 6, style: .continuous)
                )
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(minHeight: usesTouchMetrics ? 44 : 32, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityLabel(title)
        .accessibilityValue(spokenDate)
        .accessibilityHint("打开日历")
        .accessibilityIdentifier(identifier)
        .mobilePopover(
            isPresented: $isPresentingCalendar,
            title: title,
            attachmentAnchor: .rect(.bounds),
            arrowEdge: .bottom
        ) {
            MobileDateGrid(
                selection: $selection,
                calendar: calendar,
                identifier: "\(identifier)-calendar",
                isPlaceholder: isPlaceholder,
                onSelection: { isPresentingCalendar = false }
            ) {
                DatePicker(title, selection: $selection, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .modifier(ProjectDatePickerPresentation(
                        date: selection,
                        calendar: calendar,
                        usesMacProjectCalendar: true,
                        isPlaceholder: isPlaceholder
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

struct TaskEditorPopoverModifier: ViewModifier {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.kshiftAdaptiveLayoutMode) private var adaptiveLayoutMode
    @ObservedObject var model: AppModel
    @Binding var draft: TaskDraft?
    let arrowEdge: Edge
    let attachmentAnchor: PopoverAttachmentAnchor

    @ViewBuilder
    func body(content: Content) -> some View {
        if adaptiveLayoutMode == .mobile {
            content.mobileSheet(item: $draft) { draft in
                TaskEditorView(
                    model: model,
                    initialDraft: draft,
                    presentation: .sheet
                )
            }
        } else {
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
