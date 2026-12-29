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
        return result.trimmingCharacters(in: .whitespaces)
    }

    /// The name for a note that doesn't have a title yet, such as `2026-10-18 0942`.
    public static func untitledName(at date: Date = Date()) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HHmm"
        return formatter.string(from: date)
    }

    /// `folder/title.md`, or `title 2.md` and so on if that name is taken.
    /// Names are compared without regard to case, as on the Mac's file system.
    public static func availableURL(for title: String, in folder: URL, excluding existing: URL? = nil) -> URL {
        var candidate = folder.appendingPathComponent("\(title).md")
        var number = 2
        while FileManager.default.fileExists(atPath: candidate.path), candidate.standardizedFileURL != existing?.standardizedFileURL {
            candidate = folder.appendingPathComponent("\(title) \(number).md")
            number += 1
        }
        return candidate
    }

    /// `folder/a-name.md`, or `a-name-2.md` and so on if that's taken: numbered with a hyphen, so
    /// it stays a name Point made. Compared without regard to case. `taken` are the names
    /// (lowercase, without `.md`) of notes anywhere in the vault: a link names a note without its
    /// folder, so `[[housing]]` mustn't mean two.
    public static func availableNamedURL(for name: String, in folder: URL, excluding existing: URL? = nil, taken: Set<String> = []) -> URL {
        let own = existing?.deletingPathExtension().lastPathComponent.lowercased()
        func isTaken(_ url: URL) -> Bool {
            let name = url.deletingPathExtension().lastPathComponent.lowercased()
            return name != own && taken.contains(name)
        }
        var candidate = folder.appendingPathComponent("\(name).md")
        var number = 2
        while isTaken(candidate) || (FileManager.default.fileExists(atPath: candidate.path) && candidate.standardizedFileURL != existing?.standardizedFileURL) {
            candidate = folder.appendingPathComponent("\(name)-\(number).md")
            number += 1
        }
        return candidate
    }

    /// Creates a note Point names, for `title` (nil: untitled, to be named later), with its
    /// `title:` set in its text, and returns its URL. `taken`: see `availableNamedURL`.
    public static func createNamed(title: String?, text: String = "", in folder: URL, created: Date = Date(),
                                   typeProperty: String = "type", taken: Set<String> = []) throws -> URL {
        let name = title.map { NoteNames.name(for: $0, text: text, typeProperty: typeProperty, created: created) } ?? NoteNames.untitledName(created: created)
        let url = availableNamedURL(for: name, in: folder, taken: taken)
        let body = title.map { NoteNames.settingTitle($0, in: text) } ?? text
        try FileIDs.create(Data(body.utf8), at: url)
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
