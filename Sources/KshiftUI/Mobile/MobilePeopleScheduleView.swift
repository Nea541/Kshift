import KshiftCore
import SwiftUI

struct MobilePeopleScheduleView: View {
    @ObservedObject var model: AppModel
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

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
                Divider().opacity(0.45)
            }
            content
        }
        .background(MobileGroupedPageBackground())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("mobile-people-schedule")
        .accessibilityLabel("人员排期，\(model.scheduleRangeTitle)")
    }

    private var navigationRow: some View {
        MobileGlassToolbar(identifier: "mobile-schedule-toolbar") {
            HStack(spacing: 0) {
                MobileRangeDatePickerButton(
                    title: model.scheduleRangeTitle,
                    selection: Binding(
                        get: { model.selectedDate },
                        set: { model.selectDate($0) }
                    ),
                    calendar: calendar,
                    identifier: "mobile-schedule-date-picker"
                )
                .frame(maxWidth: .infinity, alignment: .leading)

                stepButton(
                    systemImage: "chevron.left",
                    label: "上一周期",
                    identifier: "mobile-schedule-previous"
                ) {
                    model.moveSchedulePeriod(-1)
                }

                Button {
                    model.selectScheduleToday()
                } label: {
                    Text("今天")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("今天")
                .accessibilityIdentifier("mobile-schedule-today")

                stepButton(
                    systemImage: "chevron.right",
                    label: "下一周期",
                    identifier: "mobile-schedule-next"
                ) {
                    model.moveSchedulePeriod(1)
                }

                presentationMenu
            }
        }
    }

    private func stepButton(
        systemImage: String,
        label: String,
        identifier: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.subheadline.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityIdentifier(identifier)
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
            HStack(spacing: 3) {
                Text(model.schedulePresentation.title)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 6)
            .frame(minWidth: 68, minHeight: 44)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("排期形式")
            .accessibilityValue(model.schedulePresentation.title)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .layoutPriority(1)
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
                                .frame(width: 60)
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
                    .frame(width: 32, height: 32)
                    .background(isSelected ? Color.accentColor : Color.clear, in: Circle())
                Circle()
                    .fill(hasTasks ? (isToday ? Color.accentColor : Color.secondary.opacity(0.55)) : Color.clear)
                    .frame(width: 4, height: 4)
            }
            .frame(minHeight: 60)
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
        return ScrollView {
            LazyVStack(spacing: 12) {
                if rows.isEmpty {
                    timelineEmptyState
                } else {
                    ForEach(rows) { row in
                        personSection(row)
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 96)
        }
        .scrollIndicators(.visible)
        .accessibilityIdentifier("mobile-schedule-content-scroll")
    }

    private var timelineEmptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "calendar.badge.checkmark")
                .font(.title)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text("本期暂无排期")
                .font(.headline)
            Text("点击右下角 + 为新任务安排时间")
                .font(.footnote)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 48)
    }

    private func personSection(_ row: RuntimeScheduleRow) -> some View {
        let isCollapsed = model.collapsedSchedulePersonIDs.contains(row.id)
        let personName = row.person?.name ?? "未分配"
        let subtitle = personSubtitle(row)

        return MobileInsetSection {
            VStack(spacing: 0) {
                Button {
                    model.toggleSchedulePersonCollapsed(row.id)
                } label: {
                    HStack(spacing: 10) {
                        if let person = row.person {
                            PersonAvatar(person: person, size: 32)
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
                                .lineLimit(1)
                            Text(subtitle)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer(minLength: 8)

                        Image(systemName: isCollapsed ? "chevron.right" : "chevron.down")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 14)
                    .frame(minHeight: 56)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(personName)，\(subtitle)")
                .accessibilityValue(isCollapsed ? "已折叠" : "已展开")
                .accessibilityIdentifier("mobile-schedule-person-\(row.id)")

                if !isCollapsed {
                    if row.tasks.isEmpty {
                        MobileInsetDivider(leadingInset: 56)
                        Text("暂无任务")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                            .padding(.horizontal, 56)
                    } else {
                        ForEach(Array(row.tasks.enumerated()), id: \.element.id) { _, task in
                            MobileInsetDivider(leadingInset: 56)
                            MobileTaskRow(
                                model: model,
                                task: task,
                                metadataStyle: .schedule,
                                showsTrailingMenu: false
                            )
                        }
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
