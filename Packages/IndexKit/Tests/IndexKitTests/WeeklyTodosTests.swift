import Foundation
import Testing
@testable import IndexKit

struct WeeklyTodosTests {
    let weeks = [
        (id: "Week 3.md", text: "---\ntype: Weekly note\n---\n- [x] Feedback for Sam\n- [ ] Talk to [[Ann Cole]] about hiring\n- [ ] Plan the offsite\n"),
        (id: "Week 2.md", text: "- [ ] Feedback for Sam\n- [ ] Plan the offsite\n- [ ] Samples for the shop\n- [ ] Org design reading\n"),
        (id: "Week 1.md", text: "- [ ] Ask Sam Lee about budget\n```\n- [ ] not a to-do\n```\n"),
    ]

    @Test func openAsTheNewestWeekHasIt() {
        let open = WeeklyTodos.open(in: weeks)
        // Feedback for Sam was ticked in the newest week that has it: done.
        #expect(open.map(\.text) == ["Talk to [[Ann Cole]] about hiring", "Plan the offsite", "Samples for the shop",
                                     "Org design reading", "Ask Sam Lee about budget"])
        #expect(open[1].noteID == "Week 3.md")
        // Only what's in the newest weeks: left behind in Week 1, it was dropped.
        #expect(WeeklyTodos.open(in: weeks, recent: 2).map(\.text).contains("Ask Sam Lee about budget") == false)
        let line = (weeks[0].text as NSString).substring(with: open[1].range)
        #expect(line == "- [ ] Plan the offsite")
    }

    @Test func aboutPeopleAndTopics() {
        let open = WeeklyTodos.open(in: weeks + [(id: "Week 0.md", text: "- [ ] Lunch with Sam\n")], recent: 4)
        let found = WeeklyTodos.about(open, people: ["Sam Lee", "Ann Cole"])
        #expect(found.map(\.item.text) == ["Talk to [[Ann Cole]] about hiring", "Ask Sam Lee about budget", "Lunch with Sam"])
        #expect(found.map(\.match) == [.named, .named, .firstName])
        // Not "Samples": a name is matched as a word.
        #expect(WeeklyTodos.about(open, topics: ["Org design"]).map(\.item.text) == ["Org design reading"])
        #expect(WeeklyTodos.names("See [[Ann Cole|Ann]]", "Ann Cole"))
        // A group's name isn't matched by its first word, nor a first name written in lower case.
        let more = WeeklyTodos.open(in: [(id: "W.md", text: "- [ ] Ops primer\n- [ ] sam's idea\n")])
        #expect(WeeklyTodos.about(more, people: ["Ops SLT", "Sam Lee"]).isEmpty)
    }

    @Test func findsAndOrdersWeeklyNotes() {
        #expect(WeeklyTodos.isWeekly(name: "Weeknote - 2026-12-14") && WeeklyTodos.isWeekly(name: "2026-12-14 - Weekly note"))
        #expect(!WeeklyTodos.isWeekly(name: "Weekly planning meeting"))
        let old = Date(timeIntervalSince1970: 0)
        #expect(WeeklyTodos.newestFirst([(id: "a", name: "Weeknote - 2026-11-30", modified: old),
                                         (id: "b", name: "2026-12-14 - Weeknote", modified: old),
                                         (id: "c", name: "Weeknote", modified: old)]) == ["b", "a", "c"])
    }
}
