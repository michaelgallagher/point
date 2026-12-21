import Foundation
import VaultKit

/// What a vault's folders mean, written as properties, so notes can be found without them
/// (see plan/collections-and-margin.md). Kept as JSON (`.point/folder-rules.json`):
///
/// ```json
/// {
///   "archive": ["Archive"],
///   "renames": [{"property": "type", "from": "Blog post", "to": "Blog"}],
///   "folders": [
///     {"folder": "Work", "add": {"topics": ["[[Work]]"]}},
///     {"folder": "Home", "add": {"topics": ["[[Home]]"]}, "inherits": false},
///     {"folder": "Blog/Ideas", "set": {"status": "idea"}},
///     {"folder": "Work/Projects", "addLinked": {"property": "topics", "type": "Project"}}
///   ]
/// }
/// ```
///
/// - `add` adds values to a list property, for the folder's notes and those in folders inside
///   it, so `Work`'s topic is on every note under it; with `"inherits": false`, for the
///   folder's own notes only (a folder of things that have little in common but where they're
///   kept).
/// - `set` sets a property on the folder's own notes only (not those in folders inside it),
///   where the note has no value: it never overwrites one.
/// - `addLinked` adds, to a list property, each note the note links to whose type is this
///   (a working note's project), for the folder's own notes.
/// - `renames` changes a property's value wherever it's exactly `from`, in every note.
/// - `archive` names folders that hold old things: nothing is written for them (they keep
///   that job), and their notes are archived.
///
/// `changes(to:)` only works out the new text; nothing is written. Each change is checked:
/// the note's text after its properties must be exactly as it was.
public struct FolderRules: Codable, Equatable, Sendable {
    public var archive: [String] = []
    public var renames: [Rename] = []
    public var folders: [Folder] = []

    public struct Rename: Codable, Equatable, Sendable {
        public var property: String
        public var from: String
        public var to: String
        public init(property: String, from: String, to: String) { (self.property, self.from, self.to) = (property, from, to) }
    }

    public struct Folder: Codable, Equatable, Sendable {
        public var folder: String
        public var add: [String: [String]]?
        public var set: [String: String]?
        public var addLinked: Linked?
        /// Whether `add` goes on notes in folders inside this one too (yes, if not given).
        public var inherits: Bool?
        public init(folder: String, add: [String: [String]]? = nil, set: [String: String]? = nil, addLinked: Linked? = nil, inherits: Bool? = nil) {
            (self.folder, self.add, self.set, self.addLinked, self.inherits) = (folder, add, set, addLinked, inherits)
        }
    }

    public struct Linked: Codable, Equatable, Sendable {
        public var property: String
        public var type: String
        public init(property: String, type: String) { (self.property, self.type) = (property, type) }
    }

    public init(archive: [String] = [], renames: [Rename] = [], folders: [Folder] = []) {
        (self.archive, self.renames, self.folders) = (archive, renames, folders)
    }

    public init(json: Data) throws { self = try JSONDecoder().decode(Self.self, from: json) }

    /// One property changed in a note, as a report says it.
    public struct Change: Equatable, Sendable {
        public enum Kind: String, Sendable { case added, set, renamed, kept }
        public var kind: Kind
        public var property: String
        /// The values written (or for `kept`, the value left as it was, with the one not set).
        public var values: [String]
        public var detail: String?
    }

    /// What the rules do to a note.
    public struct Result: Equatable, Sendable {
        public var text: String
        public var changes: [Change]
        public var isArchived: Bool
        /// Set if the new text failed its check (the text after the properties changed): the
        /// note must not be written.
        public var problem: String?
    }

    /// Whether a note is in an archive folder (one named as `archive` gives, at any depth).
    public func isArchived(_ id: Note.ID) -> Bool {
        let parts = FolderTree.folder(of: id).split(separator: "/").map { $0.lowercased() }
        return archive.contains { name in parts.contains(name.lowercased()) }
    }

    /// The note's text with the rules applied, and what changed. `typeOfLink` gives the type
    /// of the note a link names, for `addLinked`.
    public func changes(to id: Note.ID, text: String, typeOfLink: (String) -> String? = { _ in nil }) -> Result {
        let folder = FolderTree.folder(of: id)
        var edited = text
        var changes: [Change] = []

        for rename in renames {
            guard let property = Self.property(rename.property, in: edited),
                  property.values.contains(where: { Self.same($0, rename.from) }) else { continue }
            let values = property.values.map { Self.same($0, rename.from) ? rename.to : $0 }
            edited = ListNewNote.setting(property.key, to: values, in: edited, isList: property.isList)
            changes.append(Change(kind: .renamed, property: property.key, values: [rename.to], detail: "was " + rename.from))
        }

        // Rules from the top folder down: `add` from each folder above the note too.
        for rule in folders where rule.inherits == false ? Self.sameFolder(folder, rule.folder) : Self.isWithin(folder, rule.folder) {
            for (key, wanted) in (rule.add ?? [:]).sorted(by: { $0.key < $1.key }) {
                let added = Self.adding(wanted, to: key, in: &edited)
                if !added.isEmpty { changes.append(Change(kind: .added, property: key, values: added)) }
            }
        }
        for rule in folders where Self.sameFolder(folder, rule.folder) {
            for (key, value) in (rule.set ?? [:]).sorted(by: { $0.key < $1.key }) {
                let existing = Self.property(key, in: edited)?.values.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? []
                if existing.isEmpty {
                    edited = ListNewNote.setting(Self.property(key, in: edited)?.key ?? key, to: [value], in: edited, isList: false)
                    changes.append(Change(kind: .set, property: key, values: [value]))
                } else if !existing.contains(where: { Self.same($0, value) }) {
                    changes.append(Change(kind: .kept, property: key, values: existing, detail: "not set to " + value))
                }
            }
            if let linked = rule.addLinked {
                let targets = LinkUpdater.wikiLinks(in: Self.textAfterProperties(text)).map(\.target)
                var seen: Set<String> = []
                let wanted = targets.compactMap { target -> String? in
                    let name = NoteQuery.pickedPath(target)
                    guard !name.isEmpty, seen.insert(name.lowercased()).inserted,
                          let type = typeOfLink(name), Self.same(type, linked.type) else { return nil }
                    return "[[\(name)]]"
                }
                let added = Self.adding(wanted, to: linked.property, in: &edited)
                if !added.isEmpty { changes.append(Change(kind: .added, property: linked.property, values: added, detail: "linked " + linked.type.lowercased())) }
            }
        }

        var problem: String?
        if edited != text, Self.textAfterProperties(edited) != Self.textAfterProperties(text) {
            problem = "the text after the properties would change"
            edited = text
        }
        return Result(text: edited, changes: changes, isArchived: isArchived(id), problem: problem)
    }

    // MARK: Helpers

    /// Adds values to a list property, those it hasn't got, and says which.
    private static func adding(_ values: [String], to key: String, in text: inout String) -> [String] {
        let property = Self.property(key, in: text)
        let existing = property?.values.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty } ?? []
        var all = existing
        let added = values.filter { value in
            guard !all.contains(where: { same($0, value) }) else { return false }
            all.append(value)
            return true
        }
        guard !added.isEmpty else { return [] }
        text = ListNewNote.setting(property?.key ?? key, to: all, in: text, isList: true)
        return added
    }

    private static func property(_ key: String, in text: String) -> Frontmatter.Property? {
        Frontmatter.parse(text)?.properties.first { $0.key.caseInsensitiveCompare(key) == .orderedSame }
    }

    /// Everything after the properties: the part of a note the rules must never touch.
    static func textAfterProperties(_ text: String) -> String {
        guard let frontmatter = Frontmatter.parse(text) else { return text }
        // The range ends at the closing `---`, before its line break.
        let after = (text as NSString).substring(from: NSMaxRange(frontmatter.range))
        return after.hasPrefix("\n") ? String(after.dropFirst()) : after
    }

    static func same(_ a: String, _ b: String) -> Bool { ListNewNote.same(a, b) }

    static func sameFolder(_ a: String, _ b: String) -> Bool {
        a.trimmingCharacters(in: CharacterSet(charactersIn: "/")).caseInsensitiveCompare(b.trimmingCharacters(in: CharacterSet(charactersIn: "/"))) == .orderedSame
    }

    /// Whether `folder` is `rule` or inside it.
    static func isWithin(_ folder: String, _ rule: String) -> Bool {
        let folder = folder.lowercased(), rule = rule.trimmingCharacters(in: CharacterSet(charactersIn: "/")).lowercased()
        return folder == rule || folder.hasPrefix(rule + "/")
    }
}
