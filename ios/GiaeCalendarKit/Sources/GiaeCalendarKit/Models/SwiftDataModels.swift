import Foundation
import SwiftData

/// SwiftData mirror of the Rails `children` table.
///
/// Credentials are deliberately absent: `giae_username`/`giae_password` live in
/// the Keychain via `CredentialStore`, keyed by `credentialID`. Storing them in
/// SwiftData would put them in the store file, which is backed up unencrypted
/// to iCloud in some configurations.
@Model
public final class StoredChild {
    @Attribute(.unique) public var id: UUID
    /// Points at the Keychain entry holding the GIAE card number and PIN.
    public var credentialID: UUID
    public var displayName: String
    public var schoolName: String?
    public var schoolCode: String
    public var photoData: Data?
    public var lastRefreshedAt: Date?
    /// The Rails app orders children by insertion; the picker shows the same
    /// order the user added them in.
    public var sortIndex: Int
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        credentialID: UUID = UUID(),
        displayName: String,
        schoolName: String? = nil,
        schoolCode: String = GiaeCredentials.defaultSchoolCode,
        photoData: Data? = nil,
        lastRefreshedAt: Date? = nil,
        sortIndex: Int = 0,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.credentialID = credentialID
        self.displayName = displayName
        self.schoolName = schoolName
        self.schoolCode = schoolCode
        self.photoData = photoData
        self.lastRefreshedAt = lastRefreshedAt
        self.sortIndex = sortIndex
        self.createdAt = createdAt
    }
}

/// Mirror of `meal_tickets`, including the unique `[child_id, date]` index.
@Model
public final class StoredMealTicket {
    @Attribute(.unique) public var id: UUID
    public var childID: UUID
    /// Midnight UTC, matching the UTC calendar the scraper parsing uses.
    public var date: Date
    public var bought: Bool
    public var dishTypeRawValue: String?
    public var updatedAt: Date

    public var dishType: DishType? {
        get { dishTypeRawValue.flatMap(DishType.init(rawValue:)) }
        set { dishTypeRawValue = newValue?.rawValue }
    }

    public init(
        id: UUID = UUID(),
        childID: UUID,
        date: Date,
        bought: Bool,
        dishType: DishType?,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.childID = childID
        self.date = date
        self.bought = bought
        self.dishTypeRawValue = dishType?.rawValue
        self.updatedAt = updatedAt
    }
}

/// Mirror of `meal_details`. `period` distinguishes the normal menu from the
/// `Almoço Vegetariano` row for the same date.
@Model
public final class StoredMealDetail {
    @Attribute(.unique) public var id: UUID
    public var childID: UUID
    public var date: Date
    public var period: String
    public var soup: String?
    public var mainDish: String?
    public var vegetables: String?
    public var dessert: String?
    public var bread: String?
    public var updatedAt: Date

    public init(
        id: UUID = UUID(),
        childID: UUID,
        date: Date,
        period: String,
        soup: String? = nil,
        mainDish: String? = nil,
        vegetables: String? = nil,
        dessert: String? = nil,
        bread: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.childID = childID
        self.date = date
        self.period = period
        self.soup = soup
        self.mainDish = mainDish
        self.vegetables = vegetables
        self.dessert = dessert
        self.bread = bread
        self.updatedAt = updatedAt
    }
}

/// Mirror of `saldo_records`. Rows are appended, never updated, because
/// `SaldoRecord.latest` reads the newest one; that history is the point.
@Model
public final class StoredSaldoRecord {
    @Attribute(.unique) public var id: UUID
    public var childID: UUID
    public var cents: Int
    public var createdAt: Date

    public init(
        id: UUID = UUID(),
        childID: UUID,
        cents: Int,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.childID = childID
        self.cents = cents
        self.createdAt = createdAt
    }
}

/// Mirror of `notifications`.
@Model
public final class StoredNotification {
    @Attribute(.unique) public var id: UUID
    public var childID: UUID?
    public var title: String
    public var body: String
    public var createdAt: Date
    public var readAt: Date?

    public init(
        id: UUID = UUID(),
        childID: UUID?,
        title: String,
        body: String,
        createdAt: Date = Date(),
        readAt: Date? = nil
    ) {
        self.id = id
        self.childID = childID
        self.title = title
        self.body = body
        self.createdAt = createdAt
        self.readAt = readAt
    }
}

// MARK: - Evaluations
//
// These follow the same flat-foreign-key convention as the tables above rather
// than SwiftData `@Relationship`s, so cascade deletion is the store's job.

/// Mirror of `school_years`. `label` is derived from the earliest evaluation
/// period start date, e.g. `2025/2026`.
@Model
public final class StoredSchoolYear {
    @Attribute(.unique) public var id: UUID
    public var childID: UUID
    public var label: String
    public var createdAt: Date

    /// Port of `SchoolYear.label_from_date`: the school year turns over in
    /// September.
    public static func label(from date: Date, calendar: Calendar = GiaeClient.defaultCalendar) -> String {
        let parts = calendar.dateComponents([.year, .month], from: date)
        let year = parts.year ?? 1970
        let month = parts.month ?? 1
        if month >= 9 {
            return "\(year)/\(year + 1)"
        } else {
            return "\(year - 1)/\(year)"
        }
    }

    public init(
        id: UUID = UUID(),
        childID: UUID,
        label: String,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.childID = childID
        self.label = label
        self.createdAt = createdAt
    }
}

/// Mirror of `evaluation_types` — the column headers of the grades table.
@Model
public final class StoredEvaluationType {
    @Attribute(.unique) public var id: UUID
    public var schoolYearID: UUID
    /// GIAE's `idtipoavaliacao`, unique within the school year.
    public var remoteID: Int
    public var typeDescription: String?
    public var abbreviation: String?
    public var startDate: Date?

    public init(
        id: UUID = UUID(),
        schoolYearID: UUID,
        remoteID: Int,
        typeDescription: String? = nil,
        abbreviation: String? = nil,
        startDate: Date? = nil
    ) {
        self.id = id
        self.schoolYearID = schoolYearID
        self.remoteID = remoteID
        self.typeDescription = typeDescription
        self.abbreviation = abbreviation
        self.startDate = startDate
    }
}

/// Mirror of `subjects` — the row labels of the grades table.
@Model
public final class StoredSubject {
    @Attribute(.unique) public var id: UUID
    public var schoolYearID: UUID
    /// GIAE's `idmatriculadisciplina`, the key evaluations point at.
    public var remoteID: Int
    public var disciplineID: Int?
    public var abbreviation: String?
    public var subjectDescription: String?
    public var order: Int?

    public init(
        id: UUID = UUID(),
        schoolYearID: UUID,
        remoteID: Int,
        disciplineID: Int? = nil,
        abbreviation: String? = nil,
        subjectDescription: String? = nil,
        order: Int? = nil
    ) {
        self.id = id
        self.schoolYearID = schoolYearID
        self.remoteID = remoteID
        self.disciplineID = disciplineID
        self.abbreviation = abbreviation
        self.subjectDescription = subjectDescription
        self.order = order
    }
}

/// Mirror of `evaluations` — one cell of the grades table.
///
/// `remoteID` is GIAE's `idavaliacao`; the Ruby schema also allows several
/// nullable descriptive columns that the iOS UI never reads, so only the ones
/// `avaliacoes/index.html.erb` uses are mirrored.
@Model
public final class StoredEvaluation {
    @Attribute(.unique) public var id: UUID
    public var schoolYearID: UUID
    public var evaluationTypeID: UUID
    public var subjectID: UUID
    public var remoteID: Int?
    public var date: Date?
    public var grade: String?
    public var gradeDescription: String?
    public var isPositive: Bool?
    public var item: String?
    public var itemDescription: String?
    public var isFinal: Bool

    public init(
        id: UUID = UUID(),
        schoolYearID: UUID,
        evaluationTypeID: UUID,
        subjectID: UUID,
        remoteID: Int? = nil,
        date: Date? = nil,
        grade: String? = nil,
        gradeDescription: String? = nil,
        isPositive: Bool? = nil,
        item: String? = nil,
        itemDescription: String? = nil,
        isFinal: Bool = false
    ) {
        self.id = id
        self.schoolYearID = schoolYearID
        self.evaluationTypeID = evaluationTypeID
        self.subjectID = subjectID
        self.remoteID = remoteID
        self.date = date
        self.grade = grade
        self.gradeDescription = gradeDescription
        self.isPositive = isPositive
        self.item = item
        self.itemDescription = itemDescription
        self.isFinal = isFinal
    }
}

/// Mirror of `final_evaluations` — the end-of-year / end-of-cycle outcomes.
@Model
public final class StoredFinalEvaluation {
    @Attribute(.unique) public var id: UUID
    public var schoolYearID: UUID
    public var enrollmentID: Int?
    public var endOfYearDescription: String?
    public var isEndOfYearPositive: Bool?
    public var endOfCycleDescription: String?
    public var isEndOfCyclePositive: Bool?

    public init(
        id: UUID = UUID(),
        schoolYearID: UUID,
        enrollmentID: Int? = nil,
        endOfYearDescription: String? = nil,
        isEndOfYearPositive: Bool? = nil,
        endOfCycleDescription: String? = nil,
        isEndOfCyclePositive: Bool? = nil
    ) {
        self.id = id
        self.schoolYearID = schoolYearID
        self.enrollmentID = enrollmentID
        self.endOfYearDescription = endOfYearDescription
        self.isEndOfYearPositive = isEndOfYearPositive
        self.endOfCycleDescription = endOfCycleDescription
        self.isEndOfCyclePositive = isEndOfCyclePositive
    }
}
