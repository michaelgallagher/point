import Foundation
import VaultKit

/// Which earlier note is "last time" for a note, such as the previous meeting: of the same type
/// and dated earlier, the one most like it.
/// 1. The newest of the same meeting: with the same title, without its day ("2026-12-14 - Design
///    review" follows "2026-12-07 - Design review"), or exactly the same people ("Catch-up with
///    Sam" before "Sam Lee").
/// 2. Else the most people in common, then the most topics: for a group, its last meeting,
///    rather than a one-to-one with one of its members.
/// 3. Then the newest.
/// It needs a type, a day, and people or topics (a project): a meeting about a project, with no
/// people, has a last time too.
public struct RecallLastTime: Equatable, Sendable {
    public var type: String
    public var day: String
    /// Its people and topics, by name, in lower case.
    public var people: Set<String>
    public var topics: Set<String>
    /// Its name without its day, in lower case ("design review"); empty if that's all it is.
    public var title: String
    public var personProperties: [String]
    public var topicProperties: [String]
    public var typeProperty: String

    /// How many of the newest earlier notes sharing anything are weighed.
    public static let weighed = 300

    public init?(frontmatter: Frontmatter?, name: String, typeProperty: String = "type",
                 personProperties: [String] = ["people"], topicProperties: [String] = ["topics"]) {
        guard let frontmatter else { return nil }
        func values(_ key: String) -> [String] {
            frontmatter.properties.filter { $0.key.caseInsensitiveCompare(key) == .orderedSame }.flatMap(\.values)
        }
        guard let type = values(typeProperty).first?.trimmingCharacters(in: .whitespaces), !type.isEmpty,
              let day = values("date").lazy.compactMap(Recall.day).first ?? Recall.day(name) else { return nil }
        let people = Set(personProperties.flatMap(values).compactMap(Recall.personName).map { $0.lowercased() })
        let topics = Set(topicProperties.flatMap(values).compactMap(Recall.personName).map { $0.lowercased() })
        guard !people.isEmpty || !topics.isEmpty else { return nil }
        self.type = type
        self.day = day
        self.people = people
        self.topics = topics
        title = Self.title(of: name)
        self.personProperties = personProperties
        self.topicProperties = topicProperties
        self.typeProperty = typeProperty
    }

    /// The earlier notes of its type sharing any of its people or topics, newest first.
    public var query: NoteQuery {
        let shares: [NoteQuery.Filter] = personProperties.flatMap { key in people.map { .property(key, .equals($0)) } }
            + topicProperties.flatMap { key in topics.map { .property(key, .equals($0)) } }
        return NoteQuery([.property(typeProperty, .equals(type)), .any(shares), .property("date", .less(day))],
                         sort: [NoteQuery.Sort(.property("date"), descending: true), NoteQuery.Sort(.modified, descending: true)])
    }

    /// The properties to read of each candidate.
    public var keys: [String] { ["date", typeProperty] + personProperties + topicProperties }

    /// A name without its day or the marks around it, in lower case.
    public static func title(of name: String) -> String {
        shownTitle(of: name).lowercased()
    }

    /// A name without its day or the marks around it, as written: "2026-09-18 - Steering group"
    /// is "Steering group".
    public static func shownTitle(of name: String) -> String {
        name.replacingOccurrences(of: #"\s*[-–—_·]?\s*\d{4}-\d{2}-\d{2}\s*[-–—_·]?\s*"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet(charactersIn: " -–—_·.,").union(.whitespaces))
    }

    /// Whether another note's name has the same title as this one's (and it has one).
    public func hasSameTitle(_ name: String) -> Bool {
        !title.isEmpty && Self.title(of: name) == title
    }

    /// The one most like it among notes (by id, with their name and values from the index, by
    /// property in lower case): earlier, of its type. Nil if none.
    public func best(among ids: [String], name: (String) -> String?, values: [String: [String: [String]]]) -> String? {
        pick(among: ids, name: name, values: values)?.id
    }

    /// The one most like it, and whether it's the same meeting (by title or people), so truly
    /// "last time", or only the most like it.
    public func pick(among ids: [String], name: (String) -> String?,
                     values: [String: [String: [String]]]) -> (id: String, isSameMeeting: Bool)? {
        var best: (id: String, score: (Int, Int, Int, String))?
        for id in ids {
            let row = values[id] ?? [:]
            guard row[typeProperty.lowercased()]?.first?.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(type) == .orderedSame,
                  let day = row["date"]?.lazy.compactMap(Recall.day).first ?? name(id).flatMap(Recall.day), day < self.day else { continue }
            func names(_ keys: [String]) -> Set<String> {
                Set(keys.flatMap { row[$0.lowercased()] ?? [] }.compactMap(Recall.personName).map { $0.lowercased() })
            }
            let theirPeople = names(personProperties)
            let same = (name(id).map(hasSameTitle) ?? false) || (!people.isEmpty && theirPeople == people)
            let people = theirPeople.intersection(self.people).count, topics = names(topicProperties).intersection(self.topics).count
            guard same || people + topics > 0 else { continue }
            // The same meeting: only how new it is counts.
            let score = same ? (1, 0, 0, day) : (0, people, topics, day)
            if best.map({ score > $0.score }) ?? true { best = (id, score) }
        }
        return best.map { ($0.id, $0.score.0 == 1) }
    }
}
