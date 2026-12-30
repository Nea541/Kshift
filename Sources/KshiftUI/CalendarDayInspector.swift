import KshiftCore
import KshiftPresentation
import SwiftUI

/// Shared Apple Calendar-style day workspace used by Calendar `.day` and
/// People Schedule `.day`: hour timeline on the leading side, mini-month and
/// selected-event inspector on the trailing side.
struct PlannerCalendarDayWorkspace: View {
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ObservedObject var model: AppModel
    @State private var selectedTaskID: String?

    var body: some View {
        GeometryReader { proxy in
            let showsInspector = horizontalSizeClass != .compact && proxy.size.width >= 860
            HStack(spacing: 0) {
                PlannerCalendarTimelineView(
                    model: model,
                    presentation: .day,
                    opensDetailsOnTap: false,
                    onSelectTask: { task in
                        if horizontalSizeClass == .compact {
                            model.presentDetails(task)
                        } else {
                            selectedTaskID = task.id
                        }
                    }
                )

                if showsInspector {
                    Divider().opacity(0.55)
                    PlannerCalendarDayInspector(
                        model: model,
                        selectedTaskID: $selectedTaskID
                    )
                    .frame(width: inspectorWidth(for: proxy.size.width))
                }
            }
            .mobileSheet(isPresented: compactInspectorBinding(isWide: showsInspector)) {
                PlannerCalendarDayInspectorSheet(
                    model: model,
                    selectedTaskID: $selectedTaskID
                )
                .frame(
                    minWidth: horizontalSizeClass == .compact ? nil : 320,
                    minHeight: horizontalSizeClass == .compact ? nil : 520
                )
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendar-day-workspace")
        .accessibilityLabel("Apple 日历式日视图，\(selectedDateTitle)")
    }

    private var selectedDateTitle: String {
        model.selectedDate.formatted(
            Date.FormatStyle(timeZone: model.projectTimeZone)
                .year()
                .month()
                .day()
                .weekday(.wide)
        )
    }

    private func inspectorWidth(for width: CGFloat) -> CGFloat {
        min(max(width * 0.27, 280), 320)
    }

    private func compactInspectorBinding(isWide: Bool) -> Binding<Bool> {
        Binding(
            get: { !isWide && selectedTaskID != nil },
            set: { isPresented in
                if !isPresented { selectedTaskID = nil }
            }
        )
    }
}

struct PlannerCalendarDayInspector: View {
    @ObservedObject var model: AppModel
    @Binding var selectedTaskID: String?
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ScaledMetric(relativeTo: .callout) private var inspectorLabelWidth: CGFloat = 46
    @State private var editDraft: TaskDraft?
    @State private var markdownEditDraft: TaskDraft?
    @State private var isHoveringDescription = false

    private var calendar: Calendar { model.projectCalendar }
    private var selectedTask: TaskItem? { model.task(withID: selectedTaskID) }
    private let miniMonthPointerTarget: CGFloat = 32

    private var usesExpandedTouchTargets: Bool {
        model.platformCapabilities.platform == .iOS || horizontalSizeClass == .compact
    }

    private var miniMonthControlTarget: CGFloat {
        usesExpandedTouchTargets ? 44 : miniMonthPointerTarget
    }

    var body: some View {
        VStack(spacing: 0) {
            miniMonth
                .padding(.horizontal, 12)
                .padding(.top, 8)
                .padding(.bottom, 6)

            Divider().opacity(0.55)

            Group {
                if let selectedTask {
                    eventDetails(selectedTask)
                } else {
                    noSelectionState
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .background(.background)
        .onChange(of: selectedTaskID) { _, _ in
            editDraft = nil
            markdownEditDraft = nil
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendar-day-inspector")
        .accessibilityLabel("日视图详情辅助栏")
    }

    private var miniMonth: some View {
        let days = PlannerCalendarLayout.compactDisplayedDays(
            for: model.selectedDate,
            calendar: calendar
        )
        let weekdaySymbols = PlannerCalendarLayout.weekdaySymbols(calendar: calendar)
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 1), count: 7)

        return VStack(spacing: 4) {
            HStack(spacing: 8) {
                Text(monthTitle)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button("今天") {
                    model.selectToday()
                    selectedTaskID = nil
                }
                .buttonStyle(.borderless)
                .font(.caption.weight(.semibold))
                .frame(minWidth: 44, minHeight: miniMonthControlTarget)
                .contentShape(Rectangle())
                .accessibilityIdentifier("calendar-day-inspector-today")
            }

            LazyVGrid(columns: columns, spacing: 1) {
                ForEach(weekdaySymbols, id: \.self) { symbol in
                    Text(symbol)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 16)
                        .accessibilityHidden(true)
                }

                ForEach(days) { day in
                    miniMonthDay(day)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendar-day-mini-month")
        .accessibilityLabel("迷你月历，\(monthTitle)")
    }

    private func miniMonthDay(_ day: PlannerCalendarGridDay) -> some View {
        let isToday = calendar.isDate(day.date, inSameDayAs: model.projectToday)
        let isSelected = calendar.isDate(day.date, inSameDayAs: model.selectedDate)
        let occurrences = PlannerCalendarTimeLayout.occurrences(
            on: day.date,
            from: model.filteredTasks,
            calendar: calendar
        )
        let dayKey = PlannerCalendarTimeLayout.dayKey(for: day.date, calendar: calendar)

        return Button {
            model.selectDate(day.date)
            selectedTaskID = nil
        } label: {
            VStack(spacing: 1) {
                Text("\(calendar.component(.day, from: day.date))")
                    .font(.caption.monospacedDigit().weight(isSelected || isToday ? .bold : .medium))
                    .foregroundStyle(dayNumberForeground(isSelected: isSelected, isToday: isToday, belongs: day.belongsToDisplayedMonth))
                    .frame(width: 24, height: 24)
                    .background {
                        if isSelected {
                            Circle().fill(Color.accentColor)
                        }
                    }
                Circle()
                    .fill(occurrences.isEmpty ? Color.clear : Color.accentColor)
                    .frame(width: 3.5, height: 3.5)
            }
            .frame(maxWidth: .infinity, minHeight: miniMonthControlTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(miniMonthDayAccessibilityLabel(day.date, count: occurrences.count, isToday: isToday, isSelected: isSelected))
        .accessibilityValue(isSelected ? "已选择" : "")
        .accessibilityIdentifier("calendar-day-inspector-day-\(dayKey)")
    }

    private var noSelectionState: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: "calendar")
                .font(.system(size: 24, weight: .medium))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("未选择事项")
                .font(.headline)
            Text(selectedDateSummary)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Text("点击左侧时间块或全天事项，在此查看详情。")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .padding(14)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("calendar-day-inspector-empty")
    }

    private func eventDetails(_ task: TaskItem) -> some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text(task.title)
                        .font(.headline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("calendar-day-inspector-title")

                    markdownPreview(task)

                    Divider().opacity(0.4)

                    VStack(alignment: .leading, spacing: 0) {
                        inspectorFormRow("优先级") {
                            InspectorPriorityPlate(priority: task.priority)
                        }
                        insetDivider
                        inspectorFormRow("状态") {
                            InspectorStatusLabel(status: task.status)
                        }
                        insetDivider
                        inspectorFormRow("负责人") {
                            inspectorValue(model.assigneeNames(for: task))
                        }
                        insetDivider
                        inspectorFormRow("全天") {
                            inspectorValue(task.timeBlock == nil ? "是" : "否")
                        }
                        insetDivider
                        inspectorFormRow("开始") {
                            inspectorValue(eventStartLabel(for: task))
                        }
                        insetDivider
                        inspectorFormRow("结束") {
                            inspectorValue(eventEndLabel(for: task))
                        }
                        if let travel = PlannerCalendarTimeLayout.travelLabel(for: task) {
                            insetDivider
                            inspectorFormRow("行程") {
                                inspectorValue("提前 \(travel)")
                            }
                        }
                        insetDivider
                        inspectorFormRow("标签") {
                            inspectorValue(
                                task.tags.isEmpty ? "无" : task.tags.map { "#\($0)" }.joined(separator: "  "),
                                isPlaceholder: task.tags.isEmpty
                            )
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }

            Divider().opacity(0.55)

            inspectorActions(task)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.bar)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendar-day-inspector-event")
    }

    private func markdownPreview(_ task: TaskItem) -> some View {
        let notes = task.notes.trimmingCharacters(in: .whitespacesAndNewlines)
        let isEmpty = notes.isEmpty

        return Button {
            markdownEditDraft = model.editDraft(for: task)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 5) {
                    Text("描述")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                    Image(systemName: "square.and.pencil")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }

                KshiftMarkdownText(
                    source: isEmpty ? "暂无描述" : task.notes,
                    isPlaceholder: isEmpty
                )
                .textSelection(.disabled)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(6)
            .background(
                Color.primary.opacity(isHoveringDescription ? 0.05 : 0),
                in: RoundedRectangle(cornerRadius: 7, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            isHoveringDescription = hovering
        }
        .disabled(model.isTaskReadOnly)
        .accessibilityLabel(model.isTaskReadOnly ? "Markdown 描述" : "编辑 Markdown 描述")
        .accessibilityValue(isEmpty ? "暂无描述" : notes)
        .accessibilityHint("打开任务编辑器")
        .accessibilityIdentifier("calendar-day-inspector-details")
        .taskEditorPopover(
            model: model,
            draft: $markdownEditDraft,
            arrowEdge: .trailing
        )
    }

    @ViewBuilder
    private func inspectorFormRow<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        LabeledContent {
            content()
        } label: {
            Text(title)
        }
        .labeledContentStyle(CalendarInspectorFormRowStyle(labelWidth: inspectorLabelWidth))
        .padding(.vertical, 5)
    }

    private var insetDivider: some View {
        Divider()
            .opacity(0.3)
            .padding(.leading, inspectorLabelWidth + 8)
    }

    private func inspectorValue(_ text: String, isPlaceholder: Bool = false) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(isPlaceholder ? .secondary : .primary)
            .fixedSize(horizontal: false, vertical: true)
            .lineLimit(nil)
    }

    @ViewBuilder
    private func inspectorActions(_ task: TaskItem) -> some View {
        if dynamicTypeSize.isAccessibilitySize {
            VStack(alignment: .leading, spacing: 8) {
                inspectorActionButtons(task)
            }
        } else {
            HStack(spacing: 8) {
                inspectorActionButtons(task)
            }
        }
    }

    @ViewBuilder
    private func inspectorActionButtons(_ task: TaskItem) -> some View {
        Button("打开详情") {
            model.presentDetails(task)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .accessibilityIdentifier("calendar-day-inspector-open-detail")

        Button(task.timeBlock == nil ? "编辑任务" : "编辑时间块") {
            editDraft = model.editDraft(for: task)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(model.isTaskReadOnly)
        .accessibilityIdentifier("calendar-day-inspector-edit")
        .taskEditorPopover(
            model: model,
            draft: $editDraft,
            arrowEdge: .trailing
        )
    }

    private var monthTitle: String {
        model.selectedDate.formatted(
            Date.FormatStyle(timeZone: model.projectTimeZone)
                .year()
                .month(.wide)
        )
    }

    private var selectedDateSummary: String {
        let occurrences = PlannerCalendarTimeLayout.occurrences(
            on: model.selectedDate,
            from: model.filteredTasks,
            calendar: calendar
        )
        let dateText = model.selectedDate.formatted(
            Date.FormatStyle(timeZone: model.projectTimeZone)
                .weekday(.wide)
                .month(.wide)
                .day()
        )
        return "\(dateText) · \(occurrences.count) 项"
    }

    private func dayNumberForeground(isSelected: Bool, isToday: Bool, belongs: Bool) -> Color {
        if isSelected { return .white }
        if isToday { return .accentColor }
        return belongs ? .primary : .secondary.opacity(0.65)
    }

    private func eventStartLabel(for task: TaskItem) -> String {
        if let block = task.timeBlock,
           let day = KshiftDate.date(from: task.timeBlockDate, calendar: calendar) {
            let start = TaskEventSchedulePolicy.dateTime(
                on: day,
                minute: block.startMinute,
                calendar: calendar
            )
            return "\(projectDateText(start)) \(projectTimeText(start))"
        }
        if let day = KshiftDate.date(from: task.scheduleStartDate, calendar: calendar) {
            return projectDateText(day)
        }
        return task.scheduleStartDate
    }

    private func eventEndLabel(for task: TaskItem) -> String {
        if let block = task.timeBlock,
           let day = KshiftDate.date(from: task.timeBlockDate, calendar: calendar) {
            let start = TaskEventSchedulePolicy.dateTime(
                on: day,
                minute: block.startMinute,
                calendar: calendar
            )
            let end = TaskEventSchedulePolicy.eventEndDateTime(
                from: start,
                durationMinutes: block.durationMinutes,
                calendar: calendar
            )
            return "\(projectDateText(end)) \(projectTimeText(end))"
        }
        if let day = KshiftDate.date(from: task.scheduleEndDate, calendar: calendar) {
            return projectDateText(day)
        }
        return task.scheduleEndDate
    }

    private func projectDateText(_ date: Date) -> String {
        TaskEventSchedulePolicy.projectDateLabel(date, calendar: calendar)
    }

    private func projectTimeText(_ date: Date) -> String {
        TaskEventSchedulePolicy.projectTimeLabel(date, calendar: calendar)
    }

    private func miniMonthDayAccessibilityLabel(
        _ date: Date,
        count: Int,
        isToday: Bool,
        isSelected: Bool
    ) -> String {
        let formatted = date.formatted(
            Date.FormatStyle(timeZone: model.projectTimeZone)
                .year()
                .month()
                .day()
                .weekday(.wide)
        )
        var parts = [formatted, "\(count) 项"]
        if isToday { parts.append("今天") }
        if isSelected { parts.append("已选择") }
        return parts.joined(separator: "，")
    }
}

private struct InspectorPriorityPlate: View {
    let priority: TaskPriority

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "flag.fill")
                .font(.caption2.weight(.semibold))
                .accessibilityHidden(true)
            Text(priority.code)
                .font(.caption.weight(.bold))
                .lineLimit(1)
        }
        .foregroundStyle(priority.tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            priority.tint.opacity(0.14),
            in: Capsule(style: .continuous)
        )
        .accessibilityElement(children: .combine)
    }
}

private struct InspectorStatusLabel: View {
    let status: TaskStatus

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: status.symbol)
                .font(.callout.weight(.semibold))
                .foregroundStyle(status.tint)
                .accessibilityHidden(true)
            Text(status.title)
                .font(.callout.weight(.medium))
                .foregroundStyle(.primary)
        }
        .accessibilityElement(children: .combine)
    }
}

private struct CalendarInspectorFormRowStyle: LabeledContentStyle {
    let labelWidth: CGFloat
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    func makeBody(configuration: Configuration) -> some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 3) {
                    configuration.label
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    configuration.content
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    configuration.label
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .frame(width: labelWidth, alignment: .leading)
                    configuration.content
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct PlannerCalendarDayInspectorSheet: View {
    @ObservedObject var model: AppModel
    @Binding var selectedTaskID: String?
    @MobileDismiss private var dismiss
    @Environment(\.kshiftAdaptiveLayoutMode) private var layoutMode

    var body: some View {
        if layoutMode == .mobile && model.platformCapabilities.platform == .macOS {
            MobileUtilityPage(
                title: "事项详情",
                isMac: true,
                trailing: MobileBarAction(title: "完成", identifier: "calendar-day-inspector-close") { dismiss() }
            ) {
                inspector
            }
        } else {
            NavigationStack {
                inspector
                    .navigationTitle("事项详情")
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("完成") { dismiss() }
                        }
                    }
            }
        }
    }

    private var inspector: some View {
        PlannerCalendarDayInspector(model: model, selectedTaskID: $selectedTaskID)
    }
}
