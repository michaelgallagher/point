import AppKit
import Testing
@testable import EditorKit

/// The frontmatter, hidden and edited as properties, can't be selected or deleted as text.
@MainActor
struct FrontmatterProtectionTests {
    private let note = "---\ntags: [work]\nstatus: draft\n---\nFirst line\nSecond line"

    @Test func selectAllThenDeleteKeepsTheProperties() {
        let view = EditorTestSupport.makeEditor(note, height: 400)
        view.selectAll(nil)
        view.deleteBackward(nil)
        #expect(view.string == "---\ntags: [work]\nstatus: draft\n---\n")
    }

    @Test func aSelectionStopsAtTheBody() {
        let view = EditorTestSupport.makeEditor(note, height: 400)
        let body = (note as NSString).range(of: "First").location
        view.setSelectedRange(NSRange(location: 2, length: body + 3))
        #expect(view.selectedRange() == NSRange(location: body, length: 5))
    }

    @Test func backspaceAtTheBodysStartLeavesTheFrontmatter() {
        let view = EditorTestSupport.makeEditor(note, height: 400)
        let body = (note as NSString).range(of: "First").location
        view.setSelectedRange(NSRange(location: body, length: 0))
        view.deleteBackward(nil)
        #expect(view.string == note)
    }

    @Test func showingMarkdownSelectsEverything() {
        let view = EditorTestSupport.makeEditor(note, height: 400)
        view.showsMarkdown = true
        view.selectAll(nil)
        #expect(view.selectedRange() == NSRange(location: 0, length: (note as NSString).length))
    }

    // The blank line under the properties goes with them, so the note keeps its gap.

    private let gapped = "---\ntags: [work]\n---\n\nFirst line\nSecond line"

    @Test func theBodyStartsAfterTheBlankLine() {
        let view = EditorTestSupport.makeEditor(gapped, height: 400)
        #expect(view.bodyStart == (gapped as NSString).range(of: "First").location)
    }

    @Test func typingAtTheBodysStartKeepsTheBlankLine() {
        let view = EditorTestSupport.makeEditor(gapped, height: 400)
        view.setSelectedRange(NSRange(location: 0, length: 0))
        view.setSelectedRange(NSRange(location: view.bodyStart, length: 0))
        view.insertText("New ", replacementRange: view.selectedRange())
        #expect(view.string == "---\ntags: [work]\n---\n\nNew First line\nSecond line")
    }

    @Test func backspaceAtTheBodysStartKeepsTheBlankLine() {
        let view = EditorTestSupport.makeEditor(gapped, height: 400)
        view.setSelectedRange(NSRange(location: view.bodyStart, length: 0))
        view.deleteBackward(nil)
        #expect(view.string == gapped)
    }

    @Test func selectAllThenDeleteKeepsTheBlankLine() {
        let view = EditorTestSupport.makeEditor(gapped, height: 400)
        view.selectAll(nil)
        view.deleteBackward(nil)
        #expect(view.string == "---\ntags: [work]\n---\n\n")
    }

    @Test func typingInAnEmptyBodyGoesUnderTheBlankLine() {
        let view = EditorTestSupport.makeEditor("---\ntags: [work]\n---\n\n", height: 400)
        view.setSelectedRange(NSRange(location: view.bodyStart, length: 0))
        view.insertText("Hello", replacementRange: view.selectedRange())
        #expect(view.string == "---\ntags: [work]\n---\n\nHello")
    }

    @Test func aLineWithTextUnderThePropertiesIsTheBody() {
        let view = EditorTestSupport.makeEditor(note, height: 400)
        #expect(view.bodyStart == (note as NSString).range(of: "First").location)
    }

    // Properties put in above the cursor leave it in the body, so what's typed next doesn't go
    // in before the opening `---`, which then isn't frontmatter any more.

    @Test func namingAnEmptyNoteLeavesTheCursorInTheBody() {
        let view = EditorTestSupport.makeEditor("", height: 400)
        view.reload("---\ntitle: Books - 2027\n---\n")
        #expect(view.selectedRange() == NSRange(location: view.bodyStart, length: 0))
        view.insertNewline(nil)
        view.insertText("January", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(view.string == "---\ntitle: Books - 2027\n---\n\nJanuary")
    }

    @Test func namingANoteWithTheCursorAtItsStartKeepsItBeforeTheText() {
        let view = EditorTestSupport.makeEditor("First line", height: 400)
        view.setSelectedRange(NSRange(location: 0, length: 0))
        view.reload("---\ntitle: Books\n---\nFirst line")
        view.insertText("My ", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(view.string == "---\ntitle: Books\n---\nMy First line")
    }

    @Test func aFirstPropertyLeavesTheCursorInTheBodyAndSoDoesRedoingIt() {
        let view = EditorTestSupport.makeEditor("First line", height: 400)
        view.setSelectedRange(NSRange(location: 0, length: 0))
        view.applyEdit(replacing: NSRange(location: 0, length: 0), with: "---\ntype: book\n---\n")
        #expect(view.selectedRange() == NSRange(location: view.bodyStart, length: 0))
        view.undoManager?.undo()
        #expect(view.string == "First line")
        view.undoManager?.redo()
        #expect(view.selectedRange() == NSRange(location: view.bodyStart, length: 0))
    }

    @Test func hidingTheMarkdownTakesTheCursorOutOfTheProperties() {
        let view = EditorTestSupport.makeEditor(note, height: 400)
        view.showsMarkdown = true
        view.setSelectedRange(NSRange(location: 0, length: 0))
        view.showsMarkdown = false
        view.insertNewline(nil)
        #expect(view.string == "---\ntags: [work]\nstatus: draft\n---\n\nFirst line\nSecond line")
    }
}
