import Foundation
import Testing
@testable import IndexKit

struct SearchPlaceTests {
    /// `[` and `]` for the marks round a match.
    private func place(_ snippet: String) -> SearchPlace? {
        SearchPlace(snippet: snippet.replacingOccurrences(of: "[", with: "\u{2}").replacingOccurrences(of: "]", with: "\u{3}"))
    }
    private func found(_ place: SearchPlace?, in text: String, from start: Int = 0) -> String? {
        place?.range(in: text, from: start).map { (text as NSString).substring(with: $0) }
    }

    @Test func theMatchWithTheSameNeighboursIsTheOne() {
        let text = "The repair is late.\n\nA repair has nine steps.\n\nEvery repair ends."
        let range = place("…A [repair] has nine…")?.range(in: text)
        #expect(range == (text as NSString).range(of: "repair", range: NSRange(location: 22, length: 20)))
    }

    @Test func markersBetweenWordsDontHideIt() {
        let text = "- [ ] a **repair** has ==nine== steps, not a repair"
        #expect(place("a [repair has] nine steps")?.range(in: text) == NSRange(location: 10, length: 12))
    }

    @Test func partOfAWordShowsTheWholeWord() {
        #expect(found(place("the [hous]ing team"), in: "Ask the housing team.") == "housing")
    }

    @Test func aTitleMatchHasNoPlace() {
        #expect(place("The start of the note") == nil)
        #expect(place("") == nil)
    }

    @Test func aNoteThatsChangedHasNoPlace() { #expect(found(place("a [repair] here"), in: "Nothing of the sort") == nil) }

    @Test func thePropertiesAreLeftOut() {
        let text = "---\ntags: repair\n---\nThe Repair desk"
        #expect(place("The [Repair] desk")?.range(in: text, from: 21)?.location == 25)
    }

    @Test func accentsAndCaseDontMatter() { #expect(found(place("le [café] noir"), in: "Le Cafe\u{301} noir") == "Cafe\u{301}") }

    @Test func emojiBeforeItDontShiftIt() {
        let text = "👩‍👩‍👧 🏠 the repair"
        #expect(found(place("the [repair]"), in: text) == "repair")
    }

    @Test func wordsTypedFindTheFirstPlace() {
        #expect(found(SearchPlace(typed: "rep"), in: "A map of repairs, and a report") == "repairs")
        #expect(found(SearchPlace(typed: "front de"), in: "Up front. The front desk is shut.") == "front desk")
        #expect(found(SearchPlace(typed: "meetings"), in: "One meeting a week") == "meeting")
        #expect(SearchPlace(typed: " ") == nil)
    }

    @Test func theIndexesOwnSnippetIsFound() async throws {
        let text = "---\ntags: [housing]\n---\n# Plan\n\nThe **front desk** hears about [a repair](https://example.org) last, and only by phone."
        let range = place("…desk hears about [a repair] last, and…")?.range(in: text)
        #expect(range.map { (text as NSString).substring(with: $0) } == "a repair")
    }

    @Test func aLongNoteIsQuick() {
        let text = String(repeating: "A repair is a repair, and the desk is a desk. ", count: 5000) + "One repair at the end."
        let clock = ContinuousClock(), place = place("One [repair] at the end")
        let time = clock.measure { _ = place?.range(in: text) }
        #expect(time < .milliseconds(250)) // (A debug build's; nearer 10 in a release.)
    }
}
