import Foundation
import SwiftData

/// `MealStore` backed by SwiftData.
///
/// Main-actor bound because `ModelContext` is not `Sendable`. The upsert rules
/// follow the Rails uniqueness constraints: tickets are unique per
/// `[child, date]` and details per `[child, date, period]`, so a refresh updates
/// existing rows instead of duplicating them.
@MainActor
public final class SwiftDataMealStore: MealStore {
    private let context: ModelContext

    public init(context: ModelContext) {
        self.context = context
    }

    public func upsertTickets(_ tickets: [MealTicket], for childID: UUID) async throws {
        for ticket in tickets {
            let existing = try fetchTicket(childID: childID, date: ticket.date)
            if let existing {
                existing.bought = ticket.bought
                existing.dishType = ticket.dishType
                existing.updatedAt = Date()
            } else {
                context.insert(
                    StoredMealTicket(
                        childID: childID,
                        date: ticket.date,
                        bought: ticket.bought,
                        dishType: ticket.dishType
                    )
                )
            }
        }
        try saveIfNeeded()
    }

    public func upsertDetails(_ details: [MealDetail], for childID: UUID) async throws {
        for detail in details {
            let existing = try fetchDetail(
                childID: childID,
                date: detail.date,
                period: detail.period
            )
            if let existing {
                existing.soup = detail.soup
                existing.mainDish = detail.mainDish
                existing.vegetables = detail.vegetables
                existing.dessert = detail.dessert
                existing.bread = detail.bread
                existing.updatedAt = Date()
            } else {
                context.insert(
                    StoredMealDetail(
                        childID: childID,
                        date: detail.date,
                        period: detail.period,
                        soup: detail.soup,
                        mainDish: detail.mainDish,
                        vegetables: detail.vegetables,
                        dessert: detail.dessert,
                        bread: detail.bread
                    )
                )
            }
        }
        try saveIfNeeded()
    }

    public func appendBalance(_ cents: Int, for childID: UUID) async throws {
        context.insert(StoredSaldoRecord(childID: childID, cents: cents))
        try saveIfNeeded()
    }

    public func markRefreshed(_ date: Date, for childID: UUID) async throws {
        guard let child = try childModel(id: childID) else { return }
        child.lastRefreshedAt = date
        try saveIfNeeded()
    }

    public func tickets(for childID: UUID, in month: MonthWindow) async throws -> [MealTicket] {
        let descriptor = FetchDescriptor<StoredMealTicket>(
            predicate: #Predicate { $0.childID == childID },
            sortBy: [SortDescriptor(\.date)]
        )
        return try context.fetch(descriptor)
            .filter { $0.date >= month.startDate && $0.date <= month.endDate }
            .map {
                MealTicket(date: $0.date, bought: $0.bought, dishType: $0.dishType)
            }
    }

    public func details(for childID: UUID, on date: Date) async throws -> [MealDetail] {
        let day = GiaeClient.defaultCalendar.startOfDay(for: date)
        let descriptor = FetchDescriptor<StoredMealDetail>(
            predicate: #Predicate { $0.childID == childID && $0.date == day },
            sortBy: [SortDescriptor(\.period)]
        )
        return try context.fetch(descriptor).map {
            MealDetail(
                date: $0.date,
                period: $0.period,
                soup: $0.soup,
                mainDish: $0.mainDish,
                vegetables: $0.vegetables,
                dessert: $0.dessert,
                bread: $0.bread
            )
        }
    }

    public func latestBalance(for childID: UUID) async throws -> Int? {
        var descriptor = FetchDescriptor<StoredSaldoRecord>(
            predicate: #Predicate { $0.childID == childID },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first?.cents
    }

    public func children() throws -> [StoredChild] {
        try context.fetch(
            FetchDescriptor<StoredChild>(sortBy: [SortDescriptor(\.sortIndex), SortDescriptor(\.createdAt)])
        )
    }

    public func notifications(for childID: UUID?) throws -> [StoredNotification] {
        let descriptor: FetchDescriptor<StoredNotification>
        if let childID {
            descriptor = FetchDescriptor<StoredNotification>(
                predicate: #Predicate { $0.childID == childID },
                sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
            )
        } else {
            descriptor = FetchDescriptor<StoredNotification>(
                sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
            )
        }
        return try context.fetch(descriptor)
    }

    public func unreadNotificationCount(for childID: UUID?) throws -> Int {
        try notifications(for: childID).count { $0.readAt == nil }
    }

    /// Cascade delete, matching `has_many ..., dependent: :destroy` on `Child`.
    public func updateChildProfile(
        displayName: String?,
        schoolName: String?,
        photoData: Data?,
        for childID: UUID
    ) async throws {
        guard let child = try childModel(id: childID) else { return }
        if let displayName { child.displayName = displayName }
        if let schoolName { child.schoolName = schoolName }
        if let photoData { child.photoData = photoData }
        try saveIfNeeded()
    }

    public func deleteChild(id: UUID) throws {
        guard let child = try childModel(id: id) else { return }
        for ticket in try context.fetch(FetchDescriptor<StoredMealTicket>(predicate: #Predicate { $0.childID == id })) {
            context.delete(ticket)
        }
        for detail in try context.fetch(FetchDescriptor<StoredMealDetail>(predicate: #Predicate { $0.childID == id })) {
            context.delete(detail)
        }
        for record in try context.fetch(FetchDescriptor<StoredSaldoRecord>(predicate: #Predicate { $0.childID == id })) {
            context.delete(record)
        }
        for notification in try context.fetch(FetchDescriptor<StoredNotification>(predicate: #Predicate { $0.childID == id })) {
            context.delete(notification)
        }
        // School years cascade to their own contents. The id is hoisted out of
        // the loop because a `#Predicate` cannot capture a model instance.
        for schoolYear in try context.fetch(FetchDescriptor<StoredSchoolYear>(predicate: #Predicate { $0.childID == id })) {
            let schoolYearID = schoolYear.id
            for evaluation in try context.fetch(FetchDescriptor<StoredEvaluation>(predicate: #Predicate { $0.schoolYearID == schoolYearID })) {
                context.delete(evaluation)
            }
            for type in try context.fetch(FetchDescriptor<StoredEvaluationType>(predicate: #Predicate { $0.schoolYearID == schoolYearID })) {
                context.delete(type)
            }
            for subject in try context.fetch(FetchDescriptor<StoredSubject>(predicate: #Predicate { $0.schoolYearID == schoolYearID })) {
                context.delete(subject)
            }
            for final in try context.fetch(FetchDescriptor<StoredFinalEvaluation>(predicate: #Predicate { $0.schoolYearID == schoolYearID })) {
                context.delete(final)
            }
            context.delete(schoolYear)
        }
        context.delete(child)
        try saveIfNeeded()
    }

    // MARK: - Helpers

    private func childModel(id: UUID) throws -> StoredChild? {
        var descriptor = FetchDescriptor<StoredChild>(predicate: #Predicate { $0.id == id })
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private func fetchTicket(childID: UUID, date: Date) throws -> StoredMealTicket? {
        var descriptor = FetchDescriptor<StoredMealTicket>(
            predicate: #Predicate { $0.childID == childID && $0.date == date }
        )
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private func fetchDetail(childID: UUID, date: Date, period: String) throws -> StoredMealDetail? {
        var descriptor = FetchDescriptor<StoredMealDetail>(
            predicate: #Predicate { $0.childID == childID && $0.date == date && $0.period == period }
        )
        descriptor.fetchLimit = 1
        return try context.fetch(descriptor).first
    }

    private func saveIfNeeded() throws {
        if context.hasChanges {
            try context.save()
        }
    }
}
