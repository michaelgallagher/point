import AppKit
import Testing
@testable import EditorKit

/// How deep each list item is drawn: by the items it's nested in, however many spaces the file
/// uses for a level.
@MainActor
struct ListNestingTests {
    /// The level each item is drawn at, in order.
    private func levels(_ view: MarkdownTextView) -> [Int] {
        var levels: [Int] = []
        let storage = view.textStorage!
        storage.enumerateAttribute(.pointListMarker, in: NSRange(location: 0, length: storage.length), options: .longestEffectiveRangeNotRequired) { value, _, _ in
            if let decoration = value as? ListMarkerDecoration { levels.append(decoration.level) }
        }
        return levels
    }

    private func levels(_ text: String) -> [Int] { levels(EditorTestSupport.makeEditor(text, height: 300)) }

    @Test func twoSpacesALevel() {
        #expect(levels("- a\n  - b\n    - c\n      - d\n  - e\n- f") == [0, 1, 2, 3, 1, 0])
    }

    @Test func otherIndentsAreAsBefore() {
        #expect(levels("- a\n    - b\n        - c\n    - d") == [0, 1, 2, 1])
        #expect(levels("- a\n\t- b\n\t\t- c\n- d") == [0, 1, 2, 0])
        #expect(levels("1. a\n   - b\n      - c\n2. d") == [0, 1, 2, 0])
        // Two tabs further in than the item above, as they've been put.
        #expect(levels("- a\n\t\t- b") == [0, 2])
    }

    @Test func aParagraphEndsAList() {
        #expect(levels("- a\n  - b\n\nWords.\n\n  - c\n    - d") == [0, 1, 1, 2])
        // Blank lines, and an item's own further lines, don't.
        #expect(levels("- a\n\n  - b\n    more of b\n\n    - c") == [0, 1, 2])
    }

    @Test func inAQuote() {
        #expect(levels("> - a\n>   - b\n>     - c\n\n- d") == [0, 1, 2, 0])
    }

    /// Changing one item's indent moves those nested in it, on lines the edit didn't touch.
    @Test func editingAnItemMovesThoseNestedInIt() {
        let text = "- a\n  - b\n    - c\n    - d\n- e\n  - f"
        let view = EditorTestSupport.makeEditor(text, height: 300)
        #expect(levels(view) == [0, 1, 2, 2, 0, 1])
        view.textStorage?.replaceCharacters(in: NSRange(location: 4, length: 2), with: "")
        #expect(view.string == "- a\n- b\n    - c\n    - d\n- e\n  - f")
        #expect(levels(view) == levels(view.string))
        view.textStorage?.replaceCharacters(in: NSRange(location: 4, length: 0), with: "  ")
        #expect(levels(view) == [0, 1, 2, 2, 0, 1])
        // An item removed altogether.
        view.textStorage?.replaceCharacters(in: NSRange(location: 4, length: 6), with: "")
        #expect(levels(view) == levels(view.string))
    }

    /// After any edit, items are drawn as they would be with the note opened afresh.
    @Test func editsLeaveNothingAtAnOldLevel() {
        var random = Seeded(state: 7)
        let pieces = ["- a\n", "  - b\n", "    - c\n", "      - d\n", "\t- e\n", "Words.\n", "\n", "> - q\n", ">   - r\n", "1. n\n", "   - o\n", "  more\n", "# H\n"]
        let bits = pieces + ["  ", "\n", " ", "x", ">", "- "]
        for _ in 0..<25 {
            let view = EditorTestSupport.makeEditor((0..<12).map { _ in pieces.randomElement(using: &random)! }.joined(), height: 300)
            for _ in 0..<12 {
                let length = view.string.utf16.count
                let start = Int.random(in: 0...length, using: &random)
                let range = NSRange(location: start, length: min(Int.random(in: 0...6, using: &random), length - start))
                let before = view.string, bit = Bool.random(using: &random) ? "" : bits.randomElement(using: &random)!
                view.textStorage?.replaceCharacters(in: range, with: bit)
                #expect(levels(view) == levels(view.string), "\(before.debugDescription), \(range) to \(bit.debugDescription)")
            }
        }
    }

    private struct Seeded: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state ^ (state >> 29)
        }
    }

    @Test func outdentingGoesUpOneLevel() {
        func outdented(_ text: String, _ item: String) -> String? {
            let edit = MarkdownEditing(text: text, selection: NSRange(location: (text as NSString).range(of: item).location, length: 0)).outdent()
            return edit.map { (text as NSString).replacingCharacters(in: $0.range, with: $0.replacement) }
        }
        #expect(outdented("- a\n  - b\n    - c", "c") == "- a\n  - b\n  - c")
        #expect(outdented("- a\n  - b", "b") == "- a\n- b")
        #expect(outdented("- a\n    - b\n        - c", "c") == "- a\n    - b\n    - c")
        #expect(outdented("- a\n\t- b\n\t\t- c", "c") == "- a\n\t- b\n\t- c")
        #expect(outdented("> - a\n>   - b\n>     - c", "c") == "> - a\n>   - b\n>   - c")
    }
}
