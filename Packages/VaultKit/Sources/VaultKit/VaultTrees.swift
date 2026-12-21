import Foundation

/// The vault's folders: those its notes are in, and any others found on disk (empty ones).
public struct FolderTree: Sendable {
    /// Each folder's path (`Projects/Archive`; the vault root is "") and how many notes are in
    /// it, including in its subfolders.
    public let noteCounts: [String: Int]

    public init(notes: [Note], folders: [String] = []) {
        var counts: [String: Int] = [:]
        for note in notes {
            var folder = Self.folder(of: note.id)
            while !folder.isEmpty {
                counts[folder, default: 0] += 1
                folder = Self.parent(of: folder)
            }
        }
        // Folders without notes still show, with a count of 0 (as do the folders above them).
        for path in folders {
            var folder = path
            while !folder.isEmpty {
                if counts[folder] == nil { counts[folder] = 0 }
                folder = Self.parent(of: folder)
            }
        }
        noteCounts = counts
    }

    /// The folders directly inside `path`, in Finder order.
    public func subfolders(of path: String) -> [String] {
        noteCounts.keys
            .filter { Self.parent(of: $0) == path }
            .sorted { Self.name(of: $0).localizedStandardCompare(Self.name(of: $1)) == .orderedAscending }
    }

    /// The folder a note is in: `Projects/Archive` for `Projects/Archive/Idea.md`, "" for the root.
    public static func folder(of noteID: String) -> String {
        noteID.split(separator: "/").dropLast().joined(separator: "/")
    }

    public static func parent(of path: String) -> String {
        path.split(separator: "/").dropLast().joined(separator: "/")
    }

    public static func name(of path: String) -> String {
        path.split(separator: "/").last.map(String.init) ?? path
    }
}

/// The vault's tags as a hierarchy, `work` above `work/imprint`.
public struct TagTree: Sendable {
    public struct Entry: Sendable, Equatable, Identifiable {
        /// The full tag, such as `work/imprint`.
        public let tag: String
        /// How deep it is: 0 for `work`, 1 for `work/imprint`.
        public let depth: Int
        /// Notes with this tag or any tag under it.
        public let count: Int
        public var id: String { tag.lowercased() }
        /// The last part, such as `imprint`.
        public var name: String { tag.split(separator: "/").last.map(String.init) ?? tag }
    }

    /// Every tag in tree order: each parent followed by its children, alphabetically.
    public let entries: [Entry]

    /// - Parameter tagsByNote: each note's tags, as written.
    public init(tagsByNote: [[String]]) {
        var counts: [String: Int] = [:]   // Keyed by lowercased tag.
        var spelling: [String: String] = [:]
        for tags in tagsByNote {
            var seen = Set<String>()
            for tag in tags {
                // Count the note once for the tag and once for each parent above it.
                let parts = tag.split(separator: "/").map(String.init)
                for depth in parts.indices {
                    let path = parts[0...depth].joined(separator: "/")
                    let key = path.lowercased()
                    if spelling[key] == nil { spelling[key] = path }
                    if seen.insert(key).inserted { counts[key, default: 0] += 1 }
                }
            }
        }
        // Sorting by path segments keeps every child right after its parent.
        let keys = counts.keys.sorted { a, b in
            let x = a.split(separator: "/"), y = b.split(separator: "/")
            for (p, q) in zip(x, y) where p != q {
                return String(p).localizedStandardCompare(String(q)) == .orderedAscending
            }
            return x.count < y.count
        }
        entries = keys.map { key in
            Entry(tag: spelling[key]!, depth: key.split(separator: "/").count - 1, count: counts[key]!)
        }
    }

    /// The tags directly under `tag`.
    public func children(of tag: String) -> [Entry] {
        let prefix = tag.lowercased() + "/"
        let depth = tag.split(separator: "/").count
        return entries.filter { $0.id.hasPrefix(prefix) && $0.depth == depth }
    }

    /// Whether a note's tags include `tag` or a tag under it (ignoring case).
    public static func tags(_ tags: [String], include tag: String) -> Bool {
        let wanted = tag.lowercased()
        return tags.contains { $0.lowercased() == wanted || $0.lowercased().hasPrefix(wanted + "/") }
    }
}

/// A place in the sidebar to browse.
public enum SidebarPlace: Hashable, Sendable, Codable {
    /// The vault's top level: its folders, and the notes not in any.
    case allNotes
    /// A folder, by path from the vault root.
    case folder(String)
    case tag(String)
    /// Every note, in one list, whatever folder it's in.
    case everything
    /// The notes bookmarked, in one list.
    case bookmarks
    /// Notes deleted, kept for a while before they go for good.
    case trash
    /// Every property in the vault, each with the notes that have it.
    case properties
    /// A property, by name: its values, and the notes that have it.
    case property(String)
    /// The notes giving a property this value.
    case propertyValue(String, String)
    /// The vault's kinds of note (`.point/kinds.json`), each with its notes.
    case types
    /// Every tag, to choose one from (in one column; two columns list them under folders).
    case tags
    /// A kind's notes: those whose property (`type`, usually) is its name.
    case kind(String, String)
    /// Every list note (with `list-from`, `list-tags`, `list-where` or `list-notes`), wherever it is.
    case lists
    /// The notes opened lately, the newest first.
    case recent
    /// A collection: a list note, by ID, its notes in the list's order. Listed in the sidebar
    /// in the order the vault's Collections note gives.
    case collection(String)
    /// The notes in none of the collections: what's still to be put somewhere.
    case inbox

    /// For storing pins: `folder:Work`, `tag:work/imprint`.
    public var key: String {
        switch self {
        case .allNotes: "all"
        case .folder(let path): "folder:" + path
        case .tag(let tag): "tag:" + tag
        case .everything: "everything"
        case .bookmarks: "bookmarks"
        case .trash: "trash"
        case .properties: "properties"
        case .property(let name): "property:" + name
        case .propertyValue(let name, let value): "value:" + name + "\u{1F}" + value
        case .types: "types"
        case .tags: "tags"
        case .kind(let property, let name): "kind:" + property + "\u{1F}" + name
        case .lists: "lists"
        case .recent: "recent"
        case .collection(let id): "collection:" + id
        case .inbox: "inbox"
        }
    }

    public init?(key: String) {
        if key == "all" { self = .allNotes }
        else if key == "everything" { self = .everything }
        else if key == "bookmarks" { self = .bookmarks }
        else if key == "trash" { self = .trash }
        else if key == "properties" { self = .properties }
        else if key == "types" { self = .types }
        else if key == "tags" { self = .tags }
        else if key == "lists" { self = .lists }
        else if key == "recent" { self = .recent }
        else if key == "inbox" { self = .inbox }
        else if key.hasPrefix("kind:"), let split = key.dropFirst(5).firstIndex(of: "\u{1F}") {
            self = .kind(String(key.dropFirst(5)[..<split]), String(key.dropFirst(5)[key.index(after: split)...]))
        }
        else if key.hasPrefix("property:") { self = .property(String(key.dropFirst(9))) }
        else if key.hasPrefix("value:"), let split = key.dropFirst(6).firstIndex(of: "\u{1F}") {
            self = .propertyValue(String(key.dropFirst(6)[..<split]), String(key.dropFirst(6)[key.index(after: split)...]))
        }
        else if key.hasPrefix("collection:") { self = .collection(String(key.dropFirst(11))) }
        else if key.hasPrefix("folder:") { self = .folder(String(key.dropFirst(7))) }
        else if key.hasPrefix("tag:") { self = .tag(String(key.dropFirst(4))) }
        else { return nil }
    }

    /// Where the back arrow goes: a folder's parent folder, a tag's parent tag, a value's
    /// property, a property's list of properties, a kind's list of types, else All Notes.
    public var parent: SidebarPlace {
        switch self {
        case .allNotes, .everything, .bookmarks, .trash, .properties, .types, .tags, .lists, .recent: .allNotes
        case .kind, .collection, .inbox: .allNotes
        case .property: .properties
        case .propertyValue(let name, _): .property(name)
        case .folder(let path):
            FolderTree.parent(of: path).isEmpty ? .allNotes : .folder(FolderTree.parent(of: path))
        case .tag(let tag):
            tag.contains("/") ? .tag(FolderTree.parent(of: tag)) : .tags
        }
    }
}
