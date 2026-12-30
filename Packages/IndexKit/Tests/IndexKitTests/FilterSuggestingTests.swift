import Testing
@testable import IndexKit

struct FilterSuggestingTests {
    private func isChoosing(_ text: String) -> Bool {
        FilterText.isChoosing(text) { ["status", "topics"].contains($0.lowercased()) }
    }

    @Test(arguments: ["#", "#gar", "-#gar", "@", "@this", "status:", "Status:dr", "-status:dr", "soup #gar", "topics:\"slow ", "topics:\"slow co"])
    func choosingAFilter(_ text: String) { #expect(isChoosing(text)) }

    @Test(arguments: ["", " ", "soup", "slow cooking", "slow ", "-soup", "#garden ", "#garden soup", "status:draft ", "Re: soup", ":", "10:30", "topics:\"slow cooking\" "])
    func typingWords(_ text: String) { #expect(!isChoosing(text)) }

    @Test func onlyWhatNotesShare() {
        let facets = FilterFacets(properties: [
            .init(name: "topics", noteCount: 5, values: [.init(value: "Soup", count: 3), .init(value: "Bread", count: 2), .init(value: "Jam", count: 1)]),
            .init(name: "source", noteCount: 2, values: [.init(value: "https://example.com/soup", count: 1), .init(value: "https://example.com/jam", count: 1)]),
        ], tags: [.init(value: "garden", count: 2), .init(value: "soup-night", count: 1)])
        #expect(facets.properties[0].sharedValues.map(\.value) == ["Soup", "Bread"])
        #expect(facets.properties[1].sharedValues.isEmpty)
        #expect(facets.sharedTags.map(\.value) == ["garden"])
    }

    @Test func aTagIsPickedHoweverItsWritten() {
        #expect(FilterText.picked("#soup")?.property == "tags")
        #expect(FilterText.picked("#soup")?.value == "soup")
        #expect(FilterText.picked("tags=soup")?.value == "soup")
        #expect(FilterText.picked("status=draft")?.property == "status")
        #expect(FilterText.picked("-has:tags")?.property == "tags")
        #expect(FilterText.picked("-has:tags")?.value == nil)
        #expect(FilterText.picked("-#soup") == nil)
        #expect(FilterText.picked("#") == nil)
    }

    @Test func tagsTypedAndPickedAreEitherOne() {
        let either = FilterText("tags=soup #herbs") { $0 == "tags" }
        #expect(either.filters == [.any([.property("tags", .equals("soup")), .tag("herbs")])])
        let both = FilterText("tags=soup #herbs all:tags") { $0 == "tags" }
        #expect(both.filters == [.property("tags", .equals("soup")), .tag("herbs")])
    }

    @Test func matchingAllIsRememberedUntilTheLastValueGoes() {
        let both = ["tags=soup", "tags=herbs"], all = both + ["all:tags"]
        // Chosen, it's kept: as more are added, and with one left, for the next.
        #expect(FilterText.settled(all, after: both) == all)
        #expect(FilterText.settled(["tags=soup", "all:tags"], after: all) == ["tags=soup", "all:tags"])
        #expect(FilterText.settled(["#soup", "all:tags"], after: ["#soup", "#herbs", "all:tags"]) == ["#soup", "all:tags"])
        // None left, or none of that property: it goes too.
        #expect(FilterText.settled(["all:tags"], after: ["tags=soup", "all:tags"]).isEmpty)
        #expect(FilterText.settled(["status=draft", "all:tags"], after: ["status=draft", "tags=soup", "all:tags"]) == ["status=draft"])
        #expect(FilterText.settled(["-has:tags", "all:tags"], after: all) == ["-has:tags"])
        // Typed first, it waits for them.
        #expect(FilterText.settled(["all:tags"], after: []) == ["all:tags"])
        #expect(FilterText.settled(["all:tags", "tags=soup"], after: ["all:tags"]) == ["all:tags", "tags=soup"])
    }

    @Test func whatIsPickedInWords() {
        func summary(_ names: [String], _ showing: Int, all: Bool = false) -> String { FilterText.summary(of: names, matchingAll: all, showing: showing) }
        #expect(summary(["draft"], 1) == "draft")
        #expect(summary(["idea", "draft"], 2) == "idea or draft")
        #expect(summary(["Ines", "Theo", "Oda"], 3, all: true) == "Ines, Theo and Oda")
        #expect(summary(["Ines", "Theo", "Oda"], 2) == "Ines, Theo or 1 other")
        #expect(summary(["Ines", "Theo", "Oda", "Sol"], 1) == "Ines or 3 others")
        #expect(summary([], 0) == "")
    }
}
