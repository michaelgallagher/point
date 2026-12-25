import Foundation
import VaultKit

/// What a tag's page lists, on the Mac and the iPhone.
public struct TagNotes: Sendable {
    /// The notes that share the tag's name: its project's, or your own on it.
    public var named: [Note] = []
    /// Those about it: with the tag, or one nested in it, in their properties.
    public var about: [Note] = []
    /// Of those, which nested tags they're here by.
    public var nested: [Note.ID: String] = [:]
    /// Those with the tag only in their text.
    public var mentioning: [Note] = []

    public init() {}

    /// - Parameters:
    ///   - inProperties: the tags in each note's properties, which say what it's about.
    ///   - all: those and the tags in its text.
    public init(tag: String, tree: TopicTree, named: [Note], inProperties: [Note.ID: [String]], all: [Note.ID: [String]], note: (Note.ID) -> Note?) {
        let key = tag.lowercased(), within = Set(tree.nested(in: tag).map { $0.lowercased() })
        // (Tags nested with slashes too: `work/plans` is in `work`.)
        func isWithin(_ other: String) -> Bool { within.contains(other) || other.hasPrefix(key + "/") }
        self.named = named
        let own = Set(named.map(\.id))
        var seen = own
        for (id, tags) in inProperties where !own.contains(id) {
            let inside = tags.filter { isWithin($0.lowercased()) }
            guard !inside.isEmpty || tags.contains(where: { $0.lowercased() == key }), let note = note(id) else { continue }
            about.append(note)
            seen.insert(id)
            if !inside.isEmpty { nested[id] = inside.joined(separator: ", ") }
        }
        for (id, tags) in all where !seen.contains(id) && tags.contains(where: { $0.lowercased() == key }) {
            if let note = note(id) { mentioning.append(note) }
        }
    }

    /// The notes with a tag's name, or another it goes by, as their title: a project's first,
    /// then the nearest the vault's top.
    public static func named(as tag: String, tree: TopicTree, among titles: [String: [Note.ID]], templatesFolder: String,
                             isProject: (Note.ID) -> Bool) -> [Note.ID] {
        let names = Set(([tag] + tree.aliases(of: tag)).map(key)), templates = templatesFolder.lowercased()
        let ids = names.flatMap { titles[$0] ?? [] }.filter { templates.isEmpty || !$0.lowercased().hasPrefix(templates + "/") }
        return Array(ids.sorted {
            let a = isProject($0), b = isProject($1)
            return a != b ? a : $0.count != $1.count ? $0.count < $1.count : $0 < $1
        }.prefix(3))
    }

    /// The notes by their titles, as tags.
    public static func titles(of notes: [Note]) -> [String: [Note.ID]] {
        notes.reduce(into: [:]) { $0[key($1.title), default: []].append($1.id) }
    }

    /// A name as a tag in lower case would be written: `Service design` as `service-design`.
    /// (Every note's title is asked for this, so a plain one is done without `cleaned`.)
    static func key(_ name: String) -> String {
        var key: [UInt8] = []
        for byte in name.utf8 {
            switch byte {
            case 65...90: key.append(byte + 32)
            case 97...122, 48...57, 45, 95, 47: key.append(byte)
            case 32: if key.last != 32 { key.append(32) }
            case 38, 128...: return TopicTree.cleaned(name).lowercased()
            default: break
            }
        }
        return String(decoding: key.map { $0 == 32 ? 45 : $0 }, as: UTF8.self).trimmingCharacters(in: CharacterSet(charactersIn: "-/"))
    }
}
