import Foundation
import SwiftData

/// The child rows the app shows, flattened for the picker and header.
public struct ChildSummary: Sendable, Equatable, Identifiable {
    public let id: UUID
    /// Points at the Keychain entry with the card number and PIN.
    public let credentialID: UUID
    public let displayName: String
    public let schoolName: String?
    public let photoData: Data?
    public let lastRefreshedAt: Date?
    public let unreadNotificationCount: Int

    public init(
        id: UUID,
        credentialID: UUID,
        displayName: String,
        schoolName: String? = nil,
        photoData: Data? = nil,
        lastRefreshedAt: Date? = nil,
        unreadNotificationCount: Int = 0
    ) {
        self.id = id
        self.credentialID = credentialID
        self.displayName = displayName
        self.schoolName = schoolName
        self.photoData = photoData
        self.lastRefreshedAt = lastRefreshedAt
        self.unreadNotificationCount = unreadNotificationCount
    }

    /// Rails `Child#display_name`: name, then card number, then a placeholder.
    public static func fallbackName(cardNumber: String, index: Int) -> String {
        cardNumber.isEmpty ? "Child #\(index + 1)" : cardNumber
    }
}

public protocol ChildDirectory: Sendable {
    func allChildren() async throws -> [ChildSummary]
    func addChild(
        displayName: String,
        credentialID: UUID,
        schoolName: String?,
        schoolCode: String,
        sortIndex: Int
    ) async throws -> ChildSummary
    func setLastRefreshed(_ date: Date, for childID: UUID) async throws
    func deleteChild(id: UUID) async throws
    func unreadCount(for childID: UUID) async throws -> Int
    func markNotificationsRead(for childID: UUID) async throws
}

@MainActor
public final class SwiftDataChildDirectory: ChildDirectory {
    private let context: ModelContext
    private let store: SwiftDataMealStore

    public init(context: ModelContext) {
        self.context = context
        self.store = SwiftDataMealStore(context: context)
    }

    public func allChildren() async throws -> [ChildSummary] {
        try context.fetch(
            FetchDescriptor<StoredChild>(
                sortBy: [SortDescriptor(\.sortIndex), SortDescriptor(\.createdAt)]
            )
        ).map { child in
            ChildSummary(
                id: child.id,
                credentialID: child.credentialID,
                displayName: child.displayName,
                schoolName: child.schoolName,
                photoData: child.photoData,
                lastRefreshedAt: child.lastRefreshedAt,
                unreadNotificationCount: (try? store.unreadNotificationCount(for: child.id)) ?? 0
            )
        }
    }

    public func addChild(
        displayName: String,
        credentialID: UUID,
        schoolName: String?,
        schoolCode: String,
        sortIndex: Int
    ) async throws -> ChildSummary {
        let child = StoredChild(
            credentialID: credentialID,
            displayName: displayName,
            schoolName: schoolName,
            schoolCode: schoolCode,
            sortIndex: sortIndex
        )
        context.insert(child)
        try context.save()
        return ChildSummary(
            id: child.id,
            credentialID: child.credentialID,
            displayName: child.displayName,
            schoolName: child.schoolName,
            photoData: child.photoData,
            lastRefreshedAt: child.lastRefreshedAt,
            unreadNotificationCount: 0
        )
    }

    public func setLastRefreshed(_ date: Date, for childID: UUID) async throws {
        var descriptor = FetchDescriptor<StoredChild>(predicate: #Predicate { $0.id == childID })
        descriptor.fetchLimit = 1
        guard let child = try context.fetch(descriptor).first else { return }
        child.lastRefreshedAt = date
        try context.save()
    }

    public func deleteChild(id: UUID) async throws {
        try store.deleteChild(id: id)
    }

    public func unreadCount(for childID: UUID) async throws -> Int {
        try store.unreadNotificationCount(for: childID)
    }

    public func markNotificationsRead(for childID: UUID) async throws {
        for notification in try store.notifications(for: childID) where notification.readAt == nil {
            notification.readAt = Date()
        }
        if context.hasChanges {
            try context.save()
        }
    }

    public func addNotification(
        title: String,
        body: String,
        for childID: UUID
    ) throws {
        // Rails `NotificationService` writes a "Refresh Complete" row after each
        // successful refresh.
        context.insert(StoredNotification(childID: childID, title: title, body: body))
        try context.save()
    }
}

/// In-memory directory for tests and previews.
public actor InMemoryChildDirectory: ChildDirectory {
    private var children: [ChildSummary] = []
    private var unread: [UUID: Int] = [:]

    public init(children: [ChildSummary] = []) {
        self.children = children
    }

    public func allChildren() async throws -> [ChildSummary] {
        children.map {
            ChildSummary(
                id: $0.id,
                credentialID: $0.credentialID,
                displayName: $0.displayName,
                schoolName: $0.schoolName,
                photoData: $0.photoData,
                lastRefreshedAt: $0.lastRefreshedAt,
                unreadNotificationCount: unread[$0.id] ?? $0.unreadNotificationCount
            )
        }
    }

    public func addChild(
        displayName: String,
        credentialID: UUID,
        schoolName: String?,
        schoolCode: String,
        sortIndex: Int
    ) async throws -> ChildSummary {
        let summary = ChildSummary(
            id: UUID(),
            credentialID: credentialID,
            displayName: displayName,
            schoolName: schoolName,
            lastRefreshedAt: nil
        )
        children.append(summary)
        return summary
    }

    public func setLastRefreshed(_ date: Date, for childID: UUID) async throws {
        guard let index = children.firstIndex(where: { $0.id == childID }) else { return }
        let existing = children[index]
        children[index] = ChildSummary(
            id: existing.id,
            credentialID: existing.credentialID,
            displayName: existing.displayName,
            schoolName: existing.schoolName,
            photoData: existing.photoData,
            lastRefreshedAt: date,
            unreadNotificationCount: existing.unreadNotificationCount
        )
    }

    public func deleteChild(id: UUID) async throws {
        children.removeAll { $0.id == id }
    }

    public func unreadCount(for childID: UUID) async throws -> Int {
        unread[childID] ?? 0
    }

    public func markNotificationsRead(for childID: UUID) async throws {
        unread[childID] = 0
    }

    /// Test helper: seed a badge count.
    public func setUnreadCount(_ count: Int, for childID: UUID) {
        unread[childID] = count
    }

    /// Applies a profile fetched from GIAE. A nil argument leaves the field as
    /// it was, matching `SwiftDataChildDirectory`.
    public func applyProfile(
        displayName: String?,
        schoolName: String?,
        photoData: Data?,
        for childID: UUID
    ) {
        guard let index = children.firstIndex(where: { $0.id == childID }) else { return }
        let existing = children[index]
        children[index] = ChildSummary(
            id: existing.id,
            credentialID: existing.credentialID,
            displayName: displayName ?? existing.displayName,
            schoolName: schoolName ?? existing.schoolName,
            photoData: photoData ?? existing.photoData,
            lastRefreshedAt: existing.lastRefreshedAt,
            unreadNotificationCount: existing.unreadNotificationCount
        )
    }
}
