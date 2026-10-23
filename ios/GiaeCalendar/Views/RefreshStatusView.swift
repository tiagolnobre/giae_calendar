import GiaeCalendarKit
import SwiftUI

/// Port of `calendars/_refresh_status.html.erb`.
///
/// Rails puts this under the header and shows a spinner plus "Refreshing…"
/// while a refresh runs, then "Updated N minutes ago" (with the full timestamp
/// in the tooltip) or a muted "Never updated".
struct RefreshStatusView: View {
    let isRefreshing: Bool
    let lastRefreshText: String?
    let lastRefreshedAt: Date?

    var body: some View {
        Group {
            if isRefreshing {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Refreshing…")
                }
                .font(.footnote)
                .foregroundStyle(.secondary)
            } else if let lastRefreshText, let lastRefreshedAt {
                Text(lastRefreshText)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .help(Self.longTimestamp(lastRefreshedAt))
            } else {
                Text("Never updated")
                    .font(.footnote)
                    .foregroundStyle(.tertiary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    /// Rails shows `l(child.last_refreshed_at, format: :long)` as a tooltip.
    static func longTimestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.calendar = GiaeClient.defaultCalendar
        formatter.timeZone = GiaeClient.defaultCalendar.timeZone
        formatter.locale = Locale(identifier: "en_US")
        formatter.dateStyle = .long
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }
}
