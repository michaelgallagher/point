import Foundation
import Testing
@testable import IndexKit
@testable import VaultKit

struct ListDefinitionTests {
    @Test func readsHowACollectionGroupsAndHowFarBackItGoes() throws {
        let text = "---\nlist-where:\n  - topics is [[Work]]\nlist-group: people\nlist-recent: 6 months\nlist-sort: date created descending\n---\n"
        let list = try #require(ListDefinition(frontmatter: Frontmatter.parse(text)))
        #expect(list.group == "people")
        #expect(list.recent == .days(180))
        #expect(list.olderBy == .created)
        let now = Date(timeIntervalSince1970: 1_000_000_000)
        #expect(list.recent.cutoff(from: now) == now.addingTimeInterval(-180 * 86_400))
        #expect(ListDefinition.Recent(parsing: "all") == .all)
        #expect(ListDefinition.Recent.all.cutoff(from: now) == nil)
        #expect(ListDefinition.Recent(parsing: "2 weeks") == .days(14))
        #expect(ListDefinition.Recent(parsing: "1 year") == .days(365))
        #expect(ListDefinition.Recent(parsing: "soon") == nil)
        // Unset: none folded, unless what shows it says otherwise (Inbox, 3 months).
        let plain = try #require(ListDefinition(frontmatter: Frontmatter.parse("---\nlist-where:\n  - type is Book\n---\n")))
        #expect(plain.recent == .standard && plain.group == nil && plain.olderBy == .modified)
        #expect(plain.recent.cutoff(from: now) == nil)
        #expect(plain.recent.cutoff(from: now, standard: 90) == now.addingTimeInterval(-90 * 86_400))
        // Written back as it's read.
        #expect(ListDefinition.Recent.days(90).written == "3 months" && ListDefinition.Recent.days(14).written == "2 weeks")
        #expect(ListDefinition.Recent.days(365).written == "1 year" && ListDefinition.Recent.all.written == "all")
    }

    @Test func readsConditionsWrittenInWords() {
        let cases: [(String, ListCondition?)] = [
            ("format is Book", ListCondition("format", .is, "Book")),
            ("format is not Book", ListCondition("format", .isNot, "Book")),
            ("read is empty", ListCondition("read", .isEmpty)),
            ("read is set", ListCondition("read", .isSet)),
            ("read is not set", ListCondition("read", .isNotSet)),
            ("title contains service design", ListCondition("title", .contains, "service design")),
            ("rating > 3", ListCondition("rating", .greater, "3")),
            ("published before 2020", ListCondition("published", .before, "2020")),
            ("date edited in last 7 days", ListCondition("date edited", .inLastDays, "7")),
            ("links to [[Service design]]", ListCondition("", .linksTo, "[[Service design]]")),
            ("has words org design", ListCondition("", .hasWords, "org design")),
            ("Reading status is In progress", ListCondition("Reading status", .is, "In progress")),
            ("read in last 3 months", ListCondition("read", .inLastDays, "3 months")),
            ("read in next 1 week", ListCondition("read", .inNextDays, "1 weeks")),
            ("read between 2024-03-01 and 2025-06-30", ListCondition("read", .between, "2024-03-01 and 2025-06-30")),
            ("read is this year", ListCondition("read", .thisPeriod, "year")),
            ("status is this one", ListCondition("status", .is, "this one")),
            ("read between 2024", nil),
            ("nonsense", nil),
            ("format is", nil),
        ]
        for (line, expected) in cases {
            #expect(ListCondition(parsing: line) == expected, "\(line)")
            if let expected { #expect(expected.written == line, "\(line)") }
        }
    }

    @Test func periodsAreCountedFromToday() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        let now = ISO8601DateFormatter().date(from: "2026-11-06T12:00:00Z")!
        let year = ListCondition("read", .thisPeriod, "year").filter(now: now, calendar: calendar)
        #expect(year == .all([.property("read", .greaterOrEqual("2026-01-01")), .property("read", .lessOrEqual("2026-12-31"))]))
        let months = ListCondition("read", .inLastDays, "3 months").filter(now: now, calendar: calendar)
        #expect(months == .property("read", .withinLastDays(92)))
        #expect(ListCondition("date edited", .inLastDays, "7").filter(now: now, calendar: calendar) == .field(.modified, .withinLastDays(7)))
    }

    @Test func readsAListFromItsProperties() throws {
        let text = "---\ntitle: Books\nlist-from: \"[[Sources]]\"\nlist-tags: [reading]\nlist-where:\n  - format is Book\n  - read is empty\nlist-sort: published descending\nlist-show: [author, published]\n---\n"
        let list = try #require(ListDefinition(frontmatter: Frontmatter.parse(text)))
        #expect(list.folders == ["Sources"])
        #expect(list.tags == ["reading"])
        #expect(list.conditions.map(\.written) == ["format is Book", "read is empty"])
        #expect(list.sort == [NoteQuery.Sort(.property("published"), descending: true)])
        #expect(list.columns == ["author", "published"])
        #expect(ListDefinition(frontmatter: Frontmatter.parse("---\ntitle: Not a list\n---\n")) == nil)
        // Written back as it reads.
        #expect(list.properties.map(\.key) == ["list-from", "list-tags", "list-where", "list-sort", "list-show"])
        #expect(list.properties[3].values == ["published descending"])
    }

    @Test func readsNotesPickedByHand() throws {
        let text = "---\nlist-notes:\n  - \"[[Rent review]]\"\n  - \"[[Work/Plans|plans]]\"\n---\n"
        let list = try #require(ListDefinition(frontmatter: Frontmatter.parse(text)))
        #expect(list.notes == ["[[Rent review]]", "[[Work/Plans|plans]]"])
        #expect(!list.hasQuery)
        #expect(list.properties.map(\.key) == ["list-notes"])
        // Picked notes alone list just those, not every note.
        #expect(list.query.filters == [.any([])])
        #expect(list.query.picked == list.notes)
        // An empty `list-where` isn't added to keep it a list: its picked notes do that.
        #expect(list.propertyChanges(over: Frontmatter.parse(text)).isEmpty)
        // Shown in the properties view, as links, unlike a list's other properties.
        #expect(!ListDefinition.isShownAsList("list-notes"))
        #expect(ListDefinition.isShownAsList("list-where"))
        // In a block too.
        #expect(ListDefinition(block: "notes:\n  - \"[[Rent review]]\"\n")?.notes == ["[[Rent review]]"])
        #expect(NoteQuery.pickedPath("[[Work/Plans|plans]]") == "Work/Plans")
        #expect(NoteQuery.pickedPath("[[Rent review#Next time]]") == "Rent review")
        #expect(NoteQuery.pickedPath("Rent review.md") == "Rent review")
    }

    @Test func listsPickedNotesFirstThenItsQuery() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Picked-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let files = [
            "Housing/Rent.md": "---\ntopics: Housing\n---\n",
            "Housing/Repairs.md": "---\ntopics: Housing\n---\n",
            "Work/Plans.md": "",
            "Home/Plans.md": "",
            "Week.md": "",
            "Weekly 100%.md": "",
            "Unpicked.md": "",
        ]
        for (path, text) in files {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        let index = try SearchIndex(url: nil)
        _ = try await index.update(notes: try VaultScanner.scan(root))
        // Just the picked ones, in their order, whatever the sort; a name in any case, once.
        let now = ListDefinition(sort: [NoteQuery.Sort(.title)], notes: ["[[week]]", "[[Work/Plans]]", "[[Rent]]", "[[Week]]", "[[Gone]]"])
        #expect(try await index.notes(matching: now.query) == ["Week.md", "Work/Plans.md", "Housing/Rent.md"])
        // A name alone is the note of that name in any folder; `%` and `_` are taken literally.
        #expect(try await index.notes(matching: ListDefinition(sort: [NoteQuery.Sort(.folder)], notes: ["Plans"]).query) == ["Home/Plans.md", "Work/Plans.md"])
        #expect(try await index.notes(matching: ListDefinition(notes: ["Weekly 100%"]).query) == ["Weekly 100%.md"])
        #expect(try await index.notes(matching: ListDefinition(notes: ["Week%"]).query).isEmpty)
        // With a query: picked first, then what it finds, in its sort, each note once.
        let housing = ListDefinition(conditions: [ListCondition("topics", .is, "Housing")], sort: [NoteQuery.Sort(.title)],
                                     notes: ["[[Repairs]]", "[[Week]]"])
        #expect(try await index.notes(matching: housing.query) == ["Housing/Repairs.md", "Week.md", "Housing/Rent.md"])
        #expect(try await index.count(matching: housing.query) == 3)
        // Found as a list note.
        let listRoot = root.appendingPathComponent("Now.md")
        try Data("---\nlist-notes: [\"[[Week]]\"]\n---\n".utf8).write(to: listRoot)
        _ = try await index.update(notes: try VaultScanner.scan(root))
        #expect(try await index.listNotes() == ["Now.md"])
    }

    @Test func findsItsNotesInTheIndex() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("Lists-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: root) }
        let files = [
            "Sources/Dune.md": "---\nformat: Book\nauthor: Frank Herbert\npublished: 1965\ntags: [reading]\n---\n",
            "Sources/Talk.md": "---\nformat: Video\npublished: 2021\ntags: [reading]\n---\n",
            "Sources/Read already.md": "---\nformat: Book\nread: 2024-01-01\npublished: 2001\ntags: [reading]\n---\n",
            "Elsewhere/Book.md": "---\nformat: Book\ntags: [reading]\n---\n",
            "Sources/Blank read.md": "---\nformat: Book\nread:\npublished: 1970\ntags: [reading]\n---\n",
        ]
        for (path, text) in files {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
        }
        let index = try SearchIndex(url: nil)
        _ = try await index.update(notes: try VaultScanner.scan(root))
        let list = ListDefinition(folders: ["Sources"], tags: ["reading"],
                                  conditions: [ListCondition("format", .is, "Book"), ListCondition("read", .isNotSet)],
                                  sort: [NoteQuery.Sort(.property("published"), descending: true)], columns: ["author"])
        // A blank `read:` is no value.
        #expect(try await index.notes(matching: list.query) == ["Sources/Blank read.md", "Sources/Dune.md"])
        let any = ListDefinition(folders: ["Sources"], conditions: [ListCondition("format", .is, "Video"), ListCondition("read", .isSet)], matchesAny: true,
                                 sort: [NoteQuery.Sort(.property("published"), descending: true)])
        // Any: in the folder, or meeting either condition.
        #expect(try await index.notes(matching: any.query) == ["Sources/Talk.md", "Sources/Read already.md", "Sources/Blank read.md", "Sources/Dune.md"])
        // Any: a folder is one of the things a note can meet.
        let anyWithTag = ListDefinition(folders: ["Elsewhere"], conditions: [ListCondition("format", .is, "Video")], matchesAny: true,
                                        sort: [NoteQuery.Sort(.title)])
        #expect(try await index.notes(matching: anyWithTag.query) == ["Sources/Talk.md", "Elsewhere/Book.md"].sorted { $0.split(separator: "/").last! < $1.split(separator: "/").last! })
        let between = ListDefinition(conditions: [ListCondition("read", .between, "2023-12-01 and 2024-01-01")])
        #expect(try await index.notes(matching: between.query) == ["Sources/Read already.md"])
        let before = ListDefinition(conditions: [ListCondition("read", .between, "2023-01-01 and 2023-12-31")])
        #expect(try await index.notes(matching: before.query).isEmpty)
        let notElsewhere = ListDefinition(conditions: [ListCondition("format", .is, "Book"), ListCondition("folder", .isNot, "Elsewhere")])
        #expect(try await index.notes(matching: notElsewhere.query).count == 3)
        let notTagged = ListDefinition(conditions: [ListCondition("tag", .isNot, "reading")])
        #expect(try await index.notes(matching: notTagged.query).isEmpty)
        let readOnes = ListDefinition(folders: ["Sources"], conditions: [ListCondition("read", .isSet)])
        #expect(try await index.notes(matching: readOnes.query) == ["Sources/Read already.md"])
        let notBooks = ListDefinition(folders: ["Sources"], conditions: [ListCondition("format", .isNot, "Book")])
        #expect(try await index.notes(matching: notBooks.query) == ["Sources/Talk.md"])
        let values = try await index.propertyValues(["Author", "published"], of: ["Sources/Dune.md"])
        #expect(values["Sources/Dune.md"]?["author"] == ["Frank Herbert"])
        #expect(values["Sources/Dune.md"]?["published"] == ["1965"])
        // Every note's first value of some properties, for lists' rows: a blank `read:` is none.
        let first = try await index.firstValues(of: ["format", "Read"])
        #expect(first["Sources/Read already.md"] == ["format": "Book", "read": "2024-01-01"])
        #expect(first["Sources/Blank read.md"] == ["format": "Book"])
        #expect(first["Sources/Talk.md"]?["format"] == "Video")
    }
}
