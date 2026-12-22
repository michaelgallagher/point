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
        #expect(draft("type: Blog post\nstatus: draft\ntopics: [\"[[Craft]]\"]")?.topics == ["Craft"])
        #expect(draft("type: Blog post\nstatus: Idea")?.findsTopics == true)
        #expect(draft("type: Blog post\nstatus: published") == nil)
        #expect(draft("status: draft") == nil)
        #expect(draft("type: Meeting\nstatus: draft") == nil)
        // A weeknote written on Sunday looks back on its week.
        let weeknote = draft("type: Blog post\nstatus: draft", "2026-12-20 - Weeknote - TBD")
        #expect(weeknote?.week?.monday == "2026-12-14")
        #expect(weeknote?.findsTopics == false)
    }

    @Test func whatADraftShows() {
        let candidates: [DraftRecall.Candidate] = [
            .init(id: "me", name: "Me", type: "Blog post", status: "draft", topics: ["Craft"]),
            .init(id: "s1", name: "Old source", type: "Media", topics: ["Craft"], read: "2026-01-02"),
            .init(id: "s2", name: "New source", type: "Media", topics: ["craft"], read: "2026-05-02"),
            .init(id: "s3", name: "Both", type: "Media", topics: ["Craft", "Agile"], read: "2025-05-02"),
            .init(id: "s4", name: "Linked", type: "Media", topics: ["Craft"]),
            .init(id: "p", name: "Post", type: "Blog post", status: "published", topics: ["Agile"], day: "2026-03-01"),
            .init(id: "x", name: "Given up", type: "Blog post", status: "abandoned", topics: ["Agile"]),
            .init(id: "i", name: "Idea", type: "Blog post", status: "idea", topics: ["Agile"]),
            .init(id: "m", name: "Meeting", type: "Meeting", topics: ["Craft"], day: "2026-12-15"),
            .init(id: "t", name: "Craft", type: "Topic", topics: ["Craft"]),
            .init(id: "n", name: "Elsewhere", type: "Media", topics: ["Food"], read: "2026-12-16"),
        ]
        let recall = draft("type: Blog post\nstatus: draft\ntopics: [Craft, Agile]")!
        let groups = recall.groups(id: "me", candidates: candidates, weights: ["craft": 1, "agile": 1], links: ["linked"], sourceTypes: ["media"])
        #expect(groups.map(\.title) == ["Sources", "Published", "Ideas and drafts", "Meetings"])
        #expect(groups[0].rows.map(\.noteID) == ["s3", "s2", "s1"])
        #expect(DraftRecall.readout(groups, topics: ["Craft", "Agile"], areFound: false)
            == "3 sources · 1 published · 1 idea or draft · on Craft and Agile")
        #expect(DraftRecall.readout([], topics: ["Craft"], areFound: true) == nil)

        let weeknote = draft("type: Blog post\nstatus: draft", "2026-12-20 - Weeknote")!
        let week = weeknote.groups(id: "me", candidates: candidates, weights: [:], links: [], sourceTypes: ["media"])
        #expect(week.map(\.title) == ["Read that week", "That week’s meetings"])
        #expect(week.map { $0.rows.map(\.noteID) } == [["n"], ["m"]])
    }

    @Test func topicsInAText() {
        let kinds = ["Service design", "Content design", "Graphic design", "Design systems", "Design history"]
        let finder = TopicFinder(topics: kinds.map { ($0, 9) } + [("Design", 60), ("Craft", 8), ("Agile", 20), ("Rare", 1), ("GOV.UK", 6)])
        let text = "---\ntopics: Agile Agile\n---\nService design is craft. Craft! Design design design. Rare rare rare.\n"
            + "```\nagile agile\n```\nhttps://example.com/agile/agile Aircraft, once agile.\n"
        #expect(finder.topics(title: "A post", text: text).map(\.name) == ["Craft", "Service design"])
        #expect(finder.topics(title: "On GOV.UK", text: "").map(\.name) == ["GOV.UK"])
        #expect(finder.topics(title: "Nothing", text: "to see").isEmpty)
        // Only mentioned, beside what it's about.
        let about = String(repeating: "Service design. ", count: 5) + "Craft, craft."
        #expect(finder.topics(title: "Post", text: about).map(\.name) == ["Service design"])
    }
}
