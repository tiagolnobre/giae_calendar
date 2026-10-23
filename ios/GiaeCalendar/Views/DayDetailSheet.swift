import GiaeCalendarKit
import SwiftUI

/// "Today's Menu" card and the per-day sheet, both rendering the same
/// soup/main/vegetables/dessert/bread list as the Rails partial.
struct TodayMenuCard: View {
    let details: [MealDetail]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Today's Menu")
                .font(.headline)

            ForEach(details) { detail in
                VStack(alignment: .leading, spacing: 6) {
                    Text(detail.period)
                        .font(.subheadline.weight(.semibold))
                    MealDetailFields(detail: detail)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(Color(.secondarySystemGroupedBackground))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .shadow(color: .black.opacity(0.05), radius: 4, y: 1)
    }
}

struct DayDetailSheet: View {
    @Environment(\.dismiss) private var dismiss

    let date: Date
    let details: [MealDetail]
    let ticket: MealTicket?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if let ticket {
                        Label(
                            ticket.bought ? "Ticket bought" : "Ticket not bought",
                            systemImage: ticket.bought ? "checkmark.circle.fill" : "circle"
                        )
                        .font(.subheadline)
                        .foregroundStyle(ticket.bought ? Color.boughtDark : .secondary)
                    }

                    if details.isEmpty {
                        ContentUnavailableView(
                            "No information",
                            systemImage: "fork.knife",
                            description: Text("GIAE has no menu for this day.")
                        )
                    } else {
                        ForEach(details) { detail in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(detail.period)
                                    .font(.headline)
                                MealDetailFields(detail: detail)
                            }
                        }
                    }
                }
                .padding(16)
            }
            .navigationTitle(Self.title(for: date))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    static func title(for date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = GiaeClient.defaultCalendar
        formatter.timeZone = GiaeClient.defaultCalendar.timeZone
        formatter.locale = Locale(identifier: "en_US")
        formatter.dateFormat = "EEEE d MMMM yyyy"
        return formatter.string(from: date)
    }
}

private struct MealDetailFields: View {
    let detail: MealDetail

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            field("Soup", detail.soup)
            field("Main dish", detail.mainDish)
            field("Vegetables", detail.vegetables)
            field("Dessert", detail.dessert)
            field("Bread", detail.bread)
        }
    }

    @ViewBuilder
    private func field(_ label: String, _ value: String?) -> some View {
        if let value, !value.isEmpty {
            HStack(alignment: .top, spacing: 8) {
                Text("\(label):")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .frame(width: 78, alignment: .leading)
                Text(value)
                    .font(.caption)
                Spacer(minLength: 0)
            }
        }
    }
}
