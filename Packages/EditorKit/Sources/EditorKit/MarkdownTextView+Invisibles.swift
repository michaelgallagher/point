#if canImport(AppKit)
import AppKit

/// Show Invisibles, Find Next Invisible Character and Clean Up Invisible Characters (see
/// `Invisibles`).
extension MarkdownTextView {
    /// Marks spaces, tabs and line breaks faintly, and odd invisible characters loudly.
    public var showsInvisibles: Bool {
        get { pointLayoutManager?.showsInvisibles ?? false }
        set { pointLayoutManager?.showsInvisibles = newValue }
    }

    /// Joins the selected lines into paragraphs, or the cursor's line to the next (see
    /// `MarkdownEditing.joiningLines`), as one step to undo; beeps if there's nothing to join.
    @objc public func joinLines(_ sender: Any?) {
        guard let edit = MarkdownEditing(text: string, tokens: tokens, selection: selectedRange()).joiningLines() else {
            NSSound.beep()
            return
        }
        apply(edit)
        undoManager?.setActionName("Join Lines")
    }

    /// Selects the next odd invisible character after the selection, round to the top after
    /// the end; beeps if there's none.
    @objc public func findNextInvisibleCharacter(_ sender: Any?) {
        let text = string as NSString
        let body = NSRange(location: bodyStart, length: text.length - bodyStart)
        guard let found = Invisibles.nextOdd(after: NSMaxRange(selectedRange()), in: text, within: body) else {
            NSSound.beep()
            return
        }
        setSelectedRange(found)
        scrollRangeToVisible(found)
        showFindIndicator(for: found)
    }

    /// Cleans up the odd invisible characters in the selection, or in the whole note if
    /// nothing's selected, as one step to undo; beeps if there are none.
    @objc public func cleanUpInvisibleCharacters(_ sender: Any?) {
        let text = string as NSString
        let selection = selectedRange()
        let body = NSRange(location: bodyStart, length: text.length - bodyStart)
        let range = selection.length > 0 ? NSIntersectionRange(selection, body) : body
        guard let edit = Invisibles.cleanUp(text, within: range, selection: selection) else {
            NSSound.beep()
            return
        }
        apply(edit)
        undoManager?.setActionName("Clean Up Invisible Characters")
    }
}
#endif
