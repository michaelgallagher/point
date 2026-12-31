import Foundation
import Testing
@testable import IndexKit

struct FilterTermsTests {
    /// food › cooking › baking › bread › sourdough, food › cooking › soup, and garden.
    private let tree: TopicTree = {
        var tree = TopicTree()
        for (name, parent) in [("cooking", "food"), ("baking", "cooking"), ("bread", "baking"), ("sourdough", "bread"), ("soup", "cooking")] { tree.put(name, in: parent) }
        tree.put("garden", in: nil)
        return tree
    }()

    private func picking(_ value: String?, of property: String = "tags", adding: Bool = true, in terms: [String]) -> [String] {
        var filter = FilterTerms(terms)
        filter.pick(value, of: property, adding: adding, tree: tree)
        return filter.terms
    }

    private func adding(_ term: String, to terms: [String]) -> [String] {
        var filter = FilterTerms(terms)
        filter.add(term, tree: tree)
        return filter.terms
    }

    // MARK: As they were

    @Test func pickingAddsReplacesAndTakesAway() {
        #expect(picking("draft", of: "status", in: []) == ["status=draft"])
        #expect(picking("Idea", of: "status", in: ["status=draft", "#soup"]) == ["status=draft", "#soup", "status=Idea"])
        #expect(picking("idea", of: "status", adding: false, in: ["status=draft", "#soup", "status=done"]) == ["status=idea", "#soup"])
        // Again, whatever its case: it goes, or without adding, all of them do.
        #expect(picking("Draft", of: "status", in: ["status=draft", "status=idea"]) == ["status=idea"])
        #expect(picking("draft", of: "status", adding: false, in: ["status=draft", "status=idea"]).isEmpty)
        #expect(picking("slow cooking", of: "Series", in: []) == ["series=\"slow cooking\""])
    }

    @Test func havingNoneCantGoWithHavingOne() {
        #expect(picking(nil, of: "status", in: ["status=draft", "#soup", "status=idea"]) == ["-has:status", "#soup"])
        #expect(picking("draft", of: "status", in: ["-has:status"]) == ["status=draft"])
        #expect(picking("soup", in: ["-has:tags"]) == ["tags=soup"])
    }

    @Test func addingTogglingAndClearing() {
        #expect(adding("#Soup", to: ["#soup"]) == ["#soup"])
        #expect(adding("#soup", to: ["-#soup", "status=draft"]) == ["status=draft", "#soup"])
        var filter = FilterTerms(["#soup", "status=draft", "tags=garden", "all:tags"])
        filter.toggle("STATUS=draft", tree: tree)
        #expect(filter.terms == ["#soup", "tags=garden", "all:tags"])
        filter.toggle("@today", tree: tree)
        filter.clear("Tags")
        // Any or all goes with the last value it was about.
        #expect(filter.terms == ["@today"])
        filter.remove("@today")
        #expect(filter.terms.isEmpty)
    }

    @Test func anyOrAll() {
        var filter = FilterTerms(["#soup", "tags=garden"])
        filter.setMatchesAll(true, of: "Tags")
        #expect(filter.terms == ["#soup", "tags=garden", "all:tags"])
        filter.setMatchesAll(true, of: "tags")
        #expect(filter.terms.count == 3)
        filter.setMatchesAll(false, of: "tags")
        #expect(filter.terms == ["#soup", "tags=garden"])
    }

    @Test func whenAnyOrAllIsAsked() {
        let facets = FilterFacets(properties: [
            .init(name: "Season", noteCount: 5, values: [.init(value: "summer", count: 4), .init(value: "autumn", count: 3)]),
            .init(name: "status", noteCount: 5, values: [.init(value: "draft", count: 5)]),
            .init(name: "type", noteCount: 2, values: [.init(value: "Recipe", count: 2), .init(value: "Log", count: 1)]),
        ])
        func offers(_ property: String, _ terms: [String] = []) -> Bool {
            FilterTerms(terms).offersMatchingAll(of: property, kindProperty: "Type", facets: facets)
        }
        #expect(offers("season") && offers("Tags"))
        #expect(!offers("status") && !offers("type") && !offers("gone"))
        #expect(offers("status", ["all:status"]))
    }

    // MARK: Nested tags

    @Test func aTagInsideOnePickedTakesItsPlace() {
        #expect(picking("bread", in: ["status=draft", "tags=baking", "@today"]) == ["status=draft", "tags=bread", "@today"])
        // At any depth, however they're written.
        #expect(picking("sourdough", in: ["tags=Food"]) == ["tags=sourdough"])
        #expect(picking("Sourdough", in: ["#food"]) == ["tags=Sourdough"])
        #expect(adding("#sourdough", to: ["tags=food"]) == ["#sourdough"])
    }

    @Test func aTagAboveThosePickedTakesTheirPlace() {
        #expect(picking("cooking", in: ["tags=soup", "tags=garden", "tags=sourdough"]) == ["tags=cooking", "tags=garden"])
        #expect(adding("#food", to: ["#bread"]) == ["#food"])
    }

    @Test func aTagBesideAnotherIsAdded() {
        #expect(picking("soup", in: ["tags=baking"]) == ["tags=baking", "tags=soup"])
        #expect(picking("garden", in: ["tags=food"]) == ["tags=food", "tags=garden"])
        // One in no tree at all.
        #expect(picking("travel", in: ["tags=food"]) == ["tags=food", "tags=travel"])
    }

    @Test func itsTheSameForAll() {
        #expect(picking("bread", in: ["tags=food", "tags=garden", "all:tags"]) == ["tags=bread", "tags=garden", "all:tags"])
        #expect(picking("food", in: ["tags=soup", "tags=bread", "all:tags"]) == ["tags=food", "all:tags"])
    }

    @Test func whatsLeftOutIsntPicked() {
        // Food, but not soup.
        #expect(adding("-#soup", to: ["tags=food"]) == ["tags=food", "-#soup"])
        #expect(picking("food", in: ["-#soup"]) == ["-#soup", "tags=food"])
        #expect(picking("bread", in: ["-has:tags"]) == ["tags=bread"])
        // Another property with the same values has nothing to do with the tree.
        #expect(picking("soup", of: "course", in: ["course=food"]) == ["course=food", "course=soup"])
    }

    @Test func turningATermRound() {
        func turned(_ term: String, _ terms: [String]) -> [String] {
            var filter = FilterTerms(terms)
            filter.turnRound(term, tree: tree)
            return filter.terms
        }
        #expect(turned("#soup", ["#soup", "@today"]) == ["-#soup", "@today"])
        #expect(turned("-#garden", ["tags=food", "-#garden"]) == ["tags=food", "#garden"])
        // Included again, it's picked: it narrows food.
        #expect(turned("-#soup", ["tags=food", "@today", "-#soup"]) == ["@today", "#soup"])
        #expect(turned("#gone", ["#soup"]) == ["#soup"])
    }

    @Test func tagsNestedWithASlash() {
        // `#work` takes in work/point; `tags=work` is that tag alone, so the two are different.
        #expect(adding("#work/point", to: ["#work"]) == ["#work/point"])
        #expect(adding("#work", to: ["#work/point", "#garden"]) == ["#work", "#garden"])
        #expect(picking("work/point", in: ["tags=work"]) == ["tags=work", "tags=work/point"])
        #expect(adding("#workshop", to: ["#work"]) == ["#work", "#workshop"])
        // Both ways of nesting at once.
        #expect(adding("#bread/rye", to: ["#food"]) == ["#bread/rye"])
    }

    @Test func aTreeWithALoopInIt() throws {
        let loop = try TopicTree(json: Data(#"{"tags": {"a": {"partOf": "b"}, "b": {"partOf": "c"}, "c": {"partOf": "a"}}}"#.utf8))
        var filter = FilterTerms(["tags=a"])
        filter.pick("b", of: "tags", adding: true, tree: loop)
        #expect(filter.terms == ["tags=b"])
    }

    @Test func aSavedFilterWithBothIsLeftAsItIs() throws {
        let stored = ["tags=food", "#sourdough", "status=draft"]
        var settings = SidebarSettings(filters: [.init(id: "x", name: "Food", terms: stored)])
        settings = try SidebarSettings(json: settings.json())
        #expect(settings.filter("x")?.terms == stored)
        // Shown, and changed in any way that isn't about those two, both stay.
        var filter = FilterTerms(settings.filter("x")!.terms)
        #expect(filter.terms == stored && filter.values(of: "tags") == ["food", "sourdough"])
        filter.pick("garden", of: "tags", adding: true, tree: tree)
        filter.toggle("status=draft", tree: tree)
        filter.add("#sourdough", tree: tree)
        #expect(filter.terms == ["tags=food", "#sourdough", "tags=garden"])
        // One of them can be taken away on its own.
        #expect(picking("food", in: stored) == ["#sourdough", "status=draft"])
        // Picking one between them takes the place of both.
        #expect(picking("baking", in: stored) == ["tags=baking", "status=draft"])
    }
}

struct FilterReadoutTests {
    @Test func saysEachPropertyOnce() {
        #expect(FilterText.readout(of: []) == "")
        #expect(FilterText.readout(of: ["type=Meeting", "tags=building", "type=Idea", "@thisweek"]) == "type Meeting or Idea, and #building, and edited this week")
        #expect(FilterText.readout(of: ["tags=soup", "tags=herbs", "all:tags", "-status=Waiting"]) == "#soup and #herbs, and status not Waiting")
        #expect(FilterText.readout(of: ["-has:type", "floor plan"]) == "without type, and “floor plan”")
        #expect(FilterText.readout(of: ["\"floor plan\"", "-soup", "published>2020"], capitalised: true) == "“floor plan”, and not “soup”, and published after 2020")
    }
}
