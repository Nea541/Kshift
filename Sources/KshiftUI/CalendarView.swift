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
    var showsMonthNavigation = true

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.kshiftForceReduceTransparency) private var forceReduceTransparency

    private var calendar: Calendar { model.projectCalendar }
    private var days: [PlannerCalendarGridDay] {
        PlannerCalendarLayout.displayedDays(for: model.selectedDate, calendar: calendar)
    }

    var body: some View {
        GeometryReader { proxy in
            VStack(spacing: 0) {
                if showsMonthNavigation {
                    monthHeader
                        .padding(.horizontal, 16)
                        .padding(.top, 10)
                        .padding(.bottom, 8)
                }

                calendarGrid(availableSize: proxy.size)
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
            }
        }
        .accessibilityIdentifier("calendar-view")
    }

    private var monthHeader: some View {
        HStack(spacing: 8) {
            Button {
                shiftMonth(-1)
            } label: {
                Image(systemName: "chevron.left")
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(KshiftCompactGlassButtonStyle())
            .accessibilityLabel("上个月")

            Text(monthTitle)
                .font(.title3.weight(.semibold))
                .contentTransition(.numericText())
                .accessibilityAddTraits(.isHeader)

            Spacer(minLength: 8)

            Button("今天") {
                model.selectDate(model.projectToday)
            }
            .buttonStyle(KshiftCompactGlassButtonStyle())
            .accessibilityIdentifier("calendar-today")

            Button {
                shiftMonth(1)
            } label: {
                Image(systemName: "chevron.right")
                    .frame(width: 30, height: 30)
            }
            .buttonStyle(KshiftCompactGlassButtonStyle())
            .accessibilityLabel("下个月")
        }
    }

    private func calendarGrid(availableSize: CGSize) -> some View {
        let availableHeight = availableSize.height - (showsMonthNavigation ? 58 : 0)
        let rowHeight = max(92, min(154, availableHeight / CGFloat(PlannerCalendarLayout.rowCount + 1)))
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
        let isSelected = calendar.isDate(day.date, inSameDayAs: model.selectedDate)
        let isToday = calendar.isDate(day.date, inSameDayAs: model.projectToday)
        let maximumVisibleTasks = max(1, min(3, Int((rowHeight - 42) / 25)))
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
                .accessibilityIdentifier("calendar-day-\(KshiftDate.isoString(from: day.date, calendar: calendar))")

                if isToday {
                    Text("今天")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(Color.accentColor)
                        .lineLimit(1)
                }

                Spacer(minLength: 2)

                if hiddenCount > 0 {
                    Text("+\(hiddenCount)")
                        .font(.system(size: 9, weight: .semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            ForEach(visibleTasks) { task in
                taskChip(task)
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 5)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .topLeading)
        .background(cellBackground(day: day, isSelected: isSelected, isToday: isToday))
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.9), lineWidth: 1.5)
                    .padding(1)
            }
        }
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

    private func taskChip(_ task: TaskItem) -> some View {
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
        .accessibilityIdentifier("calendar-task-\(task.id)")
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

    private var monthTitle: String {
        PlannerCalendarLayout.monthStart(for: model.selectedDate, calendar: calendar)
            .formatted(Date.FormatStyle(timeZone: model.projectTimeZone).year().month(.wide))
    }

    private func shiftMonth(_ amount: Int) {
        let shifted = PlannerCalendarLayout.shiftMonth(
            from: model.selectedDate,
            by: amount,
            calendar: calendar
        )
        model.selectDate(shifted)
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
