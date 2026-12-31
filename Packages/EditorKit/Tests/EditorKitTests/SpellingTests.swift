import AppKit
import Testing
@testable import EditorKit

@MainActor
struct SpellingTests {
    /// The words left marked as misspelled, when the spelling checker marks all of `ranges`.
    private func marked(_ view: NSTextView, _ ranges: [NSRange]) -> [String] {
        for range in ranges { view.setSpellingState(NSAttributedString.SpellingState.spelling.rawValue, range: range) }
        let text = view.string as NSString
        var words: [String] = []
        var index = 0
        while index < text.length {
            var range = NSRange()
            let state = view.layoutManager!.temporaryAttribute(.spellingState, atCharacterIndex: index, longestEffectiveRange: &range,
                                                               in: NSRange(location: 0, length: text.length)) as? Int
            if let state, state != 0 { words.append(text.substring(with: range)) }
            index = NSMaxRange(range)
        }
        return words
    }

    private func words(_ words: [String], in view: NSTextView) -> [NSRange] {
        words.map { (view.string as NSString).range(of: $0) }
    }

    @Test func tagsHaveNoSpellingMarks() {
        let view = EditorTestSupport.makeEditor("A wrnog word, #gardn-plns and (#shedd).", height: 300)
        #expect(marked(view, words(["wrnog", "gardn", "plns", "shedd"], in: view)) == ["wrnog"])
    }

    @Test func aMarkOverMoreThanATagKeepsTheRest() {
        let view = EditorTestSupport.makeEditor("one #tag two", height: 300)
        #expect(marked(view, [NSRange(location: 0, length: 12)]) == ["one ", " two"])
    }

    @Test func aWordMadeIntoATagLosesItsMark() {
        let view = EditorTestSupport.makeEditor("a gardn", height: 300)
        #expect(marked(view, words(["gardn"], in: view)) == ["gardn"])
        view.setSelectedRange(NSRange(location: 2, length: 0))
        view.insertText("#", replacementRange: NSRange(location: 2, length: 0))
        // The checker looks at the word again after an edit beside it.
        #expect(marked(view, words(["gardn"], in: view)) == [])
    }

    @Test func tagsHaveNoSpellingMarksInTheRawView() {
        let view = EditorTestSupport.makeEditor("a #gardn", height: 300)
        view.showsMarkdown = true
        #expect(marked(view, words(["gardn"], in: view)) == [])
    }

    @Test func tagsInTablesHaveNoSpellingMarks() throws {
        let view = EditorTestSupport.makeEditor("| A | B |\n| - | - |\n| wrnog #gardn | b |\n", height: 300)
        view.syncTableViews()
        let cell = try #require(view.subviews.compactMap { $0 as? TableGridView }.first?.cells.last?.first)
        #expect(marked(cell, words(["wrnog", "gardn"], in: cell)) == ["wrnog"])
    }
}
