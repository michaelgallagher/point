import Foundation
import Testing
@testable import VaultKit

private func note(_ id: String) -> Note {
    Note(id: id, url: URL(fileURLWithPath: "/vault/\(id)"), title: String((id as NSString).lastPathComponent.dropLast(3)),
         modified: .distantPast, created: .distantPast, isDownloaded: true)
}

struct FolderMoveLinkTests {
    private func rewrite(_ text: String, from source: String, _ old: String = "Work", to new: String = "Day job", files: Set<String> = []) -> String? {
        let notes = ["Work/Plan.md", "Work/Sub/Deep.md", "Home/Work/Shelf.md", "Daily/Today.md", "Workshop/Plan.md"].map(note)
        return FolderMove.Links(FolderMove(from: old, to: new), notes: notes, existsNow: files.contains).rewrite(text, in: source)
    }

    @Test func pathsInWikiLinksFollow() {
        #expect(rewrite("[[Work/Plan]] ![[Work/Plan.md#Goals|goals]] [[/Work/Sub/Deep]]", from: "Daily/Today.md")
                == "[[Day job/Plan]] ![[Day job/Plan.md#Goals|goals]] [[/Day job/Sub/Deep]]")
        #expect(rewrite("---\npeople: \"[[Work/Plan]]\"\n---\n", from: "Daily/Today.md") == "---\npeople: \"[[Day job/Plan]]\"\n---\n")
        #expect(rewrite("| a |\n| --- |\n| [[Work/Plan\\|p]] |\n", from: "Daily/Today.md") == "| a |\n| --- |\n| [[Day job/Plan\\|p]] |\n")
        #expect(rewrite("![[Work/photo.png]]", from: "Daily/Today.md", files: ["Day job/photo.png"]) == "![[Day job/photo.png]]")
    }

    @Test func whatStillWorksIsLeft() {
        // By name; to a folder whose name only starts the same; the end of a path; a link to nothing; code.
        for text in ["[[Plan]]", "[[Workshop/Plan]]", "[[Sub/Deep]]", "[[Work/Nothing]]", "`[[Work/Plan]]`", "[w](https://a.com/Work/Plan.md)"] {
            #expect(rewrite(text, from: "Daily/Today.md") == nil, "\(text)")
        }
    }

    @Test func theEndOfAPathThatNamesTheFolder() {
        #expect(rewrite("[[Work/Shelf]]", from: "Daily/Today.md", "Home/Work", to: "Home/Job") == "[[Home/Job/Shelf]]")
    }

    @Test func markdownLinksKeepTheirStyle() {
        #expect(rewrite("[p](../Work/Plan.md#a%20b) [q](Work/Plan.md) [r](<Work/Plan.md>)", from: "Daily/Today.md")
                == "[p](../Day%20job/Plan.md#a%20b) [q](Day%20job/Plan.md) [r](<Day job/Plan.md>)")
        // A label that's the same as the path stays the words it is.
        #expect(rewrite("[Work/Plan.md](Work/Plan.md)", from: "Daily/Today.md") == "[Work/Plan.md](Day%20job/Plan.md)")
        #expect(rewrite("![x](../Work/a.png)", from: "Daily/Today.md", files: ["Day job/a.png"]) == "![x](../Day%20job/a.png)")
    }

    @Test func linksInsideTheFolder() {
        // Renamed, its notes' relative links still lead where they did.
        #expect(rewrite("[d](Sub/Deep.md) [t](../Daily/Today.md)", from: "Work/Plan.md") == nil)
        // Moved deeper, those that lead out of it need another step up.
        #expect(rewrite("[d](Sub/Deep.md) [t](../Daily/Today.md)", from: "Work/Plan.md", to: "Home/Old/Work")
                == "[d](Sub/Deep.md) [t](../../../Daily/Today.md)")
    }

    @Test func aChangeOfCaseAlone() {
        #expect(rewrite("[[Work/Plan]] [p](../Work/Plan.md)", from: "Daily/Today.md", to: "work") == "[[work/Plan]] [p](../work/Plan.md)")
    }
}

struct FolderRenameTests {
    private func vault(_ files: [String: String]) throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("FolderRename-\(UUID().uuidString)")
        for (path, text) in files {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        return root
    }

    private func text(_ path: String, in root: URL) throws -> String {
        try String(contentsOf: root.appendingPathComponent(path), encoding: .utf8)
    }

    @Test func renamesWithEverythingInItAndKeepsDates() throws {
        let root = try vault(["Work/Sub/Deep.md": "[[Work/Plan]]", "Work/Plan.md": "plan", "Work/a.png": "", "Today.md": "![[Work/a.png]] [[Work/Plan]]\n"])
        defer { try? FileManager.default.removeItem(at: root) }
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: root.appendingPathComponent("Today.md").path)
        let notes = try VaultScanner.scan(root)
        let url = try NoteFiles.renameFolder(root.appendingPathComponent("Work"), to: " Day job ")
        #expect(url.lastPathComponent == "Day job")
        let result = FolderMove(from: "Work", to: "Day job").updateNotes(notes, root: root)
        #expect(Set(result.updatedNotes) == ["Day job/Sub/Deep.md", "Today.md"])
        #expect(result.skippedNotes.isEmpty && result.unreadNotes.isEmpty)
        #expect(try text("Today.md", in: root) == "![[Day job/a.png]] [[Day job/Plan]]\n")
        #expect(try text("Day job/Sub/Deep.md", in: root) == "[[Day job/Plan]]")
        #expect(!FileManager.default.fileExists(atPath: root.appendingPathComponent("Work").path))
        let modified = try FileManager.default.attributesOfItem(atPath: root.appendingPathComponent("Today.md").path)[.modificationDate] as? Date
        #expect(abs((modified ?? .now).timeIntervalSince(date)) < 2)
    }

    @Test func neverMergesOrOverwrites() throws {
        let root = try vault(["A/One.md": "a", "B/One.md": "b", "Note.md": ""])
        defer { try? FileManager.default.removeItem(at: root) }
        let a = root.appendingPathComponent("A")
        #expect(throws: NoteFiles.FileError.folderTaken("B")) { try NoteFiles.renameFolder(a, to: "B") }
        #expect(throws: NoteFiles.FileError.folderTaken("Note.md")) { try NoteFiles.renameFolder(a, to: "Note.md") }
        #expect(throws: NoteFiles.FileError.folderName) { try NoteFiles.renameFolder(a, to: "  ") }
        #expect(throws: NoteFiles.FileError.folderName) { try NoteFiles.renameFolder(a, to: ".hidden") }
        #expect(throws: NoteFiles.FileError.folderNameInLinks) { try NoteFiles.renameFolder(a, to: "A #1") }
        #expect(try text("A/One.md", in: root) == "a")
        #expect(try text("B/One.md", in: root) == "b")
    }

    @Test func aChangeOfCase() throws {
        let root = try vault(["work/One.md": "a"])
        defer { try? FileManager.default.removeItem(at: root) }
        _ = try NoteFiles.renameFolder(root.appendingPathComponent("work"), to: "Work")
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path) == ["Work"])
        #expect(try text("Work/One.md", in: root) == "a")
    }

    @Test func settingsFollowAndKeepTheRest() throws {
        let kinds = "{\"kinds\": [\n  {\"name\": \"Work\", \"folder\": \"Work/Sub\", \"mine\": 1},\n  {\"name\": \"Shop\", \"folder\": \"Workshop\"}\n]}\n"
        let root = try vault([
            ".point/kinds.json": kinds,
            ".obsidian/app.json": "{\"attachmentFolderPath\": \"Work\\/Files\", \"x\": [1,  2]}",
            ".obsidian/daily-notes.json": "{\"folder\":\"work\",\"template\":\"Work/Day\"}",
            ".obsidian/bookmarks.json": "{\"items\":[{\"type\":\"folder\",\"path\":\"Work\"},{\"type\":\"file\",\"path\":\"Work/A.md\",\"title\":\"Work\"}]}",
        ])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(FolderMove(from: "Work", to: "Day \"job\"").updateSettings(vault: root).isEmpty)
        #expect(try text(".point/kinds.json", in: root) == kinds.replacingOccurrences(of: "Work/Sub", with: "Day \\\"job\\\"/Sub"))
        #expect(try text(".obsidian/app.json", in: root) == "{\"attachmentFolderPath\": \"Day \\\"job\\\"/Files\", \"x\": [1,  2]}")
        #expect(ObsidianSettings.load(vault: root).dailyNotesFolder == "Day \"job\"")
        #expect(ObsidianSettings.load(vault: root).dailyNotesTemplate == "Day \"job\"/Day")
        #expect(ObsidianBookmarks.load(vault: root).map(\.path) == ["Day \"job\"/A.md"])
        #expect(ObsidianBookmarks.load(vault: root).first?.title == "Work")
    }

    @Test func aPeopleFolderKnownByNameIsStillPeoples() throws {
        let root = try vault(["People/Sam.md": ""])
        defer { try? FileManager.default.removeItem(at: root) }
        #expect(FolderMove(from: "People", to: "Everyone").updateSettings(vault: root).isEmpty)
        #expect(PointTypes.load(vault: root).people.folder == "Everyone")
    }

    @Test func theTrashPutsNotesBackWhereTheFolderIsNow() throws {
        let root = try vault(["Work/A.md": ""])
        defer { try? FileManager.default.removeItem(at: root) }
        let records = TrashRecords(root: root, loadLocal: { nil }, saveLocal: { _ in })
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try records.set(["B.md": .init(deleted: date, folder: "Work/Sub", deletedByPoint: true, images: [.init(name: "b.png", path: "Work/b.png")]),
                         "C.md": .init(deleted: date, folder: "", deletedByPoint: true)])
        try records.follow(FolderMove(from: "Work", to: "Job"))
        #expect(records.all["B.md"]?.folder == "Job/Sub")
        #expect(records.all["B.md"]?.images?.first?.path == "Job/b.png")
        #expect(records.all["C.md"]?.folder == "")
    }
}
