import Foundation
import Testing
import VaultKit
@testable import IndexKit

/// A small made-up vault, and what's gathered from it for one of its notes.
private struct RecallVault {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("Recall-\(UUID().uuidString)")
    var notes: [Note]
    let index: SearchIndex
    let kinds = NoteKinds(kinds: [.init(name: "Meeting"), .init(name: "Article", read: "read")])
    static let now = Recall.dayDate("2026-12-30")!

    init(_ files: [String: String]) async throws {
        for (name, text) in files {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try Data(text.utf8).write(to: root.appendingPathComponent(name + ".md"))
        }
        notes = try VaultScanner.scan(root)
        index = try SearchIndex(url: nil)
        try await index.update(notes: notes)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: root) }

    /// iCloud took a note's file from the device, as the next scan says.
    mutating func evict(_ name: String) {
        notes = notes.map { $0.name == name ? Note(id: $0.id, url: $0.url, title: $0.title, modified: $0.modified, created: $0.created, isDownloaded: false) : $0 }
    }

    func rules(_ name: String) throws -> RecallRules {
        let text = try String(contentsOf: root.appendingPathComponent(name + ".md"), encoding: .utf8)
        return RecallRules(frontmatter: Frontmatter.parse(text), name: notes.first { $0.name == name }?.datedTitle ?? name)
    }

    func gather(_ name: String, reading: RecallFindings.Reading = .downloaded) async throws -> RecallFindings? {
        let note = try #require(notes.first { $0.name == name })
        return await RecallFindings.gather(for: note, rules: try rules(name), notes: notes, index: index, kinds: kinds, reading: reading)
    }

    func readout(_ found: RecallFindings, _ name: String, ownType: String? = "Meeting") throws -> String? {
        let related = RelatedNotes(noteID: name + ".md", recall: try rules(name).recall, sharedIDs: found.sharedIDs, values: found.sharedValues,
                                   title: { id in notes.first { $0.id == id }?.title }, name: { id in notes.first { $0.id == id }?.name },
                                   typeProperty: "type", backlinks: found.backlinks)
        return found.readout(related: related, ownType: ownType, now: Self.now)
    }
}

private func meeting(_ day: String, people: String = "", _ text: String = "") -> String {
    "---\ntype: Meeting\ndate: \(day)\npeople: [\(people)]\n---\n\(text)\n"
}

struct RecallFindingsTests {
    /// Meetings with one title have numbered files: the titles say they're the same meeting.
    @Test func theSameMeetingByTitleWhateverItsFileIsCalled() async throws {
        let vault = try await RecallVault([
            "Garden group 3": "---\ntitle: Garden group\ntype: Meeting\ndate: 2026-12-21\n---\n",
            "Garden group 2": "---\ntitle: Garden group\ntype: Meeting\ndate: 2026-12-14\n---\nWe agreed to plant beans\n",
            // As Point named them before, its day in its name alone.
            "2026-12-07-garden-group": "---\ntitle: Garden group\ntype: Meeting\n---\n",
        ])
        defer { vault.cleanUp() }
        let found = try #require(try await vault.gather("Garden group 3"))
        #expect(found.lastTime?.id == "Garden group 2.md")
        #expect(found.lastTime?.isSameMeeting == true)
        let before = try #require(try await vault.gather("Garden group 2"))
        #expect(before.lastTime?.id == "2026-12-07-garden-group.md")
        #expect(before.lastTime?.day == "2026-12-07")
    }

    /// A weekly note whose day is only in its `date` is still one of the weeks before.
    @Test func aWeekBeforeKnownByItsDate() async throws {
        let vault = try await RecallVault([
            "This week": "---\ntype: Weekly note\ndate: 2026-12-21\n---\n",
            "Last week": "---\ntype: Weekly note\ndate: 2026-12-14\n---\n- [ ] Order the beans\n",
        ])
        defer { vault.cleanUp() }
        let found = try #require(try await vault.gather("This week"))
        #expect(found.groups.flatMap(\.rows).contains { $0.noteID == "Last week.md" })
    }

    @Test func datedTitles() {
        func dated(_ name: String, _ title: String) -> String {
            Note(id: name + ".md", url: URL(fileURLWithPath: "/v/" + name + ".md"), title: title, modified: .now, created: .now, isDownloaded: true).datedTitle
        }
        #expect(dated("Garden group", "Garden group") == "Garden group")
        #expect(dated("2026-12-07-garden-group", "Garden group") == "2026-12-07 Garden group")
        #expect(dated("2026-12-07-garden-group", "2026-12-07 - Garden group") == "2026-12-07 - Garden group")
        #expect(dated("2026-12-13-weeknote-2026-12-14", "Weeknote - 2026-12-14") == "2026-12-13 Weeknote - 2026-12-14")
        #expect(dated("Plan 2027", "Plan: 2027") == "Plan: 2027")
    }

    @Test func theSameMeetingByTitle() async throws {
        let vault = try await RecallVault([
            "2026-12-21 - Garden group": meeting("2026-12-21", people: "Sam Lee"),
            "2026-12-14 - Garden group": meeting("2026-12-14", people: "Ann Cole", "We agreed to plant beans"),
            "2026-12-07 - Garden group": meeting("2026-12-07", people: "Sam Lee"),
            "2026-12-18 - Sheds": meeting("2026-12-18", people: "Sam Lee"),
        ])
        defer { vault.cleanUp() }
        let found = try #require(try await vault.gather("2026-12-21 - Garden group"))
        // The newest with its title, though nobody's in both.
        let last = try #require(found.lastTime)
        #expect(last.id == "2026-12-14 - Garden group.md")
        #expect(last.isSameMeeting)
        #expect(last.highlights.lines.map(\.text) == ["We agreed to plant beans"])
        #expect(last.heading(now: RecallVault.now) == "Last time · \(Recall.shown(day: "2026-12-14", now: RecallVault.now))")
        #expect(found.sharedIDs == ["2026-12-18 - Sheds.md", "2026-12-07 - Garden group.md"])
        #expect(found.notDownloaded.isEmpty)
    }

    @Test func theSameMeetingByPeople() async throws {
        let vault = try await RecallVault([
            "2026-12-21 - Catch-up with Sam": meeting("2026-12-21", people: "Sam Lee"),
            "2026-12-10 - Sam Lee": meeting("2026-12-10", people: "\"[[Sam Lee]]\"", "- [ ] Lend Sam the spade"),
            "2026-12-15 - Sheds": meeting("2026-12-15", people: "Sam Lee, Ann Cole", "- [ ] Paint the door\n- [x] Buy paint"),
        ])
        defer { vault.cleanUp() }
        let name = "2026-12-21 - Catch-up with Sam"
        let found = try #require(try await vault.gather(name))
        #expect(found.lastTime?.id == "2026-12-10 - Sam Lee.md")
        #expect(found.lastTime?.isSameMeeting == true)
        #expect(found.stillOpen.map(\.line.text) == ["Paint the door", "Lend Sam the spade"])
        #expect(try vault.readout(found, name) == "Last time \(Recall.shown(day: "2026-12-10", now: RecallVault.now)) · 2 still open · 2 earlier meetings")
    }

    @Test func onlyTheMostLikeIt() async throws {
        let vault = try await RecallVault([
            "2026-12-21 - Paths": meeting("2026-12-21", people: "Sam Lee"),
            "2026-12-15 - Sheds": meeting("2026-12-15", people: "Sam Lee, Ann Cole"),
        ])
        defer { vault.cleanUp() }
        let found = try #require(try await vault.gather("2026-12-21 - Paths"))
        let day = Recall.shown(day: "2026-12-15", now: RecallVault.now)
        #expect(found.lastTime?.isSameMeeting == false)
        #expect(found.lastTime?.heading(now: RecallVault.now) == "Sheds · \(day)")
        #expect(try vault.readout(found, "2026-12-21 - Paths") == "Before: Sheds, \(day) · 1 earlier meeting")
    }

    @Test func noMatch() async throws {
        let vault = try await RecallVault([
            "2026-12-21 - Paths": meeting("2026-12-21", people: "Sam Lee"),
            "2026-12-15 - Sheds": meeting("2026-12-15", people: "Ann Cole", "- [ ] Paint the door"),
            "Soup": "Onions.",
        ])
        defer { vault.cleanUp() }
        let found = try #require(try await vault.gather("2026-12-21 - Paths"))
        #expect(found == RecallFindings())
        #expect(try vault.readout(found, "2026-12-21 - Paths") == nil)
        #expect(try await vault.gather("Soup") == RecallFindings())
    }

    @Test func linksAndMentions() async throws {
        let vault = try await RecallVault([
            "Compost heap": "Leaves.",
            "Autumn": "Turn the [[Compost heap]].",
            "Spring": "Empty the compost heap.",
        ])
        defer { vault.cleanUp() }
        let found = try #require(try await vault.gather("Compost heap"))
        #expect(found.backlinks.map(\.noteID) == ["Autumn.md"])
        #expect(found.mentions.map(\.noteID) == ["Spring.md"])
        #expect(try vault.readout(found, "Compost heap", ownType: nil) == "2 links (mentions and unlinked mentions)")
        let without = await RecallFindings.gather(for: vault.notes.first { $0.name == "Compost heap" }!, rules: RecallRules(), notes: vault.notes,
                                                  index: vault.index, kinds: vault.kinds, reading: .downloaded, includesMentions: false)
        #expect(without?.backlinks.count == 1 && without?.mentions.isEmpty == true)
    }

    let withWeeks = [
        "2026-12-21 - Sam Lee": meeting("2026-12-21", people: "Sam Lee"),
        "2026-12-10 - Sam Lee": meeting("2026-12-10", people: "Sam Lee", "- [ ] Lend out the spade"),
        "Weeknote - 2026-12-14": "---\ntype: Log\n---\n- [ ] Ask Sam about seeds\n- [x] Email [[Sam Lee]]\n- [ ] Tidy up\n",
        "Weeknote - 2026-12-07": "---\ntype: Weekly note\n---\n- [ ] Email [[Sam Lee]]\n- [ ] Pay Sam Lee\n",
    ]

    @Test func stillOpenInWeeklyNotes() async throws {
        let vault = try await RecallVault(withWeeks)
        defer { vault.cleanUp() }
        let found = try #require(try await vault.gather("2026-12-21 - Sam Lee"))
        #expect(found.weeklyOpen.map(\.item.text) == ["Ask Sam about seeds", "Pay Sam Lee"])
        #expect(found.stillOpen.map(\.line.text) == ["Lend out the spade"])
        #expect(found.openCount == 3)
    }

    @Test func aWeeklyNote() async throws {
        let vault = try await RecallVault([
            "Weeknote - 2026-12-21": "---\ntype: Log\n---\n- [ ] Tidy up\n",
            "Weeknote - 2026-12-14": "---\ntype: Weekly note\n---\n- [ ] Tidy up\n- [ ] Order seeds\n",
            "2026-12-14 - Seven days": "---\ntype: Log\n---\n- [ ] Not a week's\n",
            "2026-12-22 - Sheds": meeting("2026-12-22", "- [ ] Paint the door"),
            "2026-12-28 - Paths": meeting("2026-12-28", "- [ ] Next week's"),
        ])
        defer { vault.cleanUp() }
        let name = "Weeknote - 2026-12-21"
        let found = try #require(try await vault.gather(name))
        #expect(found.groups.map { $0.rows.map { $0.line?.text ?? $0.noteID } } == [["Order seeds"], ["Paint the door"], ["2026-12-22 - Sheds.md"]])
        #expect(try vault.readout(found, name, ownType: "Log") == "1 not done before · 1 from the week’s meetings · 1 meeting not linked")
    }

    @Test func aDraft() async throws {
        let vault = try await RecallVault([
            "Growing beans": "---\ntype: Blog post\nstatus: draft\ntags: [beans]\n---\nSee [[Pods]].\n",
            "On beans": "---\ntype: Article\ntags: [beans]\nread: 2026-12-02\n---\nAn article.\n",
            "Pods": "---\ntype: Article\ntags: [beans]\n---\nLinked already.\n",
            "Beans last year": "---\ntype: Blog post\nstatus: published\ntags: [beans]\n---\nOut.\n",
        ])
        defer { vault.cleanUp() }
        let found = try #require(try await vault.gather("Growing beans"))
        #expect(try vault.rules("Growing beans").recall == nil)
        #expect(found.groups.map(\.title) == ["Sources"])
        #expect(found.groups.first?.rows == [.init(noteID: "On beans.md", day: "2026-12-02", why: "On beans")])
        #expect(try vault.readout(found, "Growing beans", ownType: "Blog post") == "1 source")
    }

    // MARK: Not on the device

    @Test func leavesOutWhatIsNotDownloaded() async throws {
        var vault = try await RecallVault(withWeeks)
        defer { vault.cleanUp() }
        vault.evict("2026-12-10 - Sam Lee")
        vault.evict("Weeknote - 2026-12-07")
        let name = "2026-12-21 - Sam Lee"
        let found = try #require(try await vault.gather(name))
        #expect(found.notDownloaded == ["2026-12-10 - Sam Lee.md", "Weeknote - 2026-12-07.md"])
        #expect(found.lastTime == nil && found.stillOpen.isEmpty)
        #expect(found.weeklyOpen.map(\.item.text) == ["Ask Sam about seeds"])
        // The index still knows of the meeting, and the readout says when it was.
        #expect(try vault.readout(found, name) == "1 earlier meeting · on \(Recall.shown(day: "2026-12-10", now: RecallVault.now)) · 1 still open")
        // Where they can be waited for, they're read.
        let all = try #require(try await vault.gather(name, reading: .all))
        #expect(all.lastTime != nil && all.openCount == 3 && all.notDownloaded.isEmpty)
    }

    /// A link from a note that isn't downloaded is still known of, only not the line it's on.
    @Test func keepsLinksFromWhatIsNotDownloaded() async throws {
        var vault = try await RecallVault(["Sam Lee": "Hello\n", "Beans": "By [[Sam Lee]]\n", "Peas": "---\nauthor: \"[[Sam Lee]]\"\n---\n"])
        defer { vault.cleanUp() }
        vault.evict("Peas")
        let links = try #require(try await vault.gather("Sam Lee")).backlinks
        #expect(links.map(\.title) == ["Beans", "Peas"])
        #expect(links.map(\.context) == ["By Sam Lee", ""])
        #expect(links.last?.properties == ["author"] && links.last?.range.location == NSNotFound)
    }

    /// What the iPhone's button says.
    @Test func theShortReadout() throws {
        func day(_ day: String) -> String { Recall.shown(day: day, now: RecallVault.now, isShort: true) }
        func short(_ found: RecallFindings) -> String? { found.shortReadout(related: .empty, ownType: "Meeting", now: RecallVault.now) }
        var found = RecallFindings()
        #expect(short(found) == nil)
        found.stillOpen = [.init(noteID: "a.md", line: .init(text: "Order seeds", kind: .open, range: NSRange(location: 0, length: 3)))]
        #expect(short(found) == "1 open")
        found.lastTime = .init(id: "a.md", day: "2026-12-14", highlights: .init(lines: []), text: "", isSameMeeting: true, title: "Garden group")
        #expect(short(found) == "Last \(day("2026-12-14")) · 1 open")
        found.lastTime?.isSameMeeting = false
        #expect(short(found) == "Earlier \(day("2026-12-14")) · 1 open")
        found.groups = [.init(title: "Sources", rows: [.init(noteID: "b.md")], singular: "source", plural: "sources"),
                        .init(title: "Posts", rows: [.init(noteID: "c.md")], singular: "post", plural: "posts")]
        #expect(short(found) == "1 open · 1 source")
    }

    /// Never Markdown.
    @Test func aLineAsShown() {
        #expect(RelatedLabels.shown("Book it with [[Sam Lee]] and [[Ann Cole|Ann]]") == "Book it with Sam Lee and Ann")
        #expect(RelatedLabels.shown("**Agreed:** see [the plan](https://example.com)") == "Agreed: see the plan")
    }

    /// An older meeting isn't last time only because the last one can't be read.
    @Test func noOlderLastTimeInItsPlace() async throws {
        var vault = try await RecallVault([
            "2026-12-21 - Garden group": meeting("2026-12-21", people: "Sam Lee"),
            "2026-12-14 - Garden group": meeting("2026-12-14", people: "Sam Lee"),
            "2026-12-07 - Garden group": meeting("2026-12-07", people: "Sam Lee"),
        ])
        defer { vault.cleanUp() }
        vault.evict("2026-12-14 - Garden group")
        let found = try #require(try await vault.gather("2026-12-21 - Garden group"))
        #expect(found.lastTime == nil)
        #expect(found.notDownloaded == ["2026-12-14 - Garden group.md"])
    }

    /// Taken since the vault was read: the note says it's there, and the file isn't.
    @Test func leavesOutWhatHasGoneSince() async throws {
        let vault = try await RecallVault(withWeeks)
        defer { vault.cleanUp() }
        try FileManager.default.removeItem(at: vault.root.appendingPathComponent("2026-12-10 - Sam Lee.md"))
        let found = try #require(try await vault.gather("2026-12-21 - Sam Lee"))
        #expect(found.notDownloaded == ["2026-12-10 - Sam Lee.md"])
    }

    /// The weekly note itself is read, though it was downloaded only as it was opened.
    @Test func readsTheOpenNote() async throws {
        var vault = try await RecallVault([
            "Weeknote - 2026-12-21": "---\ntype: Log\n---\n- [ ] Tidy up\n",
            "Weeknote - 2026-12-14": "---\ntype: Log\n---\n- [ ] Tidy up\n- [ ] Order seeds\n",
        ])
        defer { vault.cleanUp() }
        vault.evict("Weeknote - 2026-12-21")
        let found = try #require(try await vault.gather("Weeknote - 2026-12-21"))
        #expect(found.groups.first?.rows.compactMap(\.line?.text) == ["Order seeds"])
    }

    // MARK: Cancelling

    /// Cancelled at any point, it gives nothing or everything, never part of it.
    @Test func cancelledPartWay() async throws {
        var files = withWeeks
        for day in 10..<30 {
            files["2026-11-\(day) - Sam Lee"] = meeting("2026-11-\(day)", people: "Sam Lee", "- [ ] Task \(day)\n[[2026-12-21 - Sam Lee]]")
        }
        let vault = try await RecallVault(files)
        defer { vault.cleanUp() }
        let name = "2026-12-21 - Sam Lee"
        let whole = try #require(try await vault.gather(name))
        var stopped = 0
        for step in 0..<40 {
            let task = Task { try await vault.gather(name) }
            if step > 0 { try await Task.sleep(for: .microseconds(step * 100)) }
            task.cancel()
            if let found = try await task.value { #expect(found == whole) } else { stopped += 1 }
        }
        #expect(stopped > 0)
    }
}
