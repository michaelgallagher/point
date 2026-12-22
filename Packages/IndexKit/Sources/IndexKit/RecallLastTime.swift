import Foundation
import VaultKit

/// Which earlier note is "last time" for a note, such as the previous meeting: of the same type
/// and dated earlier, the one most like it. Who comes to a meeting changes from week to week,
/// so its title says which meeting it is before its people do.
/// 1. The newest of the same meeting. That's one with the same title, without its day and
///    whatever its punctuation ("Work in flight", "work-in-flight"). Or one whose title has all
///    of the other's words ("App design group" and "Design group") and that shares someone or
///    a topic, in the last few months. Or the same people, where both titles name them ("Catch-up with Sam", "Sam Lee").
///    The same title comes first, unless it's much older than one of the others.
/// 2. Else, of the last few months, the most people in common, then the most topics, then the
///    newest: only the most like it, not called last time.
/// It needs a type and a day, and people or topics (a project); a meeting with neither has
/// only those with its title.
public struct RecallLastTime: Equatable, Sendable {
    public var type: String
    public var day: String
    /// Its people and topics, by name, in lower case.
    public var people: Set<String>
    public var topics: Set<String>
    /// Its name without its day, in lower case ("design review"); empty if that's all it is.
    public var title: String
    /// The title's words, in order, in lower case.
    private var words: [String]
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
        let words = Self.words(of: name)
        guard !people.isEmpty || !topics.isEmpty
                || (type.caseInsensitiveCompare(WeekRecall.meetingType) == .orderedSame && words.count >= 2) else { return nil }
        self.words = words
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
    /// Nil with no people or topics to share.
    public var query: NoteQuery? {
        let shares: [NoteQuery.Filter] = personProperties.flatMap { key in people.map { .property(key, .equals($0)) } }
            + topicProperties.flatMap { key in topics.map { .property(key, .equals($0)) } }
        guard !shares.isEmpty else { return nil }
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

    /// The words of a name's title: "UCD work-in-flight" has the same as "UCD work in flight".
    static func words(of name: String) -> [String] {
        title(of: name).split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// Words that say nothing about which meeting it is: "Check-in" isn't in every check-in's title.
    private static let general: Set<String> = ["check", "in", "catch", "up", "meeting", "meet", "call", "sync", "chat", "weekly", "monthly",
                                               "daily", "prep", "with", "and", "the", "a", "an", "of", "for", "on", "to", "notes", "review"]

    enum TitleMatch: Equatable { case same, within, none }

    /// How another note's title compares with this one's.
    func titleMatch(_ name: String) -> TitleMatch {
        guard !words.isEmpty else { return .none }
        let theirs = Self.words(of: name)
        if theirs == words { return .same }
        let (shorter, longer) = theirs.count < words.count ? (theirs, words) : (words, theirs)
        // Two telling words at least, all of them in the other.
        guard Set(shorter).subtracting(Self.general).count >= 2, Set(shorter).isSubset(of: longer) else { return .none }
        return .within
    }

    /// Whether a note may be the same meeting by its title: quick enough to ask of every note.
    public func mayHaveSameTitle(_ name: String) -> Bool {
        // Two titles that match share two words, or their only one.
        var left = min(2, words.count)
        for word in words where left > 0 && name.range(of: word, options: .caseInsensitive) != nil { left -= 1 }
        return left == 0 && titleMatch(name) != .none
    }

    /// The one most like it among notes (by id, with their name and values from the index, by
    /// property in lower case): earlier, of its type. Nil if none.
    public func best(among ids: [String], name: (String) -> String?, values: [String: [String: [String]]]) -> String? {
        pick(among: ids, name: name, values: values)?.id
    }

    /// How much older the same title may be than another sign of the same meeting, and still
    /// come first.
    static let staleAfterDays = 42
    /// How far back a note that's only like this one, or has only some of its title, counts.
    static let likeWithinDays = 90

    /// The one most like it, and whether it's the same meeting, so truly "last time", or only
    /// the most like it.
    public func pick(among ids: [String], name: (String) -> String?,
                     values: [String: [String: [String]]]) -> (id: String, isSameMeeting: Bool)? {
        var sameTitle: (id: String, day: String)?
        var sameOtherwise: (id: String, day: String)?
        var like: (id: String, score: (Int, Int, String))?
        let likeSince = Self.day(self.day, minus: Self.likeWithinDays)
        for id in ids {
            let row = values[id] ?? [:]
            guard row[typeProperty.lowercased()]?.first?.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare(type) == .orderedSame,
                  let theirName = name(id), let day = row["date"]?.lazy.compactMap(Recall.day).first ?? Recall.day(theirName),
                  day < self.day else { continue }
            func names(_ keys: [String]) -> Set<String> {
                Set(keys.flatMap { row[$0.lowercased()] ?? [] }.compactMap(Recall.personName).map { $0.lowercased() })
            }
            let theirPeople = names(personProperties), theirTopics = names(topicProperties)
            let sharedPeople = theirPeople.intersection(people), sharedTopics = theirTopics.intersection(topics)
            let match = titleMatch(theirName)
            if match == .same {
                if day > sameTitle?.day ?? "" { sameTitle = (id, day) }
                continue
            }
            // One that says neither who nor what can't be told apart by them.
            let isBare = (people.isEmpty && topics.isEmpty) || (theirPeople.isEmpty && theirTopics.isEmpty)
            let isNamedForThem = !people.isEmpty && theirPeople == people && Self.names(people, in: words) && Self.names(people, in: Self.words(of: theirName))
            if isNamedForThem || (match == .within && day >= likeSince && (isBare || !sharedPeople.isEmpty || !sharedTopics.isEmpty)) {
                if day > sameOtherwise?.day ?? "" { sameOtherwise = (id, day) }
                continue
            }
            guard !sharedPeople.isEmpty || !sharedTopics.isEmpty, day >= likeSince else { continue }
            let score = (sharedPeople.count, sharedTopics.count, day)
            if like.map({ score > $0.score }) ?? true { like = (id, score) }
        }
        if let title = sameTitle, let other = sameOtherwise {
            return (title.day < Self.day(other.day, minus: Self.staleAfterDays) ? other.id : title.id, true)
        }
        if let same = sameTitle ?? sameOtherwise { return (same.id, true) }
        return like.map { ($0.id, false) }
    }

    /// Whether a title's words name any of these people, by any of their names.
    private static func names(_ people: Set<String>, in words: [String]) -> Bool {
        let words = Set(words)
        return people.contains { person in person.split { !$0.isLetter }.contains { $0.count > 1 && words.contains(String($0)) } }
    }

    /// The day some days before another.
    private static func day(_ day: String, minus days: Int) -> String {
        guard let date = Recall.dayDate(day), let earlier = Calendar.current.date(byAdding: .day, value: -days, to: date) else { return "" }
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: earlier)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
