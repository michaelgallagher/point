import Foundation

/// Which topics are part of which (Design › Service design › Service maps), and a line on what
/// each is about. Kept in `.point/topics.json`, so it goes wherever the vault goes, and changed
/// in Point. Notes aren't: one on Service maps has only that topic, and being on Design too
/// follows from the tree.
///
/// ```json
/// { "topics": {
///     "Design": {},
///     "Service design": { "about": "How the parts of a service fit together.", "partOf": ["Design"] } } }
/// ```
///
/// Each topic is there once, by name, with what it's part of: two devices' changes to different
/// topics can both be kept, and a topic can be part of two. One that's there and part of nothing
/// is at the top level; one that isn't there has yet to be given a place. Names match whatever
/// their case.
public struct TopicTree: Codable, Equatable, Sendable {
    public static let path = ".point/topics.json"
    /// The property the tree is of.
    public static let property = "topics"

    public struct Topic: Codable, Equatable, Sendable {
        public var partOf: [String]
        /// What it's about, in a line.
        public var about: String?

        public init(partOf: [String] = [], about: String? = nil) { (self.partOf, self.about) = (partOf, about) }

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            partOf = try container.decodeIfPresent([String].self, forKey: .partOf) ?? []
            about = try container.decodeIfPresent(String.self, forKey: .about)
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            if !partOf.isEmpty { try container.encode(partOf, forKey: .partOf) }
            try container.encodeIfPresent(about, forKey: .about)
        }

        private enum CodingKeys: CodingKey { case partOf, about }
    }

    public private(set) var topics: [String: Topic] { didSet { lookup = Lookup(topics) } }
    private var lookup: Lookup

    public init(topics: [String: Topic] = [:]) {
        self.topics = topics
        lookup = Lookup(topics)
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.init(topics: try container.decodeIfPresent([String: Topic].self, forKey: .topics) ?? [:])
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(topics, forKey: .topics)
    }

    private enum CodingKeys: CodingKey { case topics }

    public static func == (a: TopicTree, b: TopicTree) -> Bool { a.topics == b.topics }

    public init(json: Data) throws { self = try JSONDecoder().decode(Self.self, from: json) }

    /// As written to the file: indented, names in alphabetical order, so a change is a line or two.
    public func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// What's worked out from the topics whenever they change, for asking quickly.
    private struct Lookup: Sendable {
        /// The name as the tree spells it, by its name in lower case.
        var names: [String: String] = [:]
        /// In alphabetical order; "" for the top level.
        var children: [String: [String]] = [:]
        var parents: [String: [String]] = [:]

        init(_ topics: [String: Topic]) {
            // (In order, so of two spellings of one name the same one is always taken.)
            for name in topics.keys.sorted(by: >) { names[name.lowercased()] = name }
            for (key, name) in names {
                var seen: Set<String> = [key]
                // A parent that isn't in the tree (taken out by hand) counts for nothing.
                let above = (topics[name]?.partOf ?? []).compactMap { names[$0.lowercased()] }.filter { seen.insert($0.lowercased()).inserted }
                parents[key] = above
                for parent in above.isEmpty ? [""] : above { children[parent.lowercased(), default: []].append(name) }
            }
            for key in children.keys { children[key]!.sort { $0.localizedStandardCompare($1) == .orderedAscending } }
        }
    }

    // MARK: Asking

    public var isEmpty: Bool { topics.isEmpty }
    public var names: [String] { Array(lookup.names.values) }
    public func contains(_ name: String) -> Bool { lookup.names[name.lowercased()] != nil }
    /// A topic as the tree spells it.
    public func spelling(_ name: String) -> String? { lookup.names[name.lowercased()] }
    public func about(_ name: String) -> String? { spelling(name).flatMap { topics[$0]?.about } }

    /// The topics directly in one, or at the top level (nil), by name.
    public func children(of name: String?) -> [String] { lookup.children[name?.lowercased() ?? ""] ?? [] }
    /// What a topic is directly part of.
    public func parents(of name: String) -> [String] { lookup.parents[name.lowercased()] ?? [] }

    /// Every topic nested in one, at any depth, each once.
    public func nested(in name: String) -> [String] { reached(from: name) { children(of: $0) } }
    /// Everything a topic is part of, at any height, each once.
    public func above(_ name: String) -> [String] { reached(from: name) { parents(of: $0) } }

    /// (A file changed by hand could have a topic inside itself: each is gone through once.)
    private func reached(from name: String, _ next: (String) -> [String]) -> [String] {
        var seen: Set<String> = [name.lowercased()], found: [String] = [], waiting = next(name)
        while !waiting.isEmpty {
            let topic = waiting.removeFirst()
            guard seen.insert(topic.lowercased()).inserted else { continue }
            found.append(topic)
            waiting += next(topic)
        }
        return found
    }

    /// The way down to a topic from the top level, itself not included: by the first thing each
    /// is part of.
    public func path(to name: String) -> [String] {
        var path: [String] = [], seen: Set<String> = [name.lowercased()], at = name
        while let parent = parents(of: at).first, seen.insert(parent.lowercased()).inserted {
            path.insert(parent, at: 0)
            at = parent
        }
        return path
    }

    /// Topics in a loop, by a file changed by hand, are under nothing at the top level: they'd
    /// not be seen at all. One of each loop, to show there.
    public var stranded: [String] {
        var seen = Set(children(of: nil).flatMap { [$0] + nested(in: $0) }.map { $0.lowercased() })
        return names.sorted().filter { name in
            guard !seen.contains(name.lowercased()) else { return false }
            seen.formUnion(([name] + nested(in: name)).map { $0.lowercased() })
            return true
        }
    }

    /// How many of these notes, each given by its topics, are on each topic (in lower case) or
    /// on anything nested in it: a note on two topics in Design is on Design once.
    public func counts(ofNotes notes: some Sequence<[String]>) -> [String: Int] {
        var counts: [String: Int] = [:], known: [String: [String]] = [:]
        for topics in notes {
            var on: Set<String> = []
            for topic in topics {
                let key = topic.lowercased()
                let all = known[key] ?? [key] + above(key).map { $0.lowercased() }
                known[key] = all
                on.formUnion(all)
            }
            for topic in on { counts[topic, default: 0] += 1 }
        }
        return counts
    }

    // MARK: Changing

    /// Whether a topic can be part of another: not of itself, or of something nested in it.
    public func canPut(_ name: String, in parent: String) -> Bool {
        name.caseInsensitiveCompare(parent) != .orderedSame && !nested(in: name).contains { $0.caseInsensitiveCompare(parent) == .orderedSame }
    }

    /// Makes a topic part of another, or puts it at the top level (nil), in place of what it was
    /// part of: all of that, or just `old`, where it's part of two. Both are added to the tree
    /// if they're not in it. False if it can't be.
    @discardableResult
    public mutating func put(_ name: String, in parent: String?, insteadOf old: String? = nil) -> Bool {
        let name = spelling(name) ?? Self.cleaned(name)
        let parent = parent.map { spelling($0) ?? Self.cleaned($0) }
        guard !name.isEmpty, parent?.isEmpty != true, parent.map({ canPut(name, in: $0) }) ?? true else { return false }
        var changed = topics
        var topic = changed[name] ?? Topic()
        var above = parents(of: name)
        if let old, let index = above.firstIndex(where: { $0.caseInsensitiveCompare(old) == .orderedSame }) {
            above.remove(at: index)
            if let parent, !above.contains(parent) { above.insert(parent, at: index) }
        } else {
            above = parent.map { [$0] } ?? []
        }
        topic.partOf = above
        changed[name] = topic
        if let parent, changed[parent] == nil { changed[parent] = Topic() }
        topics = changed
        return true
    }

    /// Makes a topic part of another as well as what it's part of already.
    @discardableResult
    public mutating func add(_ name: String, to parent: String) -> Bool {
        let above = parents(of: name)
        guard !above.contains(where: { $0.caseInsensitiveCompare(parent) == .orderedSame }) else { return true }
        guard put(name, in: parent), let name = spelling(name), let parent = spelling(parent) else { return false }
        topics[name]?.partOf = above + [parent]
        return true
    }

    /// Says what a topic is about; nothing, or only spaces, forgets it.
    public mutating func setAbout(_ about: String?, of name: String) {
        let line = about?.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces) ?? ""
        let name = spelling(name) ?? Self.cleaned(name)
        guard !name.isEmpty, topics[name] != nil || !line.isEmpty else { return }
        topics[name, default: Topic()].about = line.isEmpty ? nil : line
    }

    /// Takes a topic out of the tree. What was directly in it is part of what it was part of.
    public mutating func remove(_ name: String) {
        guard let name = spelling(name) else { return }
        let above = parents(of: name), below = children(of: name)
        var changed = topics
        changed[name] = nil
        for child in below {
            var next = parents(of: child).filter { $0 != name }
            for parent in above where !next.contains(parent) && parent != child { next.append(parent) }
            changed[child]?.partOf = next
        }
        topics = changed
    }

    /// Follows a topic renamed. Renamed to one that's there already, the two become one.
    public mutating func rename(_ old: String, to new: String) {
        let new = Self.cleaned(new)
        guard let name = spelling(old), !new.isEmpty, name != new else { return }
        let existing = spelling(new).flatMap { $0 == name ? nil : $0 }
        let kept = existing ?? new
        var changed = topics
        let moved = changed.removeValue(forKey: name) ?? Topic()
        for (key, topic) in changed {
            var seen: Set<String> = []
            changed[key]?.partOf = topic.partOf.map { $0.caseInsensitiveCompare(name) == .orderedSame ? kept : $0 }
                .filter { $0.lowercased() != key.lowercased() && seen.insert($0.lowercased()).inserted }
        }
        if let existing {
            if changed[existing]?.about == nil { changed[existing]?.about = moved.about }
        } else {
            changed[new] = moved
        }
        topics = changed
    }

    /// This tree with another device's version of it, changed at the same time: each topic
    /// either has, and where both have one but differ, as this has it (the later saved), unless
    /// that would put a topic inside itself.
    public func merged(with other: TopicTree) -> TopicTree {
        var tree = self
        let new = other.topics.keys.filter { !contains($0) }.sorted()
        for name in new { tree.topics[name] = Topic(about: other.topics[name]?.about) }
        for name in new { for parent in other.parents(of: name) { tree.add(name, to: parent) } }
        for (name, topic) in other.topics where contains(name) && about(name) == nil { tree.setAbout(topic.about, of: name) }
        return tree
    }

    /// The tree as an indented Markdown list of links, for reading elsewhere.
    public var markdown: String {
        func lines(_ names: [String], depth: Int, inside: Set<String>) -> [String] {
            names.flatMap { name -> [String] in
                guard !inside.contains(name) else { return [] }
                let line = String(repeating: "  ", count: depth) + "- [[\(name)]]" + (topics[name]?.about.map { ": " + $0 } ?? "")
                return [line] + lines(children(of: name), depth: depth + 1, inside: inside.union([name]))
            }
        }
        return lines(children(of: nil) + stranded, depth: 0, inside: []).joined(separator: "\n") + "\n"
    }

    /// The topic a property's value is, as filters find it: for a link, what it links to, whatever
    /// its label (`[[Design assurance reviews|Design assurance]]`) and folder.
    public static func name(in value: String) -> String {
        let value = value.trimmingCharacters(in: .whitespaces)
        guard value.hasPrefix("[["), value.hasSuffix("]]"), value.count > 4 else { return value }
        var name = value.dropFirst(2).dropLast(2).prefix { $0 != "|" && $0 != "#" }
        if let slash = name.lastIndex(of: "/") { name = name[name.index(after: slash)...] }
        if name.lowercased().hasSuffix(".md") { name = name.dropLast(3) }
        return name.trimmingCharacters(in: .whitespaces)
    }

    /// A name fit for a link: no brackets or bars, on one line.
    public static func cleaned(_ name: String) -> String {
        name.components(separatedBy: CharacterSet(charactersIn: "[]|#^\n\r")).joined()
            .split(separator: " ").joined(separator: " ")
    }
}
