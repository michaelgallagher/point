import Foundation
import MarkdownKit

/// A folder renamed, or moved into another: its path before and after, and what that makes of
/// anything that names it, or something inside it, by path.
public struct FolderMove: Sendable, Equatable {
    public let old: String
    public let new: String

    public init(from old: String, to new: String) {
        (self.old, self.new) = (old, new)
    }

    /// Where `path` (from the vault's root, in any case) is now, if it's the folder or in it;
    /// nil if it's neither. What follows the folder is kept as it's written.
    public func path(_ path: String) -> String? {
        let parts = path.split(separator: "/"), folder = old.split(separator: "/")
        guard !folder.isEmpty, parts.count >= folder.count,
              zip(parts, folder).allSatisfy({ $0.lowercased() == $1.lowercased() }) else { return nil }
        return ([new] + parts.dropFirst(folder.count).map(String.init)).joined(separator: "/")
    }

    // MARK: Links

    /// Updates the links in every note after the move: those that spell out a path to
    /// something in the folder, and those of its own notes that lead out of it. `notes` is the
    /// vault as it was before. Notes are written only if unchanged since read, and keep their
    /// dates. `also` changes the rest of a note's text that names the folder (a list's
    /// `list-from`), in the same write: nil if there's nothing to.
    /// The notes in the result go by their new IDs.
    public func updateNotes(_ notes: [Note], root: URL, also: (String) -> String? = { _ in nil }) -> LinkUpdater.Result {
        let links = Links(self, notes: notes, root: root)
        let name = (old as NSString).lastPathComponent.lowercased()
        var result = LinkUpdater.Result()
        for note in notes {
            let inside = path(note.id)
            let id = inside ?? note.id
            let url = inside == nil ? note.url : root.appendingPathComponent(id)
            guard let text = try? NoteReader.read(contentsOf: url) else { result.unreadNotes.append(id); continue }
            // Only parsed if it could have something to change: the folder's name (`%`: it may be
            // encoded), or a relative link out of it.
            let lowered = text.lowercased()
            guard lowered.contains(name) || lowered.contains("%") || (inside != nil && lowered.contains("../")) else { continue }
            let linked = links.rewrite(text, in: note.id)
            guard let changed = also(linked ?? text) ?? linked, changed != text else { continue }
            switch try? NoteWriter.write(changed, to: url, expecting: text, ifChanged: .report, keepingDate: true) {
            case .saved?: result.updatedNotes.append(id)
            default: result.skippedNotes.append(id)
            }
        }
        return result
    }

    /// Rewrites links after a folder's moved. Links by name alone still work, and are left.
    struct Links {
        let move: FolderMove
        private let before: LinkResolver
        private let ids: Set<String>
        private let existsNow: (String) -> Bool

        /// `existsNow`: whether there's a file at a path from the root, after the move.
        init(_ move: FolderMove, notes: [Note], existsNow: @escaping (String) -> Bool) {
            self.move = move
            before = LinkResolver(notes: notes)
            ids = Set(notes.map { $0.id.lowercased() })
            self.existsNow = existsNow
        }

        init(_ move: FolderMove, notes: [Note], root: URL) {
            self.init(move, notes: notes) { FileManager.default.fileExists(atPath: root.appendingPathComponent($0).path) }
        }

        private func moved(_ path: String) -> String { move.path(path) ?? path }

        /// Whether `path` was a note, or a file of another kind, before the move.
        private func existed(_ path: String) -> Bool {
            !path.isEmpty && (ids.contains(path.lowercased()) || existsNow(moved(path)))
        }

        /// `text`, from the note `sourceID` (its ID before the move), with its links leading
        /// where they did, or nil if none needed changing.
        func rewrite(_ text: String, in sourceID: String) -> String? {
            let ns = text as NSString
            var replacements: [(range: NSRange, text: String)] = []
            for link in LinkUpdater.wikiLinks(in: text) {
                var name = LinkResolver.stripSubpath(link.target)
                // (`\|` before a label, in a table.)
                if name.hasSuffix("\\") { name.removeLast() }
                guard name.contains("/"), let new = wikiPath(name, from: sourceID), new != name else { continue }
                replacements.append((NSRange(location: link.location, length: (name as NSString).length), new))
            }
            for token in MarkdownParser.parse(text) {
                let destination: String
                switch token.kind {
                case .link(let link), .image(let link): destination = link
                default: continue
                }
                let decoded = destination.removingPercentEncoding ?? destination
                guard !decoded.contains(":"), !decoded.hasPrefix("#") else { continue }
                let path = LinkResolver.stripSubpath(decoded)
                guard let new = markdownPath(path, from: sourceID), new != path else { continue }
                // The last in the link, as its label can be the same as where it leads.
                let range = ns.range(of: destination, options: .backwards, range: token.range)
                guard range.location != NSNotFound else { continue }
                let bracketed = range.location > 0 && ns.character(at: range.location - 1) == 60 // "<"
                // What follows `#` stays as it's written.
                let fragment = destination.firstIndex(of: "#").map { String(destination[$0...]) } ?? ""
                replacements.append((range, LinkUpdater.encode(new, bracketed: bracketed) + fragment))
            }
            guard !replacements.isEmpty else { return nil }
            let result = NSMutableString(string: text)
            for (range, new) in replacements.sorted(by: { $0.range.location > $1.range.location }) {
                result.replaceCharacters(in: range, with: new)
            }
            return result as String
        }

        /// A wikilink's path (`Work/Plan`, with or without `.md`) as it should be now; nil to
        /// leave it.
        private func wikiPath(_ written: String, from sourceID: String) -> String? {
            let name = written.trimmingCharacters(in: .whitespaces)
            func isThere(_ path: String) -> Bool { existed(path) || existed(path + ".md") }
            if name.hasPrefix("./") || name.hasPrefix("../") { return relative(name, from: sourceID, isThere: isThere) }
            let slash = name.hasPrefix("/") ? "/" : ""
            // The whole path, from the root.
            if let new = move.path(name), isThere(name) { return slash + new }
            // The end of one: left if it's still the end of the note's path.
            let isMarkdown = name.lowercased().hasSuffix(".md")
            guard let note = before.resolve(wikiTarget: name, from: sourceID), let newID = move.path(note.id) else { return nil }
            let end = "/" + (isMarkdown ? String(name.dropLast(3)) : name).lowercased()
            let path = LinkResolver.pathWithoutExtension(newID)
            return path.lowercased().hasSuffix(end) ? nil : slash + path + (isMarkdown ? ".md" : "")
        }

        /// A Markdown link's path as it should be now: from the note's folder, or if there's
        /// nothing there, from the root. Nil to leave it.
        private func markdownPath(_ path: String, from sourceID: String) -> String? {
            if !path.hasPrefix("/"), let new = relative(path, from: sourceID, isThere: existed) { return new }
            guard existed(LinkResolver.normalise(path)), !isRelative(path, from: sourceID),
                  let new = move.path(LinkResolver.normalise(path)) else { return nil }
            return (path.hasPrefix("/") ? "/" : "") + new
        }

        private func target(of path: String, from folder: String) -> String {
            LinkResolver.normalise(folder.isEmpty ? path : folder + "/" + path)
        }

        /// Whether a path leads somewhere from the note's own folder.
        private func isRelative(_ path: String, from sourceID: String) -> Bool {
            !path.hasPrefix("/") && existed(target(of: path, from: LinkResolver.folder(of: sourceID)))
        }

        private func relative(_ path: String, from sourceID: String, isThere: (String) -> Bool) -> String? {
            let old = target(of: path, from: LinkResolver.folder(of: sourceID))
            guard isThere(old) else { return nil }
            let folder = LinkResolver.folder(of: moved(sourceID)), new = moved(old)
            return target(of: path, from: folder) == new ? nil : LinkUpdater.relativePath(from: folder, to: new)
        }
    }

    // MARK: Settings

    /// The vault's settings that name folders by path, and the keys that do. (The Mac's
    /// sidebar is `SidebarSettings.movingFolder`.)
    private static let settings: [(file: String, keys: [String])] = [
        (".obsidian/app.json", ["attachmentFolderPath"]),
        (".obsidian/daily-notes.json", ["folder", "template"]),
        (".obsidian/templates.json", ["folder"]),
        (".obsidian/bookmarks.json", ["path"]),
        (".point/kinds.json", ["folder"]),
        (".point/types.json", ["folder"]),
    ]

    /// Has the vault's settings name the folder by its new path: where attachments, daily
    /// notes, templates, people and each kind of note go, and what's bookmarked. Only those
    /// paths change in each file; the rest stays as it's written. Returns the files that
    /// couldn't be changed.
    public func updateSettings(vault root: URL) -> [String] {
        var failed: [String] = []
        for (file, keys) in Self.settings {
            let url = root.appendingPathComponent(file)
            guard FileManager.default.fileExists(atPath: url.path) else { continue }
            guard let text = try? NoteReader.read(contentsOf: url) else { failed.append(file); continue }
            guard let changed = json(text, keys: keys) else { continue }
            if case .saved? = try? NoteWriter.write(changed, to: url, expecting: text, ifChanged: .report) { continue }
            failed.append(file)
        }
        // A People folder that's known by its name alone has to be named now.
        var types = PointTypes.load(vault: root)
        if types.people.folder == nil, old.lowercased() == "people", new.lowercased() != "people", !failed.contains(".point/types.json") {
            types.people.folder = new
            do { try types.save(vault: root) } catch { failed.append(".point/types.json") }
        }
        return failed
    }

    /// JSON with the strings given to `keys` that are the folder, or in it, changed; nil if
    /// there are none.
    func json(_ text: String, keys: [String]) -> String? {
        let pattern = #""(?:"# + keys.joined(separator: "|") + #")"\s*:\s*("(?:[^"\\]|\\.)*")"#
        guard let expression = try? NSRegularExpression(pattern: pattern) else { return nil }
        let result = NSMutableString(string: text)
        for match in expression.matches(in: text, range: NSRange(location: 0, length: result.length)).reversed() {
            let range = match.range(at: 1)
            guard let value = try? JSONSerialization.jsonObject(with: Data(result.substring(with: range).utf8), options: .fragmentsAllowed) as? String,
                  let new = path(value), new != value,
                  let data = try? JSONSerialization.data(withJSONObject: new, options: [.fragmentsAllowed, .withoutEscapingSlashes]) else { continue }
            result.replaceCharacters(in: range, with: String(decoding: data, as: UTF8.self))
        }
        return result as String == text ? nil : result as String
    }
}
