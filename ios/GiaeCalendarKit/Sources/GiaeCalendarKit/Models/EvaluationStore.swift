import Foundation
import SwiftData

/// One column of the grades table, ready to render: the abbreviation goes in
/// the header and the long description in its help text.
///
/// Columns and rows are keyed by GIAE's own ids (`idtipoavaliacao` and
/// `idmatriculadisciplina`) rather than the local SwiftData UUIDs, because a
/// mark can only be placed once both ends are known to belong to the same
/// school year.
public struct EvaluationColumn: Sendable, Equatable, Identifiable {
    public let id: Int
    public let abbreviation: String?
    public let description: String?
    public let startDate: Date?

    public init(id: Int, abbreviation: String?, description: String?, startDate: Date?) {
        self.id = id
        self.abbreviation = abbreviation
        self.description = description
        self.startDate = startDate
    }

    /// The header falls back to the description when GIAE sends no sigla.
    public var title: String {
        let trimmed = (abbreviation ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? (description ?? "—") : trimmed
    }
}

/// A single cell's contents. A value type rather than the `@Model` row, so the
/// view can be handed plain data.
public struct EvaluationMark: Sendable, Equatable {
    public let remoteID: Int?
    public let date: Date?
    public let grade: String?
    public let gradeDescription: String?
    public let isPositive: Bool?
    /// `alinea` — the sub-test this mark belongs to.
    public let item: String?
    public let itemDescription: String?

    public init(
        remoteID: Int? = nil,
        date: Date? = nil,
        grade: String? = nil,
        gradeDescription: String? = nil,
        isPositive: Bool? = nil,
        item: String? = nil,
        itemDescription: String? = nil
    ) {
        self.remoteID = remoteID
        self.date = date
        self.grade = grade
        self.gradeDescription = gradeDescription
        self.isPositive = isPositive
        self.item = item
        self.itemDescription = itemDescription
    }
}

/// One row of the grades table: a subject plus its marks by column id.
public struct EvaluationRow: Sendable, Equatable, Identifiable {
    public let id: Int
    public let abbreviation: String?
    public let description: String?
    public let marks: [Int: EvaluationMark]

    public init(id: Int, abbreviation: String?, description: String?, marks: [Int: EvaluationMark]) {
        self.id = id
        self.abbreviation = abbreviation
        self.description = description
        self.marks = marks
    }

    /// The row label, matching the desktop `descricao` and the phone `sigla`
    /// that the Rails view switches between with Tailwind breakpoints.
    public var title: String {
        let trimmed = (abbreviation ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty { return trimmed }
        let long = (description ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return long.isEmpty ? "—" : long
    }

    public var longTitle: String {
        let long = (description ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !long.isEmpty { return long }
        return (abbreviation ?? "—").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// The end-of-year (RFA) and end-of-cycle (RFC) outcomes.
public struct FinalEvaluationSummary: Sendable, Equatable, Identifiable {
    public let enrollmentID: Int?
    public let endOfYearDescription: String?
    public let isEndOfYearPositive: Bool?
    public let endOfCycleDescription: String?
    public let isEndOfCyclePositive: Bool?

    public var id: String {
        "\(enrollmentID?.description ?? "-")|\(endOfYearDescription ?? "")|\(endOfCycleDescription ?? "")"
    }

    public init(
        enrollmentID: Int? = nil,
        endOfYearDescription: String? = nil,
        isEndOfYearPositive: Bool? = nil,
        endOfCycleDescription: String? = nil,
        isEndOfCyclePositive: Bool? = nil
    ) {
        self.enrollmentID = enrollmentID
        self.endOfYearDescription = endOfYearDescription
        self.isEndOfYearPositive = isEndOfYearPositive
        self.endOfCycleDescription = endOfCycleDescription
        self.isEndOfCyclePositive = isEndOfCyclePositive
    }
}

/// Everything the evaluations screen renders, mirroring the table Rails builds
/// from `@school_year`.
public struct EvaluationsOverview: Sendable, Equatable {
    public let schoolYearLabel: String
    public let columns: [EvaluationColumn]
    public let rows: [EvaluationRow]
    public let finalEvaluations: [FinalEvaluationSummary]

    public var isEmpty: Bool { rows.isEmpty && columns.isEmpty }

    public init(
        schoolYearLabel: String,
        columns: [EvaluationColumn],
        rows: [EvaluationRow],
        finalEvaluations: [FinalEvaluationSummary]
    ) {
        self.schoolYearLabel = schoolYearLabel
        self.columns = columns
        self.rows = rows
        self.finalEvaluations = finalEvaluations
    }
}

/// Port of the `grade_color` helper in `application_helper.rb`.
public enum GradeStyle: String, Sendable, Equatable, CaseIterable {
    case veryPositive   // MB
    case positive       // B
    case satisfactory   // S
    case insufficient   // I
    case notSatisfactory// NS
    case other

    public init(grade: String?) {
        switch (grade ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased() {
        case "MB": self = .veryPositive
        case "B": self = .positive
        case "S": self = .satisfactory
        case "I": self = .insufficient
        case "NS": self = .notSatisfactory
        default: self = .other
        }
    }
}

public protocol EvaluationStore: Sendable {
    /// Port of `FetchAvaliacoesJob`: replaces the whole school year in one go,
    /// the way `destroy_all` + `create!` does in the Ruby job. Returns the
    /// school year label it wrote.
    @discardableResult
    func replaceEvaluations(_ snapshot: GiaeEvaluationsSnapshot, for childID: UUID) async throws -> String
    func latestOverview(for childID: UUID) async throws -> EvaluationsOverview?
    /// Persists the photo bytes fetched from `aemgn.giae.pt`.
    func setPhotoData(_ data: Data?, for childID: UUID) async throws
    func deleteEvaluations(for childID: UUID) async throws
}

/// Shared build step so the SwiftData and in-memory stores cannot disagree about
/// ordering, label derivation, or which rows Ruby would have dropped.
enum EvaluationsOverviewBuilder {
    static func makeOverview(
        label: String,
        types: [GiaeEvaluationType],
        subjects: [GiaeSubject],
        evaluations: [GiaeEvaluation],
        finalEvaluations: [GiaeFinalEvaluation]
    ) -> EvaluationsOverview {
        let columns = types
            .sorted { ($0.startDate ?? .distantPast) < ($1.startDate ?? .distantPast) }
            .map {
                EvaluationColumn(
                    id: $0.id,
                    abbreviation: $0.abbreviation,
                    description: $0.description,
                    startDate: $0.startDate
                )
            }

        let typeIDs = Set(types.map(\.id))
        let subjectIDs = Set(subjects.map(\.id))

        // Ruby's `next unless subject && eval_type`: a mark pointing at a
        // subject or period absent from the response has nowhere to live, so it
        // is dropped. Last one wins for a repeated cell, matching Ruby's
        // `find`.
        var byCell: [Int: [Int: EvaluationMark]] = [:]
        for evaluation in evaluations {
            guard let typeID = evaluation.typeId, typeIDs.contains(typeID),
                  let subjectID = evaluation.subjectId, subjectIDs.contains(subjectID) else { continue }
            byCell[subjectID, default: [:]][typeID] = EvaluationMark(
                remoteID: evaluation.id,
                date: evaluation.date,
                grade: evaluation.grade,
                gradeDescription: evaluation.gradeDescription,
                isPositive: evaluation.isPositive,
                item: evaluation.item,
                itemDescription: evaluation.itemDescription
            )
        }

        let rows = subjects
            .sorted { ($0.order ?? Int.max) < ($1.order ?? Int.max) }
            .map {
                EvaluationRow(
                    id: $0.id,
                    abbreviation: $0.abbreviation,
                    description: $0.description,
                    marks: byCell[$0.id] ?? [:]
                )
            }

        return EvaluationsOverview(
            schoolYearLabel: label,
            columns: columns,
            rows: rows,
            finalEvaluations: finalEvaluations.map {
                FinalEvaluationSummary(
                    enrollmentID: $0.enrollmentId,
                    endOfYearDescription: $0.endOfYearDescription,
                    isEndOfYearPositive: $0.isEndOfYearPositive,
                    endOfCycleDescription: $0.endOfCycleDescription,
                    isEndOfCyclePositive: $0.isEndOfCyclePositive
                )
            }
        )
    }

    /// `SchoolYear.label_from_date`, given the earliest period start.
    static func label(for snapshot: GiaeEvaluationsSnapshot, calendar: Calendar, now: Date) -> String {
        let referenceDate = snapshot.types.compactMap(\.startDate).min() ?? now
        return StoredSchoolYear.label(from: referenceDate, calendar: calendar)
    }
}

// MARK: - SwiftData

@MainActor
public final class SwiftDataEvaluationStore: EvaluationStore {
    private let context: ModelContext
    private var calendar: Calendar
    private var now: () -> Date

    public init(context: ModelContext, calendar: Calendar = GiaeClient.defaultCalendar, now: @escaping () -> Date = Date.init) {
        self.context = context
        self.calendar = calendar
        self.now = now
    }

    @discardableResult
    public func replaceEvaluations(_ snapshot: GiaeEvaluationsSnapshot, for childID: UUID) async throws -> String {
        // Ruby bails out with `next if tipos.empty?`, leaving any previously
        // stored year untouched — so an empty response must not clear the table.
        guard !snapshot.types.isEmpty else {
            return (try await latestOverview(for: childID))?.schoolYearLabel ?? ""
        }

        let label = EvaluationsOverviewBuilder.label(for: snapshot, calendar: calendar, now: now())
        let schoolYear = try findOrCreateSchoolYear(childID: childID, label: label)
        let schoolYearID = schoolYear.id

        // `dependent: :destroy` in Ruby; explicit here because the models use
        // flat foreign keys instead of SwiftData relationships.
        try deleteContents(of: schoolYearID)

        // Marks reference the *local* rows, so the remote ids have to be
        // translated as they are inserted.
        var localTypeIDs: [Int: UUID] = [:]
        var localSubjectIDs: [Int: UUID] = [:]

        for type in snapshot.types {
            let model = StoredEvaluationType(
                schoolYearID: schoolYearID,
                remoteID: type.id,
                typeDescription: type.description,
                abbreviation: type.abbreviation,
                startDate: type.startDate
            )
            context.insert(model)
            localTypeIDs[type.id] = model.id
        }

        for subject in snapshot.subjects {
            let model = StoredSubject(
                schoolYearID: schoolYearID,
                remoteID: subject.id,
                disciplineID: subject.disciplineId,
                abbreviation: subject.abbreviation,
                subjectDescription: subject.description,
                order: subject.order
            )
            context.insert(model)
            localSubjectIDs[subject.id] = model.id
        }

        for evaluation in snapshot.evaluations {
            guard let remoteTypeID = evaluation.typeId, let localTypeID = localTypeIDs[remoteTypeID],
                  let remoteSubjectID = evaluation.subjectId, let localSubjectID = localSubjectIDs[remoteSubjectID] else {
                continue
            }
            context.insert(
                StoredEvaluation(
                    schoolYearID: schoolYearID,
                    evaluationTypeID: localTypeID,
                    subjectID: localSubjectID,
                    remoteID: evaluation.id,
                    date: evaluation.date,
                    grade: evaluation.grade,
                    gradeDescription: evaluation.gradeDescription,
                    isPositive: evaluation.isPositive,
                    item: evaluation.item,
                    itemDescription: evaluation.itemDescription,
                    isFinal: false
                )
            )
        }

        for final in snapshot.finalEvaluations {
            context.insert(
                StoredFinalEvaluation(
                    schoolYearID: schoolYearID,
                    enrollmentID: final.enrollmentId,
                    endOfYearDescription: final.endOfYearDescription,
                    isEndOfYearPositive: final.isEndOfYearPositive,
                    endOfCycleDescription: final.endOfCycleDescription,
                    isEndOfCyclePositive: final.isEndOfCyclePositive
                )
            )
        }

        if context.hasChanges {
            try context.save()
        }
        return schoolYear.label
    }

    public func latestOverview(for childID: UUID) async throws -> EvaluationsOverview? {
        // `avaliacoes_controller` picks `.order(created_at: :desc).first`.
        let descriptor = FetchDescriptor<StoredSchoolYear>(
            predicate: #Predicate { $0.childID == childID },
            sortBy: [SortDescriptor(\.createdAt, order: .reverse)]
        )
        guard let schoolYear = try context.fetch(descriptor).first else { return nil }
        return try overview(for: schoolYear)
    }

    public func setPhotoData(_ data: Data?, for childID: UUID) async throws {
        var descriptor = FetchDescriptor<StoredChild>(predicate: #Predicate { $0.id == childID })
        descriptor.fetchLimit = 1
        guard let child = try context.fetch(descriptor).first else { return }
        child.photoData = data
        if context.hasChanges {
            try context.save()
        }
    }

    public func deleteEvaluations(for childID: UUID) async throws {
        for schoolYear in try context.fetch(
            FetchDescriptor<StoredSchoolYear>(predicate: #Predicate { $0.childID == childID })
        ) {
            try deleteContents(of: schoolYear.id)
            context.delete(schoolYear)
        }
        if context.hasChanges {
            try context.save()
        }
    }

    // MARK: - Helpers

    private func overview(for schoolYear: StoredSchoolYear) throws -> EvaluationsOverview {
        let schoolYearID = schoolYear.id

        let typeModels = try context.fetch(
            FetchDescriptor<StoredEvaluationType>(
                predicate: #Predicate { $0.schoolYearID == schoolYearID },
                sortBy: [SortDescriptor(\.startDate, order: .forward)]
            )
        )
        let subjectModels = try context.fetch(
            FetchDescriptor<StoredSubject>(
                predicate: #Predicate { $0.schoolYearID == schoolYearID },
                sortBy: [SortDescriptor(\.order, order: .forward)]
            )
        )
        let evaluationModels = try context.fetch(
            FetchDescriptor<StoredEvaluation>(
                predicate: #Predicate { $0.schoolYearID == schoolYearID && $0.isFinal == false }
            )
        )
        let finalModels = try context.fetch(
            FetchDescriptor<StoredFinalEvaluation>(
                predicate: #Predicate { $0.schoolYearID == schoolYearID }
            )
        )

        // Translate local ids back to the remote ids the public types are keyed
        // by. A mark whose subject or period row is missing is skipped, which
        // cannot normally happen because they were deleted together.
        var remoteByLocalID: [UUID: Int] = [:]
        for type in typeModels { remoteByLocalID[type.id] = type.remoteID }
        for subject in subjectModels { remoteByLocalID[subject.id] = subject.remoteID }

        var byCell: [Int: [Int: EvaluationMark]] = [:]
        for evaluation in evaluationModels {
            guard let subjectRemoteID = remoteByLocalID[evaluation.subjectID],
                  let typeRemoteID = remoteByLocalID[evaluation.evaluationTypeID] else { continue }
            byCell[subjectRemoteID, default: [:]][typeRemoteID] = EvaluationMark(
                remoteID: evaluation.remoteID,
                date: evaluation.date,
                grade: evaluation.grade,
                gradeDescription: evaluation.gradeDescription,
                isPositive: evaluation.isPositive,
                item: evaluation.item,
                itemDescription: evaluation.itemDescription
            )
        }

        let columns = typeModels.map {
            EvaluationColumn(
                id: $0.remoteID,
                abbreviation: $0.abbreviation,
                description: $0.typeDescription,
                startDate: $0.startDate
            )
        }
        let rows = subjectModels.map { subject in
            EvaluationRow(
                id: subject.remoteID,
                abbreviation: subject.abbreviation,
                description: subject.subjectDescription,
                marks: byCell[subject.remoteID] ?? [:]
            )
        }

        return EvaluationsOverview(
            schoolYearLabel: schoolYear.label,
            columns: columns,
            rows: rows,
            finalEvaluations: finalModels.map {
                FinalEvaluationSummary(
                    enrollmentID: $0.enrollmentID,
                    endOfYearDescription: $0.endOfYearDescription,
                    isEndOfYearPositive: $0.isEndOfYearPositive,
                    endOfCycleDescription: $0.endOfCycleDescription,
                    isEndOfCyclePositive: $0.isEndOfCyclePositive
                )
            }
        )
    }

    private func findOrCreateSchoolYear(childID: UUID, label: String) throws -> StoredSchoolYear {
        let descriptor = FetchDescriptor<StoredSchoolYear>(
            predicate: #Predicate { $0.childID == childID && $0.label == label }
        )
        if let existing = try context.fetch(descriptor).first {
            return existing
        }
        let created = StoredSchoolYear(childID: childID, label: label)
        context.insert(created)
        return created
    }

    private func deleteContents(of schoolYearID: UUID) throws {
        for evaluation in try context.fetch(
            FetchDescriptor<StoredEvaluation>(predicate: #Predicate { $0.schoolYearID == schoolYearID })
        ) {
            context.delete(evaluation)
        }
        for type in try context.fetch(
            FetchDescriptor<StoredEvaluationType>(predicate: #Predicate { $0.schoolYearID == schoolYearID })
        ) {
            context.delete(type)
        }
        for subject in try context.fetch(
            FetchDescriptor<StoredSubject>(predicate: #Predicate { $0.schoolYearID == schoolYearID })
        ) {
            context.delete(subject)
        }
        for final in try context.fetch(
            FetchDescriptor<StoredFinalEvaluation>(predicate: #Predicate { $0.schoolYearID == schoolYearID })
        ) {
            context.delete(final)
        }
    }
}

// MARK: - In-memory

/// In-memory evaluation store for tests and previews.
public actor InMemoryEvaluationStore: EvaluationStore {
    private var overviews: [UUID: EvaluationsOverview] = [:]
    private var photos: [UUID: Data] = [:]
    private var calendar: Calendar
    private var now: () -> Date

    public init(calendar: Calendar = GiaeClient.defaultCalendar, now: @escaping () -> Date = Date.init) {
        self.calendar = calendar
        self.now = now
    }

    @discardableResult
    public func replaceEvaluations(_ snapshot: GiaeEvaluationsSnapshot, for childID: UUID) async throws -> String {
        guard !snapshot.types.isEmpty else {
            return overviews[childID]?.schoolYearLabel ?? ""
        }

        let label = EvaluationsOverviewBuilder.label(for: snapshot, calendar: calendar, now: now())
        overviews[childID] = EvaluationsOverviewBuilder.makeOverview(
            label: label,
            types: snapshot.types,
            subjects: snapshot.subjects,
            evaluations: snapshot.evaluations,
            finalEvaluations: snapshot.finalEvaluations
        )
        return label
    }

    public func latestOverview(for childID: UUID) async throws -> EvaluationsOverview? {
        overviews[childID]
    }

    public func setPhotoData(_ data: Data?, for childID: UUID) async throws {
        if let data {
            photos[childID] = data
        } else {
            photos[childID] = nil
        }
    }

    public func deleteEvaluations(for childID: UUID) async throws {
        overviews[childID] = nil
    }

    public func photoData(for childID: UUID) -> Data? {
        photos[childID]
    }
}
