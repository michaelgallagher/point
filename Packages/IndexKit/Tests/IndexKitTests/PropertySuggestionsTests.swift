import Foundation
import Testing
import VaultKit
@testable import IndexKit

struct PropertySuggestionsTests {
    private let offers = PropertySuggestions(offers: [
        .init(property: "people", name: "Ines Vale", value: "Ines Vale"),
        .init(property: "tags", name: "signs", value: "signs"),
        .init(property: "tags", name: "front-desk", value: "front-desk"),
    ])
    private func remaining(_ text: String) -> [String] { offers.remaining(in: Frontmatter.parse(text)).map(\.name) }

    @Test func takingOneLeavesTheOthers() {
        #expect(offers.remaining(in: nil).map(\.name) == ["Ines Vale", "signs", "front-desk"])
        #expect(remaining("---\ntags:\n  - Signs\n---\n") == ["Ines Vale", "front-desk"])
        #expect(remaining("---\npeople:\n  - \"[[Ines Vale]]\"\n---\n") == ["signs", "front-desk"])
        // One of the note's own says its tags have been thought about.
        #expect(remaining("---\ntags:\n  - budget\n---\n") == ["Ines Vale"])
        // A property with nothing in it is none.
        #expect(remaining("---\ntags:\npeople: []\n---\n") == ["Ines Vale", "signs", "front-desk"])
    }

    @Test func addingKeepsWhatsThere() {
        func adding(_ value: String, to property: String, in text: String) -> String {
            let edit = PropertySuggestions.edit(adding: value, to: property, in: text)
            return (text as NSString).replacingCharacters(in: edit.0, with: edit.1)
        }
        let one = adding("signs", to: "tags", in: "---\ntype: Meeting\nodd:   spacing\n---\nText\n")
        #expect(one == "---\ntype: Meeting\nodd:   spacing\ntags:\n  - signs\n---\nText\n")
        // Straight after, the first isn't lost.
        #expect(adding("front-desk", to: "tags", in: one) == "---\ntype: Meeting\nodd:   spacing\ntags:\n  - signs\n  - front-desk\n---\nText\n")
        // By the note's own spelling of the property, rather than a second one.
        #expect(adding("signs", to: "tags", in: "---\nTags:\n---\n") == "---\nTags:\n  - signs\n---\n")
        // Written on one line, each is kept.
        #expect(adding("signs", to: "tags", in: "---\ntags: budget front-desk\n---\n") == "---\ntags:\n  - budget\n  - front-desk\n  - signs\n---\n")
        #expect(Frontmatter.parse(adding("[[Ines Vale]]", to: "people", in: "Text\n"))?.properties.first?.values == ["[[Ines Vale]]"])
    }

    @Test func workedOutForANote() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        func write(_ name: String, _ text: String) throws { try text.write(to: folder.appendingPathComponent(name + ".md"), atomically: true, encoding: .utf8) }
        for n in 1...4 {
            try write("Walk-round \(n)", "---\ntype: Meeting\ntags:\n  - signs\npeople:\n  - \"[[Ines Vale]]\"\n---\nDoor signs, arrows and the printer, visit \(n)")
            try write("Day \(n)", "---\ntype: Daily note\n---\nDoor signs, arrows and the printer")
        }
        for title in ["Signs", "Signs, with Ines Vale"] { try write(title, "") }
        let index = try SearchIndex(url: nil), notes = try VaultScanner.scan(folder)
        _ = try await index.update(notes: notes)
        func found(_ title: String, _ text: String, turnedDown: Set<String> = [], keeping: PropertySuggestions = .init()) async throws -> [String] {
            let note = try #require(notes.first(where: { $0.title == title }))
            return try await PropertySuggestions.gather(for: text, of: note, typeProperty: "type", people: [("Ines Vale", [])],
                                                        turnedDown: turnedDown, keeping: keeping, in: index).offers.map(\.id)
        }
        let body = "Arrows for the door signs, from the printer"
        #expect(try await found("Signs, with Ines Vale", "---\ntype: Meeting\n---\n" + body) == ["people: ines vale", "tags: signs"])
        // Not for a type that doesn't have them, nor one turned down.
        #expect(try await found("Signs, with Ines Vale", "---\ntype: Daily note\n---\n" + body).isEmpty)
        #expect(try await found("Signs, with Ines Vale", "---\ntype: Meeting\n---\n" + body, turnedDown: ["tags: signs"]) == ["people: ines vale"])
        // Worked out again once one's been taken, the others stay.
        #expect(try await found("Signs", "---\ntype: Meeting\ntags:\n  - signs\n---\n" + body, keeping: offers) == ["tags: signs", "tags: front-desk"])
        #expect(try await found("Signs", "---\ntype: Meeting\ntags:\n  - budget\n---\n" + body).isEmpty)
    }
}
