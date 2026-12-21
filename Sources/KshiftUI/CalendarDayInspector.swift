import KshiftCore
import SwiftUI

/// Shared Apple Calendar-style day workspace used by Calendar `.day` and
/// People Schedule `.day`: hour timeline on the leading side, mini-month and
/// selected-event inspector on the trailing side.
struct PlannerCalendarDayWorkspace: View {
    @ObservedObject var model: AppModel
    @State private var selectedTaskID: String?

    var body: some View {
        GeometryReader { proxy in
            let showsInspector = proxy.size.width >= 860
            HStack(spacing: 0) {
                PlannerCalendarTimelineView(
                    model: model,
                    presentation: .day,
                    opensDetailsOnTap: false,
                    onSelectTask: { task in
                        selectedTaskID = task.id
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
            .sheet(isPresented: compactInspectorBinding(isWide: showsInspector)) {
                PlannerCalendarDayInspectorSheet(
                    model: model,
                    selectedTaskID: $selectedTaskID
                )
                .frame(minWidth: 320, minHeight: 520)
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
    @State private var editDraft: TaskDraft?

    private var calendar: Calendar { model.projectCalendar }
    private var selectedTask: TaskItem? { model.task(withID: selectedTaskID) }

    var body: some View {
        VStack(spacing: 0) {
            miniMonth
                .padding(.horizontal, 14)
                .padding(.top, 12)
                .padding(.bottom, 10)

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
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendar-day-inspector")
        .accessibilityLabel("日视图详情辅助栏")
    }

    private var miniMonth: some View {
        let days = PlannerCalendarLayout.displayedDays(
            for: model.selectedDate,
            calendar: calendar
        )
        let weekdaySymbols = PlannerCalendarLayout.weekdaySymbols(calendar: calendar)
        let columns = Array(repeating: GridItem(.flexible(minimum: 0), spacing: 2), count: 7)

        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(monthTitle)
                    .font(.headline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button("今天") {
                    model.selectToday()
                    selectedTaskID = nil
                }
                .buttonStyle(.borderless)
                .font(.caption.weight(.semibold))
                .frame(minWidth: 44, minHeight: 32)
                .contentShape(Rectangle())
                .accessibilityIdentifier("calendar-day-inspector-today")
            }

            LazyVGrid(columns: columns, spacing: 2) {
                ForEach(weekdaySymbols, id: \.self) { symbol in
                    Text(symbol)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 20)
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
            VStack(spacing: 2) {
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
            .frame(maxWidth: .infinity, minHeight: 31)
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
        .padding(16)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("calendar-day-inspector-empty")
    }

    private func eventDetails(_ task: TaskItem) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .top, spacing: 9) {
                    Image(systemName: task.status.symbol)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(task.status.tint)
                        .accessibilityHidden(true)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(task.title)
                            .font(.headline.weight(.semibold))
                            .fixedSize(horizontal: false, vertical: true)
                        Text(eventDateAndTimeLabel(task))
                            .font(.callout.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }

                HStack(spacing: 6) {
                    inspectorChip(task.status.title, tint: task.status.tint)
                    inspectorChip(task.priority.code, tint: task.priority.tint)
                    inspectorChip(model.assigneeNames(for: task), tint: nil)
                }

                if !task.tags.isEmpty {
                    Text(task.tags.map { "#\($0)" }.joined(separator: "  "))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Divider().opacity(0.55)

                VStack(alignment: .leading, spacing: 6) {
                    Text("详情")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(task.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "暂无描述" : task.notes)
                        .font(.callout)
                        .foregroundStyle(task.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? .secondary : .primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("calendar-day-inspector-details")

                HStack(spacing: 8) {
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
                    .accessibilityIdentifier("calendar-day-inspector-edit")
                    .taskEditorPopover(
                        model: model,
                        draft: $editDraft,
                        arrowEdge: .trailing
                    )
                }
            }
            .padding(16)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendar-day-inspector-event")
    }

    private func inspectorChip(_ title: String, tint: Color?) -> some View {
        Text(title)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint ?? .secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background((tint ?? .secondary).opacity(0.11), in: Capsule(style: .continuous))
            .lineLimit(1)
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

    private func eventDateAndTimeLabel(_ task: TaskItem) -> String {
        let date = task.timeBlockDate
        if let block = task.timeBlock {
            let range = PlannerCalendarTimeLayout.timeRangeLabel(
                startMinute: block.startMinute,
                durationMinutes: block.durationMinutes
            )
            let duration = PlannerCalendarTimeLayout.durationLabel(minutes: block.durationMinutes)
            return "\(date) · \(range) · \(duration)"
        }
        if let span = PlannerCalendarProjection.taskSpanLabel(for: task, calendar: calendar) {
            return "全天 · \(span)"
        }
        return "全天"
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

private struct PlannerCalendarDayInspectorSheet: View {
    @ObservedObject var model: AppModel
    @Binding var selectedTaskID: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            PlannerCalendarDayInspector(
                model: model,
                selectedTaskID: $selectedTaskID
            )
            .navigationTitle("事项详情")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}
