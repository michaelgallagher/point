#if os(iOS)
import UIKit

/// Show invisibles, Find next invisible character and Clean up invisible characters, as on
/// the Mac (see `Invisibles`).
extension PhoneTextView {
    /// Marks spaces, tabs and line breaks faintly, and odd invisible characters loudly.
    public var showsInvisibles: Bool {
        get { pointLayoutManager.showsInvisibles }
        set { pointLayoutManager.showsInvisibles = newValue }
    }

    /// Joins the selected lines into paragraphs, or the cursor's line to the next, as on the
    /// Mac, as one step to undo.
    @objc public func joinLines() {
        format { $0.joiningLines() }
        undoManager?.setActionName("Join lines")
    }

    /// Selects the next odd invisible character after the selection, round to the top after
    /// the end. Whether there was one.
    @discardableResult
    public func findNextInvisibleCharacter() -> Bool {
        let text = textStorage.string as NSString
        let body = NSRange(location: bodyStart, length: text.length - bodyStart)
        guard let found = Invisibles.nextOdd(after: NSMaxRange(selectedRange), in: text, within: body) else { return false }
        // A selection shows only in the text being worked in.
        if !isFirstResponder { becomeFirstResponder() }
        selectedRange = found
        scrollRangeToVisible(found)
        return true
    }

    /// Cleans up the odd invisible characters in the selection, or in the whole note if
    /// nothing's selected, as one step to undo. How many there were.
    @discardableResult
    public func cleanUpInvisibleCharacters() -> Int {
        let text = textStorage.string as NSString
        let selection = selectedRange
        let body = NSRange(location: bodyStart, length: text.length - bodyStart)
        let range = selection.length > 0 ? NSIntersectionRange(selection, body) : body
        guard let edit = Invisibles.cleanUp(text, within: range, selection: selection) else { return 0 }
        let count = Invisibles.oddCount(in: text, within: range)
        apply(edit)
        undoManager?.setActionName("Clean up invisible characters")
        return count
    }
}
#endif
