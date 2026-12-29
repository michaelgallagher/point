import Foundation
import VaultKit

/// Everyone the notes name: who took part (`people`), who wrote one (`author`, `authors`), and
/// whoever has a note of their own. Both apps go by it: People, someone's page, and who's
/// suggested. `PeopleIndex` puts them in order.
public struct VaultPeople: Equatable, Sendable {
    /// The properties to read from the index for it, besides the one for a note's type.
    public static let properties = ["people", "author", "authors", "aliases"]

    public struct Person: Equatable, Sendable, Identifiable {
        public let name: String
        /// Their own note, if they have one.
        public internal(set) var note: Note.ID?
        /// The notes that say they took part.
        public internal(set) var with: [Note.ID] = []
        /// Those they wrote, that don't also say they took part.
        public internal(set) var by: [Note.ID] = []
        /// When the newest of the notes with them was made.
        public internal(set) var last: Date?
        /// What links to them can say: their name, their note's file's, and others it gives.
        public internal(set) var names: [String]
        /// Whether their note says it's a person's.
        public internal(set) var hasOwnNote = false
        /// Whether this is someone, not plainly an organisation or a website: only a guess,
        /// unless they've a note that says so.
        public internal(set) var isSomeone = true
        /// How many notes are with or by them.
        public var count: Int { with.count + by.count }
        /// Whether they've taken part in something, or have a note; not only written something.
        public var isMet: Bool { hasOwnNote || !with.isEmpty }
        public var id: String { name.lowercased() }
    }

    /// By name; what's plainly no one's is among them (`isSomeone`).
    public private(set) var people: [Person] = []
    private var lookup: [String: Int] = [:]

    public init() {}

    /// - Parameters:
    ///   - values: each note's values of `properties` and of `typeProperty`, by names in lower case.
    ///   - personType: the name of the vault's kind for people.
    ///   - templatesFolder: whose notes are no one's, though they say they're a person's.
    public init(notes: [Note], values: [Note.ID: [String: [String]]], typeProperty: String, personType: String = "Person", templatesFolder: String = "") {
        let type = typeProperty.lowercased(), person = personType.lowercased(), templates = templatesFolder.lowercased() + "/"
        let notes = notes.filter { templates == "/" || $0.id.prefix(templates.count).lowercased() != templates }
        // The other names that are some note's own: not looked for, with no other names at all.
        var others: Set<String> = []
        for properties in values.values { for name in properties["aliases"] ?? [] { others.insert(name.lowercased()) } }
        var taken: Set<String> = []
        if !others.isEmpty {
            for note in notes {
                let name = note.name.lowercased()
                if others.contains(name) { taken.insert(name) }
                if note.title != note.name, case let title = note.title.lowercased(), others.contains(title) { taken.insert(title) }
            }
        }
        var found: [Person] = [], at: [String: Int] = [:]
        // The untyped notes, which are a person's only if other notes name them.
        var untyped: [String: Note] = [:]
        func aliases(of note: Note) -> [String] { (values[note.id]?["aliases"] ?? []).filter { !$0.isEmpty && !taken.contains($0.lowercased()) } }
        /// Adds someone by their note, unless one with a shorter path is theirs.
        func add(_ note: Note) -> Int {
            if let known = at[note.title.lowercased()] { return known }
            let index = found.count
            found.append(Person(name: note.title, note: note.id, names: note.name == note.title ? [note.title] : [note.title, note.name]))
            for name in found[index].names + aliases(of: note) where at[name.lowercased()] == nil {
                at[name.lowercased()] = index
                if !found[index].names.contains(name) { found[index].names.append(name) }
            }
            return index
        }
        // (Of two with one name, the shorter path, as links go.)
        let shortestFirst = notes.map { (length: $0.id.count, note: $0) }.sorted { $0.length != $1.length ? $0.length < $1.length : $0.note.id < $1.note.id }
        for (_, note) in shortestFirst {
            switch values[note.id]?[type]?.first(where: { !$0.isEmpty }).map({ TopicTree.name(in: $0).lowercased() }) {
            case person: found[add(note)].hasOwnNote = true
            case nil:
                for name in (note.name == note.title ? [note.name] : [note.name, note.title]) + aliases(of: note) where untyped[name.lowercased()] == nil { untyped[name.lowercased()] = note }
            default: break
            }
        }
        func index(of name: String) -> Int {
            let key = name.lowercased()
            if let known = at[key] { return known }
            if let note = untyped[key] { return add(note) }
            at[key] = found.count
            found.append(Person(name: name, names: [name]))
            return found.count - 1
        }
        // (In order of their paths, not as given: the same notes sorted another way are no change.)
        for note in notes.filter({ values[$0.id] != nil }).sorted(by: { $0.id < $1.id }) {
            guard let properties = values[note.id] else { continue }
            func named(_ keys: [String]) -> [String] { keys.flatMap { properties[$0] ?? [] }.map(TopicTree.name(in:)).filter { !$0.isEmpty } }
            var seen: Set<Int> = []
            for name in named(["people"]) {
                let person = index(of: name)
                guard found[person].note != note.id, seen.insert(person).inserted else { continue }
                found[person].with.append(note.id)
                found[person].last = max(found[person].last ?? .distantPast, note.created)
            }
            for name in named(["author", "authors"]) {
                let person = index(of: name)
                guard found[person].note != note.id, seen.insert(person).inserted else { continue }
                found[person].by.append(note.id)
            }
        }
        for index in found.indices where !found[index].hasOwnNote { found[index].isSomeone = PeopleIndex.looksLikeName(found[index].name) }
        people = found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        findNames()
    }

    private mutating func findNames() {
        lookup = [:]
        for (index, person) in people.enumerated() { for name in person.names where lookup[name.lowercased()] == nil { lookup[name.lowercased()] = index } }
    }

    /// Someone's note has just been made: it's theirs at once, before the index has read it.
    public mutating func made(_ note: Note.ID, for name: String) {
        if let index = lookup[name.lowercased()] {
            people[index].note = note
            people[index].hasOwnNote = true
            people[index].isSomeone = true
        } else {
            var person = Person(name: name, note: note, names: [name])
            person.hasOwnNote = true
            people.insert(person, at: people.firstIndex { $0.name.localizedStandardCompare(name) == .orderedDescending } ?? people.count)
            findNames()
        }
    }

    /// Where someone's being named, for who to suggest first.
    public enum Field: Sendable {
        case people, author
        /// In a note's text.
        case text

        /// The field a property is, if it's one that names people.
        public init?(property: String) {
            switch property.lowercased() {
            case "people": self = .people
            case "author", "authors": self = .author
            default: return nil
            }
        }
    }

    /// People with a name (or another they go by) that has a word starting with what's typed;
    /// all of them, with nothing typed. Those named most in such a field first, then most
    /// anywhere. An organisation is only suggested as an author.
    public func suggestions(for typed: String, in field: Field, excluding: [String] = [], limit: Int = 8) -> [Person] {
        let query = typed.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]@ "))
        let taken = Set(excluding.compactMap { lookup[TopicTree.name(in: $0).lowercased()] })
        func rank(_ person: Person) -> Int { switch field { case .people: person.with.count; case .author: person.by.count; case .text: person.count } }
        var found: [(at: Int, rank: Int, count: Int)] = []
        for (at, person) in people.enumerated() where (person.isSomeone || field == .author) && !taken.contains(at) {
            let fits = query.isEmpty || person.names.contains { name in
                let name = name.lowercased()
                return name.hasPrefix(query) || name.split(separator: " ").contains { $0.hasPrefix(query) }
            }
            if fits { found.append((at, rank(person), person.count)) }
        }
        // (Those named as often stay by name.)
        found.sort { $0.rank != $1.rank ? $0.rank > $1.rank : $0.count != $1.count ? $0.count > $1.count : $0.at < $1.at }
        return found.prefix(limit).map { people[$0.at] }
    }

    /// Someone as a property's written: as it names them already, most often; else as a link,
    /// or as plain words where that's how most of an author's names are.
    /// - Parameters:
    ///   - values: what the property's given across the vault, and how often.
    ///   - link: what goes between the brackets of a link to them.
    public static func written(_ name: String, link: String, in field: Field, values: [(value: String, count: Int)]) -> String {
        let own = values.filter { TopicTree.name(in: $0.value).caseInsensitiveCompare(name) == .orderedSame }
        if let known = own.max(by: { $0.count < $1.count }) { return known.value }
        let linked = values.reduce(0) { $0 + ($1.value.hasPrefix("[[") ? $1.count : -$1.count) }
        return field == .author && linked < 0 ? name : "[[\(link)]]"
    }

    /// Someone, by their name or another they go by.
    public func person(named name: String) -> Person? { lookup[name.lowercased()].map { people[$0] } }

    /// Those in the newest notes, the newest first.
    public func lately(_ limit: Int) -> [Person] {
        Array(people.filter { $0.last != nil && $0.isSomeone }.sorted { $0.last! != $1.last! ? $0.last! > $1.last! : $0.name < $1.name }.prefix(limit))
    }
}
