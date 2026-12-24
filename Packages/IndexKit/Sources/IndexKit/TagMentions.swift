import Foundation
import MarkdownKit
import VaultKit

/// What a tag's page says of a note, from the note's text.
public enum TagMentions {
    static let longest = 240

    /// What a note says where its text has a tag: the line it's in, without its markers; or
    /// for a tag with a line to itself (a team's heading, say), what's written under it. The
    /// first place that says anything: nil if none does, or the text hasn't got it.
    public static func line(with tag: String, in markdown: String) -> String? {
        let text = markdown as NSString
        for token in MarkdownParser.parse(markdown) {
            guard case .tag(let found) = token.kind, found.caseInsensitiveCompare(tag) == .orderedSame else { continue }
            let line = text.lineRange(for: token.range), own = plain(text.substring(with: line))
            if saysMoreThanTags(own) { return shortened(own) }
            // The next line, unless it's another heading, or another tag's.
            var at = NSMaxRange(line)
            while at < text.length {
                let next = text.lineRange(for: NSRange(location: at, length: 0)), written = text.substring(with: next)
                if written.range(of: "^#{1,6} ", options: .regularExpression) != nil { break }
                let said = plain(written)
                if saysMoreThanTags(said) { return shortened(said) }
                if said.contains(where: \.isLetter) { break }
                at = NSMaxRange(next)
            }
        }
        return nil
    }

    private static func saysMoreThanTags(_ line: String) -> Bool {
        line.split(separator: " ").contains { !$0.hasPrefix("#") && $0.contains(where: \.isLetter) }
    }

    /// The first thing a note says of itself: its description, or else its first line of prose,
    /// not a heading (which is often its title again).
    public static func opening(of markdown: String) -> String? {
        let frontmatter = Frontmatter.parse(markdown)
        if let own = PropertyChips.description(in: frontmatter)?.values.joined(separator: " "), !own.isEmpty { return shortened(own) }
        let body = frontmatter.map { (markdown as NSString).substring(from: NSMaxRange($0.range)) } ?? markdown
        for line in body.prefix(6000).split(whereSeparator: \.isNewline) {
            if line.range(of: "^\\s*(#{1,6} |```|\\||!\\[|---|\\*\\*\\*)", options: .regularExpression) != nil { continue }
            let said = plain(String(line))
            // (Nor what only leads to a list, as "See also:" does.)
            if said.contains(where: \.isLetter), !said.hasSuffix(":") { return shortened(said) }
        }
        return nil
    }

    private static func plain(_ line: String) -> String {
        var text = PlainText.strippingMarkers(from: line).trimmingCharacters(in: .whitespacesAndNewlines)
        // (List markers are part of a list's look, not hidden.)
        text = text.replacingOccurrences(of: "^([-*+•]|\\d+[.)]|>|#{1,6}) +", with: "", options: .regularExpression)
        // (Nor a line marked with "!".)
        return text.replacingOccurrences(of: "^(\\[[ xX]\\]|!) +", with: "", options: .regularExpression)
    }

    private static func shortened(_ text: String) -> String { text.count > longest ? text.prefix(longest).trimmingCharacters(in: .whitespaces) + "…" : text }
}
