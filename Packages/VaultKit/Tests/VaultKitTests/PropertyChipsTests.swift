import Foundation
import Testing
@testable import VaultKit

struct PropertyChipsTests {
    let order = ["type", "date", "tags", "people"]

    private func chips(_ yaml: String, title: String = "Planning", order: [String]? = nil, prompts: [String] = ["date", "tags", "people"], asks: [String] = []) throws -> PropertyChips {
        PropertyChips(try #require(Frontmatter.parse("---\n\(yaml)\n---\nText")), title: title, order: order ?? self.order, prompts: prompts, asks: asks)
    }

    @Test func saysWhatANoteIsThenFollowsItsOwnOrderWithItsTagsApart() throws {
        let found = try chips("role: Chair\ntags: [housing]\npeople: [Sam Lee]\ntype: Meeting\ndate: 2026-12-18")
        #expect(found.facts.map(\.key) == ["type", "role", "people", "date"])
        #expect(found.tags?.property?.values == ["housing"])
        #expect(found.chips.allSatisfy { !$0.isPrompt })
        #expect(found.rest.isEmpty)
        #expect(found.missing.isEmpty)
    }

    @Test func namesOneOrTwoEmptyOnesAndCountsMore() throws {
        let found = try chips("type: Meeting\ndate: 2026-12-18\ntags:")
        #expect(found.facts.map(\.key) == ["type", "date"])
        #expect(found.tags?.isPrompt == true && found.emptyCount == 0)
        #expect(found.missing == ["people"])
        // Whatever its type expects, or with no type at all.
        let any = try chips("social:\ncreated:\nstatus: draft", order: [], prompts: [])
        #expect(any.facts.map(\.key) == ["social", "created", "status"])
        #expect(any.facts.map(\.isPrompt) == [true, true, false])
        let many = try chips("a: 1\nb:\nc:\ntags:", order: [], prompts: [])
        #expect(many.facts.map(\.key) == ["a"] && many.tags == nil)
        #expect(many.emptyCount == 3 && many.firstEmpty == "b")
        // A note that doesn't say what it is can be asked.
        #expect(try chips("created: 2026-12-01", asks: ["type"]).facts.map(\.id) == ["type"])
    }

    @Test func leavesRecordsAndTheTitleToTheCard() throws {
        let found = try chips("title: planning\ncreated: 2026-12-01\nupdated: 2026-12-02\nstatus: draft", order: [], prompts: [])
        #expect(found.chips.map(\.key) == ["status"])
        #expect(found.rest.count == 3)
        #expect(try chips("title: Another name", order: [], prompts: []).chips.isEmpty)
    }

    @Test func saysANoteIsUnreadApartFromWhatsEmpty() throws {
        func reading(_ yaml: String) throws -> PropertyChips {
            PropertyChips(try #require(Frontmatter.parse("---\n\(yaml)\n---\n")), title: "", readKey: "read")
        }
        let empty = try reading("format: Book\nauthor:\ntags:\nread:")
        #expect(empty.unread?.key == "read" && empty.emptyCount == 0)
        #expect(empty.facts.map(\.key) == ["format", "author"])
        #expect(try reading("format: Book").unread?.property == nil)
        #expect(try reading("format: Book").unread != nil)
        let read = try reading("format: Book\nread: 2026-12-10")
        #expect(read.unread == nil && read.facts.map(\.key) == ["format", "read"])
    }

    @Test func theCardHasEveryPropertyFromWhatItIsToWhenItWasMade() throws {
        let note = try #require(Frontmatter.parse("---\ncreated: 2026-12-01\ntype: Media\ntitle: small repairs\ndescription: Short\nauthor:\nupdated:\naliases: [SR]\n---\n"))
        let card = PropertyChips.Card(note, title: "Small repairs")
        #expect(card.rows.map(\.key) == ["type", "created", "author", "updated", "aliases"])
        #expect(PropertyChips.Card(note, title: "Repairs").rows.map(\.key).prefix(3) == ["type", "created", "title"])
    }

    @Test func theCardHasDatesInTheOrderTheyHappen() throws {
        func rows(_ yaml: String) throws -> [String] {
            PropertyChips.Card(try #require(Frontmatter.parse("---\n\(yaml)\n---\n")), title: "").rows.map(\.key)
        }
        #expect(try rows("author: Ann\ncreated: 2026-12-01\nread: 2026-12-10\ntype: Media") == ["type", "author", "created", "read"])
        #expect(try rows("updated: 2026-12-12\nread: 2026-12-10\nauthor: Ann\ncreated: 2026-12-01") == ["created", "read", "author", "updated"])
    }

    @Test func aDateAddedGoesAmongTheOthersInTheOrderTheyHappen() throws {
        func adding(_ key: String, to yaml: String) throws -> [String] {
            let text = "---\n\(yaml)\n---\nText\n"
            let (range, new) = try #require(Frontmatter.parse(text)).edit(setting: key, to: ["2026-12-10"], isList: false)
            let after = (text as NSString).replacingCharacters(in: range, with: new)
            #expect(after.hasSuffix("\n---\nText\n"))
            return try #require(Frontmatter.parse(after)).properties.map(\.key)
        }
        #expect(try adding("read", to: "created: 2026-12-01\nupdated: 2026-12-02") == ["created", "read", "updated"])
        #expect(try adding("read", to: "created: 2026-12-01\nauthor: Ann") == ["created", "author", "read"])
        #expect(try adding("created", to: "author: Ann\nread:\ntags:\n  - a") == ["author", "created", "read", "tags"])
        #expect(try adding("status", to: "created: 2026-12-01\nupdated: 2026-12-02") == ["created", "updated", "status"])
        // Whatever the template's order.
        let note = try #require(Frontmatter.parse("---\ncreated: 2026-12-01\nupdated: 2026-12-02\n---\n"))
        #expect(PropertyChips.place(for: "read", in: note, order: ["created", "updated", "read"]) == 1)
        #expect(PropertyChips.place(for: "read", in: note, order: ["read", "created", "updated"]) == 1)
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

    @Test func givesTheWholeTextForAChangeNotTyped() {
        let saved = "---\ntype: Topic\nupdated: 2026-12-01\n---\nOld\n"
        #expect(UpdatedStamp.stamped(saved.replacingOccurrences(of: "Old", with: "==Old=="), saved: saved, now: now)
                == "---\ntype: Topic\nupdated: 2026-12-22\n---\n==Old==\n")
        let read = saved.replacingOccurrences(of: "Topic", with: "Media")
        #expect(UpdatedStamp.stamped(read, saved: saved, now: now) == read)
    }
}

struct PropertyFoldingTests {
    private let kinds = NoteKinds(kinds: [.init(name: "Media"), .init(name: "Meeting"), .init(name: "Recipe", properties: "open"), .init(name: "Post", properties: "folded")])
    private let templates = ["media": (1...8).map(String.init), "meeting": ["type", "date"], "post": (1...9).map(String.init)]

    @Test func startsOpenForTypesWithManyOrThatSaySo() {
        var folding = PropertyFolding()
        folding.setStarts(kinds, templates: templates)
        #expect(["media", "Meeting", "Recipe", "Post", "", "Other"].map(folding.isOpen) == [true, false, true, false, false, false])
    }

    @Test func remembersAChoiceUntilTheStartChanges() throws {
        var folding = PropertyFolding()
        folding.setStarts(kinds, templates: templates)
        folding.choose(false, for: "Media")
        folding.choose(true, for: "Meeting")
        folding = try JSONDecoder().decode(PropertyFolding.self, from: JSONEncoder().encode(folding))
        #expect(!folding.isOpen("media") && folding.isOpen("Meeting"))
        folding.setStarts(kinds, templates: templates)
        #expect(!folding.isOpen("Media"))
        folding.setStarts(NoteKinds(kinds: [.init(name: "Media", properties: "folded")]), templates: [:])
        #expect(!folding.isOpen("Media"))
        folding.choose(true, for: "Media")
        folding.setStarts(NoteKinds(kinds: [.init(name: "Media", properties: "open")]), templates: [:])
        folding.choose(false, for: "Media")
        #expect(!folding.isOpen("Media"))
    }
}

struct PropertyEntryTests {
    @Test func readsANameWithOrWithoutItsValue() {
        #expect(PropertyEntry(" pub ") == PropertyEntry("pub") && PropertyEntry("pub").value == nil)
        let both = PropertyEntry("published: 2019")
        #expect(both.name == "published" && both.value == "2019")
        #expect(PropertyEntry("published:").value == nil)
        let link = PropertyEntry("https://example.org/a:b")
        #expect(link.name == "source" && link.value == "https://example.org/a:b")
        #expect(PropertyEntry("source: https://example.org").value == "https://example.org")
    }

    @Test func givesValuesOfTheRightType() {
        #expect(PropertyEntry.values("a, #b", as: .tags) == ["a", "b"])
        #expect(PropertyEntry.values("soon", as: .number) == nil)
        #expect(PropertyEntry.values("soon", as: .date) == nil)
        #expect(PropertyEntry.values("today", as: .date, now: PropertyDate.parse("2026-12-10")!.date) == ["2026-12-10"])
        #expect(["4", "true", "2026-12-10", "Sam"].map(PropertyEntry.type) == [.number, .checkbox, .date, .text])
    }
}
