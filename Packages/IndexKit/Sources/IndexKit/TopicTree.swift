import Foundation

/// How the vault's tags are arranged: which are part of which (design › service-design ›
/// service-maps), the other names each goes by, and what each is about. Kept in
/// `.point/tags.json`, so it goes wherever the vault goes, and changed in Point. Notes aren't:
/// one tagged service-maps has only that tag, and being about design too follows from the tree.
/// (Called topics here, for what a note is about; `TagTree` is of tags nested with slashes.)
///
/// ```json
/// { "tags": {
///     "design": {},
///     "service-design": { "partOf": "design", "aliases": ["SD"], "description": "…" } } }
/// ```
///
/// Each tag is there once, by name, with the one tag it's part of, so two devices' changes
/// to different tags can both be kept. One that's there and part of nothing is at the top
/// level; one that isn't there has yet to be given a place. Names match whatever their case.
public struct TopicTree: Codable, Equatable, Sendable {
    public static let path = ".point/tags.json"
    /// The property the tree is of.
    public static let property = "tags"

    public struct Topic: Codable, Equatable, Sendable {
        public var partOf: String?
        /// Other names it goes by, to find it by.
        public var aliases: [String]?
        /// A sentence on what it's about, shown on its page.
        public var description: String?

        public init(partOf: String? = nil, aliases: [String]? = nil, description: String? = nil) {
            (self.partOf, self.aliases, self.description) = (partOf, aliases, description)
        }

        /// (Lists of what it's part of were written once, when it could be more than one: the first.)
        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            if let list = try? container.decode([String].self, forKey: .partOf) { partOf = list.first } else {
                partOf = try container.decodeIfPresent(String.self, forKey: .partOf)
            }
            aliases = try container.decodeIfPresent([String].self, forKey: .aliases)
            description = try container.decodeIfPresent(String.self, forKey: .description)
        }

        private enum CodingKeys: CodingKey { case partOf, aliases, description }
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

    private enum CodingKeys: String, CodingKey { case topics = "tags" }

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
        var parent: [String: String] = [:]
        /// The tag an alias is of, by the alias in lower case.
        var aliases: [String: String] = [:]

        init(_ topics: [String: Topic]) {
            // (In order, so of two spellings of one name the same one is always taken.)
            for name in topics.keys.sorted(by: >) { names[name.lowercased()] = name }
            for (key, name) in names {
                // A parent that isn't in the tree (taken out by hand) counts for nothing.
                let above = (topics[name]?.partOf?.lowercased()).flatMap { $0 == key ? nil : names[$0] }
                parent[key] = above
                children[above?.lowercased() ?? "", default: []].append(name)
            }
            for name in names.values.sorted() {
                for alias in topics[name]?.aliases ?? [] where names[alias.lowercased()] == nil && aliases[alias.lowercased()] == nil {
                    aliases[alias.lowercased()] = name
                }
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

    /// The tag that goes by another name (`A&E` for a-and-e).
    public func named(byAlias alias: String) -> String? { lookup.aliases[alias.lowercased()] }
    public func aliases(of name: String) -> [String] { spelling(name).flatMap { topics[$0]?.aliases } ?? [] }
    public func description(of name: String) -> String? { spelling(name).flatMap { topics[$0]?.description } }

    /// The topics directly in one, or at the top level (nil), by name.
    public func children(of name: String?) -> [String] { lookup.children[name?.lowercased() ?? ""] ?? [] }
    /// What a topic is directly part of.
    public func parent(of name: String) -> String? { lookup.parent[name.lowercased()] }

    /// Every topic nested in one, at any depth, each once.
    /// (A file changed by hand could have a topic inside itself: each is gone through once.)
    public func nested(in name: String) -> [String] {
        var seen: Set<String> = [name.lowercased()], found: [String] = [], waiting = children(of: name)
        while !waiting.isEmpty {
            let topic = waiting.removeFirst()
            guard seen.insert(topic.lowercased()).inserted else { continue }
            found.append(topic)
            waiting += children(of: topic)
        }
        return found
    }

    /// Everything a topic is part of, the nearest first.
    public func above(_ name: String) -> [String] { path(to: name).reversed() }

    /// The way down to a topic from the top level, itself not included.
    public func path(to name: String) -> [String] {
        var path: [String] = [], seen: Set<String> = [name.lowercased()], at = name
        while let parent = parent(of: at), seen.insert(parent.lowercased()).inserted {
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
    /// part of. Both are added to the tree if they're not in it. False if it can't be.
    @discardableResult
    public mutating func put(_ name: String, in parent: String?) -> Bool {
        let name = spelling(name) ?? Self.cleaned(name)
        let parent = parent.map { spelling($0) ?? Self.cleaned($0) }
        guard !name.isEmpty, parent?.isEmpty != true, parent.map({ canPut(name, in: $0) }) ?? true else { return false }
        var changed = topics
        changed[name, default: Topic()].partOf = parent
        if let parent, changed[parent] == nil { changed[parent] = Topic() }
        topics = changed
        return true
    }

    /// Says what a tag's about; empty, nothing. One not in the tree is left out of it.
    public mutating func describe(_ name: String, as text: String) {
        guard let name = spelling(name) else { return }
        let line = text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        topics[name]?.description = line.isEmpty ? nil : line
    }

    /// Takes a topic out of the tree. What was directly in it is part of what it was part of.
    public mutating func remove(_ name: String) {
        guard let name = spelling(name) else { return }
        let above = parent(of: name), below = children(of: name)
        var changed = topics
        changed[name] = nil
        for child in below { changed[child]?.partOf = above == child ? nil : above }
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
        for (key, topic) in changed where topic.partOf?.caseInsensitiveCompare(name) == .orderedSame { changed[key]?.partOf = kept }
        // The one it's joining, if that was somewhere in it, takes its place.
        if let existing, nested(in: name).contains(existing) { changed[existing]?.partOf = moved.partOf }
        if let existing {
            // What was known of the one that's gone is kept, where this one doesn't say.
            var both = changed[existing]?.aliases ?? []
            for alias in moved.aliases ?? [] where !both.contains(where: { $0.caseInsensitiveCompare(alias) == .orderedSame }) { both.append(alias) }
            changed[existing]?.aliases = both.isEmpty ? nil : both
            if changed[existing]?.description == nil { changed[existing]?.description = moved.description }
        } else { changed[new] = moved }
        topics = changed
    }

    /// This tree with another device's version of it, changed at the same time: each topic
    /// either has, and where both have one but differ, as this has it (the later saved), unless
    /// that would put a topic inside itself.
    public func merged(with other: TopicTree) -> TopicTree {
        var tree = self
        let new = other.topics.keys.filter { !contains($0) }.sorted()
        for name in new { tree.topics[name] = Topic(aliases: other.topics[name]?.aliases, description: other.topics[name]?.description) }
        // What only the other says of one they both have.
        for (name, theirs) in other.topics {
            guard let own = tree.spelling(name), !new.contains(name) else { continue }
            if tree.topics[own]?.description == nil, let text = theirs.description { tree.topics[own]?.description = text }
            if tree.topics[own]?.aliases == nil, let names = theirs.aliases { tree.topics[own]?.aliases = names }
        }
        for name in new { if let parent = other.parent(of: name) { tree.put(name, in: parent) } }
        return tree
    }

    /// The tree as an indented Markdown list of tags, for reading elsewhere.
    public var markdown: String {
        func lines(_ names: [String], depth: Int, inside: Set<String>) -> [String] {
            names.flatMap { name -> [String] in
                guard !inside.contains(name) else { return [] }
                let line = String(repeating: "  ", count: depth) + "- #\(name)"
                return [line] + lines(children(of: name), depth: depth + 1, inside: inside.union([name]))
            }
        }
        return lines(children(of: nil) + stranded, depth: 0, inside: []).joined(separator: "\n") + "\n"
    }

    /// A property's value by name, as filters find it: for a link, what it links to, whatever its
    /// label (`[[Sam Lee|Sam]]`) and folder; for a tag, without its `#`.
    public static func name(in value: String) -> String {
        let value = value.trimmingCharacters(in: .whitespaces)
        if value.hasPrefix("#") { return String(value.drop { $0 == "#" }) }
        guard value.hasPrefix("[["), value.hasSuffix("]]"), value.count > 4 else { return value }
        var name = value.dropFirst(2).dropLast(2).prefix { $0 != "|" && $0 != "#" }
        if let slash = name.lastIndex(of: "/") { name = name[name.index(after: slash)...] }
        if name.lowercased().hasSuffix(".md") { name = name.dropLast(3) }
        return name.trimmingCharacters(in: .whitespaces)
    }

    /// A name fit for a tag, as it's typed: hyphens for spaces, and only what a tag can have in
    /// it (letters, numbers, `-`, `_` and `/`), so it reads the same in a note's text. Its
    /// capitals are as typed.
    public static func cleaned(_ name: String) -> String {
        let words = name.replacingOccurrences(of: "&", with: " and ").split { $0.isWhitespace }
            .map { word in word.filter { $0.isLetter || $0.isNumber || "-_/".contains($0) } }.filter { !$0.isEmpty }
        return words.joined(separator: "-").trimmingCharacters(in: CharacterSet(charactersIn: "-/"))
    }
}
