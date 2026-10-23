import Foundation
import Testing

@testable import GiaeCalendarKit

@Suite("App settings")
struct AppSettingsTests {
    /// A fixed calendar so a timezone on the machine running the tests cannot
    /// decide whether a 21:00 boundary is inclusive.
    private func calendar(_ timeZone: String = "Europe/Lisbon") -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timeZone)!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int, _ minute: Int) -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        components.timeZone = calendar().timeZone
        return calendar().date(from: components)!
    }

    @Test("the next occurrence is later today when 21:00 has not passed")
    func nextOccurrenceToday() {
        let calendar = calendar()
        let now = date(2026, 9, 29, 9, 0)
        let due = NightlyRefreshSchedule.nextOccurrence(
            after: now, minutesFromMidnight: 21 * 60, calendar: calendar
        )
        #expect(due == date(2026, 9, 29, 21, 0))
    }

    @Test("the next occurrence rolls to tomorrow once 21:00 has passed")
    func nextOccurrenceTomorrow() {
        let calendar = calendar()
        let now = date(2026, 9, 29, 21, 30)
        let due = NightlyRefreshSchedule.nextOccurrence(
            after: now, minutesFromMidnight: 21 * 60, calendar: calendar
        )
        #expect(due == date(2026, 9, 30, 21, 0))
    }

    @Test("scheduling from exactly 21:00 asks for tomorrow, not the past")
    func nextOccurrenceIsStrictlyFuture() {
        let calendar = calendar()
        let now = date(2026, 9, 29, 21, 0)
        let due = NightlyRefreshSchedule.nextOccurrence(
            after: now, minutesFromMidnight: 21 * 60, calendar: calendar
        )
        #expect(due == date(2026, 9, 30, 21, 0))
        #expect(due > now)
    }

    @Test("a custom time is honoured")
    func honoursCustomTime() {
        let calendar = calendar()
        // Before 06:30, so it lands later the same day.
        #expect(
            NightlyRefreshSchedule.nextOccurrence(
                after: date(2026, 9, 29, 5, 15), minutesFromMidnight: 6 * 60 + 30, calendar: calendar
            ) == date(2026, 9, 29, 6, 30)
        )
        // After 06:30, so it rolls over.
        #expect(
            NightlyRefreshSchedule.nextOccurrence(
                after: date(2026, 9, 29, 7, 15), minutesFromMidnight: 6 * 60 + 30, calendar: calendar
            ) == date(2026, 9, 30, 6, 30)
        )
    }

    @Test("a refresh is overdue once the time has passed and none happened since")
    func overdueDetection() {
        let calendar = calendar()
        let due = date(2026, 9, 29, 21, 0)
        let minutes = 21 * 60

        func isOverdue(now: Date, last: Date?) -> Bool {
            NightlyRefreshSchedule.isOverdue(
                now: now, lastRefreshedAt: last, enabled: true,
                minutesFromMidnight: minutes, calendar: calendar
            )
        }

        // Never refreshed: due whenever the app is opened, including before the
        // configured time, so a first run fetches data instead of showing an
        // empty screen until 21:00.
        #expect(isOverdue(now: date(2026, 9, 29, 20, 59), last: nil))
        // Already refreshed after last night's 21:00, so this morning is fine.
        #expect(!isOverdue(now: date(2026, 9, 29, 9, 0), last: date(2026, 9, 28, 21, 10)))
        // After 21:00 with no refresh at all, it is due.
        #expect(isOverdue(now: date(2026, 9, 29, 21, 1), last: nil))
        // Already refreshed after 21:00, so not due again.
        #expect(!isOverdue(now: date(2026, 9, 29, 21, 5), last: date(2026, 9, 29, 21, 2)))
        // Refreshed earlier today, before the due time, so still due.
        #expect(isOverdue(now: date(2026, 9, 29, 21, 5), last: date(2026, 9, 29, 8, 0)))
        // Yesterday's refresh does not count for tonight.
        #expect(isOverdue(now: date(2026, 9, 29, 21, 5), last: date(2026, 9, 28, 21, 10)))
    }

    @Test("overdue is false when the nightly refresh is switched off")
    func neverOverdueWhenDisabled() {
        let calendar = calendar()
        #expect(
            !NightlyRefreshSchedule.isOverdue(
                now: date(2026, 9, 29, 23, 0), lastRefreshedAt: nil,
                enabled: false, minutesFromMidnight: 21 * 60, calendar: calendar
            )
        )
    }

    @Test("the nightly time survives a timezone change")
    func storedAsMinutesFromMidnight() {
        let suite = "AppSettingsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(AppSettings.nightlyMinutes(defaults: defaults) == 21 * 60)
        #expect(AppSettings.nightlyRefreshEnabled(defaults: defaults))

        defaults.set(6 * 60 + 30, forKey: AppSettings.Keys.nightlyRefreshMinutes)
        defaults.set(false, forKey: AppSettings.Keys.nightlyRefreshEnabled)

        // Read from a different timezone: the stored wall-clock time is intact.
        let other = calendar("America/New_York")
        let due = NightlyRefreshSchedule.nextOccurrence(
            after: Date(), minutesFromMidnight: AppSettings.nightlyMinutes(defaults: defaults),
            calendar: other
        )
        let parts = other.dateComponents([.hour, .minute], from: due)
        #expect(parts.hour == 6)
        #expect(parts.minute == 30)

        // An explicit "off" has to stick rather than fall back to the default.
        #expect(!AppSettings.nightlyRefreshEnabled(defaults: defaults))
    }

    @Test("an unknown stored theme falls back to following the system")
    func themeFallsBackToSystem() {
        let suite = "AppSettingsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }

        #expect(ThemePreference(defaults: defaults) == .system)
        defaults.set("sepia", forKey: AppSettings.Keys.theme)
        #expect(ThemePreference(defaults: defaults) == .system)

        ThemePreference.dark.persist(to: defaults)
        #expect(ThemePreference(defaults: defaults) == .dark)
    }
}
