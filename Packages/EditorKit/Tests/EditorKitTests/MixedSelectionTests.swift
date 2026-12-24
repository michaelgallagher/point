import AppKit
import Testing
@testable import EditorKit

/// Formatting a selection that's partly that way already: what's there is kept or joined,
/// never doubled or lost, and one undo takes it all back.
@MainActor
struct MixedSelectionTests {
    /// The text after a command, with what's selected in `|…|`, as `marked` has it before.
    private func run(_ marked: String, _ command: (MarkdownTextView) -> Void) -> String {
        let parts = marked.components(separatedBy: "|"), text = parts.joined()
        let view = EditorTestSupport.makeEditor(text)
        let start = (parts[0] as NSString).length
        view.setSelectedRange(NSRange(location: start, length: (parts[1] as NSString).length))
        command(view)
        let result = view.string as NSString, selection = view.selectedRange()
        let shown = result.substring(to: selection.location) + "|" + result.substring(with: selection) + "|" + result.substring(from: NSMaxRange(selection))
        if view.string != text {
            view.undoManager?.undo()
            #expect(view.string == text, "one undo takes it back")
        }
        return shown
    }

    @Test func boldTakesInTheBoldAlreadyThere() {
        #expect(run("|**one** two|") { $0.toggleBold(nil) } == "**|one two|**")
        #expect(run("|one **two**| three") { $0.toggleBold(nil) } == "**|one two|** three")
        #expect(run("|one **two** three| four") { $0.toggleBold(nil) } == "**|one two three|** four")
        #expect(run("|**one** and **two**|") { $0.toggleBold(nil) } == "**|one and two|**")
    }

    @Test func aSelectionThatEndsInsideAStyleJoinsIt() {
        #expect(run("**one t|wo** three| four") { $0.toggleBold(nil) } == "**one t|wo three|** four")
        #expect(run("zero |one **tw|o** three") { $0.toggleBold(nil) } == "zero **|one tw|o** three")
    }

    @Test func theOtherStylesToo() {
        #expect(run("|*one* two|") { $0.toggleItalic(nil) } == "*|one two|*")
        #expect(run("|==one== two|") { $0.toggleHighlight(nil) } == "==|one two|==")
        #expect(run("|~~one~~ two|") { $0.toggleStrikethrough(nil) } == "~~|one two|~~")
        #expect(run("|`one` two|") { $0.toggleCode(nil) } == "`|one two|`")
    }

    @Test func otherStylesInsideAreKept() {
        #expect(run("|*one* two|") { $0.toggleBold(nil) } == "**|*one* two|**")
        #expect(run("|**one *and*** two|") { $0.toggleBold(nil) } == "**|one *and* two|**")
    }

    @Test func onAndOffAgain() {
        #expect(run("|**one** two|") { $0.toggleBold(nil); $0.toggleBold(nil) } == "|one two|")
        // A space picked up with a bold word doesn't stop the bold coming off.
        #expect(run("a| **one** |b") { $0.toggleBold(nil) } == "a |one| b")
    }

    @Test func aChecklistKeepsItsTicks() {
        #expect(run("|- [x] one\ntwo\n- three|") { $0.toggleChecklist(nil) } == "|- [x] one\n- [ ] two\n- [ ] three|")
        #expect(run("|- [ ] one\n* [X] two\n1. three|") { $0.toggleChecklist(nil) } == "|- [ ] one\n- [x] two\n- [ ] three|")
        #expect(run("|\t- [x] one\n\t- two|") { $0.toggleChecklist(nil) } == "|\t- [x] one\n\t- [ ] two|")
        // All tasks already: the list comes off.
        #expect(run("|- [x] one\n- [ ] two|") { $0.toggleChecklist(nil) } == "|one\ntwo|")
    }

    @Test func otherLineStylesOnAMixture() {
        #expect(run("|- one\ntwo|") { $0.toggleBulletList(nil) } == "|- one\n- two|")
        #expect(run("|1. one\ntwo|") { $0.toggleNumberedList(nil) } == "|1. one\n2. two|")
        #expect(run("|## one\ntwo|") { $0.makeHeading2(nil) } == "|## one\n## two|")
        #expect(run("|## one\n\n## two|") { $0.makeHeading2(nil) } == "|one\n\ntwo|")
        #expect(run("|# one\n\ntwo|") { $0.makeHeading2(nil) } == "|## one\n\n## two|")
        #expect(run("|> one\ntwo|") { $0.toggleBlockQuote(nil) } == "|> one\n> two|")
        #expect(run("|> one\n> two|") { $0.toggleBlockQuote(nil) } == "|one\ntwo|")
    }
}
