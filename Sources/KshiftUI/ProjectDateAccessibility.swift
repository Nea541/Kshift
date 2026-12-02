import SwiftUI

struct ProjectDateAccessibility: ViewModifier {
    @Environment(\.locale) private var locale
    let date: Date
    let calendar: Calendar
    let isEnabled: Bool
    var isPlaceholder = false

    // NSDatePicker otherwise exposes a CFDate, which VoiceOver can read in a
    // different time zone. Keep the native control and replace only its AX value.
    func body(content: Content) -> some View {
        let dateLabel = Self.dateLabel(date, calendar: calendar, locale: locale)
        content.accessibilityValue(
            isPlaceholder ? Text("未设置；选择器显示 \(dateLabel)") : Text(verbatim: dateLabel),
            isEnabled: isEnabled
        )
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
