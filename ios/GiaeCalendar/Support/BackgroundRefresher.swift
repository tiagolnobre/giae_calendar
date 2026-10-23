import BackgroundTasks
import Foundation
import GiaeCalendarKit

/// The nightly refresh, as far as iOS actually allows.
///
/// **This cannot be a promise to run at 21:00.** `BGTaskScheduler` treats
/// `earliestBeginDate` as "not earlier than"; the system decides when to run it
/// based on battery, network and how the app is used, and it may skip it
/// entirely. On top of that the app must spend time in the foreground before
/// iOS grants a background budget at all.
///
/// So the nightly refresh has two halves, and the second is the one that
/// matters:
///
/// 1. A `BGAppRefreshTask` is submitted for the next occurrence of the chosen
///    time, so the system refreshes on its own when it can afford to.
/// 2. `CalendarViewModel.refreshOverdueChildren` runs on launch and whenever the
///    app comes to the foreground, so if the background task was skipped or
///    delayed the data is still correct by the time the user looks at it.
@MainActor
final class BackgroundRefresher {
    /// Must also appear in `BGTaskSchedulerPermittedIdentifiers` in Info.plist,
    /// or `BGTaskScheduler.submit` throws at runtime.
    static let taskIdentifier = "com.tiago.giae-calendar.refresh"

    private static var handler: (@MainActor () async -> Bool)?
    private static var registered = false

    /// Registers the task handler. Must be called before the app finishes
    /// launching, so this belongs in `App.init` rather than a `.task`.
    ///
    /// The refresh itself is supplied later by `setHandler`, because the SwiftData
    /// container it needs does not exist yet at `init` time.
    static func register() {
        guard !registered else { return }
        registered = BGTaskScheduler.shared.register(
            forTaskWithIdentifier: taskIdentifier,
            using: nil
        ) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            Task { @MainActor in await Self.run(refreshTask) }
        }
    }

    /// Supplies the work the task performs. Called once the store exists.
    static func setHandler(_ work: @escaping @MainActor () async -> Bool) {
        handler = work
    }

    /// Queues the next background opportunity. Safe to call repeatedly; each
    /// submit replaces the previous request for the same identifier.
    static func scheduleNext(now: Date = Date(), calendar: Calendar = GiaeClient.defaultCalendar) {
        let defaults = UserDefaults.standard
        guard AppSettings.nightlyRefreshEnabled(defaults: defaults) else {
            BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: taskIdentifier)
            return
        }

        let due = NightlyRefreshSchedule.nextOccurrence(
            after: now,
            minutesFromMidnight: AppSettings.nightlyMinutes(defaults: defaults),
            calendar: calendar
        )

        let request = BGAppRefreshTaskRequest(identifier: taskIdentifier)
        // The system may run this much later than `due`, so the handler treats
        // the task as a chance to refresh rather than a deadline to meet.
        request.earliestBeginDate = due
        try? BGTaskScheduler.shared.submit(request)
    }

    private static func run(_ task: BGAppRefreshTask) async {
        // The next request is submitted first: if this run is killed, the system
        // still has a pending one.
        scheduleNext()

        let expiration = Task {
            // Leave enough time for the engine to save before the OS kills us.
            try? await Task.sleep(for: .seconds(25))
            task.setTaskCompleted(success: false)
        }

        let succeeded = await handler?() ?? false
        expiration.cancel()
        task.setTaskCompleted(success: succeeded)
    }
}
