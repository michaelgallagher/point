import Foundation
import VaultKit

/// A topic a note might be on, going by the notes most like it. Only ever offered: nothing is
/// written until it's picked.
public struct TopicSuggestion: Equatable, Sendable, Identifiable {
    /// As the vault's notes write it: "[[Housing]]".
    public var value: String
    public var name: String
    /// 0 to about 1.4: the share of the likest notes on it, more if the note names it.
    public var score: Double
    /// How many of the likest notes are on it, of how many.
    public var notes: Int
    public var of: Int
    public var id: String { name.lowercased() }

    /// Sure enough to offer unasked. On a real vault, about four in five were topics the note
    /// was already on (tried with its own hidden).
    public static let sure = 0.55
    /// Worth listing when the topics are being edited: about two in three.
    public static let likely = 0.4

    /// The notes compared with, at most: the likest.
    static let neighbours = 12
    /// How much of each text is compared: its start says what it's about, and a long source
    /// takes as long to go through as fifty meetings.
    static let longestText = 4000
    /// A word in a title counts as much as several in the text.
    static let titleWeight = 3.0
    static let namedInTitle = 0.25, namedInText = 0.12
    /// A topic on fewer notes than this isn't one to suggest.
    static let leastNotes = 3
    /// A type is one that has topics if at least this share of its notes do.
    static let leastShareOfType = 0.4

    /// Ranks topics by the likest notes' votes, each as strong as it's alike.
    static func rank(_ alike: [(score: Double, topics: [String])], title: String, body: String,
                     known: [String: (value: String, name: String, count: Int)], excluding: Set<String>) -> [TopicSuggestion] {
        let nearest = alike.filter { $0.score > 0 }.sorted { $0.score > $1.score }.prefix(neighbours)
        let total = nearest.reduce(0) { $0 + $1.score }
        guard total > 0 else { return [] }
        var votes: [String: (share: Double, notes: Int)] = [:]
        for note in nearest {
            for topic in Set(note.topics) { votes[topic, default: (0, 0)].share += note.score / total; votes[topic]!.notes += 1 }
        }
        // A topic's own note isn't on itself.
        let excluding = excluding.union([title.lowercased()])
        let title = phrase(title), body = phrase(body)
        return votes.compactMap { key, vote -> TopicSuggestion? in
            guard !excluding.contains(key), let topic = known[key], topic.count >= leastNotes else { return nil }
            let name = phrase(topic.name), isInTitle = title.contains(name)
            let score = vote.share + (isInTitle ? namedInTitle : 0) + (isInTitle || body.contains(name) ? namedInText : 0)
            guard score >= likely else { return nil }
            return TopicSuggestion(value: topic.value, name: topic.name, score: score, notes: vote.notes, of: nearest.count)
        }.sorted { $0.score != $1.score ? $0.score > $1.score : $0.name < $1.name }
    }

    /// Its words alone, in lower case without accents, with a space either side, so one phrase
    /// is found in another only as whole words.
    static func phrase(_ text: String) -> String {
        " " + words(text).joined(separator: " ") + " "
    }

    static func words(_ text: String) -> [String] {
        text.lowercased().folding(options: .diacriticInsensitive, locale: nil).split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// A title's words, less any date.
    static func titleWords(_ title: String) -> Set<String> {
        Set(words(title).filter { $0.count >= 2 && !$0.allSatisfy(\.isNumber) })
    }

    /// A text's word weights, its title's words counting for more, the whole of length one.
    static func weights(_ counts: [String: Int], title: Set<String>, notes: [String: Int], total: Int) -> [String: Double] {
        var weights: [String: Double] = [:]
        for word in Set(counts.keys).union(title) {
            guard let having = notes[word], having > 1, having < total else { continue }
            let count = counts[word].map { 1 + log(Double($0)) } ?? 0
            weights[word] = (count + (title.contains(word) ? titleWeight : 0)) * log(Double(total) / Double(having))
        }
        let length = weights.values.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return length > 0 ? weights.mapValues { $0 / length } : [:]
    }
}

extension SearchIndex {
    /// Topics a note might be on that it doesn't say, best first; often none. Compared outside
    /// the index, so nothing waits for it.
    /// - Parameter having: the topics it already has, by name.
    public nonisolated func topicSuggestions(for body: String, title: String, of id: Note.ID, having: [String] = [],
                                             property: String = "topics") async throws -> [TopicSuggestion] {
        let counts = Closeness.words(in: String(body.prefix(TopicSuggestion.longestText))).counts, titleWords = TopicSuggestion.titleWords(title)
        guard !counts.isEmpty || !titleWords.isEmpty, let total = try await noteCount(), total > 0 else { return [] }
        let known = try await knownTopics(property)
        guard !known.isEmpty else { return [] }
        var frequency = try await notesHaving(Array(Set(counts.keys).union(titleWords)))
        let own = TopicSuggestion.weights(counts, title: titleWords, notes: frequency, total: total)
        let asked = own.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(40)
        guard !asked.isEmpty else { return [] }
        let match = asked.map { "\"\($0.key)\"" }.joined(separator: " OR ")
        let others = try await topicTexts(matching: match, property: property, excluding: id).map {
            (topics: $0.topics, title: TopicSuggestion.titleWords($0.title), counts: Closeness.words(in: $0.body).counts)
        }
        try Task.checkCancellation()
        let unknown = others.reduce(into: Set<String>()) { $0.formUnion($1.counts.keys); $0.formUnion($1.title) }.subtracting(frequency.keys)
        frequency.merge(try await notesHaving(Array(unknown))) { first, _ in first }
        let alike = others.map { other -> (score: Double, topics: [String]) in
            let theirs = TopicSuggestion.weights(other.counts, title: other.title, notes: frequency, total: total)
            return (own.reduce(0) { $0 + $1.value * (theirs[$1.key] ?? 0) }, other.topics.map { $0.lowercased() })
        }
        return TopicSuggestion.rank(alike, title: title, body: body, known: known, excluding: Set(having.map { $0.lowercased() }))
    }

    /// Whether notes of a type (or with none) have topics as a rule: a meeting does, a daily
    /// note or a recipe doesn't.
    public func usesTopics(type: String, typeProperty: String, property: String = "topics") throws -> Bool {
        let of = type.isEmpty
            ? "SELECT row FROM notes WHERE row NOT IN (SELECT note FROM property_values WHERE name = ?)"
            : "SELECT note FROM property_values WHERE name = ? AND value = ? COLLATE NOCASE"
        let values: [any Sendable] = type.isEmpty ? [typeProperty.lowercased()] : [typeProperty.lowercased(), type]
        guard let all = try db.query("SELECT count(*) FROM (\(of))", values).first?[0] as? Int, all > 0,
              let with = try db.query("SELECT count(DISTINCT note) FROM property_values WHERE name = ? AND note IN (\(of))",
                                      [property] + values).first?[0] as? Int else { return false }
        return Double(with) / Double(all) >= TopicSuggestion.leastShareOfType
    }

    /// Every topic, by its name in lower case, written as most notes write it.
    private func knownTopics(_ property: String) throws -> [String: (value: String, name: String, count: Int)] {
        var known: [String: (value: String, name: String, count: Int)] = [:]
        for row in try db.query("SELECT value, count(*) FROM property_values WHERE name = ? GROUP BY value ORDER BY count(*) DESC, value", [property]) {
            guard let value = row[0] as? String, let count = row[1] as? Int, let name = Recall.personName(value) else { continue }
            known[name.lowercased(), default: (value, name, 0)].count += count
        }
        return known
    }

    /// The notes with topics that best match a query, by the index's own ranking.
    private func topicTexts(matching match: String, property: String, excluding id: Note.ID) throws -> [(title: String, body: String, topics: [String])] {
        let rows = try db.query("""
            SELECT n.row, n.title, substr(n.body, 1, \(TopicSuggestion.longestText)) FROM words JOIN notes n ON n.row = words.rowid
            WHERE words MATCH ? AND n.id != ? AND n.row IN (SELECT note FROM property_values WHERE name = ?)
            ORDER BY bm25(words, 3.0, 1.0, 0.0) LIMIT 40
            """, ["{title body} : (\(match))", id, property])
        return try rows.compactMap { row in
            guard let number = row[0] as? Int, let title = row[1] as? String, let body = row[2] as? String else { return nil }
            let topics = try db.query("SELECT value FROM property_values WHERE note = ? AND name = ?", [number, property])
                .compactMap { ($0[0] as? String).flatMap(Recall.personName) }
            return (title, body, topics)
        }
    }
}
