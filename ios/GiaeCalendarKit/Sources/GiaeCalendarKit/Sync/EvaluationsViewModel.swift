import Foundation
import Observation

/// Builds the `GiaeClient` the evaluations view model talks through, so tests
/// can inject a mock transport.
public struct EvaluationClientFactory: Sendable {
    private let make: @Sendable (GiaeCredentials) -> GiaeClient

    public init(_ make: @escaping @Sendable (GiaeCredentials) -> GiaeClient = { credentials in
        GiaeClient(credentials: credentials)
    }) {
        self.make = make
    }

    public func client(for credentials: GiaeCredentials) -> GiaeClient {
        make(credentials)
    }
}

/// Drives the evaluations screen, the iOS counterpart of
/// `avaliacoes_controller` plus `FetchAvaliacoesJob`.
///
/// The two screens share a child but not a refresh: the calendar pulls tickets
/// and the evaluations screen pulls grades, and each has its own button in
/// Rails, so this does not fold into `CalendarViewModel`.
@MainActor
@Observable
public final class EvaluationsViewModel {
    public enum LoadState: Sendable, Equatable {
        case idle
        case loading
        case loaded
        case failed(String)
    }

    // MARK: - State

    public private(set) var children: [ChildSummary] = []
    /// The child whose grades are on screen. The calendar view model owns the
    /// real selection; this mirrors it rather than adding a second switcher.
    public private(set) var childID: UUID?
    public private(set) var overview: EvaluationsOverview?
    public private(set) var state: LoadState = .idle
    public private(set) var isRefreshing = false
    public private(set) var errorMessage: String?

    public var selectedChild: ChildSummary? {
        children.first { $0.id == childID }
    }

    public var schoolYearLabel: String? {
        overview?.schoolYearLabel
    }

    public var hasData: Bool {
        overview.map { !$0.isEmpty } ?? false
    }

    // MARK: - Dependencies

    private let store: any EvaluationStore
    private let directory: any ChildDirectory
    private let credentials: any CredentialStore
    private let clientFactory: EvaluationClientFactory

    public init(
        store: any EvaluationStore,
        directory: any ChildDirectory,
        credentials: any CredentialStore,
        clientFactory: EvaluationClientFactory = EvaluationClientFactory()
    ) {
        self.store = store
        self.directory = directory
        self.credentials = credentials
        self.clientFactory = clientFactory
    }

    // MARK: - Loading

    /// Reads the stored grades for the given child. No network, matching the
    /// Rails page render.
    public func load(for childID: UUID?) async {
        self.childID = childID
        state = .loading
        do {
            children = try await directory.allChildren()
            guard let childID else {
                overview = nil
                state = .loaded
                return
            }
            overview = try await store.latestOverview(for: childID)
            state = .loaded
        } catch {
            state = .failed(error.localizedDescription)
        }
    }

    /// Switches to another child's grades.
    public func selectChild(_ childID: UUID) async {
        await load(for: childID)
    }

    // MARK: - Refreshing

    /// Port of `FetchAvaliacoesJob`, including the photo fetch the Ruby job
    /// kicks off with `FetchUserPhotoJob.perform_later`.
    ///
    /// A photo failure is deliberately not fatal: Ruby runs it as a separate
    /// job, so a missing avatar must not lose the grades.
    @discardableResult
    public func refresh() async -> Bool {
        guard let childID, !isRefreshing else { return false }

        isRefreshing = true
        errorMessage = nil
        defer { isRefreshing = false }

        do {
            guard let summary = children.first(where: { $0.id == childID }) else {
                errorMessage = "Select a child first."
                return false
            }
            guard let stored = try await credentials.load(for: summary.credentialID) else {
                errorMessage = "No GIAE credentials saved for \(summary.displayName)."
                return false
            }

            let client = clientFactory.client(for: stored)

            // One retry after a session expiry, the same rule `SyncEngine`
            // applies, because the evaluations screen logs in separately.
            var snapshot: GiaeEvaluationsSnapshot
            do {
                snapshot = try await client.fetchEvaluations()
            } catch GiaeError.sessionExpired {
                snapshot = try await client.fetchEvaluations()
            }

            _ = try await store.replaceEvaluations(snapshot, for: childID)
            overview = try await store.latestOverview(for: childID)

            if let guid = snapshot.userGuid {
                do {
                    if let photo = try await client.fetchUserPhotoData(.guid(guid)) {
                        try await store.setPhotoData(photo, for: childID)
                        children = try await directory.allChildren()
                    }
                } catch {
                    // Ruby enqueues the photo separately, so a failure here is
                    // not an error the user needs to see.
                }
            }

            return true
        } catch let error as GiaeError {
            errorMessage = error.userMessage
            return false
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    public func clearError() {
        errorMessage = nil
    }
}
