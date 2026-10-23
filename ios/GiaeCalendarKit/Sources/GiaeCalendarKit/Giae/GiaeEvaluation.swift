import Foundation

/// The `avaliacoesaluno` payload, as GIAE returns it.
///
/// Port of `GiaeScraperService#fetch_avaliacoes`, which POSTs
/// `{"acao":"get_dados_iniciais"}` and pulls five fields out of the response:
/// `tiposavaliacoes`, `disciplinas`, `avaliacoesnc`, `avaliacaofinal`, and the
/// `guidutente` used to build the photo URL.
///
/// GIAE sends every one of those as either a JSON **string** or a real array
/// depending on the field and the day, so `FlexibleJSONArray` accepts both.
public struct GiaeEvaluationsSnapshot: Sendable, Equatable {
    public var types: [GiaeEvaluationType]
    public var subjects: [GiaeSubject]
    public var evaluations: [GiaeEvaluation]
    public var finalEvaluations: [GiaeFinalEvaluation]
    public var userGuid: String?

    public init(
        types: [GiaeEvaluationType],
        subjects: [GiaeSubject],
        evaluations: [GiaeEvaluation],
        finalEvaluations: [GiaeFinalEvaluation],
        userGuid: String?
    ) {
        self.types = types
        self.subjects = subjects
        self.evaluations = evaluations
        self.finalEvaluations = finalEvaluations
        self.userGuid = userGuid
    }
}

/// A column in the evaluations table, e.g. "1st period" (`idtipoavaliacao`).
public struct GiaeEvaluationType: Sendable, Equatable, Identifiable {
    public let id: Int
    public let description: String?
    public let abbreviation: String?
    public let startDate: Date?

    public init(id: Int, description: String?, abbreviation: String?, startDate: Date?) {
        self.id = id
        self.description = description
        self.abbreviation = abbreviation
        self.startDate = startDate
    }
}

/// A row in the evaluations table, e.g. "Mathematics".
public struct GiaeSubject: Sendable, Equatable, Identifiable {
    public let id: Int
    public let disciplineId: Int?
    public let abbreviation: String?
    public let description: String?
    public let order: Int?

    public init(id: Int, disciplineId: Int?, abbreviation: String?, description: String?, order: Int?) {
        self.id = id
        self.disciplineId = disciplineId
        self.abbreviation = abbreviation
        self.description = description
        self.order = order
    }
}

/// One grade cell: the mark a child got in one subject for one period.
public struct GiaeEvaluation: Sendable, Equatable, Identifiable {
    public let id: Int?
    public let subjectId: Int?
    public let typeId: Int?
    public let date: Date?
    public let grade: String?
    public let gradeDescription: String?
    public let isPositive: Bool?
    public let item: String?
    public let itemDescription: String?
    public let userGuid: String?

    public init(
        id: Int?,
        subjectId: Int?,
        typeId: Int?,
        date: Date?,
        grade: String?,
        gradeDescription: String?,
        isPositive: Bool?,
        item: String?,
        itemDescription: String?,
        userGuid: String?
    ) {
        self.id = id
        self.subjectId = subjectId
        self.typeId = typeId
        self.date = date
        self.grade = grade
        self.gradeDescription = gradeDescription
        self.isPositive = isPositive
        self.item = item
        self.itemDescription = itemDescription
        self.userGuid = userGuid
    }
}

/// The end-of-year (RFA) and end-of-cycle (RFC) outcomes.
public struct GiaeFinalEvaluation: Sendable, Equatable, Identifiable {
    public let enrollmentId: Int?
    public let endOfYearDescription: String?
    public let isEndOfYearPositive: Bool?
    public let endOfCycleDescription: String?
    public let isEndOfCyclePositive: Bool?

    public var id: String {
        "\(enrollmentId?.description ?? "-")-\(endOfYearDescription ?? "")-\(endOfCycleDescription ?? "")"
    }

    public init(
        enrollmentId: Int?,
        endOfYearDescription: String?,
        isEndOfYearPositive: Bool?,
        endOfCycleDescription: String?,
        isEndOfCyclePositive: Bool?
    ) {
        self.enrollmentId = enrollmentId
        self.endOfYearDescription = endOfYearDescription
        self.isEndOfYearPositive = isEndOfYearPositive
        self.endOfCycleDescription = endOfCycleDescription
        self.isEndOfCyclePositive = isEndOfCyclePositive
    }
}

// MARK: - Wire types

/// `tiposavaliacoes` and friends, which GIAE encodes as a JSON string on some
/// responses and as a real array on others.
struct FlexibleJSONArray<T: Decodable>: Decodable {
    let value: [T]

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()

        if let array = try? container.decode([T].self) {
            value = array
            return
        }

        if let json = try? container.decode(String.self) {
            // GIAE pads these with whitespace, and occasionally wraps them in
            // an extra layer of JSON.
            let data = Data(json.trimmingCharacters(in: .whitespacesAndNewlines).utf8)
            if let array = try? JSONDecoder().decode([T].self, from: data) {
                value = array
                return
            }
            if let nested = try? JSONDecoder().decode(FlexibleJSONArray<T>.self, from: data) {
                value = nested.value
                return
            }
        }

        value = []
    }
}

/// The raw `get_dados_iniciais` response. Every field is optional because a
/// child with no evaluations yet comes back with several of them missing.
struct GiaeDadosIniciaisEnvelope: Decodable {
    var tiposavaliacoes: FlexibleJSONArray<RawEvaluationType>?
    var disciplinas: FlexibleJSONArray<RawSubject>?
    var avaliacoesnc: FlexibleJSONArray<RawEvaluation>?
    var avaliacaofinal: FlexibleJSONArray<RawFinalEvaluation>?
}

struct RawEvaluationType: Decodable {
    var idtipoavaliacao: FlexibleInt?
    var descricao: String?
    var sigla: String?
    var datainicio: String?
}

struct RawSubject: Decodable {
    var idmatriculadisciplina: FlexibleInt?
    var iddisciplina: FlexibleInt?
    var sigla: String?
    var descricao: String?
    var ordem: FlexibleInt?
}

struct RawEvaluation: Decodable {
    var idavaliacao: FlexibleInt?
    var idmatriculadisciplina: FlexibleInt?
    var idtipoavaliacao: FlexibleInt?
    var data: String?
    var avaliacao: String?
    var avaliacaodescricao: String?
    var positiva: FlexibleBool?
    var alinea: String?
    var alineadescricao: String?
    var sintesedescritiva: String?
    var disciplina: String?
    var tipoavaliacao: String?
    var situacao: String?
    var dataresultadofinal: String?
    var idmrf: FlexibleInt?
    var ativo: FlexibleBool?
    var guidutente: String?
}

struct RawFinalEvaluation: Decodable {
    var idmatricula: FlexibleInt?
    var descricaorfa: String?
    var positivorfa: FlexibleBool?
    var descricaorfc: String?
    var positivorfc: FlexibleBool?
}

/// GIAE returns these identifiers as JSON numbers on one response and as
/// strings on the next.
struct FlexibleInt: Decodable {
    let value: Int?

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let int = try? container.decode(Int.self) {
            value = int
        } else if let double = try? container.decode(Double.self) {
            value = Int(double)
        } else if let string = try? container.decode(String.self),
                  let int = Int(string.trimmingCharacters(in: .whitespaces)) {
            value = int
        } else {
            value = nil
        }
    }
}

/// Port of `GiaeScraperService#fetch_info`.
///
/// Rails reads this during login to fill in the child's real name and school,
/// and to get the `fotoutente` filename the photo URL is built from. Without it
/// the app only ever knows the card number.
public struct GiaeChildInfo: Sendable, Equatable {
    public let userName: String?
    public let schoolName: String?
    public let photoFileName: String?

    public init(userName: String?, schoolName: String?, photoFileName: String?) {
        self.userName = userName
        self.schoolName = schoolName
        self.photoFileName = photoFileName
    }
}

/// How to locate a child's photo on `aemgn.giae.pt`.
///
/// The Rails job picks between two URL shapes and using the wrong one 404s:
/// `fotoutente` is already a path, whereas a bare `guidutente` has to be
/// combined with the card number.
public enum GiaePhotoReference: Sendable, Equatable {
    /// GIAE's `fotoutente`, used verbatim as the path after the host.
    case fileName(String)
    /// A `guidutente` from the `avaliacoesaluno` payload, which is only a path
    /// once paired with the card number.
    case guid(String)

    /// True when the reference carries no usable identifier. That means the
    /// child simply has no photo, which is not a failure worth throwing for.
    var isEmpty: Bool {
        switch self {
        case .fileName(let value), .guid(let value):
            return value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    func url(photoHost: URL, username: String) throws -> URL {
        switch self {
        case .fileName(let fileName):
            let trimmed = fileName.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                throw GiaeError.transport("empty photo filename")
            }
            // The filename can already carry directories, e.g. `fotos/x.jpg`.
            return photoHost.appending(path: trimmed)
        case .guid(let guid):
            let trimmed = guid.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                throw GiaeError.transport("empty photo guid")
            }
            return photoHost
                .appending(path: "temp_files")
                .appending(path: "fotos_utentes")
                .appending(path: "\(username)_\(trimmed).jpg")
        }
    }
}
