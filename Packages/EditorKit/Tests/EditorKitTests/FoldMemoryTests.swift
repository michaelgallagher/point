import AppKit
import Testing
@testable import EditorKit

/// Folds remembered as lines of text, and put back when the note opens again.
@MainActor
struct FoldMemoryTests {
    private func location(of text: String, in view: MarkdownTextView) -> Int {
        (view.string as NSString).range(of: text).location
    }

    private func isHidden(_ text: String, in view: MarkdownTextView) -> Bool {
        let range = (view.string as NSString).range(of: text)
        return (range.location..<NSMaxRange(range)).allSatisfy(view.isHidden)
    }

    @Test func foldsAreRememberedByTheirLines() {
        let view = EditorTestSupport.makeEditor("# One\nfirst\n- item\n  - child\n# Two\nsecond")
        view.setFolded(true, line: location(of: "- item", in: view))
        view.setFolded(true, line: 0)
        #expect(view.foldMarks == [FoldMark(line: "# One", occurrence: 0), FoldMark(line: "- item", occurrence: 0)])
    }

    @Test func foldsComeBackWhenTheNoteOpensAgain() {
        let note = "# One\nfirst\n# Two\nsecond"
        let first = EditorTestSupport.makeEditor(note)
        first.setFolded(true, line: location(of: "# Two", in: first))
        let marks = first.foldMarks

        let reopened = EditorTestSupport.makeEditor(note)
        reopened.restoreFolds(marks)
        #expect(isHidden("second", in: reopened))
        #expect(!isHidden("first", in: reopened))
    }

    @Test func foldsAreFoundAfterTheNoteChangesElsewhere() {
        let marks = [FoldMark(line: "## Later", occurrence: 0), FoldMark(line: "## Gone", occurrence: 0)]
        let view = EditorTestSupport.makeEditor("# New heading on top\nnew text\n## Later\nlater text\n")
        view.restoreFolds(marks)
        #expect(isHidden("later text", in: view))
        #expect(view.foldMarks == [FoldMark(line: "## Later", occurrence: 0)])
    }

    @Test func linesReadingTheSameAreTold() {
        let note = "- same\n  - first child\n- same\n  - second child\n"
        let view = EditorTestSupport.makeEditor(note)
        view.setFolded(true, line: location(of: "- same\n  - second", in: view))
        #expect(view.foldMarks == [FoldMark(line: "- same", occurrence: 1)])
        let reopened = EditorTestSupport.makeEditor(note)
        reopened.restoreFolds(view.foldMarks)
        #expect(isHidden("second child", in: reopened))
        #expect(!isHidden("first child", in: reopened))
    }

    @Test func foldingTellsTheAppButOpeningANoteDoesnt() {
        let view = EditorTestSupport.makeEditor("# One\nfirst")
        var changes = 0
        view.onFoldsChange = { changes += 1 }
        view.restoreFolds([FoldMark(line: "# One", occurrence: 0)])
        view.load("# Other\ntext")
        #expect(changes == 0)
        view.setFolded(true, line: 0)
        #expect(changes == 1)
    }

    @Test func revealingTextInAFoldUnfoldsIt() {
        let view = EditorTestSupport.makeEditor("# One\n- item\n  - deep text\n# Two")
        view.setFolded(true, line: location(of: "- item", in: view))
        view.setFolded(true, line: 0)
        view.reveal((view.string as NSString).range(of: "deep text"))
        #expect(!isHidden("deep text", in: view))
        #expect(view.folds.isEmpty)
    }
}
