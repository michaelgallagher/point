import Foundation
import Testing
@testable import VaultKit

struct VaultCopiesTests {
    private let base = FileManager.default.temporaryDirectory.appendingPathComponent("Copies-\(UUID().uuidString)")
    private var root: URL { base.appendingPathComponent("Vault") }
    private func copies(limit: Int = 14) -> VaultCopies { VaultCopies(storage: base.appendingPathComponent("Storage"), vaultKey: "vault", limit: limit) }
    private func day(_ n: Int) -> Date { Date(timeIntervalSince1970: 1_790_000_000 + Double(n) * 86_400) }
    private func write(_ text: String, _ path: String) throws {
        let url = root.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
    }

    @Test func copiesEverythingOnceADay() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        try write("One", "One.md")
        try write("Two", "Deep/Er/Two.md")
        try write("{}", ".point/tags.json")
        let made = try #require(try copies().makeDaily(of: root, now: day(0)))
        #expect(made.notes == 2 && made.missing.isEmpty && !made.hasShrunk)
        for path in ["One.md", "Deep/Er/Two.md", ".point/tags.json"] {
            #expect(FileManager.default.contentsEqual(atPath: root.appendingPathComponent(path).path, andPath: made.copy.url.appendingPathComponent(path).path))
        }
        #expect(try copies().makeDaily(of: root, now: day(0).addingTimeInterval(60)) == nil)
        // A note changed since is as it was in the copy.
        try write("Changed", "One.md")
        #expect(try String(contentsOf: made.copy.url.appendingPathComponent("One.md"), encoding: .utf8) == "One")
        #expect(try copies().makeDaily(of: root, now: day(1)) != nil)
        #expect(copies().all().count == 2)
    }

    @Test func theOldestGo() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        try write("One", "One.md")
        for n in 0..<5 { try copies(limit: 3).makeDaily(of: root, now: day(n)) }
        let kept = copies().all().map { Int(($0.made.timeIntervalSince1970 - day(0).timeIntervalSince1970) / 86_400) }
        #expect(kept == [4, 3, 2])
    }

    @Test func nothingGoesWhenNotesHaveGone() throws {
        defer { try? FileManager.default.removeItem(at: base) }
        for n in 0..<10 { try write("Note", "\(n).md") }
        try copies(limit: 1).makeDaily(of: root, now: day(0))
        for n in 0..<5 { try FileManager.default.removeItem(at: root.appendingPathComponent("\(n).md")) }
        #expect(try copies(limit: 1).makeDaily(of: root, now: day(1))?.hasShrunk == true)
        #expect(copies().all().count == 2)
        // Nor is an empty vault, or one that isn't there, a copy.
        for n in 5..<10 { try FileManager.default.removeItem(at: root.appendingPathComponent("\(n).md")) }
        #expect(throws: (any Error).self) { try copies(limit: 1).makeDaily(of: root, now: day(2)) }
        try FileManager.default.removeItem(at: root)
        #expect(throws: (any Error).self) { try copies(limit: 1).makeDaily(of: root, now: day(2)) }
        #expect(copies().all().count == 2)
        #expect(!FileManager.default.fileExists(atPath: copies().folder.appendingPathComponent("Partial").path))
    }
}
