import SwiftUI

struct ProjectDateAccessibility: ViewModifier {
    @Environment(\.locale) private var locale
    let date: Date
    let calendar: Calendar
    let isEnabled: Bool
    var isPlaceholder = false

    // The native date area exposes a CFDate that VoiceOver can read in a
    // different time zone. With a string value it can omit the date entirely,
    // so also append the same project day to the native control's AX label.
    func body(content: Content) -> some View {
        let dateLabel = Self.dateLabel(date, calendar: calendar, locale: locale)
        let spokenDate = isPlaceholder ? Text("未设置；选择器显示 \(dateLabel)") : Text(verbatim: dateLabel)
        content
            .accessibilityValue(spokenDate, isEnabled: isEnabled)
            .accessibilityLabel(spokenDate, isEnabled: isEnabled)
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
