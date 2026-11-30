import AppKit
import Testing
@testable import EditorKit

@MainActor
struct LineHeightTests {
    /// The height of each line of `markdown`, as laid out.
    private func heights(_ markdown: String) -> [CGFloat] {
        let view = EditorTestSupport.makeEditor(markdown)
        let layout = view.layoutManager!
        var heights: [CGFloat] = []
        var glyph = 0
        while glyph < layout.numberOfGlyphs {
            var range = NSRange()
            heights.append(layout.lineFragmentRect(forGlyphAt: glyph, effectiveRange: &range).height)
            glyph = NSMaxRange(range)
        }
        return heights
    }

    @Test func aFootnoteKeepsItsLinesHeight() {
        let plain = heights("Some words\nmore words\n")
        let noted = heights("Some words[^1]\nmore words\n")
        #expect(plain.count == noted.count)
        #expect(noted.first == plain.first, "\(plain) vs \(noted)")
    }
}
