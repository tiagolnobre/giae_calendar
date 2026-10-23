import Foundation

/// One refresh of a child's data, mirroring `RefreshMealTicketsJob` and
/// `FetchSaldoDisponivelJob` collapsed into a single pass.
///
/// The two Rails jobs also guard against overlapping runs per child; the same
/// protection lives here so a pull-to-refresh cannot double-fetch.
public actor SyncEngine {
    public struct Outcome: Sendable, Equatable {
        public var ticketCount: Int
        public var detailCount: Int
        public var balanceCents: Int?
        public var refreshedAt: Date

        public init(ticketCount: Int, detailCount: Int, balanceCents: Int?, refreshedAt: Date) {
            self.ticketCount = ticketCount
            self.detailCount = detailCount
            self.balanceCents = balanceCents
            self.refreshedAt = refreshedAt
        }
    }

    /// Partial failures: the Rails job logs a failed menu fetch and still stores
    /// the tickets, and a missing balance is not fatal either.
    public struct OutcomeWithWarnings: Sendable, Equatable {
        public var outcome: Outcome
        public var warnings: [String]
    }

    private let store: any MealStore
    private let makeClient: @Sendable (GiaeCredentials) -> GiaeClient
    private let now: @Sendable () -> Date
    private var inFlight: Set<UUID> = []

    public init(
        store: any MealStore,
        makeClient: @escaping @Sendable (GiaeCredentials) -> GiaeClient = { GiaeClient(credentials: $0) },
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.store = store
        self.makeClient = makeClient
        self.now = now
    }

    public func isRefreshing(_ childID: UUID) -> Bool {
        inFlight.contains(childID)
    }

    /// Best-effort: a failure here must not lose the meal data, so each step
    /// becomes a warning instead of a thrown error. Rails does the same by
    /// enqueueing the photo as its own job.
    private func refreshChildProfile(
        client: GiaeClient,
        childID: UUID,
        warnings: inout [String]
    ) async {
        let info: GiaeChildInfo
        do {
            info = try await withSessionRecovery(client: client) {
                try await client.fetchChildInfo()
            }
        } catch {
            warnings.append("Could not read the child's name and school from GIAE.")
            return
        }

        // `fetch_info` supplies `fotoutente`, which is already the photo path.
        // When GIAE omits it there is no guid on this path at all, and only the
        // `avaliacoesaluno` payload can produce one.
        var photo: Data?
        if let reference = GiaeClient.photoReference(for: info) {
            photo = try? await withSessionRecovery(client: client) {
                try await client.fetchUserPhotoData(reference)
            }
        }

        do {
            try await store.updateChildProfile(
                displayName: info.userName,
                schoolName: info.schoolName,
                photoData: photo,
                for: childID
            )
        } catch {
            warnings.append("Could not save the child's name and photo.")
        }
    }

    public func refresh(
        childID: UUID,
        credentials: GiaeCredentials
    ) async throws -> OutcomeWithWarnings {
        // `around_enqueue` in the Rails jobs: skip a child that is already being
        // refreshed.
        guard inFlight.insert(childID).inserted else {
            return OutcomeWithWarnings(
                outcome: Outcome(
                    ticketCount: 0,
                    detailCount: 0,
                    balanceCents: try await store.latestBalance(for: childID),
                    refreshedAt: now()
                ),
                warnings: ["A refresh for this child is already running."]
            )
        }
        defer { inFlight.remove(childID) }

        let client = makeClient(credentials)
        var warnings: [String] = []

        // A stale session triggers one silent re-login, then the call is retried.
        let snapshot = try await withSessionRecovery(client: client) {
            try await client.fetchSnapshot()
        }

        if snapshot.details.isEmpty {
            warnings.append("GIAE returned no menus for this period.")
        }
        if snapshot.unparsedRowCount > 0 {
            warnings.append(
                "GIAE sent \(snapshot.unparsedRowCount) day(s) in a date format this app could not read, so they were left out of the calendar."
            )
        }
        if snapshot.balanceCents == nil {
            warnings.append("Could not read the card balance.")
        }

        try await store.upsertTickets(snapshot.tickets, for: childID)
        try await store.upsertDetails(snapshot.details, for: childID)
        if let cents = snapshot.balanceCents {
            try await store.appendBalance(cents, for: childID)
        }

        // `GiaeSessionManager` reads `fetch_info` at login and fills in the
        // child's real name, their school, and the photo. Doing it here means a
        // plain calendar refresh is enough to populate the header, without
        // waiting for an evaluations fetch.
        await refreshChildProfile(client: client, childID: childID, warnings: &warnings)

        let refreshedAt = now()
        try await store.markRefreshed(refreshedAt, for: childID)

        // When the balance call failed the refresh still succeeds, so the UI
        // falls back to the last known value instead of clearing it.
        var storedBalance = snapshot.balanceCents
        if storedBalance == nil {
            storedBalance = try? await store.latestBalance(for: childID)
        }

        return OutcomeWithWarnings(
            outcome: Outcome(
                ticketCount: snapshot.tickets.count,
                detailCount: snapshot.details.count,
                balanceCents: storedBalance,
                refreshedAt: refreshedAt
            ),
            warnings: warnings
        )
    }

    /// Retries once after a session expiry: `GiaeClient` drops the cookie on
    /// failure, so the second attempt logs in from scratch.
    private func withSessionRecovery<T: Sendable>(
        client: GiaeClient,
        operation: @Sendable () async throws -> T
    ) async throws -> T {
        do {
            return try await operation()
        } catch GiaeError.sessionExpired {
            return try await operation()
        }
    }
}
