import Foundation
import MarkdownKit

extension MarkdownEditing {
    /// Join Lines: for text pasted with a line break at the end of every line (from a PDF or an
    /// email), put back as paragraphs.
    ///
    /// With a selection, every line it touches is joined to the one before with a space, except
    /// where a paragraph starts: after a blank line (runs of blank lines become one), and at a
    /// line starting a Markdown block (a list item, heading, quote, table row, code fence). Lines
    /// in code blocks are left as they are. A quote's lines join inside the quote. The result
    /// stays selected.
    ///
    /// With no selection, the cursor's line is joined to the next, whatever it is, and the cursor
    /// goes to where they meet, so the command can be repeated down the text.
    public func joiningLines() -> MarkdownEdit? {
        let length = text.length
        guard length > 0 else { return nil }
        let bodyStart = tokens.first { $0.kind == .frontmatter }.map { NSMaxRange(text.lineRange(for: NSRange(location: max(NSMaxRange($0.range) - 1, 0), length: 0))) } ?? 0
        guard selection.location >= bodyStart else { return nil }
        return selection.length == 0 ? joiningNextLine() : joiningSelectedLines()
    }

    private func joiningNextLine() -> MarkdownEdit? {
        var start = 0, end = 0, contentsEnd = 0
        text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: selection.location, length: 0))
        guard end < text.length else { return nil } // The last line: nothing after it (its break stays).
        let line = text.substring(with: NSRange(location: start, length: contentsEnd - start))
        let next = text.lineRange(for: NSRange(location: end, length: 0))
        var nextText = text.substring(with: next)
        if nextText.hasSuffix("\n") { nextText.removeLast() }
        if nextText.hasSuffix("\r") { nextText.removeLast() }
        let kept = Self.trimmingTrailingSpace(line)
        let (joined, joint) = Self.join(kept, Self.continuation(of: nextText, after: line))
        // Up to the next line's own break, which stays.
        let replaced = NSRange(location: start, length: next.location + (nextText as NSString).length - start)
        return MarkdownEdit(range: replaced, replacement: joined, selection: NSRange(location: start + joint, length: 0))
    }

    private func joiningSelectedLines() -> MarkdownEdit? {
        // A selection ending at the very start of a line doesn't take that line in.
        var end = NSMaxRange(selection)
        if end > selection.location, text.character(at: end - 1) == 10 { end -= 1 }
        let block = text.lineRange(for: NSRange(location: selection.location, length: max(0, end - selection.location)))
        var blockText = text.substring(with: block)
        let trailingBreak = blockText.hasSuffix("\n")
        if trailingBreak { blockText.removeLast() }
        let lines = blockText.components(separatedBy: "\n").map { $0.hasSuffix("\r") ? String($0.dropLast()) : $0 }
        guard lines.count > 1 else { return nil }

        var output: [String] = []
        var inFence = false
        /// Whether the last line in `output` is a paragraph's text that the next can join.
        var canJoin = false
        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if Self.isFence(trimmed) {
                inFence.toggle()
                output.append(line)
                canJoin = false
                continue
            }
            if inFence {
                output.append(line)
                continue
            }
            if trimmed.isEmpty {
                // One blank line between paragraphs, however many there were.
                if let last = output.last, !last.trimmingCharacters(in: .whitespaces).isEmpty { output.append("") }
                canJoin = false
                continue
            }
            if canJoin, let last = output.last, !Self.startsBlock(trimmed) || Self.isQuoteContinuation(line, of: last) {
                output[output.count - 1] = Self.join(Self.trimmingTrailingSpace(last), Self.continuation(of: line, after: last)).text
            } else {
                output.append(Self.startsBlock(trimmed) ? Self.trimmingTrailingSpace(line) : Self.trimmingTrailingSpace(trimmed))
            }
            // A heading, rule or table row stays a line of its own.
            canJoin = trimmed.range(of: #"^(#{1,6}( |$)|\||(---|\*\*\*|___)\s*$)"#, options: .regularExpression) == nil
        }
        let replacement = output.joined(separator: "\n") + (trailingBreak ? "\n" : "")
        guard replacement != text.substring(with: block) else { return nil }
        return MarkdownEdit(range: block, replacement: replacement,
                            selection: NSRange(location: block.location, length: (replacement as NSString).length - (trailingBreak ? 1 : 0)))
    }

    // MARK: Pieces

    /// Two lines as one, and where they meet: with a space, or none after a hyphen ending a
    /// word (`well-` and `known`), or before nothing.
    private static func join(_ first: String, _ second: String) -> (text: String, joint: Int) {
        let joint = (first as NSString).length
        guard !first.isEmpty, !second.isEmpty else { return (first + second, joint) }
        let hyphenated = first.hasSuffix("-") && first.dropLast().last?.isLetter == true && second.first?.isLetter == true
        return (first + (hyphenated ? "" : " ") + second, joint)
    }

    /// A line's text, as it goes on after the one before: without its indent, and inside a
    /// quote, without the `>` the line before has too.
    private static func continuation(of line: String, after previous: String) -> String {
        var rest = Substring(line)
        if isQuoteContinuation(line, of: previous) {
            for _ in 0..<quoteDepth(previous) {
                rest = rest.drop { $0 == " " || $0 == "\t" }
                if rest.first == ">" { rest = rest.dropFirst() }
            }
        }
        return String(rest.drop { $0 == " " || $0 == "\t" })
    }

    /// A quote's line after another line of the same quote, with only text after its `>`s.
    private static func isQuoteContinuation(_ line: String, of previous: String) -> Bool {
        let depth = quoteDepth(line)
        guard depth > 0, depth == quoteDepth(previous) else { return false }
        var rest = Substring(line)
        for _ in 0..<depth {
            rest = rest.drop { $0 == " " || $0 == "\t" }
            rest = rest.dropFirst()
        }
        let inner = rest.trimmingCharacters(in: .whitespaces)
        return !inner.isEmpty && !startsBlock(inner)
    }

    private static func quoteDepth(_ line: String) -> Int {
        var depth = 0
        var rest = Substring(line)
        while true {
            rest = rest.drop { $0 == " " || $0 == "\t" }
            guard rest.first == ">" else { return depth }
            rest = rest.dropFirst()
            depth += 1
        }
    }

    private static func isFence(_ trimmed: String) -> Bool { trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") }

    /// Whether a line (without its indent) starts a Markdown block of its own.
    private static func startsBlock(_ trimmed: String) -> Bool {
        trimmed.range(of: #"^([-*+] |\d{1,9}[.)] |#{1,6}( |$)|>|\||```|~~~|(---|\*\*\*|___)\s*$)"#, options: .regularExpression) != nil
    }

    private static func trimmingTrailingSpace(_ line: String) -> String {
        var line = Substring(line)
        while line.last == " " || line.last == "\t" { line = line.dropLast() }
        return String(line)
    }
}
