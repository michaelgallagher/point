import Foundation
import Testing
import VaultKit
@testable import IndexKit

struct VaultPeopleTests {
    private func note(_ id: String, title: String? = nil, day: Double = 0) -> Note {
        let name = ((id as NSString).lastPathComponent as NSString).deletingPathExtension
        return Note(id: id, url: URL(fileURLWithPath: "/" + id), title: title ?? name, modified: .distantPast, created: Date(timeIntervalSince1970: day * 86400), isDownloaded: true)
    }

    private var found: VaultPeople {
        let notes = [note("People/Sam Lee.md"), note("People/ann-cole.md", title: "Ann Cole"), note("Jo Park.md"), note("Templates/Person.md"), note("Lisbon.md"),
                     note("Meeting.md", day: 3), note("Older.md", day: 1), note("Essay.md", day: 9)]
        return VaultPeople(notes: notes, values: [
            "People/Sam Lee.md": ["type": ["Person"], "aliases": ["Sam", "Lisbon"], "people": ["[[Sam Lee]]"]],
            "People/ann-cole.md": ["type": ["[[Person]]"]],
            "Templates/Person.md": ["type": ["Person"]],
            "Meeting.md": ["type": ["Meeting"], "people": ["[[Sam]]", "[[sam lee|S]]", "[[Jo Park]]", "Zoë Ray"]],
            "Older.md": ["people": ["[[ann-cole]]", "[[Sam Lee]]"], "author": ["Sam Lee"]],
            "Essay.md": ["authors": ["Élan Voss", "[[Jo Park]]"]],
        ], typeProperty: "Type", templatesFolder: "Templates")
    }

    @Test func everyoneOnceByName() {
        #expect(found.people.map(\.name) == ["Ann Cole", "Élan Voss", "Jo Park", "Sam Lee", "Zoë Ray"])
        #expect(found.byLetter.map(\.letter) == ["A", "E", "J", "S", "Z"])
    }

    @Test func whichNotesAreWhose() throws {
        // Linked by another name, or twice in one note, it's still them, once; not from their own note.
        let sam = try #require(found.person(named: "sam"))
        #expect(sam.name == "Sam Lee" && sam.note == "People/Sam Lee.md")
        #expect(sam.with == ["Meeting.md", "Older.md"] && sam.by == [])
        // A note's own name isn't someone's other name.
        #expect(found.person(named: "Lisbon") == nil)
        // A note that doesn't say what it is, that others name as a person.
        let jo = try #require(found.person(named: "Jo Park"))
        #expect(jo.note == "Jo Park.md" && jo.with == ["Meeting.md"] && jo.by == ["Essay.md"])
        #expect(found.person(named: "ann-cole")?.with == ["Older.md"])
        #expect(found.person(named: "Zoë Ray")?.note == nil)
    }

    @Test func latelyIsByTheNewestNoteWithThem() {
        #expect(found.lately(3).map(\.name) == ["Jo Park", "Sam Lee", "Zoë Ray"])
        #expect(found.lately(9).count == 4)
    }
}
