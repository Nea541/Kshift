import Foundation

public struct KshiftUpdatePreferences {
    public static let automaticallyChecksKey = "kshift.update.automaticallyChecksForUpdates"
    public static let lastCheckedAtKey = "kshift.update.lastCheckedAt"
    public static let pendingUpdateVersionKey = "kshift.update.pendingVersion"

    private let defaults: UserDefaults

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public var automaticallyChecksForUpdates: Bool {
        get { defaults.object(forKey: Self.automaticallyChecksKey) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Self.automaticallyChecksKey) }
    }

    public var lastCheckedAt: Date? {
        get {
            guard defaults.object(forKey: Self.lastCheckedAtKey) != nil else { return nil }
            let interval = defaults.double(forKey: Self.lastCheckedAtKey)
            return interval > 0 ? Date(timeIntervalSince1970: interval) : nil
        }
        nonmutating set {
            if let newValue {
                defaults.set(newValue.timeIntervalSince1970, forKey: Self.lastCheckedAtKey)
            } else {
                defaults.removeObject(forKey: Self.lastCheckedAtKey)
            }
        }
    }

    public var pendingUpdateVersion: String? {
        get { defaults.string(forKey: Self.pendingUpdateVersionKey) }
        nonmutating set {
            if let newValue {
                defaults.set(newValue, forKey: Self.pendingUpdateVersionKey)
            } else {
                defaults.removeObject(forKey: Self.pendingUpdateVersionKey)
            }
        }
    }
}
