import Foundation

/// Files' document IDs: the number macOS gives a file iCloud keeps up with, by which iCloud knows
/// it again when it's renamed or saved anew. Two files with the same one are the same file to
/// iCloud: only one of them reaches other devices, under one name, with no error anywhere.
///
/// macOS carries an ID over by name. When a thread moves or deletes a file, and then makes one
/// with the name it had, the new file gets the old one's ID (it's how apps that save by replacing
/// a file keep it the same file). So "untitled" named, then another "untitled" made, can leave
/// two notes with one ID. macOS remembers only what the same thread did last, so a file made on a
/// thread of its own always gets an ID of its own.
public enum FileIDs {
    /// Makes a file that's new, never over another (`fileWriteFileExists` if there is one), with
    /// an ID of its own. Everything Point makes in a vault is made here.
    public static func create(_ data: Data, at url: URL) throws {
        try onOwnThread { try data.write(to: url, options: .withoutOverwriting) }
    }

    private final class Box: @unchecked Sendable { var error: Error? }

    private static func onOwnThread(_ work: @escaping @Sendable () throws -> Void) throws {
        let box = Box(), done = DispatchSemaphore(value: 0)
        let thread = Thread {
            do { try work() } catch { box.error = error }
            done.signal()
        }
        thread.qualityOfService = .userInitiated
        thread.start()
        done.wait()
        if let error = box.error { throw error }
    }

    #if os(macOS)
    /// The file's ID. Nil if it hasn't one (iCloud isn't keeping up with it).
    public static func id(of url: URL) -> Int? {
        (try? URL(fileURLWithPath: url.path).resourceValues(forKeys: [.documentIdentifierKey]))?.documentIdentifier
    }

    /// Notes with the same ID as another, together, each by name. Reads each file's details:
    /// not on the main thread.
    public static func shared(among notes: [Note], trashOf root: URL) -> [[Note]] {
        shared(among: notes + trashed(in: root)) { id(of: $0.url) }
    }

    /// Notes in the vault's trash too: deleting one for good could take the note it shares with.
    static func trashed(in root: URL) -> [Note] {
        let trash = root.appendingPathComponent(".trash")
        let paths = FileManager.default.enumerator(atPath: trash.path)?.compactMap { $0 as? String } ?? []
        return paths.filter { $0.lowercased().hasSuffix(".md") }.map {
            Note(id: "Trash/" + $0, url: trash.appendingPathComponent($0), title: $0, modified: .distantPast, created: .distantPast, isDownloaded: true)
        }
    }

    static func shared(among notes: [Note], id: (Note) -> Int?) -> [[Note]] {
        var byID: [Int: [Note]] = [:]
        for note in notes { if let id = id(note) { byID[id, default: []].append(note) } }
        return byID.values.filter { $0.count > 1 }.map { $0.sorted { $0.id < $1.id } }.sorted { $0[0].id < $1[0].id }
    }
    #endif
}
