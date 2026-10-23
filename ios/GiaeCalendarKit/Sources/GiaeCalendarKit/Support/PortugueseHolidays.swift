import Foundation

/// Portuguese public holidays, matching the `holidays` gem (`:pt`, national
/// region) the Rails app uses in `portuguese_holiday?`.
///
/// The gem reports 13 national holidays per year: ten fixed dates, Good
/// Friday, Easter Sunday and Corpus Christi. `GiaeCalendarKitTests` asserts
/// this implementation against the gem's own output for 2024...2032, so a
/// change here that diverges from Rails fails the suite.
public enum PortugueseHolidays {
    /// Every national holiday in `year`, ascending.
    public static func holidays(in year: Int) -> [Date] {
        let easter = easterSunday(year: year)
        let calendar = calendarUTC

        var days: [DateComponents] = [
            // New Year's Day
            DateComponents(year: year, month: 1, day: 1),
            // Freedom Day
            DateComponents(year: year, month: 4, day: 25),
            // Labour Day
            DateComponents(year: year, month: 5, day: 1),
            // Portugal Day
            DateComponents(year: year, month: 6, day: 10),
            // Assumption of Mary
            DateComponents(year: year, month: 8, day: 15),
            // Republic Day
            DateComponents(year: year, month: 10, day: 5),
            // All Saints
            DateComponents(year: year, month: 11, day: 1),
            // Restoration of Independence
            DateComponents(year: year, month: 12, day: 1),
            // Immaculate Conception
            DateComponents(year: year, month: 12, day: 8),
            // Christmas
            DateComponents(year: year, month: 12, day: 25),
        ]

        days.append(components(easter, offsetDays: -2))  // Good Friday
        days.append(components(easter, offsetDays: 0))   // Easter Sunday
        days.append(components(easter, offsetDays: 60))  // Corpus Christi

        return
            days
            .compactMap { calendar.date(from: $0) }
            .sorted()
    }

    /// Mirrors the Rails predicate `Holidays.on(date, :pt).any?`.
    public static func isHoliday(_ date: Date) -> Bool {
        let calendar = calendarUTC
        let day = calendar.startOfDay(for: date)
        return holidays(in: calendar.component(.year, from: day)).contains(day)
    }

    /// GIAE publishes tickets for some weekends and holidays anyway, so the
    /// scraper filters them out, exactly like `fetch_refeicoes_compra` does.
    public static func isSchoolClosure(_ date: Date) -> Bool {
        isWeekend(date) || isHoliday(date)
    }

    public static func isWeekend(_ date: Date) -> Bool {
        switch calendarUTC.component(.weekday, from: date) {
        case 1, 7: return true  // Sunday, Saturday
        default: return false
        }
    }

    // MARK: - Easter

    /// Anonymous Gregorian algorithm (Meeus/Jones/Butcher).
    public static func easterSunday(year: Int) -> Date {
        let a = year % 19
        let b = year / 100
        let c = year % 100
        let d = b / 4
        let e = b % 4
        let f = (b + 8) / 25
        let g = (b - f + 1) / 3
        let h = (19 * a + b - d - g + 15) % 30
        let i = c / 4
        let k = c % 4
        let l = (32 + 2 * e + 2 * i - h - k) % 7
        let m = (a + 11 * h + 22 * l) / 451
        let month = (h + l - 7 * m + 114) / 31
        let day = ((h + l - 7 * m + 114) % 31) + 1

        return calendarUTC.date(from: DateComponents(year: year, month: month, day: day))!
    }

    // MARK: - Helpers

    /// Calendar used for every date-only value in the kit. `Calendar` is a
    /// value type, so a `let` constant is safe to share across concurrency
    /// domains.
    private static let calendarUTC: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }()

    private static func components(_ date: Date, offsetDays: Int) -> DateComponents {
        var parts = calendarUTC.dateComponents([.year, .month, .day], from: date)
        parts.day! += offsetDays
        return parts
    }
}
