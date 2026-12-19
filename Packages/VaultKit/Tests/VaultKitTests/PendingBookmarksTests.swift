import Foundation
import Testing
@testable import VaultKit

/// Bookmarks changed while the vault's file couldn't be (no signal, the file not on the phone):
/// shown at once, kept, and written in order once it can be.
struct PendingBookmarksTests {
    private let base = FileManager.default.temporaryDirectory.appendingPathComponent("PendingBookmarks-\(UUID().uuidString)")
    private var root: URL { base.appendingPathComponent("Vault") }
    private var store: URL { base.appendingPathComponent("Pending/bookmarks.json") }
    private var file: URL { ObsidianBookmarks.file(in: root) }

    private func makeVault() throws {
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(#"{"items": [{"type": "file", "path": "A.md"}, {"type": "file", "path": "B.md"}], "other": true}"#.utf8).write(to: file)
    }

    private func unreadable(_ locked: Bool) throws {
        try FileManager.default.setAttributes([.posixPermissions: locked ? 0o000 : 0o644], ofItemAtPath: file.path)
    }

    @Test func aChangeThatCanBeWrittenIsWrittenAtOnce() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        try makeVault()
        var pending = PendingBookmarks(file: store)
        let written = pending.make(.add("C.md"), vault: root)
        #expect(written)
        #expect(pending.isEmpty)
        #expect(ObsidianBookmarks.load(vault: root).map(\.path) == ["A.md", "B.md", "C.md"])
        #expect(!FileManager.default.fileExists(atPath: store.path))
    }

    @Test func changesThatCantBeWrittenWaitAndShowAndAreKept() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        try makeVault()
        try unreadable(true)
        defer { try? unreadable(false) }
        var pending = PendingBookmarks(file: store)
        let written = pending.make(.add("C.md"), vault: root)
        #expect(!written)
        pending.make(.remove("A.md"), vault: root)
        pending.make(.rename("B.md", to: "Folder/B.md"), vault: root)
        pending.make(.reorder(["C.md", "Folder/B.md"]), vault: root)
        let known = [ObsidianBookmarks.Bookmark(path: "A.md", title: nil), .init(path: "B.md", title: "Bee")]
        #expect(pending.applied(to: known) == [.init(path: "C.md", title: nil), .init(path: "Folder/B.md", title: "Bee")])
        // Kept between launches.
        let reopened = PendingBookmarks(file: store)
        #expect(reopened.changes == [.add("C.md"), .remove("A.md"), .rename("B.md", to: "Folder/B.md"), .reorder(["C.md", "Folder/B.md"])])
    }

    @Test func waitingChangesAreWrittenInOrderOnceTheFileCanBe() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        try makeVault()
        try unreadable(true)
        var pending = PendingBookmarks(file: store)
        pending.make(.add("C.md"), vault: root)
        pending.make(.remove("A.md"), vault: root)
        #expect(pending.changes.count == 2)
        try unreadable(false)
        let flushed = pending.flush(vault: root)
        #expect(flushed == 2)
        #expect(pending.isEmpty)
        #expect(ObsidianBookmarks.load(vault: root).map(\.path) == ["B.md", "C.md"])
        // What Point doesn't know of in the file is kept.
        let object = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any])
        #expect(object["other"] as? Bool == true)
        #expect(!FileManager.default.fileExists(atPath: store.path))
    }
}
