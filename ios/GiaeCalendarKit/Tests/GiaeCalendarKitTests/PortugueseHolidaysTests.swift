import Foundation
import Testing

@testable import GiaeCalendarKit

/// The reference file was produced by the Rails app's own `holidays` gem:
///
/// ```sh
/// bundle exec ruby -e 'require "holidays"; ... Holidays.on(d, :pt) ...'
/// ```
///
/// Regenerate it with `ios/scripts/refresh_holiday_fixture.sh` after changing
/// the gem version, so the parity claim stays honest.
struct HolidaysParityTests {
    @Test("matches the holidays gem for 2024...2032")
    func matchesGemOutput() throws {
        let reference = try HolidayFixture.load()

        for (year, expected) in reference.sorted(by: { $0.key < $1.key }) {
            let actual = PortugueseHolidays.holidays(in: year).map {
                HolidayFixture.isoFormatter.string(from: $0)
            }
            #expect(
                actual == expected,
                "\(year) drifted from the holidays gem.\n  expected: \(expected)\n  actual:   \(actual)"
            )
            #expect(actual.count == 13, "\(year) should have 13 national holidays")
        }
    }

    @Test("isHoliday matches the gem per day")
    func isHolidayAgreesPerDay() throws {
        let reference = try HolidayFixture.load()
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!

        for (year, days) in reference {
            let expected = Set(days)
            var day = DateComponents(calendar: calendar, year: year, month: 1, day: 1) .date!
            let last = DateComponents(calendar: calendar, year: year, month: 12, day: 31).date!
            while day <= last {
                let iso = HolidayFixture.isoFormatter.string(from: day)
                #expect(
                    PortugueseHolidays.isHoliday(day) == expected.contains(iso),
                    "isHoliday(\(iso)) disagreed with the gem"
                )
                day = try #require(calendar.date(byAdding: .day, value: 1, to: day))
            }
        }
    }

    @Test("Corpus Christi is 60 days after Easter")
    func corpusChristi() throws {
        let easter = PortugueseHolidays.easterSunday(year: 2026)
        let corpus = try #require(
            PortugueseHolidays.holidays(in: 2026).first {
                HolidayFixture.isoFormatter.string(from: $0) == "2026-06-04"
            }
        )
        #expect(corpus.timeIntervalSince(easter) == 60 * 86_400)
    }
}

/// Loads `Fixtures/pt_holidays_2024_2032.json`.
enum HolidayFixture {
    static let isoFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = TimeZone(identifier: "UTC")
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()

    static func load() throws -> [Int: [String]] {
        // `Package.swift` declares `.copy("Fixtures")`, so the bundle keeps the
        // directory and the file sits one level down.
        let url = try #require(
            Bundle.module
                .url(forResource: "Fixtures/pt_holidays_2024_2032", withExtension: "json")
                ?? Bundle.module
                    .url(forResource: "pt_holidays_2024_2032", withExtension: "json")
        )
        let data = try Data(contentsOf: url)
        return try JSONDecoder().decode([Int: [String]].self, from: data)
    }
}
