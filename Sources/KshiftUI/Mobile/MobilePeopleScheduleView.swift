import KshiftCore
import SwiftUI

struct MobilePeopleScheduleView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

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
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mobile-people-schedule")
        .accessibilityLabel("人员排期，\(model.scheduleRangeTitle)")
    }

    private var navigationRow: some View {
        MobileDateNavigation(
            title: model.scheduleRangeTitle,
            range: model.scheduleDays,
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
        Menu {
            Section("排期形式") {
                ForEach(PeopleSchedulePresentation.allCases) { presentation in
                    Button {
                        model.setSchedulePresentation(presentation)
                    } label: {
                        Label(
                            "\(presentation.title)\(model.schedulePresentation == presentation ? " ✓" : "")",
                            systemImage: presentation.symbol
                        )
                    }
                    .accessibilityIdentifier("mobile-schedule-presentation-\(presentation.rawValue)")
                }
            }

            if model.schedulePresentation.usesSchedulePeriod {
                Section("周期") {
                    ForEach(SchedulePeriod.allCases) { period in
                        Button {
                            model.setSchedulePeriod(period)
                        } label: {
                            Label(
                                "\(period.title)\(model.schedulePeriod == period ? " ✓" : "")",
                                systemImage: period == .week ? "calendar" : "calendar.circle"
                            )
                        }
                        .accessibilityIdentifier("mobile-schedule-period-\(period.rawValue)")
                    }
                }
            }
        } label: {
            Image(systemName: model.schedulePresentation.symbol)
                .font(.body.weight(.medium))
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
        return Group {
            if dynamicTypeSize.isAccessibilitySize {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(days, id: \.self) { day in
                            dateCell(day)
                                .frame(minWidth: max(dayDiameter, 60))
                        }
                    }
                    .padding(.horizontal, 8)
                }
            } else {
                HStack(spacing: 0) {
                    ForEach(days, id: \.self) { day in
                        dateCell(day)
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

    private func dateCell(_ day: Date) -> some View {
        let isSelected = calendar.isDate(day, inSameDayAs: model.selectedDate)
        let isToday = calendar.isDate(day, inSameDayAs: model.projectToday)
        let hasTasks = !PlannerCalendarTimeLayout.occurrences(
            on: day,
            from: model.filteredTasks,
            calendar: calendar
        ).isEmpty
        let weekday = day.formatted(
            Date.FormatStyle(timeZone: model.projectTimeZone).weekday(.short)
        )
        let dayNumber = calendar.component(.day, from: day)
        let weekdayColor: Color = isToday ? .accentColor : .secondary
        let numberColor: Color = isSelected ? .white : (isToday ? .accentColor : .primary)

        return Button {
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
                    .background(isSelected ? Color.accentColor : Color.clear, in: Circle())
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
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("mobile-schedule-day-\(KshiftDate.isoString(from: day, calendar: calendar))")
    }

    @ViewBuilder
    private var content: some View {
        if model.schedulePresentation.isCalendarStyle {
            PeopleScheduleCalendarContentView(model: model, showsContextHeader: false)
        } else {
            timelineList
        }
    }

    private var timelineList: some View {
        let rows = model.runtimeScheduleRows()
        return List {
            ForEach(rows) { row in
                personSection(row)
            }
        }
        .overlay {
            if rows.isEmpty {
                MobileEmptyState(model: model, title: "本期暂无排期", symbol: "calendar.badge.checkmark")
            }
        }
        .accessibilityIdentifier("mobile-schedule-content-scroll")
    }

    private func personSection(_ row: RuntimeScheduleRow) -> some View {
        let isCollapsed = model.collapsedSchedulePersonIDs.contains(row.id)
        let personName = row.person?.name ?? "未分配"
        let subtitle = personSubtitle(row)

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
                if row.tasks.isEmpty {
                    Text("暂无任务")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(row.tasks) { task in
                        MobileTaskRow(model: model, task: task, metadataStyle: .schedule, sectionID: row.id)
                    }
                }
            }
        }
    }

    private func personSubtitle(_ row: RuntimeScheduleRow) -> String {
        let taskCount = row.tasks.count
        if let role = row.person?.role.title {
            return "\(role) · \(taskCount) 项任务"
        }
        return "\(taskCount) 项任务"
    }
}
