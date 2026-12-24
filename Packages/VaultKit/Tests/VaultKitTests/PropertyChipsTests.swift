import Foundation
import Testing
@testable import VaultKit

struct PropertyChipsTests {
    let order = ["type", "date", "tags", "people"]

    private func chips(_ yaml: String, title: String = "Planning", order: [String]? = nil, prompts: [String] = ["date", "tags", "people"], asks: [String] = []) throws -> PropertyChips {
        PropertyChips(try #require(Frontmatter.parse("---\n\(yaml)\n---\nText")), title: title, order: order ?? self.order, prompts: prompts, asks: asks)
    }

    @Test func followsTheNotesOwnOrderWithItsTagsApart() throws {
        let found = try chips("role: Chair\ntags: [housing]\npeople: [Sam Lee]\ntype: Meeting\ndate: 2026-12-18")
        #expect(found.facts.map(\.key) == ["role", "people", "date"])
        #expect(found.tags?.property?.values == ["housing"])
        #expect(found.chips.allSatisfy { !$0.isPrompt })
        #expect(found.rest.map(\.key) == ["type"])
        #expect(found.missing.isEmpty)
    }

    @Test func asksForWhatIsThereAndEmptyAndOffersTheRest() throws {
        let found = try chips("type: Meeting\ndate: 2026-12-18\ntags:")
        #expect(found.facts.map(\.key) == ["date"])
        #expect(found.tags?.isPrompt == true)
        #expect(found.missing == ["people"])
        let many = try chips("a:\nb:\nc:\nd:", order: ["a", "b", "c", "d"], prompts: ["a", "b", "c", "d"])
        #expect(many.facts.map(\.key) == ["a", "b", "c"] && many.rest.map(\.key) == ["d"])
        // A note that doesn't say what it is can be asked, though its type isn't in the line.
        #expect(try chips("created: 2026-12-01", asks: ["type"]).facts.map(\.id) == ["type"])
    }

    @Test func leavesRecordsTheTitleAndEmptyOnesToTheList() throws {
        let found = try chips("title: planning\ncreated: 2026-12-01\nupdated: 2026-12-02\nsocial:\nstatus: draft", order: [], prompts: [])
        #expect(found.chips.map(\.key) == ["status"])
        #expect(found.rest.count == 4)
        #expect(try chips("title: Another name", order: [], prompts: []).chips.map(\.key) == ["title"])
    }

    @Test func aDescriptionOrElseAShortVersionIsTheLineUnderTheTitle() throws {
        let both = try #require(Frontmatter.parse("---\ntl;dr: Short\ndescription: Long\n---\n"))
        #expect(PropertyChips.description(in: both)?.values == ["Long"])
        #expect(PropertyChips(both, title: "").facts.map(\.key) == ["tl;dr"])
        let one = try #require(Frontmatter.parse("---\ntl;dr: Short\n---\n"))
        #expect(PropertyChips.description(in: one)?.values == ["Short"])
        #expect(PropertyChips(one, title: "").facts.isEmpty)
    }

    @Test func keepsAChipsIdentityAsItsFilledIn() throws {
        let before = try chips("type: Meeting\npeople:"), after = try chips("type: Meeting\npeople: [Sam Lee]")
        #expect(before.chips.last?.id == after.chips.last?.id)
    }

    @Test func placesANewPropertyWhereTheTemplateHasIt() throws {
        let note = try #require(Frontmatter.parse("---\ntype: Meeting\nrole: Chair\npeople:\n---\n"))
        #expect(PropertyChips.place(for: "tags", in: note, order: order) == 1)
        #expect(PropertyChips.place(for: "place", in: note, order: order) == nil)
        let late = try #require(Frontmatter.parse("---\npeople:\n---\n"))
        #expect(PropertyChips.place(for: "date", in: late, order: order) == 0)
        let other = try #require(Frontmatter.parse("---\nrole: Chair\n---\n"))
        #expect(PropertyChips.place(for: "date", in: other, order: order) == nil)
    }
}

struct UpdatedStampTests {
    private let now = PropertyDate.parse("2026-12-22T10:30")!.date

    private func stamped(_ text: String, saved: String) -> String? {
        UpdatedStamp.edit(text, saved: saved, now: now).map { (text as NSString).replacingCharacters(in: $0.0, with: $0.1) }
    }

    @Test func bringsTheDateUpWhenTheTextChanges() {
        #expect(stamped("---\nupdated: 2026-12-01\ntype: Topic\n---\nNew", saved: "---\nupdated: 2026-12-01\ntype: Topic\n---\nOld")
                == "---\nupdated: 2026-12-22\ntype: Topic\n---\nNew")
        #expect(stamped("---\nupdated:\n---\nNew", saved: "---\nupdated:\n---\nOld") == "---\nupdated: 2026-12-22\n---\nNew")
        #expect(stamped("---\nupdated: 2026-12-22T09:00\n---\nNew", saved: "---\nupdated: 2026-12-22T09:00\n---\nOld")
                == "---\nupdated: 2026-12-22T10:30\n---\nNew")
    }

    @Test func leavesTheRestAlone() {
        // Only a property changed.
        #expect(stamped("---\nupdated: 2026-12-01\ntype: B\n---\nOld", saved: "---\nupdated: 2026-12-01\ntype: A\n---\nOld") == nil)
        // Already today's, or ahead of it.
        #expect(stamped("---\nupdated: 2026-12-22\n---\nNew", saved: "---\nupdated: 2026-12-22\n---\nOld") == nil)
        #expect(stamped("---\nupdated: 2027-01-02\n---\nNew", saved: "---\nupdated: 2027-01-02\n---\nOld") == nil)
        #expect(stamped("---\nupdated: 2026-12-22T10:27\n---\nNew", saved: "---\nupdated: 2026-12-22T10:27\n---\nOld") == nil)
        // Not a date, or no such property, or none at all.
        #expect(stamped("---\nupdated: YYYY-MM-DD\n---\nNew", saved: "---\nupdated: YYYY-MM-DD\n---\nOld") == nil)
        #expect(stamped("---\ntype: A\n---\nNew", saved: "---\ntype: A\n---\nOld") == nil)
        #expect(stamped("New", saved: "Old") == nil)
    }
}
