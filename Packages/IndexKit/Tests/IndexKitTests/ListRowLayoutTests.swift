import Testing
@testable import IndexKit

struct ListRowLayoutTests {
    private let vocabulary = ListFilterTests().vocabulary

    @Test func aStatusIsAChipAndARatingAStar() {
        let layout = ListRowLayout(columns: ["authors", "status", "rating", "published"], in: vocabulary)
        #expect(layout.chip == "status")
        #expect(layout.rating == "rating")
        #expect(layout.details == ["authors", "published"])
    }

    @Test func aStatusComesBeforeAnotherChoice() {
        let layout = ListRowLayout(columns: ["format", "Status"], in: vocabulary)
        #expect(layout.chip == "Status")
        #expect(layout.details == ["format"])
        // On its own, a property with only a few values is one.
        #expect(ListRowLayout(columns: ["format"], in: vocabulary).chip == "format")
    }

    @Test func otherColumnsStayUnderTheTitle() {
        let columns = ["subtitle", "date edited", "folder", "read"]
        let layout = ListRowLayout(columns: columns, in: vocabulary)
        #expect(layout.chip == nil)
        #expect(layout.rating == nil)
        #expect(layout.details == columns)
        #expect(ListRowLayout(columns: [], in: vocabulary).details.isEmpty)
    }

    @Test func aStatusSaysHowFarAlongItIs() {
        #expect(ListRowLayout.stage(of: "Reading") == .underWay)
        #expect(ListRowLayout.stage(of: "in-progress") == .underWay)
        #expect(ListRowLayout.stage(of: "Done") == .over)
        #expect(ListRowLayout.stage(of: "Waiting") == .other)
    }

    @Test func aRatingIsShownAsANumber() {
        #expect(ListRowLayout.shown(rating: "4") == "4")
        #expect(ListRowLayout.shown(rating: "4.0") == "4")
        #expect(ListRowLayout.shown(rating: "good") == nil)
        #expect(ListRowLayout.shown(rating: "0") == nil)
    }
}
