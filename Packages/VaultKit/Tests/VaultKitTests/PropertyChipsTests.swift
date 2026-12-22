import Foundation
import Testing
@testable import VaultKit

struct PropertyChipsTests {
    let order = ["type", "date", "topics", "people"]

    private func chips(_ yaml: String, title: String = "Planning", order: [String]? = nil, prompts: [String] = ["date", "topics", "people"]) throws -> PropertyChips {
        PropertyChips(try #require(Frontmatter.parse("---\n\(yaml)\n---\nText")), title: title, order: order ?? self.order, prompts: prompts)
    }

    @Test func followsTheTemplatesOrderThenTheNotes() throws {
        let found = try chips("role: Chair\npeople: [Sam Lee]\nplace: Room 2\ntopics: [Housing]\ntype: Meeting\ndate: 2026-12-18")
        #expect(found.chips.map(\.key) == ["type", "date", "topics", "people", "role", "place"])
        #expect(found.chips.allSatisfy { !$0.isPrompt })
        #expect(found.others == 0)
    }

    @Test func asksForWhatTheTypeExpects() throws {
        let found = try chips("type: Meeting\ndate: 2026-12-18\ntopics:")
        #expect(found.chips.map(\.key) == ["type", "date", "topics", "people"])
        #expect(found.chips.map(\.isPrompt) == [false, false, true, true])
        #expect(found.chips.last?.property == nil)
        #expect(found.chips[2].property != nil)
    }

    @Test func asksForNoMoreThanThree() throws {
        let found = try chips("type: Media", order: ["type", "a", "b", "c", "d"], prompts: ["a", "b", "c", "d"])
        #expect(found.chips.map(\.key) == ["type", "a", "b", "c"])
    }

    @Test func leavesRecordsTheTitleAndEmptyOnesToTheTable() throws {
        let found = try chips("title: planning\ncreated: 2026-12-01\nupdated: 2026-12-02\nsocial:\nstatus: draft", order: [], prompts: [])
        #expect(found.chips.map(\.key) == ["status"])
        #expect(found.others == 4)
        #expect(try chips("title: Another name", order: [], prompts: []).chips.map(\.key) == ["title"])
    }

    @Test func keepsAChipsIdentityAsItsFilledIn() throws {
        let before = try chips("type: Meeting"), after = try chips("type: Meeting\npeople: [Sam Lee]")
        #expect(before.chips.last?.id == after.chips.last?.id)
    }

    @Test func placesANewPropertyWhereTheTemplateHasIt() throws {
        let note = try #require(Frontmatter.parse("---\ntype: Meeting\nrole: Chair\npeople:\n---\n"))
        #expect(PropertyChips.place(for: "topics", in: note, order: order) == 1)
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
