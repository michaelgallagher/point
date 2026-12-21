import Foundation
import Testing
@testable import IndexKit
@testable import VaultKit

struct CollectionMembershipTests {
    let housing = ListDefinition(conditions: [ListCondition("topics", .is, "Housing")])
    func isList(_ key: String) -> Bool { key.lowercased() == "topics" }

    func adding(_ text: String, to list: ListDefinition? = nil, id: String = "Notes/Rent.md") -> CollectionMembership.Change? {
        CollectionMembership.adding(id, noteText: text, to: list ?? housing, isListProperty: isList)
    }

    @Test func addingSetsTheProperty() {
        // Added to a list property, as the note writes it.
        #expect(adding("---\ntopics:\n  - Money\n---\nText") == .note("---\ntopics:\n  - Money\n  - Housing\n---\nText"))
        // Set where the note has none: a list, as the vault types it.
        #expect(adding("Text") == .note("---\ntopics:\n  - Housing\n---\nText"))
        // In it already: written as it is (nothing changes).
        #expect(adding("---\ntopics: [Housing]\n---\n") == .note("---\ntopics: [Housing]\n---\n"))
    }

    @Test func addingNeverOverwritesOrMoves() {
        // A single value that's something else stays: picked instead.
        let meetings = ListDefinition(conditions: [ListCondition("type", .is, "Meeting")])
        #expect(adding("---\ntype: Post\n---\n", to: meetings) == .pick)
        // A note isn't moved to the list's folder: picked.
        let inFolder = ListDefinition(folders: ["Housing"])
        guard case .pick = adding("Text", to: inFolder) else { Issue.record("expected a pick"); return }
        // Nor given words it doesn't have.
        let words = ListDefinition(conditions: [ListCondition("", .hasWords, "rent")])
        guard case .pick = adding("Text", to: words) else { Issue.record("expected a pick"); return }
    }

    @Test func addingMeetsEveryConditionOrNone() {
        // All: both set.
        let both = ListDefinition(conditions: [ListCondition("topics", .is, "Housing"), ListCondition("status", .is, "Open")])
        #expect(adding("Text", to: both) == .note("---\ntopics:\n  - Housing\nstatus: Open\n---\nText"))
        // All, one of which can't be set: nothing written to the note, picked instead.
        let blocked = ListDefinition(conditions: [ListCondition("topics", .is, "Housing"), ListCondition("type", .is, "Meeting")])
        guard case .pick = adding("---\ntype: Post\n---\n", to: blocked) else { Issue.record("expected a pick"); return }
        // Any: the first that can be set.
        let any = ListDefinition(conditions: [ListCondition("type", .is, "Meeting"), ListCondition("topics", .is, "Housing")], matchesAny: true)
        #expect(adding("---\ntype: Post\n---\n", to: any) == .note("---\ntype: Post\ntopics:\n  - Housing\n---\n"))
        // A tag.
        let tagged = ListDefinition(tags: ["housing"])
        #expect(adding("Text", to: tagged) == .note("---\ntags:\n  - housing\n---\nText"))
    }

    @Test func handPickedCollectionsArePicked() {
        #expect(adding("Text", to: ListDefinition(notes: ["Week.md"])) == .pick)
        // Picked already: nothing to do.
        #expect(adding("Text", to: ListDefinition(notes: ["Notes/Rent.md"])) == nil)
        #expect(CollectionMembership.isPicked("Notes/Rent.md", in: ListDefinition(notes: ["[[rent|the rent]]"])))
        #expect(CollectionMembership.isPicked("Rent.md", in: ListDefinition(notes: ["Rent.md"])))
        #expect(!CollectionMembership.isPicked("Notes/Rent.md", in: ListDefinition(notes: ["[[Other/Rent]]", "[[Current]]"])))
    }

    @Test func takingOut() {
        // Picked: unpicked.
        #expect(CollectionMembership.removing("Notes/Rent.md", noteText: "", from: ListDefinition(notes: ["Week.md", "Notes/Rent.md"])) == .unpick)
        // By a list property: the value goes, and the property if nothing's left.
        #expect(CollectionMembership.removing("Notes/Rent.md", noteText: "---\ntopics:\n  - Money\n  - Housing\n---\n", from: housing)
                == .note("---\ntopics:\n  - Money\n---\n"))
        #expect(CollectionMembership.removing("Notes/Rent.md", noteText: "---\ntopics: [Housing]\nstatus: Open\n---\nText", from: housing)
                == .note("---\nstatus: Open\n---\nText"))
        // By a single value: not removed.
        let meetings = ListDefinition(conditions: [ListCondition("type", .is, "Meeting")])
        #expect(CollectionMembership.removing("Notes/Rent.md", noteText: "---\ntype: Meeting\n---\n", from: meetings) == nil)
        // By a tag in the text: not removed.
        #expect(CollectionMembership.removing("Notes/Rent.md", noteText: "Rent #housing", from: ListDefinition(tags: ["housing"])) == nil)
        // Picked and in by its query too: taking the link out isn't enough.
        let both = ListDefinition(conditions: [ListCondition("topics", .is, "Housing")], notes: ["[[Rent]]"])
        #expect(CollectionMembership.removing("Notes/Rent.md", noteText: "---\ntopics: [Housing]\n---\n", from: both) == nil)
    }
}

struct VaultCollectionsTests {
    @Test func readsAndWritesAsTheFileHasIt() throws {
        let json = """
        { "collections": [
          { "id": "work1", "name": "Work", "icon": "briefcase", "where": ["topics is [[Work]]"], "sort": ["date created descending"], "group": "people", "recent": "6 months" },
          { "id": "now1", "name": "Now", "notes": ["Week plan.md", "Rent.md"] }
        ] }
        """
        let read = try VaultCollections(json: Data(json.utf8))
        let work = try #require(read.collection("work1"))
        #expect(work.list.conditions == [ListCondition("topics", .is, "[[Work]]")])
        #expect(work.list.sort == [NoteQuery.Sort(.created, descending: true)])
        #expect(work.list.group == "people" && work.list.recent == .days(180))
        #expect(read.collection("now1")?.list.notes == ["Week plan.md", "Rent.md"])
        #expect(read.collection("now1")?.list.hasQuery == false)
        // Written and read again: the same.
        #expect(try VaultCollections(json: read.json()) == read)
        // A list set on it is kept as its properties are written.
        var made = VaultCollections.Collection(id: "x", name: "Books", list: ListDefinition(conditions: [ListCondition("format", .is, "Book")], notes: ["Dune.md"]))
        #expect(made.where == ["format is Book"] && made.notes == ["Dune.md"])
        made.list.notes = []
        #expect(made.notes == nil)
    }

    @Test func reordersPicksAndFollowsRenames() {
        var vault = VaultCollections([.init(id: "a", name: "A"), .init(id: "b", name: "B"), .init(id: "c", name: "C")])
        let changed1 = vault.move("c", before: "a")
        #expect(changed1)
        #expect(vault.collections.map(\.id) == ["c", "a", "b"])
        let changed2 = vault.move("c", before: nil)
        #expect(changed2)
        #expect(vault.collections.map(\.id) == ["a", "b", "c"])
        let changed3 = vault.move("b", before: "c")
        #expect(!changed3)
        let changed4 = vault.pick("Rent.md", in: "a")
        #expect(changed4)
        let changed5 = vault.pick("Rent.md", in: "a")
        #expect(!changed5)
        let changed6 = vault.pick("Week.md", in: "a")
        #expect(changed6)
        let changed7 = vault.renaming("Rent.md", to: "Housing costs.md")
        #expect(changed7)
        #expect(vault.collection("a")?.notes == ["Housing costs.md", "Week.md"])
        let changed8 = vault.unpick("Housing costs.md", in: "a")
        #expect(changed8)
        let changed9 = vault.unpick("Week.md", in: "a")
        #expect(changed9)
        #expect(vault.collection("a")?.notes == nil)
        let changed10 = vault.unpick("Week.md", in: "a")
        #expect(!changed10)
    }
}
