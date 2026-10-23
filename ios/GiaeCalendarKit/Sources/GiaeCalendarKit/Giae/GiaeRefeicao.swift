import Foundation

/// One `refeicoes` entry as GIAE returns it.
///
/// The Rails service reads these keys out of a `[String: Any]`. Decoding them
/// into a `Decodable` keeps the parser honest and testable, but every field has
/// to survive GIAE's habit of sending `true` as both a boolean and the string
/// `"true"`, so `FlexibleBool` handles both.
struct GiaeRefeicao: Decodable, Sendable {
    var data: String
    var comprada: FlexibleBool?
    var descricaoprato: String?
    var descricaoperiodo: String?
    var sopa: String?
    var prato: String?
    var vegetais: String?
    var sobremesa: String?
    var pao: String?

    /// `descricaoprato` decides the fish/beef dot in the month grid.
    var dishType: DishType? {
        DishType(rawDishDescription: descricaoprato)
    }

    /// GIAE lists a second row per date for the vegetarian menu; the Rails
    /// service labels it and keeps both rows in the details view.
    var isVegetarian: Bool {
        (descricaoprato ?? "").lowercased().contains("vegetariano")
    }
}

/// Whether the day's main course is beef or fish; drives the dot colour and
/// icon in the month grid.
public enum DishType: String, Codable, Sendable, CaseIterable {
    case meat
    case fish

    init?(rawDishDescription description: String?) {
        let text = (description ?? "").lowercased()
        if text.contains("carne") {
            self = .meat
        } else if text.contains("peixe") {
            self = .fish
        } else {
            return nil
        }
    }
}

/// GIAE sends `comprada` as `true`, `"true"`, `false` or `"false"`.
struct FlexibleBool: Decodable, Sendable {
    let value: Bool

    init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let bool = try? container.decode(Bool.self) {
            value = bool
        } else if let string = try? container.decode(String.self) {
            value = string.lowercased() == "true"
        } else {
            value = false
        }
    }
}
