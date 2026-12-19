import Foundation
import Testing
@testable import VaultKit

/// Copies of notes in the app's own storage, to read a note iCloud has taken off the phone.
struct NoteCopiesTests {
    private let base = FileManager.default.temporaryDirectory.appendingPathComponent("NoteCopies-\(UUID().uuidString)")
    private var root: URL { base.appendingPathComponent("Vault") }
    private var copies: NoteCopies { NoteCopies(folder: base.appendingPathComponent("Copies")) }

    private func note(_ id: String, _ text: String, modified: Date, downloaded: Bool = true) throws -> Note {
        let url = root.appendingPathComponent(id)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
        return Note(id: id, url: url, title: (id as NSString).lastPathComponent, modified: modified, created: modified, isDownloaded: downloaded)
    }

    @Test func copiesNotesAndOnlyThoseChangedSince() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let day = Date(timeIntervalSince1970: 1_800_000_000.25)
        let a = try note("Meetings/Weekly.md", "---\ntype: Meeting\n---\nPlans.", modified: day)
        let b = try note("Ideas.md", "An idea.", modified: day)
        #expect(copies.update(notes: [a, b], all: true) == 2)
        #expect(copies.copy(of: a.id)?.text == "---\ntype: Meeting\n---\nPlans.")
        #expect(copies.copy(of: a.id)?.modified.timeIntervalSince(day) ?? 1 < 0.001)
        #expect(copies.update(notes: [a, b], all: true) == 0)
        let changed = try note("Ideas.md", "A better idea.", modified: day.addingTimeInterval(60))
        #expect(copies.update(notes: [a, changed], all: true) == 1)
        #expect(copies.copy(of: b.id)?.text == "A better idea.")
    }

    @Test func aNoteNotOnTheDeviceKeepsItsCopy() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        let a = try note("A.md", "Kept.", modified: day)
        copies.update(notes: [a], all: true)
        let evicted = Note(id: a.id, url: a.url, title: a.title, modified: day.addingTimeInterval(60), created: day, isDownloaded: false)
        #expect(copies.update(notes: [evicted], all: true) == 0)
        #expect(copies.copy(of: a.id)?.text == "Kept.")
    }

    @Test func copiesOfNotesGoneGoToo() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let day = Date(timeIntervalSince1970: 1_800_000_000)
        let a = try note("Folder/A.md", "A", modified: day)
        let b = try note("B.md", "B", modified: day)
        copies.update(notes: [a, b], all: true)
        copies.update(notes: [b], all: false) // Only some notes: nothing goes.
        #expect(copies.copy(of: a.id) != nil)
        copies.update(notes: [b], all: true)
        #expect(copies.copy(of: a.id) == nil)
        #expect(copies.copy(of: b.id)?.text == "B")
    }
}
