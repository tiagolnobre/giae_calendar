import GiaeCalendarKit
import SwiftUI

/// The month grid, mirroring `calendars/show.html.erb`: a Monday-first header
/// row, muted weekends/holidays, and a ticket dot per school day.
struct MonthCard: View {
    let title: String
    let showsTodayChip: Bool
    let weeks: [[CalendarDay]]
    let isSelectedDay: (CalendarDay) -> Bool
    let onPreviousMonth: () -> Void
    let onNextMonth: () -> Void
    let onToday: () -> Void
    let onSelectDay: (CalendarDay) -> Void

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 1), count: 7)

    var body: some View {
        VStack(spacing: 0) {
            header

            LazyVGrid(columns: columns, spacing: 1) {
                ForEach(Self.weekdaySymbols, id: \.self) { symbol in
                    Text(symbol)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .textCase(.uppercase)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(Color(.secondarySystemGroupedBackground))
                }

                ForEach(weeks.flatMap { $0 }) { day in
                    DayCell(day: day, isSelected: isSelectedDay(day))
                        .contentShape(Rectangle())
                        .onTapGesture { onSelectDay(day) }
                }
            }
            .background(Color(.separator))
        }
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: .black.opacity(0.05), radius: 4, y: 1)
    }

    private var header: some View {
        HStack {
            Button(action: onPreviousMonth) {
                Image(systemName: "chevron.left")
            }
            .accessibilityLabel("Previous month")

            Spacer()

            HStack(spacing: 8) {
                Text(title)
                    .font(.headline)
                if showsTodayChip {
                    Button("Today", action: onToday)
                        .font(.caption2.weight(.semibold))
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                }
            }

            Spacer()

            Button(action: onNextMonth) {
                Image(systemName: "chevron.right")
            }
            .accessibilityLabel("Next month")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Color(.secondarySystemGroupedBackground))
    }

    /// Monday first, matching the Rails weekday header order.
    static let weekdaySymbols = ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"]
}

private struct DayCell: View {
    let day: CalendarDay
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 2) {
            if day.showsTicket {
                ZStack(alignment: .topTrailing) {
                    Circle()
                        .fill(day.isBought ? Color.bought : Color.notBought)
                        .frame(width: 30, height: 30)
                        .overlay {
                            Text("\(day.dayNumber)")
                                .font(.footnote.weight(.medium))
                                .foregroundStyle(day.isBought ? .white : Color(red: 0.23, green: 0.25, blue: 0.32))
                        }
                    if day.dishType != nil {
                        Image(systemName: day.dishType == .fish ? "fish" : "fork.knife")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(2)
                            .background(Circle().fill(Color.boughtDark))
                            .offset(x: 4, y: -4)
                    }
                }
            } else {
                Text("\(day.dayNumber)")
                    .font(.footnote)
                    .foregroundStyle(day.isMuted ? .tertiary : .primary)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 44)
        .background(isSelected ? Color.accentColor.opacity(0.15) : Color.clear)
        .overlay {
            if day.isToday && !day.showsTicket {
                RoundedRectangle(cornerRadius: 8)
                    .strokeBorder(Color.accentColor, lineWidth: 1.5)
                    .padding(4)
            }
        }
    }
}

/// Legend and links from the bottom of the Rails calendar page.
struct CalendarLegend: View {
    var body: some View {
        HStack {
            HStack(spacing: 12) {
                legendDot(color: .bought, label: "Bought")
                legendDot(color: .notBought, label: "Not bought")
            }
            Spacer()
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    private func legendDot(color: Color, label: String) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 10, height: 10)
            Text(label)
        }
    }
}

extension Color {
    /// `#5DD3B6` from the Rails day cell style.
    static let bought = Color(red: 0.365, green: 0.827, blue: 0.714)
    static let boughtDark = Color(red: 0.18, green: 0.55, blue: 0.48)
    /// `#D1D5DB` from the not-bought day cell.
    static let notBought = Color(red: 0.82, green: 0.835, blue: 0.859)
}
