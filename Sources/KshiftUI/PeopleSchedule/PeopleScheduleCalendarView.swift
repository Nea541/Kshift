import KshiftCore
import SwiftUI

enum ScheduleCalendarMetrics {
    static func visibleTaskLimit(for density: ScheduleDensity) -> Int {
        switch density {
        case .compact, .standard: 2
        case .comfortable: 3
        }
    }

    static func monthCellHeight(accessibility: Bool) -> CGFloat {
        accessibility ? 148 : 104
    }

    static func multiWeekCellHeight(accessibility: Bool) -> CGFloat {
        accessibility ? 156 : 128
    }

    static func yearCellHeight(accessibility: Bool) -> CGFloat {
        accessibility ? 32 : 22
    }

    static func dayColumnMinimumWidth(
        for presentation: PeopleSchedulePresentation,
        accessibility: Bool
    ) -> CGFloat {
        switch presentation {
        case .week:
            accessibility ? 1_120 : 7 * 124
        case .multiDay:
            accessibility ? 840 : 3 * 228
        case .day:
            accessibility ? 440 : 560
        default:
            accessibility ? 760 : 700
        }
    }
}

struct PeopleScheduleCalendarContentView: View {
    @ObservedObject var model: AppModel
    var showsContextHeader: Bool = true
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    init(model: AppModel, showsContextHeader: Bool = true) {
        _model = ObservedObject(wrappedValue: model)
        self.showsContextHeader = showsContextHeader
    }

    var body: some View {
        VStack(spacing: 0) {
            if horizontalSizeClass == .compact, showsContextHeader {
                compactContextHeader
                Divider().opacity(0.45)
            }

            switch model.schedulePresentation {
            case .year:
                PeopleScheduleYearView(model: model)
            case .month:
                PeopleScheduleMonthView(model: model)
            case .day:
                PlannerCalendarDayWorkspace(model: model)
            case .week, .multiDay:
                PeopleScheduleDayColumnsView(
                    model: model,
                    presentation: model.schedulePresentation
                )
            case .agenda:
                PeopleScheduleAgendaView(model: model)
            case .multiWeek:
                PeopleScheduleMultiWeekView(model: model)
            case .timeline, .matrix:
                EmptyView()
            }
        }
        .background(.background)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("schedule-calendar-content-\(model.schedulePresentation.rawValue)")
        .accessibilityLabel("人员排期，\(model.schedulePresentation.title)，\(model.scheduleRangeTitle)")
    }

    private var compactContextHeader: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(model.scheduleRangeTitle)
                .font(.headline.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.86)

            Spacer(minLength: 6)

            Text("\(model.scheduleVisibleTaskCount) 项任务")
                .font(.caption.monospacedDigit().weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 9)
        .background(.background)
    }
}

// MARK: - Year

private struct PeopleScheduleYearView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var calendar: Calendar { model.scheduleCalendar }
    private var presentationCalendar: Calendar { model.projectCalendar }
    private var months: [Date] {
        PeopleScheduleCalendarLayout.monthStarts(inYearContaining: model.selectedDate, calendar: calendar)
    }

    var body: some View {
        let monthDates = months
        let gridDays = monthDates.flatMap {
            PeopleScheduleCalendarLayout.monthGridDays(for: $0, calendar: calendar).map(\.date)
        }
        let uniqueDays = Array(Set(gridDays)).sorted()
        let buckets = PeopleScheduleCalendarLayout.tasksByDay(
            for: model.filteredTasks,
            days: uniqueDays,
            calendar: presentationCalendar
        )
        let tasksIndex = Dictionary(uniqueKeysWithValues: zip(
            uniqueDays.map { PeopleScheduleCalendarLayout.dayIdentifier(for: $0, calendar: presentationCalendar) },
            buckets
        ))

        ScrollView(.vertical) {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 190, maximum: 280), spacing: 18, alignment: .top)],
                alignment: .leading,
                spacing: 18
            ) {
                ForEach(monthDates, id: \.self) { monthStart in
                    PeopleScheduleYearMonthPanel(
                        model: model,
                        monthStart: monthStart,
                        tasksIndex: tasksIndex
                    )
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 16)
        }
        .scrollIndicators(.visible)
        .accessibilityIdentifier("schedule-year-view")
        .accessibilityLabel("\(model.scheduleRangeTitle)，12 个月")
    }
}

private struct PeopleScheduleYearMonthPanel: View {
    @ObservedObject var model: AppModel
    let monthStart: Date
    let tasksIndex: [String: [TaskItem]]

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var isHoveringTitle = false

    private var calendar: Calendar { model.scheduleCalendar }
    private var taskCount: Int {
        PeopleScheduleCalendarLayout.monthGridDays(for: monthStart, calendar: calendar)
            .filter(\.belongsToDisplayedMonth)
            .reduce(into: 0) { count, day in
                let key = PeopleScheduleCalendarLayout.dayIdentifier(for: day.date, calendar: model.projectCalendar)
                if !(tasksIndex[key] ?? []).isEmpty { count += 1 }
            }
    }

    var body: some View {
        let days = PeopleScheduleCalendarLayout.monthGridDays(for: monthStart, calendar: calendar)
        VStack(alignment: .leading, spacing: 8) {
            Button {
                model.openScheduleMonth(monthStart)
            } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(monthTitle)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(.primary)
                    Spacer(minLength: 4)
                    if taskCount > 0 {
                        Text("\(taskCount) 天有任务")
                            .font(.caption2.monospacedDigit().weight(.medium))
                            .foregroundStyle(.secondary)
                    }
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 4)
                .background(
                    isHoveringTitle ? Color.primary.opacity(0.045) : Color.clear,
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { isHoveringTitle = $0 }
            .accessibilityLabel(
                taskCount == 0
                    ? "\(monthAccessibilityTitle)，无任务"
                    : "\(monthAccessibilityTitle)，\(taskCount) 天有任务"
            )
            .accessibilityHint("打开月视图")
            .accessibilityIdentifier(
                "schedule-year-month-\(PeopleScheduleCalendarLayout.dayIdentifier(for: monthStart, calendar: calendar))"
            )

            LazyVGrid(
                columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 0), count: 7),
                spacing: 0
            ) {
                ForEach(days) { day in
                    let key = PeopleScheduleCalendarLayout.dayIdentifier(for: day.date, calendar: model.projectCalendar)
                    PeopleScheduleYearDayCell(
                        model: model,
                        day: day,
                        monthKey: monthIdentifier,
                        tasks: tasksIndex[key] ?? []
                    )
                    .frame(height: ScheduleCalendarMetrics.yearCellHeight(
                        accessibility: dynamicTypeSize.isAccessibilitySize
                    ))
                }
            }
        }
        .padding(7)
        .background(
            colorScheme == .dark ? Color.white.opacity(0.025) : Color.black.opacity(0.018),
            in: RoundedRectangle(cornerRadius: 13, style: .continuous)
        )
    }

    private var monthTitle: String {
        monthStart.formatted(Date.FormatStyle(timeZone: model.projectTimeZone).month(.wide))
    }

    private var monthIdentifier: String {
        PeopleScheduleCalendarLayout.dayIdentifier(for: monthStart, calendar: calendar)
    }

    private var monthAccessibilityTitle: String {
        monthStart.formatted(
            Date.FormatStyle(timeZone: model.projectTimeZone).year().month(.wide)
        )
    }
}

private struct PeopleScheduleYearDayCell: View {
    @ObservedObject var model: AppModel
    let day: PeopleScheduleCalendarDay
    let monthKey: String
    let tasks: [TaskItem]

    @Environment(\.colorScheme) private var colorScheme

    private var isToday: Bool { model.isProjectToday(day.date) }
    private var isSelected: Bool {
        model.projectCalendar.isDate(day.date, inSameDayAs: model.selectedDate)
    }
    private var isDimmed: Bool { !day.belongsToDisplayedMonth }

    var body: some View {
        Button {
            if isSelected {
                model.openScheduleDay(day.date)
            } else {
                model.selectDate(day.date)
            }
        } label: {
            VStack(spacing: 1) {
                Text(dayNumber)
                    .font(.system(size: 10, weight: isSelected || isToday ? .bold : .medium))
                    .foregroundStyle(numberForeground)
                    .frame(width: 18, height: 18)
                    .background {
                        if isToday {
                            Circle().fill(Color.accentColor)
                        } else if isSelected {
                            Circle().strokeBorder(Color.accentColor, lineWidth: 1.25)
                        }
                    }
                if !tasks.isEmpty {
                    HStack(spacing: 2) {
                        Circle()
                            .fill(taskMarkerColor)
                            .frame(width: 3, height: 3)
                        if tasks.count > 1 {
                            Circle()
                                .fill(Color.secondary.opacity(0.65))
                                .frame(width: 3, height: 3)
                        }
                    }
                    .frame(height: 4)
                } else {
                    Color.clear.frame(height: 4)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
            .accessibilityHidden(true)
        }
        .buttonStyle(.plain)
        .background(cellBackground)
        .contentShape(Rectangle())
        .contextMenu {
            Button("在日视图中打开") { model.openScheduleDay(day.date) }
            if !model.isReadOnlyAggregate {
                Button("新建任务") { model.presentNewTask(assigneeIDs: [], date: day.date) }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint(isSelected ? "再次点按打开日视图" : "选择日期")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(
            "schedule-year-\(monthKey)-day-\(PeopleScheduleCalendarLayout.dayIdentifier(for: day.date, calendar: model.projectCalendar))"
        )
    }

    private var dayNumber: String {
        "\(model.projectCalendar.component(.day, from: day.date))"
    }

    private var numberForeground: Color {
        if isToday { return .white }
        if isDimmed { return .secondary.opacity(0.55) }
        if isSelected { return .accentColor }
        return .primary
    }

    private var taskMarkerColor: Color {
        colorScheme == .dark
            ? (tasks.first?.status.tint ?? .accentColor).opacity(0.95)
            : (tasks.first?.status.tint ?? .accentColor)
    }

    private var cellBackground: Color {
        if isSelected { return Color.accentColor.opacity(0.07) }
        if isToday { return Color.accentColor.opacity(0.035) }
        return .clear
    }

    private var accessibilityLabel: String {
        let dateLabel = day.date.formatted(
            Date.FormatStyle(timeZone: model.projectTimeZone).year().month().day()
        )
        let count = tasks.isEmpty ? "无任务" : "\(tasks.count) 项任务"
        var parts = [dateLabel, count]
        if isToday { parts.append("今天") }
        if isSelected { parts.append("已选择") }
        return parts.joined(separator: "，")
    }
}

// MARK: - Month / Multi-week grids

private struct PeopleScheduleMonthView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var calendar: Calendar { model.scheduleCalendar }

    var body: some View {
        let days = PeopleScheduleCalendarLayout.monthGridDays(for: model.selectedDate, calendar: calendar)
        let dayDates = days.map(\.date)
        let buckets = PeopleScheduleCalendarLayout.tasksByDay(
            for: model.filteredTasks,
            days: dayDates,
            calendar: model.projectCalendar
        )
        let tasksByDate = Dictionary(uniqueKeysWithValues: zip(dayDates, buckets))

        GeometryReader { proxy in
            let accessibility = dynamicTypeSize.isAccessibilitySize
            let minimumWidth = max(
                proxy.size.width,
                accessibility ? 1_120 : 700
            )
            let rowHeight = max(
                ScheduleCalendarMetrics.monthCellHeight(accessibility: accessibility),
                (proxy.size.height - 30) / CGFloat(PeopleScheduleCalendarLayout.monthRowCount)
            )

            ScrollView([.horizontal, .vertical]) {
                VStack(spacing: 0) {
                    PeopleScheduleCalendarWeekdayHeader(
                        calendar: calendar,
                        width: minimumWidth
                    )

                    LazyVGrid(
                        columns: Array(
                            repeating: GridItem(.flexible(minimum: 0), spacing: 0),
                            count: 7
                        ),
                        spacing: 0
                    ) {
                        ForEach(days) { day in
                            PeopleScheduleCalendarDayCell(
                                model: model,
                                day: day,
                                tasks: tasksByDate[day.date] ?? [],
                                prefix: "month",
                                allowsDayDrilldown: true
                            )
                            .frame(height: rowHeight)
                        }
                    }
                }
                .frame(width: minimumWidth, alignment: .topLeading)
            }
            .scrollIndicators(.visible)
        }
        .accessibilityIdentifier("schedule-month-view")
    }
}

private struct PeopleScheduleMultiWeekView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var calendar: Calendar { model.scheduleCalendar }

    var body: some View {
        let days = PeopleScheduleCalendarLayout.multiWeekDays(
            startingAt: model.scheduleRangeStart,
            calendar: calendar
        )
        let buckets = PeopleScheduleCalendarLayout.tasksByDay(
            for: model.filteredTasks,
            days: days,
            calendar: model.projectCalendar
        )
        let tasksByDate = Dictionary(uniqueKeysWithValues: zip(days, buckets))

        GeometryReader { proxy in
            let accessibility = dynamicTypeSize.isAccessibilitySize
            let minimumWidth = max(
                proxy.size.width,
                accessibility ? 1_120 : 700
            )
            let rowHeight = max(
                ScheduleCalendarMetrics.multiWeekCellHeight(accessibility: accessibility),
                (proxy.size.height - 30) / CGFloat(PeopleScheduleCalendarLayout.multiWeekCount)
            )

            ScrollView([.horizontal, .vertical]) {
                VStack(spacing: 0) {
                    PeopleScheduleCalendarWeekdayHeader(
                        calendar: calendar,
                        width: minimumWidth
                    )

                    LazyVGrid(
                        columns: Array(
                            repeating: GridItem(.flexible(minimum: 0), spacing: 0),
                            count: 7
                        ),
                        spacing: 0
                    ) {
                        ForEach(days, id: \.self) { day in
                            PeopleScheduleCalendarDayCell(
                                model: model,
                                day: PeopleScheduleCalendarDay(
                                    date: day,
                                    belongsToDisplayedMonth: true
                                ),
                                tasks: tasksByDate[day] ?? [],
                                prefix: "multiweek",
                                allowsDayDrilldown: true
                            )
                            .frame(height: rowHeight)
                        }
                    }
                }
                .frame(width: minimumWidth, alignment: .topLeading)
            }
            .scrollIndicators(.visible)
        }
        .accessibilityIdentifier("schedule-multiweek-view")
    }
}

private struct PeopleScheduleCalendarWeekdayHeader: View {
    let calendar: Calendar
    let width: CGFloat

    var body: some View {
        HStack(spacing: 0) {
            ForEach(weekdaySymbols, id: \.self) { symbol in
                Text(symbol)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
            }
        }
        .frame(width: width, height: 30)
        .background(.background)
        .overlay(alignment: .bottom) {
            Rectangle().fill(.separator.opacity(0.55)).frame(height: 0.5)
        }
        .accessibilityHidden(true)
    }

    private var weekdaySymbols: [String] {
        let symbols = calendar.shortWeekdaySymbols
        let offset = calendar.firstWeekday - 1
        return Array(symbols[offset...] + symbols[..<offset])
    }
}

private struct PeopleScheduleCalendarDayCell: View {
    @ObservedObject var model: AppModel
    let day: PeopleScheduleCalendarDay
    let tasks: [TaskItem]
    let prefix: String
    let allowsDayDrilldown: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.kshiftForceReduceTransparency) private var forceReduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovering = false
    @State private var draft: TaskDraft?

    private var calendar: Calendar { model.projectCalendar }
    private var dayKey: String {
        PeopleScheduleCalendarLayout.dayIdentifier(for: day.date, calendar: calendar)
    }
    private var isToday: Bool { model.isProjectToday(day.date) }
    private var isSelected: Bool { calendar.isDate(day.date, inSameDayAs: model.selectedDate) }
    private var isDimmed: Bool { !day.belongsToDisplayedMonth }

    var body: some View {
        let limit = ScheduleCalendarMetrics.visibleTaskLimit(for: model.scheduleDensity)
        let visibleTasks = Array(tasks.prefix(limit))
        let overflowTasks = Array(tasks.dropFirst(limit))

        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Button {
                    selectOrDrillDown()
                } label: {
                    Text(dayNumber)
                        .font(.caption.weight(isToday || isSelected ? .bold : .semibold))
                        .foregroundStyle(dayNumberForeground)
                        .frame(minWidth: 22, minHeight: 22)
                        .background {
                            if isToday {
                                Circle().fill(Color.accentColor)
                            } else if isSelected {
                                Circle().strokeBorder(Color.accentColor, lineWidth: 1.5)
                            }
                        }
                        .frame(minWidth: 28, minHeight: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .simultaneousGesture(
                    TapGesture(count: 2).onEnded {
                        if allowsDayDrilldown { model.openScheduleDay(day.date) }
                    }
                )
                .accessibilityLabel(dayButtonAccessibilityLabel)
                .accessibilityHint(allowsDayDrilldown ? "选择日期，双击打开日视图" : "选择日期")
                .accessibilityIdentifier("\(prefix)-day-select-\(dayKey)")
                .help(allowsDayDrilldown ? "点击选择日期；双击打开日视图" : "点击选择日期")

                if !model.isReadOnlyAggregate && (isHovering || isSelected) {
                    Button {
                        draft = model.newTaskDraft(assigneeIDs: [], date: day.date)
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 9, weight: .bold))
                            .frame(width: 22, height: 22)
                            .foregroundStyle(.secondary)
                            .background(.quaternary, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("在\(dateAccessibilityLabel)添加任务")
                    .accessibilityIdentifier("\(prefix)-day-add-\(dayKey)")
                    .help("新建任务")
                }

                Spacer(minLength: 0)
            }

            ForEach(visibleTasks) { task in
                ScheduleCalendarTaskChip(
                    model: model,
                    task: task,
                    day: day.date,
                    personID: nil,
                    showsAssignee: true,
                    dense: true
                )
            }

            if !overflowTasks.isEmpty {
                ScheduleCalendarTaskOverflow(
                    model: model,
                    tasks: overflowTasks,
                    day: day.date,
                    prefix: prefix
                )
            }

            Spacer(minLength: 0)
        }
        .padding(5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(cellBackground)
        .overlay(alignment: .trailing) {
            Rectangle().fill(.separator.opacity(0.42)).frame(width: 0.5)
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(.separator.opacity(0.42)).frame(height: 0.5)
        }
        .contentShape(Rectangle())
        .background {
            Button {
                model.selectDate(day.date)
            } label: {
                Color.clear
            }
            .buttonStyle(.plain)
            .accessibilityHidden(true)
        }
        .onHover { isHovering = $0 }
        .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: isSelected)
        .dropDestination(for: String.self) { taskIDs, _ in
            guard !model.isReadOnlyAggregate,
                  let taskID = taskIDs.first,
                  let task = model.task(withID: taskID)
            else { return false }
            Swift.Task {
                await model.moveTask(
                    taskID: taskID,
                    assigneeIDs: task.assigneeIDs,
                    date: day.date,
                    position: task.position
                )
            }
            return true
        }
        .popover(item: $draft, attachmentAnchor: .rect(.bounds), arrowEdge: .top) { draft in
            TaskEditorView(model: model, initialDraft: draft, presentation: .popover)
        }
        .contextMenu {
            if allowsDayDrilldown {
                Button("在日视图中打开") { model.openScheduleDay(day.date) }
            }
            if !model.isReadOnlyAggregate {
                Button("新建任务") {
                    draft = model.newTaskDraft(assigneeIDs: [], date: day.date)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(cellAccessibilityLabel)
        .accessibilityIdentifier("\(prefix)-day-\(dayKey)")
    }

    private var dayNumber: String {
        "\(calendar.component(.day, from: day.date))"
    }

    private var dayNumberForeground: Color {
        if isToday { return .white }
        if isDimmed { return .secondary.opacity(0.55) }
        if isSelected { return .accentColor }
        return .primary
    }

    private var cellBackground: Color {
        if !day.belongsToDisplayedMonth {
            return Color.primary.opacity(reduceTransparency || forceReduceTransparency ? 0.028 : 0.018)
        }
        if isSelected { return Color.accentColor.opacity(0.075) }
        if isToday { return Color.accentColor.opacity(0.04) }
        return .clear
    }

    private func selectOrDrillDown() {
        if isSelected && allowsDayDrilldown {
            model.openScheduleDay(day.date)
        } else {
            model.selectDate(day.date)
        }
    }

    private var dateAccessibilityLabel: String {
        day.date.formatted(
            Date.FormatStyle(timeZone: model.projectTimeZone).year().month().day()
        )
    }

    private var dayButtonAccessibilityLabel: String {
        "\(dateAccessibilityLabel)\(isToday ? "，今天" : "")\(isSelected ? "，已选择" : "")"
    }

    private var cellAccessibilityLabel: String {
        let taskSummary = tasks.isEmpty ? "无任务" : "\(tasks.count) 项任务：" + tasks.map(\.title).joined(separator: "，")
        return "\(dayButtonAccessibilityLabel)，\(taskSummary)"
    }
}

// MARK: - Week / Day / Multi-day columns

private struct PeopleScheduleDayColumnsView: View {
    @ObservedObject var model: AppModel
    let presentation: PeopleSchedulePresentation
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        let days = model.scheduleDays
        let rows = model.runtimeScheduleRows()

        GeometryReader { proxy in
            let accessibility = dynamicTypeSize.isAccessibilitySize
            let minimumWidth = max(
                proxy.size.width,
                ScheduleCalendarMetrics.dayColumnMinimumWidth(
                    for: presentation,
                    accessibility: accessibility
                )
            )
            let isSingleDay = presentation == .day
            let columnWidth = isSingleDay
                ? min(minimumWidth, accessibility ? 680 : 640)
                : minimumWidth / CGFloat(max(days.count, 1))

            ScrollView([.horizontal, .vertical]) {
                HStack(alignment: .top, spacing: 0) {
                    if isSingleDay && minimumWidth > columnWidth {
                        Spacer(minLength: 0)
                    }
                    ForEach(Array(days.enumerated()), id: \.offset) { index, day in
                        PeopleScheduleDayColumn(
                            model: model,
                            presentation: presentation,
                            day: day,
                            dayIndex: index,
                            rows: rows,
                            width: columnWidth
                        )
                        if isSingleDay && minimumWidth > columnWidth {
                            Spacer(minLength: 0)
                        }
                    }
                }
                .frame(
                    minWidth: minimumWidth,
                    minHeight: proxy.size.height,
                    alignment: .topLeading
                )
            }
            .scrollIndicators(.visible)
            .environment(\.timeZone, model.projectTimeZone)
        }
        .accessibilityIdentifier("schedule-\(presentation.rawValue)-view")
    }
}

private struct PeopleScheduleDayColumn: View {
    @ObservedObject var model: AppModel
    let presentation: PeopleSchedulePresentation
    let day: Date
    let dayIndex: Int
    let rows: [RuntimeScheduleRow]
    let width: CGFloat

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draft: TaskDraft?
    @State private var isHovering = false

    private var calendar: Calendar { model.projectCalendar }
    private var dayKey: String {
        PeopleScheduleCalendarLayout.dayIdentifier(for: day, calendar: calendar)
    }
    private var isToday: Bool { model.isProjectToday(day) }
    private var isSelected: Bool { calendar.isDate(day, inSameDayAs: model.selectedDate) }
    private var groups: [(row: RuntimeScheduleRow, tasks: [TaskItem])] {
        rows.compactMap { row in
            let tasks = RuntimeTaskOrdering.sorted(
                row.tasks(onDayIndex: dayIndex),
                by: model.sortOption
            )
            return tasks.isEmpty ? nil : (row, tasks)
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().opacity(0.45)

            if groups.isEmpty {
                emptyState
            } else {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(Array(groups.enumerated()), id: \.element.row.id) { _, group in
                        personGroup(group.row, tasks: group.tasks)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 10)
            }

            if !model.isReadOnlyAggregate {
                newTaskMenu
                    .padding(.horizontal, 10)
                    .padding(.top, groups.isEmpty ? 2 : 4)
                    .padding(.bottom, 12)
            }

            Spacer(minLength: 0)
        }
        .frame(width: width)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(columnBackground)
        .overlay(alignment: .trailing) {
            Rectangle().fill(.separator.opacity(0.55)).frame(width: 0.5)
        }
        .onHover { isHovering = $0 }
        .animation(reduceMotion ? nil : .snappy(duration: 0.16), value: isSelected)
        .dropDestination(for: String.self) { taskIDs, _ in
            guard !model.isReadOnlyAggregate,
                  let taskID = taskIDs.first,
                  let task = model.task(withID: taskID)
            else { return false }
            Swift.Task {
                await model.moveTask(
                    taskID: taskID,
                    assigneeIDs: task.assigneeIDs,
                    date: day,
                    position: task.position
                )
            }
            return true
        }
        .popover(item: $draft, attachmentAnchor: .rect(.bounds), arrowEdge: .top) { draft in
            TaskEditorView(model: model, initialDraft: draft, presentation: .popover)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(columnAccessibilityLabel)
        .accessibilityIdentifier("schedule-\(presentation.rawValue)-column-\(dayKey)")
    }

    private var header: some View {
        Button {
            if isSelected && presentation != .day {
                model.openScheduleDay(day)
            } else {
                model.selectDate(day)
            }
        } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(weekdayTitle)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text(dateTitle)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(isToday ? Color.white : .primary)
                        .lineLimit(1)
                        .padding(.horizontal, isToday ? 7 : 0)
                        .padding(.vertical, isToday ? 2 : 0)
                        .background {
                            if isToday {
                                Capsule().fill(Color.accentColor)
                            }
                        }
                }

                Spacer(minLength: 0)

                if presentation != .day {
                    Image(systemName: isSelected ? "arrow.up.right.square" : "calendar")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(isSelected ? Color.accentColor : .secondary)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, minHeight: 54, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(
            TapGesture(count: 2).onEnded {
                if presentation != .day { model.openScheduleDay(day) }
            }
        )
        .accessibilityLabel("\(dateTitle)，\(weekdayTitle)\(isToday ? "，今天" : "")\(isSelected ? "，已选择" : "")")
        .accessibilityHint(presentation == .day ? "选择日期" : "选择日期，双击打开日视图")
        .accessibilityIdentifier("schedule-\(presentation.rawValue)-day-header-\(dayKey)")
        .help(presentation == .day ? "选择日期" : "点击选择日期；双击打开日视图")
    }

    private func personGroup(_ row: RuntimeScheduleRow, tasks: [TaskItem]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if let person = row.person {
                    PersonAvatar(person: person, size: 18)
                } else {
                    Image(systemName: "person.crop.circle.badge.questionmark")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 18, height: 18)
                }

                Text(row.person?.name ?? "未分配")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 2)

                Text("\(tasks.count)")
                    .font(.caption2.monospacedDigit().weight(.medium))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 4)

            ForEach(tasks) { task in
                ScheduleCalendarTaskChip(
                    model: model,
                    task: task,
                    day: day,
                    personID: row.person?.id,
                    showsAssignee: false,
                    dense: false
                )
            }
        }
        .padding(6)
        .background(
            colorScheme == .dark ? Color.white.opacity(0.025) : Color.black.opacity(0.012),
            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
        )
        .dropDestination(for: String.self) { taskIDs, _ in
            guard !model.isReadOnlyAggregate,
                  let taskID = taskIDs.first
            else { return false }
            Swift.Task {
                await model.moveScheduleTask(
                    taskID: taskID,
                    toAssigneeID: row.person?.id,
                    date: day
                )
            }
            return true
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(row.person?.name ?? "未分配")，\(tasks.count) 项任务")
        .accessibilityIdentifier(
            "schedule-\(presentation.rawValue)-person-\(dayKey)-\(row.id)"
        )
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "calendar.badge.plus")
                .font(.title3.weight(.medium))
                .foregroundStyle(.tertiary)
                .accessibilityHidden(true)
            Text(presentation == .day ? "这一天没有任务" : "暂无安排")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, minHeight: 144, alignment: .center)
        .padding(.horizontal, 8)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(dateTitle)，无任务")
    }

    private var newTaskMenu: some View {
        Menu {
            Button {
                draft = model.newTaskDraft(assigneeIDs: [], date: day)
            } label: {
                Label("未分配", systemImage: "tray")
            }

            if !model.people.isEmpty {
                Divider()
            }

            ForEach(model.people) { person in
                Button {
                    draft = model.newTaskDraft(assigneeIDs: [person.id], date: day)
                } label: {
                    Label(person.name, systemImage: "person")
                }
            }
        } label: {
            Label("新建任务", systemImage: "plus")
                .font(.caption.weight(.semibold))
                .frame(maxWidth: .infinity, minHeight: 30)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .foregroundStyle(.secondary)
        .accessibilityLabel("在\(dateTitle)新建任务")
        .accessibilityIdentifier("schedule-\(presentation.rawValue)-add-\(dayKey)")
    }

    private var weekdayTitle: String {
        day.formatted(Date.FormatStyle(timeZone: model.projectTimeZone).weekday(.abbreviated))
    }

    private var dateTitle: String {
        day.formatted(Date.FormatStyle(timeZone: model.projectTimeZone).month(.abbreviated).day())
    }

    private var columnBackground: Color {
        if isSelected { return Color.accentColor.opacity(0.035) }
        if isToday { return Color.accentColor.opacity(0.02) }
        return .clear
    }

    private var columnAccessibilityLabel: String {
        "\(dateTitle)，\(weekdayTitle)，\(groups.reduce(0) { $0 + $1.tasks.count }) 项任务"
    }
}

// MARK: - Agenda

private struct PeopleScheduleAgendaView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var emptyDraft: TaskDraft?

    var body: some View {
        let sections = PeopleScheduleCalendarLayout.agendaSections(
            for: model.filteredTasks,
            days: model.scheduleDays,
            calendar: model.projectCalendar
        )

        if sections.isEmpty {
            agendaEmptyState
        } else {
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(sections) { section in
                        PeopleScheduleAgendaSectionView(model: model, section: section)
                    }
                }
                .padding(.vertical, 4)
            }
            .scrollIndicators(.visible)
        }
    }

    private var agendaEmptyState: some View {
        VStack(spacing: 14) {
            VStack(spacing: 8) {
                Image(systemName: "calendar.badge.exclamationmark")
                    .font(.system(size: 28, weight: .medium))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("本范围没有任务")
                    .font(.headline)
                Text("可以切换其他时间范围，或新建一项任务。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .accessibilityElement(children: .combine)

            if !model.isReadOnlyAggregate {
                Button {
                    emptyDraft = model.newTaskDraft(assigneeIDs: [], date: model.selectedDate)
                } label: {
                    Label("新建任务", systemImage: "plus")
                        .frame(minHeight: 28)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("schedule-agenda-new-task")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(24)
        .popover(item: $emptyDraft, attachmentAnchor: .rect(.bounds), arrowEdge: .top) { draft in
            TaskEditorView(model: model, initialDraft: draft, presentation: .popover)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("schedule-agenda-empty")
    }
}

private struct PeopleScheduleAgendaSectionView: View {
    @ObservedObject var model: AppModel
    let section: PeopleScheduleAgendaSection

    @State private var draft: TaskDraft?
    @State private var isHovering = false

    private var calendar: Calendar { model.projectCalendar }
    private var isToday: Bool { model.isProjectToday(section.date) }
    private var isSelected: Bool { calendar.isDate(section.date, inSameDayAs: model.selectedDate) }
    private var dayKey: String {
        PeopleScheduleCalendarLayout.dayIdentifier(for: section.date, calendar: calendar)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Button {
                    model.selectDate(section.date)
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(dayTitle)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(isToday ? Color.accentColor : .primary)
                        Text(weekdayTitle)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        if isToday {
                            Text("今天")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .frame(minHeight: 28)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .simultaneousGesture(
                    TapGesture(count: 2).onEnded { model.openScheduleDay(section.date) }
                )
                .accessibilityLabel("\(dayTitle)，\(weekdayTitle)\(isToday ? "，今天" : "")")
                .accessibilityHint("选择日期，双击打开日视图")
                .accessibilityIdentifier("schedule-agenda-day-\(dayKey)")

                Spacer(minLength: 4)

                Text("\(section.tasks.count) 项")
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(.secondary)

                if !model.isReadOnlyAggregate && (isHovering || isSelected) {
                    Button {
                        draft = model.newTaskDraft(assigneeIDs: [], date: section.date)
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 10, weight: .bold))
                            .frame(width: 24, height: 24)
                            .background(.quaternary, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("在\(dayTitle)添加任务")
                    .accessibilityIdentifier("schedule-agenda-add-\(dayKey)")
                    .help("新建任务")
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 10)
            .padding(.bottom, 6)
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
            .dropDestination(for: String.self) { taskIDs, _ in
                guard let taskID = taskIDs.first,
                      let task = model.task(withID: taskID)
                else { return false }
                Swift.Task {
                    await model.moveTask(
                        taskID: taskID,
                        assigneeIDs: task.assigneeIDs,
                        date: section.date,
                        position: task.position
                    )
                }
                return true
            }
            .contextMenu {
                Button("在日视图中打开") { model.openScheduleDay(section.date) }
                if !model.isReadOnlyAggregate {
                    Button("新建任务") {
                        draft = model.newTaskDraft(assigneeIDs: [], date: section.date)
                    }
                }
            }

            Divider().opacity(0.45)

            ForEach(section.tasks) { task in
                PeopleScheduleAgendaTaskRow(
                    model: model,
                    task: task,
                    day: section.date
                )
                Divider()
                    .opacity(0.35)
                    .padding(.leading, 48)
            }
        }
        .background(sectionBackground)
        .popover(item: $draft, attachmentAnchor: .rect(.bounds), arrowEdge: .top) { draft in
            TaskEditorView(model: model, initialDraft: draft, presentation: .popover)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("schedule-agenda-section-\(dayKey)")
    }

    private var dayTitle: String {
        section.date.formatted(Date.FormatStyle(timeZone: model.projectTimeZone).month(.abbreviated).day())
    }

    private var weekdayTitle: String {
        section.date.formatted(Date.FormatStyle(timeZone: model.projectTimeZone).weekday(.abbreviated))
    }

    private var sectionBackground: Color {
        if isSelected { return Color.accentColor.opacity(0.035) }
        if isToday { return Color.accentColor.opacity(0.02) }
        return .clear
    }
}

private struct PeopleScheduleAgendaTaskRow: View {
    @ObservedObject var model: AppModel
    let task: TaskItem
    let day: Date

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var draft: TaskDraft?
    @State private var isHovering = false

    private var dayKey: String {
        PeopleScheduleCalendarLayout.dayIdentifier(for: day, calendar: model.projectCalendar)
    }

    var body: some View {
        Button {
            draft = model.editDraft(for: task)
        } label: {
            HStack(spacing: 10) {
                Circle()
                    .fill(task.status.tint)
                    .frame(width: 7, height: 7)
                    .overlay {
                        if task.status == .done {
                            Image(systemName: "checkmark")
                                .font(.system(size: 5, weight: .heavy))
                                .foregroundStyle(.white)
                        }
                    }
                    .frame(width: 18)

                VStack(alignment: .leading, spacing: 2) {
                    Text(task.title)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)

                    Text(metadata)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }

                Spacer(minLength: 6)

                if task.priority == .urgent || task.priority == .high {
                    Text(task.priority.code)
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(task.priority.tint)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(task.priority.tint.opacity(colorScheme == .dark ? 0.18 : 0.11), in: Capsule())
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .background(
                isHovering ? Color.primary.opacity(0.035) : Color.clear
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .kshiftDraggableTask(task.id, enabled: !model.isReadOnlyAggregate)
        .modifier(ScheduleTaskHoverPreviewModifier(
            model: model,
            task: task,
            isEditing: draft != nil
        ))
        .popover(item: $draft, attachmentAnchor: .rect(.bounds), arrowEdge: .top) { draft in
            TaskEditorView(model: model, initialDraft: draft, presentation: .popover)
        }
        .contextMenu {
            Button("查看历史和详情") { model.presentDetails(task) }
        }
        .accessibilityLabel(
            "\(task.title)，\(task.status.title)，\(task.priority.code)，\(metadata)"
        )
        .accessibilityHint("打开任务编辑。拖拽到其他日期可改期。")
        .accessibilityIdentifier("schedule-agenda-task-\(dayKey)-\(task.id)")
    }

    private var metadata: String {
        let assignees = model.assigneeNames(for: task)
        return "\(assignees) · \(task.status.title)"
    }
}

// MARK: - Shared task chip

private struct ScheduleCalendarTaskChip: View {
    @ObservedObject var model: AppModel
    let task: TaskItem
    let day: Date
    let personID: String?
    let showsAssignee: Bool
    let dense: Bool

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.kshiftForceReduceTransparency) private var forceReduceTransparency
    @State private var draft: TaskDraft?
    @State private var isHovering = false

    private var dayKey: String {
        PeopleScheduleCalendarLayout.dayIdentifier(for: day, calendar: model.projectCalendar)
    }

    var body: some View {
        Button {
            draft = model.editDraft(for: task)
        } label: {
            HStack(spacing: dense ? 4 : 6) {
                Circle()
                    .fill(task.status.tint)
                    .frame(width: dense ? 5 : 6, height: dense ? 5 : 6)
                    .accessibilityHidden(true)

                Text(task.title)
                    .font(dense ? .system(size: 10, weight: .medium) : .caption.weight(.medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(maxWidth: .infinity, alignment: .leading)

                if showsAssignee && !task.assigneeIDs.isEmpty {
                    assigneeDots
                }

                if !dense && (task.priority == .urgent || task.priority == .high) {
                    Text(task.priority.code)
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                        .foregroundStyle(task.priority.tint)
                }
            }
            .padding(.horizontal, dense ? 5 : 7)
            .frame(maxWidth: .infinity, minHeight: dense ? 21 : 28, alignment: .leading)
            .background(chipBackground, in: RoundedRectangle(cornerRadius: dense ? 5 : 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .kshiftDraggableTask(task.id, enabled: !model.isReadOnlyAggregate)
        .modifier(ScheduleTaskHoverPreviewModifier(
            model: model,
            task: task,
            isEditing: draft != nil
        ))
        .popover(item: $draft, attachmentAnchor: .rect(.bounds), arrowEdge: .top) { draft in
            TaskEditorView(model: model, initialDraft: draft, presentation: .popover)
        }
        .contextMenu {
            Button("查看历史和详情") { model.presentDetails(task) }
        }
        .accessibilityLabel(accessibilityLabel)
        .accessibilityHint("打开任务编辑。拖拽到其他日期或人员可改期改派。")
        .accessibilityIdentifier(
            "schedule-calendar-task-\(dayKey)-\(personID ?? "all")-\(task.id)"
        )
        .help("\(task.title) · \(task.status.title) · \(model.assigneeNames(for: task))")
    }

    private var chipBackground: Color {
        let opacity = colorScheme == .dark ? 0.17 : 0.10
        if task.priority == .low {
            return Color.primary.opacity(reduceTransparency || forceReduceTransparency ? 0.07 : 0.055)
        }
        return task.priority.tint.opacity(
            opacity + (isHovering ? 0.045 : 0)
        )
    }

    private var assigneeDots: some View {
        HStack(spacing: -2) {
            ForEach(Array(task.assigneeIDs.prefix(2)), id: \.self) { assigneeID in
                if let person = model.people.first(where: { $0.id == assigneeID }) {
                    Circle()
                        .fill(Color(hex: person.colorHex))
                        .frame(width: 7, height: 7)
                        .overlay(Circle().stroke(.background, lineWidth: 1))
                }
            }
            if task.assigneeIDs.count > 2 {
                Text("+\(task.assigneeIDs.count - 2)")
                    .font(.system(size: 8, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .accessibilityHidden(true)
    }

    private var accessibilityLabel: String {
        "\(task.title)，\(task.status.title)，\(task.priority.code)，\(model.assigneeNames(for: task))"
    }
}

private struct ScheduleCalendarTaskOverflow: View {
    @ObservedObject var model: AppModel
    let tasks: [TaskItem]
    let day: Date
    let prefix: String

    @State private var draft: TaskDraft?

    private var dayKey: String {
        PeopleScheduleCalendarLayout.dayIdentifier(for: day, calendar: model.projectCalendar)
    }

    var body: some View {
        Menu {
            ForEach(tasks) { task in
                Button {
                    draft = model.editDraft(for: task)
                } label: {
                    Label(task.title, systemImage: task.status.symbol)
                }
            }
        } label: {
            Text("+\(tasks.count)")
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 5)
                .frame(minWidth: 28, minHeight: 24, alignment: .leading)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .frame(minWidth: 28, minHeight: 24)
        .popover(item: $draft, attachmentAnchor: .rect(.bounds), arrowEdge: .top) { draft in
            TaskEditorView(model: model, initialDraft: draft, presentation: .popover)
        }
        .accessibilityLabel("另有 \(tasks.count) 项任务")
        .accessibilityIdentifier("schedule-\(prefix)-overflow-\(dayKey)")
    }
}
