import KshiftCore
import SwiftUI

struct MobilePeopleScheduleView: View {
    @ObservedObject var model: AppModel
    @Environment(\.locale) private var locale
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var focusDay = false

    @ScaledMetric(relativeTo: .body) private var dayDiameter: CGFloat = 32

    private var calendar: Calendar { model.projectCalendar }
    private var usesTimelineList: Bool {
        model.schedulePresentation == .timeline || model.schedulePresentation == .matrix
    }
    private var usesDateStrip: Bool {
        usesTimelineList && model.schedulePeriod == .week
    }

    var body: some View {
        VStack(spacing: 0) {
            navigationRow
            if usesDateStrip {
                dateStrip
            }
            content
        }
        .background(MobileGroupedPageBackground())
        .onChange(of: model.schedulePeriod) { focusDay = false }
        .onChange(of: model.schedulePresentation) { focusDay = false }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mobile-people-schedule")
        .accessibilityLabel("人员排期，\(model.scheduleRangeTitle)")
    }

    private var navigationRow: some View {
        MobileDateNavigation(
            title: model.schedulePresentation == .month
                ? model.selectedDate.formatted(Date.FormatStyle(locale: locale, timeZone: calendar.timeZone).year().month(.wide))
                : model.scheduleRangeTitle,
            range: model.scheduleDays,
            today: model.projectToday,
            selection: Binding(get: { model.selectedDate }, set: { model.selectDate($0) }),
            calendar: calendar,
            identifier: "mobile-schedule",
            onStep: { model.moveSchedulePeriod($0) },
            onToday: { model.selectScheduleToday() }
        ) {
            presentationMenu
        }
    }

    private var presentationMenu: some View {
        MobileMenu("排期形式") {
            Section("排期形式") {
                MobilePicker("排期形式", selection: Binding(
                    get: { model.schedulePresentation },
                    set: { model.setSchedulePresentation($0) }
                )) {
                    ForEach(PeopleSchedulePresentation.allCases) { presentation in
                        Label(presentation.title, systemImage: presentation.symbol)
                            .tag(presentation)
                            .accessibilityIdentifier("mobile-schedule-presentation-\(presentation.rawValue)")
                    }
                }
                .pickerStyle(.inline)
            }

            if model.schedulePresentation.usesSchedulePeriod {
                Section("周期") {
                    MobilePicker("周期", selection: Binding(
                        get: { model.schedulePeriod },
                        set: { model.setSchedulePeriod($0) }
                    )) {
                        ForEach(SchedulePeriod.allCases) { period in
                            Label(period.title, systemImage: period == .week ? "calendar" : "calendar.circle")
                                .tag(period)
                                .accessibilityIdentifier("mobile-schedule-period-\(period.rawValue)")
                        }
                    }
                    .pickerStyle(.inline)
                }
            }
        } label: {
            Image(systemName: model.schedulePresentation.symbol)
                .font(.body.weight(.medium))
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .help("排期形式")
        .accessibilityLabel("排期形式")
        .accessibilityValue(model.schedulePresentation.title)
        .accessibilityIdentifier("mobile-schedule-presentation")
    }

    private var dateStrip: some View {
        let days = stripDays
        let counts = PlannerCalendarDayMarkers.counts(for: model.filteredTasks, days: days, calendar: calendar)
        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal) {
                        HStack(spacing: 4) {
                            ForEach(days, id: \.self) { day in
                                dateCell(day, hasTasks: counts[day] != nil)
                                    .frame(minWidth: max(dayDiameter, 60))
                                    .id(day)
                            }
                        }
                        .padding(.horizontal, 8)
                    }
                    .onChange(of: model.selectedDate, initial: true) {
                        proxy.scrollTo(calendar.startOfDay(for: model.selectedDate), anchor: .center)
                    }
                }
            } else {
                HStack(spacing: 0) {
                    ForEach(days, id: \.self) { day in
                        dateCell(day, hasTasks: counts[day] != nil)
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(.horizontal, 8)
            }
        }
        .padding(.vertical, 2)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mobile-schedule-date-strip")
    }

    private var stripDays: [Date] {
        if model.scheduleDays.count <= 7 {
            return model.scheduleDays
        }
        let start = PeopleScheduleLayout.weekStart(
            for: model.selectedDate,
            calendar: model.scheduleCalendar
        )
        return (0..<7).compactMap {
            PeopleScheduleLayout.dayStart(start, offsetBy: $0, calendar: model.scheduleCalendar)
        }
    }

    private func dateCell(_ day: Date, hasTasks: Bool) -> some View {
        let isSelected = calendar.isDate(day, inSameDayAs: model.selectedDate)
        let isToday = calendar.isDate(day, inSameDayAs: model.projectToday)
        let weekday = day.formatted(
            Date.FormatStyle(locale: locale, timeZone: model.projectTimeZone).weekday(.short)
        )
        let dayNumber = calendar.component(.day, from: day)
        let weekdayColor: Color = isToday ? .accentColor : .secondary
        let numberColor: Color = isToday && !isSelected ? .accentColor : .primary

        return Button {
            focusDay = !(isSelected && focusDay)
            model.selectDate(day)
        } label: {
            VStack(spacing: 3) {
                Text(weekday)
                    .font(.caption2.weight(isToday ? .semibold : .medium))
                    .foregroundStyle(weekdayColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text("\(dayNumber)")
                    .font(.body.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(numberColor)
                    .frame(width: dayDiameter, height: dayDiameter)
                    .background(isSelected ? Color.accentColor.opacity(0.17) : Color.clear, in: Circle())
                    .overlay { if isSelected { Circle().strokeBorder(Color.accentColor, lineWidth: 2) } }
                Circle()
                    .fill(hasTasks ? (isToday ? Color.accentColor : Color.secondary.opacity(0.55)) : Color.clear)
                    .frame(width: 4, height: 4)
            }
            .frame(minWidth: 44, maxWidth: .infinity, minHeight: 60)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(weekday)，\(dayNumber)日\(isToday ? "，今天" : "")\(hasTasks ? "，有任务" : "")")
        .accessibilityValue(isSelected ? "已选择" : "未选择")
        .accessibilityHint(isSelected && focusDay ? "再次轻点显示整周" : "显示这一天的人员排期")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("mobile-schedule-day-\(KshiftDate.isoString(from: day, calendar: calendar))")
    }

    @ViewBuilder
    private var content: some View {
        switch model.schedulePresentation {
        case .month:
            MobileMonthAgenda(model: model, calendar: model.scheduleCalendar, prefix: "schedule") {
                model.openScheduleDay(model.selectedDate)
            }
        case .week, .multiDay, .multiWeek, .agenda:
            dateGroups
        case .year, .day:
            PeopleScheduleCalendarContentView(model: model, showsContextHeader: false)
        case .timeline, .matrix:
            timelineList
        }
    }

    private var dateGroups: some View {
        let sections = PeopleScheduleCalendarLayout.agendaSections(
            for: model.filteredTasks, days: model.scheduleDays, calendar: calendar
        )
        return List {
            ForEach(sections) { section in
                let key = KshiftDate.isoString(from: section.date, calendar: calendar)
                Section {
                    Button {
                        model.openScheduleDay(section.date)
                    } label: {
                        HStack {
                            Text(section.date.formatted(
                                Date.FormatStyle(locale: locale, timeZone: model.projectTimeZone).month().day().weekday()
                            ))
                            .font(.headline)
                            Spacer()
                            Text("\(section.tasks.count) 项").foregroundStyle(.secondary)
                            Image(systemName: "chevron.forward").font(.footnote)
                        }
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("打开当日时间轴")
                    .accessibilityIdentifier("mobile-schedule-open-\(key)")
                    ForEach(section.tasks) { task in
                        MobileTaskRow(model: model, task: task, metadataStyle: .board, sectionID: key)
                    }
                }
            }
        }
        .accessibilityIdentifier("schedule-\(model.schedulePresentation.rawValue)-view")
        .overlay {
            if sections.isEmpty {
                MobileEmptyState(model: model, title: "本期暂无排期", symbol: "calendar.badge.checkmark")
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await model.refresh() }
    }

    private var timelineList: some View {
        let rows = model.runtimeScheduleRows()
        let dayIndex = focusDay && usesDateStrip
            ? stripDays.firstIndex { calendar.isDate($0, inSameDayAs: model.selectedDate) } : nil
        return List {
            if dayIndex != nil {
                Button {
                    focusDay = false
                } label: {
                    Label("显示整周", systemImage: "calendar")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
                .accessibilityIdentifier("mobile-schedule-show-week")
            }
            ForEach(rows) { row in
                personSection(row, tasks: dayIndex.map { row.tasks(onDayIndex: $0) } ?? row.tasks)
            }
        }
        .accessibilityIdentifier("mobile-schedule-content-scroll")
        .overlay {
            if rows.isEmpty {
                MobileEmptyState(model: model, title: "本期暂无排期", symbol: "calendar.badge.checkmark")
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .refreshable { await model.refresh() }
    }

    private func personSection(_ row: RuntimeScheduleRow, tasks: [TaskItem]) -> some View {
        let isCollapsed = model.collapsedSchedulePersonIDs.contains(row.id)
        let personName = row.person?.name ?? "未分配"
        let subtitle = personSubtitle(row, taskCount: tasks.count)

        return Section {
            Button {
                model.toggleSchedulePersonCollapsed(row.id)
            } label: {
                HStack(spacing: 10) {
                    if let person = row.person {
                        PersonAvatar(person: person, size: 32)
                            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    } else {
                        Image(systemName: "person.crop.circle.badge.questionmark")
                            .font(.title2)
                            .foregroundStyle(.secondary)
                            .frame(width: 32, height: 32)
                            .accessibilityHidden(true)
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        Text(personName)
                            .font(.headline)
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text(subtitle)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Spacer(minLength: 8)

                    Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .padding(.vertical, 6)
                .frame(minHeight: 56)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .multilineTextAlignment(.leading)
            .accessibilityLabel("\(personName)，\(subtitle)")
            .accessibilityValue(isCollapsed ? "已折叠" : "已展开")
            .accessibilityIdentifier("mobile-schedule-person-\(row.id)")

            if !isCollapsed {
                if tasks.isEmpty {
                    Text("暂无任务")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(tasks) { task in
                        MobileTaskRow(model: model, task: task, metadataStyle: .schedule, sectionID: row.id)
                    }
                }
            }
        }
    }

    private func personSubtitle(_ row: RuntimeScheduleRow, taskCount: Int) -> String {
        if let role = row.person?.role.title {
            return "\(role) · \(taskCount) 项任务"
        }
        return "\(taskCount) 项任务"
    }
}
