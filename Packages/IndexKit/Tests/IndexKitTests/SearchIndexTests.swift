import Foundation
import Testing
@testable import IndexKit
@testable import VaultKit

/// A throwaway vault on disk, its notes, and an index of it.
private struct Fixture {
    let root: URL
    var notes: [Note] = []
    let index: SearchIndex

    init(_ files: [String: String], indexURL: URL? = nil) async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("IndexKit-\(UUID().uuidString)")
        for (path, text) in files {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        notes = try VaultScanner.scan(root)
        index = try SearchIndex(url: indexURL)
        try await index.update(notes: notes)
    }

    func titles(_ query: String) async throws -> [String] {
        try await index.search(query).map(\.title)
    }

    func cleanUp() { try? FileManager.default.removeItem(at: root) }
}

struct SearchTests {
    let files = [
        "Weekly meeting.md": "# Weekly meeting\nAgenda for the team. #work",
        "Running log.md": "Ran 5k today. Running is getting easier; I run three times a week.",
        "Projects/Imprint.md": "---\ntags: [work/imprint, ideas]\n---\nA text editor project with **excellent** search.",
        "Garden.md": "Planted tomatoes. Need a meeting with the allotment committee.",
        "Recipes.md": "Chocolate cake with café crème.",
    ]

    @Test func findsWholeAndPartialWords() async throws {
        let vault = try await Fixture(files)
        defer { vault.cleanUp() }
        #expect(try await vault.titles("tomatoes") == ["Garden"])
        #expect(try await vault.titles("tomat") == ["Garden"])
        #expect(try await vault.titles("ject") == ["Imprint"]) // Inside "project".
    }

    /// A title can be known differently though its file hasn't changed, as when every note's
    /// `title:` began to count.
    @Test func aTitleKnownDifferentlyIsIndexedAgain() async throws {
        let vault = try await Fixture(["Clipped.md": "---\ntitle: \"Beans: a history\"\n---\nPods"])
        defer { vault.cleanUp() }
        let note = vault.notes[0]
        #expect(note.title == "Beans: a history")
        #expect(try await vault.index.update(notes: [note.titled("Clipped")]) == 1)
        #expect(try await vault.titles("pods") == ["Clipped"])
        #expect(try await vault.index.update(notes: [note]) == 1)
        #expect(try await vault.titles("pods") == ["Beans: a history"])
        #expect(try await vault.index.update(notes: [note]) == 0)
    }

    @Test func titlesComeFirst() async throws {
        let vault = try await Fixture(files)
        defer { vault.cleanUp() }
        #expect(try await vault.titles("meeting") == ["Weekly meeting", "Garden"])
    }

    /// From the iPhone's home screen, 27 October: a title with both words whole comes before
    /// one starting with part of the first.
    @Test func wholeWordsInATitleComeFirst() async throws {
        let vault = try await Fixture([
            "Designing fonts with low-vision readers.md": "An article.",
            "NHS design vision.md": "The vision.",
        ])
        defer { vault.cleanUp() }
        #expect(try await vault.titles("design vision").first == "NHS design vision")
    }

    @Test func forgivesTypos() async throws {
        let vault = try await Fixture(files)
        defer { vault.cleanUp() }
        let typo = try await vault.titles("meetng")
        #expect(typo == ["Weekly meeting", "Garden"])
        #expect(try await vault.titles("chocolat cake").first == "Recipes")
        #expect(try await vault.titles("tomatos") == ["Garden"])
    }

    @Test func matchesWordForms() async throws {
        let vault = try await Fixture(files)
        defer { vault.cleanUp() }
        #expect(try await vault.titles("runs") == ["Running log"])
        #expect(try await vault.titles("planting") == ["Garden"])
    }

    @Test func ignoresAccentsAndCase() async throws {
        let vault = try await Fixture(files)
        defer { vault.cleanUp() }
        #expect(try await vault.titles("CAFE creme") == ["Recipes"])
    }

    @Test func wordsCanComeInAnyOrder() async throws {
        let vault = try await Fixture(files)
        defer { vault.cleanUp() }
        #expect(try await vault.titles("search excellent editor") == ["Imprint"])
    }

    @Test func filtersByTagIncludingNestedTags() async throws {
        let vault = try await Fixture(files)
        defer { vault.cleanUp() }
        #expect(Set(try await vault.titles("#work")) == ["Weekly meeting", "Imprint"])
        #expect(try await vault.titles("#work/imprint") == ["Imprint"])
        #expect(try await vault.titles("#work agenda") == ["Weekly meeting"])
        #expect(try await vault.titles("#missing").isEmpty)
    }

    /// A word in hundreds of notes, and a tag on a few of them that rank low for it: the tag
    /// filters inside the search, so they aren't lost below the first 200 matches.
    @Test func tagsFilterBeforeTheBestMatchesAreTaken() async throws {
        var files: [String: String] = [:]
        for n in 0..<300 { files["Budget \(n).md"] = "Budget budget budget." }
        let filler = Array(repeating: "Unrelated words here.", count: 40).joined(separator: " ")
        for n in 0..<3 { files["Tagged \(n).md"] = "#design\n\(filler) A budget, once." }
        let vault = try await Fixture(files)
        defer { vault.cleanUp() }
        #expect(Set(try await vault.titles("#design budget")) == ["Tagged 0", "Tagged 1", "Tagged 2"])
    }

    @Test func snippetsMarkTheMatchWithoutMarkdown() async throws {
        let vault = try await Fixture(files)
        defer { vault.cleanUp() }
        let result = try #require(try await vault.index.search("excellent").first)
        #expect(result.snippet?.contains("\u{2}excellent\u{3} search") == true)
        #expect(result.snippet?.contains("**") == false)
    }

    /// Found by part of a word, by its title, or with others past the limit: each note given
    /// back still has its piece of text.
    @Test func everyNoteFoundHasItsSnippet() async throws {
        let vault = try await Fixture(files)
        defer { vault.cleanUp() }
        let part = try await vault.index.search("omatoe").first
        #expect(part?.snippet?.contains(SearchResult.matchStart) == true)
        let meeting = try await vault.index.search("meeting", limit: 1)
        #expect(meeting.map(\.title) == ["Weekly meeting"])
        #expect(meeting.first?.snippet?.contains("\u{2}meeting\u{3}") == true)
        #expect(try await vault.index.search("meeting").allSatisfy { $0.snippet?.contains("\u{2}meeting\u{3}") == true })
    }

    @Test func listsTags() async throws {
        let vault = try await Fixture(files)
        defer { vault.cleanUp() }
        let tags = try await vault.index.allTags()
        #expect(tags.map(\.tag).sorted() == ["ideas", "work", "work/imprint"])
    }

    @Test func givesEachNotesTags() async throws {
        let vault = try await Fixture(files)
        defer { vault.cleanUp() }
        let tags = try await vault.index.tagsByNote()
        #expect(Set(tags["Projects/Imprint.md"] ?? []) == ["work/imprint", "ideas"])
        #expect(tags["Garden.md"] == nil)
    }

    @Test func listsPropertyNamesMostUsedFirst() async throws {
        let vault = try await Fixture([
            "A.md": "---\nstatus: open\nauthor: Sam\n---\nText",
            "B.md": "---\nstatus: done\n---\nText",
            "C.md": "---\nStatus: done\ncreated: 2026-01-01\ncreated: 2026-01-02\n---\nText",
            "D.md": "No properties",
        ])
        defer { vault.cleanUp() }
        let names = try await vault.index.propertyNames()
        #expect(names.map(\.name) == ["status", "author", "created"])
        #expect(names.map(\.count) == [3, 1, 1])
    }

    @Test func listsPropertyNamesOfTheNotesAQueryFinds() async throws {
        let vault = try await Fixture([
            "Reading/A.md": "---\nauthor: Sam\nrating: 4\n---\nText",
            "Reading/B.md": "---\nAuthor: Ann\n---\nText",
            "Other.md": "---\nstatus: open\nrating: 2\n---\nText",
        ])
        defer { vault.cleanUp() }
        let names = try await vault.index.propertyNames(matching: NoteQuery([.folder("Reading", includingSubfolders: true)], sort: [NoteQuery.Sort(.title)], limit: 1))
        #expect(names.map { $0.name.lowercased() } == ["author", "rating"])
        #expect(names.map(\.count) == [2, 1])
    }

    @Test func listsEachPropertysValuesMostUsedFirst() async throws {
        let vault = try await Fixture([
            "A.md": "---\npeople:\n  - \"[[Ann]]\"\n  - Sam\ntopics: [Design, Access]\n---\nText",
            "B.md": "---\nPeople:\n  - \"[[Ann]]\"\ntopics: Design\n---\nText",
            "C.md": "---\npeople: []\n---\nText",
        ])
        defer { vault.cleanUp() }
        let values = try await vault.index.propertyValues()
        #expect(values["people"]?.map(\.value) == ["[[Ann]]", "Sam"])
        #expect(values["people"]?.map(\.count) == [2, 1])
        #expect(values["topics"]?.first?.value == "Design")
    }

    @Test func keepsUpWithChangesAndDeletions() async throws {
        var vault = try await Fixture(files)
        defer { vault.cleanUp() }
        let garden = vault.root.appendingPathComponent("Garden.md")
        try Data("Planted potatoes instead.".utf8).write(to: garden)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: garden.path)
        try FileManager.default.removeItem(at: vault.root.appendingPathComponent("Recipes.md"))
        vault.notes = try VaultScanner.scan(vault.root)
        #expect(try await vault.index.update(notes: vault.notes) == 1)
        #expect(try await vault.titles("potatoes") == ["Garden"])
        #expect(try await vault.titles("tomatoes").isEmpty)
        #expect(try await vault.titles("chocolate").isEmpty)
    }

    /// From the review of 27 October: a note that couldn't be read (for a moment, as while
    /// iCloud writes it) was indexed as empty with its new date, and dropped out of search
    /// until it next changed. It keeps what was indexed, and is tried again.
    /// As a script that changes many notes but keeps their edited dates does.
    @Test func aNoteChangedWithItsDatePutBackIsReadAgain() async throws {
        var vault = try await Fixture(files)
        defer { vault.cleanUp() }
        let url = vault.root.appendingPathComponent("Garden.md")
        let date = try #require(FileManager.default.attributesOfItem(atPath: url.path)[.modificationDate] as? Date)
        try Data("---\ntags: [allotment]\n---\nPlanted peas.".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: vault.notes.first { $0.id == "Garden.md" }?.modified ?? date], ofItemAtPath: url.path)
        vault.notes = try VaultScanner.scan(vault.root)
        #expect(try await vault.index.update(notes: vault.notes) == 1)
        #expect(try await vault.titles("#allotment") == ["Garden"])
        // And only then.
        #expect(try await vault.index.update(notes: VaultScanner.scan(vault.root)) == 0)
        // The scan that looks only at what's changed finds the same size.
        for note in vault.notes {
            let quick = try #require(VaultScanner.note(id: note.id, at: note.url))
            #expect(quick.size == note.size && note.size != nil)
            #expect(abs(quick.modified.timeIntervalSince(note.modified)) < 0.001)
        }
    }

    @Test func anIndexWithoutSizesIsReadAgainButKeepsWhatsNotHere() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("IndexKit-\(UUID().uuidString).sqlite")
        let vault = try await Fixture(files, indexURL: file)
        defer { vault.cleanUp(); try? FileManager.default.removeItem(at: file) }
        do {
            let db = try Database(url: file)
            try db.execute("ALTER TABLE notes DROP COLUMN size; ALTER TABLE property_values DROP COLUMN derived; UPDATE meta SET value = '8' WHERE key = 'version'")
        }
        let upgraded = try SearchIndex(url: file)
        // One of them is only in iCloud now: found by its text all the same.
        let notes = vault.notes.map { note in
            note.id == "Recipes.md" ? Note(id: note.id, url: note.url, title: note.title, modified: note.modified, created: note.created, isDownloaded: false) : note
        }
        #expect(try await upgraded.update(notes: notes) == files.count - 1)
        #expect(try await upgraded.search("chocolate").map(\.title) == ["Recipes"])
        #expect(try await upgraded.update(notes: notes) == 0)
    }

    @Test func anIndexWithoutDaysFromNamesGetsThemWithoutReadingNotesAgain() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("IndexKit-\(UUID().uuidString).sqlite")
        let vault = try await Fixture(["2026-11-03 - Planning.md": "Undated.", "2026-11-04 - Dated.md": "---\ndate: 2026-11-09\n---\n"], indexURL: file)
        defer { vault.cleanUp(); try? FileManager.default.removeItem(at: file) }
        do {
            let db = try Database(url: file)
            try db.execute("DELETE FROM property_values WHERE derived; ALTER TABLE property_values DROP COLUMN derived; UPDATE meta SET value = '9' WHERE key = 'version'")
        }
        for _ in 0..<2 { // Upgraded once, then opened as it is.
            let index = try SearchIndex(url: file)
            #expect(try await index.notes(matching: NoteQuery([.property("date", .equals("2026-11-03"))])) == ["2026-11-03 - Planning.md"])
            #expect(try await index.propertyValues(named: ["date"]).values.allSatisfy { $0["date"]?.count == 1 })
            #expect(try await index.update(notes: vault.notes) == 0)
        }
    }

    @Test func anIndexWithoutTagsInParenthesesReadsOnlyNotesThatMayHaveThem() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("IndexKit-\(UUID().uuidString).sqlite")
        let vault = try await Fixture(["Tagged.md": "Seeds (#garden).", "Plain.md": "Seeds #shed."], indexURL: file)
        defer { vault.cleanUp(); try? FileManager.default.removeItem(at: file) }
        do {
            let db = try Database(url: file)
            try db.execute("DELETE FROM tags WHERE tag = 'garden'; UPDATE meta SET value = '10' WHERE key = 'version'")
        }
        let upgraded = try SearchIndex(url: file)
        #expect(try await upgraded.update(notes: vault.notes) == 1)
        #expect(try await upgraded.allTags().map(\.tag).sorted() == ["garden", "shed"])
        #expect(try await upgraded.update(notes: vault.notes) == 0)
    }

    @Test func aNoteThatCantBeReadKeepsItsEntryAndIsTriedAgain() async throws {
        var vault = try await Fixture(files)
        defer { vault.cleanUp() }
        let garden = vault.root.appendingPathComponent("Garden.md")
        try Data("Planted potatoes instead.".utf8).write(to: garden)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60), .posixPermissions: 0o200],
                                              ofItemAtPath: garden.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: garden.path) }
        vault.notes = try VaultScanner.scan(vault.root)
        #expect(try await vault.index.update(notes: vault.notes) == 0)
        #expect(await vault.index.unreadableNotes == ["Garden.md"])
        #expect(try await vault.titles("tomatoes") == ["Garden"]) // As last indexed.
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: garden.path)
        #expect(try await vault.index.update(notes: vault.notes) == 1)
        #expect(await vault.index.unreadableNotes.isEmpty)
        #expect(try await vault.titles("potatoes") == ["Garden"])
    }

    /// From the iPhone, 5 December: iCloud took half the vault off the phone, and each note it
    /// took was emptied to its title, so home lost clips' kinds and read dates until they came
    /// back. A note taken off keeps its entry; back unchanged, it isn't indexed again; back
    /// changed, it is.
    @Test func aNoteTakenOffTheDeviceKeepsItsEntry() async throws {
        let vault = try await Fixture(files)
        defer { vault.cleanUp() }
        func evicted(_ notes: [Note], _ id: Note.ID) -> [Note] {
            notes.map { $0.id == id ? Note(id: $0.id, url: $0.url, title: $0.title, modified: $0.modified,
                                           created: $0.created, isDownloaded: false) : $0 }
        }
        #expect(try await vault.index.update(notes: evicted(vault.notes, "Projects/Imprint.md")) == 0)
        #expect(try await vault.titles("excellent") == ["Imprint"])
        #expect(try await vault.index.tagsByNote()["Projects/Imprint.md"] == ["work/imprint", "ideas"])
        #expect(try await vault.index.update(notes: vault.notes) == 0) // Back as it was.
        let imprint = vault.root.appendingPathComponent("Projects/Imprint.md")
        try Data("A text editor, now with *superb* search.".utf8).write(to: imprint)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(60)], ofItemAtPath: imprint.path)
        let changed = try VaultScanner.scan(vault.root)
        #expect(try await vault.index.update(notes: evicted(changed, "Projects/Imprint.md")) == 0) // Changed, not here yet.
        #expect(try await vault.titles("excellent") == ["Imprint"])
        #expect(try await vault.index.update(notes: changed) == 1) // Arrived.
        #expect(try await vault.titles("superb") == ["Imprint"])
        #expect(try await vault.titles("excellent").isEmpty)
    }

    /// A note never indexed that isn't on the device is found by its title, and indexed fully
    /// once it arrives.
    @Test func aNewNoteNotOnTheDeviceIsFoundByTitle() async throws {
        var vault = try await Fixture(files)
        defer { vault.cleanUp() }
        try Data("Rhubarb by the shed.".utf8).write(to: vault.root.appendingPathComponent("Allotment plan.md"))
        vault.notes = try VaultScanner.scan(vault.root)
        let away = vault.notes.map { $0.id == "Allotment plan.md" ? Note(id: $0.id, url: $0.url, title: $0.title, modified: $0.modified,
                                                                         created: $0.created, isDownloaded: false) : $0 }
        try await vault.index.update(notes: away)
        #expect(try await vault.titles("allotment plan").first == "Allotment plan")
        #expect(try await vault.titles("rhubarb").isEmpty)
        #expect(try await vault.index.update(notes: vault.notes) == 1)
        #expect(try await vault.titles("rhubarb") == ["Allotment plan"])
    }

    /// A new note that can't be read is found by its title, and indexed fully once it can be.
    @Test func aNewNoteThatCantBeReadIsFoundByTitle() async throws {
        var vault = try await Fixture(files)
        defer { vault.cleanUp() }
        let url = vault.root.appendingPathComponent("Allotment plan.md")
        try Data("Rhubarb by the shed.".utf8).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o200], ofItemAtPath: url.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path) }
        vault.notes = try VaultScanner.scan(vault.root)
        try await vault.index.update(notes: vault.notes)
        #expect(try await vault.titles("allotment plan").first == "Allotment plan")
        #expect(try await vault.titles("rhubarb").isEmpty)
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: url.path)
        #expect(try await vault.index.update(notes: vault.notes) == 1)
        #expect(try await vault.titles("rhubarb") == ["Allotment plan"])
    }

    @Test func persistsBetweenLaunches() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("index-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: file) }
        let vault = try await Fixture(files, indexURL: file)
        defer { vault.cleanUp() }
        let reopened = try SearchIndex(url: file)
        #expect(try await reopened.update(notes: vault.notes) == 0) // Nothing to redo.
        #expect(try await reopened.search("tomatoes").map(\.title) == ["Garden"])
    }
}

struct LinkIndexTests {
    let files = [
        "Imprint.md": "The editor.",
        "Plan.md": "See [[Imprint]] for details.\nAlso [[imprint#Goals|the goals]].",
        "Notes.md": "Imprint should be fast. I like imprint a lot.\nBut `Imprint` in code and [[Imprint]] are not mentions.\nImprinted is a different word.",
        "Other.md": "Nothing here.",
    ]

    @Test func findsBacklinks() async throws {
        let vault = try await Fixture(files)
        defer { vault.cleanUp() }
        let target = try #require(vault.notes.first { $0.title == "Imprint" })
        let backlinks = try await vault.index.backlinks(to: target, notes: vault.notes)
        #expect(backlinks.map(\.title) == ["Notes", "Plan"])
        #expect(backlinks.last?.context == "See Imprint for details.")
    }

    /// From a real vault: most links to a note can be in other notes' properties.
    @Test func backlinksIncludeLinksInFrontmatter() async throws {
        let vault = try await Fixture([
            "Imprint.md": "# Imprint\n",
            "Meeting.md": "---\nproject: \"[[Imprint]]\"\n---\nNotes from the call.\n",
            "Other.md": "---\npeople:\n  - \"[[Ann]]\"\n---\nNothing here.\n",
        ])
        defer { vault.cleanUp() }
        let target = try #require(vault.notes.first { $0.title == "Imprint" })
        let backlinks = try await vault.index.backlinks(to: target, notes: vault.notes)
        #expect(backlinks.map(\.title) == ["Meeting"])
        #expect(backlinks.first?.context.contains("Imprint") == true)
        // Where the link is, so opening the note can show it.
        let range = try #require(backlinks.first?.range)
        #expect(("---\nproject: \"[[Imprint]]\"\n---\nNotes from the call.\n" as NSString).substring(with: range) == "Imprint")
    }

    /// Richard Pope's note, from the real vault's case: the articles he wrote apart from the
    /// meetings he was in, newest first, and narrowed by type.
    @Test func groupsBacklinksByRelationAndType() async throws {
        let vault = try await Fixture([
            "Topics/Ann Lee.md": "---\ntype: Person\n---\n",
            "Sources/Platforms.md": "---\ntype: Media\nauthor:\n  - \"[[Ann Lee]]\"\n---\nAn article.\n",
            "Sources/Services.md": "---\ntype: Media\nauthor: \"[[Ann Lee]]\"\npeople: \"[[Ann Lee]]\"\n---\nAnother.\n",
            "2026-01-05 Call.md": "---\ntype: Meeting\ndate: 2026-01-05\npeople:\n  - \"[[Ann Lee]]\"\n---\nNotes.\n",
            "2026-03-02 Call.md": "---\ntype: Meeting\ndate: 2026-03-02\npeople:\n  - \"[[Ann Lee]]\"\n---\nNotes.\n",
            "Profile.md": "---\ntopics: \"[[Ann Lee]]\"\n---\nA profile.\n",
            "Diary.md": "Saw [[Ann Lee]] today.\n",
        ])
        defer { vault.cleanUp() }
        let target = try #require(vault.notes.first { $0.title == "Ann Lee" })
        let backlinks = try await vault.index.backlinks(to: target, notes: vault.notes)
        #expect(backlinks.first { $0.title == "Platforms" }?.type == "Media")
        #expect(backlinks.first { $0.title == "Services" }?.properties == ["author", "people"])

        let groups = LinkGroups(backlinks)
        #expect(groups.groups.map(\.relation) == [.by, .about, .with, .mentioned])
        #expect(groups.groups.map { $0.backlinks.map(\.title) } == [["Platforms", "Services"], ["Profile"], ["2026-03-02 Call", "2026-01-05 Call"], ["Diary"]]
            || groups.groups.map { $0.backlinks.map(\.title) } == [["Services", "Platforms"], ["Profile"], ["2026-03-02 Call", "2026-01-05 Call"], ["Diary"]])
        #expect(groups.types.map(\.type) == ["Media", "Meeting"])
        #expect(groups.count == 6)

        let meetings = LinkGroups(backlinks, type: "meeting")
        #expect(meetings.groups.map(\.relation) == [.with])
        #expect(meetings.count == 2)
        #expect(meetings.types.map(\.count) == [2, 2]) // The types of all, to choose another.
        #expect(LinkRelation(property: "referrer") == .property("referrer"))
        #expect(LinkRelation.property("referrer").label == "Referrer")
    }

    @Test func findsUnlinkedMentions() async throws {
        let vault = try await Fixture(files)
        defer { vault.cleanUp() }
        let target = try #require(vault.notes.first { $0.title == "Imprint" })
        let mentions = try await vault.index.unlinkedMentions(of: target, notes: vault.notes)
        #expect(mentions.map(\.matched) == ["Imprint", "imprint"])
        #expect(mentions.allSatisfy { $0.title == "Notes" })
    }

    @Test func mentionsAreCapped() async throws {
        let busy = (0..<20).reduce(into: [String: String]()) { files, n in
            files["Note \(n).md"] = Array(repeating: "Imprint again.", count: 10).joined(separator: " ")
        }.merging(["Imprint.md": "The editor."]) { a, _ in a }
        let vault = try await Fixture(busy)
        defer { vault.cleanUp() }
        let target = try #require(vault.notes.first { $0.title == "Imprint" })
        let mentions = try await vault.index.unlinkedMentions(of: target, notes: vault.notes, perNote: 3, limit: 50)
        #expect(mentions.count == 50)
        #expect(Dictionary(grouping: mentions, by: \.noteID).values.allSatisfy { $0.count <= 3 })
    }

    @Test func linkingAMentionKeepsItsWording() throws {
        let text = "I like imprint a lot."
        let mention = try #require(SearchIndex.mentions(of: "Imprint", in: text, noteID: "Notes.md", noteTitle: "Notes").first)
        #expect(mention.linking(in: text, to: "Imprint") == "I like [[Imprint|imprint]] a lot.")
        #expect(mention.linking(in: "Changed since.", to: "Imprint") == nil)
    }
}

struct FuzzyTests {
    @Test func editDistance() {
        #expect(Fuzzy.editDistance("meetng", "meeting", limit: 1) == 1)
        #expect(Fuzzy.editDistance("teh", "the", limit: 1) == 1) // Swapped letters.
        #expect(Fuzzy.editDistance("garden", "kitchen", limit: 2) == nil)
    }

    @Test func findsWordsInsideNotesAndSaysWhere() async throws {
        let fixture = try await Fixture([
            "Plan.md": "---\ntopics:\n  - \"[[TPP]]\"\n---\nNothing here.",
            "Call.md": "A long talk.\n\nWe asked TPP about\nservice design in clinics.",
            "Other.md": "The design of the service.",
        ])
        func found(_ text: String) async throws -> Set<String> { Set(try await fixture.index.notes(matching: NoteQuery([.text(text)]))) }
        #expect(try await found("tpp") == ["Plan.md", "Call.md"])
        #expect(try await found("service design") == ["Call.md", "Other.md"])
        #expect(try await found("\"service design\"") == ["Call.md"])
        #expect(try await found("\"service des") == ["Call.md"]) // Half typed.
        #expect(try await fixture.index.snippet(of: "tpp", in: "Call.md")?.contains("asked \u{2}TPP\u{3} about service") == true)
        // Only in a property: its own line says so better.
        #expect(try await fixture.index.snippet(of: "tpp", in: "Plan.md") == nil)
    }
}
