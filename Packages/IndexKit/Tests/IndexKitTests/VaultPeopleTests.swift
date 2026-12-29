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
        #expect(PeopleIndex(found).lettered(by: .name).letters == ["A", "E", "J", "S", "Z"])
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

    @Test func theOrderNotesComeInChangesNothing() {
        let notes = [note("A.md"), note("B.md"), note("C.md")], values = ["A.md": ["people": ["Sam Lee"]], "B.md": ["people": ["[[Sam Lee]]"]], "C.md": ["author": ["Sam Lee"]]]
        #expect(VaultPeople(notes: notes, values: values, typeProperty: "type") == VaultPeople(notes: notes.reversed(), values: values, typeProperty: "type"))
    }

    @Test func aTemplateIsNoMeeting() {
        let people = VaultPeople(notes: [note("Templates/Meeting.md"), note("Meeting.md")],
                                 values: ["Templates/Meeting.md": ["people": ["[[Sam Lee]]"]], "Meeting.md": ["people": ["[[Sam Lee]]"]]], typeProperty: "type", templatesFolder: "Templates")
        #expect(people.person(named: "Sam Lee")?.with == ["Meeting.md"])
        #expect(people.person(named: "Sam Lee")?.count == 1)
    }

    @Test func aVaultCanCallItsPeopleSomethingElse() {
        let people = VaultPeople(notes: [note("Sam.md")], values: ["Sam.md": ["kind": ["People"]]], typeProperty: "kind", personType: "People")
        #expect(people.person(named: "Sam")?.hasOwnNote == true)
    }

    @Test func whoIsMetAndWhoIsNoOne() throws {
        let people = VaultPeople(notes: [note("M.md"), note("S.md"), note("DESIGN Jo.md")], values: [
            "M.md": ["people": ["Sam Lee"]], "S.md": ["author": ["Housing Institute", "Ann Cole"]], "DESIGN Jo.md": ["type": ["Person"]],
        ], typeProperty: "type")
        #expect(people.people.filter(\.isMet).map(\.name) == ["DESIGN Jo", "Sam Lee"])
        // (One with a note that says so is a person, whatever they're called.)
        #expect(people.people.filter { !$0.isSomeone }.map(\.name) == ["Housing Institute"])
        let index = PeopleIndex(people)
        #expect(index.people == ["Ann Cole", "DESIGN Jo", "Sam Lee"] && index.others(by: .name) == ["Housing Institute"])
    }

    @Test func aNoteJustMadeIsTheirs() {
        var people = found
        people.made("People/Zoë Ray.md", for: "zoë ray")
        #expect(people.person(named: "Zoë Ray")?.note == "People/Zoë Ray.md")
        #expect(people.person(named: "Zoë Ray")?.with == ["Meeting.md"])
        people.made("People/Bo.md", for: "Bo")
        #expect(people.people.map(\.name) == ["Ann Cole", "Bo", "Élan Voss", "Jo Park", "Sam Lee", "Zoë Ray"])
        #expect(people.person(named: "Sam")?.name == "Sam Lee")
    }

    @Test func whoIsSuggested() {
        let people = VaultPeople(notes: ["1", "2", "3", "4"].map { note($0 + ".md") } + [note("Sam Lee.md")], values: [
            "1.md": ["people": ["[[Sam Lee]]", "Sal Park"]], "2.md": ["people": ["[[Sam Lee]]"], "author": ["Salford Council"]],
            "3.md": ["author": ["Sal Voss"]], "4.md": ["author": ["Sal Voss"]], "Sam Lee.md": ["type": ["Person"], "aliases": ["Mo"]],
        ], typeProperty: "type")
        func named(_ typed: String, _ field: VaultPeople.Field, _ excluding: [String] = []) -> [String] { people.suggestions(for: typed, in: field, excluding: excluding).map(\.name) }
        #expect(named("sa", .people) == ["Sam Lee", "Sal Park", "Sal Voss"])
        #expect(named("sa", .author) == ["Sal Voss", "Salford Council", "Sam Lee", "Sal Park"])
        #expect(named("", .text) == ["Sal Voss", "Sam Lee", "Sal Park"])
        #expect(named("@par", .text) == ["Sal Park"])
        // Another name finds them; given by it already, they're not offered again.
        #expect(named("mo", .people) == ["Sam Lee"])
        #expect(named("sa", .people, ["[[Mo]]"]) == ["Sal Park", "Sal Voss"])
        #expect(people.suggestions(for: "s", in: .author, limit: 1).count == 1)
    }

    @Test func namesAreWrittenAsThePropertyHasThem() {
        let plain = [(value: "Sal Voss", count: 3), (value: "[[Sam Lee]]", count: 1)]
        #expect(VaultPeople.written("Sam Lee", link: "Sam Lee", in: .author, values: plain) == "[[Sam Lee]]")
        #expect(VaultPeople.written("Jo Park", link: "Jo Park", in: .author, values: plain) == "Jo Park")
        #expect(VaultPeople.written("Jo Park", link: "jo-park|Jo Park", in: .people, values: plain) == "[[jo-park|Jo Park]]")
        #expect(VaultPeople.written("Jo Park", link: "Jo Park", in: .author, values: []) == "[[Jo Park]]")
    }
}
