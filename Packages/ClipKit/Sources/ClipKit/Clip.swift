import Compression
import Foundation
import VaultKit

/// A page clipped from the web: its article as Markdown, and what's known about it.
public struct Clip: Equatable, Sendable {
    /// Where it is, without tracking parameters.
    public var url: URL
    public var title: String
    public var authors: [String]
    /// The year it was published, `yyyy`, if the page says (and it isn't in the future).
    public var published: String?
    public var siteName: String?
    /// What it is: Article, or Video for a video site's page.
    public var format: String
    /// The article, as Markdown. Empty if none could be found (the note then has a link).
    public var markdown: String

    public init(url: URL, title: String, authors: [String] = [], published: String? = nil, siteName: String? = nil,
                format: String = "Article", markdown: String = "") {
        self.url = url
        self.title = title
        self.authors = authors
        self.published = published
        self.siteName = siteName
        self.format = format
        self.markdown = markdown
    }

    /// From what the page script found (`clip.js`).
    init(url: URL, found: [String: Any]) {
        let format = Self.format(of: url)
        let siteName = (found["siteName"] as? String).map(Self.tidy).flatMap { $0.isEmpty ? nil : $0 }
        let title = Self.title(Self.tidy((found["title"] as? String) ?? ""), siteName: siteName)
        self.init(url: Self.cleaned(Self.canonical((found["canonical"] as? String).flatMap(URL.init(string:)), of: url)),
                  title: title,
                  authors: ((found["authors"] as? [String]) ?? []).flatMap(Self.authors(in:)),
                  published: (found["published"] as? String).flatMap { Self.year($0) },
                  siteName: siteName,
                  format: format,
                  markdown: Self.withoutRepeats(Self.tidyMarkdown((found["markdown"] as? String) ?? ""), title: title))
    }

    // MARK: Reading what pages say

    /// A page's title without its site's name after it: "Good services | Example" is "Good
    /// services" on Example.
    public static func title(_ title: String, siteName: String?) -> String {
        guard let siteName, !siteName.isEmpty else { return title }
        for separator in [" | ", " - ", " – ", " — ", " · ", " :: "] {
            let suffix = separator + siteName
            if title.count > suffix.count, title.lowercased().hasSuffix(suffix.lowercased()) {
                return String(title.dropLast(suffix.count))
            }
        }
        return title
    }

    /// A video site's page is a Video; anything else an Article.
    public static func format(of url: URL) -> String {
        let host = (url.host ?? "").lowercased()
        let videos = ["youtube.com", "youtu.be", "vimeo.com"]
        return videos.contains { host == $0 || host.hasSuffix("." + $0) } ? "Video" : "Article"
    }

    /// The address without what's only there to track where it was found (`utm_…`, `fbclid`
    /// and the like) or a trailing `#`.
    public static func cleaned(_ url: URL) -> URL {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        let tracking = ["fbclid", "gclid", "dclid", "msclkid", "mc_cid", "mc_eid", "ref_src", "igshid", "_hsenc", "_hsmi", "mkt_tok",
                        "smid", "smtyp", "emc", "nl", "regi_id", "segment_id", "user_id", "instance_id", "campaign_id",
                        "isfreemail", "triedredirect"]
        parts.queryItems = parts.queryItems?.filter { item in
            !item.name.lowercased().hasPrefix("utm_") && !tracking.contains(item.name.lowercased())
        }
        if parts.queryItems?.isEmpty == true { parts.queryItems = nil }
        if parts.fragment?.isEmpty == true { parts.fragment = nil }
        return parts.url ?? url
    }

    /// The page's own address for itself, if it gives one on the same site, else where it was
    /// found: `…/budapest.html`, not `…/budapest.html?nl=the-world&user_id=…` from a newsletter.
    public static func canonical(_ canonical: URL?, of url: URL) -> URL {
        guard let canonical, ["http", "https"].contains(canonical.scheme?.lowercased() ?? ""),
              let host = canonical.host?.lowercased(), let found = url.host?.lowercased() else { return url }
        func site(_ host: String) -> String { host.hasPrefix("www.") ? String(host.dropFirst(4)) : host }
        let (a, b) = (site(host), site(found))
        return a == b || a.hasSuffix("." + b) || b.hasSuffix("." + a) ? canonical : url
    }

    /// People from a byline: "By Sam Lee and Ann Cole" is Sam Lee and Ann Cole. A byline
    /// that isn't names (a long sentence, an address) gives none.
    public static func authors(in byline: String) -> [String] {
        var text = tidy(byline)
        if text.lowercased().hasPrefix("by ") { text = String(text.dropFirst(3)) }
        if text.contains("://") || text.contains("@") { return [] }
        let names = text.replacingOccurrences(of: " and ", with: ", ").replacingOccurrences(of: " & ", with: ", ")
            .split(separator: ",").map { tidy(String($0)) }.filter { !$0.isEmpty }
        guard !names.isEmpty, names.allSatisfy({ $0.split(separator: " ").count <= 4 && $0.count <= 40 }) else { return [] }
        return names
    }

    /// The day a date says, `yyyy-MM-dd`: from `2026-02-09T10:00:00Z`, `2026-02-09` and the
    /// like.
    public static func day(_ text: String) -> String? {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard let match = text.range(of: #"^\d{4}-\d{2}-\d{2}"#, options: .regularExpression) else { return nil }
        return String(text[match])
    }

    /// The year a date says, `yyyy`, from `2026-02-09T10:00:00Z`, `2026-02-09` or `2026`: none
    /// if it's after `now` (a page's dates can be of what's coming, like an event), or isn't a
    /// date at all.
    public static func year(_ text: String, now: Date = Date(), calendar: Calendar = .current) -> String? {
        let text = text.trimmingCharacters(in: .whitespaces)
        guard let match = text.range(of: #"^\d{4}(-\d{2}-\d{2})?"#, options: .regularExpression) else { return nil }
        let parts = text[match].split(separator: "-").compactMap { Int($0) }
        let thisYear = calendar.component(.year, from: now)
        guard let year = parts.first, year >= 1900, year <= thisYear else { return nil }
        if parts.count == 3 {
            guard let date = calendar.date(from: DateComponents(year: year, month: parts[1], day: parts[2])),
                  date <= now.addingTimeInterval(24 * 60 * 60) else { return nil }
        }
        return String(year)
    }

    /// Text on one line, its spaces single.
    static func tidy(_ text: String) -> String {
        text.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
    }

    /// The article without what it repeats: a heading that's its title (the note has that), and
    /// a paragraph or caption that's there already (a page's copies for other layouts). Code
    /// is left as it is, and so are short lines and pictures, which may well repeat.
    static func withoutRepeats(_ markdown: String, title: String) -> String {
        var blocks: [[String]] = [[]]
        var inFence = false
        for line in markdown.components(separatedBy: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { inFence.toggle() }
            if line.isEmpty, !inFence {
                if !(blocks.last?.isEmpty ?? true) { blocks.append([]) }
            } else {
                blocks[blocks.count - 1].append(line)
            }
        }
        let titleKey = tidy(title).lowercased()
        var seen = Set<String>()
        var droppedTitle = false
        var kept: [String] = []
        for block in blocks where !block.isEmpty {
            let text = block.joined(separator: "\n")
            let key = tidy(text).lowercased()
            if !droppedTitle, !titleKey.isEmpty, block.count == 1,
               text.range(of: #"^#{1,6} "#, options: .regularExpression) != nil,
               tidy(String(text.drop { $0 == "#" })).lowercased() == titleKey {
                droppedTitle = true
                continue
            }
            let isCode = text.hasPrefix("```") || text.hasPrefix("~~~") || text.hasPrefix("    ")
            let isPicture = key.hasPrefix("![") || key.hasPrefix("[![")
            if !isCode, !isPicture, key.count >= 40, !seen.insert(key).inserted { continue }
            kept.append(text)
        }
        return kept.joined(separator: "\n\n")
    }

    /// Markdown as Point writes it: no spaces at line ends or soft hyphens in words, no more
    /// than one empty line in a row, nothing empty at the start or end, and no stray indent
    /// on a line that isn't part of a list or code.
    static func tidyMarkdown(_ markdown: String) -> String {
        var lines: [String] = []
        var inFence = false
        var inList = false
        let text = markdown.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\u{00A0}", with: " ").replacingOccurrences(of: "\u{00AD}", with: "")
        for raw in text.components(separatedBy: "\n") {
            var line = raw
            if line.trimmingCharacters(in: .whitespaces).isEmpty { line = "" }
            while line.last == " " || line.last == "\t" { line.removeLast() }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { inFence.toggle() }
            if !inFence {
                if line.isEmpty, lines.last?.isEmpty ?? true { continue }
                let isItem = trimmed.hasPrefix("- ") || trimmed.hasPrefix("* ") || trimmed.range(of: #"^\d+\. "#, options: .regularExpression) != nil
                if !line.isEmpty {
                    if line.first == " ", !inList { line = trimmed }
                    inList = isItem || (inList && line.first == " ")
                }
            }
            lines.append(line)
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        while lines.first?.isEmpty == true { lines.removeFirst() }
        return lines.joined(separator: "\n")
    }
}

/// A request to clip, as the browser extension and share sheet send it:
/// `point://clip?url=…&title=…&selection=…&page=…&key=…`.
///
/// Any page or app can open such an address, so only the address is to be trusted, unless the
/// request carries the clipper's key (see `addressOnly`).
public struct ClipRequest: Equatable, Sendable {
    public var url: URL
    public var title: String?
    /// The text selected on the page, if any: kept as a quote above the article.
    public var selection: String?
    /// The page's HTML as the browser showed it, if sent: what's there when signed in, so
    /// it's read instead of fetching the page (which Point does without the browser's sign-ins).
    public var html: String?
    /// The key the browser extension was given, to show the request is its own (see
    /// `ClipperKey`), if sent.
    public var key: String?

    public init(url: URL, title: String? = nil, selection: String? = nil, html: String? = nil, key: String? = nil) {
        self.url = url
        self.title = title
        self.selection = selection
        self.html = html
        self.key = key
    }

    /// The request reduced to the page's address, for one that may not be from the clipper:
    /// its own title, selection and page could say anything, and the page could claim to be
    /// from a site it isn't. Point reads the page from its address instead.
    public var addressOnly: ClipRequest { ClipRequest(url: url) }

    /// The request a `point://clip` address makes, if it is one, for a web page. (Debug builds
    /// of the Mac app take `point-debug://clip` instead, so the clipper opens the release.)
    public init?(_ address: URL) {
        guard ["point", "point-debug"].contains(address.scheme?.lowercased() ?? ""), address.host?.lowercased() == "clip",
              let items = URLComponents(url: address, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
        func value(_ name: String) -> String? {
            items.first { $0.name == name }?.value.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
        }
        guard let page = value("url").flatMap(URL.init(string:)), ["http", "https"].contains(page.scheme?.lowercased() ?? "") else { return nil }
        self.init(url: page, title: value("title"), selection: value("selection"), html: value("page").flatMap(Self.unpack),
                  key: value("key"))
    }

    /// The `point://clip` address for this request.
    public var address: URL {
        var parts = URLComponents()
        parts.scheme = "point"
        parts.host = "clip"
        parts.queryItems = [URLQueryItem(name: "url", value: url.absoluteString)]
            + [title.map { URLQueryItem(name: "title", value: $0) }, selection.map { URLQueryItem(name: "selection", value: $0) },
               html.flatMap(Self.pack).map { URLQueryItem(name: "page", value: $0) },
               key.map { URLQueryItem(name: "key", value: $0) }].compactMap { $0 }
        return parts.url!
    }

    /// A page as the extension sends it: raw deflate, in base64url (`-` and `_`, unpadded).
    static func pack(_ html: String) -> String? {
        guard let compressed = try? (Data(html.utf8) as NSData).compressed(using: .zlib) else { return nil }
        return (compressed as Data).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    /// The most a sent page may be, packed: the extension sends nothing over 1.5 MB.
    static let largestPacked = 2_000_000
    /// The most a sent page may be, unpacked. Deflate can shrink text a thousandfold, so a
    /// small address could otherwise unpack to gigabytes and take all the memory there is.
    static let largestPage = 16 * 1024 * 1024

    /// The page from what the extension sent, or nil if it isn't one, or is too big.
    static func unpack(_ packed: String) -> String? {
        guard packed.utf8.count <= largestPacked else { return nil }
        var base64 = packed.replacingOccurrences(of: "-", with: "+").replacingOccurrences(of: "_", with: "/")
        base64 += String(repeating: "=", count: (4 - base64.count % 4) % 4)
        guard let data = Data(base64Encoded: base64), let html = inflate(data, largest: largestPage) else { return nil }
        let text = String(decoding: html, as: UTF8.self)
        return text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : text
    }

    /// Raw deflate unpacked, a piece at a time, stopping (nil) once it's more than `largest`.
    static func inflate(_ data: Data, largest: Int) -> Data? {
        var output = Data()
        do {
            let filter = try OutputFilter(.decompress, using: .zlib) { piece in
                guard let piece else { return }
                guard output.count + piece.count <= largest else { throw CocoaError(.fileReadTooLarge) }
                output.append(piece)
            }
            let step = 64 * 1024
            var start = data.startIndex
            while start < data.endIndex {
                let end = min(start + step, data.endIndex)
                try filter.write(data[start..<end])
                start = end
            }
            try filter.finalize()
        } catch {
            return nil
        }
        return output
    }
}

/// A clip's note: a template (a kind's, usually Media's) filled in with what's known, and the
/// article under it.
public enum ClipNote {
    /// The note's text. Of the template's properties, `title`, `author`, `published`, `format`,
    /// `source` and `created`, the day it was clipped, are filled in (any missing are added, but
    /// `published` only if known; a template with `saved` has the day there instead), and the type property is set to `kind` unless the template sets it. With no
    /// template, those properties alone. The selection, if any, is quoted above the article,
    /// then the template's own text, then the marker (`ReaderNotes.marker`) between them and
    /// the article; with no article, there's a link to the page.
    public static func text(for clip: Clip, selection: String? = nil, template: String? = nil,
                            typeProperty: String = "type", kind: String? = nil, saved: Date = Date(),
                            calendar: Calendar = .current) -> String {
        var text = template.flatMap { Frontmatter.parse($0) == nil ? nil : $0 } ?? "---\n---\n"
        func set(_ key: String, _ values: [String], isList: Bool = false, onlyIfKnown: Bool = false) {
            guard let frontmatter = Frontmatter.parse(text) else { return }
            let existing = frontmatter.properties.first { $0.key.caseInsensitiveCompare(key) == .orderedSame }
            if existing == nil, onlyIfKnown, values.isEmpty { return }
            if let existing, !values.isEmpty || existing.values.allSatisfy({ $0.isEmpty }) {
                let (range, replacement) = frontmatter.edit(setting: existing.key, to: values, isList: isList || existing.isList)
                text = (text as NSString).replacingCharacters(in: range, with: replacement)
            } else if existing == nil {
                let (range, replacement) = frontmatter.edit(setting: key, to: values, isList: isList)
                text = (text as NSString).replacingCharacters(in: range, with: replacement)
            }
        }
        if let kind, let frontmatter = Frontmatter.parse(text),
           !frontmatter.properties.contains(where: { $0.key.caseInsensitiveCompare(typeProperty) == .orderedSame && !($0.values.first ?? "").isEmpty }) {
            set(typeProperty, [kind])
            if let moved = Frontmatter.parse(text), let key = moved.properties.first(where: { $0.key.caseInsensitiveCompare(typeProperty) == .orderedSame })?.key,
               let (range, replacement) = moved.edit(moving: key, to: 0, in: text) {
                text = (text as NSString).replacingCharacters(in: range, with: replacement)
            }
        }
        set("title", [clip.title])
        set("author", clip.authors.map { "[[\($0)]]" }, isList: true)
        set("published", clip.published.map { [$0] } ?? [], onlyIfKnown: true)
        set("format", [clip.format])
        set("source", [clip.url.absoluteString])
        let hasSaved = Frontmatter.parse(text)?.properties.contains { $0.key.caseInsensitiveCompare("saved") == .orderedSame } ?? false
        set(hasSaved ? "saved" : "created", [day(saved, calendar: calendar)])

        let frontmatterEnd = Frontmatter.parse(text).map { NSMaxRange($0.range) } ?? 0
        let ns = text as NSString
        var head = ns.substring(to: frontmatterEnd)
        if !head.hasSuffix("\n") { head += "\n" }
        let templateBody = ns.substring(from: frontmatterEnd).trimmingCharacters(in: .whitespacesAndNewlines)
        var parts: [String] = []
        if let selection = selection.map(Clip.tidyMarkdown), !selection.isEmpty {
            parts.append(selection.components(separatedBy: "\n").map { $0.isEmpty ? ">" : "> " + $0 }.joined(separator: "\n"))
        }
        if !templateBody.isEmpty { parts.append(templateBody) }
        // Your notes (the selection and the template's own text) above the marker, the page
        // under it; unless the template has the marker itself, when the page follows its text.
        let hasMarker = templateBody.components(separatedBy: .newlines).contains { $0.trimmingCharacters(in: .whitespaces) == ReaderNotes.marker }
        if !hasMarker { parts.append(ReaderNotes.marker) }
        parts.append(clip.markdown.isEmpty ? "[\(clip.title.isEmpty ? clip.url.absoluteString : clip.title)](\(clip.url.absoluteString))" : clip.markdown)
        return head + parts.joined(separator: "\n\n") + "\n"
    }

    static func day(_ date: Date, calendar: Calendar) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }
}
