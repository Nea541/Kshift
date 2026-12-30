import SwiftUI

struct ProjectDatePickerPresentation: ViewModifier {
    @Environment(\.locale) private var locale
    let date: Date
    let calendar: Calendar
    let usesMacProjectCalendar: Bool
    var isPlaceholder = false

    // The native date area exposes a CFDate that VoiceOver can read in a
    // different time zone. With a string value it can omit the date entirely,
    // so also append the same project day to the native control's AX label.
    func body(content: Content) -> some View {
        let dateLabel = Self.dateLabel(date, calendar: calendar, locale: locale)
        let spokenDate = isPlaceholder ? Text("未设置；选择器显示 \(dateLabel)") : Text(verbatim: dateLabel)
        content
            .environment(\.timeZone, calendar.timeZone)
            .transformEnvironment(\.calendar) { pickerCalendar in
                if usesMacProjectCalendar { pickerCalendar = calendar }
            }
            .accessibilityValue(spokenDate, isEnabled: usesMacProjectCalendar)
            .accessibilityLabel(spokenDate, isEnabled: usesMacProjectCalendar)
    }

    static func dateLabel(_ date: Date, calendar: Calendar, locale: Locale) -> String {
        date.formatted(Date.FormatStyle(
            date: .long,
            time: .omitted,
            locale: locale,
            calendar: calendar,
            timeZone: calendar.timeZone
        ))
    }
}

struct KshiftProjectDatePickerButton: View {
    let title: String
    @Binding var selection: Date
    let calendar: Calendar
    let identifier: String
    var usesTouchMetrics = false

    @Environment(\.locale) private var locale
    @State private var isPresentingCalendar = false

    private var dateLabel: String {
        TaskEventSchedulePolicy.projectDateLabel(selection, calendar: calendar)
    }

    private var spokenDate: Text {
        Text(verbatim: ProjectDatePickerPresentation.dateLabel(
            selection,
            calendar: calendar,
            locale: locale
        ))
    }

    var body: some View {
        Button {
            isPresentingCalendar = true
        } label: {
            HStack(spacing: 5) {
                Text(dateLabel)
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 8)
            .frame(minHeight: usesTouchMetrics ? 44 : 30)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .contentShape(Rectangle())
        .accessibilityLabel(title)
        .accessibilityValue(spokenDate)
        .accessibilityHint("打开日历")
        .accessibilityIdentifier(identifier)
        .mobilePopover(
            isPresented: $isPresentingCalendar,
            title: title,
            attachmentAnchor: .rect(.bounds),
            arrowEdge: .bottom
        ) {
            MobileDateGrid(
                selection: $selection,
                calendar: calendar,
                identifier: "\(identifier)-calendar",
                onSelection: { isPresentingCalendar = false }
            ) {
                DatePicker(title, selection: $selection, displayedComponents: .date)
                    .datePickerStyle(.graphical)
                    .labelsHidden()
                    .modifier(ProjectDatePickerPresentation(
                        date: selection,
                        calendar: calendar,
                        usesMacProjectCalendar: true
                    ))
                    .environment(\.calendar, calendar)
                    .environment(\.timeZone, calendar.timeZone)
                    .padding(12)
                    .accessibilityIdentifier("\(identifier)-calendar")
                    .presentationCompactAdaptation(.popover)
            }
        }
        .onChange(of: selection) { _, _ in
            isPresentingCalendar = false
        }
    }
}
