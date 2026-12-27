#if os(macOS)
import Foundation
import Testing
@testable import VaultKit

struct FileIDsTests {
    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("FileIDs-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// As iCloud does to a file it's to keep up with, which gives it an ID.
    private func track(_ url: URL) throws -> Int {
        #expect(chflags(url.path, 0x40) == 0)
        return try #require(FileIDs.id(of: url))
    }

    @Test func macOSHandsAnIDOnToAFileMadeUnderTheSameName() throws {
        let folder = try folder(), first = folder.appendingPathComponent("untitled.md"), named = folder.appendingPathComponent("Plans.md")
        defer { try? FileManager.default.removeItem(at: folder) }
        try Data().write(to: first, options: .withoutOverwriting)
        let id = try track(first)
        try FileManager.default.moveItem(at: first, to: named)
        try Data().write(to: first, options: .withoutOverwriting)
        // What `create` is for. If this fails, macOS has stopped doing it.
        #expect(FileIDs.id(of: first) == id)
    }

    @Test func aNewFileHasItsOwnID() throws {
        let folder = try folder(), first = folder.appendingPathComponent("untitled.md"), named = folder.appendingPathComponent("Plans.md")
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileIDs.create(Data("one".utf8), at: first)
        let id = try track(first)
        try FileManager.default.moveItem(at: first, to: named)
        try FileIDs.create(Data("two".utf8), at: first)
        #expect(FileIDs.id(of: named) == id)
        #expect(try track(first) != id)
        #expect(throws: CocoaError.self) { try FileIDs.create(Data(), at: first) }
        #expect(try Data(contentsOf: first) == Data("two".utf8))
    }

    @Test func notesMadeRenamedMovedAndDeletedKeepIDsApart() throws {
        let folder = try folder(), inner = folder.appendingPathComponent("Work")
        defer { try? FileManager.default.removeItem(at: folder) }
        var seen: Set<Int> = []
        func made() throws -> URL {
            let url = try NoteFiles.create(title: "Untitled", in: folder)
            #expect(url.lastPathComponent == "Untitled.md")
            #expect(seen.insert(try track(url)).inserted)
            return url
        }
        let renamed = try NoteFiles.rename(made(), to: "Plans")
        let moved = try NoteFiles.move(made(), toFolder: inner)
        try FileManager.default.removeItem(at: made())
        let last = try made()
        // One renamed to a name another just left.
        let again = try NoteFiles.rename(renamed, to: "Plans, old")
        let taking = try NoteFiles.rename(last, to: "Plans")
        let ids = [moved, again, taking].map { FileIDs.id(of: $0) }
        #expect(Set(ids.compactMap { $0 }).count == ids.compactMap { $0 }.count)
        #expect(FileIDs.id(of: taking) != nil)
    }

    @Test func looksInTheTrashToo() throws {
        let root = try folder(), trash = root.appendingPathComponent(".trash/Work")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: trash, withIntermediateDirectories: true)
        try FileIDs.create(Data(), at: trash.appendingPathComponent("Untitled 4.md"))
        #expect(FileIDs.trashed(in: root).map(\.id) == ["Trash/Work/Untitled 4.md"])
        #expect(FileIDs.shared(among: [], trashOf: root).isEmpty)
    }

    @Test func findsNotesThatShareAnID() {
        let ids = ["a.md": 1, "b.md": 2, "Work/c.md": 1, "d.md": 3]
        let notes = ["Work/c.md", "a.md", "b.md", "d.md", "e.md"].map {
            Note(id: $0, url: URL(fileURLWithPath: "/v/" + $0), title: $0, modified: .now, created: .now, isDownloaded: true)
        }
        #expect(FileIDs.shared(among: notes) { ids[$0.id] }.map { $0.map(\.id) } == [["Work/c.md", "a.md"]])
    }
}
#endif
