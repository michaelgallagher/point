import Foundation
import Testing
@testable import IndexKit

struct TopicTreeTests {
    /// Design › Service design › Service maps, Forms; Housing; Technology.
    private var tree: TopicTree {
        TopicTree(topics: [
            "Design": .init(), "service-design": .init(partOf: "Design"),
            "service-maps": .init(partOf: "Service-Design"), "Forms": .init(partOf: "Design"),
            "Technology": .init(), "Housing": .init(),
        ])
    }

    @Test func saysWhatIsInWhat() {
        #expect(tree.children(of: nil) == ["Design", "Housing", "Technology"])
        #expect(tree.children(of: "design") == ["Forms", "service-design"])
        #expect(Set(tree.nested(in: "Design")) == ["Forms", "service-design", "service-maps"])
        #expect(tree.above("Service-Maps") == ["service-design", "Design"])
        #expect(tree.parent(of: "Forms") == "Design")
        #expect(tree.path(to: "service-maps") == ["Design", "service-design"])
        #expect(tree.spelling("HOUSING") == "Housing")
        #expect(!tree.contains("Repairs"))
    }

    @Test func aNoteOnTwoTopicsInsideOneIsCountedOnce() {
        let counts = tree.counts(ofNotes: [["service-maps", "Forms"], ["Design"], ["Repairs"], ["Service-Design"]])
        #expect(counts["design"] == 3)
        #expect(counts["service-design"] == 2)
        #expect(counts["technology"] == nil)
        #expect(counts["repairs"] == 1)
        #expect(counts["housing"] == nil)
    }

    @Test func puttingATopicSomewhereElse() {
        var tree = tree
        let moved = tree.put("service-maps", in: "Technology")
        #expect(moved)
        #expect(tree.path(to: "service-maps") == ["Technology"])
        let toTop = tree.put("Service-Maps", in: nil)
        #expect(toTop)
        #expect(tree.children(of: nil).contains("service-maps"))
    }

    @Test func aTopicCannotGoInsideItself() {
        var tree = tree
        let inNested = tree.put("Design", in: "service-maps")
        let inSelf = tree.put("Design", in: "design")
        #expect(!inNested && !inSelf)
        #expect(tree == self.tree)
    }

    @Test func newTopicsAreAdded() {
        var tree = tree
        let put = tree.put("Tenants’ [[panel]] & co", in: "Housing")
        #expect(put)
        #expect(tree.children(of: "Housing") == ["Tenants-panel-and-co"])
        let underNew = tree.put("Letters", in: "Writing")
        #expect(underNew)
        #expect(tree.path(to: "Letters") == ["Writing"])
        let nothing = tree.put("  ", in: nil)
        #expect(!nothing)
    }

    @Test func takenOutItsNestedTopicsMoveUp() {
        var tree = tree
        tree.remove("service-design")
        #expect(tree.path(to: "service-maps") == ["Design"])
        tree.remove("Design")
        #expect(tree.children(of: nil) == ["Forms", "Housing", "service-maps", "Technology"])
    }

    @Test func followsARenameAndJoinsTwo() {
        var tree = tree
        tree.rename("Service-Design", to: "Services")
        #expect(tree.path(to: "service-maps") == ["Design", "Services"])
        tree.rename("Services", to: "SERVICES")
        #expect(tree.spelling("services") == "SERVICES")
        tree.rename("SERVICES", to: "design")
        #expect(tree.path(to: "service-maps") == ["Design"])
        #expect(!tree.contains("Services"))
        #expect(tree.parent(of: "Design") == nil)
        // Joined to one that was in it, that takes its place.
        tree.rename("Design", to: "Forms")
        #expect(tree.children(of: "Forms") == ["service-maps"])
        #expect(tree.parent(of: "Forms") == nil)
        var deep = self.tree
        deep.rename("Design", to: "service-maps")
        #expect(deep.stranded.isEmpty)
        #expect(deep.path(to: "service-design") == ["service-maps"])
    }

    @Test func aListOfWhatItsPartOfIsReadAsTheFirst() throws {
        let old = #"{ "tags": { "Design": {}, "Housing": {}, "Forms": { "partOf": ["Design", "Housing"] } } }"#
        let tree = try TopicTree(json: Data(old.utf8))
        #expect(tree.parent(of: "Forms") == "Design")
        #expect(String(decoding: try tree.json(), as: UTF8.self).contains(#""partOf" : "Design""#))
    }

    @Test func aLoopMadeByHandIsStillSeen() {
        let looped = TopicTree(topics: ["A": .init(partOf: "B"), "B": .init(partOf: "A"), "C": .init(partOf: "C")])
        #expect(looped.nested(in: "A") == ["B"])
        #expect(looped.path(to: "A") == ["B"])
        #expect(looped.children(of: nil) == ["C"])
        #expect(looped.stranded == ["A"])
        #expect(looped.markdown == "- #C\n- #A\n  - #B\n")
    }

    @Test func twoDevicesChangesAreBothKept() {
        var mac = tree, phone = tree
        mac.put("service-maps", in: "Housing")
        phone.put("Repairs", in: "Homes")
        phone.put("Homes", in: "Housing")
        phone.put("service-maps", in: "Technology")
        let both = mac.merged(with: phone)
        #expect(both.path(to: "Repairs") == ["Housing", "Homes"])
        #expect(both.path(to: "service-maps") == ["Housing"])
    }

    @Test func keptReadably() throws {
        let text = String(decoding: try tree.json(), as: UTF8.self)
        #expect(text.contains("\"Design\" : {\n\n    }"))
        #expect(try TopicTree(json: tree.json()) == tree)
        #expect(try TopicTree(json: Data("{}".utf8)).isEmpty)
        #expect(tree.markdown.hasPrefix("- #Design\n  - #Forms\n  - #service-design\n    - #service-maps\n"))
    }

    @Test func aLinksTopicIsWhatItLinksTo() {
        #expect(TopicTree.name(in: "[[Topics/Service maps|Maps]]") == "Service maps")
        #expect(TopicTree.name(in: " [[Housing#Rents]] ") == "Housing")
        #expect(TopicTree.name(in: "Housing") == "Housing")
        #expect(TopicTree.name(in: "#housing") == "housing")
        #expect(TopicTree.name(in: "[[]]") == "[[]]")
    }

    @Test func whatIsKnownOfATagIsKept() throws {
        var tree = try TopicTree(json: Data(#"{"tags":{"design":{"description":"Making things"},"a-and-e":{"aliases":["A&E"],"partOf":"design"},"sd":{"aliases":["SD"]}}}"#.utf8))
        #expect(tree.named(byAlias: "a&e") == "a-and-e")
        tree.put("a-and-e", in: nil)
        #expect(tree.aliases(of: "A-AND-E") == ["A&E"])
        tree.rename("a-and-e", to: "emergency")
        #expect(tree.aliases(of: "emergency") == ["A&E"])
        tree.rename("emergency", to: "sd")
        #expect(tree.aliases(of: "sd") == ["SD", "A&E"])
        tree.describe("sd", as: " Two\nlines ")
        #expect(tree.description(of: "sd") == "Two lines")
        #expect(try TopicTree(json: tree.json()) == tree)
        let both = TopicTree(topics: ["design": .init()]).merged(with: tree)
        #expect(both.description(of: "design") == "Making things" && both.aliases(of: "sd") == ["SD", "A&E"])
        tree.describe("sd", as: " ")
        #expect(tree.description(of: "sd") == nil)
    }

    @Test func aNameTypedIsFitForATag() {
        #expect(TopicTree.cleaned(" Good  UX ") == "Good-UX")
        #expect(TopicTree.cleaned("#R&D, 2026") == "R-and-D-2026")
        #expect(TopicTree.cleaned("[[ ]]") == "")
    }

    // MARK: Filtering

    private func filter(_ text: String) -> FilterText {
        FilterText(text, nested: { $0 == "tags" ? self.tree.nested(in: $1) : [] }) { ["topics", "status"].contains($0) }
    }

    @Test func aTopicFindsWhatIsNestedInIt() {
        #expect(filter("tags=service-design").filters == [.property("tags", .equalsAny(["service-design", "service-maps"]))])
        #expect(filter("-tags=Service-Design").filters == [.not(.property("tags", .equalsAny(["Service-Design", "service-maps"])))])
        #expect(filter("#service-design").filters == [.any([.tag("service-design"), .tag("service-maps")])])
        #expect(filter("tags=Housing tags=Technology").filters.count == 1)
        #expect(FilterText.reading("tags=Housing")?.property == "tags" && FilterText.reading("tags:Housing") == nil)
        // Nothing nested, only part of a name, or another property.
        #expect(filter("topics=Housing").filters == [.property("topics", .equals("Housing"))])
        #expect(filter("topics:Design").filters == [.property("topics", .contains("Design"))])
        #expect(filter("status=Design").filters == [.property("status", .equals("Design"))])
    }
}
