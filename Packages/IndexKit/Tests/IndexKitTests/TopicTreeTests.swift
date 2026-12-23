import Foundation
import Testing
@testable import IndexKit

struct TopicTreeTests {
    /// Design › Service design › Service maps, Forms (also in Technology), Typography; Housing.
    private var tree: TopicTree {
        TopicTree(topics: [
            "Design": .init(), "Service design": .init(partOf: ["Design"], about: "How the parts fit."),
            "Service maps": .init(partOf: ["service design"]), "Forms": .init(partOf: ["Design", "Technology"]),
            "Technology": .init(), "Housing": .init(),
        ])
    }

    @Test func saysWhatIsInWhat() {
        #expect(tree.children(of: nil) == ["Design", "Housing", "Technology"])
        #expect(tree.children(of: "design") == ["Forms", "Service design"])
        #expect(Set(tree.nested(in: "Design")) == ["Forms", "Service design", "Service maps"])
        #expect(tree.above("service maps") == ["Service design", "Design"])
        #expect(tree.parents(of: "Forms") == ["Design", "Technology"])
        #expect(tree.path(to: "Service maps") == ["Design", "Service design"])
        #expect(tree.spelling("HOUSING") == "Housing")
        #expect(!tree.contains("Repairs"))
    }

    @Test func aNoteOnTwoTopicsInsideOneIsCountedOnce() {
        let counts = tree.counts(ofNotes: [["Service maps", "Forms"], ["Design"], ["Repairs"], ["service design"]])
        #expect(counts["design"] == 3)
        #expect(counts["service design"] == 2)
        #expect(counts["technology"] == 1)
        #expect(counts["repairs"] == 1)
        #expect(counts["housing"] == nil)
    }

    @Test func puttingATopicSomewhereElse() {
        var tree = tree
        let moved = tree.put("Service maps", in: "Technology")
        #expect(moved)
        #expect(tree.path(to: "Service maps") == ["Technology"])
        let toTop = tree.put("service maps", in: nil)
        #expect(toTop)
        #expect(tree.children(of: nil).contains("Service maps"))
        // One of the two it's in.
        let swapped = tree.put("Forms", in: "Housing", insteadOf: "design")
        #expect(swapped)
        #expect(tree.parents(of: "Forms") == ["Housing", "Technology"])
        let added = tree.add("Forms", to: "Design")
        #expect(added)
        #expect(tree.parents(of: "Forms") == ["Housing", "Technology", "Design"])
    }

    @Test func aTopicCannotGoInsideItself() {
        var tree = tree
        let inNested = tree.put("Design", in: "Service maps")
        let inSelf = tree.put("Design", in: "design")
        let added = tree.add("Design", to: "Forms")
        #expect(!inNested && !inSelf && !added)
        #expect(tree == self.tree)
    }

    @Test func newTopicsAreAdded() {
        var tree = tree
        let put = tree.put("Tenants’ [[panel]]", in: "Housing")
        #expect(put)
        #expect(tree.children(of: "Housing") == ["Tenants’ panel"])
        let underNew = tree.put("Letters", in: "Writing")
        #expect(underNew)
        #expect(tree.path(to: "Letters") == ["Writing"])
        let nothing = tree.put("  ", in: nil)
        #expect(!nothing)
    }

    @Test func takenOutItsNestedTopicsMoveUp() {
        var tree = tree
        tree.remove("Service design")
        #expect(tree.path(to: "Service maps") == ["Design"])
        tree.remove("Design")
        #expect(tree.children(of: nil) == ["Housing", "Service maps", "Technology"])
        #expect(tree.parents(of: "Forms") == ["Technology"])
    }

    @Test func followsARenameAndJoinsTwo() {
        var tree = tree
        tree.rename("service design", to: "Services")
        #expect(tree.path(to: "Service maps") == ["Design", "Services"])
        #expect(tree.about("Services") == "How the parts fit.")
        tree.rename("Services", to: "SERVICES")
        #expect(tree.spelling("services") == "SERVICES")
        tree.rename("SERVICES", to: "design")
        #expect(tree.path(to: "Service maps") == ["Design"])
        #expect(tree.about("Design") == "How the parts fit.")
        #expect(!tree.contains("Services"))
        #expect(tree.parents(of: "Design").isEmpty)
    }

    @Test func aLoopMadeByHandIsStillSeen() {
        let looped = TopicTree(topics: ["A": .init(partOf: ["B"]), "B": .init(partOf: ["A"]), "C": .init(partOf: ["C", "gone"])])
        #expect(looped.nested(in: "A") == ["B"])
        #expect(looped.path(to: "A") == ["B"])
        #expect(looped.children(of: nil) == ["C"])
        #expect(looped.stranded == ["A"])
        #expect(looped.markdown == "- [[C]]\n- [[A]]\n  - [[B]]\n")
    }

    @Test func twoDevicesChangesAreBothKept() {
        var mac = tree, phone = tree
        mac.put("Service maps", in: "Housing")
        phone.put("Repairs", in: "Homes")
        phone.put("Homes", in: "Housing")
        phone.setAbout("Rents and repairs.", of: "Housing")
        phone.put("Service maps", in: "Technology")
        let both = mac.merged(with: phone)
        #expect(both.path(to: "Repairs") == ["Housing", "Homes"])
        #expect(both.about("Housing") == "Rents and repairs.")
        #expect(both.path(to: "Service maps") == ["Housing"])
    }

    @Test func keptReadably() throws {
        let text = String(decoding: try tree.json(), as: UTF8.self)
        #expect(text.contains("\"Design\" : {\n\n    }"))
        #expect(try TopicTree(json: tree.json()) == tree)
        #expect(try TopicTree(json: Data("{}".utf8)).isEmpty)
        var tree = tree
        tree.setAbout(" Homes,\nand so on ", of: "housing")
        #expect(tree.about("Housing") == "Homes, and so on")
        tree.setAbout(" ", of: "Housing")
        #expect(tree.about("Housing") == nil)
        #expect(tree.markdown.hasPrefix("- [[Design]]\n  - [[Forms]]\n  - [[Service design]]: How the parts fit.\n    - [[Service maps]]\n"))
    }

    @Test func aLinksTopicIsWhatItLinksTo() {
        #expect(TopicTree.name(in: "[[Topics/Service maps|Maps]]") == "Service maps")
        #expect(TopicTree.name(in: " [[Housing#Rents]] ") == "Housing")
        #expect(TopicTree.name(in: "Housing") == "Housing")
        #expect(TopicTree.name(in: "[[]]") == "[[]]")
    }

    // MARK: Filtering

    private func filter(_ text: String) -> FilterText {
        FilterText(text, nested: { $0 == "topics" ? self.tree.nested(in: $1) : [] }) { ["topics", "status"].contains($0) }
    }

    @Test func aTopicFindsWhatIsNestedInIt() {
        #expect(filter("topics=\"Service design\"").filters == [.property("topics", .equalsAny(["Service design", "Service maps"]))])
        #expect(filter("-topics=\"service design\"").filters == [.not(.property("topics", .equalsAny(["service design", "Service maps"])))])
        // Nothing nested, only part of a name, or another property.
        #expect(filter("topics=Housing").filters == [.property("topics", .equals("Housing"))])
        #expect(filter("topics:Design").filters == [.property("topics", .contains("Design"))])
        #expect(filter("status=Design").filters == [.property("status", .equals("Design"))])
    }
}
