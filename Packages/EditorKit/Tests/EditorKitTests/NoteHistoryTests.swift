import AppKit
import Testing
@testable import EditorKit

/// Each note's undo is its own, and lasts while the note is out of sight.
@MainActor
struct NoteHistoryTests {
    private func type(_ text: String, in view: MarkdownTextView) {
        for letter in text { view.insertText(String(letter), replacementRange: NSRange(location: NSNotFound, length: 0)) }
    }
    /// Lets the event end, as between one key and the next.
    private func next() async { try? await Task.sleep(for: .milliseconds(20)) }
    private func end(_ view: MarkdownTextView) { view.setSelectedRange(NSRange(location: (view.string as NSString).length, length: 0)) }

    /// A note shown again in a view of its own, with its undo.
    private func reopened(_ text: String, _ history: NoteHistory) -> MarkdownTextView {
        let view = EditorTestSupport.makeEditor(text, height: 300)
        view.keepUndo(in: history)
        return view
    }

    @Test func undoLastsWhileTheNoteIsOutOfSight() async {
        let history = NoteHistory()
        var first: MarkdownTextView? = reopened("one", history)
        end(first!)
        type(" two", in: first!)
        await next()
        first = nil
        let other = EditorTestSupport.makeEditor("another note", height: 300)
        end(other)
        type("!", in: other)
        let again = reopened("one two", history)
        again.undo(nil)
        #expect(again.string == "one")
        #expect(other.string == "another note!")
        again.redo(nil)
        #expect(again.string == "one two")
        #expect(again.selectedRange() == NSRange(location: 7, length: 0))
    }

    @Test func twoSidesOfAWindowDontShareUndo() {
        let left = EditorTestSupport.makeEditor("left", height: 300), right = EditorTestSupport.makeEditor("right", height: 300)
        end(left); type("1", in: left)
        end(right); type("2", in: right)
        left.undo(nil)
        #expect(left.string == "left")
        #expect(right.string == "right2")
    }

    @Test func wordsTypedTogetherAreOneStepAndALineEndsIt() async {
        let view = EditorTestSupport.makeEditor("", height: 300)
        for letter in "one two" { type(String(letter), in: view); await next() }
        view.insertNewline(nil); await next()
        for letter in "three" { type(String(letter), in: view); await next() }
        view.undo(nil)
        #expect(view.string == "one two\n")
        view.undo(nil)
        #expect(view.string == "")
        #expect(view.undoManager?.canUndo == false)
        view.redo(nil); view.redo(nil)
        #expect(view.string == "one two\nthree")
    }

    @Test func typingElsewhereAndDeletingAreStepsOfTheirOwn() async {
        let view = EditorTestSupport.makeEditor("middle", height: 300)
        end(view); type("a", in: view); await next()
        view.setSelectedRange(NSRange(location: 0, length: 0)); type("b", in: view); await next()
        end(view); view.deleteBackward(nil); await next(); view.deleteBackward(nil); await next()
        #expect(view.string == "bmiddl")
        view.undo(nil); #expect(view.string == "bmiddlea")
        view.undo(nil); #expect(view.string == "middlea")
        view.undo(nil); #expect(view.string == "middle")
    }

    @Test func composingIsOneStep() async {
        let view = EditorTestSupport.makeEditor("a ", height: 300)
        end(view)
        let none = NSRange(location: NSNotFound, length: 0)
        for text in ["k", "か", "かn", "かん"] { view.setMarkedText(text, selectedRange: NSRange(location: (text as NSString).length, length: 0), replacementRange: none); await next() }
        view.insertText("漢", replacementRange: none); await next()
        #expect(view.string == "a 漢")
        view.undo(nil)
        #expect(view.string == "a ")
    }

    // MARK: Changed elsewhere

    @Test func aChangeElsewhereMovesTheStepsWithTheText() async {
        let view = EditorTestSupport.makeEditor("top\nmiddle\nend", height: 300)
        end(view); type("!", in: view); await next()
        view.reload("new line\ntop\nmiddle\nend!")
        view.undo(nil)
        #expect(view.string == "new line\ntop\nmiddle\nend")
        view.reload("new line\ntop\nmiddle\nend\nand more")
        view.redo(nil)
        #expect(view.string == "new line\ntop\nmiddle\nend!\nand more")
    }

    @Test func aChangeOverWhatWasTypedEndsUndoThere() async {
        let view = EditorTestSupport.makeEditor("one two", height: 300)
        end(view); type(" three", in: view); await next()
        view.setSelectedRange(NSRange(location: 0, length: 0)); type("zero ", in: view); await next()
        view.reload("zero one two 3")
        view.undo(nil)
        #expect(view.string == "one two 3")
        #expect(view.undoManager?.canUndo == false)
    }

    @Test func aChangeWhileItWasClosedIsWorkedInToo() async {
        let history = NoteHistory()
        let view = reopened("body", history)
        end(view); type(" text", in: view); await next()
        let again = reopened("---\ntags: [a]\n---\nbody text", history)
        again.undo(nil)
        #expect(again.string == "---\ntags: [a]\n---\nbody")
    }

    /// Any mixture of changes here and elsewhere: undo never puts text where it doesn't belong
    /// (each step still finds what it wrote), and redo is its exact opposite.
    @Test func randomChangesAlwaysUndoAndRedo() {
        var seed: UInt64 = 7
        func random(_ below: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(max(below, 1))) }
        for _ in 0..<25 {
            let view = EditorTestSupport.makeEditor("The quick brown fox\njumps over the lazy dog 🐶\nand on.", height: 300)
            view.history.groupsByEvent = false
            for _ in 0..<14 {
                let text = view.string as NSString
                var range = NSRange(location: random(text.length), length: 0)
                range.length = random(min(6, text.length - range.location))
                range = text.rangeOfComposedCharacterSequences(for: range)
                let new = ["", "x", "yy", "é🐱"][random(4)]
                if random(3) == 0 {
                    view.reload(text.replacingCharacters(in: range, with: new))
                } else {
                    view.history.beginUndoGrouping()
                    view.replace(range, with: new)
                    view.history.endUndoGrouping()
                }
            }
            var seen = [view.string]
            while view.undoManager!.canUndo { view.undoManager!.undo(); seen.append(view.string) }
            for expected in seen.dropLast().reversed() { view.undoManager!.redo(); #expect(view.string == expected) }
            #expect(!view.undoManager!.canRedo)
        }
    }

    // MARK: What's lost

    private let long = (1...60).map { "word\($0)" }.joined(separator: " ")

    @Test func aLargeReplacementKeepsWhatWasThere() {
        let view = EditorTestSupport.makeEditor(long, height: 300)
        var kept: [String] = []
        view.history.onLoss = { kept.append($0) }
        view.selectAll(nil)
        view.toggleBold(nil)
        #expect(kept.isEmpty, "a style loses nothing")
        view.selectAll(nil)
        view.insertText("Gone", replacementRange: NSRange(location: NSNotFound, length: 0))
        #expect(kept == ["**" + long + "**"])
    }

    @Test func typingAfterUndoingKeepsWhatCouldBeRedone() async {
        let view = EditorTestSupport.makeEditor("", height: 300)
        var kept: [String] = []
        view.history.onLoss = { kept.append($0) }
        view.insertText(long, replacementRange: NSRange(location: NSNotFound, length: 0)); await next()
        view.undo(nil)
        #expect(kept.isEmpty)
        type("x", in: view); await next()
        #expect(kept == [long])
        view.undo(nil); type("y", in: view)
        #expect(kept.count == 1, "a letter isn't worth keeping")
    }
}
