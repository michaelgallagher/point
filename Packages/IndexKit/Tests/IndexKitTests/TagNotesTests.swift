import Foundation
import Testing
import VaultKit
@testable import IndexKit

struct TagNotesTests {
    private func note(_ id: String) -> Note {
        Note(id: id, url: URL(fileURLWithPath: "/" + id), title: ((id as NSString).lastPathComponent as NSString).deletingPathExtension,
             modified: .distantPast, created: .distantPast, isDownloaded: true)
    }

    @Test func whereEachNoteGoes() {
        let tree = TopicTree(topics: ["design": .init(), "service-design": .init(partOf: "design", aliases: ["SD"])])
        let notes = ["Own.md", "Nested.md", "Slashed.md", "Mentions.md", "Mentions nested.md", "Other.md", "Design.md"].map(note)
        let byID = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0) })
        let properties = ["Own.md": ["Design"], "Nested.md": ["service-design", "food"], "Slashed.md": ["design/tools"], "Other.md": ["food"], "Design.md": ["design"]]
        let all = properties.merging(["Mentions.md": ["design"], "Mentions nested.md": ["service-design"], "Own.md": ["Design", "design"]]) { $1 }
        let found = TagNotes(tag: "design", tree: tree, named: [byID["Design.md"]!], inProperties: properties, all: all) { byID[$0] }
        #expect(Set(found.about.map(\.id)) == ["Own.md", "Nested.md", "Slashed.md"])
        #expect(found.nested == ["Nested.md": "service-design", "Slashed.md": "design/tools"])
        #expect(found.mentioning.map(\.id) == ["Mentions.md"])
        #expect(found.named.map(\.id) == ["Design.md"])
    }

    @Test func notesWithItsName() {
        let tree = TopicTree(topics: ["service-design": .init(aliases: ["SD", "Q&A"])])
        let titles = TagNotes.titles(of: ["Deep/Service design.md", "SD.md", "Templates/SD.md", "Work/Q&A.md", "Other.md"].map(note))
        let found = TagNotes.named(as: "service-design", tree: tree, among: titles, templatesFolder: "Templates") { $0.hasPrefix("Deep/") }
        #expect(found == ["Deep/Service design.md", "SD.md", "Work/Q&A.md"])
    }
}
