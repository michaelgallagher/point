import Foundation
import MarkdownKit

#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// A note as VoiceOver goes through it: a stop for each paragraph, heading, list item, table row,
/// code block and picture, each with the words that show and none of its Markdown. (What the
/// iPhone does with them is in `PhoneTextView+VoiceOver`.)
struct SpokenNote {
    struct Link: Equatable {
        /// The words it shows.
        let text: String
        let token: MarkdownToken
    }

    enum Kind: Equatable {
        case text
        case heading(level: Int)
        /// A to-do: the character between its brackets, and whether it's ticked.
        case task(mark: NSRange, done: Bool)
        case code
        /// An image drawn over the text.
        case image(URL)
        /// A block the app draws, by its place among them: its own view is what's read.
        case block(Int)
    }

    struct Part: Equatable {
        var kind: Kind
        /// Where it is in the note, without the markers before it, nor its line break.
        var range: NSRange
        var text: String
        var links: [Link] = []

        /// Whether a link is all there is to it.
        var isOnlyLink: Bool { links.count == 1 && links[0].text == text }
    }

    /// The note's parts, in order. `storage` must be styled, so that what's hidden is marked.
    static func parts(of storage: NSAttributedString, tokens: [MarkdownToken], bodyStart: Int) -> [Part] {
        let text = storage.string as NSString
        var parts: [Part] = [], blocks = 0, next = 0
        // Tokens by where they start, and those that run over several lines still open.
        let sorted = tokens.filter { $0.kind != .frontmatter }.sorted { $0.range.location < $1.range.location }
        var open: [MarkdownToken] = []
        var location = bodyStart
        while location < text.length {
            var start = 0, end = 0, contentsEnd = 0
            text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
            let line = NSRange(location: start, length: contentsEnd - start)
            location = max(end, location + 1)
            open.removeAll { NSMaxRange($0.range) <= start }
            while next < sorted.count, sorted[next].range.location < end {
                if NSMaxRange(sorted[next].range) > start { open.append(sorted[next]) }
                next += 1
            }
            guard line.length > 0 else { continue }

            if storage.attribute(.pointBlockEmbed, at: start, effectiveRange: nil) is BlockEmbedDecoration
                || hasBlock(in: line, of: storage) {
                parts.append(Part(kind: .block(blocks), range: line, text: ""))
                blocks += 1
            }
            guard storage.attribute(.pointCollapsed, at: start, effectiveRange: nil) == nil else { continue }

            // Code is read as one, its lines together.
            if let code = open.first(where: { if case .codeBlock = $0.kind { true } else { false } }) {
                let words = visible(line, in: storage)
                if let last = parts.indices.last, parts[last].kind == .code, parts[last].range.location >= code.range.location {
                    parts[last].range = NSUnionRange(parts[last].range, line)
                    parts[last].text += "\n" + words
                } else if !words.trimmingCharacters(in: .whitespaces).isEmpty {
                    parts.append(Part(kind: .code, range: line, text: words))
                }
                continue
            }
            let links = links(in: line, of: storage, tokens: open)
            // A table, row by row, without its pipes, nor the row of dashes.
            if let table = open.first(where: { $0.kind == .table }), let rows = MarkdownTable.lines(in: text, range: table.range),
               let row = rows.first(where: { NSLocationInRange($0.range.location, line) || $0.range.location == start }) {
                guard !row.isDelimiter else { continue }
                let cells = row.cells.map { visible($0, in: storage).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
                if !cells.isEmpty { parts.append(Part(kind: .text, range: line, text: cells.joined(separator: ", "), links: links)) }
                continue
            }
            // Images drawn here, whose captions say what they are.
            var images: [Part] = []
            storage.enumerateAttribute(.pointImage, in: line) { value, range, _ in
                guard let image = value as? ImageDecoration else { return }
                let name = visible(range, in: storage).trimmingCharacters(in: .whitespaces)
                images.append(Part(kind: .image(image.url), range: range, text: name))
            }
            guard images.isEmpty else { parts += images; continue }

            var part = Part(kind: .text, range: line, text: visible(line, in: storage).trimmingCharacters(in: .whitespacesAndNewlines), links: links)
            var number: Int?
            for token in open where token.range.location >= start {
                switch token.kind {
                case .heading(let level):
                    part.kind = .heading(level: level)
                case .listItem(.task(let done), _):
                    guard let marker = token.syntax.first else { continue }
                    let bracket = text.range(of: "[", range: marker)
                    if bracket.location != NSNotFound { part.kind = .task(mark: NSRange(location: bracket.location + 1, length: 1), done: done) }
                case .listItem(.ordered(let value), _):
                    number = value
                case .callout(let type) where part.text.isEmpty:
                    // With no title of its own, it's titled by its type, as it's drawn.
                    part.text = type.prefix(1).uppercased() + type.dropFirst()
                default:
                    continue
                }
                break
            }
            if let first = (start..<contentsEnd).first(where: { storage.attribute(.pointHidden, at: $0, effectiveRange: nil) == nil }) {
                part.range = NSRange(location: first, length: contentsEnd - first)
            }
            if part.text.isEmpty {
                // Nothing to say, but for a to-do that's yet to be written.
                guard case .task = part.kind else { continue }
            } else if let number {
                part.text = "\(number). " + part.text
            }
            parts.append(part)
        }
        return parts
    }

    /// All the note's visible text, as it's read while it's being written.
    static func visibleText(of storage: NSAttributedString, from bodyStart: Int) -> String {
        visible(NSRange(location: bodyStart, length: max(storage.length - bodyStart, 0)), in: storage)
    }

    private static func hasBlock(in line: NSRange, of storage: NSAttributedString) -> Bool {
        var found = false
        storage.enumerateAttribute(.pointBlockEmbed, in: line) { value, _, stop in
            if value != nil { found = true; stop.pointee = true }
        }
        return found
    }

    private static func visible(_ range: NSRange, in storage: NSAttributedString) -> String {
        guard range.length > 0 else { return "" }
        let text = storage.string as NSString
        var words = ""
        storage.enumerateAttribute(.pointHidden, in: range) { value, part, _ in
            if value == nil { words += text.substring(with: part) }
        }
        return words
    }

    private static func links(in line: NSRange, of storage: NSAttributedString, tokens: [MarkdownToken]) -> [Link] {
        tokens.compactMap { token in
            guard token.range.location >= line.location, NSMaxRange(token.range) <= NSMaxRange(line) else { return nil }
            switch token.kind {
            case .wikiLink, .embed, .link, .image, .url, .tag:
                let words = visible(token.range, in: storage).trimmingCharacters(in: .whitespaces)
                return words.isEmpty ? nil : Link(text: words, token: token)
            default:
                return nil
            }
        }
    }
}
