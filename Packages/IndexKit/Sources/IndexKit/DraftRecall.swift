import Foundation
import VaultKit

/// What a draft or an idea for a post shows beside it: the sources, posts, ideas and meetings
/// on its topics, each kind under a heading of its own, those it already links to left out.
/// A draft that names no topics has them found in its text (see `TopicFinder`). A weeknote is
/// about its week, whatever its topics: what was read that week, and its meetings.
public struct DraftRecall: Equatable, Sendable {
    public var type: String
    /// The topics it names.
    public var topics: [String]
    /// The week, for a weeknote.
    public var week: Week?

    static let draftStatuses: Set<String> = ["draft", "idea"]

    /// Nil unless the note has a type and its `status` is draft or idea.
    public init?(frontmatter: Frontmatter?, name: String, typeProperty: String = "type", topicProperty: String = "topics") {
        guard let frontmatter else { return nil }
        func values(_ key: String) -> [String] {
            frontmatter.properties.filter { $0.key.caseInsensitiveCompare(key) == .orderedSame }.flatMap(\.values)
        }
        guard let type = values(typeProperty).first?.trimmingCharacters(in: .whitespaces), !type.isEmpty,
              type.caseInsensitiveCompare(WeeklyTodos.type) != .orderedSame,
              type.caseInsensitiveCompare(WeekRecall.meetingType) != .orderedSame,
              values("status").contains(where: { Self.draftStatuses.contains($0.trimmingCharacters(in: .whitespaces).lowercased()) })
        else { return nil }
        self.type = type
        var seen = Set<String>()
        topics = values(topicProperty).compactMap(Recall.personName).filter { seen.insert($0.lowercased()).inserted }
        week = WeeklyTodos.isWeekly(name: name)
            ? (values("date").lazy.compactMap(Recall.day).first ?? Week.day(inName: name)).flatMap { Week(of: $0) } : nil
    }

    /// Whether to look for topics in its text.
    public var findsTopics: Bool { topics.isEmpty && week == nil }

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

    enum Role: CaseIterable {
        case source, published, idea, meeting, other

        var names: (title: String, singular: String, plural: String) {
            switch self {
            case .source: ("Sources", "source", "sources")
            case .published: ("Published", "published", "published")
            case .idea: ("Ideas and drafts", "idea or draft", "ideas and drafts")
            case .meeting: ("Meetings", "meeting", "meetings")
            case .other: ("Other notes", "other note", "other notes")
            }
        }
    }

    /// What a note is to the draft; nil for one that's no use to it (an abandoned post, a
    /// topic's or person's own page).
    func role(of note: Candidate, sourceTypes: Set<String>) -> Role? {
        let type = note.type.lowercased(), status = note.status.lowercased()
        if sourceTypes.contains(type) { return .source }
        if type == self.type.lowercased() {
            return status == "published" ? .published : Self.draftStatuses.contains(status) ? .idea : nil
        }
        if type == WeekRecall.meetingType.lowercased() { return .meeting }
        return ["topic", "person", "template"].contains(type) ? nil : .other
    }

    /// Whether a note is another idea of its type that names no topics, to be found in its text.
    public func mayNeedTopics(_ note: Candidate) -> Bool {
        note.topics.isEmpty && role(of: note, sourceTypes: []) == .idea
    }

    /// The groups, each with the notes sharing the weightiest topics first, then the newest.
    /// - Parameters:
    ///   - weights: the topics looked for, by name in lower case.
    ///   - links: the names it links to (see `WeekRecall.links(in:)`).
    ///   - sourceTypes: the types of things that are read, in lower case.
    public func groups(id: Note.ID, candidates: [Candidate], weights: [String: Int], links: Set<String>,
                       sourceTypes: Set<String>) -> [RecallGroup] {
        let others = candidates.filter { $0.id != id && !links.contains($0.name.lowercased()) }
        var groups: [RecallGroup] = []
        var shown = Set<Note.ID>()
        if let week {
            let read = others.filter { note in note.read.map(week.contains) ?? false }.sorted { ($0.read ?? "", $0.name) < ($1.read ?? "", $1.name) }
            let met = others.filter { $0.type.caseInsensitiveCompare(WeekRecall.meetingType) == .orderedSame && $0.day.map(week.contains) ?? false }
                .sorted { ($0.day ?? "", $0.name) < ($1.day ?? "", $1.name) }
            groups.append(RecallGroup(title: "Read that week", rows: read.map { .init(noteID: $0.id, day: $0.read) },
                                      singular: "read that week", plural: "read that week"))
            groups.append(RecallGroup(title: "That week’s meetings", rows: met.map { .init(noteID: $0.id, day: $0.day) },
                                      singular: "meeting that week", plural: "meetings that week"))
            shown.formUnion((read + met).map(\.id))
        }
        var ranked: [Role: [(score: Int, day: String, note: Candidate)]] = [:]
        if !weights.isEmpty {
            for note in others where !shown.contains(note.id) {
                let score = Set(note.topics.map { $0.lowercased() }).reduce(0) { $0 + (weights[$1] ?? 0) }
                guard score > 0, let role = role(of: note, sourceTypes: sourceTypes) else { continue }
                ranked[role, default: []].append((score, note.read ?? note.day ?? "", note))
            }
        }
        for role in Role.allCases {
            guard let found = ranked[role] else { continue }
            let names = role.names
            let rows = found.sorted { $0.score != $1.score ? $0.score > $1.score : $0.day != $1.day ? $0.day > $1.day : $0.note.name < $1.note.name }
                .map { RecallGroup.Row(noteID: $0.note.id, day: $0.day.isEmpty ? nil : $0.day) }
            groups.append(RecallGroup(title: names.title, rows: rows, singular: names.singular, plural: names.plural))
        }
        return groups.filter { !$0.rows.isEmpty }
    }

    /// The line under its properties: "12 sources · 3 published · on Craft and Agile", saying
    /// so when the topics were found in its text.
    public static func readout(_ groups: [RecallGroup], topics: [String], areFound: Bool) -> String? {
        guard !groups.isEmpty else { return nil }
        var parts = groups.prefix(3).map(\.counted)
        if !topics.isEmpty {
            let on = topics.count <= 2 ? ListFormatter.localizedString(byJoining: topics) : "\(topics.count) topics"
            parts.append("on " + on + (areFound ? ", from its text" : ""))
        }
        return parts.joined(separator: " · ")
    }
}

/// Finds the vault's own topics in a text, for a note that names none.
///
/// The words are matched whole, the longest topic first ("Service design" isn't also
/// "Design"). A topic counts if enough notes have it to lead anywhere, and it isn't one of
/// the broad ones that many others are kinds of ("Design", beside "Service design" and
/// "Content design"); one of a single word has to be in the title, or in the text twice.
public struct TopicFinder: Sendable {
    /// How many notes must have a topic.
    static let leastNotes = 5
    /// How many other topics have a broad one in their name.
    static let broadAt = 5
    static let most = 5

    private struct Topic: Sendable {
        var name: String
        var words: [String]
        var counts: Bool
    }
    private var byFirstWord: [String: [Topic]] = [:]

    /// - Parameter topics: every topic, with how many notes have it.
    public init(topics: [(name: String, count: Int)]) {
        let all = topics.map { (name: $0.name, words: Self.words($0.name), count: $0.count) }.filter { !$0.words.isEmpty }
        // How many topics' names have each run of words shorter than the whole in them.
        var within: [[String]: Int] = [:]
        for topic in all where topic.words.count > 1 {
            var runs = Set<[String]>()
            for start in topic.words.indices {
                for end in start..<topic.words.count where end - start + 1 < topic.words.count { runs.insert(Array(topic.words[start...end])) }
            }
            for run in runs { within[run, default: 0] += 1 }
        }
        for topic in all {
            let isBroad = within[topic.words, default: 0] >= Self.broadAt
            byFirstWord[topic.words[0], default: []].append(Topic(name: topic.name, words: topic.words, counts: topic.count >= Self.leastNotes && !isBroad))
        }
        for key in byFirstWord.keys { byFirstWord[key]!.sort { $0.words.count > $1.words.count } }
    }

    /// The topics a note is likely about, weightiest first, at most five: those far behind
    /// the first are only mentioned.
    public func topics(title: String, text: String) -> [(name: String, weight: Int)] {
        let inTitle = matches(in: Self.words(title)), inText = matches(in: Self.words(Self.prose(text)))
        var names: [String: (topic: Topic, count: Int, isTitle: Bool)] = [:]
        for topic in inText { names[topic.name, default: (topic, 0, false)].count += 1 }
        for topic in inTitle { names[topic.name, default: (topic, 0, false)].isTitle = true }
        let found = names.values.compactMap { entry -> (name: String, weight: Int)? in
            let isPhrase = entry.topic.words.count > 1
            guard entry.isTitle || entry.count >= (isPhrase ? 1 : 2) else { return nil }
            return (entry.topic.name, (min(entry.count, 5) + (entry.isTitle ? 3 : 0)) * (isPhrase ? 2 : 1))
        }.sorted { $0.weight != $1.weight ? $0.weight > $1.weight : $0.name < $1.name }
        let best = found.first?.weight ?? 0
        return Array(found.prefix(Self.most).filter { $0.weight * 3 >= best })
    }

    private func matches(in words: [String]) -> [Topic] {
        var found: [Topic] = []
        var index = 0
        while index < words.count {
            if let topic = byFirstWord[words[index]]?.first(where: { words[index...].starts(with: $0.words) }) {
                if topic.counts { found.append(topic) }
                index += topic.words.count
            } else {
                index += 1
            }
        }
        return found
    }

    static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// The text without its properties, code blocks and addresses.
    static func prose(_ text: String) -> String {
        let body = (text as NSString).substring(from: RecallHighlights.bodyStart(of: text))
        var inCode = false
        return body.components(separatedBy: .newlines).filter { line in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { inCode.toggle(); return false }
            return !inCode
        }.joined(separator: "\n").replacing(/https?:\/\/\S+/, with: " ")
    }
}
