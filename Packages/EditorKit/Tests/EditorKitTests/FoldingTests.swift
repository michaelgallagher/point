import AppKit
import Testing
@testable import EditorKit

@MainActor
struct FoldingTests {
    private func location(of text: String, in view: MarkdownTextView) -> Int {
        (view.string as NSString).range(of: text).location
    }

    private func isHidden(_ text: String, in view: MarkdownTextView) -> Bool {
        let range = (view.string as NSString).range(of: text)
        return (range.location..<NSMaxRange(range)).allSatisfy(view.isHidden)
    }

    @Test func foldingAHeadingHidesItsSectionUpToTheNextHeadingAsBig() {
        let view = EditorTestSupport.makeEditor("# One\nfirst\n## Sub\nsub text\n\n# Two\nsecond")
        view.setFolded(true, line: 0)
        #expect(isHidden("first", in: view))
        #expect(isHidden("sub text", in: view))
        #expect(!isHidden("Two", in: view))
        #expect(!isHidden("second", in: view))
        #expect(view.string == "# One\nfirst\n## Sub\nsub text\n\n# Two\nsecond") // The text itself is untouched.
    }

    @Test func foldingAListItemHidesTheItemsUnderIt() {
        let view = EditorTestSupport.makeEditor("- parent\n  - child\n    - grandchild\n- sibling")
        let parent = location(of: "- parent", in: view)
        #expect(view.isFoldable(parent))
        #expect(!view.isFoldable(location(of: "- sibling", in: view)))
        view.setFolded(true, line: parent)
        #expect(isHidden("child", in: view))
        #expect(isHidden("grandchild", in: view))
        #expect(!isHidden("sibling", in: view))
    }

    @Test func unfoldingShowsTheLinesAgain() {
        let view = EditorTestSupport.makeEditor("- parent\n  - child\n- sibling")
        view.setFolded(true, line: 0)
        view.setFolded(false, line: 0)
        #expect(!isHidden("child", in: view))
        #expect(view.folds.isEmpty)
    }

    @Test func aFoldMovesWithTextTypedAboveIt() {
        let view = EditorTestSupport.makeEditor("intro\n- parent\n  - child")
        let parent = location(of: "- parent", in: view)
        view.setFolded(true, line: parent)
        view.setSelectedRange(NSRange(location: 0, length: 0))
        view.insertText("more ", replacementRange: NSRange(location: 0, length: 0))
        #expect(view.folds == [parent + 5])
        #expect(isHidden("child", in: view))
    }

    @Test func linesMovePastAFoldWithoutOpeningIt() {
        let view = EditorTestSupport.makeEditor("- parent\n\t- child one\n\t- child two\n- moving")
        view.setFolded(true, line: 0)
        view.setSelectedRange(NSRange(location: location(of: "moving", in: view), length: 0))
        view.moveLinesUp(nil)
        #expect(view.string == "- moving\n- parent\n\t- child one\n\t- child two")
        #expect(view.folds == [location(of: "- parent", in: view)])
        #expect(isHidden("child one", in: view))
        view.moveLinesDown(nil)
        #expect(view.string == "- parent\n\t- child one\n\t- child two\n- moving")
        #expect(view.folds == [0])
        #expect(isHidden("child two", in: view))
    }

    @Test func aFoldedLineMovesWithWhatItHides() {
        let view = EditorTestSupport.makeEditor("# Top\n## Folded\nhidden\n## Next\ntext")
        let folded = location(of: "## Folded", in: view)
        view.setFolded(true, line: folded)
        view.setSelectedRange(NSRange(location: folded + 3, length: 0))
        view.moveLinesUp(nil)
        #expect(view.string == "## Folded\nhidden\n# Top\n## Next\ntext")
        #expect(view.folds == [0])
        #expect(isHidden("hidden", in: view))
    }

    @Test func foldCommandFoldsTheItemTheCursorIsUnder() {
        let view = EditorTestSupport.makeEditor("# Head\nsome text\nmore")
        view.setSelectedRange(NSRange(location: location(of: "some", in: view) + 2, length: 0))
        view.foldLine(nil)
        #expect(view.folds == [0])
        #expect(isHidden("some text", in: view))
        // The cursor leaves the hidden lines for the folded one.
        #expect(view.selectedRange().location == 6)
    }

    /// Typing below folded sections leaves the view where it is. Each keystroke used to hide
    /// the folded lines again, throwing away the layout from the first of them, and the view
    /// scrolled by a guess at the note's new height and back, so the text jumped as you typed.
    @Test func typingBelowFoldsDoesNotScroll() throws {
        let paragraph = "A paragraph of notes for the day, long enough to wrap onto a second line in the editor column.\n\n"
        let days = ["Monday", "Tuesday", "Wednesday", "Thursday"].map { day in
            "## \(day)\n- To do\n\t- [ ] one\n\t- [ ] two\n- Headlines\n\n" + String(repeating: paragraph, count: 6)
        }.joined()
        let view = EditorTestSupport.makeEditor("# Week\n\n" + days + "## Next week\n\n- \n\n## Reflections\n\n" + String(repeating: paragraph, count: 40),
                                                width: 760, height: 700)
        for day in ["Monday", "Tuesday", "Wednesday"] { view.setFolded(true, line: location(of: "## \(day)", in: view)) }
        let clip = try #require(view.enclosingScrollView?.contentView)
        let layoutManager = try #require(view.layoutManager)
        layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: (view.string as NSString).length))
        let typing = location(of: "- \n\n## Reflections", in: view) + 2
        let line = layoutManager.lineFragmentRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: typing), effectiveRange: nil)
        clip.scroll(to: NSPoint(x: 0, y: (line.minY + view.textContainerOrigin.y - 300).rounded()))
        view.setSelectedRange(NSRange(location: typing, length: 0))

        var scrolledTo: [CGFloat] = []
        clip.postsBoundsChangedNotifications = true
        let observer = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: nil) { _ in
            MainActor.assumeIsolated { scrolledTo.append(clip.bounds.minY) }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        let start = clip.bounds.minY
        for key in ["W", "h", "a", "t", "\n", "o", "k"] {
            if key == "\n" { view.insertNewline(nil) } else { view.insertText(key, replacementRange: NSRange(location: NSNotFound, length: 0)) }
        }
        #expect(scrolledTo.allSatisfy { abs($0 - start) < 1 }, "scrolled from \(start) to \(scrolledTo)")
        #expect(isHidden("Monday", in: view) == false)
        #expect(isHidden("[ ] one", in: view))
    }
}
