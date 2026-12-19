import KshiftCore
import SwiftUI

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
        let weekday = calendar.component(.weekday, from: start)
        let leadingCount = (weekday - calendar.firstWeekday + 7) % 7
        let gridStart = calendar.date(byAdding: .day, value: -leadingCount, to: start) ?? start
        let displayedMonth = calendar.component(.month, from: start)

        return (0..<(rowCount * 7)).compactMap { offset in
            guard let day = calendar.date(byAdding: .day, value: offset, to: gridStart) else {
                return nil
            }
            return PlannerCalendarGridDay(
                date: day,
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
            case .day, .threeDay, .week:
                PlannerCalendarNaturalDaysView(
                    model: model,
                    presentation: model.calendarPresentation
                )
            case .month:
                PlannerCalendarMonthView(model: model)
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

private struct PlannerCalendarMonthView: View {
    @ObservedObject var model: AppModel
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.kshiftForceReduceTransparency) private var forceReduceTransparency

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
        let rowHeight = max(92, min(154, availableSize.height / CGFloat(PlannerCalendarLayout.rowCount + 1)))
        let minimumWidth: CGFloat = horizontalSizeClass == .compact ? 700 : max(availableSize.width - 24, 0)

        return ScrollView(.horizontal) {
            LazyVGrid(
                columns: Array(
                    repeating: GridItem(.flexible(minimum: 88), spacing: 1),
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

    private func dayCell(
        _ day: PlannerCalendarGridDay,
        rowHeight: CGFloat
    ) -> some View {
        let tasks = PlannerCalendarLayout.tasks(
            on: day.date,
            from: model.filteredTasks,
            calendar: calendar
        )
        let dayKey = KshiftDate.isoString(from: day.date, calendar: calendar)
        let isSelected = calendar.isDate(day.date, inSameDayAs: model.selectedDate)
        let isToday = calendar.isDate(day.date, inSameDayAs: model.projectToday)
        let eventHeight = max(rowHeight - 42, 24)
        let fullCapacity = max(1, Int(eventHeight / 25))
        let maximumVisibleTasks = tasks.count <= fullCapacity
            ? fullCapacity
            : max(1, min(3, Int((eventHeight - 26) / 25)))
        let visibleTasks = Array(tasks.prefix(maximumVisibleTasks))
        let hiddenCount = tasks.count - visibleTasks.count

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
                .accessibilityLabel(dayAccessibilityLabel(day.date, taskCount: tasks.count, isToday: isToday))
                .accessibilityValue(isSelected ? "已选择" : "未选择")
                .accessibilityIdentifier("calendar-day-\(dayKey)")

                Spacer(minLength: 0)

                if tasks.count > 0 {
                    Text("\(tasks.count) 项")
                        .font(.system(size: 9, weight: .medium).monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .accessibilityHidden(true)
                }
            }

            ForEach(visibleTasks) { task in
                taskChip(task, dayKey: dayKey)
            }

            if hiddenCount > 0 {
                Menu {
                    ForEach(Array(tasks.dropFirst(maximumVisibleTasks))) { task in
                        Button {
                            model.presentDetails(task)
                        } label: {
                            Label(task.title, systemImage: task.status.symbol)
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
            guard let taskID = taskIDs.first,
                  let task = model.task(withID: taskID)
            else { return false }
            Swift.Task {
                await model.moveTask(
                    taskID: task.id,
                    assigneeIDs: task.assigneeIDs,
                    date: day.date,
                    position: task.position
                )
            }
            return true
        }
        .accessibilityElement(children: .contain)
    }

    private func taskChip(_ task: TaskItem, dayKey: String) -> some View {
        Button {
            model.presentDetails(task)
        } label: {
            HStack(spacing: 4) {
                Image(systemName: task.status.symbol)
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(task.status.tint)
                    .accessibilityHidden(true)

                Text(task.title)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Spacer(minLength: 0)

                if task.priority == .urgent || task.priority == .high {
                    Text(task.priority.code)
                        .font(.system(size: 8, weight: .bold).monospaced())
                        .foregroundStyle(task.priority.tint)
                }
            }
            .padding(.horizontal, 5)
            .frame(maxWidth: .infinity, minHeight: 21, alignment: .leading)
            .background(task.status.tint.opacity(task.status == .todo ? 0.09 : 0.14), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(task.status.tint)
                    .frame(width: 2)
                    .padding(.vertical, 4)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .draggable(task.id)
        .accessibilityLabel(
            "\(task.title)，\(task.status.title)，\(task.priority.code)，\(model.assigneeNames(for: task))"
        )
        .accessibilityHint("打开任务详情。拖拽到其他日期可改期。")
        .help("\(task.title) · \(task.status.title) · \(model.assigneeNames(for: task))")
        .accessibilityIdentifier("calendar-month-task-\(dayKey)-\(task.id)")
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

private struct PlannerCalendarNaturalDaysView: View {
    @ObservedObject var model: AppModel
    let presentation: CalendarPresentation
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.kshiftForceReduceTransparency) private var forceReduceTransparency

    private var calendar: Calendar { model.projectCalendar }
    private var days: [Date] { model.calendarDays }
    private var projections: [PlannerCalendarDayProjection] {
        PlannerCalendarProjection.dayProjections(
            for: model.filteredTasks,
            days: days,
            calendar: calendar
        )
    }

    var body: some View {
        GeometryReader { proxy in
            let accessible = dynamicTypeSize.isAccessibilitySize
            let minimumWidth = PlannerCalendarMetrics.minimumColumnWidth(
                for: presentation,
                accessibility: accessible
            )
            let contentWidth = max(proxy.size.width, minimumWidth)
            let columnWidth = contentWidth / CGFloat(max(projections.count, 1))

            ScrollViewReader { scrollProxy in
                ScrollView([.horizontal, .vertical]) {
                    HStack(alignment: .top, spacing: 0) {
                        ForEach(projections) { projection in
                            dayColumn(projection)
                                .frame(width: columnWidth)
                                .id(projection.dayKey)
                        }
                    }
                    .frame(width: contentWidth)
                    .frame(minHeight: proxy.size.height, alignment: .topLeading)
                }
                .scrollIndicators(.visible)
                .onAppear { scrollToSelectedDay(scrollProxy) }
                .onChange(of: model.selectedDate) { _, _ in scrollToSelectedDay(scrollProxy) }
                .onChange(of: presentation) { _, _ in scrollToSelectedDay(scrollProxy) }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendar-\(presentation.rawValue)-view")
    }

    private func scrollToSelectedDay(_ proxy: ScrollViewProxy) {
        let key = KshiftDate.isoString(from: model.selectedDate, calendar: calendar)
        guard projections.contains(where: { $0.dayKey == key }) else { return }
        proxy.scrollTo(key, anchor: UnitPoint(x: 0.5, y: 0))
    }

    private func dayColumn(_ projection: PlannerCalendarDayProjection) -> some View {
        let isSelected = calendar.isDate(projection.date, inSameDayAs: model.selectedDate)
        let isToday = calendar.isDate(projection.date, inSameDayAs: model.projectToday)

        return VStack(alignment: .leading, spacing: 0) {
            dayHeader(projection, isSelected: isSelected, isToday: isToday)
            Divider().opacity(0.55)

            if projection.tasks.isEmpty {
                emptyDay(projection.date)
            } else {
                LazyVStack(alignment: .leading, spacing: 6) {
                    ForEach(projection.tasks) { task in
                        taskCard(task, dayKey: projection.dayKey)
                    }
                }
                .padding(8)
            }

            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(
            isSelected
                ? Color.accentColor.opacity(0.055)
                : (isToday ? Color.accentColor.opacity(0.025) : Color.clear)
        )
        .overlay(alignment: .trailing) {
            Rectangle().fill(.separator.opacity(0.5)).frame(width: 0.5)
        }
        .dropDestination(for: String.self) { taskIDs, _ in
            guard let taskID = taskIDs.first,
                  let task = model.task(withID: taskID)
            else { return false }
            Swift.Task {
                await model.moveTask(
                    taskID: task.id,
                    assigneeIDs: task.assigneeIDs,
                    date: projection.date,
                    position: task.position
                )
            }
            return true
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendar-column-\(projection.dayKey)")
    }

    private func dayHeader(
        _ projection: PlannerCalendarDayProjection,
        isSelected: Bool,
        isToday: Bool
    ) -> some View {
        Button {
            model.selectDate(projection.date)
        } label: {
            VStack(spacing: 2) {
                Text(weekdayLabel(projection.date))
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(isToday ? Color.accentColor : Color.secondary)
                    .lineLimit(1)
                HStack(spacing: 4) {
                    Text(dayLabel(projection.date))
                        .font(.callout.monospacedDigit().weight(isSelected || isToday ? .bold : .medium))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if isToday {
                        Text("今天")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.accentColor)
                            .lineLimit(1)
                    }
                }
                if projection.tasks.count > 0 {
                    Text("\(projection.tasks.count) 项")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .center)
            .padding(.horizontal, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(dayAccessibilityLabel(projection, isToday: isToday, isSelected: isSelected))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("calendar-day-\(projection.dayKey)")
    }

    private func emptyDay(_ date: Date) -> some View {
        VStack(spacing: 6) {
            Text("暂无任务")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("新建任务") {
                model.presentNewTask(assigneeIDs: [], date: date)
            }
            .buttonStyle(.plain)
            .font(.caption.weight(.semibold))
            .foregroundStyle(Color.accentColor)
            .frame(minWidth: 44, minHeight: 44)
            .contentShape(Rectangle())
            .accessibilityIdentifier(
                "calendar-empty-new-task-\(KshiftDate.isoString(from: date, calendar: calendar))"
            )
        }
        .frame(maxWidth: .infinity, minHeight: dynamicTypeSize.isAccessibilitySize ? 120 : 72)
        .padding(.horizontal, 8)
    }

    private func taskCard(_ task: TaskItem, dayKey: String) -> some View {
        Button {
            model.presentDetails(task)
        } label: {
            HStack(alignment: .top, spacing: 7) {
                Image(systemName: task.status.symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(task.status.tint)
                    .frame(width: 16, height: 18)
                    .accessibilityHidden(true)

                VStack(alignment: .leading, spacing: 3) {
                    Text(task.title)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)

                    taskMetadata(task, font: .caption2)
                }

                Spacer(minLength: 0)
            }
            .padding(8)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .topLeading)
            .background(
                task.status.tint.opacity(
                    reduceTransparency || forceReduceTransparency
                        ? 0.10
                        : (colorScheme == .dark ? 0.16 : 0.09)
                ),
                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
            )
            .overlay(alignment: .leading) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(task.status.tint)
                    .frame(width: 2.5)
                    .padding(.vertical, 6)
            }
            .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        }
        .buttonStyle(.plain)
        .draggable(task.id)
        .accessibilityLabel(
            "\(task.title)，\(task.status.title)，\(task.priority.code)，\(model.assigneeNames(for: task))"
        )
        .accessibilityHint("打开任务详情。拖拽到其他日期列可改期。")
        .accessibilityIdentifier("calendar-\(presentation.rawValue)-task-\(dayKey)-\(task.id)")
    }

    private func taskMetadata(_ task: TaskItem, font: Font) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 5) {
                Text(task.status.title)
                    .lineLimit(1)
                Text(task.priority.code)
                    .foregroundStyle(task.priority.tint)
                    .lineLimit(1)
            }
            Text(task.status.title)
                .lineLimit(1)
        }
        .font(font)
        .foregroundStyle(.secondary)
    }

    private func weekdayLabel(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(timeZone: model.projectTimeZone).weekday(.wide))
    }

    private func dayLabel(_ date: Date) -> String {
        date.formatted(Date.FormatStyle(timeZone: model.projectTimeZone).month(.abbreviated).day())
    }

    private func dayAccessibilityLabel(
        _ projection: PlannerCalendarDayProjection,
        isToday: Bool,
        isSelected: Bool
    ) -> String {
        let formatted = projection.date.formatted(
            Date.FormatStyle(timeZone: model.projectTimeZone).year().month().day().weekday(.wide)
        )
        var parts = ["\(formatted)", "\(projection.tasks.count) 项任务"]
        if isToday { parts.append("今天") }
        if isSelected { parts.append("已选择") }
        return parts.joined(separator: "，")
    }
}

private struct PlannerCalendarListView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var calendar: Calendar { model.projectCalendar }
    private var days: [Date] { model.calendarDays }
    private var sections: [PlannerCalendarDayProjection] {
        PlannerCalendarProjection.listSections(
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
            Text("\(model.calendarRangeTitle)。可以切换上一范围、下一范围，或新建任务。")
        } actions: {
            Button("新建任务") {
                model.presentNewTask(assigneeIDs: [], date: model.selectedDate)
            }
            .buttonStyle(.borderedProminent)
            .accessibilityIdentifier("calendar-empty-new-task")
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("calendar-list-empty")
    }

    private func listSection(_ section: PlannerCalendarDayProjection) -> some View {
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
                Text("\(section.tasks.count) 项")
                    .font(.caption.monospacedDigit().weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider()

            ForEach(Array(section.tasks.enumerated()), id: \.offset) { index, task in
                listRow(task, dayKey: section.dayKey)
                if index < section.tasks.count - 1 {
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
            guard let taskID = taskIDs.first,
                  let task = model.task(withID: taskID)
            else { return false }
            Swift.Task {
                await model.moveTask(
                    taskID: task.id,
                    assigneeIDs: task.assigneeIDs,
                    date: section.date,
                    position: task.position
                )
            }
            return true
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("calendar-list-section-\(section.dayKey)")
    }

    private func listRow(_ task: TaskItem, dayKey: String) -> some View {
        Button {
            model.presentDetails(task)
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

                    taskMetadata(task, font: .caption)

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
        .draggable(task.id)
        .accessibilityLabel(
            "\(task.title)，\(task.status.title)，\(task.priority.code)，\(model.assigneeNames(for: task))"
        )
        .accessibilityHint("打开任务详情。拖拽到其他日期分组可改期。")
        .accessibilityIdentifier("calendar-list-task-\(dayKey)-\(task.id)")
    }

    private func taskMetadata(_ task: TaskItem, font: Font) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                Text(task.status.title).lineLimit(1)
                Text(task.priority.code)
                    .foregroundStyle(task.priority.tint)
                    .lineLimit(1)
                if let span = PlannerCalendarProjection.taskSpanLabel(for: task, calendar: calendar) {
                    Text(span).lineLimit(1)
                }
            }
            HStack(spacing: 6) {
                Text(task.status.title).lineLimit(1)
                Text(task.priority.code)
                    .foregroundStyle(task.priority.tint)
                    .lineLimit(1)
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
