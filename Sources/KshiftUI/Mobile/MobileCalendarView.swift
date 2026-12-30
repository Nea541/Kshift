import KshiftCore
import SwiftUI

struct MobileCalendarView: View {
    @ObservedObject var model: AppModel
    @Environment(\.locale) private var locale

    private var calendar: Calendar { model.projectCalendar }

    var body: some View {
        VStack(spacing: 0) {
            navigationRow
            Group {
                if model.calendarPresentation == .month {
                    MobileMonthAgenda(model: model, calendar: calendar, prefix: "calendar") {
                        model.setCalendarPresentation(.day)
                    }
                } else if model.calendarPresentation == .list {
                    mobileAgendaList
                } else {
                    CalendarView(model: model)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(MobileGroupedPageBackground())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mobile-calendar-container")
        .accessibilityLabel("日历，\(model.calendarPresentation.title)，\(model.calendarRangeTitle)")
    }

    private var mobileAgendaSections: [PlannerCalendarTimeListSection] {
        let days = PlannerCalendarProjection.days(
            for: .list,
            selectedDate: model.selectedDate,
            calendar: calendar
        )
        return PlannerCalendarTimeLayout.listSections(
            for: model.filteredTasks,
            days: days,
            calendar: calendar
        )
    }

    private var mobileAgendaList: some View {
        let sections = mobileAgendaSections
        return List {
            ForEach(sections) { section in
                Section {
                    ForEach(section.entries) { entry in
                        MobileTaskRow(model: model, task: entry.task, metadataStyle: .list, sectionID: section.dayKey)
                    }
                } header: {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(dayTitle(for: section.date))
                            .font(.headline)
                        if calendar.isDate(section.date, inSameDayAs: model.projectToday) {
                            Text("今天").foregroundStyle(Color.accentColor)
                        }
                        Text("\(section.entries.count)")
                            .font(.subheadline.monospacedDigit())
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("mobile-calendar-list-section-\(section.dayKey)")
                }
            }
        }
        .accessibilityIdentifier("mobile-calendar-list-view")
        .accessibilityLabel("日历列表，\(model.calendarRangeTitle)")
        .overlay {
            if sections.isEmpty {
                MobileEmptyState(model: model, title: "这 14 天暂无任务", symbol: "calendar.badge.checkmark")
                    .accessibilityIdentifier("mobile-calendar-list-empty")
            }
        }
        .refreshable { await model.refresh() }
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.visible)
    }

    private func dayTitle(for date: Date) -> String {
        date.formatted(
            Date.FormatStyle(locale: locale, timeZone: model.projectTimeZone)
                .month(.wide)
                .day()
                .weekday(.wide)
        )
    }

    private var navigationRow: some View {
        MobileDateNavigation(
            title: model.calendarPresentation == .month
                ? model.selectedDate.formatted(Date.FormatStyle(locale: locale, timeZone: calendar.timeZone).year().month(.wide))
                : model.calendarRangeTitle,
            range: model.calendarDays,
            selection: Binding(get: { model.selectedDate }, set: { model.selectDate($0) }),
            calendar: calendar,
            identifier: "mobile-calendar",
            onStep: { model.shiftCalendarRange($0) },
            onToday: { model.selectCalendarToday() }
        ) {
            presentationMenu
        }
    }

    private var presentationMenu: some View {
        Menu {
            Picker("日历视图", selection: Binding(
                get: { model.calendarPresentation },
                set: { model.setCalendarPresentation($0) }
            )) {
                ForEach(CalendarPresentation.allCases) { presentation in
                    Label(presentation.title, systemImage: presentation.symbol)
                        .tag(presentation)
                        .accessibilityIdentifier("mobile-calendar-presentation-\(presentation.rawValue)")
                }
            }
            .pickerStyle(.inline)
        } label: {
            Image(systemName: model.calendarPresentation.symbol)
                .font(.body.weight(.medium))
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .help("日历视图")
        .accessibilityLabel("日历视图")
        .accessibilityValue(model.calendarPresentation.title)
        .accessibilityIdentifier("mobile-calendar-presentation")
    }
}

/// Count visible occurrences without allocating and sorting a task list for every cell.
/// Natural-date tasks span their full range; timed tasks only span their block.
enum MobileDayMarkers {
    static func counts(for tasks: [TaskItem], days: [Date], calendar: Calendar) -> [Date: Int] {
        guard let first = days.first, let last = days.last else { return [:] }
        var counts: [Date: Int] = [:]
        for task in tasks {
            if let block = task.timeBlock {
                guard let anchor = KshiftDate.date(from: task.timeBlockDate, calendar: calendar) else { continue }
                let start = calendar.startOfDay(for: anchor)
                let end = block.startMinute + block.durationMinutes
                let midnight = PlannerCalendarTimeLayout.minutesPerDay
                if start >= first, start <= last, min(end, midnight) > block.startMinute {
                    counts[start, default: 0] += 1
                }
                if end > midnight, let next = calendar.date(byAdding: .day, value: 1, to: start),
                   next >= first, next <= last {
                    counts[next, default: 0] += 1
                }
            } else if let span = PlannerCalendarTimeLayout.naturalRange(for: task, calendar: calendar),
                      span.end >= first, span.start <= last {
                for day in days where day >= span.start && day <= span.end {
                    counts[day, default: 0] += 1
                }
            }
        }
        return counts
    }
}

/// A swipeable list keeps the selected day's agenda reachable at short heights.
struct MobileMonthAgenda: View {
    @ObservedObject var model: AppModel
    @Environment(\.locale) private var locale
    let calendar: Calendar
    let prefix: String
    let openDay: () -> Void

    var body: some View {
        let days = PlannerCalendarLayout.compactDisplayedDays(for: model.selectedDate, calendar: calendar)
        let counts = MobileDayMarkers.counts(
            for: model.filteredTasks, days: days.map(\.date), calendar: calendar
        )
        let selected = PlannerCalendarTimeLayout.occurrences(
            on: model.selectedDate, from: model.filteredTasks, calendar: calendar
        )
        List {
            Section {
                // Keep weekday labels and day cells in separate identity scopes. The first
                // week shares dates with the labels and must not be reused as their views.
                VStack(spacing: 2) {
                    HStack(spacing: 0) {
                        ForEach(Array(days.prefix(7))) { day in
                            Text(day.date.formatted(Date.FormatStyle(locale: locale, timeZone: calendar.timeZone).weekday(.short)))
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                                .frame(maxWidth: .infinity)
                                .accessibilityHidden(true)
                        }
                    }
                    .padding(.bottom, 4)
                    ForEach(0..<(days.count / 7), id: \.self) { week in
                        HStack(spacing: 0) {
                            ForEach(days[(week * 7)..<((week + 1) * 7)]) { day in
                                dayButton(day, count: counts[day.date, default: 0])
                            }
                        }
                    }
                }
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.vertical, 12)
                .listRowInsets(EdgeInsets())
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("\(prefix)-month-grid")
            }
            Section {
                Button(action: openDay) {
                    HStack {
                        Text(model.selectedDate.formatted(
                            Date.FormatStyle(locale: locale, timeZone: calendar.timeZone).month().day().weekday()
                        ))
                        .font(.headline)
                        .foregroundStyle(.primary)
                        Spacer(minLength: 4)
                        Text("\(selected.count) 项")
                            .foregroundStyle(.secondary)
                            .fixedSize()
                        Image(systemName: "chevron.forward")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                    }
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("打开当日时间轴")
                .accessibilityIdentifier("mobile-\(prefix)-open-day")
                if selected.isEmpty {
                    Text("当天暂无任务").foregroundStyle(.secondary)
                }
                ForEach(selected) { occurrence in
                    MobileTaskRow(model: model, task: occurrence.task, metadataStyle: .list, sectionID: occurrence.dayKey)
                }
            }
        }
        .refreshable { await model.refresh() }
        .scrollDismissesKeyboard(.interactively)
        .accessibilityIdentifier("\(prefix)-month-view")
    }

    private func dayButton(_ day: PlannerCalendarGridDay, count: Int) -> some View {
        let selected = calendar.isDate(day.date, inSameDayAs: model.selectedDate)
        let today = calendar.isDate(day.date, inSameDayAs: model.projectToday)
        let dayKey = KshiftDate.isoString(from: day.date, calendar: calendar)
        let label = day.date.formatted(Date.FormatStyle(locale: locale, timeZone: calendar.timeZone).month().day().weekday())
        return Button {
            model.selectDate(day.date)
        } label: {
            VStack(spacing: 3) {
                Text("\(calendar.component(.day, from: day.date))")
                    .font(.body.monospacedDigit().weight(selected || today ? .bold : .regular))
                    .foregroundStyle(today && !selected ? Color.accentColor : (day.belongsToDisplayedMonth ? .primary : .secondary))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .frame(width: 36, height: 36)
                    .background(selected ? Color.accentColor.opacity(0.17) : Color.clear, in: Circle())
                    .overlay { if selected { Circle().strokeBorder(Color.accentColor, lineWidth: 2) } }
                Circle()
                    .fill(count == 0 ? Color.clear : Color.secondary)
                    .frame(width: 4, height: 4)
            }
            .frame(maxWidth: .infinity, minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(label)\(today ? "，今天" : "")，\(count) 项任务")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("\(prefix)-day-\(dayKey)")
        .dropDestination(for: String.self) { ids, _ in
            guard !model.isTaskReadOnly, let id = ids.first, model.task(withID: id) != nil else { return false }
            Task { await model.moveCalendarTask(taskID: id, toDate: day.date) }
            return true
        }
    }
}
