import AppKit
import Testing
@testable import EditorKit

/// What VoiceOver is given for a note on the iPhone: what shows, and no Markdown.
@MainActor
struct SpokenNoteTests {
    static func parts(_ note: String) -> [SpokenNote.Part] {
        let view = EditorTestSupport.makeEditor(note, height: 300)
        return SpokenNote.parts(of: view.textStorage!, tokens: view.tokens, bodyStart: view.bodyStart)
    }

    @Test(arguments: [
        ("some **bold** and *it* and ==high== and `code`", ["some bold and it and high and code"]),
        ("---\ntitle: x\n---\nBody\n\nMore", ["Body", "More"]),
        ("- one\n\t- two\n1. first\n2. second", ["one", "two", "1. first", "2. second"]),
        ("> quoted **words**\n> more", ["quoted words", "more"]),
        ("above\n\n---\n\nbelow", ["above", "below"]),
        ("see [[Ines Vale|Ines]] and [the site](https://example.com)", ["see Ines and the site"]),
        ("before\n```\none\n\ntwo\n```\nafter", ["before", "one\ntwo", "after"]),
        ("| Who | What |\n| --- | --- |\n| Ines | **Signs** |", ["Who, What", "Ines, Signs"]),
        ("> [!warning]\n> Wet paint", ["Warning", "Wet paint"]),
        ("> [!note] Opening **day**\n> Ten", ["Opening day", "Ten"]),
        ("", []), ("\n\n", []), ("- ", []),
    ])
    func saysOnlyWhatShows(note: String, expected: [String]) {
        #expect(Self.parts(note).map(\.text) == expected)
    }

    @Test func headingsSayTheirLevel() {
        #expect(Self.parts("# One\n### Three\ntext").map(\.kind) == [.heading(level: 1), .heading(level: 3), .text])
    }

    /// The place given is the character to change, in lists in lists and quotes too.
    @Test(arguments: ["- [ ] a [[Link]]", "text\n- [x] done", "- one\n\t- [ ] nested", "> - [X] quoted", "- [ ] "])
    func todosKnowTheirTick(note: String) throws {
        let part = try #require(Self.parts(note).last)
        guard case .task(let mark, let done) = part.kind else { Issue.record("not a to-do: \(part)"); return }
        let character = (note as NSString).substring(with: mark)
        #expect(done ? character.lowercased() == "x" : character == " ")
        #expect((note as NSString).character(at: mark.location - 1) == 91)
        #expect((note as NSString).character(at: mark.location + 1) == 93)
    }

    @Test func linksAreKept() {
        let parts = Self.parts("[[Ines Vale]]\nwith [[Tom Abara|Tom]], #signs and https://example.com")
        #expect(parts[0].isOnlyLink)
        #expect(!parts[1].isOnlyLink)
        #expect(parts[1].links.map(\.text) == ["Tom", "#signs", "https://example.com"])
    }

    /// Where editing starts: in the words, past any markers.
    @Test(arguments: [("## Heading", 3), ("- item", 2), ("- [ ] to do", 6), ("**bold**", 2), ("plain", 0)])
    func editingStartsInTheWords(note: String, start: Int) {
        #expect(Self.parts(note).first?.range.location == start)
    }

    @Test func textBeingWrittenHasNoMarkdown() {
        let view = EditorTestSupport.makeEditor("---\ntitle: x\n---\n# A **b**\n- c", height: 300)
        #expect(SpokenNote.visibleText(of: view.textStorage!, from: view.bodyStart) == "A b\nc")
    }

    /// Worked out when VoiceOver asks, which mustn't be felt in the longest notes.
    @Test func longNotesAreQuick() {
        let note = String(repeating: "## Part\nSome **bold** words about [[Ines Vale]] and #signs.\n- [ ] a to-do\n- one\n\n", count: 2_000)
        let view = EditorTestSupport.makeEditor(note, height: 300)
        let start = ContinuousClock.now
        let parts = SpokenNote.parts(of: view.textStorage!, tokens: view.tokens, bodyStart: view.bodyStart)
        let time = ContinuousClock.now - start
        #expect(parts.count == 8_000)
        print("8,000 parts in \(time)")
        #expect(time < .seconds(1))
    }
}
