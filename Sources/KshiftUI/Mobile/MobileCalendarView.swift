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
        .overlay {
            if sections.isEmpty {
                MobileEmptyState(model: model, title: "这 14 天暂无任务", symbol: "calendar.badge.checkmark")
                    .accessibilityIdentifier("mobile-calendar-list-empty")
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
        MobileDateNavigation(
            title: model.calendarRangeTitle,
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
            Image(systemName: model.calendarPresentation.symbol)
                .font(.body.weight(.medium))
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
