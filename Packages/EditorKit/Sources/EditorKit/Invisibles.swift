import Foundation

/// Characters that take no ink: what Show Invisibles marks, and what Find Next Invisible
/// Character and Clean Up Invisible Characters look for.
///
/// Two kinds. The usual ones (spaces, tabs, line breaks) are marked faintly. The odd ones,
/// which come in with text copied from the web and can't be seen or typed (non-breaking and
/// other Unicode spaces, zero-width characters, direction marks, soft hyphens, Unicode line
/// separators), are marked loudly, and are the ones found and cleaned up. Tabs and trailing
/// spaces are left alone: in Markdown they mean something (indents, a hard line break).
public enum Invisibles {
    enum Kind: Equatable {
        case space, tab, lineBreak
        /// A space that isn't U+0020: non-breaking, narrow, em, ideographic…
        case oddSpace
        /// Takes no room at all: zero-width space and joiners, word joiner, byte order mark,
        /// soft hyphen, direction marks.
        case zeroWidth
        /// A Unicode line or paragraph separator, which Markdown doesn't read as a line break.
        case oddBreak

        var isOdd: Bool { self == .oddSpace || self == .zeroWidth || self == .oddBreak }

        /// What Clean Up Invisible Characters puts in its place.
        var cleanReplacement: String {
            switch self {
            case .oddSpace: " "
            case .oddBreak: "\n"
            default: ""
            }
        }
    }

    /// The kind of the UTF-16 unit at `index`, or nil if it isn't invisible.
    static func kind(at index: Int, in text: NSString) -> Kind? {
        kind(of: text.character(at: index), at: index, in: text)
    }

    static func kind(of unit: unichar, at index: Int, in text: NSString) -> Kind? {
        switch unit {
        case 0x20: .space
        case 0x09: .tab
        case 0x0A: .lineBreak
        case 0xA0, 0x1680, 0x2000...0x200A, 0x202F, 0x205F, 0x3000: .oddSpace
        case 0x00AD, 0x180E, 0x200B, 0x200E, 0x200F, 0x202A...0x202E, 0x2060...0x2064, 0x2066...0x2069, 0xFEFF: .zeroWidth
        // Joiners build emoji (👩‍💻) and some scripts' letters: odd only between plain text.
        case 0x200C, 0x200D: isBetweenPlainText(index, in: text) ? .zeroWidth : nil
        case 0x2028, 0x2029: .oddBreak
        default: nil
        }
    }

    private static func isBetweenPlainText(_ index: Int, in text: NSString) -> Bool {
        func isPlain(_ i: Int) -> Bool { i < 0 || i >= text.length || text.character(at: i) < 0x80 }
        return isPlain(index - 1) && isPlain(index + 1)
    }

    /// The first odd character from `location` to the end of `range`, then from the start of
    /// `range` back round to `location`; nil if there's none.
    public static func nextOdd(after location: Int, in text: NSString, within range: NSRange) -> NSRange? {
        let location = min(max(location, range.location), NSMaxRange(range))
        for index in location..<NSMaxRange(range) where kind(at: index, in: text)?.isOdd == true {
            return NSRange(location: index, length: 1)
        }
        for index in range.location..<location where kind(at: index, in: text)?.isOdd == true {
            return NSRange(location: index, length: 1)
        }
        return nil
    }

    /// How many odd characters there are in `range`.
    public static func oddCount(in text: NSString, within range: NSRange) -> Int {
        var count = 0
        for index in range.location..<NSMaxRange(range) where kind(at: index, in: text)?.isOdd == true { count += 1 }
        return count
    }

    /// One edit cleaning up every odd character in `range`: other spaces become plain spaces,
    /// Unicode line separators line breaks, and the zero-width ones go. The selection keeps to
    /// the same text. Nil if there's nothing to clean up.
    public static func cleanUp(_ text: NSString, within range: NSRange, selection: NSRange) -> MarkdownEdit? {
        var odd: [(index: Int, kind: Kind)] = []
        for index in range.location..<NSMaxRange(range) {
            if let kind = kind(at: index, in: text), kind.isOdd { odd.append((index, kind)) }
        }
        guard let first = odd.first?.index, let last = odd.last?.index else { return nil }
        let span = NSRange(location: first, length: last + 1 - first)
        // The text between the odd characters is copied in runs, so nothing is split.
        let replacement = NSMutableString()
        var copied = first
        for (index, kind) in odd {
            replacement.append(text.substring(with: NSRange(location: copied, length: index - copied)))
            replacement.append(kind.cleanReplacement)
            copied = index + 1
        }
        // Where a place in the old text lands: moved by what changed before it.
        func moved(_ location: Int) -> Int {
            var shift = 0
            for (index, kind) in odd where index < location { shift += (kind.cleanReplacement as NSString).length - 1 }
            return location + shift
        }
        let start = moved(selection.location), end = moved(NSMaxRange(selection))
        return MarkdownEdit(range: span, replacement: replacement as String,
                            selection: NSRange(location: start, length: max(0, end - start)))
    }
}
