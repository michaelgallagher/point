import Foundation
import VaultKit

/// A note whose text is about the same things as another's, and the words that say so.
public struct CloseNote: Equatable, Sendable {
    public var id: Note.ID
    /// 0 to 1: the same words, weighted by how rare they are in the vault.
    public var score: Double
    /// Whether that's enough to say they're about the same things. If not, they only have
    /// something in common: enough beside another reason, such as a topic.
    public var isClose: Bool
    /// The words that count most towards it, as the first note writes them, most telling first.
    public var words: [String]
}

/// Compares texts by the words they share, rare ones counting most (tf-idf and cosine): two
/// notes that both say "sidebar" and "Obsidian" are close; two that both say "design" aren't,
/// where most notes do.
enum Closeness {
    /// Fewer words than this say too little to compare.
    static let leastWords = 50
    /// A note is close from here. Below it, on a real vault, what's shared is chance.
    static let least = 0.17
    /// And without its most telling word: one rare word in common isn't a subject in common.
    static let leastWithoutBest = 0.12
    /// Something in common.
    static let leastInCommon = 0.1
    /// Words a draft's name and template have, whatever it's about.
    static let ignored: Set<String> = ["weeknote", "weeknotes", "tbd", "draft", "drafts", "post", "posts", "idea", "ideas",
                                       "title", "titles", "tag", "tags", "topic", "topics", "link", "links", "note", "notes"]

    /// How often each word is in a text, in lower case without accents as the index has them,
    /// and how it's first written. Addresses and code blocks are left out.
    static func words(in text: String) -> (counts: [String: Int], written: [String: String]) {
        var counts: [String: Int] = [:]
        var written: [String: String] = [:]
        for word in prose(text).split(whereSeparator: { !$0.isLetter && !$0.isNumber }) where word.count >= 3 {
            // Folding is slow, and plain letters have nothing to fold.
            let lowered = word.lowercased()
            let folded = lowered.utf8.allSatisfy { $0 < 128 } ? lowered : lowered.folding(options: .diacriticInsensitive, locale: nil)
            guard !ignored.contains(folded), !folded.allSatisfy(\.isNumber) else { continue }
            counts[folded, default: 0] += 1
            if written[folded] == nil { written[folded] = String(word) }
        }
        return (counts, written)
    }

    static func prose(_ text: String) -> String {
        var inCode = false
        return text.components(separatedBy: .newlines).filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { inCode.toggle(); return false }
            return !inCode
        }.joined(separator: "\n").replacing(/https?:\/\/\S+/, with: " ")
    }

    /// Each word's weight, the whole of length one. `notes` says how many notes have a word.
    static func weights(_ counts: [String: Int], notes: [String: Int], total: Int) -> [String: Double] {
        var weights: [String: Double] = [:]
        for (word, count) in counts {
            // In one note only, it's shared with none.
            guard let having = notes[word], having > 1, having < total else { continue }
            weights[word] = (1 + log(Double(count))) * log(Double(total) / Double(having))
        }
        let length = weights.values.reduce(0) { $0 + $1 * $1 }.squareRoot()
        return length > 0 ? weights.mapValues { $0 / length } : [:]
    }
}

extension SearchIndex {
    /// The notes with something in common with a text (the note `id`'s), closest first; often
    /// none is close. The comparing is done outside the index, so nothing waits for it.
    public nonisolated func closest(to text: String, of id: Note.ID) async throws -> [CloseNote] {
        let own = Closeness.words(in: text)
        guard own.counts.values.reduce(0, +) >= Closeness.leastWords,
              let total = try await noteCount() else { return [] }
        var having = try await notesHaving(Array(own.counts.keys))
        let telling = Closeness.weights(own.counts, notes: having, total: total)
        // Those having any of its most telling words, best first by the index's own ranking;
        // then compared word by word.
        let asked = telling.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(40)
        guard !asked.isEmpty else { return [] }
        let match = asked.map { "\"\($0.key)\"" }.joined(separator: " OR ")
        let others = try await texts(matching: match).compactMap { other -> (id: Note.ID, counts: [String: Int])? in
            guard other.id != id else { return nil }
            let counts = Closeness.words(in: other.body).counts
            return counts.values.reduce(0, +) >= Closeness.leastWords ? (other.id, counts) : nil
        }
        let unknown = Set(others.flatMap(\.counts.keys)).subtracting(having.keys)
        having.merge(try await notesHaving(Array(unknown))) { first, _ in first }
        return others.compactMap { other -> CloseNote? in
            let theirs = Closeness.weights(other.counts, notes: having, total: total)
            let shared = telling.compactMap { word, weight in theirs[word].map { (word: word, part: weight * $0) } }
                .sorted { $0.part != $1.part ? $0.part > $1.part : $0.word < $1.word }
            let score = shared.reduce(0) { $0 + $1.part }
            guard score >= Closeness.leastInCommon else { return nil }
            let isClose = score >= Closeness.least && score - (shared.first?.part ?? 0) >= Closeness.leastWithoutBest
            var stems = Set<String>()
            let words = shared.map(\.word).filter { stems.insert($0.hasSuffix("s") ? String($0.dropLast()) : $0).inserted }
            return CloseNote(id: other.id, score: score, isClose: isClose, words: words.prefix(4).map { own.written[$0] ?? $0 })
        }.sorted { $0.score != $1.score ? $0.score > $1.score : $0.id < $1.id }
    }

    func noteCount() throws -> Int? { try db.query("SELECT count(*) FROM notes", []).first?[0] as? Int }

    /// The texts best matching a query, by the index's own ranking.
    private func texts(matching match: String) throws -> [(id: Note.ID, body: String)] {
        try db.query("""
            SELECT n.id, n.body FROM words JOIN notes n ON n.row = words.rowid
            WHERE words MATCH ? ORDER BY bm25(words, 1.0, 1.0, 0.0) LIMIT 80
            """, ["{title body} : (\(match))"]).compactMap { row in
            guard let id = row[0] as? String, let body = row[1] as? String else { return nil }
            return (id, body)
        }
    }

    /// How many notes have each word.
    func notesHaving(_ words: [String]) throws -> [String: Int] {
        var having: [String: Int] = [:]
        for start in stride(from: 0, to: words.count, by: 400) {
            let batch = Array(words[start..<min(start + 400, words.count)])
            for row in try db.query("SELECT term, doc FROM spellings WHERE term IN (\(batch.map { _ in "?" }.joined(separator: ",")))", batch) {
                if let term = row[0] as? String, let count = row[1] as? Int { having[term] = count }
            }
        }
        return having
    }
}
