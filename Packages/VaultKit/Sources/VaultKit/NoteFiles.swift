import Foundation

/// Creating, renaming and removing note files.
public enum NoteFiles {
    public enum FileError: Error, LocalizedError, Equatable {
        case emptyTitle
        case titleTaken(String)
        case folderTaken(String)
        case folderIntoItself
        case folderName
        case folderNameInLinks

        public var errorDescription: String? {
            switch self {
            case .emptyTitle: "A note needs a name."
            case .titleTaken(let title): "There's already a note called “\(title)”."
            case .folderTaken(let name): "There's already a folder called “\(name)” there."
            case .folderIntoItself: "A folder can't go inside itself."
            case .folderName: "A folder needs a name that doesn't start with a dot."
            case .folderNameInLinks: "A folder's name can't have # ^ | [ or ] in it, as links to its notes wouldn't work."
            }
        }
    }

    /// Makes a title safe as an Obsidian filename. Obsidian disallows `* " \ / < > : | ?` in
    /// filenames, and `# ^ [ ] |` would break links to the note.
    public static func sanitizedTitle(_ title: String) -> String {
        let forbidden = CharacterSet(charactersIn: "*\"\\/<>:|?#^[]")
        let cleaned = title.unicodeScalars.map { forbidden.contains($0) || CharacterSet.newlines.contains($0) ? " " : String($0) }.joined()
        let collapsed = cleaned.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        var result = String(collapsed.prefix(120)).trimmingCharacters(in: .whitespaces)
        while result.hasPrefix(".") { result.removeFirst() } // A leading dot would hide the file.
        while result.utf8.count > 230 { result.removeLast() } // A disk takes 255 bytes, `.md` and a number included.
        return result.trimmingCharacters(in: .whitespaces)
    }

    /// The name for a note that doesn't have a title yet, such as `2026-10-18 0942`.
    public static func untitledName(at date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HHmm"
        return formatter.string(from: date)
    }

    /// `folder/title.md`, or `title 2.md` and so on if that name is taken. Names are compared
    /// without regard to case, as on the Mac's file system. `existing` is the note being named,
    /// whose own name isn't taken. `taken` are the names (lowercase, without `.md`) of notes
    /// anywhere in the vault: a link names a note without its folder, so `[[Housing]]` mustn't
    /// mean two.
    public static func availableURL(for title: String, in folder: URL, excluding existing: URL? = nil, taken: Set<String> = []) -> URL {
        let own = existing?.deletingPathExtension().lastPathComponent.lowercased()
        let ownPath = existing?.standardizedFileURL.path.lowercased()
        func isTaken(_ name: String, _ url: URL) -> Bool {
            if url.standardizedFileURL.path.lowercased() == ownPath { return false }
            return FileManager.default.fileExists(atPath: url.path) || (name.lowercased() != own && taken.contains(name.lowercased()))
        }
        var name = title
        var candidate = folder.appendingPathComponent("\(name).md")
        var number = 2
        while isTaken(name, candidate) {
            // Within the length `sanitizedTitle` keeps to, its number and all.
            name = title.prefix(119 - String(number).count) + " \(number)"
            candidate = folder.appendingPathComponent("\(name).md")
            number += 1
        }
        return candidate
    }

    /// What giving a note a title makes of it: where its file goes, and its text.
    public struct Naming: Equatable, Sendable {
        /// Its title, as shown.
        public var title: String
        public var url: URL
        /// The note's text, with a `title:` only if its file can't be named as its title is, and,
        /// for a meeting or a daily or weekly note whose title says no day, its `date`.
        public var text: String
        /// Its file's name, without `.md`.
        public var name: String { url.deletingPathExtension().lastPathComponent }
    }

    /// What giving `title` to a note makes of it. Nothing's written. `existing` is its file, if it
    /// has one; `made` when it was made. A template keeps its text, which is for the notes made
    /// from it. Nil for a title with nothing in it.
    public static func naming(_ title: String, text: String, in folder: URL, existing: URL? = nil, made: Date = Date(),
                              typeProperty: String = "type", taken: Set<String> = [], isTemplate: Bool = false) -> Naming? {
        let title = NoteNames.cleaned(title)
        guard !title.isEmpty else { return nil }
        let current = existing?.deletingPathExtension().lastPathComponent
        var name = NoteNames.fileName(for: title)
        // Nothing of it a file can be named (`???`): the name it has will do.
        if name.isEmpty { name = current ?? NoteNames.untitledName(created: made) }
        let url = existing.flatMap { name == current ? $0 : nil } ?? availableURL(for: name, in: folder, excluding: existing, taken: taken)
        let plain = NoteNames.title(ofFileNamed: url.deletingPathExtension().lastPathComponent)
        if isTemplate, NoteNames.title(in: text) == nil { return Naming(title: plain, url: url, text: text) }
        var text = text
        if !isTemplate, let day = NoteNames.dayToKeep(for: title, text: text, typeProperty: typeProperty, name: current, made: made),
           let frontmatter = Frontmatter.parse(text) {
            let key = frontmatter.properties.first { $0.key.lowercased() == "date" }?.key ?? "date"
            let (range, replacement) = frontmatter.edit(setting: key, to: [day], isList: false)
            text = (text as NSString).replacingCharacters(in: range, with: replacement)
        }
        text = plain == title ? NoteNames.removingTitle(from: text) : NoteNames.settingTitle(title, in: text)
        return Naming(title: title, url: url, text: text)
    }

    /// Creates a note called `title` (nil: untitled, to be named later), and returns its URL.
    public static func createNamed(title: String?, text: String = "", in folder: URL, created: Date = Date(),
                                   typeProperty: String = "type", taken: Set<String> = []) throws -> URL {
        let naming = title.flatMap { self.naming($0, text: text, in: folder, made: created, typeProperty: typeProperty, taken: taken) }
        let url = naming?.url ?? availableURL(for: NoteNames.untitledName(created: created), in: folder, taken: taken)
        try FileIDs.create(Data((naming?.text ?? text).utf8), at: url)
        return url
    }

    /// Creates a note and returns its URL.
    public static func create(title: String, text: String = "", in folder: URL) throws -> URL {
        let title = sanitizedTitle(title)
        guard !title.isEmpty else { throw FileError.emptyTitle }
        let url = availableURL(for: title, in: folder)
        try FileIDs.create(Data(text.utf8), at: url)
        return url
    }

    /// Renames a note in place and returns its new URL. Links to it are updated separately.
    public static func rename(_ url: URL, to title: String) throws -> URL {
        let title = sanitizedTitle(title)
        guard !title.isEmpty else { throw FileError.emptyTitle }
        let destination = url.deletingLastPathComponent().appendingPathComponent("\(title).md")
        if destination.standardizedFileURL == url.standardizedFileURL { return url }
        // A change of case alone is allowed; any other existing file is not overwritten.
        let isCaseChange = destination.path.lowercased() == url.path.lowercased()
        if !isCaseChange, FileManager.default.fileExists(atPath: destination.path) {
            throw FileError.titleTaken(title)
        }
        var coordinationError: NSError?
        var moveError: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forMoving, writingItemAt: destination, options: .forReplacing, error: &coordinationError) { from, to in
            do {
                try FileManager.default.moveItem(at: from, to: to)
            } catch {
                moveError = error
            }
        }
        if let error = coordinationError ?? moveError { throw error }
        return destination
    }

    /// Moves a note into another folder (keeping its name, or adding a number if it's taken)
    /// and returns its new URL. Links to it are updated separately.
    public static func move(_ url: URL, toFolder folder: URL) throws -> URL {
        let destination = availableURL(for: url.deletingPathExtension().lastPathComponent, in: folder)
        var coordinationError: NSError?
        var moveError: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: url, options: .forMoving, writingItemAt: destination, options: .forReplacing, error: &coordinationError) { from, to in
            do {
                try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
                try FileManager.default.moveItem(at: from, to: to)
            } catch {
                moveError = error
            }
        }
        if let error = coordinationError ?? moveError { throw error }
        return destination
    }

    /// Moves a folder, with everything in it, into another folder and returns its new URL.
    /// It keeps its name: if the other folder already has one by that name, nothing moves.
    public static func moveFolder(_ url: URL, into parent: URL) throws -> URL {
        let source = url.standardizedFileURL, parent = parent.standardizedFileURL
        guard parent != source, !parent.path.hasPrefix(source.path + "/") else { throw FileError.folderIntoItself }
        let destination = parent.appendingPathComponent(source.lastPathComponent)
        guard !FileManager.default.fileExists(atPath: destination.path) else { throw FileError.folderTaken(source.lastPathComponent) }
        try relocate(source, to: destination)
        return destination
    }

    /// Renames a folder where it is, with everything in it, and returns its new URL. If there's
    /// a folder or file by that name there already, nothing's renamed.
    public static func renameFolder(_ url: URL, to name: String) throws -> URL {
        // Folder names can't contain the path separators macOS and Obsidian use.
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
        guard !name.isEmpty, !name.hasPrefix(".") else { throw FileError.folderName }
        guard name.rangeOfCharacter(from: CharacterSet(charactersIn: "#^|[]").union(.newlines)) == nil else { throw FileError.folderNameInLinks }
        let source = url.standardizedFileURL
        let destination = source.deletingLastPathComponent().appendingPathComponent(name, isDirectory: true)
        if name == source.lastPathComponent { return url }
        // A change of case alone is the same folder, on a disk that doesn't tell them apart.
        let isCaseChange = name.lowercased() == source.lastPathComponent.lowercased()
        if !isCaseChange, FileManager.default.fileExists(atPath: destination.path) { throw FileError.folderTaken(name) }
        try relocate(source, to: destination)
        return destination
    }

    private static func relocate(_ source: URL, to destination: URL) throws {
        var coordinationError: NSError?
        var moveError: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(writingItemAt: source, options: .forMoving, writingItemAt: destination, options: .forReplacing, error: &coordinationError) { from, to in
            do {
                try FileManager.default.moveItem(at: from, to: to)
            } catch {
                moveError = error
            }
        }
        if let error = coordinationError ?? moveError { throw error }
    }

    /// Moves a note to the trash Obsidian is set to use.
    public static func trash(_ url: URL, vault root: URL, option: ObsidianSettings.TrashOption) throws {
        switch option {
        case .local:
            let trash = root.appendingPathComponent(".trash")
            try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
            let title = url.deletingPathExtension().lastPathComponent
            try FileManager.default.moveItem(at: url, to: availableURL(for: title, in: trash))
        case .system, .none:
            try FileManager.default.trashItem(at: url, resultingItemURL: nil)
        }
    }
}
