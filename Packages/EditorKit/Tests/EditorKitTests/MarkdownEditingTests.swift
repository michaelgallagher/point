import AppKit
import Testing
@testable import EditorKit

/// The iPhone's formatting commands against the Mac's: from the same text and selection, each
/// must leave the same text and selection as `MarkdownTextView` does.
@MainActor
struct MarkdownEditingTests {
    /// A command, as each editor has it.
    struct Command: CustomTestStringConvertible, Sendable {
        let name: String
        let mac: @MainActor @Sendable (MarkdownTextView) -> Void
        let phone: @Sendable (MarkdownEditing) -> MarkdownEdit?
        var testDescription: String { name }
    }

    nonisolated static let commands = [
        Command(name: "bold", mac: { $0.toggleBold(nil) }, phone: { $0.toggleBold() }),
        Command(name: "italic", mac: { $0.toggleItalic(nil) }, phone: { $0.toggleItalic() }),
        Command(name: "highlight", mac: { $0.toggleHighlight(nil) }, phone: { $0.toggleHighlight() }),
        Command(name: "strikethrough", mac: { $0.toggleStrikethrough(nil) }, phone: { $0.toggleStrikethrough() }),
        Command(name: "code", mac: { $0.toggleCode(nil) }, phone: { $0.toggleCode() }),
        Command(name: "body", mac: { $0.makeBodyText(nil) }, phone: { $0.setHeading(0) }),
        Command(name: "h1", mac: { $0.makeHeading1(nil) }, phone: { $0.setHeading(1) }),
        Command(name: "h2", mac: { $0.makeHeading2(nil) }, phone: { $0.setHeading(2) }),
        Command(name: "quote", mac: { $0.toggleBlockQuote(nil) }, phone: { $0.toggleBlockQuote() }),
        Command(name: "bullets", mac: { $0.toggleBulletList(nil) }, phone: { $0.toggleBulletList() }),
        Command(name: "checklist", mac: { $0.toggleChecklist(nil) }, phone: { $0.toggleChecklist() }),
        Command(name: "numbered", mac: { $0.toggleNumberedList(nil) }, phone: { $0.toggleNumberedList() }),
        Command(name: "indent", mac: { $0.indentLines(nil) }, phone: { $0.indent() }),
        Command(name: "outdent", mac: { $0.outdentLines(nil) }, phone: { $0.outdent() }),
        Command(name: "return", mac: { $0.insertNewline(nil) }, phone: { $0.newline() }),
    ]

    /// Notes to try each command on, with the selection as `|` (a cursor) or `|…|` (a range).
    static let cases = [
        "|",
        "plain wo|rd here",
        "plain |word| here",
        "plain| |here",
        "**bo|ld** text",
        "*it|alic* and **bold**",
        "see [[Road|map]] now",
        "a [we|b](https://example.com) link",
        "==high|light==",
        "`co|de`",
        "# Hea|ding",
        "## Hea|ding",
        "## |Heading",
        "a\n### |Heading",
        "## |",
        "- a bul|let",
        "* a bul|let",
        "\t- nes|ted",
        "    - nes|ted",
        "- [ ] a ta|sk",
        "- [x] do|ne",
        "1. fir|st",
        "9) nin|th",
        "- |",
        "\t- |",
        "- [ ] |",
        "1. |",
        "> quo|ted",
        "> first\n> |",
        "> [!note] A call|out\n> text",
        "|one\ntwo\nthree|",
        "- one|\n- two\n- three|",
        "- one\n- tw|o\nafter",
        "---\ntitle: x\n---\nBody te|xt",
        "```|",
        "```swift|",
        "```swift  |",
        "  ```|",
        "~~~~|\nsome code",
        "```|\ncode\n```",
        "```sw|ift",
        "```list|",
        "```list|\nafter",
        "text\n```|",
    ]

    /// `marked` without its bars, and the selection they mark.
    static func parse(_ marked: String) -> (String, NSRange) {
        let parts = marked.components(separatedBy: "|")
        let start = (parts[0] as NSString).length
        let length = parts.count == 3 ? (parts[1] as NSString).length : 0
        return (parts.joined(), NSRange(location: start, length: length))
    }

    @Test(arguments: commands)
    func matchesTheMac(command: Command) {
        for marked in Self.cases {
            let (text, selection) = Self.parse(marked)
            let view = EditorTestSupport.makeEditor(text, height: 300)
            view.setSelectionDirectly(selection)
            command.mac(view)

            let edit = command.phone(MarkdownEditing(text: text, selection: selection))
            var phoneText = text
            var phoneSelection = selection
            if let edit {
                phoneText = (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
                phoneSelection = edit.selection
            } else if command.name == "return" {
                // An ordinary line break, which the text view makes itself.
                phoneText = (text as NSString).replacingCharacters(in: selection, with: "\n")
                phoneSelection = NSRange(location: selection.location + 1, length: 0)
            }
            #expect(phoneText == view.string, "\(command.name) on \(marked.debugDescription)")
            #expect(phoneSelection == view.selectedRange(), "\(command.name) on \(marked.debugDescription)")
        }
    }

    @Test func fencesCloseThemselves() {
        func returned(_ marked: String) -> String {
            let (text, selection) = Self.parse(marked)
            guard let edit = MarkdownEditing(text: text, selection: selection).newline() else { return "none" }
            let result = (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement) as NSString
            return result.replacingCharacters(in: edit.selection, with: "|")
        }
        #expect(returned("```|") == "```\n|\n```")
        #expect(returned("```swift  |") == "```swift\n|\n```")
        #expect(returned("  ~~~~|\nsome code") == "  ~~~~\n  |\n  ~~~~\nsome code")
        // Closed already, or the cursor in the fence's language: an ordinary line break.
        #expect(returned("```|\ncode\n```") == "none")
        #expect(returned("```sw|ift") == "none")
        #expect(returned("`code`|") == "none")
        // A list is closed at once, the cursor after it.
        #expect(returned("```list|") == "```list\n```\n|")
        #expect(returned("```list|\nafter") == "```list\n```\n|after")
    }

    @Test func wikiLinks() {
        let empty = MarkdownEditing(text: "a ", selection: NSRange(location: 2, length: 0)).wikiLink()
        #expect(empty == MarkdownEdit(range: NSRange(location: 2, length: 0), replacement: "[[]]", selection: NSRange(location: 4, length: 0)))
        let word = MarkdownEditing(text: "a note", selection: NSRange(location: 2, length: 4)).wikiLink()
        #expect(word == MarkdownEdit(range: NSRange(location: 2, length: 4), replacement: "[[note]]", selection: NSRange(location: 10, length: 0)))
    }

    @Test func findsWhatCanBeCompleted() {
        func completion(_ marked: String) -> MarkdownEditing.Completion? {
            let (text, selection) = Self.parse(marked)
            return MarkdownEditing.completion(in: text, at: selection.location)
        }
        #expect(completion("see [[Te|")?.partial == "Te")
        #expect(completion("see [[Te|")?.kind == .note)
        #expect(completion("see [[|]]")?.partial == "")
        #expect(completion("see [[Team]] and|") == nil)
        #expect(completion("#wo|")?.partial == "wo")
        #expect(completion("a #work/po|")?.partial == "work/po")
        #expect(completion("a #work/po|")?.kind == .tag)
        #expect(completion("# Hea|ding") == nil)
        #expect(completion("a#b|") == nil)
        #expect(completion("see (#wo|")?.kind == .tag)
        #expect(completion("see (#wo|")?.partial == "wo")
        #expect(completion("[part](#he|") == nil)
        #expect(completion("plain|") == nil)
        #expect(completion("met @Sa|")?.kind == .person)
        #expect(completion("met @Sa|")?.partial == "Sa")
        #expect(completion("@|")?.partial == "")
        #expect(completion("(@O'Ne|")?.partial == "O'Ne")
        #expect(completion("met @Sam and|") == nil)
        #expect(completion("me@example|") == nil)
        #expect(completion("[[@Sa|")?.kind == .note)
        #expect(completion("@Sam #wo|")?.kind == .tag)
        #expect(completion("one @Sa\ntwo|") == nil)
    }

    @Test func completes() {
        let open = "see [[Te"
        let openEdit = MarkdownEditing(text: open, selection: NSRange(location: 8, length: 0))
            .complete(MarkdownEditing.completion(in: open, at: 8)!, with: "Team sync")
        #expect(openEdit == MarkdownEdit(range: NSRange(location: 6, length: 2), replacement: "Team sync]]", selection: NSRange(location: 17, length: 0)))

        let closed = "[[]] after"
        let closedEdit = MarkdownEditing(text: closed, selection: NSRange(location: 2, length: 0))
            .complete(MarkdownEditing.completion(in: closed, at: 2)!, with: "Team")
        #expect(closedEdit == MarkdownEdit(range: NSRange(location: 2, length: 0), replacement: "Team", selection: NSRange(location: 8, length: 0)))

        let middle = "[[Team sync]] after"
        let middleEdit = MarkdownEditing(text: middle, selection: NSRange(location: 4, length: 0))
            .complete(MarkdownEditing.completion(in: middle, at: 4)!, with: "Tea party")
        #expect(middleEdit == MarkdownEdit(range: NSRange(location: 2, length: 9), replacement: "Tea party", selection: NSRange(location: 13, length: 0)))

        let tag = "a #wo"
        let tagEdit = MarkdownEditing(text: tag, selection: NSRange(location: 5, length: 0))
            .complete(MarkdownEditing.completion(in: tag, at: 5)!, with: "work")
        #expect(tagEdit == MarkdownEdit(range: NSRange(location: 3, length: 2), replacement: "work ", selection: NSRange(location: 8, length: 0)))

        // In parentheses, no space after it: what comes next is usually the closing one.
        let inside = "a (#wo"
        let insideEdit = MarkdownEditing(text: inside, selection: NSRange(location: 6, length: 0))
            .complete(MarkdownEditing.completion(in: inside, at: 6)!, with: "work")
        #expect(insideEdit == MarkdownEdit(range: NSRange(location: 4, length: 2), replacement: "work", selection: NSRange(location: 8, length: 0)))

        let person = "met @Sa today"
        let personEdit = MarkdownEditing(text: person, selection: NSRange(location: 7, length: 0))
            .complete(MarkdownEditing.completion(in: person, at: 7)!, with: "Sam Lee")
        #expect(personEdit == MarkdownEdit(range: NSRange(location: 4, length: 3), replacement: "[[Sam Lee]]", selection: NSRange(location: 15, length: 0)))
    }
}

@MainActor
struct MoveLinesTests {
    private func moved(_ marked: String, down: Bool) -> String {
        let (text, selection) = MarkdownEditingTests.parse(marked)
        guard let edit = MarkdownEditing(text: text, selection: selection).moveLines(down: down) else { return "none" }
        let result = (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement) as NSString
        return result.replacingCharacters(in: NSRange(location: edit.selection.location, length: 0), with: "|")
    }

    @Test func movesTheLineDownAndUp() {
        #expect(moved("- one|\n- two\n- three", down: true) == "- two\n- one|\n- three")
        #expect(moved("- one\n- two\n- th|ree", down: false) == "- one\n- th|ree\n- two")
        #expect(moved("- one\n- t|wo", down: true) == "none")
        #expect(moved("- o|ne\n- two", down: false) == "none")
    }

    @Test func neverIntoTheProperties() {
        #expect(moved("---\na: 1\n---\nfi|rst\nsecond", down: false) == "none")
        #expect(moved("---\na: 1\n---\nfirst\nsec|ond", down: false) == "---\na: 1\n---\nsec|ond\nfirst")
    }
}

@MainActor
struct ListHighlightEditingTests {
    private func highlighted(_ marked: String, with character: Character?) -> String {
        let (text, selection) = MarkdownEditingTests.parse(marked)
        guard let edit = MarkdownEditing(text: text, selection: selection).highlightListItems(with: character, among: ["!", "?"]) else { return "none" }
        let result = (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement) as NSString
        return result.replacingCharacters(in: NSRange(location: edit.selection.location, length: 0), with: "|")
    }

    @Test func highlightsReplacesAndRemoves() {
        #expect(highlighted("- one|\n- two", with: "!") == "- ! one|\n- two")
        #expect(highlighted("- ? on|e", with: "!") == "- ! on|e")
        #expect(highlighted("- ? on|e", with: nil) == "- on|e")
        #expect(highlighted("- on|e", with: nil) == "none")
        #expect(highlighted("plain| text", with: "!") == "none")
    }
}
