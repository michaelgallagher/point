import Foundation
import Testing
@testable import IndexKit
@testable import VaultKit

/// A throwaway vault, indexed, for asking queries of.
private struct QueryVault {
    let root: URL
    let notes: [Note]
    let index: SearchIndex

    init(_ files: [String: String], modified: [String: String] = [:]) async throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("NoteQuery-\(UUID().uuidString)")
        for (path, text) in files {
            let url = root.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url)
            if let day = modified[path], let date = PropertyDate.parse(day)?.date {
                try FileManager.default.setAttributes([.modificationDate: date, .creationDate: date], ofItemAtPath: url.path)
            }
        }
        notes = try VaultScanner.scan(root)
        index = try SearchIndex(url: nil)
        try await index.update(notes: notes)
    }

    /// The titles a query finds, in its order.
    func titles(_ filters: [NoteQuery.Filter], sort: [NoteQuery.Sort] = [NoteQuery.Sort(.title)], now: Date = Date()) async throws -> [String] {
        let ids = try await index.notes(matching: NoteQuery(filters, sort: sort), now: now)
        let byID = Dictionary(uniqueKeysWithValues: notes.map { ($0.id, $0.title) })
        return ids.map { byID[$0]! }
    }

    func cleanUp() { try? FileManager.default.removeItem(at: root) }
}

struct NoteQueryTests {
    let files = [
        "Posts/Fonts.md": "---\nstatus: draft\nrating: 4\npublished: 2026-11-01\npeople:\n  - \"[[Sam Lee]]\"\ntags: [writing]\n---\nAbout type for low-vision readers.",
        "Posts/Search.md": "---\nstatus: Published\nrating: 10\npublished: 2026-10-20\n---\nHow search learns. #writing/tech",
        "Posts/Drafts/Tables.md": "---\nstatus: draft\nrating: 2.5\n---\nGrids over Markdown. Links to [[Fonts]].",
        "Meetings/Standup.md": "---\npeople: [\"[[Sam Lee]]\", \"[[Ann]]\"]\ndate: 2026-11-06T09:30\nstatus:\n---\nTalked about ![[diagram.png]].",
        "Inbox.md": "Nothing here but text about fonts.",
    ]

    @Test func equalsIgnoresCaseAndMatchesLinkedNames() async throws {
        let vault = try await QueryVault(files)
        defer { vault.cleanUp() }
        #expect(try await vault.titles([.property("status", .equals("DRAFT"))]) == ["Fonts", "Tables"])
        #expect(try await vault.titles([.property("Status", .equals("published"))]) == ["Search"])
        #expect(try await vault.titles([.property("people", .equals("Sam Lee"))]) == ["Fonts", "Standup"])
        #expect(try await vault.titles([.property("people", .equals("[[ann]]"))]) == ["Standup"])
    }

    @Test func existsMissingAndEmpty() async throws {
        let vault = try await QueryVault(files)
        defer { vault.cleanUp() }
        #expect(try await vault.titles([.property("status", .exists)]) == ["Fonts", "Search", "Standup", "Tables"])
        #expect(try await vault.titles([.property("status", .missing)]) == ["Inbox"])
        #expect(try await vault.titles([.property("status", .empty)]) == ["Standup"])
    }

    @Test func numbersCompareAsNumbers() async throws {
        let vault = try await QueryVault(files)
        defer { vault.cleanUp() }
        // As text, "10" < "4"; as numbers it isn't.
        #expect(try await vault.titles([.property("rating", .greater("3"))]) == ["Fonts", "Search"])
        #expect(try await vault.titles([.property("rating", .lessOrEqual("4"))]) == ["Fonts", "Tables"])
        #expect(try await vault.titles([.property("rating", .exists)], sort: [NoteQuery.Sort(.property("rating"), descending: true)])
                == ["Search", "Fonts", "Tables"])
    }

    @Test func aNoteWithNoDateHasTheDayItsNameStartsWith() async throws {
        let vault = try await QueryVault([
            "2026-11-03 - Planning.md": "---\ntype: Meeting\n---\nNo date.",
            "2026-11-04-review.md": "---\ntype: Meeting\ndate:\n---\nAn empty one.",
            "2026-11-05.md": "No properties at all.",
            "2026-11-01 - Moved.md": "---\ndate: 2026-11-10\n---\nWhat it says wins.",
            "2026-11-02 - Later.md": "---\ndate: to be decided\n---\nSo does this, though it's no date.",
            "2026-13-40 - Odd.md": "Not a day.",
            "Plan for 2026-11-04.md": "Not at the start.",
        ])
        defer { vault.cleanUp() }
        func ids(_ filters: [NoteQuery.Filter], descending: Bool = false) async throws -> [String] {
            try await vault.index.notes(matching: NoteQuery(filters, sort: [NoteQuery.Sort(.property("date"), descending: descending)]))
        }
        #expect(try await ids([.property("Date", .less("2026-11-05"))]) == ["2026-11-03 - Planning.md", "2026-11-04-review.md"])
        #expect(try await ids([.property("date", .equals("2026-11-05"))]) == ["2026-11-05.md"])
        #expect(try await ids([], descending: true).prefix(4)
                == ["2026-11-01 - Moved.md", "2026-11-05.md", "2026-11-04-review.md", "2026-11-03 - Planning.md"])
        #expect(try await vault.index.propertyValues(["date"], of: ["2026-11-03 - Planning.md", "2026-11-01 - Moved.md"])
                == ["2026-11-03 - Planning.md": ["date": ["2026-11-03"]], "2026-11-01 - Moved.md": ["date": ["2026-11-10"]]])
        // The note itself still has none, and what notes give is only what they say.
        #expect(try await Set(ids([.property("date", .exists)])) == ["2026-11-04-review.md", "2026-11-01 - Moved.md", "2026-11-02 - Later.md"])
        #expect(try await ids([.property("date", .empty)]) == ["2026-11-04-review.md"])
        #expect(try await Set(ids([.property("date", .missing)]))
                == ["2026-11-03 - Planning.md", "2026-11-05.md", "2026-13-40 - Odd.md", "Plan for 2026-11-04.md"])
        #expect(try await Set(vault.index.values(ofProperty: "date").map(\.value)) == ["2026-11-10", "to be decided"])
        #expect(try await vault.index.propertyValues()["date"]?.count == 2)
        #expect(try await vault.index.propertySummaries().first { $0.name == "date" }?.valueCount == 2)
    }

    @Test func recallFindsAnEarlierMeetingWithNoDate() async throws {
        let vault = try await QueryVault([
            "2026-11-03 - Sam Lee.md": "---\ntype: Meeting\npeople: [\"[[Sam Lee]]\"]\n---\n",
            "2026-11-20 - Sam Lee.md": "---\ntype: Meeting\npeople: [\"[[Sam Lee]]\"]\n---\n",
        ])
        defer { vault.cleanUp() }
        let open = Frontmatter.parse("---\ntype: Meeting\ndate: 2026-11-10\npeople: [\"[[Sam Lee]]\"]\n---\n")
        let recall = try #require(Recall(frontmatter: open, name: "2026-11-10 - Sam Lee"))
        #expect(try await vault.index.notes(matching: recall.query) == ["2026-11-03 - Sam Lee.md"])
        let last = try #require(RecallLastTime(frontmatter: open, name: "2026-11-10 - Sam Lee")?.query)
        #expect(try await vault.index.notes(matching: last) == ["2026-11-03 - Sam Lee.md"])
    }

    @Test func datesCompareAsDatesAndWholeDays() async throws {
        let vault = try await QueryVault(files)
        defer { vault.cleanUp() }
        #expect(try await vault.titles([.property("published", .less("2026-11-01"))]) == ["Search"])
        #expect(try await vault.titles([.property("published", .lessOrEqual("2026-11-01"))]) == ["Fonts", "Search"])
        #expect(try await vault.titles([.property("published", .greater("2026-10-20"))]) == ["Fonts"])
        // A date with a time is within its day.
        #expect(try await vault.titles([.property("date", .lessOrEqual("2026-11-06"))]) == ["Standup"])
        let now = PropertyDate.parse("2026-11-06T18:00")!.date
        #expect(try await vault.titles([.property("published", .withinLastDays(7))], now: now) == ["Fonts"])
        #expect(try await vault.titles([.property("date", .withinLastDays(1))], now: now) == ["Standup"])
        #expect(try await vault.titles([.property("published", .withinNextDays(30))], now: PropertyDate.parse("2026-10-25")!.date) == ["Fonts"])
    }

    @Test func sortsByPropertyWithMissingLast() async throws {
        let vault = try await QueryVault(files)
        defer { vault.cleanUp() }
        #expect(try await vault.titles([.folder("Posts")], sort: [NoteQuery.Sort(.property("published"))]) == ["Search", "Fonts", "Tables"])
        #expect(try await vault.titles([.folder("Posts")], sort: [NoteQuery.Sort(.property("published"), descending: true)]) == ["Fonts", "Search", "Tables"])
    }

    @Test func foldersTagsLinksAndText() async throws {
        let vault = try await QueryVault(files)
        defer { vault.cleanUp() }
        #expect(try await vault.titles([.folder("Posts")]) == ["Fonts", "Search", "Tables"])
        #expect(try await vault.titles([.folder("Posts", includingSubfolders: false)]) == ["Fonts", "Search"])
        #expect(try await vault.titles([.folder("")]) == ["Inbox"])
        #expect(try await vault.titles([.tag("writing")]) == ["Fonts", "Search"])
        #expect(try await vault.titles([.tag("#writing/tech")]) == ["Search"])
        #expect(try await vault.titles([.linksTo("Fonts")]) == ["Tables"])
        #expect(try await vault.titles([.linksTo("[[Sam Lee]]")]) == ["Fonts", "Standup"])
        #expect(try await vault.titles([.text("font")]) == ["Fonts", "Inbox", "Tables"]) // Tables links to [[Fonts]].
    }

    @Test func combinesFilters() async throws {
        let vault = try await QueryVault(files)
        defer { vault.cleanUp() }
        #expect(try await vault.titles([.folder("Posts"), .not(.property("status", .equals("draft")))]) == ["Search"])
        #expect(try await vault.titles([.any([.tag("writing"), .property("people", .equals("Ann"))])]) == ["Fonts", "Search", "Standup"])
        #expect(try await vault.titles([.all([])]) == ["Fonts", "Inbox", "Search", "Standup", "Tables"])
        #expect(try await vault.titles([.any([])]) == [])
    }

    @Test func fieldsOfTheNote() async throws {
        let vault = try await QueryVault(["Old.md": "a", "New.md": "b", "Projects/Mid.md": "c"],
                                         modified: ["Old.md": "2026-01-01", "New.md": "2026-11-05", "Projects/Mid.md": "2026-06-01"])
        defer { vault.cleanUp() }
        let now = PropertyDate.parse("2026-11-06T12:00")!.date
        #expect(try await vault.titles([.field(.modified, .withinLastDays(7))], now: now) == ["New"])
        #expect(try await vault.titles([.field(.modified, .equals("2026-06-01"))]) == ["Mid"])
        #expect(try await vault.titles([], sort: [NoteQuery.Sort(.modified, descending: true)]) == ["New", "Mid", "Old"])
        #expect(try await vault.titles([.field(.title, .contains("ol"))]) == ["Old"])
        #expect(try await vault.titles([.field(.folder, .equals("projects"))]) == ["Mid"])
    }

    @Test func likeWildcardsAreLiteral() async throws {
        let vault = try await QueryVault(["A.md": "---\ncode: 100%\n---\n", "B.md": "---\ncode: 1000\n---\n", "C.md": "---\ncode: a_b\n---\n"])
        defer { vault.cleanUp() }
        #expect(try await vault.titles([.property("code", .contains("0%"))]) == ["A"])
        #expect(try await vault.titles([.property("code", .contains("_"))]) == ["C"])
    }

    @Test func countsAndLimits() async throws {
        let vault = try await QueryVault(files)
        defer { vault.cleanUp() }
        #expect(try await vault.index.count(matching: NoteQuery([.property("status", .exists)])) == 4)
        #expect(try await vault.index.notes(matching: NoteQuery([], sort: [NoteQuery.Sort(.title)], limit: 2)).count == 2)
    }

    @Test func summarisesProperties() async throws {
        let vault = try await QueryVault(files.merging(["Other.md": "---\nStatus: draft\n---\n"]) { a, _ in a })
        defer { vault.cleanUp() }
        let summaries = try await vault.index.propertySummaries()
        let status = try #require(summaries.first { $0.id == "status" })
        #expect(status.name == "status")
        #expect(status.otherSpellings == ["Status"])
        #expect(status.noteCount == 5)
        #expect(status.distinctValues == 2) // draft and Published; "Draft" once more is the same.
        let rating = try #require(summaries.first { $0.id == "rating" })
        #expect(rating.numberValues == 3 && rating.valueCount == 3)
        let people = try #require(summaries.first { $0.id == "people" })
        #expect(people.linkValues == 3 && people.listCount == 2)
        #expect(try await vault.index.values(ofProperty: "STATUS").map(\.value) == ["draft", "Published"])
        #expect(try await vault.index.values(ofProperty: "status").first?.count == 3)
    }

    @Test func linksHaveKinds() async throws {
        let vault = try await QueryVault(files)
        defer { vault.cleanUp() }
        let toSam = try await vault.index.linking(to: "Sam Lee")
        #expect(Set(toSam.map(\.kind)) == [.property])
        #expect(Set(toSam.compactMap(\.property)) == ["people"])
        #expect(try await vault.index.linking(to: "diagram.png").map(\.kind) == [.embed])
        #expect(try await vault.index.linking(to: "Fonts").map(\.kind) == [.text])
    }

    @Test func roundTripsAsJSON() throws {
        let query = NoteQuery([.folder("Posts"), .not(.property("status", .equals("draft"))), .any([.tag("a"), .field(.modified, .withinLastDays(7))])],
                              sort: [NoteQuery.Sort(.property("published"), descending: true)], limit: 20)
        let data = try JSONEncoder().encode(query)
        #expect(try JSONDecoder().decode(NoteQuery.self, from: data) == query)
    }

    @Test func pickedNotesRoundTripAndOldQueriesStillRead() throws {
        let picked = NoteQuery([.any([])], sort: [], picked: ["[[Week]]"])
        #expect(try JSONDecoder().decode(NoteQuery.self, from: JSONEncoder().encode(picked)) == picked)
        // Saved before there were picked notes.
        let old = #"{"filters":[],"sort":[{"key":{"field":{"_0":"title"}},"descending":false}]}"#
        #expect(try JSONDecoder().decode(NoteQuery.self, from: Data(old.utf8)) == NoteQuery([], sort: [NoteQuery.Sort(.title)]))
        // Not written when there are none, so a query without them saves as it did.
        #expect(!String(decoding: try JSONEncoder().encode(NoteQuery()), as: UTF8.self).contains("picked"))
    }
}

/// The filter field's words and terms (`FilterText`), read and then asked of an index.
struct FilterTextTests {
    @Test func valuesOfOnePropertyAreEitherAndDifferentPropertiesBoth() {
        let text = FilterText("status:draft status:idea topics:design -status:dropped #a tag:b published>2020", isProperty: { ["status", "topics", "published"].contains($0) })
        #expect(text.filters.count == 5)
        guard case .any(let statuses) = text.filters[0], case .any(let tags) = text.filters[3] else {
            Issue.record("expected either-or for status and tags: \(text.filters)"); return
        }
        #expect(statuses.count == 2 && tags.count == 2)
        if case .not = text.filters[2] {} else { Issue.record("expected the negated status on its own") }
    }

    let properties: Set<String> = ["status", "rating", "published", "people", "topics"]
    func read(_ text: String, now: Date = Date()) -> FilterText {
        FilterText(text, now: now) { properties.contains($0.lowercased()) }
    }

    @Test func plainWordsStayATitleMatch() {
        let filter = read("  service   design ")
        #expect(filter.words == "service design")
        #expect(!filter.hasTerms)
        #expect(filter.matchesTitle("Service Design notes"))
        #expect(!filter.matchesTitle("Design of services"))
        // A colon after a word that isn't a property is just text.
        #expect(read("Re: plans").words == "Re: plans")
        #expect(read("10:30 standup").words == "10:30 standup")
        #expect(read("\"org design\"").words == "org design")
    }

    @Test func plainWordsAreLookedForInTheTextToo() {
        #expect(read("service design").text == .text("service design"))
        #expect(read("\"org design\" #work").text == .text("\"org design\""))
        #expect(read("#work").text == nil)
        // A letter on its own starts a word in nearly every note.
        #expect(read("a").text == nil)
        #expect(read("service design").isInTitle("Design of services"))
        #expect(read("cafe").isInTitle("Café notes"))
        #expect(!read("service design").isInTitle("Design of things"))
    }

    @Test func wordsStackAsTerms() {
        #expect(FilterText.term(words: "  TPP ") == "TPP")
        #expect(FilterText.term(words: "service  design") == "service design")
        #expect(FilterText.term(words: "10:30 standup") == "\"10:30 standup\"")
        #expect(FilterText.term(words: "\"org des") == "\"org des\"")
        #expect(FilterText.term(words: " - ") == nil)
        // Kept with what's typed next, every word is wanted.
        #expect(read("TPP service design").text == .text("TPP service design"))
        #expect(FilterText.label(of: "service design") == "service design")
        #expect(FilterText.label(of: "\"10:30 standup\"") == "\"10:30 standup\"")
        // Left out: several words, together.
        #expect(FilterText.toggled("TPP") == "-TPP")
        #expect(FilterText.toggled("service design") == "-\"service design\"")
        #expect(FilterText.label(of: "-\"service design\"") == "Not service design")
        #expect(read("-TPP care").filters == [.not(.text("TPP"))])
        #expect(read("-TPP care").words == "care")
        #expect(read("Plans - draft").words == "Plans - draft")
    }

    @Test func suggestsForTheLastWordsTogether() {
        func phrases(_ text: String) -> [String] { FilterText.phrases(endingIn: text).map(\.phrase) }
        #expect(phrases("service design") == ["service design", "design"])
        #expect(phrases("line ") == ["line"])
        #expect(phrases("#work service des") == ["service des", "des"])
        #expect(phrases("service #wo") == [])
        #expect(phrases("") == [])
        #expect(FilterText.phrases(endingIn: "about line man").map(\.words) == [3, 2, 1])
        #expect(FilterText.rank("AI", typed: "ai") == 0)
        #expect(FilterText.rank("Service design", typed: "service des") == 1)
        #expect(FilterText.rank("NHS service design", typed: "service") == 2)
        #expect(FilterText.rank("Line management", typed: "management line") == 4)
        #expect(FilterText.rank("Line management", typed: "management land") == nil)
    }

    @Test func readsTerms() {
        #expect(read("#writing").filters == [.tag("writing")])
        #expect(read("-#draft").filters == [.not(.tag("draft"))])
        #expect(read("status:draft").filters == [.property("status", .contains("draft"))])
        #expect(read("topics:\"service design\" fonts").filters == [.property("topics", .contains("service design"))])
        #expect(read("topics:\"service design\" fonts").words == "fonts")
        #expect(read("rating>3").filters == [.property("rating", .greater("3"))])
        #expect(read("published<2026-11-01").filters == [.property("published", .less("2026-11-01"))])
        #expect(read("in:Posts").filters == [.folder("Posts")])
        #expect(read("title:fonts").filters == [.field(.title, .contains("fonts"))])
        #expect(read("has:status").filters == [.all([.property("status", .exists), .not(.property("status", .empty))])])
        #expect(read("is:unread").unread == true)
        #expect(read("is:read").unread == false)
        #expect(read("-is:unread").unread == false)
        #expect(read("@7d").filters == [.field(.modified, .withinLastDays(7))])
        #expect(read("@nonsense").words == "@nonsense")
    }

    @Test func halfTypedTermsAreLeftOut() {
        for text in ["#", "status:", "has:", "is:", "is:un", "@", "-"] {
            let filter = read(text)
            #expect(filter.filters.isEmpty, "\(text)")
            #expect(filter.unread == nil, "\(text)")
            #expect(text == "-" ? filter.words == "-" : filter.words.isEmpty, "\(text)")
        }
    }

    @Test func termsFindNotesInTheIndex() async throws {
        let vault = try await QueryVault(NoteQueryTests().files, modified: ["Inbox.md": "2026-11-18", "Posts/Fonts.md": "2026-11-10"])
        defer { vault.cleanUp() }
        let now = PropertyDate.parse("2026-11-19T12:00")!.date
        func titles(_ text: String) async throws -> [String] { try await vault.titles(read(text, now: now).filters, now: now) }
        #expect(try await titles("#writing") == ["Fonts", "Search"])
        #expect(try await titles("status:draft") == ["Fonts", "Tables"])
        #expect(try await titles("status:draft -in:Posts/Drafts") == ["Fonts"])
        #expect(try await titles("people:sam") == ["Fonts", "Standup"])
        #expect(try await titles("rating>3") == ["Fonts", "Search"])
        #expect(try await titles("has:status") == ["Fonts", "Search", "Tables"])
        #expect(try await titles("-has:status") == ["Inbox", "Standup"])
        #expect(try await titles("@yesterday") == ["Inbox"])
        #expect(try await titles("@thismonth -in:Posts/Drafts -in:Posts/Search").contains("Fonts"))
    }
}

struct FilterTokenTests {
    let isProperty: (String) -> Bool = { ["topics", "status"].contains($0.lowercased()) }

    @Test func typedTermsBecomeTokensOnceFinished() {
        var split = FilterText.splitting("#work design topics:ser", finished: false, isProperty: isProperty)
        #expect(split.terms == ["#work"])
        #expect(split.rest == "design topics:ser")
        split = FilterText.splitting("#work design topics:service ", finished: false, isProperty: isProperty)
        #expect(split.terms == ["#work", "topics:service"])
        #expect(split.rest == "design ")
        split = FilterText.splitting("topics:\"service design\"", finished: true, isProperty: isProperty)
        #expect(split.terms == ["topics:\"service design\""])
        #expect(split.rest == "")
        // Half typed, and a colon in a title, stay text.
        #expect(FilterText.splitting("topics: Re:plans ", finished: true, isProperty: isProperty).terms.isEmpty)
    }

    @Test func termsAreWrittenAndLabelled() {
        #expect(FilterText.term(property: "Topics", value: "Service design") == "topics:\"Service design\"")
        #expect(FilterText.term(tag: "#work") == "#work")
        #expect(FilterText.toggled("#work") == "-#work")
        #expect(FilterText.toggled("-#work") == "#work")
        #expect(FilterText.label(of: "topics:\"Service design\"") == "Topics: Service design")
        #expect(FilterText.label(of: "-status:draft") == "Status: not draft")
        #expect(FilterText.label(of: "-#draft") == "Not #draft")
        #expect(FilterText.label(of: "has:read") == "Has read")
        #expect(FilterText.label(of: "-has:read") == "Without read")
        #expect(FilterText.label(of: "is:unread") == "Unread")
        #expect(FilterText.label(of: "-is:unread") == "Read")
        #expect(FilterText.label(of: "@thisweek") == "Edited this week")
        #expect(FilterText.label(of: "@7d") == "Edited in the last 7 days")
        #expect(FilterText.label(of: "published>2020") == "Published after 2020")
        #expect(FilterText.label(of: "-in:Archive") == "Not in Archive")
    }

    @Test func facetsCountTheGivenNotes() async throws {
        let vault = try await QueryVault(NoteQueryTests().files)
        defer { vault.cleanUp() }
        let all = try await vault.index.facets(of: nil)
        #expect(all.property("people")?.values.first == FilterFacets.Value(value: "Sam Lee", count: 2))
        #expect(all.property("status")?.noteCount == 4)
        #expect(all.property("status")?.values.map(\.value) == ["draft", "Published"])
        #expect(all.tags.map(\.value).contains("writing"))
        let posts = try await vault.index.facets(of: ["Posts/Search.md", "Posts/Drafts/Tables.md"])
        #expect(posts.property("people") == nil)
        #expect(posts.property("status")?.values == [FilterFacets.Value(value: "draft", count: 1), FilterFacets.Value(value: "Published", count: 1)])
        // One property on its own is the same as among them all.
        for (ids, whole) in [(nil, all), (["Posts/Search.md", "Posts/Drafts/Tables.md"], posts)] as [([String]?, FilterFacets)] {
            for property in whole.properties {
                #expect(try await vault.index.facets(of: ids, only: property.name.uppercased()) == FilterFacets(properties: [property]))
            }
        }
    }
}
