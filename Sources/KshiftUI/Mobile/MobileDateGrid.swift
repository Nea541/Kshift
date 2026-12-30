import KshiftCore
import SwiftUI

/// macOS can open a separate month chooser from a graphical DatePicker.
/// Keep browsing local until a day is chosen, including in the quick editor's draft.
struct MobileDateGrid<Native: View>: View {
    @Environment(\.usesMobileWindow) private var usesMobileWindow
    @Environment(\.locale) private var locale
    @Binding var selection: Date
    let calendar: Calendar
    let identifier: String
    var today: Date = .now
    var isPlaceholder = false
    var onSelection: (() -> Void)?
    @ViewBuilder var native: () -> Native

    @State private var browsingMonth: Date?
    @State private var choosingMonth = false

    private var month: Date {
        browsingMonth ?? PlannerCalendarLayout.monthStart(for: selection, calendar: calendar)
    }

    private var style: Date.FormatStyle {
        Date.FormatStyle(locale: locale, calendar: calendar, timeZone: calendar.timeZone)
    }

    var body: some View {
        if usesMobileWindow {
            VStack(spacing: 6) {
                HStack(spacing: 0) {
                    Button { choosingMonth.toggle() } label: {
                        HStack(spacing: 5) {
                            Text(month.formatted(choosingMonth ? style.year() : style.year().month(.wide)))
                                .font(.headline)
                                .multilineTextAlignment(.leading)
                                .fixedSize(horizontal: false, vertical: true)
                            Image(systemName: choosingMonth ? "chevron.up" : "chevron.down")
                                .font(.caption.weight(.semibold))
                                .accessibilityHidden(true)
                        }
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                    }
                    .accessibilityHint(choosingMonth ? "返回日期选择" : "跳转到其他月份")
                    .accessibilityIdentifier("\(identifier)-jump")
                    Spacer(minLength: 4)
                    Button { choose(today) } label: {
                        Text("今天").fixedSize().frame(minWidth: 44, minHeight: 44).contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("\(identifier)-today")
                    step(-1)
                    step(1)
                }
                .foregroundStyle(Color.accentColor)
                if choosingMonth {
                    monthChoices
                } else {
                    days
                }
            }
            .buttonStyle(.plain)
            .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier(identifier)
        } else {
            native()
        }
    }

    private func step(_ delta: Int) -> some View {
        Button {
            browsingMonth = calendar.date(byAdding: choosingMonth ? .year : .month, value: delta, to: month)
        } label: {
            Image(systemName: delta < 0 ? "chevron.backward" : "chevron.forward")
                .font(.body.weight(.semibold))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(choosingMonth ? (delta < 0 ? "上一年" : "下一年") : (delta < 0 ? "上个月" : "下个月"))
        .accessibilityIdentifier("\(identifier)-\(delta < 0 ? "previous" : "next")")
    }

    private var monthChoices: some View {
        let months = PeopleScheduleCalendarLayout.monthStarts(inYearContaining: month, calendar: calendar)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
            ForEach(months, id: \.self) { date in
                let active = calendar.isDate(date, equalTo: month, toGranularity: .month)
                Button {
                    browsingMonth = date
                    choosingMonth = false
                } label: {
                    Text(date.formatted(style.month(.abbreviated)))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(active ? Color.accentColor.opacity(0.15) : .clear, in: Capsule())
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(date.formatted(style.year().month(.wide)))
                .accessibilityAddTraits(active ? .isSelected : [])
                .accessibilityIdentifier("\(identifier)-month-\(calendar.component(.month, from: date))")
            }
        }
    }

    private var days: some View {
        let dates = PlannerCalendarLayout.compactDisplayedDays(for: month, calendar: calendar)
        return VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(dates.prefix(7)) { day in
                    Text(day.date.formatted(style.weekday(.short)))
                        .font(.caption.weight(.medium))
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .frame(maxWidth: .infinity)
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            ForEach(0..<(dates.count / 7), id: \.self) { week in
                HStack(spacing: 0) {
                    ForEach(dates[(week * 7)..<((week + 1) * 7)]) { day in
                        dayButton(day)
                    }
                }
            }
        }
    }

    private func dayButton(_ day: PlannerCalendarGridDay) -> some View {
        let selected = !isPlaceholder && calendar.isDate(day.date, inSameDayAs: selection)
        let current = calendar.isDate(day.date, inSameDayAs: today)
        let label = day.date.formatted(style.year().month(.wide).day().weekday(.wide))
        return Button { choose(day.date) } label: {
            Text("\(calendar.component(.day, from: day.date))")
                .font(.body.monospacedDigit().weight(current || selected ? .bold : .regular))
                .foregroundStyle(current ? Color.accentColor : (day.belongsToDisplayedMonth ? .primary : .secondary))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(width: 36, height: 36)
                .background(selected ? Color.accentColor.opacity(0.16) : .clear, in: Circle())
                .overlay { if selected { Circle().strokeBorder(Color.accentColor, lineWidth: 2) } }
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel(current ? "\(label)，今天" : label)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("\(identifier)-day-\(KshiftDate.isoString(from: day.date, calendar: calendar))")
    }

    private func choose(_ date: Date) {
        browsingMonth = nil
        choosingMonth = false
        selection = calendar.startOfDay(for: date)
        onSelection?()
    }
}
