import Foundation
import Testing
import VaultKit
@testable import IndexKit

struct WeekAndDraftRecallTests {
    private func week(_ properties: String, _ name: String) -> WeekRecall? {
        WeekRecall(frontmatter: Frontmatter.parse("---\n\(properties)\n---\n"), name: name)
    }

    @Test func whichWeek() {
        #expect(Week(of: "2026-12-23")?.monday == "2026-12-21")
        #expect(Week(of: "2026-12-27")?.monday == "2026-12-21")
        #expect(Week(of: "2026-12-27")?.next == "2026-12-28")
        // Made at the weekend, a weekly note is for the week ahead.
        #expect(Week(of: "2026-12-26", planning: true)?.monday == "2026-12-28")
        #expect(week("type: Weekly note\ndate: 2026-12-21", "Any")?.week.monday == "2026-12-21")
        #expect(week("type: Weekly note", "2026-12-13-weeknote-2026-12-14")?.week.monday == "2026-12-14")
        #expect(WeekRecall(frontmatter: nil, name: "Weeknote - 2026-12-14")?.week.monday == "2026-12-14")
        // A post called a weeknote is a post.
        #expect(week("type: Blog post\nstatus: draft", "2026-12-13 - Weeknote") == nil)
        #expect(week("type: Weekly note", "No day") == nil)
        // A log is a week's by its name: not a day's, or a review.
        #expect(week("type: Log", "Weeknote - 2026-12-14")?.week.monday == "2026-12-14")
        #expect(week("type: log\ndate: 2026-12-21", "weeknote-2026-12-21")?.week.monday == "2026-12-21")
        #expect(week("type: Log\ndate: 2026-12-14", "2026-12-14") == nil)
        #expect(week("type: Log", "2026-12-14 - 7-day review") == nil)
        // Nor is a log a draft, whatever its status.
        #expect(draft("type: Log\nstatus: draft", "Weeknote - 2026-12-14") == nil)
    }

    @Test func weeksBefore() {
        let recall = week("type: Weekly note\ndate: 2026-12-14", "Weeknote - 2026-12-14")!
        let weeks = [(id: "a", name: "Weeknote - 2026-12-07"), (id: "b", name: "Weeknote - 2026-12-07 (conflict)"),
                     (id: "c", name: "Weeknote - 2026-11-30"), (id: "me", name: "Weeknote - 2026-12-14 copy")]
        #expect(recall.before(weeks) == ["a", "c"])
        // Not the newest: nothing left over to say.
        #expect(recall.before(weeks + [(id: "z", name: "Weeknote - 2026-12-21")]) == [])
    }

    @Test func whatAWeekShows() {
        let text = "---\ntype: Weekly note\n---\n- [x] Book the room\n- [ ] Tidy the inbox\n  - Pension!\n- [[2026-12-21 - Housing]]\n"
        let before = [
            (id: "w3", text: "- [ ] Book the room\n- [ ] Gifts\n- [ ] ~ Call Ann\n- [ ] Lists\n- [ ] Pension\n- [x] Gifts\n- [ ] Expenses\n"),
            (id: "w2", text: "- [ ] Call Ann\n- [x] Expenses\n- [ ] Read the brief\n"),
        ]
        let meetings = [
            (id: "m1", name: "2026-12-21 - Housing", day: "2026-12-21", text: "- ! Send the plan\n- ? Who signs it off\nWe agreed the budget\n- [ ] Lists\n"),
            (id: "m2", name: "2026-12-22 - Sam Lee", day: "2026-12-22", text: "Chat\n"),
        ]
        let groups = WeekRecall.groups(text: text, before: before, meetings: meetings)
        #expect(groups.map(\.title) == ["Not done before this week", "From the week’s meetings", "Meetings not linked here"])
        // Not what this week has, what was ticked lower down, or what comes back each week.
        #expect(groups[0].rows.compactMap(\.line?.text) == ["Call Ann", "Lists", "Read the brief"])
        #expect(groups[1].rows.compactMap(\.line?.text) == ["Send the plan", "Who signs it off"])
        #expect(groups[2].rows.map(\.noteID) == ["m2"])
        #expect(WeekRecall.groups(text: text, before: [], meetings: []).isEmpty)
    }

    private func draft(_ properties: String, _ name: String = "A post") -> DraftRecall? {
        DraftRecall(frontmatter: Frontmatter.parse("---\n\(properties)\n---\n"), name: name)
    }

    @Test func whatADraftIs() {
        #expect(draft("type: Blog post\nstatus: draft\ntags: [\"[[Craft]]\"]")?.topics == ["Craft"])
        #expect(draft("type: Blog post\nstatus: Idea")?.topics == [])
        #expect(draft("type: Blog post\nstatus: published") == nil)
        #expect(draft("status: draft") == nil)
        #expect(draft("type: Meeting\nstatus: draft") == nil)
        // A weeknote written on Sunday looks back on its week.
        let weeknote = draft("type: Blog post\nstatus: draft", "2026-12-20 - Weeknote - TBD")
        #expect(weeknote?.week?.monday == "2026-12-14")
    }

    @Test func whatADraftShows() {
        let candidates: [DraftRecall.Candidate] = [
            .init(id: "me", name: "Me", type: "Blog post", status: "draft", topics: ["Craft"]),
            .init(id: "s1", name: "Old source", type: "Media", topics: ["Craft"], read: "2026-01-02"),
            .init(id: "s2", name: "New source", type: "Media", topics: ["craft"], read: "2026-05-02"),
            .init(id: "s3", name: "Close", type: "Media", read: "2025-05-02"),
            .init(id: "s4", name: "Linked", type: "Media", topics: ["Craft"]),
            .init(id: "p", name: "Out", type: "Blog post", status: "published", topics: ["Craft"]),
            .init(id: "i", name: "Idea", type: "Blog post", status: "idea"),
            .init(id: "some", name: "In common", type: "Blog post", status: "idea"),
            .init(id: "big", name: "On a big topic", type: "Media", topics: ["Design"]),
            .init(id: "big2", name: "On it, with something in common", type: "Media", topics: ["Design"]),
            .init(id: "far", name: "On it, but not close", type: "Blog post", status: "idea", topics: ["Craft"]),
            .init(id: "c", name: "Idea (conflict 2026-12-16 171608)", type: "Blog post", status: "idea"),
            .init(id: "r", name: "Review", type: "Review"),
            .init(id: "n", name: "Elsewhere", type: "Media", topics: ["Food"], read: "2026-12-16"),
        ] + (0..<10).map { .init(id: "d\($0)", name: "D\($0)", type: "Media", topics: ["Design"]) }
        let close = ["p", "s3", "i", "c", "r"].map { CloseNote(id: $0, score: $0 == "i" ? 0.3 : 0.5, isClose: true, words: ["sidebar", "Markdown"]) }
            + ["some", "big2"].map { CloseNote(id: $0, score: 0.12, isClose: false, words: ["tabs"]) }
        let groups = draft("type: Blog post\nstatus: draft\ntags: [Craft, Design]")!
            .groups(id: "me", candidates: candidates, close: close, links: ["linked"], sourceTypes: ["media"])
        #expect(groups.map(\.title) == ["Sources", "Related notes"])
        #expect(groups[0].rows.map(\.noteID) == ["s3", "big2", "s2", "s1"])
        #expect(groups[0].rows.map(\.why) == ["Both mention sidebar, Markdown", "On Design; both mention tabs", "On Craft", "On Craft"])
        #expect(groups[1].rows.map(\.noteID) == ["i"])
        // It names no topics, and nothing's close: nothing's guessed.
        #expect(draft("type: Blog post\nstatus: draft")!.groups(id: "me", candidates: candidates, close: [], links: [], sourceTypes: ["media"]).isEmpty)
        let week = draft("type: Blog post\nstatus: draft", "2026-12-20 - Weeknote")!
            .groups(id: "me", candidates: candidates, close: [], links: [], sourceTypes: ["media"])
        #expect(week.map(\.title) == ["Read that week"])
        #expect(week[0].rows.map(\.noteID) == ["n"])
    }

    @Test func closestByText() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        // Words of its own for each, to be long enough to compare.
        func filler(_ name: String) -> String { (0..<50).map { "\(name)word\($0)" }.joined(separator: " ") }
        let texts = [
            "Draft": "A sidebar for Obsidian, with markdown and a palette, tabs too. " + filler("a"),
            "Close": "The sidebar and palette, Markdown files from Obsidian, and tabs. " + filler("b"),
            "One word": "Only the palette in common, of a painter's oils and canvas and varnish. " + filler("c"),
            "Short": "Sidebar Obsidian markdown palette tabs",
            "Unrelated": "Soup, with onions and stock and thyme and butter. " + filler("d"),
            "More": "Bread and butter, varnish, onions, canvas. " + filler("e"),
        ]
        for (name, text) in texts { try text.write(to: folder.appendingPathComponent(name + ".md"), atomically: true, encoding: .utf8) }
        let index = try SearchIndex(url: nil)
        _ = try await index.update(notes: VaultScanner.scan(folder))
        let found = try await index.closest(to: texts["Draft"]!, of: "Draft.md")
        #expect(found.filter(\.isClose).map(\.id) == ["Close.md"])
        let words = Set(found.first?.words ?? [])
        #expect(!words.isEmpty && words.isSubset(of: ["sidebar", "Obsidian", "markdown", "palette", "tabs"]))
        #expect(try await index.closest(to: "Too short", of: "Draft.md").isEmpty)
    }
}
