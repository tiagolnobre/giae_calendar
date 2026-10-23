import Foundation

/// One cell of the month grid, the same flags the Rails `calendars#show` view
/// builds per day.
public struct CalendarDay: Sendable, Identifiable, Equatable {
    public let date: Date
    public let ticket: MealTicket?
    public let isInMonth: Bool
    public let isToday: Bool

    public var id: Date { date }

    public init(date: Date, ticket: MealTicket?, isInMonth: Bool, isToday: Bool) {
        self.date = date
        self.ticket = ticket
        self.isInMonth = isInMonth
        self.isToday = isToday
    }

    public var dayNumber: Int {
        GiaeClient.defaultCalendar.component(.day, from: date)
    }

    public var isWeekend: Bool {
        PortugueseHolidays.isWeekend(date)
    }

    public var isHoliday: Bool {
        PortugueseHolidays.isHoliday(date)
    }

    /// The Rails grid greys out weekends, national holidays and days outside the
    /// displayed month.
    public var isMuted: Bool {
        !isInMonth || isWeekend || isHoliday
    }

    /// A dot is drawn only on a day with a ticket, matching `bought`.
    public var showsTicket: Bool {
        ticket != nil
    }

    public var dishType: DishType? {
        ticket?.dishType
    }

    public var isBought: Bool {
        ticket?.bought ?? false
    }
}

/// Builds the month grid from stored tickets.
public struct CalendarMonthBuilder: Sendable {
    private let calendar: Calendar

    /// The Rails grid starts on Monday: the weekday header row is
    /// `t("days.mon") ... t("days.sun")`.
    public init(calendar: Calendar = GiaeClient.defaultCalendar) {
        var calendar = calendar
        calendar.firstWeekday = 2
        self.calendar = calendar
    }

    public func build(
        month: MonthWindow,
        tickets: [MealTicket],
        today: Date = Date()
    ) -> [CalendarDay] {
        let byDate = Dictionary(
            uniqueKeysWithValues: tickets.map { (calendar.startOfDay(for: $0.date), $0) }
        )
        let startOfToday = calendar.startOfDay(for: today)

        return month.days.map { day in
            let dayStart = calendar.startOfDay(for: day)
            return CalendarDay(
                date: dayStart,
                ticket: byDate[dayStart],
                isInMonth: true,
                isToday: dayStart == startOfToday
            )
        }
    }

    /// The six-week grid the view renders, padded with the neighbouring months
    /// so every row has seven cells.
    public func buildWeeks(
        month: MonthWindow,
        tickets: [MealTicket],
        today: Date = Date()
    ) -> [[CalendarDay]] {
        let days = build(month: month, tickets: tickets, today: today)
        guard let first = days.first else { return [] }

        // `weekday` is 1 = Sunday ... 7 = Saturday and `firstWeekday` is 2
        // (Monday), so the difference is the number of leading pad cells.
        let leading = max(0, calendar.component(.weekday, from: first.date) - calendar.firstWeekday)
        let padded = leading > 0 ? padding(before: first, count: leading) + days : days

        // Pad the tail as well: the last row must also be seven cells so the
        // grid does not reflow as months change.
        var cells = padded
        if let last = padded.last {
            let remainder = padded.count % 7
            if remainder != 0 {
                cells += padding(after: last, count: 7 - remainder)
            }
        }

        return stride(from: 0, to: cells.count, by: 7).map {
            Array(cells[$0..<min($0 + 7, cells.count)])
        }
    }

    private func padding(after day: CalendarDay, count: Int) -> [CalendarDay] {
        (0..<count).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: offset + 1, to: day.date) else {
                return nil
            }
            return CalendarDay(date: date, ticket: nil, isInMonth: false, isToday: false)
        }
    }

    private func padding(before day: CalendarDay, count: Int) -> [CalendarDay] {
        (1...count).compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: day.date) else {
                return nil
            }
            return CalendarDay(date: date, ticket: nil, isInMonth: false, isToday: false)
        }
        .reversed()
    }
}
