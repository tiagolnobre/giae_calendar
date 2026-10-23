import Foundation

/// Persistence contract for the calendar slice.
///
/// The sync engine talks to this instead of SwiftData directly, which keeps the
/// refresh logic testable in memory and leaves `SwiftDataMealStore` as a thin
/// adapter. The child is identified by a UUID because the Rails app is
/// multi-user while this one is on-device.
public protocol MealStore: Sendable {
    func upsertTickets(_ tickets: [MealTicket], for childID: UUID) async throws
    func upsertDetails(_ details: [MealDetail], for childID: UUID) async throws
    func appendBalance(_ cents: Int, for childID: UUID) async throws
    func markRefreshed(_ date: Date, for childID: UUID) async throws

    /// Writes the name, school and photo `fetch_info` returns.
    ///
    /// A nil argument leaves that field alone, because GIAE omits fields it has
    /// nothing for and a blank should not wipe a value already stored.
    func updateChildProfile(
        displayName: String?,
        schoolName: String?,
        photoData: Data?,
        for childID: UUID
    ) async throws

    func tickets(for childID: UUID, in month: MonthWindow) async throws -> [MealTicket]
    func details(for childID: UUID, on date: Date) async throws -> [MealDetail]
    func latestBalance(for childID: UUID) async throws -> Int?
}

/// A calendar month, e.g. September 2026.
public struct MonthWindow: Sendable, Hashable {
    public let year: Int
    public let month: Int

    public init(year: Int, month: Int) {
        self.year = year
        self.month = month
    }

    public init(date: Date, calendar: Calendar = GiaeClient.defaultCalendar) {
        let components = calendar.dateComponents([.year, .month], from: date)
        self.year = components.year ?? 1970
        self.month = components.month ?? 1
    }

    public static func current(_ date: Date = Date(), calendar: Calendar = GiaeClient.defaultCalendar) -> MonthWindow {
        MonthWindow(date: date, calendar: calendar)
    }

    public var startDate: Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = 1
        return GiaeClient.defaultCalendar.date(from: components)!
    }

    public var endDate: Date {
        let start = startDate
        return GiaeClient.defaultCalendar.date(byAdding: DateComponents(month: 1, day: -1), to: start)!
    }

    /// Every day of the month, which is what the grid renders.
    public var days: [Date] {
        var result: [Date] = []
        var cursor = startDate
        while cursor <= endDate {
            result.append(cursor)
            guard let next = GiaeClient.defaultCalendar.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        return result
    }

    public func adding(months: Int) -> MonthWindow {
        guard let shifted = GiaeClient.defaultCalendar.date(byAdding: .month, value: months, to: startDate) else {
            return self
        }
        return MonthWindow(date: shifted)
    }

    /// "September 2026", for the grid title.
    public var title: String {
        let formatter = DateFormatter()
        formatter.calendar = GiaeClient.defaultCalendar
        formatter.timeZone = GiaeClient.defaultCalendar.timeZone
        formatter.locale = Locale(identifier: "en_US")
        formatter.dateFormat = "MMMM yyyy"
        return formatter.string(from: startDate)
    }
}

/// Formats cents the way the Rails layout does:
/// `number_to_currency(cents / 100.0, unit: "€", separator: ",", delimiter: ".")`,
/// so "14,31 €" and "1.000,00 €".
public enum BalanceFormatter {
    public static func string(cents: Int) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        // Rails passes separator/delimiter explicitly, so the result does not
        // depend on the locale. A pt_PT NumberFormatter silently ignores an
        // overridden grouping separator, hence the POSIX base here.
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.decimalSeparator = ","
        formatter.groupingSeparator = "."
        formatter.usesGroupingSeparator = true
        formatter.groupingSize = 3
        formatter.minimumFractionDigits = 2
        formatter.maximumFractionDigits = 2
        let value = NSDecimalNumber(value: cents).dividing(by: 100)
        return "\(formatter.string(from: value) ?? "0,00") €"
    }
}
