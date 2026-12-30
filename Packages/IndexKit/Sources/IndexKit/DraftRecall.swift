import Foundation
import VaultKit

/// What a draft or an idea for a post shows beside it: the sources and notes directly related
/// to it, closest first, each saying why. A note is related if its text is about the same
/// things (see `CloseNote`). A source on a topic the draft itself names needs less in common
/// with it, or nothing if few sources are on that topic. Topics are never guessed. Published posts are left out, as is whatever the draft links to already.
/// A weeknote also has what was read in its week.
public struct DraftRecall: Equatable, Sendable {
    public var type: String
    /// The topics it names.
    public var topics: [String]
    /// The week, for a weeknote.
    public var week: Week?

    static let draftStatuses: Set<String> = ["draft", "idea"]

    /// Nil unless the note has a type and its `status` is draft or idea.
    public init?(frontmatter: Frontmatter?, name: String, typeProperty: String = "type", topicProperty: String = "tags") {
        guard let frontmatter else { return nil }
        func values(_ key: String) -> [String] {
            frontmatter.properties.filter { $0.key.caseInsensitiveCompare(key) == .orderedSame }.flatMap(\.values)
        }
        guard let type = values(typeProperty).first?.trimmingCharacters(in: .whitespaces), !type.isEmpty,
              type.caseInsensitiveCompare(WeeklyTodos.type) != .orderedSame,
              type.caseInsensitiveCompare(WeeklyTodos.logType) != .orderedSame,
              type.caseInsensitiveCompare(WeekRecall.meetingType) != .orderedSame,
              values("status").contains(where: { Self.draftStatuses.contains($0.trimmingCharacters(in: .whitespaces).lowercased()) })
        else { return nil }
        self.type = type
        var seen = Set<String>()
        topics = values(topicProperty).compactMap(Recall.personName).filter { seen.insert($0.lowercased()).inserted }
        week = WeeklyTodos.isWeekly(name: name)
            ? (values("date").lazy.compactMap(Recall.day).first ?? Week.day(inName: name)).flatMap { Week(of: $0) } : nil
    }

    /// A note that may be of use to it, as the index has it.
    public struct Candidate: Sendable {
        public var id: Note.ID
        public var name: String
        public var type: String
        public var status: String
        public var topics: [String]
        public var day: String?
        public var read: String?

        public init(id: Note.ID, name: String, type: String = "", status: String = "", topics: [String] = [],
                    day: String? = nil, read: String? = nil) {
            self.id = id
            self.name = name
            self.type = type
            self.status = status
            self.topics = topics
            self.day = day
            self.read = read
        }
    }

    /// Types that are about other notes, or list them, rather than about a subject.
    static let leftOut: Set<String> = ["review", "analysis", "log", "weekly note", "daily note", "template", "person"]

    /// How close a source must be with no topic in common: articles are long, and share a few
    /// words with anything.
    static let closeSource = 0.2

    /// A topic says enough by itself with no more sources than this on it: sharing one with
    /// sixty others isn't a relation.
    static let smallTopic = 10

    /// - Parameters:
    ///   - close: the notes with something in common with its text, closest first.
    ///   - links: the names it links to (see `WeekRecall.links(in:)`).
    ///   - sourceTypes: the types of things that are read, in lower case.
    public func groups(id: Note.ID, candidates: [Candidate], close: [CloseNote], links: Set<String>,
                       sourceTypes: Set<String>) -> [RecallGroup] {
        let others = candidates.filter { note in
            // Nor a copy iCloud or Obsidian left of a note.
            note.id != id && !links.contains(note.name.lowercased()) && !note.name.contains("(conflict")
                && note.status.lowercased() != "published" && !Self.leftOut.contains(note.type.lowercased())
        }
        let closeness = Dictionary(close.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let wanted = Dictionary(topics.map { ($0.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        var sizes: [String: Int] = [:]
        for note in others where sourceTypes.contains(note.type.lowercased()) {
            for topic in Set(note.topics.map({ $0.lowercased() })) { sizes[topic, default: 0] += 1 }
        }
        var sources: [(row: RecallGroup.Row, score: Double, shared: Int)] = []
        var notes: [(row: RecallGroup.Row, score: Double)] = []
        for note in others {
            let near = closeness[note.id]
            let both = near.map { "Both mention " + $0.words.prefix(3).joined(separator: ", ") }
            let day = note.read ?? note.day
            if sourceTypes.contains(note.type.lowercased()) {
                var seen = Set<String>()
                let shared = note.topics.compactMap { wanted[$0.lowercased()] }.filter { seen.insert($0).inserted }
                let isOnSmall = shared.contains { sizes[$0.lowercased(), default: 0] <= Self.smallTopic }
                guard near.map({ $0.isClose && $0.score >= Self.closeSource }) == true || isOnSmall || (near != nil && !shared.isEmpty) else { continue }
                let on = shared.isEmpty ? nil : "On " + shared.joined(separator: ", ")
                let why = [on, on == nil ? both : near.map { "both mention " + $0.words.prefix(3).joined(separator: ", ") }]
                    .compactMap { $0 }.joined(separator: "; ")
                sources.append((.init(noteID: note.id, day: day, why: why), near?.score ?? 0, shared.count))
            } else if let near, near.isClose {
                notes.append((.init(noteID: note.id, day: day, why: both), near.score))
            }
        }
        // Closest first; then by topics, those sharing most, the newest first.
        let ranked = sources.sorted { a, b in
            a.score != b.score ? a.score > b.score : a.shared != b.shared ? a.shared > b.shared
                : (a.row.day ?? "") != (b.row.day ?? "") ? (a.row.day ?? "") > (b.row.day ?? "") : a.row.noteID < b.row.noteID
        }.map(\.row)
        let listed = Set(ranked.map(\.noteID))
        let read = week.map { week in
            others.filter { note in !listed.contains(note.id) && note.read.map(week.contains) ?? false }
                .sorted { ($0.read ?? "", $0.name) < ($1.read ?? "", $1.name) }
        } ?? []
        return [
            RecallGroup(title: "Sources", rows: ranked, singular: "source", plural: "sources"),
            RecallGroup(title: "Related notes", rows: notes.sorted { $0.score != $1.score ? $0.score > $1.score : $0.row.noteID < $1.row.noteID }.map(\.row),
                        singular: "related note", plural: "related notes"),
            RecallGroup(title: "Read that week", rows: read.map { .init(noteID: $0.id, day: $0.read) },
                        singular: "read that week", plural: "read that week"),
        ].filter { !$0.rows.isEmpty }
    }
}
