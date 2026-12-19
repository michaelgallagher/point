import Foundation

/// A copy of each note's text, kept in the app's own storage, never the vault: for a note
/// iCloud has taken off the device to be read with no signal, rather than say it's downloading.
/// Only read, never written back: the note itself is edited once it's here.
///
/// Each copy is a file at the note's path under `folder`, dated as the note was when copied, so
/// keeping up is a look at each copy's date (`update`); only notes changed since are read.
public struct NoteCopies: Sendable {
    public let folder: URL

    public init(folder: URL) {
        self.folder = folder
    }

    /// A note's copy, if there is one, and when the note was last changed as copied.
    public func copy(of id: Note.ID) -> (text: String, modified: Date)? {
        let url = url(of: id)
        guard let data = try? Data(contentsOf: url),
              let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date else { return nil }
        return (String(decoding: data, as: UTF8.self), modified)
    }

    /// Brings the copies up to date with the notes: those on the device and changed since copied
    /// (or never copied) are read and copied; with `all`, the notes given being all of them,
    /// copies of notes no longer there go. A note not on the device keeps its copy. How many
    /// were copied. Reads files: not on the main thread.
    @discardableResult
    public func update(notes: [Note], all: Bool, isCancelled: () -> Bool = { false }) -> Int {
        let files = FileManager.default
        var copied = 0
        for note in notes where note.isDownloaded {
            if isCancelled() { return copied }
            let url = url(of: note.id)
            let modified = (try? files.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
            if let modified, abs(modified.timeIntervalSince(note.modified)) < 0.001 { continue }
            guard let text = try? NoteReader.read(contentsOf: note.url) else { continue }
            write(Data(text.utf8), to: url, modified: note.modified)
            copied += 1
        }
        if all, !notes.isEmpty { removeCopies(keeping: Set(notes.map(\.id))) }
        return copied
    }

    func url(of id: Note.ID) -> URL {
        id.split(separator: "/").reduce(folder) { $0.appendingPathComponent(String($1), isDirectory: false) }
    }

    private func write(_ data: Data, to url: URL, modified: Date) {
        let files = FileManager.default
        try? files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? data.write(to: url, options: .atomic)) != nil else { return }
        try? files.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
    }

    private func removeCopies(keeping ids: Set<Note.ID>) {
        let base = folder.standardizedFileURL.resolvingSymlinksInPath().pathComponents.count
        guard let enumerator = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey]) else { return }
        for case let url as URL in enumerator {
            guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            let id = url.standardizedFileURL.resolvingSymlinksInPath().pathComponents.dropFirst(base).joined(separator: "/")
            if !ids.contains(id) { try? FileManager.default.removeItem(at: url) }
        }
    }
}
