import Foundation
import VaultKit

/// What's been set up in a vault's sidebar (see plan/folders-and-filters.md): its saved
/// filters, and how its folders look. Kept in `.point/sidebar.json`, so it goes wherever the
/// vault goes, and changed only in Point.
///
/// ```json
/// { "filters": [
///     { "id": "k3v9q2", "name": "Housing", "icon": "house", "folder": "Work",
///       "terms": ["topics=Housing"] } ],
///   "folders": { "Work": { "icon": "briefcase", "filters": ["topics", "people"], "older": "3 months",
///                         "template": "Card template" } } }
/// ```
public struct SidebarSettings: Codable, Equatable, Sendable {
    public static let path = ".point/sidebar.json"

    /// In the order the sidebar lists them, within each folder.
    public var filters: [SavedFilter]
    /// By path. "" is every note (All notes).
    public var folders: [String: FolderLook]
    /// The top level's places in the order they've been dragged into, by key; nil until then.
    /// One that isn't in it (a new folder) is where it would be otherwise: see `arranged`.
    public var order: [String]?
    /// Inbox's icon, an SF Symbol's name, if it's been changed. (It's no folder, so has no look.)
    public var inboxIcon: String?

    /// A filter kept: a folder's notes (those in folders inside it too), or all the vault's,
    /// that meet its terms.
    public struct SavedFilter: Codable, Equatable, Sendable, Identifiable {
        /// Stable while the name changes.
        public var id: String
        public var name: String
        /// Where it looks: a folder's path, or every note if none.
        public var folder: String?
        /// Listed at the sidebar's top level, though it looks in a folder.
        public var atTop: Bool?
        /// As the filter field takes them (see `FilterText`): `topics=Housing`, `#work`.
        public var terms: [String]

        public init(id: String = SidebarSettings.newID(), name: String, folder: String? = nil, atTop: Bool = false, terms: [String]) {
            (self.id, self.name, self.terms) = (id, name, terms)
            self.folder = folder.flatMap { $0.isEmpty ? nil : $0 }
            self.atTop = atTop ? true : nil
        }

        /// The folder it's listed under; nil for the top level.
        public var listedUnder: String? { atTop == true ? nil : folder }
    }

    public struct FolderLook: Codable, Equatable, Sendable {
        /// An SF Symbol's name.
        public var icon: String?
        /// The properties its filter row offers, as chosen; nil while Point picks them.
        public var filters: [String]?
        /// How old its notes are before they fold away (`3 months`); nil for never.
        public var older: String?
        /// The template a plain new note here starts from, by name in the templates folder;
        /// "" for none, whatever the folder it's in has, and nil for the same as that folder.
        public var template: String?

        /// What `older` can be set to in the app, and how each reads.
        public static let olderChoices: [(title: String, value: String?)] = [
            ("Never", nil), ("After 1 month", "1 month"), ("After 3 months", "3 months"),
            ("After 6 months", "6 months"), ("After 1 year", "1 year"),
        ]

        public init(icon: String? = nil, filters: [String]? = nil, older: String? = nil, template: String? = nil) {
            (self.icon, self.filters, self.older, self.template) = (icon, filters, older, template)
        }
    }

    public init(filters: [SavedFilter] = [], folders: [String: FolderLook] = [:], order: [String]? = nil, inboxIcon: String? = nil) {
        (self.filters, self.folders, self.order, self.inboxIcon) = (filters, folders, order, inboxIcon)
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        filters = try container.decodeIfPresent([SavedFilter].self, forKey: .filters) ?? []
        folders = try container.decodeIfPresent([String: FolderLook].self, forKey: .folders) ?? [:]
        order = try container.decodeIfPresent([String].self, forKey: .order)
        inboxIcon = try container.decodeIfPresent(String.self, forKey: .inboxIcon)
    }

    public init(json: Data) throws { self = try JSONDecoder().decode(Self.self, from: json) }

    /// As written to the file: indented, keys in alphabetical order, so a change is one line.
    public func json() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// A short ID, unlike any other's.
    public static func newID() -> String {
        String(UUID().uuidString.lowercased().filter { $0 != "-" }.prefix(9))
    }

    public func filter(_ id: String) -> SavedFilter? { filters.first { $0.id == id } }

    /// Those listed under a folder, or at the top level (nil). One whose folder has gone is at
    /// the top level, rather than nowhere: `hasFolder` says whether the vault has a folder.
    public func filters(under folder: String?, hasFolder: (String) -> Bool = { _ in true }) -> [SavedFilter] {
        filters.filter { filter in
            let under = filter.listedUnder.flatMap { hasFolder($0) ? $0 : nil }
            return under == folder
        }
    }

    // MARK: Templates for new notes

    /// The template a plain new note in a folder starts from, by name: the folder's own, or
    /// that of the nearest folder it's in that has one. Nil for a blank note, as at the vault's root.
    public func template(forNewNotesIn folder: String) -> String? {
        guard !folder.isEmpty else { return nil }
        if let own = folders[folder]?.template { return own.isEmpty ? nil : own }
        return inheritedTemplate(of: folder)?.name
    }

    /// The template a folder has from one it's in, unless it has its own, and which folder that is.
    public func inheritedTemplate(of folder: String) -> (name: String, from: String)? {
        var path = folder
        while let slash = path.lastIndex(of: "/") {
            path = String(path[..<slash])
            if let template = folders[path]?.template { return template.isEmpty ? nil : (template, path) }
        }
        return nil
    }

    /// Where a folder's template is, among those there are (`Templates.available`), for a plain
    /// new note in it. Nil if it has none, or it's gone. Never for the templates themselves.
    public func templateURL(forNewNotesIn folder: String, among available: [(name: String, url: URL)], templatesFolder: String) -> URL? {
        guard templatesFolder.isEmpty || (folder != templatesFolder && !folder.hasPrefix(templatesFolder + "/")),
              let name = template(forNewNotesIn: folder) else { return nil }
        return available.first { $0.name.caseInsensitiveCompare(name) == .orderedSame }?.url
    }

    /// What a folder's template can be set to, how each reads, and which it is now.
    public func templateChoices(of folder: String, among names: [String]) -> (choices: [(title: String, value: String?)], current: String?) {
        let inherited = inheritedTemplate(of: folder)
        var choices: [(title: String, value: String?)] = [("None", inherited == nil ? nil : "")]
        if let inherited { choices.insert(("Same as “\(inherited.from)”", nil), at: 0) }
        choices += names.map { ($0, $0) }
        guard let own = folders[folder]?.template else { return (choices, nil) }
        if own.isEmpty { return (choices, inherited == nil ? nil : "") }
        if let name = names.first(where: { $0.caseInsensitiveCompare(own) == .orderedSame }) { return (choices, name) }
        choices.append(("\(own) (not found)", own))
        return (choices, own)
    }

    // MARK: Changes

    /// Changes how a folder looks, forgetting it once there's nothing left to say.
    public mutating func setLook(of folder: String, _ change: (inout FolderLook) -> Void) {
        var look = folders[folder] ?? FolderLook()
        change(&look)
        folders[folder] = look == FolderLook() ? nil : look
    }

    /// Moves a filter to just before another listed in the same place, or after all of them.
    /// False if nothing moves.
    @discardableResult
    public mutating func move(_ id: String, before target: String?) -> Bool {
        guard id != target, let from = filters.firstIndex(where: { $0.id == id }) else { return false }
        let before = filters
        let moved = filters.remove(at: from)
        if let target {
            guard let to = filters.firstIndex(where: { $0.id == target }), filters[to].listedUnder == moved.listedUnder else {
                filters = before
                return false
            }
            filters.insert(moved, at: to)
        } else {
            filters.append(moved)
        }
        return filters != before
    }

    /// Places in the order they've been dragged into. Any that order doesn't have follow the
    /// one they'd usually follow.
    public func arranged(_ keys: [String]) -> [String] {
        guard let order else { return keys }
        return Self.arrange(keys, by: order)
    }

    private static func arrange(_ keys: [String], by order: [String]) -> [String] {
        let present = Set(keys), known = Set(order)
        var result = order.filter(present.contains)
        for (index, key) in keys.enumerated() where !known.contains(key) {
            if index > 0, let before = result.firstIndex(of: keys[index - 1]) {
                result.insert(key, at: before + 1)
            } else {
                result.insert(key, at: 0)
            }
        }
        return result
    }

    /// Moves a place at the top level to just before another, or after them all (nil). `shown`
    /// is what's there now, in order. False if nothing moves.
    @discardableResult
    public mutating func moveAtTop(_ key: String, before target: String?, shown: [String]) -> Bool {
        guard key != target, shown.contains(key) else { return false }
        var moved = shown.filter { $0 != key }
        if let target {
            guard let index = moved.firstIndex(of: target) else { return false }
            moved.insert(key, at: index)
        } else {
            moved.append(key)
        }
        guard moved != shown else { return false }
        // What isn't shown now (Recent, switched off) keeps its place for when it is.
        let known = order ?? []
        let hidden = Set(known).subtracting(moved)
        for (index, key) in known.enumerated() where hidden.contains(key) {
            let after = index > 0 ? moved.firstIndex(of: known[index - 1]).map { $0 + 1 } : nil
            moved.insert(key, at: after ?? 0)
        }
        order = moved
        return true
    }

    /// Follows a folder renamed or moved, and those inside it. False if nothing is about them.
    @discardableResult
    public mutating func movingFolder(_ old: String, to new: String) -> Bool {
        func moved(_ path: String) -> String {
            path == old ? new : path.hasPrefix(old + "/") ? new + path.dropFirst(old.count) : path
        }
        let before = self
        for index in filters.indices {
            filters[index].folder = filters[index].folder.map(moved)
            filters[index].terms = filters[index].terms.map { FilterText.moving(FolderMove(from: old, to: new), in: $0) }
        }
        folders = Dictionary(folders.map { (moved($0.key), $0.value) }, uniquingKeysWith: { first, _ in first })
        // "folder:…", or pinned, "pin:folder:…".
        order = order?.map { key in
            guard let mark = key.range(of: "folder:"), ["", "pin:"].contains(key[..<mark.lowerBound]) else { return key }
            return key[..<mark.upperBound] + moved(String(key[mark.upperBound...]))
        }
        return self != before
    }
}
