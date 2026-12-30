import KshiftCore
import SwiftUI

private func calendarTravelAccessibilitySuffix(for task: TaskItem) -> String {
    PlannerCalendarTimeLayout.travelLabel(for: task).map { "，行程时间 \($0)" } ?? ""
}

struct PlannerCalendarGridDay: Identifiable, Hashable {
    let date: Date
    let belongsToDisplayedMonth: Bool

    var id: Date { date }
}

enum PlannerCalendarLayout {
    static let rowCount = 6

    static func monthStart(for date: Date, calendar: Calendar) -> Date {
        calendar.dateInterval(of: .month, for: date)?.start
            ?? calendar.startOfDay(for: date)
    }

    static func shiftMonth(
        from date: Date,
        by value: Int,
        calendar: Calendar
    ) -> Date {
        calendar.date(byAdding: .month, value: value, to: date) ?? date
    }

    static func displayedDays(for date: Date, calendar: Calendar) -> [PlannerCalendarGridDay] {
        let start = monthStart(for: date, calendar: calendar)
        return displayedDays(from: start, rowCount: rowCount, calendar: calendar)
    }

    /// The day inspector shows 5 rows when the month fits and only adds a sixth
    /// row when the month actually needs it. This keeps the mini-month compact
    /// without dropping days from the displayed month.
    static func compactDisplayedDays(for date: Date, calendar: Calendar) -> [PlannerCalendarGridDay] {
        let start = monthStart(for: date, calendar: calendar)
        let weekday = calendar.component(.weekday, from: start)
        let leadingCount = (weekday - calendar.firstWeekday + 7) % 7
        let daysInMonth = calendar.range(of: .day, in: .month, for: start)?.count ?? 31
        let requiredRows = (leadingCount + daysInMonth + 6) / 7
        let compactRowCount = min(max(requiredRows, 5), rowCount)
        return displayedDays(from: start, rowCount: compactRowCount, calendar: calendar)
    }

    private static func displayedDays(
        from start: Date,
        rowCount: Int,
        calendar: Calendar
    ) -> [PlannerCalendarGridDay] {
        let weekday = calendar.component(.weekday, from: start)
        let leadingCount = (weekday - calendar.firstWeekday + 7) % 7
        let gridStart = calendar.date(byAdding: .day, value: -leadingCount, to: start) ?? start
        let displayedMonth = calendar.component(.month, from: start)

        return (0..<(rowCount * 7)).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: gridStart) else {
                return nil
            }
            return PlannerCalendarGridDay(
                date: calendar.startOfDay(for: day),
                belongsToDisplayedMonth: calendar.component(.month, from: day) == displayedMonth
            )
        }
    }

    static func weekdaySymbols(calendar: Calendar) -> [String] {
        let symbols = calendar.shortWeekdaySymbols
        let offset = calendar.firstWeekday - 1
        return Array(symbols[offset...] + symbols[..<offset])
    }

    static func tasks(
        on date: Date,
        from tasks: [TaskItem],
        calendar: Calendar
    ) -> [TaskItem] {
        let targetDay = calendar.startOfDay(for: date)
        return tasks.filter { task in
            guard let start = KshiftDate.date(from: task.scheduleStartDate, calendar: calendar),
                  let end = KshiftDate.date(from: task.scheduleEndDate, calendar: calendar)
            else { return false }
            let firstDay = calendar.startOfDay(for: min(start, end))
            let lastDay = calendar.startOfDay(for: max(start, end))
            return targetDay >= firstDay && targetDay <= lastDay
        }
    }
}

struct CalendarView: View {
    @ObservedObject var model: AppModel

    private var calendar: Calendar { model.projectCalendar }

    var body: some View {
        Group {
            switch model.calendarPresentation {
            case .day:
                PlannerCalendarDayWorkspace(model: model)
            case .threeDay, .week:
                PlannerCalendarTimelineView(
                    model: model,
                    presentation: model.calendarPresentation
                )
            case .month:
                PlannerCalendarMonthView(model: model)
            case .year:
                PlannerCalendarYearView(model: model)
            case .list:
                PlannerCalendarListView(model: model)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendar-view")
        .accessibilityLabel("日历，\(model.calendarPresentation.title)，\(model.calendarRangeTitle)")
    }
}

/// Each month is one target. Individual days are a preview, not tiny tap targets.
private struct PlannerCalendarYearView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.locale) private var locale
    @ScaledMetric(relativeTo: .caption) private var minimumWidth: CGFloat = 103

    var body: some View {
        let calendar = model.projectCalendar
        let months = PeopleScheduleCalendarLayout.monthStarts(inYearContaining: model.selectedDate, calendar: calendar)
        let counts = PlannerCalendarDayMarkers.counts(for: model.filteredTasks, days: model.calendarDays, calendar: calendar)
        let selected = calendar.startOfDay(for: model.selectedDate)
        let today = model.projectToday
        GeometryReader { geometry in
            let width = geometry.size.width
            let columns = typeSize.isAccessibilitySize ? 1 : max(1, min(4, Int((width - 20) / (minimumWidth + 12))))
            let cellWidth = max(1, (width - 32 - CGFloat(columns - 1) * 12) / CGFloat(columns))
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(minimum: 0), spacing: 12), count: columns),
                        spacing: typeSize.isAccessibilitySize ? 0 : 12
                    ) {
                        ForEach(months, id: \.self) { month in
                            let dates = PlannerCalendarLayout.displayedDays(for: month, calendar: calendar)
                            let marked = dates.filter { $0.belongsToDisplayedMonth && counts[$0.date, default: 0] > 0 }
                            let isSelected = calendar.isDate(month, equalTo: selected, toGranularity: .month)
                            let number = calendar.component(.month, from: month)
                            Button {
                                model.openCalendarMonth(month)
                            } label: {
                                monthLabel(
                                    month, calendar: calendar, dates: dates, marked: Set(marked.map(\.date)),
                                    today: today, selected: selected, isSelected: isSelected, width: cellWidth
                                )
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(month.formatted(Date.FormatStyle(
                                locale: locale, calendar: calendar, timeZone: calendar.timeZone
                            ).year().month(.wide)))
                            .accessibilityValue(marked.isEmpty ? "本月暂无任务" : "\(marked.count) 天有任务")
                            .accessibilityAddTraits(isSelected ? .isSelected : [])
                            .accessibilityHint("打开月视图")
                            .accessibilityIdentifier("calendar-year-month-\(number)")
                            .id(month)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                }
                .onReceive(model.$selectedDate) { date in
                    scroll.scrollTo(PlannerCalendarLayout.monthStart(for: date, calendar: calendar), anchor: .center)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("年视图，\(model.calendarRangeTitle)")
        .accessibilityIdentifier("calendar-year-view")
    }

    @ViewBuilder
    private func monthLabel(
        _ month: Date, calendar: Calendar, dates: [PlannerCalendarGridDay], marked: Set<Date>,
        today: Date, selected: Date, isSelected: Bool, width: CGFloat
    ) -> some View {
        let format = Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
        if typeSize.isAccessibilitySize {
            VStack(spacing: 0) {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(month.formatted(format.month(.wide))).font(.headline)
                        Text(marked.isEmpty ? "本月暂无任务" : "\(marked.count) 天有任务")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    if isSelected { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                    Image(systemName: "chevron.forward").font(.footnote).foregroundStyle(.secondary)
                }
                .frame(minHeight: 44)
                .padding(.vertical, 12)
                Divider()
            }
            .contentShape(Rectangle())
        } else {
            let pitch = min(26, width / 7)
            VStack(alignment: .leading, spacing: 3) {
                Text(month.formatted(format.month(width < 155 ? .abbreviated : .wide)))
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(isSelected ? Color.accentColor : .primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Canvas { context, size in
                    let step = size.width / 7
                    let diameter = min(step, pitch) - 1
                    for (index, day) in dates.enumerated() where day.belongsToDisplayedMonth {
                        let x = step * (CGFloat(index % 7) + 0.5)
                        let y = pitch * (CGFloat(index / 7) + 0.5)
                        let circle = Path(ellipseIn: CGRect(
                            x: x - diameter / 2, y: y - diameter / 2, width: diameter, height: diameter
                        ))
                        let isToday = day.date == today
                        let isSelection = day.date == selected
                        let hasTasks = marked.contains(day.date)
                        if isToday {
                            context.fill(circle, with: .color(.accentColor))
                        } else if isSelection {
                            context.stroke(circle, with: .color(.accentColor), lineWidth: 1)
                        } else if hasTasks {
                            context.fill(circle, with: .color(.accentColor.opacity(0.16)))
                        }
                        let number = calendar.component(.day, from: day.date)
                        let color: Color = isToday ? .white : (calendar.isDateInWeekend(day.date) ? .secondary : .primary)
                        let text = Text(verbatim: String(number))
                            .font(.system(size: pitch * 0.62, weight: hasTasks || isSelection ? .bold : .regular))
                            .foregroundColor(color)
                        context.draw(text, at: CGPoint(x: x, y: y))
                    }
                }
                .frame(height: pitch * 6)
                .accessibilityHidden(true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
    }
}

private struct PlannerCalendarMonthView: View {
    @ObservedObject var model: AppModel
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.kshiftForceReduceTransparency) private var forceReduceTransparency
    @State private var editDraft: TaskDraft?
    @State private var editOccurrenceKey: String?

    private var calendar: Calendar { model.projectCalendar }
    private var days: [PlannerCalendarGridDay] {
        PlannerCalendarLayout.displayedDays(for: model.selectedDate, calendar: calendar)
    }

    var body: some View {
        GeometryReader { proxy in
            calendarGrid(availableSize: proxy.size)
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
        }
        .accessibilityIdentifier("calendar-month-view")
    }

    private func calendarGrid(availableSize: CGSize) -> some View {
        let rowHeight: CGFloat = horizontalSizeClass == .compact
            ? max(64, min(104, availableSize.height / CGFloat(PlannerCalendarLayout.rowCount + 1)))
            : max(92, min(154, availableSize.height / CGFloat(PlannerCalendarLayout.rowCount + 1)))
        let minimumWidth: CGFloat = max(availableSize.width - 24, 0)
        let minimumColumnWidth: CGFloat = horizontalSizeClass == .compact ? 38 : 88

        return ScrollView(.horizontal) {
            LazyVGrid(
                columns: Array(
                    repeating: GridItem(.flexible(minimum: minimumColumnWidth), spacing: 1),
                    count: 7
                ),
                spacing: 1
            ) {
                ForEach(PlannerCalendarLayout.weekdaySymbols(calendar: calendar), id: \.self) { symbol in
                    Text(symbol)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 30)
                        .background(.bar)
                        .accessibilityHidden(true)
                }

                ForEach(days) { day in
                    dayCell(day, rowHeight: rowHeight)
                }
            }
            .frame(minWidth: minimumWidth)
            .background(.separator.opacity(0.75))
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.separator.opacity(0.55), lineWidth: 0.5)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("calendar-month-grid")
        }
        .scrollIndicators(.hidden)
    }

    @ViewBuilder
    private func dayCell(
        _ day: PlannerCalendarGridDay,
        rowHeight: CGFloat
    ) -> some View {
        let occurrences = PlannerCalendarTimeLayout.occurrences(
            on: day.date,
            from: model.filteredTasks,
            calendar: calendar
        )
        let dayKey = KshiftDate.isoString(from: day.date, calendar: calendar)
        let isSelected = calendar.isDate(day.date, inSameDayAs: model.selectedDate)
        let isToday = calendar.isDate(day.date, inSameDayAs: model.projectToday)

        if horizontalSizeClass == .compact {
            compactDayCell(
                day,
                rowHeight: rowHeight,
                occurrences: occurrences,
                dayKey: dayKey,
                isSelected: isSelected,
                isToday: isToday
            )
        } else {
            regularDayCell(
                day,
                rowHeight: rowHeight,
                occurrences: occurrences,
                dayKey: dayKey,
                isSelected: isSelected,
                isToday: isToday
            )
        }
    }

    private func compactDayCell(
        _ day: PlannerCalendarGridDay,
        rowHeight: CGFloat,
        occurrences: [PlannerCalendarOccurrence],
        dayKey: String,
        isSelected: Bool,
        isToday: Bool
    ) -> some View {
        let dayNumber = calendar.component(.day, from: day.date)
        let numberColor: Color = isToday
            ? .white
            : (isSelected ? .accentColor : (day.belongsToDisplayedMonth ? .primary : .secondary.opacity(0.62)))

        return VStack(spacing: 3) {
            Button {
                model.selectDate(day.date)
            } label: {
                Text("\(dayNumber)")
                    .font(.system(size: 13, weight: isToday || isSelected ? .bold : .medium).monospacedDigit())
                    .foregroundStyle(numberColor)
                    .frame(width: 26, height: 26)
                    .background {
                        if isToday {
                            Circle().fill(Color.accentColor)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(dayAccessibilityLabel(day.date, taskCount: occurrences.count, isToday: isToday))
            .accessibilityValue(isSelected ? "已选择" : "未选择")
            .accessibilityIdentifier("calendar-day-\(dayKey)")

            HStack(spacing: 2) {
                ForEach(Array(occurrences.prefix(3))) { occurrence in
                    Circle()
                        .fill(occurrence.task.priority.tint)
                        .frame(width: 4, height: 4)
                        .accessibilityHidden(true)
                }
                if occurrences.count > 3 {
                    Text("+\(occurrences.count - 3)")
                        .font(.system(size: 8, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .frame(height: 6)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 2)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: rowHeight, maxHeight: rowHeight, alignment: .top)
        .background(cellBackground(day: day, isSelected: isSelected, isToday: isToday))
        .contentShape(Rectangle())
        .onTapGesture { model.selectDate(day.date) }
        .dropDestination(for: String.self) { taskIDs, _ in
            guard !model.isTaskReadOnly,
                  let taskID = taskIDs.first,
                  model.task(withID: taskID) != nil
            else { return false }
            Swift.Task {
                await model.moveCalendarTask(taskID: taskID, toDate: day.date)
            }
            return true
        }
        .accessibilityElement(children: .contain)
    }

    private func regularDayCell(
        _ day: PlannerCalendarGridDay,
        rowHeight: CGFloat,
        occurrences: [PlannerCalendarOccurrence],
        dayKey: String,
        isSelected: Bool,
        isToday: Bool
    ) -> some View {
        let eventHeight = max(rowHeight - 42, 24)
        let fullCapacity = max(1, Int(eventHeight / 25))
        let maximumVisibleTasks = occurrences.count <= fullCapacity
            ? fullCapacity
            : max(1, min(3, Int((eventHeight - 26) / 25)))
        let visibleOccurrences = Array(occurrences.prefix(maximumVisibleTasks))
        let hiddenCount = occurrences.count - visibleOccurrences.count

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 4) {
                Button {
                    model.selectDate(day.date)
                } label: {
                    Text("\(calendar.component(.day, from: day.date))")
                        .font(.caption.monospacedDigit().weight(isToday || isSelected ? .bold : .medium))
                        .foregroundStyle(dayNumberColor(day: day, isToday: isToday, isSelected: isSelected))
                        .frame(width: 26, height: 26)
                        .background {
                            if isToday {
                                Circle().fill(Color.accentColor)
                            }
                        }
                        .frame(width: 36, height: 36, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(dayAccessibilityLabel(day.date, taskCount: occurrences.count, isToday: isToday))
                .accessibilityValue(isSelected ? "已选择" : "未选择")
                .accessibilityIdentifier("calendar-day-\(dayKey)")

                Spacer(minLength: 0)

                if occurrences.count > 0 {
                    Text("\(occurrences.count) 项")
                        .font(.system(size: 9, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .accessibilityHidden(true)
                }
            }

            ForEach(visibleOccurrences) { occurrence in
                taskChip(occurrence, dayKey: dayKey)
            }

            if hiddenCount > 0 {
                Menu {
                    ForEach(Array(occurrences.dropFirst(maximumVisibleTasks))) { occurrence in
                        Button {
                            model.presentDetails(occurrence.task)
                        } label: {
                            Label(
                                monthOverflowTitle(occurrence),
                                systemImage: occurrence.task.status.symbol
                            )
                        }
                    }
                } label: {
                    Text("+\(hiddenCount)")
                        .font(.system(size: 10, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .frame(minWidth: 28, minHeight: 24, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .accessibilityLabel("另有 \(hiddenCount) 项任务")
                .accessibilityIdentifier("calendar-month-overflow-\(dayKey)")
            }

            Spacer(minLength: 0)
        }
        .padding(6)
        .frame(maxWidth: .infinity, minHeight: rowHeight, maxHeight: rowHeight, alignment: .topLeading)
        .background(cellBackground(day: day, isSelected: isSelected, isToday: isToday))
        .contentShape(Rectangle())
        .onTapGesture { model.selectDate(day.date) }
        .dropDestination(for: String.self) { taskIDs, _ in
            guard !model.isTaskReadOnly,
                  let taskID = taskIDs.first,
                  model.task(withID: taskID) != nil
            else { return false }
            Swift.Task {
                await model.moveCalendarTask(taskID: taskID, toDate: day.date)
            }
            return true
        }
        .accessibilityElement(children: .contain)
    }

    private func taskChip(
        _ occurrence: PlannerCalendarOccurrence,
        dayKey: String
    ) -> some View {
        let task = occurrence.task
        let occurrenceKey = "\(dayKey)-\(task.id)"
        let timePrefix = occurrence.startMinute.map {
            PlannerCalendarTimeLayout.clockLabel($0)
        }
        let timeLabel = monthTimeLabel(occurrence)

        return Button {
            if model.isTaskReadOnly {
                model.presentDetails(task)
            } else {
                editOccurrenceKey = occurrenceKey
                editDraft = model.editDraft(for: task)
            }
        } label: {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 4) {
                    chipStatusIcon(task)
                    if let timePrefix {
                        chipTimePrefix(timePrefix)
                    }
                    if let travel = task.travelMinutesBefore {
                        PlannerCalendarTravelBadge(minutes: travel, compact: true)
                    }
                    chipTitle(task)
                    Spacer(minLength: 0)
                    chipPriority(task)
                }
                HStack(spacing: 4) {
                    chipStatusIcon(task)
                    if let timePrefix {
                        chipTimePrefix(timePrefix)
                    }
                    if let travel = task.travelMinutesBefore {
                        PlannerCalendarTravelBadge(minutes: travel, compact: true)
                    }
                    chipTitle(task)
                    Spacer(minLength: 0)
                }
                HStack(spacing: 4) {
                    chipStatusIcon(task)
                    if let travel = task.travelMinutesBefore {
                        PlannerCalendarTravelBadge(minutes: travel, compact: true)
                    }
                    chipTitle(task)
                }
                HStack(spacing: 4) {
                    chipStatusIcon(task)
                    chipTitle(task)
                }
            }
            .padding(.horizontal, 5)
            .frame(maxWidth: .infinity, minHeight: 21, alignment: .leading)
            .background(
                task.priority.tint.opacity(task.priority == .low ? 0.09 : 0.14),
                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
            )
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(task.priority.tint)
                    .frame(width: 2)
                    .padding(.vertical, 4)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .kshiftDraggableTask(task.id, enabled: !model.isTaskReadOnly)
        .contextMenu {
            Button("打开详情") {
                model.presentDetails(task)
            }
            if !model.isTaskReadOnly {
                Button("编辑任务") {
                    editOccurrenceKey = occurrenceKey
                    editDraft = model.editDraft(for: task)
                }
            }
        }
        .accessibilityLabel(
            "\(task.title)，\(timeLabel)，\(task.status.title)，\(task.priority.code)，\(model.assigneeNames(for: task))\(calendarTravelAccessibilitySuffix(for: task))"
        )
        .accessibilityHint(model.isTaskReadOnly
            ? "只读任务；打开任务详情。"
            : "打开任务快速编辑浮层。拖拽到其他日期可改期。")
        .help("\(task.title) · \(timeLabel) · \(task.status.title)\(calendarTravelAccessibilitySuffix(for: task))")
        .accessibilityIdentifier("calendar-month-task-\(dayKey)-\(task.id)")
        .taskEditorPopover(
            model: model,
            draft: monthEditBinding(for: occurrenceKey),
            arrowEdge: .top
        )
    }

    private func monthEditBinding(for occurrenceKey: String) -> Binding<TaskDraft?> {
        Binding(
            get: { editOccurrenceKey == occurrenceKey ? editDraft : nil },
            set: { nextDraft in
                editDraft = nextDraft
                if nextDraft == nil { editOccurrenceKey = nil }
            }
        )
    }

    private func chipStatusIcon(_ task: TaskItem) -> some View {
        Image(systemName: task.status.symbol)
            .font(.system(size: 8, weight: .bold))
            .foregroundStyle(task.status.tint)
            .accessibilityHidden(true)
    }

    private func chipTimePrefix(_ time: String) -> some View {
        Text(time)
            .font(.system(size: 8, weight: .semibold).monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
    }

    private func chipTitle(_ task: TaskItem) -> some View {
        Text(task.title)
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.primary)
            .lineLimit(1)
    }

    @ViewBuilder
    private func chipPriority(_ task: TaskItem) -> some View {
        if task.priority == .urgent || task.priority == .high {
            Text(task.priority.code)
                .font(.system(size: 8, weight: .bold).monospaced())
                .foregroundStyle(task.priority.tint)
        }
    }

    private func monthTimeLabel(_ occurrence: PlannerCalendarOccurrence) -> String {
        if let start = occurrence.startMinute, let visibleDuration = occurrence.durationMinutes {
            let duration = occurrence.isContinuation
                ? visibleDuration
                : (occurrence.fullDurationMinutes ?? visibleDuration)
            let range = PlannerCalendarTimeLayout.timeRangeLabel(
                startMinute: start,
                durationMinutes: duration
            )
            return occurrence.isContinuation ? "\(range)（续）" : range
        }
        if let span = PlannerCalendarProjection.taskSpanLabel(
            for: occurrence.task,
            calendar: calendar
        ) {
            return "全天 · \(span)"
        }
        return "全天"
    }

    private func monthOverflowTitle(_ occurrence: PlannerCalendarOccurrence) -> String {
        "\(monthTimeLabel(occurrence)) · \(occurrence.task.title)"
    }

    private func cellBackground(
        day: PlannerCalendarGridDay,
        isSelected: Bool,
        isToday: Bool
    ) -> some ShapeStyle {
        if isSelected {
            return AnyShapeStyle(Color.accentColor.opacity(0.07))
        }
        if isToday {
            return AnyShapeStyle(Color.accentColor.opacity(0.045))
        }
        if !day.belongsToDisplayedMonth {
            return AnyShapeStyle(Color.primary.opacity(reduceTransparency || forceReduceTransparency ? 0.025 : 0.018))
        }
        return AnyShapeStyle(.background)
    }

    private func dayNumberColor(
        day: PlannerCalendarGridDay,
        isToday: Bool,
        isSelected: Bool
    ) -> Color {
        if isToday { return .white }
        if !day.belongsToDisplayedMonth { return .secondary.opacity(0.62) }
        return isSelected ? .accentColor : .primary
    }

    private func dayAccessibilityLabel(
        _ date: Date,
        taskCount: Int,
        isToday: Bool
    ) -> String {
        let formatted = date.formatted(
            Date.FormatStyle(timeZone: model.projectTimeZone).year().month().day()
        )
        return "\(formatted)，\(taskCount) 项任务\(isToday ? "，今天" : "")"
    }
}

private struct PlannerCalendarListView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var editDraft: TaskDraft?
    @State private var editOccurrenceKey: String?

    private var calendar: Calendar { model.projectCalendar }
    private var days: [Date] { model.calendarDays }
    private var sections: [PlannerCalendarTimeListSection] {
        PlannerCalendarTimeLayout.listSections(
            for: model.filteredTasks,
            days: days,
            calendar: calendar
        )
    }

    var body: some View {
        Group {
            if sections.isEmpty {
                emptyState
            } else {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(sections) { section in
                            listSection(section)
                        }
                    }
                    .padding(.horizontal, dynamicTypeSize.isAccessibilitySize ? 12 : 16)
                    .padding(.vertical, 12)
                }
                .scrollIndicators(.visible)
                .accessibilityIdentifier("calendar-list-view")
            }
        }
    }

    private var emptyState: some View {
        ContentUnavailableView {
            Label("此范围没有任务", systemImage: "calendar")
        } description: {
            Text(model.isTaskReadOnly
                ? "\(model.calendarRangeTitle)。可以切换上一范围或下一范围查看汇总。"
                : "\(model.calendarRangeTitle)。可以切换上一范围、下一范围，或新建任务。")
        } actions: {
            if !model.isTaskReadOnly {
                TaskCreationButton(
                    model: model,
                    assigneeIDs: [],
                    date: model.selectedDate,
                    arrowEdge: .top
                ) {
                    Text("新建任务")
                }
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("calendar-empty-new-task")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("calendar-list-empty")
    }

    private func listSection(_ section: PlannerCalendarTimeListSection) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(sectionTitle(section.date))
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                if calendar.isDate(section.date, inSameDayAs: model.projectToday) {
                    Text("今天")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                }
                Spacer(minLength: 8)
                Text("\(section.entries.count) 项")
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider()

            ForEach(Array(section.entries.enumerated()), id: \.offset) { index, entry in
                listRow(entry, dayKey: section.dayKey)
                if index < section.entries.count - 1 {
                    Divider().padding(.leading, 44)
                }
            }
        }
        .background(.background, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(.separator.opacity(0.55), lineWidth: 0.5)
        }
        .dropDestination(for: String.self) { taskIDs, _ in
            guard !model.isTaskReadOnly,
                  let taskID = taskIDs.first,
                  model.task(withID: taskID) != nil
            else { return false }
            Swift.Task {
                await model.moveCalendarTask(taskID: taskID, toDate: section.date)
            }
            return true
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendar-list-section-\(section.dayKey)")
    }

    private func listRow(
        _ entry: PlannerCalendarTimeListEntry,
        dayKey: String
    ) -> some View {
        let task = entry.task
        let occurrenceKey = "\(dayKey)-\(task.id)"
        let timeLabel = listTimeLabel(entry)

        return Button {
            if model.isTaskReadOnly {
                model.presentDetails(task)
            } else {
                editOccurrenceKey = occurrenceKey
                editDraft = model.editDraft(for: task)
            }
        } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: task.status.symbol)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(task.status.tint)
                    .frame(width: 20, height: 22)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text(task.title)
                        .font(.body.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    listTimeMetadata(entry, font: .caption)

                    if let travel = task.travelMinutesBefore {
                        PlannerCalendarTravelBadge(minutes: travel, compact: false)
                    }

                    Text(model.assigneeNames(for: task))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)

                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .padding(.top, 3)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .kshiftDraggableTask(task.id, enabled: !model.isTaskReadOnly)
        .contextMenu {
            Button("打开详情") {
                model.presentDetails(task)
            }
            if !model.isTaskReadOnly {
                Button("编辑任务") {
                    editOccurrenceKey = occurrenceKey
                    editDraft = model.editDraft(for: task)
                }
            }
        }
        .accessibilityLabel(
            "\(task.title)，\(timeLabel)，\(task.status.title)，\(task.priority.code)，\(model.assigneeNames(for: task))\(calendarTravelAccessibilitySuffix(for: task))"
        )
        .accessibilityHint(model.isTaskReadOnly
            ? "只读任务；打开任务详情。"
            : "打开任务快速编辑浮层。拖拽到其他日期分组可改期。")
        .accessibilityIdentifier("calendar-list-task-\(dayKey)-\(task.id)")
        .taskEditorPopover(
            model: model,
            draft: listEditBinding(for: occurrenceKey),
            arrowEdge: .top
        )
    }

    private func listEditBinding(for occurrenceKey: String) -> Binding<TaskDraft?> {
        Binding(
            get: { editOccurrenceKey == occurrenceKey ? editDraft : nil },
            set: { nextDraft in
                editDraft = nextDraft
                if nextDraft == nil { editOccurrenceKey = nil }
            }
        )
    }

    private func listTimeLabel(_ entry: PlannerCalendarTimeListEntry) -> String {
        if let start = entry.startMinute, let duration = entry.durationMinutes {
            return "\(PlannerCalendarTimeLayout.timeRangeLabel(startMinute: start, durationMinutes: duration)) · \(PlannerCalendarTimeLayout.durationLabel(minutes: duration))"
        }
        if let span = PlannerCalendarProjection.taskSpanLabel(
            for: entry.task,
            calendar: calendar
        ) {
            return "全天 · \(span)"
        }
        return "全天"
    }

    private func shortListTimeLabel(_ entry: PlannerCalendarTimeListEntry) -> String {
        if let start = entry.startMinute {
            return PlannerCalendarTimeLayout.clockLabel(start)
        }
        return "全天"
    }

    private func listTimeMetadata(
        _ entry: PlannerCalendarTimeListEntry,
        font: Font
    ) -> some View {
        let task = entry.task
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                Text(listTimeLabel(entry)).lineLimit(1)
                Text(task.status.title).lineLimit(1)
                Text(task.priority.code)
                    .foregroundStyle(task.priority.tint)
                    .lineLimit(1)
            }
            HStack(spacing: 6) {
                Text(listTimeLabel(entry)).lineLimit(1)
                Text(task.status.title).lineLimit(1)
            }
            HStack(spacing: 6) {
                Text(shortListTimeLabel(entry)).lineLimit(1)
                Text(task.status.title).lineLimit(1)
            }
            Text(task.status.title).lineLimit(1)
        }
        .font(font)
        .foregroundStyle(.secondary)
    }

    private func sectionTitle(_ date: Date) -> String {
        date.formatted(
            Date.FormatStyle(timeZone: model.projectTimeZone)
                .year()
                .month(.abbreviated)
                .day()
                .weekday(.wide)
        )
    }
}
