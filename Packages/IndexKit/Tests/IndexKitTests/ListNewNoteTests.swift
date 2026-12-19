import Foundation
import Testing
import VaultKit
@testable import IndexKit

/// New notes made from a list, to be in it.
struct ListNewNoteTests {
    private let kinds = NoteKinds(kinds: [
        .init(name: "Media", folder: "Clippings", templates: ["Media template", "Book template"]),
        .init(name: "Meeting", templates: ["Meeting template"]),
    ])

    private func list(_ yaml: String) throws -> ListDefinition {
        try #require(ListDefinition(frontmatter: Frontmatter.parse("---\n" + yaml + "\n---\n")))
    }

    private let mediaTemplate = "---\ntype: Media\ntitle:\nformat: Article\nread:\n---\n"
    private let bookTemplate = "---\ntype: Media\ntitle:\nauthor:\nformat: Book\nread:\n---\n"

    private var reading: ListDefinition {
        get throws {
            try list("list-from: Library\nlist-where:\n  - type is Media\n  - format is Book\n  - read is not set")
        }
    }

    @Test func takesItsFolderKindAndValuesFromTheList() throws {
        let new = ListNewNote(list: try reading, kinds: kinds)
        #expect(new.folder == "Library") // The list's folder, not the kind's.
        #expect(new.kind?.name == "Media")
        #expect(new.values == [.init(key: "format", value: "Book")])
        #expect(new.buttonTitle == "New book")
    }

    @Test func picksTheTemplateThatFitsTheList() throws {
        let new = ListNewNote(list: try reading, kinds: kinds)
        #expect(new.bestTemplate(among: [mediaTemplate, bookTemplate]) == 1)
        #expect(new.bestTemplate(among: [mediaTemplate]) == 0)
        #expect(new.bestTemplate(among: []) == nil)
    }

    @Test func aNoteFromItsTemplateIsInTheList() throws {
        let list = try reading
        let new = ListNewNote(list: list, kinds: kinds)
        let text = new.text(from: bookTemplate, kinds: kinds)
        #expect(text == bookTemplate)
        #expect(ListNewNote.unmet(list, text: text, folder: new.folder).isEmpty)
        // From the other template, its format is set to the list's.
        let fromMedia = new.text(from: mediaTemplate, kinds: kinds)
        #expect(fromMedia == "---\ntype: Media\ntitle:\nformat: Book\nread:\n---\n")
        #expect(ListNewNote.unmet(list, text: fromMedia, folder: new.folder).isEmpty)
    }

    @Test func withoutATemplateItsGivenItsKindAndValues() throws {
        let list = try reading
        let new = ListNewNote(list: list, kinds: kinds)
        let text = new.text(kinds: kinds)
        #expect(text == "---\ntype: Media\nformat: Book\n---\n")
        #expect(ListNewNote.unmet(list, text: text, folder: new.folder).isEmpty)
    }

    @Test func saysWhatItDoesntMeetYet() throws {
        let list = try list("list-from: Library\nlist-where:\n  - format is not Book\n  - read between 2026-01-01 and 2026-12-31")
        let new = ListNewNote(list: list, kinds: kinds)
        #expect(new.values.isEmpty)
        #expect(new.kind == nil)
        #expect(new.buttonTitle == "New note")
        let unmet = ListNewNote.unmet(list, text: new.text(from: mediaTemplate, kinds: kinds), folder: new.folder)
        #expect(unmet.map(\.written) == ["read between 2026-01-01 and 2026-12-31"])
        // A template that sets the format the list leaves out.
        #expect(ListNewNote.unmet(list, text: bookTemplate, folder: new.folder).map(\.written)
                == ["format is not Book", "read between 2026-01-01 and 2026-12-31"])
    }

    @Test func tagsFoldersAndUnknownKindsAreSetToo() throws {
        let list = try list("list-tags: reading\nlist-where:\n  - folder is Projects/Point\n  - type is Recipe\n  - topics is [[Design]]")
        let new = ListNewNote(list: list, kinds: kinds)
        #expect(new.folder == "Projects/Point")
        #expect(new.kind == nil)
        #expect(new.values == [.init(key: "type", value: "Recipe"), .init(key: "topics", value: "[[Design]]")])
        #expect(new.tags == ["reading"])
        let text = new.text(kinds: kinds)
        #expect(ListNewNote.unmet(list, text: text, folder: new.folder).isEmpty)
        #expect(!ListNewNote.unmet(list, text: text, folder: "Elsewhere").isEmpty)
    }

    @Test func aListOfAnyTakesOnlyItsFirst() throws {
        let list = try list("list-match: any\nlist-where:\n  - type is Meeting\n  - format is Book")
        let new = ListNewNote(list: list, kinds: kinds)
        #expect(new.kind?.name == "Meeting")
        #expect(new.values.isEmpty)
        #expect(new.buttonTitle == "New meeting")
        #expect(ListNewNote.unmet(list, text: new.text(kinds: kinds), folder: new.folder).isEmpty)
    }

    @Test func namesKeepAcronyms() {
        #expect(ListNewNote.lowercasedName("Book") == "book")
        #expect(ListNewNote.lowercasedName("[[Podcast]]") == "podcast")
        #expect(ListNewNote.lowercasedName("UCD review") == "UCD review")
    }
}
