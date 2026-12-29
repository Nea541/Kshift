import KshiftCore
import SwiftUI

struct MobileCalendarView: View {
    @ObservedObject var model: AppModel

    private var calendar: Calendar { model.projectCalendar }

    var body: some View {
        VStack(spacing: 0) {
            navigationRow
            Group {
                if model.calendarPresentation == .list {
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
        return ScrollView {
            if sections.isEmpty {
                ContentUnavailableView {
                    Label("未来 14 天暂无任务", systemImage: "calendar.badge.checkmark")
                } description: {
                    Text("点击右下角 + 新建任务")
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 72)
                .accessibilityIdentifier("mobile-calendar-list-empty")
            } else {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(sections) { section in
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(dayTitle(for: section.date))
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)

                                if calendar.isDate(section.date, inSameDayAs: model.projectToday) {
                                    Text("今天")
                                        .font(.footnote.weight(.semibold))
                                        .foregroundStyle(Color.accentColor)
                                }

                                Spacer(minLength: 8)

                                Text("\(section.entries.count)")
                                    .font(.footnote.weight(.medium).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.horizontal, 4)

                            MobileInsetSection {
                                VStack(spacing: 0) {
                                    ForEach(Array(section.entries.enumerated()), id: \.element.id) { index, entry in
                                        if index > 0 {
                                            MobileInsetDivider(leadingInset: 54)
                                        }
                                        MobileTaskRow(
                                            model: model,
                                            task: entry.task,
                                            metadataStyle: .list,
                                            showsTrailingMenu: false
                                        )
                                    }
                                }
                            }
                        }
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("mobile-calendar-list-section-\(section.dayKey)")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 96)
            }
        }
        .scrollIndicators(.visible)
        .accessibilityIdentifier("mobile-calendar-list-view")
        .accessibilityLabel("日历列表，\(model.calendarRangeTitle)")
    }

    private func dayTitle(for date: Date) -> String {
        date.formatted(
            Date.FormatStyle(timeZone: model.projectTimeZone)
                .month(.wide)
                .day()
                .weekday(.wide)
        )
    }

    private var navigationRow: some View {
        MobileGlassToolbar(identifier: "mobile-calendar-toolbar") {
            HStack(spacing: 0) {
                MobileRangeDatePickerButton(
                    title: model.calendarRangeTitle,
                    selection: Binding(
                        get: { model.selectedDate },
                        set: { model.selectDate($0) }
                    ),
                    calendar: calendar,
                    identifier: "mobile-calendar-date-picker"
                )
                .frame(maxWidth: .infinity, alignment: .leading)

                stepButton(
                    systemImage: "chevron.left",
                    label: "上一范围",
                    identifier: "mobile-calendar-previous"
                ) {
                    model.shiftCalendarRange(-1)
                }

                Button {
                    model.selectCalendarToday()
                } label: {
                    Text("今天")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.accentColor)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("今天")
                .accessibilityIdentifier("mobile-calendar-today")

                stepButton(
                    systemImage: "chevron.right",
                    label: "下一范围",
                    identifier: "mobile-calendar-next"
                ) {
                    model.shiftCalendarRange(1)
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
            ForEach(CalendarPresentation.allCases) { presentation in
                Button {
                    model.setCalendarPresentation(presentation)
                } label: {
                    HStack {
                        Label(presentation.title, systemImage: presentation.symbol)
                        if model.calendarPresentation == presentation {
                            Image(systemName: "checkmark")
                        }
                    }
                }
                .accessibilityIdentifier("mobile-calendar-presentation-\(presentation.rawValue)")
            }
        } label: {
            HStack(spacing: 3) {
                Text(model.calendarPresentation.title)
                    .font(.footnote.weight(.semibold))
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 6)
            .frame(minWidth: 62, minHeight: 44)
            .contentShape(Rectangle())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("日历视图")
            .accessibilityValue(model.calendarPresentation.title)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .layoutPriority(1)
        .help("日历视图")
        .accessibilityLabel("日历视图")
        .accessibilityValue(model.calendarPresentation.title)
        .accessibilityIdentifier("mobile-calendar-presentation")
    }
}
