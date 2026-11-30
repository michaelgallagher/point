#if canImport(AppKit)
import AppKit
import MarkdownKit

/// Reader mode on the Mac (see plan/reader-mode.md): the note can't be typed in, but a
/// selection can be highlighted, or quoted into your notes, each as one undoable edit that
/// saves as typing does.
extension MarkdownTextView {
    /// Text set in the system's serif (New York): for reading.
    public var isSerif: Bool {
        get { styler.theme.isSerif }
        set {
            guard newValue != styler.theme.isSerif else { return }
            styler.theme.isSerif = newValue
            pointLayoutManager?.theme = styler.theme
            typingAttributes = styler.baseAttributes
            restyleAll()
        }
    }

    /// A line drawn as a rule rather than its text (reader mode's marker), or nil. Your notes,
    /// above it, are set apart in a box.
    public var dividerLine: String? {
        get { styler.theme.dividerLine }
        set {
            guard newValue != styler.theme.dividerLine else { return }
            styler.theme.dividerLine = newValue
            pointLayoutManager?.theme = styler.theme
            restyleAll()
        }
    }

    /// Sets the note for reading or for writing in one go, restyling it once: its type, face,
    /// column width, and whether it can be typed in.
    public func setLook(reading: Bool, typography: Typography, isSerif: Bool, maxTextWidth: CGFloat, hidesNotes: Bool = false) {
        let divider = reading ? readingDivider : nil
        let changed = typography != styler.theme.typography || isSerif != styler.theme.isSerif || divider != styler.theme.dividerLine
            || hidesNotes != styler.theme.hidesNotes
        styler.theme.hidesNotes = hidesNotes
        readingFlag = reading
        isEditable = !reading
        styler.theme.typography = typography
        styler.theme.isSerif = isSerif
        styler.theme.dividerLine = divider
        if changed { themeChanged() }
        self.maxTextWidth = maxTextWidth
    }

    /// Reading: the text can be selected but not typed in.
    public var isReading: Bool {
        get { readingFlag }
        set {
            guard newValue != readingFlag else { return }
            readingFlag = newValue
            isEditable = !newValue
            dividerLine = newValue ? readingDivider : nil
        }
    }

    /// Changes the text while reading, as an undoable edit, the line at the top staying there.
    /// The text view can't be typed in then, which also stops edits made in code, so it's let
    /// be edited for the change.
    func readerReplace(_ range: NSRange, with replacement: String, select: NSRange) {
        let anchor = scrollAnchor
        let editable = isEditable
        isEditable = true
        defer { isEditable = editable }
        replace(range, with: replacement, select: select)
        if let anchor {
            let index = anchor.index >= NSMaxRange(range) ? anchor.index + (replacement as NSString).length - range.length : anchor.index
            scroll(to: ScrollAnchor(index: index, offset: anchor.offset))
        }
    }

    /// Replaces the whole text with `text`, changing only the part between what's the same at
    /// both ends: the notes panel's edits, spliced into the note.
    public func readerSetText(_ text: String, select: NSRange? = nil) {
        let old = string as NSString, new = text as NSString
        guard old as String != text else {
            if let select { setSelectionDirectly(select) }
            return
        }
        var start = 0
        while start < old.length, start < new.length, old.character(at: start) == new.character(at: start) { start += 1 }
        var end = 0
        while end < old.length - start, end < new.length - start,
              old.character(at: old.length - 1 - end) == new.character(at: new.length - 1 - end) { end += 1 }
        let range = NSRange(location: start, length: old.length - start - end)
        let replacement = new.substring(with: NSRange(location: start, length: new.length - start - end))
        let delta = new.length - old.length
        let selection = selectedRange()
        func map(_ index: Int) -> Int { index <= range.location ? index : index >= NSMaxRange(range) ? index + delta : range.location }
        let kept = NSRange(location: map(selection.location), length: max(0, map(NSMaxRange(selection)) - map(selection.location)))
        readerReplace(range, with: replacement, select: select ?? kept)
    }

    /// Highlights the selection, as `==…==` on each line it covers (Highlight while reading).
    @objc public func highlightForReading(_ sender: Any?) {
        let editing = MarkdownEditing(text: string, tokens: tokens, selection: selectedRange())
        guard let edit = editing.highlightingSelection(skipping: readingDivider) else { return NSSound.beep() }
        readerReplace(edit.range, with: edit.replacement, select: edit.selection)
    }

    /// Takes off every highlight the selection touches.
    @objc public func removeHighlightForReading(_ sender: Any?) {
        let editing = MarkdownEditing(text: string, tokens: tokens, selection: selectedRange())
        guard let edit = editing.removingHighlights(skipping: readingDivider) else { return NSSound.beep() }
        readerReplace(edit.range, with: edit.replacement, select: edit.selection)
    }

    /// Quotes the selection into your notes and highlights it in the text (`onAddToNotes` does
    /// both, as one edit, and opens the notes).
    @objc public func addSelectionToNotes(_ sender: Any?) {
        guard selectedRange().length > 0 else { return NSSound.beep() }
        let editing = MarkdownEditing(text: string, tokens: tokens, selection: selectedRange())
        let quote = editing.quotableSelection(skipping: readingDivider)
        guard !quote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return NSSound.beep() }
        // Highlighted in the text, then quoted, in one change.
        var text = string
        if let edit = editing.highlightingSelection(skipping: readingDivider) {
            text = (text as NSString).replacingCharacters(in: edit.range, with: edit.replacement)
        }
        onAddToNotes?(quote, text)
    }

    /// Whether the selection touches a highlight, for Remove Highlight.
    var selectionTouchesHighlight: Bool {
        MarkdownEditing(text: string, tokens: tokens, selection: selectedRange()).removingHighlights(skipping: readingDivider) != nil
    }

    /// Whether every character selected is inside a highlight: ⌘U then takes it off.
    var selectionIsAllHighlighted: Bool {
        let selection = selectedRange()
        let highlights = tokens.filter { $0.kind == .highlight }.map(\.range)
        return highlights.contains { NSIntersectionRange($0, selection) == selection }
    }

    /// While reading, the menu for a selection starts with Highlight, Remove Highlight and Add
    /// to Notes.
    func readingMenu(adding menu: NSMenu) -> NSMenu {
        guard isReading, selectedRange().length > 0 || selectionTouchesHighlight else { return menu }
        var items: [NSMenuItem] = []
        if selectedRange().length > 0 {
            items.append(NSMenuItem(title: "Highlight", action: #selector(highlightForReading(_:)), keyEquivalent: ""))
        }
        if selectionTouchesHighlight {
            items.append(NSMenuItem(title: "Remove Highlight", action: #selector(removeHighlightForReading(_:)), keyEquivalent: ""))
        }
        if selectedRange().length > 0, onAddToNotes != nil, isInSavedText(selectedRange()) {
            items.append(NSMenuItem(title: "Add to Notes", action: #selector(addSelectionToNotes(_:)), keyEquivalent: ""))
        }
        for (index, item) in items.enumerated() {
            item.target = self
            menu.insertItem(item, at: index)
        }
        if !items.isEmpty { menu.insertItem(.separator(), at: items.count) }
        return menu
    }

    /// After the marker: the saved text, which can be quoted into your notes (your notes can't).
    func isInSavedText(_ range: NSRange) -> Bool {
        guard let divider = readingDivider else { return false }
        let text = string as NSString
        var marker: Int?
        text.enumerateSubstrings(in: NSRange(location: 0, length: text.length), options: .byLines) { line, lineRange, _, stop in
            if line?.trimmingCharacters(in: .whitespaces) == divider {
                marker = NSMaxRange(lineRange)
                stop.pointee = true
            }
        }
        return range.location >= (marker ?? 0)
    }
}
#endif
