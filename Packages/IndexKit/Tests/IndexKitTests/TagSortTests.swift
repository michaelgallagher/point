import Foundation
import Testing
@testable import IndexKit

struct TagSortTests {
    private let tree = TopicTree(topics: ["design": .init(), "maps": .init(partOf: "design"), "food": .init(), "travel": .init()])
    private func day(_ day: Double) -> Date { Date(timeIntervalSince1970: day * 86400) }

    @Test func aTagIsAsNewAsWhatsNestedInIt() {
        let newest = tree.newest(ofNotes: [(["Maps"], day(9)), (["design"], day(2)), (["food"], day(5)), (["loose"], day(1))])
        #expect(newest == ["maps": day(9), "design": day(9), "food": day(5), "loose": day(1)])
    }

    @Test func sortsEachWay() {
        let tags = ["travel", "Food", "design"], counts = ["design": 3, "food": 8], newest = ["travel": day(4), "food": day(4), "design": day(6)]
        #expect(TagSort.name.sorted(tags, counts: counts, newest: newest) == ["design", "Food", "travel"])
        #expect(TagSort.notes.sorted(tags, counts: counts, newest: newest) == ["Food", "design", "travel"])
        // (Alike, by name.)
        #expect(TagSort.edited.sorted(tags, counts: counts, newest: newest) == ["design", "Food", "travel"])
    }
}
