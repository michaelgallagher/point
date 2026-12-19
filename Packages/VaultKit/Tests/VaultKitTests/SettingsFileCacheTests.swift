import Foundation
import Testing
@testable import VaultKit

struct SettingsFileCacheTests {
    private let base = FileManager.default.temporaryDirectory.appendingPathComponent("SettingsFileCache-\(UUID().uuidString)")
    private var root: URL { base.appendingPathComponent("Vault") }
    private var cache: SettingsFileCache { SettingsFileCache(folder: base.appendingPathComponent("Cache"), root: root) }

    private func write(_ text: String, to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }

    private let kinds = #"{"kinds": [{"name": "Meeting"}, {"name": "Media"}]}"#

    @Test func keepsWhatItReadAndGivesItWhenTheFileCantBeRead() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let file = NoteKinds.file(in: root)
        try write(kinds, to: file)
        #expect(NoteKinds.load(vault: root, reading: cache.reading).kinds.map(\.name) == ["Meeting", "Media"])
        // Unreadable now (as a file iCloud has taken away is, with no signal): read as it was.
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }
        #expect(NoteKinds.load(vault: root).isEmpty) // Without the cache, as before.
        #expect(NoteKinds.load(vault: root, reading: cache.reading).kinds.map(\.name) == ["Meeting", "Media"])
    }

    @Test func takesInAChangedFile() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let file = root.appendingPathComponent(".obsidian/bookmarks.json")
        try write(#"{"items": [{"type": "file", "path": "A.md"}]}"#, to: file)
        #expect(ObsidianBookmarks.load(vault: root, reading: cache.reading).map(\.path) == ["A.md"])
        try write(#"{"items": [{"type": "file", "path": "B.md"}]}"#, to: file)
        #expect(ObsidianBookmarks.load(vault: root, reading: cache.reading).map(\.path) == ["B.md"])
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }
        #expect(ObsidianBookmarks.load(vault: root, reading: cache.reading).map(\.path) == ["B.md"])
    }

    @Test func aFileDeletedFromTheVaultIsGoneFromTheCache() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let file = NoteKinds.file(in: root)
        try write(kinds, to: file)
        _ = cache.data(at: file)
        try FileManager.default.removeItem(at: file)
        #expect(cache.data(at: file) == nil)
        #expect(!FileManager.default.fileExists(atPath: cache.copyURL(for: file)!.path))
    }

    @Test func aVaultNotThereForAMomentReadsAsItLastWas() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let file = PointTypes.file(in: root)
        try write("{}", to: file)
        _ = cache.data(at: file)
        try FileManager.default.removeItem(at: root)
        #expect(cache.data(at: file) == Data("{}".utf8))
    }

    @Test func readsObsidiansSettingsThroughIt() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let file = root.appendingPathComponent(".obsidian/templates.json")
        try write(#"{"folder": "Templates"}"#, to: file)
        #expect(ObsidianSettings.load(vault: root, reading: cache.reading).templatesFolder == "Templates")
        try FileManager.default.setAttributes([.posixPermissions: 0o000], ofItemAtPath: file.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: file.path) }
        #expect(ObsidianSettings.load(vault: root, reading: cache.reading).templatesFolder == "Templates")
    }

    @Test func aFileNotOnTheDeviceReadsAsItLastWasWithoutWaitingForIt() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let file = NoteKinds.file(in: root)
        try write(kinds, to: file)
        let offline = SettingsFileCache(folder: cache.folder, root: root, pretendsNotDownloaded: true)
        // Never read before: nothing to give (rather than waiting on iCloud for it).
        #expect(offline.data(at: file) == nil)
        _ = cache.data(at: file)
        #expect(NoteKinds.load(vault: root, reading: offline.reading).kinds.map(\.name) == ["Meeting", "Media"])
    }

    @Test func aFileOutsideTheVaultIsReadDirectly() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        let file = base.appendingPathComponent("elsewhere.json")
        try write("{}", to: file)
        #expect(cache.copyURL(for: file) == nil)
        #expect(cache.data(at: file) == Data("{}".utf8))
    }
}
