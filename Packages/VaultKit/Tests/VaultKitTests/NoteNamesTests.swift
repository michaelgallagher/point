import Foundation
import Testing
@testable import VaultKit

struct NoteNamesTests {
    let folder = URL(fileURLWithPath: "/v")
    let made = Calendar.current.date(from: DateComponents(year: 2026, month: 11, day: 6, hour: 21, minute: 38, second: 9))!

    func note(_ name: String, title: String? = nil) -> Note {
        Note(id: name + ".md", url: folder.appendingPathComponent(name + ".md"), title: title ?? name, modified: made, created: made, isDownloaded: true)
    }

    /// What giving a title to a note makes of it: "name.md", then its text.
    func naming(_ title: String, _ text: String = "", existing: String? = nil, taken: Set<String> = [], isTemplate: Bool = false) -> [String] {
        NoteFiles.naming(title, text: text, in: folder, existing: existing.map { folder.appendingPathComponent($0 + ".md") }, made: made,
                         taken: taken, isTemplate: isTemplate).map { [$0.name, $0.text] } ?? []
    }

    func temporaryFolder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("NoteNames-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @Test func aFileIsNamedExactlyAsItsTitle() {
        for title in ["Books - 2027", "Questions, about my vault", "Café crème — déjà vu", "東京", "🎉", "Mike's notes (2026)", "2026", "books"] {
            #expect(naming(title, "Body") == [title, "Body"], "\(title)")
        }
        // As typed, less the spaces nobody meant.
        #expect(naming("  Books\n2027  ", "Body") == ["Books 2027", "Body"])
        #expect(naming(" \n ") == [])
    }

    @Test func aTitleNoFileCanHaveIsAProperty() {
        #expect(naming("Plan: 2027", "Body") == ["Plan 2027", "---\ntitle: \"Plan: 2027\"\n---\nBody"])
        #expect(naming("A/B tests") == ["A B tests", "---\ntitle: A/B tests\n---\n"])
        #expect(naming("Why?", "---\ntags: [a]\n---\n") == ["Why", "---\ntitle: Why?\ntags: [a]\n---\n"])
        #expect(naming("notes.md") == ["notes", "---\ntitle: notes.md\n---\n"]) // `[[notes.md]]` means `notes`.
        #expect(naming(".hidden") == ["hidden", "---\ntitle: .hidden\n---\n"])
        // Nothing of it will do: the name it has, or a new note's.
        #expect(naming("???", existing: "Books") == ["Books", "---\ntitle: ???\n---\n"])
        #expect(naming("???") == ["2026-11-06-untitled-213809", "---\ntitle: ???\n---\n"])
        // Too long for a file, in letters or in bytes.
        let long = String(repeating: "word ", count: 40).trimmingCharacters(in: .whitespaces)
        #expect(naming(long)[0].count <= 120)
        #expect(NoteNames.title(in: naming(long)[1]) == long)
        #expect(naming(String(repeating: "京", count: 110))[0].utf8.count <= 230)
    }

    @Test func aTitleThatsNoLongerNeededGoes() {
        #expect(naming("Plan 2027", "---\ntitle: \"Plan: 2027\"\n---\nBody", existing: "Plan 2027") == ["Plan 2027", "Body"])
        #expect(naming("Books", "---\ntags: [a]\ntitle: Old: one\nstatus: new\n---\nBody", existing: "Old one") == ["Books", "---\ntags: [a]\nstatus: new\n---\nBody"])
        #expect(naming("Books", "---\ntitle:\ntype: Idea\n---\n") == ["Books", "---\ntype: Idea\n---\n"]) // A template left it empty.
        // A note named with a slug, retitled.
        #expect(naming("Books - 2028", "---\ntitle: Books - 2027\n---\n\nBody", existing: "books-2027") == ["Books - 2028", "\nBody"])
        // What else is in there stays.
        #expect(naming("Books", "---\n# mine\ntitle: Old\n---\nBody") == ["Books", "---\n# mine\n---\nBody"])
        #expect(NoteNames.removingTitle(from: "---\r\ntitle: Old\r\n---\r\nBody\r\n") == "Body\r\n")
        #expect(NoteNames.removingTitle(from: "---\ntitle: Old\n---") == "")
        #expect(NoteNames.removingTitle(from: "Body\n---\ntitle: Not this\n---\n") == "Body\n---\ntitle: Not this\n---\n")
    }

    @Test func twoNotesCanHaveOneTitle() throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        func text(_ url: URL) throws -> String { try String(contentsOf: url, encoding: .utf8) }
        let first = try NoteFiles.createNamed(title: "Books", in: root)
        let second = try NoteFiles.createNamed(title: "books", text: "Body", in: root)
        #expect(first.lastPathComponent == "Books.md")
        #expect(try text(first) == "")
        #expect(second.lastPathComponent == "books 2.md")
        #expect(try text(second) == "---\ntitle: books\n---\nBody")
        #expect(NoteNames.shownTitle(name: "books 2", url: second) == "books")
        // One anywhere in the vault: `[[Housing]]` would mean both.
        #expect(try NoteFiles.createNamed(title: "Housing", in: root, taken: ["housing", "housing 2"]).lastPathComponent == "Housing 3.md")
        // Its own name isn't taken by itself, whatever its case, and it can change only that.
        #expect(NoteFiles.availableURL(for: "BOOKS", in: root, excluding: first, taken: ["books"]).lastPathComponent == "BOOKS.md")
        let recased = try #require(NoteFiles.naming("BOOKS", text: "", in: root, existing: first, taken: ["books", "books 2"]))
        #expect(recased.text == "")
        #expect(try NoteFiles.rename(first, to: recased.name).lastPathComponent == "BOOKS.md")
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).contains("BOOKS.md"))
        // The longest name, numbered, still keeps its number when it's renamed.
        let long = String(repeating: "a", count: 120)
        let numbered = NoteFiles.availableURL(for: long, in: root, taken: [long]).deletingPathExtension().lastPathComponent
        #expect(numbered.hasSuffix("a 2"))
        #expect(NoteFiles.sanitizedTitle(numbered) == numbered)
    }

    @Test func meetingsKeepTheirDayInTheirProperties() {
        let meeting = "---\ntype: Meeting\n---\n"
        #expect(naming("Design group", meeting, existing: "2026-11-09-untitled-093000") == ["Design group", "---\ntype: Meeting\ndate: 2026-11-09\n---\n"])
        #expect(naming("Design group", meeting) == ["Design group", "---\ntype: Meeting\ndate: 2026-11-06\n---\n"])
        #expect(naming("Week ahead", "---\ntype: Weekly note\nDate:\n---\n")[1] == "---\ntype: Weekly note\nDate: 2026-11-06\n---\n")
        // One it gives already, in its properties or its title, is left.
        #expect(naming("Design group", "---\ntype: Meeting\ndate: 2026-12-01\n---\n")[1] == "---\ntype: Meeting\ndate: 2026-12-01\n---\n")
        for title in ["2026-11-22 - Design group", "Weeknote - 2026-11-09"] { #expect(naming(title, meeting) == [title, meeting]) }
        // One whose name had its day, retitled, keeps it; one that never had one isn't given one.
        #expect(naming("Design review", "---\ntitle: Design group\ntype: Meeting\n---\n", existing: "2026-11-09-design-group")
                == ["Design review", "---\ntype: Meeting\ndate: 2026-11-09\n---\n"])
        #expect(naming("Design review", meeting, existing: "Design group") == ["Design review", meeting])
        // Other types, and notes of none, have no day.
        #expect(naming("A over B", "---\ntype: Blog post\n---\n")[1] == "---\ntype: Blog post\n---\n")
        #expect(naming("A over B", "Body")[1] == "Body")
    }

    @Test func aTemplateKeepsItsText() {
        let template = "---\ntitle: \"{{title}}\"\ntype: Meeting\ndate:\n---\n"
        #expect(naming("Meeting: 1", template, existing: "Old", isTemplate: true) == ["Meeting 1", template])
        #expect(NoteNames.title(in: template) == nil)
    }

    @Test func namesForNotesWithNoTitleYet() {
        #expect(NoteNames.untitledName(created: made) == "2026-11-06-untitled-213809")
        for name in ["2026-11-06-untitled-213809", "2026-11-06-untitled-3", "2026-11-06-untitled", "2026-11-06-untitled-213809 2"] {
            #expect(NoteNames.isUntitled(name))
            #expect(NoteNames.title(ofFileNamed: name) == "Untitled")
            #expect(NoteNames.fallbackTitle(for: name) == "Untitled")
        }
        #expect(!NoteNames.isUntitled("Untitled"))
        #expect(!NoteNames.isUntitled("2026-11-06-untitled-plans"))
        // Not here yet, so its `title:` can't be read.
        #expect(NoteNames.fallbackTitle(for: "2026-11-06-questions-about-it") == "Questions about it")
        #expect(NoteNames.fallbackTitle(for: "2026-11-06") == "2026-11-06")
    }

    @Test func readsAndSetsTheTitle() {
        #expect(NoteNames.title(in: "---\ntitle: \"Questions: about it?\"\n---\nBody") == "Questions: about it?")
        for value in ["", " \"\"", " \"{{title}}\"", " <% tp.file.title %>", " >-\n  Folded", "\n  - a"] {
            #expect(NoteNames.title(in: "---\ntitle:\(value)\n---\n") == nil, "\(value)")
        }
        #expect(NoteNames.settingTitle("Questions: about it?", in: "Body") == "---\ntitle: \"Questions: about it?\"\n---\nBody")
        #expect(NoteNames.settingTitle("New", in: "---\ntags: [a]\n---\nBody") == "---\ntitle: New\ntags: [a]\n---\nBody")
        #expect(NoteNames.settingTitle("New", in: "---\ntags: [a]\ntitle: Old\n---\nBody") == "---\ntags: [a]\ntitle: New\n---\nBody")
    }

    @Test func aTitleAlwaysWinsOverTheFilesName() throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let many = (0..<2_000).map { "  - item number \($0)\n" }.joined()
        let files: [String: (text: String, title: String)] = [
            "2026-11-06-questions-about-it": ("---\ntitle: Questions: about it?\n---\n", "Questions: about it?"),
            "Clipped page": ("---\ntags:\n  - a\nTitle: \"Something else\"\n---\nBody", "Something else"),
            "Windows": ("---\r\ntitle: Lines\r\n---\r\nBody", "Lines"),
            "Dots": ("---\ntitle: Ends with dots\n...\n", "Ends with dots"),
            "Ends": ("---\ntitle: At once\n---", "At once"),
            "Long": ("---\nitems:\n\(many)title: After a lot\n---\n", "After a lot"),
            // None of these has one.
            "2026-11-06-untitled": ("No title here", "Untitled"),
            "books-2027": ("Body", "books-2027"),
            "Empty": ("", "Empty"),
            "Blank": ("---\ntitle:\n---\n", "Blank"),
            "Below": ("---\ntags: [a]\n---\ntitle: In the text\n", "Below"),
            "Rule": ("----\ntitle: No\n---\n", "Rule"),
            "Open": ("---\ntitle: Never closed\n", "Open"),
            "Subtitled": ("---\ntitles: No\nsubtitle: Nor this\n---\n", "Subtitled"),
        ]
        for (name, file) in files { try Data(file.text.utf8).write(to: root.appendingPathComponent(name + ".md")) }
        for notes in [try VaultScanner.scanAll(root).notes, try VaultScanner.quickScan(root).notes] {
            #expect(notes.count == files.count)
            for note in notes { #expect(note.title == files[note.name]?.title, "\(note.name)") }
        }
    }

    @Test func aConflictCopyIsStillCalledOne() throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let text = "---\ntitle: \"Plan: 2027\"\n---\nMine"
        let copy = try NoteWriter.writeConflictCopy(text, beside: root.appendingPathComponent("Plan 2027.md"), date: made)
        #expect(try String(contentsOf: copy, encoding: .utf8) == text)
        #expect(try VaultScanner.scan(root).map(\.title) == ["Plan: 2027 (conflict 2026-11-06 213809)"])
    }

    /// Titles are remembered until their files change, even by something that puts its date back.
    @Test func aTitleIsReadAgainWhenItsFileChanges() throws {
        let root = try temporaryFolder()
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("Note.md")
        try Data("---\ntitle: One: a\n---\n".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: made], ofItemAtPath: url.path)
        #expect(NoteNames.shownTitle(name: "Note", url: url) == "One: a")
        #expect(NoteNames.shownTitle(name: "Note", url: url) == "One: a")
        let file = try FileHandle(forWritingTo: url)
        try file.write(contentsOf: Data("---\ntitle: Two: b\n---\n".utf8))
        try file.close()
        try FileManager.default.setAttributes([.modificationDate: made], ofItemAtPath: url.path)
        #expect(NoteNames.shownTitle(name: "Note", url: url) == "Two: b")
        try Data("Body".utf8).write(to: url)
        #expect(NoteNames.shownTitle(name: "Note", url: url) == "Note")
    }

    @Test func linksArePlainUnlessTheTitleIsntTheName() {
        #expect(LinkResolver.linkText(for: note("Books - 2027")) == "Books - 2027")
        #expect(LinkResolver.linkText(for: note("Plan 2027", title: "Plan: 2027")) == "Plan 2027|Plan: 2027")
        #expect(LinkResolver.linkText(for: note("Books 2", title: "Books")) == "Books 2|Books")
    }

    func rewrite(_ text: String, _ old: Note, to name: String, titled title: String) -> String? {
        LinkUpdater.rewrite(text, in: "x.md", renamed: old, newTitle: name, resolver: LinkResolver(notes: [old]), retitling: (old.title, title))
    }

    @Test func linksGoPlainWhenTheNameSaysTheTitle() {
        let old = note("2026-11-06-old", title: "Old: one")
        #expect(rewrite("[[2026-11-06-old|Old: one]], [[2026-11-06-old|mine]], [[2026-11-06-old#Part|old: one]], [[Old: one]], ![[2026-11-06-old]]",
                        old, to: "New", titled: "New")
                == "[[New]], [[New|mine]], [[New#Part|New]], [[New]], ![[New]]")
        #expect(rewrite("| a | [[2026-11-06-old\\|Old: one]] |", old, to: "New", titled: "New") == "| a | [[New]] |")
        #expect(rewrite("---\npeople: \"[[2026-11-06-old|Old: one]]\"\n---\n", old, to: "New", titled: "New") == "---\npeople: \"[[New]]\"\n---\n")
    }

    @Test func linksAreLabelledWhenTheNameDoesntSayTheTitle() {
        let old = note("Old")
        #expect(rewrite("[[Old]], [[old]], [[Old|mine]], [[Old|Old]], [[Old#Part]], ![[Old]], [a](Old.md)", old, to: "New plan", titled: "New: plan")
                == "[[New plan|New: plan]], [[New plan|New: plan]], [[New plan|mine]], [[New plan|New: plan]], [[New plan#Part]], ![[New plan]], [a](New%20plan.md)")
        // In a table, a bare `|` would end the cell.
        #expect(rewrite("| a | [[Old]] |", old, to: "New plan", titled: "New: plan") == "| a | [[New plan\\|New: plan]] |")
        // A label that would end the quotes it's in is left out.
        #expect(rewrite("---\npeople: \"[[Old]]\"\n---\n[[Old]]", old, to: "Say hi", titled: "Say \"hi\"")
                == "---\npeople: \"[[Say hi]]\"\n---\n[[Say hi|Say \"hi\"]]")
        // Only the title changed, not the name.
        let named = note("Plan 2027", title: "Plan: 2027")
        #expect(rewrite("[[Plan 2027|Plan: 2027]] [[Plan 2027|mine]]", named, to: "Plan 2027", titled: "Plan? 2027") == "[[Plan 2027|Plan? 2027]] [[Plan 2027|mine]]")
        #expect(rewrite("[[Plan 2027|Plan: 2027]]", named, to: "Plan 2027", titled: "Plan 2027") == "[[Plan 2027]]")
    }

    @Test func oneEditMakesOneTextTheOther() {
        for (old, new) in [("Body", "---\ntitle: A: b\n---\nBody"), ("---\ntitle: A\n---\nBody", "Body"), ("same", "same"), ("", "a"), ("a", ""),
                           ("aaa", "aa"), ("x🎉y", "x🎊y"), ("e\u{301}", "e\u{300}"), ("👩‍👩‍👧", "👩‍👩‍👦"), ("---\na: 1\n---\n", "---\na: 1\ndate: 2026-11-06\n---\n")] {
            let (range, replacement) = NoteNames.edit(from: old, to: new)
            #expect((old as NSString).replacingCharacters(in: range, with: replacement) == new, "\(old) → \(new)")
        }
        #expect(NoteNames.edit(from: "x🎉y", to: "x🎊y").1 == "🎊")
    }

    @Test func titleWithoutItsDay() {
        #expect(NoteNames.title("2026-11-06 - Sam Lee", withoutDay: "2026-11-06") == "Sam Lee")
        #expect(NoteNames.title("2026-11-06 Sam Lee - housing", withoutDay: "2026-11-06T09:30") == "Sam Lee - housing")
        #expect(NoteNames.title("2026-11-06: Sam Lee", withoutDay: "2026-11-06") == "Sam Lee")
        // Another day, no day, or no date to show instead: left whole.
        #expect(NoteNames.title("2026-11-06 - Sam Lee", withoutDay: "2026-11-07") == nil)
        #expect(NoteNames.title("Weeknote - 2026-11-06", withoutDay: "2026-11-06") == nil)
        #expect(NoteNames.title("2026-11-06 - Sam Lee", withoutDay: nil) == nil)
        #expect(NoteNames.title("2026-11-06 - Sam Lee", withoutDay: "") == nil)
        // Nothing else to call it.
        #expect(NoteNames.title("2026-11-06", withoutDay: "2026-11-06") == nil)
        #expect(NoteNames.title("2026-11-06 - ", withoutDay: "2026-11-06") == nil)
        #expect(NoteNames.title("2026-11-061 words", withoutDay: "2026-11-06") == nil)
    }
}
