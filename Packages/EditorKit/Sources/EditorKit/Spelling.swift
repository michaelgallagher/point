#if canImport(AppKit)
import AppKit
import MarkdownKit

// Tags and image captions (file names) aren't words: no spelling marks on them.

extension MarkdownTextView {
    public override func setSpellingState(_ value: Int, range charRange: NSRange) {
        guard value != 0 else { return super.setSpellingState(value, range: charRange) }
        if !ranges(of: .pointImage, in: charRange).isEmpty { return }
        // The raw view draws no pills, so its tags are found in what was parsed.
        let tags = showsMarkdown
            ? tokens.filter { if case .tag = $0.kind { true } else { false } }.map { NSIntersectionRange($0.range, charRange) }.filter { $0.length > 0 }
            : ranges(of: .pointTag, in: charRange)
        markSpelling(value, in: charRange, except: tags) { super.setSpellingState($0, range: $1) }
    }
}

extension TableCellView {
    override func setSpellingState(_ value: Int, range charRange: NSRange) {
        markSpelling(value, in: charRange, except: value == 0 ? [] : ranges(of: .pointTag, in: charRange)) {
            super.setSpellingState($0, range: $1)
        }
    }
}

private extension NSTextView {
    /// Marks `range`, but for the tags in it (in order), whose marks from before they were
    /// tags are taken off.
    func markSpelling(_ value: Int, in range: NSRange, except tags: [NSRange], mark: (Int, NSRange) -> Void) {
        var start = range.location
        for tag in tags {
            if tag.location > start { mark(value, NSRange(location: start, length: tag.location - start)) }
            mark(0, tag)
            start = NSMaxRange(tag)
        }
        if tags.isEmpty || start < NSMaxRange(range) { mark(value, NSRange(location: start, length: NSMaxRange(range) - start)) }
    }

    /// Where the text in `range` has an attribute.
    func ranges(of key: NSAttributedString.Key, in range: NSRange) -> [NSRange] {
        guard let storage = textStorage, range.length > 0, NSMaxRange(range) <= storage.length else { return [] }
        var found: [NSRange] = []
        storage.enumerateAttribute(key, in: range) { value, part, _ in if value != nil { found.append(part) } }
        return found
    }
}
#endif
