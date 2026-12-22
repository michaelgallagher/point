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
///   "folders": { "Work": { "icon": "briefcase", "filters": ["topics", "people"], "older": "3 months" } } }
/// ```
public struct SidebarSettings: Codable, Equatable, Sendable {
    public static let path = ".point/sidebar.json"

    /// In the order the sidebar lists them, within each folder.
    public var filters: [SavedFilter]
    /// By path. "" is every note (All notes).
    public var folders: [String: FolderLook]

    /// A filter kept: a folder's notes (those in folders inside it too), or all the vault's,
    /// that meet its terms.
    public struct SavedFilter: Codable, Equatable, Sendable, Identifiable {
        /// Stable while the name changes.
        public var id: String
        public var name: String
        /// An SF Symbol's name; the filter's own if none.
        public var icon: String?
        /// Where it looks: a folder's path, or every note if none.
        public var folder: String?
        /// Listed at the sidebar's top level, though it looks in a folder.
        public var atTop: Bool?
        /// As the filter field takes them (see `FilterText`): `topics=Housing`, `#work`.
        public var terms: [String]

        public init(id: String = SidebarSettings.newID(), name: String, icon: String? = nil, folder: String? = nil, atTop: Bool = false, terms: [String]) {
            (self.id, self.name, self.icon, self.terms) = (id, name, icon, terms)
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

        public init(icon: String? = nil, filters: [String]? = nil, older: String? = nil) {
            (self.icon, self.filters, self.older) = (icon, filters, older)
        }
    }

    public init(filters: [SavedFilter] = [], folders: [String: FolderLook] = [:]) {
        (self.filters, self.folders) = (filters, folders)
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        filters = try container.decodeIfPresent([SavedFilter].self, forKey: .filters) ?? []
        folders = try container.decodeIfPresent([String: FolderLook].self, forKey: .folders) ?? [:]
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

    /// Follows a folder renamed or moved, and those inside it. False if nothing is about them.
    @discardableResult
    public mutating func movingFolder(_ old: String, to new: String) -> Bool {
        func moved(_ path: String) -> String {
            path == old ? new : path.hasPrefix(old + "/") ? new + path.dropFirst(old.count) : path
        }
        let before = self
        for index in filters.indices { filters[index].folder = filters[index].folder.map(moved) }
        folders = Dictionary(folders.map { (moved($0.key), $0.value) }, uniquingKeysWith: { first, _ in first })
        return self != before
    }
}
