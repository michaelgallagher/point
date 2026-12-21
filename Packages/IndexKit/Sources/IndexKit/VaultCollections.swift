import Foundation
import VaultKit

/// A vault's collections, in the sidebar's order: kept in `.point/collections.json`, so they
/// go wherever the vault goes (the iPhone too), and changed only in Point.
///
/// ```json
/// { "collections": [
///   { "id": "k3v9q2", "name": "Work", "icon": "briefcase",
///     "where": ["topics is [[Work]]"], "sort": ["date created descending"] },
///   { "id": "a81xw0", "name": "Now", "icon": "star", "notes": ["Week plan.md", "Rent.md"] }
/// ] }
/// ```
///
/// Each finds its notes as a list note's properties do (`ListDefinition`): conditions in words,
/// folders, tags, a sort, and notes picked by hand. A picked note is kept by its path in the
/// vault (in a vault with no folders, its file name), and followed when Point renames it.
public struct VaultCollections: Codable, Equatable, Sendable {
    public static let path = ".point/collections.json"

    public var collections: [Collection]

    public init(_ collections: [Collection] = []) {
        self.collections = collections
    }

    public struct Collection: Codable, Equatable, Sendable, Identifiable {
        /// Stable while the name changes: what the sidebar and this Mac's settings know it by.
        public var id: String
        public var name: String
        /// An SF Symbol's name; the stack of cards if none.
        public var icon: String?
        public var from: [String]?
        public var tags: [String]?
        public var `where`: [String]?
        public var match: String?
        public var sort: [String]?
        /// Notes picked by hand, by path, listed first in this order.
        public var notes: [String]?
        public var group: String?
        public var recent: String?
        public var show: [String]?

        public init(id: String = VaultCollections.newID(), name: String, icon: String? = nil, list: ListDefinition = ListDefinition()) {
            self.id = id
            self.name = name
            self.icon = icon
            self.list = list
        }

        /// What it finds, as a list.
        public var list: ListDefinition {
            get {
                let values: [String: [String]?] = [
                    ListDefinition.Key.from: from, ListDefinition.Key.tags: tags, ListDefinition.Key.conditions: `where`,
                    ListDefinition.Key.match: match.map { [$0] }, ListDefinition.Key.sort: sort, ListDefinition.Key.notes: notes,
                    ListDefinition.Key.group: group.map { [$0] }, ListDefinition.Key.recent: recent.map { [$0] }, ListDefinition.Key.columns: show,
                ]
                return ListDefinition(values: { key in values[key].flatMap { $0 }.flatMap { $0.isEmpty ? nil : $0 } })
            }
            set {
                let properties = Dictionary(newValue.properties.map { ($0.key, $0.values) }, uniquingKeysWith: { first, _ in first })
                from = properties[ListDefinition.Key.from]
                tags = properties[ListDefinition.Key.tags]
                `where` = properties[ListDefinition.Key.conditions]
                match = properties[ListDefinition.Key.match]?.first
                sort = properties[ListDefinition.Key.sort]
                notes = properties[ListDefinition.Key.notes]
                group = properties[ListDefinition.Key.group]?.first
                recent = properties[ListDefinition.Key.recent]?.first
                show = properties[ListDefinition.Key.columns]
            }
        }
    }

    public func collection(_ id: String) -> Collection? { collections.first { $0.id == id } }

    /// A short ID, unlike any other's.
    public static func newID() -> String {
        String(UUID().uuidString.lowercased().filter(\.isLetter).prefix(6)) + String(Int.random(in: 100...999))
    }

    // MARK: Reading and writing

    public init(json: Data) throws {
        self = try JSONDecoder().decode(Self.self, from: json)
    }

    /// As written to the file: indented, keys in alphabetical order, so a change is one line.
    public func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    // MARK: Changes

    /// Moves a collection to just before another (or to the end). False if nothing moves.
    @discardableResult
    public mutating func move(_ id: String, before target: String?) -> Bool {
        guard id != target, let from = collections.firstIndex(where: { $0.id == id }) else { return false }
        let before = collections.map(\.id)
        let moved = collections.remove(at: from)
        let to = target.flatMap { target in collections.firstIndex { $0.id == target } } ?? collections.endIndex
        collections.insert(moved, at: to)
        return collections.map(\.id) != before
    }

    /// Picks a note by hand, last, unless it's picked already. False if nothing changes.
    @discardableResult
    public mutating func pick(_ noteID: Note.ID, in id: String) -> Bool {
        guard let index = collections.firstIndex(where: { $0.id == id }),
              !(collections[index].notes ?? []).contains(where: { CollectionMembership.names(noteID, $0) }) else { return false }
        collections[index].notes = (collections[index].notes ?? []) + [noteID]
        return true
    }

    /// Takes a note out of those picked by hand. False if it wasn't picked.
    @discardableResult
    public mutating func unpick(_ noteID: Note.ID, in id: String) -> Bool {
        guard let index = collections.firstIndex(where: { $0.id == id }), let notes = collections[index].notes else { return false }
        let kept = notes.filter { !CollectionMembership.names(noteID, $0) }
        guard kept.count < notes.count else { return false }
        collections[index].notes = kept.isEmpty ? nil : kept
        return true
    }

    /// Follows a note renamed or moved: picked by its old path, picked by its new one. False if
    /// no collection picked it.
    @discardableResult
    public mutating func renaming(_ oldID: Note.ID, to newID: Note.ID) -> Bool {
        var changed = false
        for index in collections.indices {
            guard let notes = collections[index].notes else { continue }
            let renamed = notes.map { $0.caseInsensitiveCompare(oldID) == .orderedSame ? newID : $0 }
            if renamed != notes { collections[index].notes = renamed; changed = true }
        }
        return changed
    }
}
