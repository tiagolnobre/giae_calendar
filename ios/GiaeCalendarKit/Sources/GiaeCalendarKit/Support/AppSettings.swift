import Foundation

/// The appearance the user picked, stored in `UserDefaults` rather than SwiftData
/// so it applies before the database is opened.
public enum ThemePreference: String, CaseIterable, Sendable, Identifiable {
    case system
    case light
    case dark

    public var id: String { rawValue }

    public init(defaults: UserDefaults = .standard) {
        self = ThemePreference(
            rawValue: defaults.string(forKey: AppSettings.Keys.theme) ?? ""
        ) ?? .system
    }

    public func persist(to defaults: UserDefaults = .standard) {
        defaults.set(rawValue, forKey: AppSettings.Keys.theme)
    }

    public var title: String {
        switch self {
        case .system: return "System"
        case .light: return "Light"
        case .dark: return "Dark"
        }
    }

    public var symbolName: String {
        switch self {
        case .system: return "circle.lefthalf.filled"
        case .light: return "sun.max"
        case .dark: return "moon"
        }
    }
}

/// When the app refreshes on its own, and the keys the two settings live under.
public enum AppSettings {
    public enum Keys {
        public static let theme = "settings.theme"
        public static let nightlyRefreshEnabled = "settings.nightlyRefresh.enabled"
        /// Minutes from midnight, so the preference survives a timezone change
        /// without storing a `Date` that silently means a different hour later.
        public static let nightlyRefreshMinutes = "settings.nightlyRefresh.minutesFromMidnight"
    }

    public static let defaultNightlyMinutes = 21 * 60

    public static func nightlyRefreshEnabled(defaults: UserDefaults = .standard) -> Bool {
        // Defaults to true only if the key is absent; once the user turns it off
        // the explicit false has to stick.
        guard defaults.object(forKey: Keys.nightlyRefreshEnabled) != nil else { return true }
        return defaults.bool(forKey: Keys.nightlyRefreshEnabled)
    }

    public static func nightlyMinutes(defaults: UserDefaults = .standard) -> Int {
        let stored = defaults.integer(forKey: Keys.nightlyRefreshMinutes)
        return stored == 0 ? defaultNightlyMinutes : stored
    }
}

/// The next moment a nightly refresh is due.
///
/// Kept in the Kit and free of `BGTaskScheduler` so the arithmetic is testable.
/// `BGTaskScheduler` treats an `earliestBeginDate` as "not before", so this
/// returns the *earliest acceptable* time and the system decides the rest.
public enum NightlyRefreshSchedule {
    /// The first occurrence of `minutesFromMidnight` strictly after `now`.
    public static func nextOccurrence(
        after now: Date,
        minutesFromMidnight: Int,
        calendar: Calendar
    ) -> Date {
        let startOfToday = calendar.startOfDay(for: now)
        let todayAtTime = calendar.date(
            byAdding: .minute,
            value: minutesFromMidnight,
            to: startOfToday
        ) ?? startOfToday

        // Strictly after, so scheduling from exactly 21:00 rolls to tomorrow
        // rather than asking for a moment that has already passed.
        if todayAtTime > now { return todayAtTime }

        return calendar.date(byAdding: .day, value: 1, to: todayAtTime) ?? todayAtTime
    }

    /// Whether a refresh is due: the most recent daily occurrence has passed and
    /// nothing has been refreshed at or after it.
    ///
    /// This is what makes the nightly refresh reliable in practice, because the
    /// system is free to delay or skip a `BGAppRefreshTask` entirely.
    ///
    /// A child that has never refreshed counts as due even before the configured
    /// time, because opening the app for the first time should fetch data rather
    /// than show an empty screen until 21:00.
    public static func isOverdue(
        now: Date,
        lastRefreshedAt: Date?,
        enabled: Bool,
        minutesFromMidnight: Int,
        calendar: Calendar
    ) -> Bool {
        guard enabled else { return false }

        let startOfToday = calendar.startOfDay(for: now)
        let todayAtTime = calendar.date(
            byAdding: .minute, value: minutesFromMidnight, to: startOfToday
        ) ?? startOfToday

        // The latest moment the daily refresh came due: today's time if it has
        // passed, otherwise yesterday's.
        let lastDue = todayAtTime <= now
            ? todayAtTime
            : (calendar.date(byAdding: .day, value: -1, to: todayAtTime) ?? todayAtTime)

        guard let lastRefreshedAt else { return true }
        return lastRefreshedAt < lastDue
    }
}
