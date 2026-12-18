import AppKit
import Testing
@testable import EditorKit

/// Join Lines: text pasted with a break at the end of every line, back into paragraphs.
@MainActor
struct JoinLinesTests {
    private func joined(_ text: String, selecting selected: String? = nil, cursorAfter: String? = nil) -> (String, NSRange)? {
        let ns = text as NSString
        let selection = selected.map { ns.range(of: $0) }
            ?? cursorAfter.map { NSRange(location: NSMaxRange(ns.range(of: $0)), length: 0) }
            ?? NSRange(location: 0, length: ns.length)
        guard let edit = MarkdownEditing(text: text, selection: selection).joiningLines() else { return nil }
        return (ns.replacingCharacters(in: edit.range, with: edit.replacement), edit.selection)
    }

    @Test func pastedLinesBecomeOneParagraph() {
        let text = "and \n\nBetter digital systems will also allow \nservices to share information and work \ntogether, rather than leaving patients to\njoin up their own care.\n"
        let (result, selection) = joined(text)!
        #expect(result == "and\n\nBetter digital systems will also allow services to share information and work together, rather than leaving patients to join up their own care.\n")
        #expect((result as NSString).substring(with: selection) == String(result.dropLast()))
    }

    @Test func runsOfBlankLinesBecomeOne() {
        #expect(joined("One\ntwo\n\n\n\nThree\nfour")?.0 == "One two\n\nThree four")
    }

    @Test func markdownBlocksKeepTheirOwnLines() {
        let text = "# Heading\nText that\nwraps\n- An item\nthat wraps\n- Another\n> A quote\n> that wraps\n```\nkeep\nthese\n```\n| a | b |\n| - | - |"
        #expect(joined(text)?.0 == "# Heading\nText that wraps\n- An item that wraps\n- Another\n> A quote that wraps\n```\nkeep\nthese\n```\n| a | b |\n| - | - |")
    }

    @Test func aHyphenEndingAWordJoinsWithoutASpace() {
        #expect(joined("a well-\nknown fact")?.0 == "a well-known fact")
        #expect(joined("a pause -\nthen more")?.0 == "a pause - then more")
    }

    @Test func withNoSelectionTheLineJoinsTheNext() {
        let text = "First line \n   second line\nthird\n"
        let (result, selection) = joined(text, cursorAfter: "First")!
        #expect(result == "First line second line\nthird\n")
        #expect(selection == NSRange(location: 10, length: 0))
        // The last line has nothing to join, and keeps its break.
        #expect(joined("only\n", cursorAfter: "only") == nil)
    }

    @Test func onlyTheSelectedLinesJoin() {
        let text = "keep\nthis\njoin\nthese\nkeep\nthat"
        #expect(joined(text, selecting: "join\nthese")?.0 == "keep\nthis\njoin these\nkeep\nthat")
    }

    @Test func theFrontmatterIsLeftAlone() {
        #expect(joined("---\na: 1\nb: 2\n---\nText") == nil)
    }

    @Test func editorJoinsAsOneUndoableStep() {
        let note = "Better digital systems\nwill also allow\nservices to share.\n"
        let view = EditorTestSupport.makeEditor(note)
        view.setSelectedRange(NSRange(location: 0, length: (note as NSString).length))
        view.joinLines(nil)
        #expect(view.string == "Better digital systems will also allow services to share.\n")
        view.undoManager?.undo()
        #expect(view.string == note)
    }
}
