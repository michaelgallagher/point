import Foundation
import VaultKit

/// Where each of a list's columns goes in a row on the iPhone, which has no room for a table:
/// a status as a chip and a rating as a star, at the right, and the rest on a line under the
/// title. Worked out from what each property holds, so there's nothing to set up.
public struct ListRowLayout: Hashable, Sendable {
    /// The column shown as a chip, if any.
    public private(set) var chip: String?
    /// The column shown as a number and a star, if any.
    public private(set) var rating: String?
    /// The rest, in the list's order.
    public private(set) var details: [String]

    /// The most values a property can have and still be taken for a status, if it's only its
    /// values that suggest it's one.
    private static let fewChoices = 8

    public init(columns: [String], in vocabulary: ListVocabulary) {
        var chips: [String] = [], rating: String?
        for column in columns where ListDefinition.field(named: column) == nil {
            let kind = vocabulary.kind(ofProperty: column), name = column.lowercased()
            if case .rating = kind {
                if rating == nil { rating = column }
            } else if name == "rating", kind == .number {
                if rating == nil { rating = column }
            } else if name == "status" {
                chips.insert(column, at: 0)
            } else if case .choice(let choices) = kind,
                      vocabulary.pointTypes.definition(forKey: column)?.type == .choice || choices.count <= Self.fewChoices {
                chips.append(column)
            }
        }
        let chip = chips.first, stars = rating
        self.chip = chip
        self.rating = stars
        details = columns.filter { $0 != chip && $0 != stars }
    }

    /// How far along a status says something is, for its chip's colour: `over` is anything not
    /// being done now, finished or put off.
    public enum Stage: Sendable { case underWay, over, other }

    private static let underWay: Set = ["active", "current", "doing", "drafting", "in progress", "in review", "ongoing", "reading", "started", "under way", "underway", "watching", "writing"]
    private static let over: Set = ["abandoned", "archived", "cancelled", "canceled", "closed", "complete", "completed", "done", "dropped", "finished", "on hold", "paused", "published", "read", "someday", "watched"]

    public static func stage(of status: String) -> Stage {
        let words = status.lowercased().replacingOccurrences(of: "-", with: " ").trimmingCharacters(in: .whitespaces)
        return underWay.contains(words) ? .underWay : over.contains(words) ? .over : .other
    }

    /// A rating as it's shown before its star ("4", "4.5"); nil if it isn't a number.
    public static func shown(rating: String) -> String? {
        guard let number = Double(rating.trimmingCharacters(in: .whitespaces)), number.isFinite, number > 0 else { return nil }
        return number.formatted(.number.precision(.fractionLength(0...1)))
    }
}
