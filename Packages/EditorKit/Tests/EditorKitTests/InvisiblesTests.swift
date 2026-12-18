import AppKit
import Testing
@testable import EditorKit

/// Show Invisibles' kinds of character, and finding and cleaning up the odd ones.
@MainActor
struct InvisiblesTests {
    private func kinds(_ string: String) -> [Invisibles.Kind?] {
        let text = string as NSString
        return (0..<text.length).map { Invisibles.kind(at: $0, in: text) }
    }

    @Test func usualAndOddKinds() {
        #expect(kinds("a b\tc\n") == [nil, .space, nil, .tab, nil, .lineBreak])
        #expect(kinds("a\u{00A0}b\u{202F}c") == [nil, .oddSpace, nil, .oddSpace, nil])
        #expect(kinds("a\u{200B}b\u{FEFF}c\u{00AD}d") == [nil, .zeroWidth, nil, .zeroWidth, nil, .zeroWidth, nil])
        #expect(kinds("a\u{2028}b") == [nil, .oddBreak, nil])
    }

    @Test func joinersInEmojiAreLeftAlone() {
        let text = "👩\u{200D}💻" as NSString
        // After 👩's two UTF-16 units.
        #expect(text.character(at: 2) == 0x200D)
        #expect(Invisibles.kind(at: 2, in: text) == nil)
        #expect(Invisibles.kind(at: 1, in: "a\u{200D}b" as NSString) == .zeroWidth)
    }

    @Test func nextOddWrapsRound() {
        let text = "x\u{00A0}y z\u{200B}" as NSString
        let all = NSRange(location: 0, length: text.length)
        #expect(Invisibles.nextOdd(after: 0, in: text, within: all) == NSRange(location: 1, length: 1))
        #expect(Invisibles.nextOdd(after: 2, in: text, within: all) == NSRange(location: 5, length: 1))
        #expect(Invisibles.nextOdd(after: 6, in: text, within: all) == NSRange(location: 1, length: 1))
        #expect(Invisibles.nextOdd(after: 0, in: "plain text\tand tabs" as NSString, within: NSRange(location: 0, length: 19)) == nil)
    }

    @Test func cleanUpReplacesAndRemoves() {
        let text = "One\u{00A0}two\u{200B} three\u{2028}four  \n\tfive 👩\u{200D}💻" as NSString
        let edit = Invisibles.cleanUp(text, within: NSRange(location: 0, length: text.length), selection: NSRange(location: text.length, length: 0))!
        let result = text.replacingCharacters(in: edit.range, with: edit.replacement)
        // Trailing spaces, tabs and the emoji's joiner mean something, and stay.
        #expect(result == "One two three\nfour  \n\tfive 👩\u{200D}💻")
        #expect(edit.selection == NSRange(location: (result as NSString).length, length: 0))
    }

    @Test func cleanUpKeepsTheSelectionOnItsText() {
        let text = "a\u{200B}\u{200B}b\u{00A0}word\u{200B}c" as NSString
        let word = text.range(of: "word")
        let edit = Invisibles.cleanUp(text, within: NSRange(location: 0, length: text.length), selection: word)!
        let result = text.replacingCharacters(in: edit.range, with: edit.replacement) as NSString
        #expect(result.substring(with: edit.selection) == "word")
    }

    @Test func cleanUpWithNothingOddIsNil() {
        let text = "Nothing odd here.\n\tJust a tab." as NSString
        #expect(Invisibles.cleanUp(text, within: NSRange(location: 0, length: text.length), selection: NSRange()) == nil)
    }

    @Test func editorCleansUpAsOneUndoableStep() {
        let view = EditorTestSupport.makeEditor("---\ntitle: a\u{00A0}b\n---\nOne\u{00A0}two\u{200B}\n")
        view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0))
        view.cleanUpInvisibleCharacters(nil)
        // The hidden frontmatter, edited as properties, is left alone.
        #expect(view.string == "---\ntitle: a\u{00A0}b\n---\nOne two\n")
        view.undoManager?.undo()
        #expect(view.string == "---\ntitle: a\u{00A0}b\n---\nOne\u{00A0}two\u{200B}\n")
    }

    @Test func editorFindsTheNextOddCharacter() {
        let view = EditorTestSupport.makeEditor("One\u{00A0}two three\u{200B}four")
        view.setSelectedRange(NSRange(location: 0, length: 0))
        view.findNextInvisibleCharacter(nil)
        #expect(view.selectedRange() == NSRange(location: 3, length: 1))
        view.findNextInvisibleCharacter(nil)
        #expect(view.selectedRange() == NSRange(location: 13, length: 1))
        view.findNextInvisibleCharacter(nil)
        #expect(view.selectedRange() == NSRange(location: 3, length: 1))
    }

    /// For looking at: the marks drawn, light and dark, in the scratch folder if set.
    @Test func snapshot() throws {
        guard let folder = ProcessInfo.processInfo.environment["POINT_SNAPSHOT_DIR"] else { return }
        let note = "# A heading with spaces\n\nPlain text with spaces.\tA tab.\nA non\u{00A0}breaking space, a zero\u{200B}width space, and a line\u{2028}separator.\n\n- A list item\n- [ ] A task\n\n> A quote\n\n```\ncode  with  spaces\n```\n"
        let view = EditorTestSupport.makeEditor(note, width: 600, height: 500)
        view.showsInvisibles = true
        try EditorTestSupport.snapshot(view, to: URL(fileURLWithPath: folder).appendingPathComponent("invisibles-light.png"))
        try EditorTestSupport.snapshot(view, to: URL(fileURLWithPath: folder).appendingPathComponent("invisibles-dark.png"), appearance: .darkAqua)
    }
}
