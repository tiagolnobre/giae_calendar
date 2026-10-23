import GiaeCalendarKit
import SwiftUI

/// The two top-level destinations, matching the Rails nav: the calendar and
/// `/avaliacoes`.
///
/// Evaluations gets a tab rather than a "back" link because it is a peer screen,
/// not a child of the calendar; the Rails layout links to it from the nav bar
/// the same way.
struct AppTabs: View {
    @Environment(CalendarViewModel.self) private var calendarViewModel
    @Environment(EvaluationsViewModel.self) private var evaluationsViewModel

    var body: some View {
        TabView {
            RootView()
                .tabItem { Label("Calendar", systemImage: "calendar") }

            EvaluationsView()
                .tabItem { Label("Evaluations", systemImage: "list.bullet.clipboard") }
        }
        .task(id: calendarViewModel.selectedChildID) {
            // The calendar owns the child selection; the evaluations screen
            // follows it rather than adding a second switcher.
            await evaluationsViewModel.load(for: calendarViewModel.selectedChildID)
        }
    }
}
