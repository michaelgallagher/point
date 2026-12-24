import Foundation

/// Where in a note's text a search found it: the words it matched, and those around them, to
/// find the same place in the note as it's written (its Markdown markers, which the index
/// leaves out, among them).
public struct SearchPlace: Equatable, Sendable {
    /// The words of the piece found, in order.
    let words: [String]
    /// Those of them that matched, one after another.
    let matched: Range<Int>
    /// Whether the matched word may be only the start of one in the text (as typed).
    let isPrefix: Bool

    /// From a search result's snippet; nil if nothing in it is marked (a match in the title).
    public init?(snippet: String) {
        var words: [String] = [], marked: [Bool] = []
        var word = "", isMarked = false, isMatch = false
        func end() {
            if !word.isEmpty { words.append(word); marked.append(isMarked) }
            (word, isMarked) = ("", false)
        }
        for character in snippet {
            switch character {
            case SearchResult.matchStart: isMatch = true
            case SearchResult.matchEnd: isMatch = false
            case _ where Self.isWordPart(character):
                word.append(character)
                // (Part of a word can match: the whole word is what's shown.)
                if isMatch { isMarked = true }
            default: end()
            }
        }
        end()
        guard let first = marked.firstIndex(of: true) else { return nil }
        self.words = words
        matched = first..<(marked[first...].firstIndex(of: false) ?? words.count)
        isPrefix = false
    }

    /// From the words typed: the first place any note says the first of them.
    public init?(typed: String) {
        let words = typed.split { !Self.isWordPart($0) }.map(String.init)
        guard !words.isEmpty else { return nil }
        self.words = words
        matched = 0..<words.count
        isPrefix = true
    }

    private static func isWordPart(_ character: Character) -> Bool { character.isLetter || character.isNumber }

    /// The place in a note's text, from `start` on (after its properties): the match whose
    /// neighbours are most like those found. Nil if it's not there (the note has changed).
    public func range(in text: String, from start: Int = 0) -> NSRange? {
        if let range = range(of: words[matched.lowerBound], in: text as NSString, from: start) { return range }
        // Typed as another form of the word than the note's ("meetings" finds "meeting").
        guard isPrefix, words[0].count > 4 else { return nil }
        for dropped in 1...3 where words[0].count - dropped >= 4 {
            if let range = range(of: String(words[0].dropLast(dropped)), in: text as NSString, from: start) { return range }
        }
        return nil
    }

    /// Enough for any note; a word said more often than this is found among its first.
    private static let mostLookedAt = 2000

    private func range(of word: String, in text: NSString, from start: Int) -> NSRange? {
        var best: (range: NSRange, score: Int)?
        var at = max(0, start), looked = 0
        let most = words.count - 1
        while at < text.length, looked < Self.mostLookedAt {
            let found = text.range(of: word, options: Self.comparing, range: NSRange(location: at, length: text.length - at))
            guard found.location != NSNotFound, found.length > 0 else { break }
            at = NSMaxRange(found)
            looked += 1
            guard !Self.isWordPart(text, before: found.location), isPrefix || !Self.isWordPart(text, after: NSMaxRange(found)) else { continue }
            var range = found
            if isPrefix { while Self.isWordPart(text, after: NSMaxRange(range)) { range.length += 1 } }
            // As many of the words after it, then of those before, as are the same.
            var score = 0, end = NSMaxRange(range)
            for index in words.indices where index > matched.lowerBound {
                guard let next = Self.word(in: text, after: end), Self.isSame(text.substring(with: next), words[index], isPrefix: isPrefix) else { break }
                end = NSMaxRange(next)
                score += 1
                if matched.contains(index) { range.length = end - range.location }
            }
            var first = found.location
            for index in words.indices.prefix(matched.lowerBound).reversed() {
                guard let before = Self.word(in: text, before: first), Self.isSame(text.substring(with: before), words[index], isPrefix: false) else { break }
                first = before.location
                score += 1
            }
            if score > best?.score ?? -1 { best = (range, score) }
            if score == most { break }
        }
        return best?.range
    }

    private static let comparing: NSString.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    private static func isSame(_ word: String, _ other: String, isPrefix: Bool) -> Bool {
        isPrefix ? word.range(of: other, options: [.caseInsensitive, .diacriticInsensitive, .anchored]) != nil
            : word.compare(other, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
    }

    private static func isWordPart(_ text: NSString, at index: Int) -> Bool {
        guard index >= 0, index < text.length else { return false }
        let range = text.rangeOfComposedCharacterSequence(at: index)
        return text.substring(with: range).first.map(isWordPart) == true
    }
    private static func isWordPart(_ text: NSString, before index: Int) -> Bool { isWordPart(text, at: index - 1) }
    private static func isWordPart(_ text: NSString, after index: Int) -> Bool { isWordPart(text, at: index) }

    /// How far apart two words can be and still be neighbours: room for markers between them.
    private static let widestGap = 12

    private static func word(in text: NSString, after index: Int) -> NSRange? {
        var start = index
        while start < text.length, !isWordPart(text, at: start) {
            guard start - index < widestGap else { return nil }
            start += 1
        }
        var end = start
        while isWordPart(text, at: end) { end += 1 }
        return end > start ? NSRange(location: start, length: end - start) : nil
    }

    private static func word(in text: NSString, before index: Int) -> NSRange? {
        var end = index
        while end > 0, !isWordPart(text, at: end - 1) {
            guard index - end < widestGap else { return nil }
            end -= 1
        }
        var start = end
        while start > 0, isWordPart(text, at: start - 1) { start -= 1 }
        return end > start ? NSRange(location: start, length: end - start) : nil
    }
}
