import Foundation
import Testing
@testable import IndexKit
import VaultKit

struct NoteFilteringTests {
    private static let tree: TopicTree = {
        var tree = TopicTree()
        for (name, parent) in [("cooking", "food"), ("baking", "cooking"), ("bread", "baking"), ("soup", "cooking")] { tree.put(name, in: parent) }
        return tree
    }()

    private static let files: [String: (tags: [String], status: String?)] = [
        "Kitchen/Rye.md": (["bread", "winter"], "draft"),
        "Kitchen/Rolls.md": (["bread"], "done"),
        "Kitchen/Cakes/Sponge.md": (["baking"], "draft"),
        "Kitchen/Cakes/Broth.md": (["soup", "winter"], "done"),
        "Kitchen/Cakes/Market.md": (["food"], nil),
        "Kitchen/Plain.md": ([], nil),
        "Kitchenware/Pans.md": (["bread"], "draft"),
    ]

    private struct Kitchen {
        let index: SearchIndex
        var filtering: NoteFiltering

        init(_ terms: [String] = [], typed: String = "", folder: String = "Kitchen") async throws {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("NoteFiltering-\(UUID().uuidString)")
            defer { try? FileManager.default.removeItem(at: root) }
            for (path, note) in NoteFilteringTests.files {
                let url = root.appendingPathComponent(path)
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                var text = "---\ntags: [\(note.tags.joined(separator: ", "))]\n" + (note.status.map { "status: \($0)\n" } ?? "") + "---\n"
                if note.tags.isEmpty { text = "Flour and water." }
                try Data(text.utf8).write(to: url)
            }
            let notes = try VaultScanner.scan(root)
            index = try SearchIndex(url: nil)
            try await index.update(notes: notes)
            filtering = NoteFiltering(notes: notes.inside(folder), terms: FilterTerms(terms), typed: typed, tagsByNote: NoteFilteringTests.files.mapValues(\.tags),
                                      vocabulary: FilterVocabulary(properties: ["tags", "status"], tree: NoteFilteringTests.tree))
        }

        func titles() async -> [String]? { await filtering.left(in: index)?.map(\.title).sorted() }

        func rows(_ property: String) async -> [String]? {
            await filtering.choices(of: property, in: index)?.rows(besides: filtering.terms, tree: NoteFilteringTests.tree).map { "\($0.label) \($0.count)" }
        }
    }

    @Test func looksInTheFoldersInside() async throws {
        #expect(try await Kitchen().titles() == ["Broth", "Market", "Plain", "Rolls", "Rye", "Sponge"])
        #expect(try await Kitchen(folder: "Kitchen/Cakes").titles() == ["Broth", "Market", "Sponge"])
        #expect(try await Kitchen(folder: "").titles()?.count == 7)
    }

    @Test func findsWhatMeetsTheTerms() async throws {
        #expect(try await Kitchen(["tags=baking"]).titles() == ["Rolls", "Rye", "Sponge"])
        #expect(try await Kitchen(["tags=baking", "status=draft"]).titles() == ["Rye", "Sponge"])
        #expect(try await Kitchen(["tags=soup", "tags=bread"]).titles() == ["Broth", "Rolls", "Rye"])
        #expect(try await Kitchen(["tags=cooking", "tags=winter", "all:tags"]).titles() == ["Broth", "Rye"])
        #expect(try await Kitchen(["-has:status"]).titles() == ["Market", "Plain"])
        // Words, in the title or the text.
        #expect(try await Kitchen(typed: "flour").titles() == ["Plain"])
        #expect(try await Kitchen(["tags=bread"], typed: "ry").titles() == ["Rye"])
    }

    @Test func onlyUnread() async throws {
        var kitchen = try await Kitchen()
        kitchen.filtering.looks = ["Kitchen/Rye.md": .init(isUnread: true, readProperty: "read"), "Kitchen/Rolls.md": .init(readProperty: "read")]
        kitchen.filtering.onlyUnread = true
        #expect(await kitchen.titles() == ["Rye"])
        // Said in the filter, that's what counts.
        kitchen.filtering.typed = "is:read"
        #expect(await kitchen.titles() == ["Rolls"])
    }

    @Test func aSavedFilterWithATagAndOneInsideItFindsTheSame() async throws {
        // Either: all of cooking. Both: only bread. As such filters always have.
        #expect(try await Kitchen(["tags=cooking", "tags=bread"]).titles() == ["Broth", "Rolls", "Rye", "Sponge"])
        #expect(try await Kitchen(["tags=cooking", "tags=bread", "all:tags"]).titles() == ["Rolls", "Rye"])
    }

    @Test func aPropertysChoices() async throws {
        #expect(try await Kitchen().rows("status") == ["done 2", "draft 2", "No status 2"])
        // Among what the other filters leave, but not its own.
        #expect(try await Kitchen(["tags=bread", "status=done"]).rows("status") == ["draft 1"])
        #expect(try await Kitchen(["-has:status"]).rows("status") == ["done 2", "draft 2"])
        // Picked, and there's none here: still among the values.
        let gone = try await Kitchen(["status=lost"])
        #expect(await gone.filtering.choices(of: "status", in: gone.index)?.values.last == .init(value: "lost", count: 0))
    }

    @Test func tagsCountThoseInsideThem() async throws {
        #expect(try await Kitchen().rows("tags") == ["food 5", "cooking 4", "baking 3", "bread 2", "winter 2", "soup 1", "No tags 1"])
        let kitchen = try await Kitchen()
        let rows = try #require(await kitchen.filtering.choices(of: "tags", in: kitchen.index)).rows(besides: FilterTerms(), tree: Self.tree)
        #expect(rows.first { $0.label == "bread" }?.place == "baking")
        #expect(rows.first { $0.label == "winter" }?.place == nil)
    }

    @Test func thoseInsideOnePickedAreThereToNarrowTo() async throws {
        #expect(try await Kitchen(["tags=baking"]).rows("tags") == ["food 5", "cooking 4", "bread 2", "winter 2", "soup 1"])
    }

    /// Each row's count is what picking it finds, where every tag is wanted: one inside narrows,
    /// one above widens.
    @Test(arguments: [["tags=baking", "all:tags"], ["tags=bread", "tags=winter", "all:tags"], ["#soup", "status=done", "all:tags"]])
    func matchingAllEachCountIsWhatPickingItFinds(_ terms: [String]) async throws {
        let kitchen = try await Kitchen(terms)
        let rows = try #require(await kitchen.filtering.choices(of: "tags", in: kitchen.index)).rows(besides: kitchen.filtering.terms, tree: Self.tree)
        #expect(rows.contains { $0.label == "food" })
        for row in rows {
            var picked = kitchen
            picked.filtering.terms.pick(row.value, of: "tags", adding: true, tree: Self.tree)
            #expect(await picked.titles()?.count == row.count, "\(row.label)")
        }
    }

    @Test func findingAValueByName() {
        let rows = ["miso", "soup", "slow soup", "bread"].map { FilterChoices.Row(value: $0, label: $0, count: 1) }
        #expect(FilterChoices.matching("SO", in: rows).map(\.label) == ["soup", "miso", "slow soup"])
        #expect(FilterChoices.matching("soup slow", in: rows).map(\.label) == ["slow soup"])
        #expect(FilterChoices.matching(" ", in: rows) == rows)
    }
}

struct OfferedFiltersTests {
    private let facets = FilterFacets(properties: [
        .init(name: "status", noteCount: 20, values: [.init(value: "draft", count: 12), .init(value: "done", count: 8)]),
        .init(name: "source", noteCount: 2, values: [.init(value: "a", count: 1), .init(value: "b", count: 1)]),
        .init(name: "two words", noteCount: 9, values: [.init(value: "a", count: 9)]),
    ])

    @Test func chosenForTheFolderOrPointsPicks() {
        let settings = SidebarSettings(folders: ["Kitchen": .init(filters: ["season", "status"]), "Garden": .init(icon: "leaf")])
        #expect(settings.offeredFilters(in: "Kitchen", picks: ["tags"], limit: 1) == ["season", "status"])
        #expect(settings.offeredFilters(in: "Garden", picks: ["tags", "status", "season"], limit: 2) == ["tags", "status"])
        #expect(settings.offeredFilters(in: nil, picks: ["tags"], limit: 3) == ["tags"])
        #expect(FilterFacets.mostOffered(withUnread: true) == 2 && FilterFacets.mostOffered(withUnread: false) == 3)
    }

    @Test func choosingWhichShow() {
        var settings = SidebarSettings(folders: ["Kitchen": .init(icon: "fork.knife")])
        settings.setOffered("season", true, in: "Kitchen", offered: ["tags", "status", "type"])
        #expect(settings.folders["Kitchen"]?.filters == ["tags", "status", "season"])
        settings.setOffered("Status", false, in: "Kitchen", offered: ["tags", "status", "season"])
        #expect(settings.folders["Kitchen"]?.filters == ["tags", "season"])
        settings.resetOffered(in: "Kitchen")
        #expect(settings.folders["Kitchen"] == .init(icon: "fork.knife"))
    }

    @Test func pointsPicksStandUntilTheNotesAreKnown() {
        #expect(facets.picks(among: 20, limit: 3, keeping: []) == ["status"])
        #expect(facets.picks(among: 0, limit: 3, keeping: ["tags"]) == nil)
        #expect(FilterFacets().picks(among: 20, limit: 3, keeping: ["tags"]) == nil)
        #expect(facets.choosable.map(\.name) == ["status"])
    }
}
