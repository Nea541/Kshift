import SwiftUI

public enum KshiftAppearancePreferences {
    public static let languageKey = "kshift.appearance.language"
    public static let themeModeKey = "kshift.appearance.themeMode"
    public static let accentColorKey = "kshift.appearance.accentColor"
}

public enum KshiftAppLanguage: String, CaseIterable, Identifiable, Sendable {
    case system
    case simplifiedChinese = "zh-Hans"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: "跟随系统"
        case .simplifiedChinese: "简体中文"
        }
    }

    public var locale: Locale? {
        switch self {
        case .system: nil
        case .simplifiedChinese: Locale(identifier: "zh-Hans")
        }
    }
}

public enum KshiftThemeMode: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
    }

    public var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}

public enum KshiftAccentColor: String, CaseIterable, Identifiable, Sendable {
    case system
    case blue
    case purple
    case pink
    case orange
    case green

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .system: "系统动态"
        case .blue: "蓝色"
        case .purple: "紫色"
        case .pink: "粉色"
        case .orange: "橙色"
        case .green: "绿色"
        }
    }

    public var color: Color? {
        switch self {
        case .system: nil
        case .blue: .blue
        case .purple: .purple
        case .pink: .pink
        case .orange: .orange
        case .green: .green
        }
    }
}
