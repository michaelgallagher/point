import Foundation
import Testing
import VaultKit
@testable import IndexKit

struct RecallLastTimeTests {
    func last(_ text: String, name: String) -> RecallLastTime? {
        RecallLastTime(frontmatter: Frontmatter.parse(text), name: name)
    }

    let values: [String: [String: [String]]] = [
        "a": ["type": ["Meeting"], "date": ["2026-12-10"], "people": ["[[Sam Lee]]"]],
        "b": ["type": ["Meeting"], "date": ["2026-12-01"], "people": ["[[Sam Lee]]", "[[Ann Cole]]", "[[Jo Park]]"]],
        "c": ["type": ["Meeting"], "date": ["2026-11-20"], "people": ["[[Jo Park]]"]],
        "d": ["type": ["Meeting"], "date": ["2026-12-15"], "people": ["[[Sam Lee]]"]],
        "e": ["type": ["Post"], "date": ["2026-12-12"], "people": ["[[Sam Lee]]", "[[Ann Cole]]", "[[Jo Park]]"]],
    ]
    let names = ["a": "2026-12-10 - Sam Lee", "b": "2026-12-01 - Design group", "c": "2026-11-20 - Design group",
                 "d": "2026-12-15 - Sam Lee", "e": "2026-12-12 - Post"]

    @Test func prefersTheSameTitleThenTheMostInCommonThenTheNewest() throws {
        let group = try #require(last("---\ntype: Meeting\ndate: 2026-12-14\npeople: [\"[[Sam Lee]]\", \"[[Jo Park]]\"]\n---\n",
                                      name: "2026-12-14 - Design group"))
        let ids = ["d", "e", "a", "b", "c"]
        // b has the same title: before a, though a is newer. Not d (later) or e (a post).
        #expect(group.best(among: ids, name: { names[$0] }, values: values) == "b")
        let other = try #require(last("---\ntype: Meeting\ndate: 2026-12-14\npeople: [\"[[Sam Lee]]\", \"[[Ann Cole]]\"]\n---\n",
                                      name: "2026-12-14 - Planning"))
        // No title in common: b shares two, a only one.
        #expect(other.best(among: ids, name: { names[$0] }, values: values) == "b")
        let oneToOne = try #require(last("---\ntype: Meeting\ndate: 2026-12-14\npeople: [\"[[Sam Lee]]\"]\n---\n", name: "2026-12-14 - Sam Lee"))
        #expect(oneToOne.best(among: ids, name: { names[$0] }, values: values) == "a")
        // Exactly the same people is the same meeting, whatever its title.
        let catchUp = try #require(last("---\ntype: Meeting\ndate: 2026-12-14\npeople: [\"[[Jo Park]]\"]\n---\n", name: "2026-12-14 - Jo Park"))
        var jo = values
        jo["g"] = ["type": ["Meeting"], "date": ["2026-12-13"], "people": ["[[Jo Park]]"]]
        #expect(catchUp.best(among: ids + ["g"], name: { $0 == "g" ? "2026-12-13 - Catch-up with Jo" : names[$0] }, values: jo) == "g")
        // With the same title, the newest, though an older one shares more topics.
        var recurring = values
        recurring["f"] = ["type": ["Meeting"], "date": ["2026-11-01"], "people": ["[[Sam Lee]]"], "topics": ["[[Atlas]]"]]
        let withTopic = try #require(last("---\ntype: Meeting\ndate: 2026-12-14\npeople: [\"[[Sam Lee]]\"]\ntopics: [\"[[Atlas]]\"]\n---\n",
                                          name: "2026-12-14 - Sam Lee"))
        #expect(withTopic.best(among: ids + ["f"], name: { $0 == "f" ? "2026-11-01 - Sam Lee" : names[$0] }, values: recurring) == "a")
    }

    @Test func aProjectMeetingWithoutPeopleHasOne() throws {
        let project = try #require(last("---\ntype: Meeting\ndate: 2026-12-14\ntopics: [\"[[Atlas]]\"]\n---\n", name: "2026-12-14 - Atlas sync"))
        let values: [String: [String: [String]]] = ["x": ["type": ["Meeting"], "date": ["2026-12-07"], "topics": ["[[Atlas]]"]]]
        #expect(project.best(among: ["x"], name: { _ in "2026-12-07 - Atlas planning" }, values: values) == "x")
        #expect(RecallLastTime.title(of: "2026-12-14 - Design group") == "design group")
        #expect(RecallLastTime.title(of: "2026-12-14") == "")
        #expect(RecallLastTime.shownTitle(of: "2026-09-18 - Steering group") == "Steering group")
        #expect(RecallLastTime.shownTitle(of: "Weeknote - 2026-12-14") == "Weeknote")
        // Only the same meeting is truly last time.
        #expect(project.pick(among: ["x"], name: { _ in "2026-12-07 - Atlas planning" }, values: values)?.isSameMeeting == false)
        #expect(project.pick(among: ["x"], name: { _ in "2026-12-07 - Atlas sync" }, values: values)?.isSameMeeting == true)
        // Nothing to go on: no type, or no day, or neither people nor topics.
        #expect(last("---\ntype: Meeting\ndate: 2026-12-14\n---\n", name: "Untitled") == nil)
    }
}
