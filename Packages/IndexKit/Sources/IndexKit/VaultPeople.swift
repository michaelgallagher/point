import Foundation
import VaultKit

/// Everyone the notes name: who took part (`people`), who wrote one (`author`, `authors`), and
/// whoever has a note of their own. The iPhone's People; the Mac works out the same in its store.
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
        public var id: String { name.lowercased() }
    }

    /// By name.
    public private(set) var people: [Person] = []
    private var lookup: [String: Int] = [:]

    public init() {}

    /// - Parameters:
    ///   - values: each note's values of `properties` and of `typeProperty`, by names in lower case.
    ///   - personType: the name of the vault's kind for people.
    ///   - templatesFolder: whose notes are no one's, though they say they're a person's.
    public init(notes: [Note], values: [Note.ID: [String: [String]]], typeProperty: String, personType: String = "Person", templatesFolder: String = "") {
        let type = typeProperty.lowercased(), person = personType.lowercased(), templates = templatesFolder.lowercased() + "/"
        let notes = notes.filter { templates == "/" || !$0.id.lowercased().hasPrefix(templates) }
        let taken = Set(notes.flatMap { [$0.name.lowercased(), $0.title.lowercased()] })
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
        for note in notes.sorted(by: { $0.id.count != $1.id.count ? $0.id.count < $1.id.count : $0.id < $1.id }) {
            switch values[note.id]?[type]?.first(where: { !$0.isEmpty }).map({ TopicTree.name(in: $0).lowercased() }) {
            case person: _ = add(note)
            case nil:
                for name in [note.name, note.title] + aliases(of: note) where untyped[name.lowercased()] == nil { untyped[name.lowercased()] = note }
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
        for note in notes {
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
        people = found.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        for (index, person) in people.enumerated() { for name in person.names where lookup[name.lowercased()] == nil { lookup[name.lowercased()] = index } }
    }

    /// Someone, by their name or another they go by.
    public func person(named name: String) -> Person? { lookup[name.lowercased()].map { people[$0] } }

    /// Those in the newest notes, the newest first.
    public func lately(_ limit: Int) -> [Person] {
        Array(people.filter { $0.last != nil }.sorted { $0.last! != $1.last! ? $0.last! > $1.last! : $0.name < $1.name }.prefix(limit))
    }

    /// Under the letters their names start with, those that start with none last, under "#".
    public var byLetter: [(letter: String, people: [Person])] {
        var letters: [(letter: String, people: [Person])] = [], rest: [Person] = []
        for person in people {
            let first = person.name.folding(options: .diacriticInsensitive, locale: nil).prefix(1).uppercased()
            guard first.first?.isLetter == true else { rest.append(person); continue }
            if letters.last?.letter == first { letters[letters.count - 1].people.append(person) } else { letters.append((first, [person])) }
        }
        return rest.isEmpty ? letters : letters + [("#", rest)]
    }
}
