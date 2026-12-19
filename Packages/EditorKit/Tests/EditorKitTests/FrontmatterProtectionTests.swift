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
}
