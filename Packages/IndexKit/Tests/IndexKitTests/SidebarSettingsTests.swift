import Foundation
import Testing
@testable import IndexKit
import VaultKit

struct SidebarSettingsTests {
    private let settings = SidebarSettings(filters: [
        .init(id: "a", name: "Housing", folder: "Work", terms: ["topics=Housing"]),
        .init(id: "b", name: "Drafts", folder: "Work/Posts", atTop: true, terms: ["status=draft"]),
        .init(id: "c", name: "Travel", terms: ["#travel"]),
        .init(id: "d", name: "Hiring", folder: "Work", terms: ["topics=Hiring"]),
    ], folders: ["Work": .init(icon: "briefcase", filters: ["topics"], older: "3 months")])

    @Test func writtenAndReadBackTheSame() throws {
        #expect(try SidebarSettings(json: settings.json()) == settings)
        // Either part may be missing.
        #expect(try SidebarSettings(json: Data("{}".utf8)) == SidebarSettings())
    }

    @Test func listedUnderTheirFolderOrAtTheTop() {
        #expect(settings.filters(under: "Work").map(\.id) == ["a", "d"])
        #expect(settings.filters(under: nil).map(\.id) == ["b", "c"])
        #expect(settings.filters(under: "Work/Posts").isEmpty)
        // A folder that's gone: at the top, not lost.
        #expect(settings.filters(under: nil, hasFolder: { _ in false }).map(\.id) == ["a", "b", "c", "d"])
    }

    @Test func reorderedOnlyAmongThoseListedTogether() {
        var changed = settings
        let did1 = changed.move("d", before: "a")
        #expect(did1)
        #expect(changed.filters(under: "Work").map(\.id) == ["d", "a"])
        let did2 = changed.move("d", before: "c")
        #expect(!did2)
        #expect(changed.filters(under: "Work").map(\.id) == ["d", "a"])
        let did3 = changed.move("d", before: nil)
        #expect(did3)
        #expect(changed.filters(under: "Work").map(\.id) == ["a", "d"])
    }

    @Test func followsFoldersThatMove() {
        var changed = settings
        let did4 = changed.movingFolder("Work", to: "Job")
        #expect(did4)
        #expect(changed.filters.map(\.folder) == ["Job", "Job/Posts", nil, "Job"])
        #expect(changed.folders["Job"]?.icon == "briefcase")
        #expect(changed.folders["Work"] == nil)
        // Only the folder itself, not one whose name starts the same.
        let did5 = changed.movingFolder("Jo", to: "X")
        #expect(!did5)
    }

    @Test func inboxAndAllNotesKeepTheirIcons() throws {
        var changed = settings
        changed.inboxIcon = "envelope"
        changed.setLook(of: "") { $0.icon = "books.vertical" }
        let read = try SidebarSettings(json: changed.json())
        #expect(read == changed)
        // Back to its own, nothing's left of it in the file.
        changed.inboxIcon = nil
        #expect(try !String(decoding: changed.json(), as: UTF8.self).contains("inboxIcon"))
    }

    @Test func aFoldersTemplateIsForThoseInsideItToo() throws {
        var changed = settings
        changed.setLook(of: "Work") { $0.template = "Card" }
        #expect(try SidebarSettings(json: changed.json()) == changed)
        #expect(changed.template(forNewNotesIn: "Work") == "Card")
        #expect(changed.template(forNewNotesIn: "Work/Posts/Old") == "Card")
        // Not one whose name starts the same, nor the root.
        #expect(changed.template(forNewNotesIn: "Workshop") == nil)
        #expect(changed.template(forNewNotesIn: "") == nil)
        // One inside has its own, or none, and so do those inside that.
        changed.setLook(of: "Work/Posts") { $0.template = "Post" }
        #expect(changed.template(forNewNotesIn: "Work/Posts/Old") == "Post")
        changed.setLook(of: "Work/Posts") { $0.template = "" }
        #expect(changed.template(forNewNotesIn: "Work/Posts") == nil)
        #expect(changed.template(forNewNotesIn: "Work/Posts/Old") == nil)
        // It follows its folder.
        let did = changed.movingFolder("Work", to: "Job")
        #expect(did)
        #expect(changed.template(forNewNotesIn: "Job/Other") == "Card")
    }

    @Test func aTemplateIsFoundUnlessItsGone() {
        var changed = SidebarSettings()
        changed.setLook(of: "Work") { $0.template = "card" }
        changed.setLook(of: "Meta") { $0.template = "Card" }
        let card = URL(fileURLWithPath: "/vault/Meta/Templates/Card.md")
        func url(_ folder: String, _ available: [(name: String, url: URL)]) -> URL? {
            changed.templateURL(forNewNotesIn: folder, among: available, templatesFolder: "Meta/Templates")
        }
        #expect(url("Work", [("Card", card)]) == card)
        #expect(url("Work", []) == nil)
        #expect(url("Other", [("Card", card)]) == nil)
        // A new template isn't made from one, whatever the folder it's in has.
        #expect(url("Meta", [("Card", card)]) == card)
        #expect(url("Meta/Templates", [("Card", card)]) == nil)
    }

    @Test func templateChoicesSayWhatNoneMeans() {
        var changed = SidebarSettings()
        #expect(changed.templateChoices(of: "Work", among: ["Card"]).choices.map(\.value) == [nil, "Card"])
        changed.setLook(of: "Work") { $0.template = "Card" }
        #expect(changed.templateChoices(of: "Work", among: ["Card"]).current == "Card")
        let inside = changed.templateChoices(of: "Work/Posts", among: ["Card"])
        #expect(inside.choices.map(\.title) == ["Same as “Work”", "None", "Card"])
        #expect(inside.choices.map(\.value) == [nil, "", "Card"])
        #expect(inside.current == nil)
        // One that's gone is still shown as what's set.
        let gone = changed.templateChoices(of: "Work", among: [])
        #expect(gone.current == "Card" && gone.choices.last?.title == "Card (not found)")
    }

    @Test func aFolderWithNothingSetIsForgotten() {
        var changed = settings
        changed.setLook(of: "Work") { $0 = .init() }
        #expect(changed.folders.isEmpty)
    }
}

struct ExactTermTests {
    private let now = Date(timeIntervalSince1970: 1_790_000_000)
    private func filter(_ text: String) -> FilterText { FilterText(text, now: now) { ["topics", "status"].contains($0) } }

    @Test func exactOrContaining() {
        #expect(filter("topics=Design").filters == [ListCondition("topics", .is, "Design").filter(now: now)])
        #expect(filter("topics:Design").filters == [ListCondition("topics", .contains, "Design").filter(now: now)])
        // Not a property: words. A term half typed is left out.
        #expect(filter("a=b").words == "a=b")
        #expect(filter("topics=").isEmpty)
    }

    @Test func twoOfAPropertyAreEither() {
        #expect(filter("status=draft status=idea").filters == [.any([ListCondition("status", .is, "draft").filter(now: now), ListCondition("status", .is, "idea").filter(now: now)])])
    }

    @Test func allOfAProperty() {
        let draft = ListCondition("status", .is, "draft").filter(now: now), idea = ListCondition("status", .is, "idea").filter(now: now)
        // Wherever it's said, and only for the property it names.
        #expect(filter("status=draft status=idea all:status").filters == [draft, idea])
        #expect(filter("ALL:Status status=draft status=idea topics=A topics=B").filters.count == 3)
        #expect(filter("all:tags #a #b").filters == [.tag("a"), .tag("b")])
        #expect(filter("all:status").isEmpty)
        // Not a property: words, so a title like it is still found.
        #expect(filter("all:hands").words == "all:hands")
        #expect(FilterText.splitting("all:status x", finished: true) { $0 == "status" }.terms == ["all:status"])
        #expect(FilterText.reading("all:topics") == nil)
        #expect(FilterText.propertyMatchingAll(FilterText.term(matchingAll: "Topics")) == "topics")
        #expect(FilterText.withoutIdleMatchingAll(["all:topics", "topics=A", "status=B"]) == ["topics=A", "status=B"])
        #expect(FilterText.withoutIdleMatchingAll(["all:topics", "topics=A", "topics=B"]).count == 3)
    }

    @Test func aNewNoteTakesAllThatAreWanted() {
        let list = FilterText.newNoteList(terms: ["topics=Housing", "topics=Repairs", "all:topics", "#a", "#b"], folder: "")
        #expect(list.conditions == [ListCondition("topics", .is, "Housing"), ListCondition("topics", .is, "Repairs")])
        #expect(list.tags == ["a"])
        let text = ListNewNote(list: list, kinds: NoteKinds()).text(from: "", kinds: NoteKinds()) { $0 == "topics" }
        #expect(text.contains("Housing") && text.contains("Repairs"))
    }

    @Test func writtenAndRead() {
        #expect(FilterText.term(property: "Topics", is: "Service design") == "topics=\"Service design\"")
        #expect(FilterText.reading("topics=\"Service design\"")! == ("topics", "Service design", true))
        #expect(FilterText.reading("topics:des")! == ("topics", "des", false))
        #expect(FilterText.reading("-has:topics")! == ("topics", nil, true))
        #expect(FilterText.reading("#work") == nil)
        #expect(FilterText.reading("is:unread") == nil)
        #expect(FilterText.reading("-topics=Design") == nil)
        #expect(FilterText.label(of: "topics=\"Service design\"") == "Topics: Service design")
        #expect(FilterText.label(of: "-has:topics") == "Without topics")
    }

    @Test func aNewNoteTakesWhatItCan() {
        let list = FilterText.newNoteList(terms: ["topics=Housing", "status=draft", "status=idea", "#work", "-has:people", "@today"], folder: "Work")
        #expect(list.folders == ["Work"])
        #expect(list.tags == ["work"])
        #expect(list.conditions == [ListCondition("topics", .is, "Housing"), ListCondition("status", .is, "draft")])
    }

    /// Against an index: links and plain values alike, and only the value itself.
    @Test func findsTheValueItself() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Exact-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        for (name, text) in ["One": "topics:\n  - \"[[Management]]\"", "Two": "topics:\n  - \"[[Line management]]\"", "Three": "topics: management", "Four": "status: draft"] {
            try Data("---\n\(text)\n---\nText".utf8).write(to: root.appendingPathComponent(name + ".md"))
        }
        let index = try SearchIndex(url: nil)
        try await index.update(notes: VaultScanner.scan(root))
        func found(_ text: String) async throws -> Set<String> { Set(try await index.notes(matching: NoteQuery(filter(text).filters, sort: []))) }
        #expect(try await found("topics=Management") == ["One.md", "Three.md"])
        #expect(try await found("topics:Management") == ["One.md", "Two.md", "Three.md"])
        #expect(try await found("-has:topics") == ["Four.md"])
    }
}

struct GoodFiltersTests {
    private func property(_ name: String, _ values: [(String, Int)]) -> FilterFacets.Property {
        .init(name: name, noteCount: values.reduce(0) { $0 + $1.1 }, values: values.map { .init(value: $0.0, count: $0.1) })
    }

    private var facets: FilterFacets {
        FilterFacets(properties: [
            property("title", (0..<100).map { ("Title \($0)", 1) }),               // Each its own.
            property("type", [("Media", 99), ("Map", 1)]),                          // Nearly all one.
            property("format", [("Article", 70), ("Book", 25)]),
            property("topics", (0..<30).map { ("Topic \($0)", 3) }),
            property("published", [("2025", 50), ("2026", 45)]),                    // Numbers.
            property("read", [("2026-01-01", 40), ("2026-01-02", 40)]),             // Dates.
            property("team", [("Red", 3), ("Blue", 2)]),                            // Few have it.
            property("status", [("draft", 20), ("idea", 20)]),
        ])
    }

    @Test func manyHaveItAndItsValuesRepeatAndSplit() {
        #expect(facets.goodFilters(among: 100) == ["format", "topics", "status"])
        #expect(facets.goodFilters(among: 100, limit: 2) == ["format", "topics"])
        // Too few notes to be worth it.
        #expect(facets.goodFilters(among: 5).isEmpty)
    }

    @Test func thoseShownStayWhileTheyreAnyUse() {
        #expect(facets.goodFilters(among: 100, keeping: ["status", "topics"]) == ["status", "topics", "format"])
        #expect(facets.goodFilters(among: 100, keeping: ["team", "gone"]) == ["format", "topics", "status"])
    }
}

struct SidebarOrderTests {
    private let usual = ["everything", "recent", "saved:a", "folder:Blog", "folder:Work"]

    @Test func usualUntilDragged() {
        #expect(SidebarSettings().arranged(usual) == usual)
        #expect(SidebarSettings(order: ["folder:Work", "saved:a"]).arranged(["saved:a", "folder:Work"]) == ["folder:Work", "saved:a"])
    }

    @Test func draggedAboveAnotherOrToTheEnd() {
        var settings = SidebarSettings()
        let did1 = settings.moveAtTop("folder:Work", before: "saved:a", shown: usual)
        #expect(did1)
        #expect(settings.arranged(usual) == ["everything", "recent", "folder:Work", "saved:a", "folder:Blog"])
        let did2 = settings.moveAtTop("everything", before: nil, shown: settings.arranged(usual))
        #expect(did2)
        #expect(settings.arranged(usual) == ["recent", "folder:Work", "saved:a", "folder:Blog", "everything"])
        let did3 = settings.moveAtTop("gone", before: nil, shown: usual)
        #expect(!did3)
        // To where it is already.
        let did4 = settings.moveAtTop("recent", before: "folder:Work", shown: settings.arranged(usual))
        #expect(!did4)
    }

    @Test func aNewPlaceFollowsItsUsualNeighbour() {
        let settings = SidebarSettings(order: ["folder:Work", "folder:Blog", "recent"])
        #expect(settings.arranged(["recent", "folder:Blog", "folder:Food", "folder:Work"]) == ["folder:Work", "folder:Blog", "folder:Food", "recent"])
    }

    @Test func aHiddenPlaceKeepsItsPosition() {
        var settings = SidebarSettings(order: ["folder:Work", "recent", "folder:Blog", "everything"])
        settings.moveAtTop("everything", before: "folder:Work", shown: ["folder:Work", "folder:Blog", "everything"])
        #expect(settings.order == ["everything", "folder:Work", "recent", "folder:Blog"])
    }

    @Test func followsARenamedFolderAndIsKept() throws {
        var settings = SidebarSettings(order: ["pin:folder:Work/Old", "folder:Work", "folder:Workshop"])
        let did5 = settings.movingFolder("Work", to: "Job")
        #expect(did5)
        #expect(settings.order == ["pin:folder:Job/Old", "folder:Job", "folder:Workshop"])
        #expect(try SidebarSettings(json: settings.json()) == settings)
        // Nothing written until something's dragged.
        #expect(!String(decoding: try SidebarSettings().json(), as: UTF8.self).contains("order"))
    }
}
