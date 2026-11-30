import Foundation
import MarkdownKit

extension MarkdownEditing {
    /// Moves the line with the cursor (or every line the selection touches) up or down past
    /// the line next to it, keeping the selection on it: the iPhone's version of the Mac's
    /// Move Line Up and Down (which also carries folded lines along). Never into or past the
    /// properties. Nil at the top or bottom.
    public func moveLines(down: Bool) -> MarkdownEdit? {
        let length = text.length
        guard length > 0 else { return nil }
        // A selection that ends at the very start of a line doesn't take that line along.
        var end = NSMaxRange(selection)
        if selection.length > 0, end > 0, text.character(at: end - 1) == 10 { end -= 1 }
        let block = text.lineRange(for: NSRange(location: selection.location, length: max(0, end - selection.location)))
        let bodyStart = tokens.first { $0.kind == .frontmatter }.map { NSMaxRange(text.lineRange(for: NSRange(location: max(NSMaxRange($0.range) - 1, 0), length: 0))) } ?? 0
        guard block.location >= bodyStart else { return nil }
        let offset = selection.location - block.location

        /// A line's text and its line break ("" for the last line of the note).
        func split(_ range: NSRange) -> (String, String) {
            let line = text.substring(with: range)
            if line.hasSuffix("\n") { return (String(line.dropLast()), "\n") }
            return (line, "")
        }

        if down {
            guard NSMaxRange(block) < length else { return nil }
            let below = text.lineRange(for: NSRange(location: NSMaxRange(block), length: 0))
            let (blockText, blockBreak) = split(block)
            let (belowText, belowBreak) = split(below)
            // The last line has no break of its own: the moved lines end up last and give it theirs.
            let newBelow = belowText + blockBreak
            let replacement = newBelow + blockText + belowBreak
            let union = NSRange(location: block.location, length: NSMaxRange(below) - block.location)
            let start = block.location + (newBelow as NSString).length
            let selected = min(selection.length, union.location + (replacement as NSString).length - start - offset)
            return MarkdownEdit(range: union, replacement: replacement, selection: NSRange(location: start + offset, length: max(0, selected)))
        } else {
            guard block.location > bodyStart else { return nil }
            let above = text.lineRange(for: NSRange(location: block.location - 1, length: 0))
            let (blockText, blockBreak) = split(block)
            let (aboveText, aboveBreak) = split(above)
            let replacement = blockText + aboveBreak + aboveText + blockBreak
            let union = NSRange(location: above.location, length: NSMaxRange(block) - above.location)
            return MarkdownEdit(range: union, replacement: replacement, selection: NSRange(location: above.location + offset, length: selection.length))
        }
    }
}
