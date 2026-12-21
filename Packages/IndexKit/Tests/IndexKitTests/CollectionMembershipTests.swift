import Foundation
import Testing
@testable import IndexKit
@testable import VaultKit

struct CollectionMembershipTests {
    let housing = ListDefinition(conditions: [ListCondition("topics", .is, "Housing")])
    let collection = "---\nlist-where:\n  - topics is Housing\n---\n"
    func isList(_ key: String) -> Bool { key.lowercased() == "topics" }

    func adding(_ text: String, to list: ListDefinition? = nil, id: String = "Notes/Rent.md", collection: String? = nil) -> CollectionMembership.Change? {
        CollectionMembership.adding(id, link: "Rent", noteText: text, to: list ?? housing,
                                    collectionText: collection ?? self.collection, isListProperty: isList)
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
        let picked = adding("---\ntype: Post\n---\n", to: meetings, collection: "---\nlist-where: [type is Meeting]\n---\n")
        #expect(picked == .collection("---\nlist-where: [type is Meeting]\nlist-notes:\n  - \"[[Rent]]\"\n---\n"))
        // A note isn't moved to the list's folder: picked.
        let inFolder = ListDefinition(folders: ["Housing"])
        guard case .collection = adding("Text", to: inFolder) else { Issue.record("expected a pick"); return }
        // Nor given words it doesn't have.
        let words = ListDefinition(conditions: [ListCondition("", .hasWords, "rent")])
        guard case .collection = adding("Text", to: words) else { Issue.record("expected a pick"); return }
    }

    @Test func addingMeetsEveryConditionOrNone() {
        // All: both set.
        let both = ListDefinition(conditions: [ListCondition("topics", .is, "Housing"), ListCondition("status", .is, "Open")])
        #expect(adding("Text", to: both) == .note("---\ntopics:\n  - Housing\nstatus: Open\n---\nText"))
        // All, one of which can't be set: nothing written to the note, picked instead.
        let blocked = ListDefinition(conditions: [ListCondition("topics", .is, "Housing"), ListCondition("type", .is, "Meeting")])
        guard case .collection = adding("---\ntype: Post\n---\n", to: blocked) else { Issue.record("expected a pick"); return }
        // Any: the first that can be set.
        let any = ListDefinition(conditions: [ListCondition("type", .is, "Meeting"), ListCondition("topics", .is, "Housing")], matchesAny: true)
        #expect(adding("---\ntype: Post\n---\n", to: any) == .note("---\ntype: Post\ntopics:\n  - Housing\n---\n"))
        // A tag.
        let tagged = ListDefinition(tags: ["housing"])
        #expect(adding("Text", to: tagged) == .note("---\ntags:\n  - housing\n---\nText"))
    }

    @Test func handPickedCollectionsTakeALink() {
        let now = ListDefinition(notes: ["[[Week]]"])
        let text = "---\nlist-notes:\n  - \"[[Week]]\"\n---\nWhat I'm on.\n"
        #expect(adding("Text", to: now, collection: text) == .collection("---\nlist-notes:\n  - \"[[Week]]\"\n  - \"[[Rent]]\"\n---\nWhat I'm on.\n"))
        // Picked already: nothing to do.
        #expect(adding("Text", to: ListDefinition(notes: ["[[Notes/Rent]]"]), collection: text) == nil)
        #expect(CollectionMembership.isPicked("Notes/Rent.md", in: ListDefinition(notes: ["[[rent|the rent]]"])))
        #expect(!CollectionMembership.isPicked("Notes/Rent.md", in: ListDefinition(notes: ["[[Other/Rent]]", "[[Current]]"])))
    }

    @Test func reordersByMovingOneLink() {
        let text = "---\nlist-notes:\n  - \"[[Now]]\"\n  - \"[[Work]]\"\n  - \"[[Gone]]\"\n  - \"[[2026-blog|Blog]]\"\n---\nThe collections.\n"
        // Blog before Work; the link that names no note (Gone) stays where it was.
        #expect(CollectionMembership.moving("Collections/2026-blog.md", before: "Collections/Work.md", in: text)
                == "---\nlist-notes:\n  - \"[[Now]]\"\n  - \"[[2026-blog|Blog]]\"\n  - \"[[Work]]\"\n  - \"[[Gone]]\"\n---\nThe collections.\n")
        // To the end.
        #expect(CollectionMembership.moving("Collections/Now.md", before: nil, in: text)
                == "---\nlist-notes:\n  - \"[[Work]]\"\n  - \"[[Gone]]\"\n  - \"[[2026-blog|Blog]]\"\n  - \"[[Now]]\"\n---\nThe collections.\n")
        // Where it is already, or not there at all: nothing.
        #expect(CollectionMembership.moving("Collections/Now.md", before: "Collections/Work.md", in: text) == nil)
        #expect(CollectionMembership.moving("Collections/Other.md", before: nil, in: text) == nil)
    }

    @Test func takingOut() {
        // Picked: the link goes, the rest stays, and an empty list-notes keeps it a list.
        let now = ListDefinition(notes: ["[[Week]]", "[[Rent]]"])
        let text = "---\nlist-notes:\n  - \"[[Week]]\"\n  - \"[[Rent]]\"\n---\n"
        #expect(CollectionMembership.removing("Notes/Rent.md", noteText: "", from: now, collectionText: text)
                == .collection("---\nlist-notes:\n  - \"[[Week]]\"\n---\n"))
        let only = "---\nlist-notes:\n  - \"[[Rent]]\"\n---\n"
        guard case .collection(let emptied) = CollectionMembership.removing("Notes/Rent.md", noteText: "", from: ListDefinition(notes: ["[[Rent]]"]), collectionText: only) else {
            Issue.record("expected the link taken out"); return
        }
        #expect(ListDefinition(frontmatter: Frontmatter.parse(emptied)) != nil)
        // By a list property: the value goes, and the property if nothing's left.
        #expect(CollectionMembership.removing("Notes/Rent.md", noteText: "---\ntopics:\n  - Money\n  - Housing\n---\n", from: housing, collectionText: collection)
                == .note("---\ntopics:\n  - Money\n---\n"))
        #expect(CollectionMembership.removing("Notes/Rent.md", noteText: "---\ntopics: [Housing]\nstatus: Open\n---\nText", from: housing, collectionText: collection)
                == .note("---\nstatus: Open\n---\nText"))
        // By a single value: not removed.
        let meetings = ListDefinition(conditions: [ListCondition("type", .is, "Meeting")])
        #expect(CollectionMembership.removing("Notes/Rent.md", noteText: "---\ntype: Meeting\n---\n", from: meetings, collectionText: collection) == nil)
        // By a tag in the text: not removed.
        #expect(CollectionMembership.removing("Notes/Rent.md", noteText: "Rent #housing", from: ListDefinition(tags: ["housing"]), collectionText: collection) == nil)
        // Picked and in by its query too: taking the link out isn't enough.
        let both = ListDefinition(conditions: [ListCondition("topics", .is, "Housing")], notes: ["[[Rent]]"])
        #expect(CollectionMembership.removing("Notes/Rent.md", noteText: "---\ntopics: [Housing]\n---\n", from: both, collectionText: collection) == nil)
    }
}
