#if os(macOS)
import AppKit
#else
import UIKit
#endif
import MarkdownKit

/// Applies display attributes for parsed Markdown to a text storage.
///
/// It only ever changes attributes, never characters, so the text stays exactly
/// what is on disk.
struct MarkdownStyler {
    var theme = EditorTheme()
    /// Shows the raw Markdown, every marker visible, in a monospaced font.
    var showsMarkdown = false
    /// Column widths kept while a table's cells are typed in, so its columns don't move with
    /// each keystroke: the table's start, and each column's width.
    var heldTableWidths: (table: Int, widths: [CGFloat])?
    /// Measures table cells as their grid lays them out.
    let tableMeasurer = TableCellMeasurer()
    /// Whether a wikilink's target is a note that exists. Links to notes that don't exist
    /// yet are fainter. Without it, every link looks as if its note exists.
    var wikiLinkExists: ((String) -> Bool)?
    /// Where the image an embed names is (`a.png`, or a path), if it's in the vault. Without
    /// it, no images are shown.
    var imageURL: ((String) -> URL?)?
    /// How tall a block the app draws for an embed of a note (`![[Books to read]]`) alone on
    /// its line, if it draws one: nil for an embed shown as it's written.
    /// How tall a block the app draws (`BlockEmbed`) is, if it draws one: an embed of a note
    /// (`![[Books to read]]`) alone on its line, or a `list` block. Nil for one shown as it's
    /// written.
    var blockEmbedHeight: ((BlockEmbed) -> CGFloat?)?
    /// Characters that highlight a list item when they start it, with their colours.
    var listHighlights: [Character: PlatformColor] = [:]

    /// The highlight character starting a list item's text, with its space, and its colour.
    func listHighlight(after marker: NSRange, in item: NSRange, text: NSString) -> (NSRange, PlatformColor)? {
        let start = NSMaxRange(marker)
        guard !showsMarkdown, start + 1 <= NSMaxRange(item), start < text.length,
              let scalar = UnicodeScalar(text.character(at: start)),
              let color = listHighlights[Character(scalar)] else { return nil }
        // Followed by a space, or alone on the line.
        let next = start + 1
        let ends = next >= NSMaxRange(item) || text.character(at: next) == 10
        guard ends || text.character(at: next) == 32 else { return nil }
        return (NSRange(location: start, length: ends ? 1 : 2), color)
    }

    var baseParagraphStyle: NSParagraphStyle {
        // Line height is added by the layout manager, centred on the text, not here:
        // the paragraph style would put all the extra space above the text.
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = theme.paragraphSpacing
        return style
    }

    var baseAttributes: [NSAttributedString.Key: Any] {
        [.font: theme.body, .foregroundColor: PlatformColor.textColor, .paragraphStyle: baseParagraphStyle]
    }

    /// Whether a wikilink's or embed's note or image exists. Nil for anything else.
    func linkExists(_ token: MarkdownToken, in text: NSString) -> Bool? {
        switch token.kind {
        case .wikiLink(let target), .embed(let target):
            Self.imageEmbed(token, in: text).map { imageURL?($0.target) != nil || imageURL == nil } ?? wikiLinkExists?(target) ?? true
        default: nil
        }
    }

    /// Restyles `range`, widened to whole tokens, and returns the range actually restyled.
    @discardableResult
    func style(_ storage: NSTextStorage, range: NSRange, tokens: [MarkdownToken]) -> NSRange {
        let text = storage.string as NSString
        var range = text.paragraphRange(for: range)
        // Widen to every token that touches the range, and to list items after it that are nested
        // in what changed, until nothing more is added.
        var listLevels: [Int: Int] = [:]
        while true {
            var widened = range
            for token in tokens where intersects(token.range, widened) {
                widened = NSUnionRange(widened, token.range)
            }
            widened = text.paragraphRange(for: widened)
            // (The items once the rest has settled, not each time round: a long list widens a
            // line at a time.)
            if widened == range, !showsMarkdown {
                listLevels = self.listLevels(in: &widened, storage: storage, text: text, tokens: tokens)
                widened = text.paragraphRange(for: widened)
            }
            if widened == range { break }
            range = widened
        }

        // Reading, your notes are one box: an edit in them (or at their edge) restyles them all,
        // through the marker, so the box takes in a paragraph just added.
        if !showsMarkdown, let divider = theme.dividerLine, let notes = Self.notesRange(above: divider, in: text, tokens: tokens) {
            let marker = text.range(of: divider, range: NSRange(location: NSMaxRange(notes), length: text.length - NSMaxRange(notes)))
            let end = marker.location == NSNotFound ? NSMaxRange(notes) : NSMaxRange(text.lineRange(for: marker))
            let whole = NSRange(location: notes.location, length: end - notes.location)
            if NSIntersectionRange(whole, range).length > 0 || NSLocationInRange(range.location, whole) || range.location == end {
                range = text.paragraphRange(for: NSUnionRange(range, whole))
            }
        }
        // Fonts set here have no emoji: the system's fallback (Apple Color Emoji) has to be put
        // back. Restyling after an edit comes after the text storage has done that itself.
        defer { storage.fixAttributes(in: range) }
        if showsMarkdown {
            storage.setAttributes([.font: theme.mono, .foregroundColor: PlatformColor.textColor,
                                   .paragraphStyle: baseParagraphStyle], range: range)
            colourSyntax(in: range, storage: storage, tokens: tokens)
            return range
        }
        storage.setAttributes(baseAttributes, range: range)
        for token in tokens where intersects(token.range, range) {
            apply(token, to: storage, text: text, listLevels: listLevels)
        }
        // The blank line under the properties goes with them: hidden, and skipped.
        if let blank = Self.blankLineAfterFrontmatter(in: text, tokens: tokens), intersects(blank, range) {
            collapseLine(blank, storage: storage, text: text, height: 0.1)
        }
        if let divider = theme.dividerLine {
            styleDividers(divider, in: range, storage: storage, text: text)
            styleNotes(above: divider, in: range, storage: storage, text: text, tokens: tokens)
        }
        // Tables last, once the formatting in their cells (which sets how wide they are) is on.
        for token in tokens where token.kind == .table && intersects(token.range, range) {
            layOutTable(token.range, storage: storage, text: text)
        }
        // Images last too, once their lines' own room above is set.
        if theme.rendersImages, imageURL != nil {
            // By line: images side by side share one.
            var lines: [Int: [MarkdownToken]] = [:]
            for token in tokens where intersects(token.range, range) && Self.imageEmbed(token, in: text) != nil {
                lines[text.lineRange(for: NSRange(location: token.range.location, length: 0)).location, default: []].append(token)
            }
            for (_, images) in lines { layOutImages(images.sorted { $0.range.location < $1.range.location }, storage: storage, text: text) }
        }
        if theme.rendersImages, blockEmbedHeight != nil {
            var listBlocks = 0
            for token in tokens {
                if case .codeBlock(let language) = token.kind, language == Self.listLanguage {
                    if intersects(token.range, range) { layOutListBlock(token, index: listBlocks, storage: storage, text: text) }
                    listBlocks += 1
                }
                guard intersects(token.range, range) else { continue }
                if case .embed(let target) = token.kind, Self.imageEmbed(token, in: text) == nil {
                    layOutBlockEmbed(token, target: target, storage: storage, text: text)
                }
            }
        }
        return range
    }

    /// Markdown mode's syntax colouring, all in the monospaced font: markers dimmed, headings
    /// and bold in bold, italics in italic, links, code and tags in their own colours, and
    /// the properties dimmed. Nothing moves: only colours and weights change.
    private func colourSyntax(in range: NSRange, storage: NSTextStorage, tokens: [MarkdownToken]) {
        func add(_ traits: PlatformFontTraits, to target: NSRange) {
            storage.enumerateAttribute(.font, in: target) { value, run, _ in
                guard let font = value as? PlatformFont else { return }
                storage.addAttribute(.font, value: font.adding(traits), range: run)
            }
        }
        let tokens = tokens.filter { intersects($0.range, range) }
        for token in tokens {
            let target = NSIntersectionRange(token.range, range)
            switch token.kind {
            case .frontmatter, .footnoteDefinition, .footnoteReference:
                storage.addAttribute(.foregroundColor, value: PlatformColor.secondaryLabelColor, range: target)
            case .heading, .strong:
                add(PlatformTraits.bold, to: target)
            case .emphasis:
                add(PlatformTraits.italic, to: target)
            case .strikethrough:
                storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: target)
            case .highlight:
                storage.addAttribute(.backgroundColor, value: PlatformColor.systemYellow.withAlphaComponent(0.3), range: target)
            case .code, .codeBlock:
                storage.addAttribute(.foregroundColor, value: PlatformColor.systemPurple, range: target)
            case .link, .image, .wikiLink, .embed, .url:
                storage.addAttribute(.foregroundColor, value: PlatformColor.linkColor, range: target)
            case .tag:
                storage.addAttribute(.foregroundColor, value: PlatformColor.systemOrange, range: target)
            case .blockquote, .callout, .listItem, .thematicBreak, .table, .escape:
                break
            }
        }
        // The markers last, over the colours above: `#`, `**`, `[[`, a list's `- ` and so on.
        for token in tokens where token.kind != .frontmatter {
            for marker in token.syntax {
                let target = NSIntersectionRange(marker, range)
                guard target.length > 0 else { continue }
                storage.addAttribute(.foregroundColor, value: PlatformColor.tertiaryLabelColor, range: target)
            }
        }
    }

    /// Lines that are exactly `divider` (spaces around it aside): hidden, and a rule drawn across.
    private func styleDividers(_ divider: String, in range: NSRange, storage: NSTextStorage, text: NSString) {
        text.enumerateSubstrings(in: range, options: .byLines) { line, lineRange, _, _ in
            guard let line, lineRange.length > 0, line.trimmingCharacters(in: .whitespaces) == divider else { return }
            storage.removeAttribute(.pointRoundedBackground, range: lineRange)
            storage.addAttributes([.pointHidden: true, .pointRule: true], range: lineRange)
        }
    }

    /// Your notes, the marker and the blank lines after it hidden, taking next to no room:
    /// the article starts the page.
    private func hideNotes(_ notes: NSRange, divider: String, in range: NSRange, storage: NSTextStorage, text: NSString) {
        // From the line after your notes' last (their range stops before its line break).
        var end = NSMaxRange(text.lineRange(for: NSRange(location: max(NSMaxRange(notes) - 1, notes.location), length: 0)))
        var passedMarker = false
        while end < text.length {
            let line = text.lineRange(for: NSRange(location: end, length: 0))
            let content = text.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines)
            if content == divider { passedMarker = true } else if !content.isEmpty { break }
            end = NSMaxRange(line)
        }
        guard passedMarker else { return }
        var location = notes.location
        while location < end {
            let line = text.lineRange(for: NSRange(location: location, length: 0))
            if NSIntersectionRange(line, range).length > 0 {
                var contentsEnd = 0, start = 0, lineEnd = 0
                text.getLineStart(&start, end: &lineEnd, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
                storage.removeAttribute(.pointNotesBox, range: line)
                hideLine(NSRange(location: start, length: contentsEnd - start), storage: storage, text: text)
            }
            location = NSMaxRange(line)
        }
    }

    /// Room above your notes for their label, and below them before the saved text.
    static let notesLabelRoom: CGFloat = 34
    static let notesRoomBelow: CGFloat = 40
    /// How far your notes sit inside their box, at each side.
    static let notesInset: CGFloat = 16

    /// Reader mode's your notes (from the properties to the marker, blank lines left out): in
    /// the sans, set apart from the saved text in a box (`pointNotesBox`), with room above for
    /// its label and below it. The box takes the marker's place, so the rule goes.
    private func styleNotes(above divider: String, in range: NSRange, storage: NSTextStorage, text: NSString, tokens: [MarkdownToken]) {
        guard let notes = Self.notesRange(above: divider, in: text, tokens: tokens) else { return }
        if theme.hidesNotes { return hideNotes(notes, divider: divider, in: range, storage: storage, text: text) }
        var after = NSMaxRange(notes)
        while after < text.length {
            let line = text.lineRange(for: NSRange(location: after, length: 0))
            if text.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines) == divider {
                if intersects(line, range) { storage.removeAttribute(.pointRule, range: line) }
                // The blank lines and the marker between the box and the saved text take next
                // to no room: the box sets the two apart, with room of its own below.
                var gapEnd = NSMaxRange(line)
                while gapEnd < text.length {
                    let next = text.lineRange(for: NSRange(location: gapEnd, length: 0))
                    guard text.substring(with: next).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { break }
                    gapEnd = NSMaxRange(next)
                }
                let gap = NSIntersectionRange(NSRange(location: NSMaxRange(notes), length: gapEnd - NSMaxRange(notes)), range)
                // The rest of the last line of your notes (its line break) keeps its own style.
                let squeezed = text.lineRange(for: NSRange(location: NSMaxRange(notes), length: 0))
                let start = max(gap.location, NSMaxRange(squeezed))
                if gap.length > 0, NSMaxRange(gap) > start {
                    let quiet = NSMutableParagraphStyle()
                    quiet.paragraphSpacing = 0
                    quiet.minimumLineHeight = 1
                    quiet.maximumLineHeight = 1
                    storage.addAttributes([.font: PlatformFont.systemFont(ofSize: 1), .paragraphStyle: quiet],
                                          range: NSRange(location: start, length: NSMaxRange(gap) - start))
                }
                break
            }
            after = NSMaxRange(line)
        }
        let shown = NSIntersectionRange(notes, range)
        guard shown.length > 0 else { return }
        storage.enumerateAttribute(.font, in: shown) { value, part, _ in
            guard let font = value as? PlatformFont else { return }
            storage.addAttribute(.font, value: font.sans, range: part)
        }
        storage.addAttribute(.pointNotesBox, value: true, range: shown)
        // Inset inside the box, whose outside is on the text's edges: every paragraph's indents,
        // quotes' and lists' own included, moved in.
        storage.enumerateAttribute(.paragraphStyle, in: shown) { value, part, _ in
            let style = ((value as? NSParagraphStyle) ?? baseParagraphStyle).mutableCopy() as! NSMutableParagraphStyle
            style.firstLineHeadIndent += Self.notesInset
            style.headIndent += Self.notesInset
            if style.tailIndent <= 0 { style.tailIndent -= Self.notesInset }
            storage.addAttribute(.paragraphStyle, value: style, range: part)
        }
        let first = text.paragraphRange(for: NSRange(location: notes.location, length: 0))
        let last = text.paragraphRange(for: NSRange(location: max(NSMaxRange(notes) - 1, notes.location), length: 0))
        for (paragraph, isFirst) in [(first, true), (last, false)] where intersects(paragraph, range) {
            let current = storage.attribute(.paragraphStyle, at: paragraph.location, effectiveRange: nil) as? NSParagraphStyle ?? baseParagraphStyle
            let style = current.mutableCopy() as! NSMutableParagraphStyle
            if isFirst { style.paragraphSpacingBefore = max(style.paragraphSpacingBefore, Self.notesLabelRoom) }
            if !isFirst || first == last { style.paragraphSpacing = max(style.paragraphSpacing, Self.notesRoomBelow) }
            storage.addAttribute(.paragraphStyle, value: style, range: paragraph)
        }
    }

    /// Your notes: from the end of the properties to the first line that's the marker, blank
    /// lines at either end left out. Nil without the marker, or with no notes.
    static func notesRange(above divider: String, in text: NSString, tokens: [MarkdownToken]) -> NSRange? {
        var start = tokens.first { $0.kind == .frontmatter }.map { NSMaxRange($0.range) } ?? 0
        var location = start
        var markerStart: Int?
        while location < text.length {
            let line = text.lineRange(for: NSRange(location: location, length: 0))
            if text.substring(with: line).trimmingCharacters(in: .whitespacesAndNewlines) == divider { markerStart = line.location; break }
            location = NSMaxRange(line)
        }
        guard var end = markerStart else { return nil }
        let blank = CharacterSet.whitespacesAndNewlines
        while start < end, let scalar = UnicodeScalar(text.character(at: start)), blank.contains(scalar) { start += 1 }
        while end > start, let scalar = UnicodeScalar(text.character(at: end - 1)), blank.contains(scalar) { end -= 1 }
        return end > start ? NSRange(location: start, length: end - start) : nil
    }

    // MARK: Images

    /// An image embed's target (`a.png`, a path or a web address) and the width it asks for:
    /// `![[a.png|300]]` or `![alt|300](a.png)`. Nil for anything else.
    static func imageEmbed(_ token: MarkdownToken, in text: NSString) -> (target: String, width: CGFloat?)? {
        let range = token.range
        guard NSMaxRange(range) <= text.length else { return nil }
        switch token.kind {
        case .embed:
            guard range.length > 5 else { return nil }
            let inside = text.substring(with: NSRange(location: range.location + 3, length: range.length - 5))
            let parts = inside.split(separator: "|", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            let target = parts[0].trimmingCharacters(in: .whitespaces)
            guard isImageName(target) else { return nil }
            return (target, parts.count > 1 ? width(parts[1]) : nil)
        case .image(let source):
            let whole = text.substring(with: range)
            var width: CGFloat?
            if let close = whole.range(of: "]("), let bar = whole[..<close.lowerBound].lastIndex(of: "|") {
                width = Self.width(String(whole[whole.index(after: bar)..<close.lowerBound]))
            }
            return (source.trimmingCharacters(in: .whitespaces), width)
        default:
            return nil
        }
    }

    private static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tif", "tiff", "bmp", "avif", "svg"]

    static func isImageName(_ name: String) -> Bool {
        imageExtensions.contains(((name as NSString).lastPathComponent as NSString).pathExtension.lowercased())
    }

    /// `300` or `300x200`: the width.
    private static func width(_ size: String) -> CGFloat? {
        let first = size.trimmingCharacters(in: .whitespaces).split(separator: "x", maxSplits: 1).first.map(String.init) ?? ""
        guard let value = Int(first), value > 0 else { return nil }
        return CGFloat(value)
    }

    /// Makes room above a line of nothing but image embeds (in a quote or list item too) for
    /// the images, drawn there by views (see `ImageEmbedView`), side by side at one height, and
    /// shows the embeds' Markdown small and quiet, as captions (with none, no room's left for
    /// one). Nothing changes for a line with
    /// text on it, or with an image that can't be shown (not in the vault, or not loaded yet).
    private func layOutImages(_ tokens: [MarkdownToken], storage: NSTextStorage, text: NSString) {
        guard let first = tokens.first else { return }
        var start = 0, end = 0, contentsEnd = 0
        text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: first.range)
        guard storage.attribute(.pointCollapsed, at: first.range.location, effectiveRange: nil) == nil else { return }
        // Nothing else to read on the line: what isn't an image is space or hidden (`> `, `- `).
        for k in start..<contentsEnd where !tokens.contains(where: { NSLocationInRange(k, $0.range) }) {
            let c = text.character(at: k)
            if c == 32 || c == 9 || storage.attribute(.pointHidden, at: k, effectiveRange: nil) != nil { continue }
            return
        }
        var images: [(token: MarkdownToken, url: URL, size: CGSize)] = []
        for token in tokens {
            guard let embed = Self.imageEmbed(token, in: text), let url = imageURL?(embed.target),
                  let natural = EditorImages.shared.size(of: url), natural.width > 0, natural.height > 0 else { return }
            // As wide as asked, keeping its shape.
            let width = embed.width ?? natural.width
            images.append((token, url, CGSize(width: width, height: width * natural.height / natural.width)))
        }
        let existing = storage.attribute(.paragraphStyle, at: start, effectiveRange: nil) as? NSParagraphStyle ?? baseParagraphStyle
        let gap = theme.imageGap * 3
        let room = max(theme.textWidth - existing.firstLineHeadIndent, 40) - gap * CGFloat(images.count - 1)
        // One height for them all: no taller than any is, or than the most an image is shown,
        // and low enough that they fit across the text.
        let aspects = images.map { $0.size.width / $0.size.height }
        let height = min(theme.imageMaxHeight, images.map(\.size.height).min()!, room / aspects.reduce(0, +)).rounded(.down)
        guard height >= 1 else { return }
        let style = existing.mutableCopy() as! NSMutableParagraphStyle
        let above = existing.paragraphSpacingBefore
        style.paragraphSpacingBefore = above + height + theme.imageGap
        storage.addAttribute(.paragraphStyle, value: style, range: NSRange(location: start, length: end - start))
        var x: CGFloat = 0
        for (index, image) in images.enumerated() {
            let size = CGSize(width: (height * aspects[index]).rounded(), height: height)
            let range = image.token.range
            storage.addAttributes([
                .pointImage: ImageDecoration(url: image.url, size: size, spaceAbove: above, x: x),
                .font: PlatformFont.systemFont(ofSize: (theme.bodySize * 0.75).rounded()),
                .foregroundColor: PlatformColor.secondaryLabelColor,
            ], range: range)
            storage.removeAttribute(.pointWebLink, range: range)
            storage.removeAttribute(.kern, range: range)
            x += size.width + gap
            // The caption is the file's name, never a width (`|300`), which isn't a label.
            if case .embed = image.token.kind {
                let inside = NSRange(location: range.location + 3, length: range.length - 5)
                let bar = (text.substring(with: inside) as NSString).range(of: "|")
                storage.addAttribute(.pointHidden, value: true, range: range)
                storage.removeAttribute(.pointHidden, range: NSRange(location: inside.location, length: bar.location == NSNotFound ? inside.length : bar.location))
            }
            // Captions side by side are kept apart.
            if index < images.count - 1 {
                var last = NSMaxRange(range) - 1
                while last > range.location, storage.attribute(.pointHidden, at: last, effectiveRange: nil) != nil { last -= 1 }
                storage.addAttribute(.kern, value: 12, range: NSRange(location: last, length: 1))
            }
        }
        // Nothing to say under them (`![](a.png)`): the line goes over the foot of the images, not
        // below them, where it would look like a second empty line. It keeps the height of a
        // caption, so the cursor can still be seen on it. (A point over the images' height: a
        // line no taller than its image is taken for one folded away.)
        let hasCaption = (start..<contentsEnd).contains { k in
            let c = text.character(at: k)
            return c != 32 && c != 9 && storage.attribute(.pointHidden, at: k, effectiveRange: nil) == nil
        }
        if !hasCaption {
            let line = (theme.bodySize * 0.75 * 1.4).rounded()
            let bare = style.mutableCopy() as! NSMutableParagraphStyle
            bare.minimumLineHeight = line
            bare.maximumLineHeight = line
            bare.lineHeightMultiple = 1
            bare.paragraphSpacingBefore = above + max(height + 1 - line, 0)
            storage.addAttribute(.paragraphStyle, value: bare, range: NSRange(location: start, length: end - start))
        }
    }

    /// An embed the app draws as a block (see `blockEmbedHeight`), alone on its line: room
    /// for the block above the line, and the line itself, all hidden, over the block's foot (the
    /// block says its own name), as an image's with no caption is: there for the cursor to stop
    /// on, but leaving no empty line.
    private func layOutBlockEmbed(_ token: MarkdownToken, target: String, storage: NSTextStorage, text: NSString) {
        var start = 0, end = 0, contentsEnd = 0
        text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: token.range)
        guard storage.attribute(.pointCollapsed, at: token.range.location, effectiveRange: nil) == nil else { return }
        for k in start..<contentsEnd where !NSLocationInRange(k, token.range) {
            let c = text.character(at: k)
            if c == 32 || c == 9 || storage.attribute(.pointHidden, at: k, effectiveRange: nil) != nil { continue }
            return
        }
        let name = target.split(separator: "|", maxSplits: 1).first.map { String($0).trimmingCharacters(in: .whitespaces) } ?? target
        guard let height = blockEmbedHeight?(.note(name)), height > 0 else { return }
        let existing = storage.attribute(.paragraphStyle, at: start, effectiveRange: nil) as? NSParagraphStyle ?? baseParagraphStyle
        let style = existing.mutableCopy() as! NSMutableParagraphStyle
        let above = existing.paragraphSpacingBefore
        // (A point over the block's height: a line no taller than it is taken for one folded away.)
        let line = (theme.bodySize * 0.75 * 1.4).rounded()
        style.minimumLineHeight = line
        style.maximumLineHeight = line
        style.lineHeightMultiple = 1
        style.paragraphSpacingBefore = above + max(height + 1 - line, 0)
        storage.addAttribute(.paragraphStyle, value: style, range: NSRange(location: start, length: end - start))
        let range = token.range
        storage.addAttributes([
            .pointBlockEmbed: BlockEmbedDecoration(target: .note(name), height: height, spaceAbove: above),
            .font: PlatformFont.systemFont(ofSize: (theme.bodySize * 0.75).rounded()),
            .foregroundColor: PlatformColor.secondaryLabelColor,
        ], range: range)
        storage.addAttribute(.pointHidden, value: true, range: range)
    }

    /// The name of a fenced block that's a list: ```` ```list ````.
    static let listLanguage = "list"

    /// A `list` block the app draws (see `blockEmbedHeight`): its lines hidden and squeezed to
    /// slivers, and room made above them for the list. Left as code if it isn't
    /// closed (it's being written) or the app doesn't draw it (it doesn't read as a list).
    private func layOutListBlock(_ token: MarkdownToken, index: Int, storage: NSTextStorage, text: NSString) {
        guard token.syntax.count == 2 else { return }
        let opening = text.lineRange(for: token.syntax[0]), closing = text.lineRange(for: token.syntax[1])
        let body = text.substring(with: NSRange(location: NSMaxRange(opening), length: closing.location - NSMaxRange(opening)))
        let embed = BlockEmbed.list(body: body, index: index)
        guard let height = blockEmbedHeight?(embed), height > 0 else { return }
        let whole = NSRange(location: opening.location, length: NSMaxRange(closing) - opening.location)
        storage.setAttributes(baseAttributes, range: whole)
        // Its lines are a point high together, however many: as much room is left after a list
        // with a dozen conditions as after one with none, or one embedded from its own note.
        let lines = max(text.substring(with: whole).split(separator: "\n", omittingEmptySubsequences: false).count - 1, 1)
        var location = whole.location
        while location < NSMaxRange(whole) {
            var start = 0, end = 0, contentsEnd = 0
            text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
            collapseLine(NSRange(location: start, length: contentsEnd - start), storage: storage, text: text, height: 1 / CGFloat(lines))
            location = max(end, location + 1)
        }
        // The room is above the opening fence, and the usual space between paragraphs after
        // the closing one.
        let above = baseParagraphStyle.paragraphSpacingBefore
        if let style = (storage.attribute(.paragraphStyle, at: opening.location, effectiveRange: nil) as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle {
            style.paragraphSpacingBefore = above + height + 1
            storage.addAttribute(.paragraphStyle, value: style, range: opening)
        }
        if let style = (storage.attribute(.paragraphStyle, at: closing.location, effectiveRange: nil) as? NSParagraphStyle)?.mutableCopy() as? NSMutableParagraphStyle {
            style.paragraphSpacing = theme.paragraphSpacing
            storage.addAttribute(.paragraphStyle, value: style, range: closing)
        }
        let fence = NSRange(location: opening.location, length: max(1, (token.syntax[0]).length))
        storage.addAttribute(.pointBlockEmbed, value: BlockEmbedDecoration(target: embed, height: height, spaceAbove: above), range: fence)
    }

    /// How far a quote's text is indented.
    static let quoteIndent: CGFloat = 16

    /// The quote's indent, for a heading or list item inside a quote (after `> ` on its line),
    /// which sets its own paragraph style over the quote's; nothing elsewhere.
    private func quoteInset(before range: NSRange, in text: NSString) -> CGFloat {
        let lineStart = text.lineRange(for: NSRange(location: range.location, length: 0)).location
        guard range.location > lineStart else { return 0 }
        return text.substring(with: NSRange(location: lineStart, length: range.location - lineStart)).contains(">") ? Self.quoteIndent : 0
    }

    /// `range` from the start of its line.
    private func fromLineStart(_ range: NSRange, in text: NSString) -> NSRange {
        let lineStart = text.lineRange(for: NSRange(location: range.location, length: 0)).location
        return NSRange(location: lineStart, length: NSMaxRange(range) - lineStart)
    }

    private func intersects(_ a: NSRange, _ b: NSRange) -> Bool {
        a.location <= NSMaxRange(b) && b.location <= NSMaxRange(a)
    }

    /// How deep each list item in `range` is, by where it starts: from the item it's nested in,
    /// so two spaces a level nest as well as four or a tab. `range` grows to take in any after
    /// it that aren't drawn at their level now, as when the item above them has moved.
    private func listLevels(in range: inout NSRange, storage: NSTextStorage, text: NSString, tokens: [MarkdownToken]) -> [Int: Int] {
        let items = tokens.compactMap { token -> (range: NSRange, indent: Int)? in
            if case .listItem(_, let indent) = token.kind { (token.range, indent) } else { nil }
        }
        // From the last item before it that's nested in nothing.
        guard var first = items.firstIndex(where: { NSMaxRange($0.range) >= range.location }) else { return [:] }
        while first > 0, items[first].indent > 0 { first -= 1 }
        var levels: [Int: Int] = [:], within: [(indent: Int, level: Int)] = []
        for i in first..<items.count {
            let item = items[i], isAfter = item.range.location > NSMaxRange(range)
            // Nothing above changes this one, or those after it.
            if isAfter, item.indent == 0 { break }
            if i > first, endsList(between: NSMaxRange(items[i - 1].range), and: item.range.location, in: text) { within = [] }
            while let last = within.last, last.indent >= item.indent { within.removeLast() }
            // Four columns a level, and at least one level for being nested at all.
            let level = within.last.map { $0.level + max(1, levelsAcross(item.indent - $0.indent)) } ?? levelsAcross(item.indent)
            within.append((item.indent, level))
            levels[item.range.location] = level
            if isAfter, (storage.attribute(.pointListMarker, at: item.range.location, effectiveRange: nil) as? ListMarkerDecoration)?.level != level {
                range = NSUnionRange(range, item.range)
            }
        }
        return levels
    }

    private func levelsAcross(_ columns: Int) -> Int { Int((Double(columns) / 4).rounded(.up)) }

    /// Whether the text between two list items has a line that's in neither: one that isn't
    /// blank or indented, or where a quote starts or ends.
    private func endsList(between end: Int, and start: Int, in text: NSString) -> Bool {
        guard end < start else { return false }
        // An item in a quote starts after its line's `> `.
        let lineStart = text.lineRange(for: NSRange(location: max(end - 1, 0), length: 0)).location
        let isQuoted = text.character(at: lineStart) == 62 || text.substring(with: NSRange(location: lineStart, length: min(4, end - lineStart))).drop { $0 == " " }.hasPrefix(">")
        // On the next line, as most are.
        if start - end == 1 { return isQuoted }
        let lines = text.substring(with: NSRange(location: end, length: start - end)).components(separatedBy: "\n")
        // The first is the rest of the item's own line, and the last what's before the next item on its.
        guard lines.last!.contains(">") == isQuoted else { return true }
        return lines.dropFirst().dropLast().contains { line in
            var content = Substring(line)
            if isQuoted {
                guard let mark = content.firstIndex(of: ">") else { return true }
                content = content[content.index(after: mark)...]
                if content.first == " " { content.removeFirst() }
            }
            return !content.allSatisfy(\.isWhitespace) && content.first != " " && content.first != "\t"
        }
    }

    private func apply(_ token: MarkdownToken, to storage: NSTextStorage, text: NSString, listLevels: [Int: Int]) {
        let range = token.range
        switch token.kind {
        case .frontmatter:
            // Hidden: the app shows properties in a strip above the text instead.
            var location = range.location
            while location < NSMaxRange(range) {
                var start = 0, end = 0, contentsEnd = 0
                text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
                collapseLine(NSRange(location: start, length: contentsEnd - start), storage: storage, text: text, height: 0.1)
                location = end
            }
            return

        case .heading(let level):
            let font = theme.headingFont(level: level)
            let inset = quoteInset(before: range, in: text)
            storage.addAttribute(.font, value: font, range: range)
            storage.addAttribute(.paragraphStyle, value: paragraphStyle {
                $0.firstLineHeadIndent = inset
                $0.headIndent = inset
            }, range: fromLineStart(range, in: text))

        case .blockquote, .callout:
            let style = paragraphStyle {
                $0.firstLineHeadIndent = Self.quoteIndent
                $0.headIndent = Self.quoteIndent
            }
            var block = BlockDecoration.quote
            if case .callout(let type) = token.kind {
                block = .callout(type: type)
                // The title line, after `[!type]`, is bold.
                if token.syntax.count > 1 {
                    let titleStart = NSMaxRange(token.syntax[1])
                    let lineEnd = NSMaxRange(text.lineRange(for: NSRange(location: titleStart, length: 0)))
                    let titleRange = NSRange(location: titleStart, length: max(0, min(lineEnd, NSMaxRange(range)) - titleStart))
                    addTrait(PlatformTraits.bold, in: titleRange, storage: storage)
                }
            }
            storage.addAttributes([.paragraphStyle: style, .pointBlock: block], range: range)

        case .listItem(let marker, let indent):
            let level = listLevels[range.location] ?? levelsAcross(indent)
            let inset = quoteInset(before: range, in: text)
            let start = inset + theme.indentPerLevel * CGFloat(level) + theme.markerWidth(for: marker)
            let style = paragraphStyle {
                $0.firstLineHeadIndent = start
                $0.headIndent = start
            }
            // From the line's start: a paragraph takes its style from its first character, which
            // in a quote is the `>`, before the item.
            storage.addAttribute(.paragraphStyle, value: style, range: fromLineStart(range, in: text))
            if let markerRange = token.syntax.first {
                // Hide the indent and the marker; the layout manager draws the marker instead.
                let hidden = NSRange(location: range.location, length: NSMaxRange(markerRange) - range.location)
                storage.addAttribute(.pointHidden, value: true, range: hidden)
                storage.addAttribute(.pointListMarker, value: ListMarkerDecoration(marker: marker, level: level, inset: inset),
                                     range: NSRange(location: range.location, length: 1))
                if case .task(done: true) = marker {
                    let content = NSRange(location: NSMaxRange(markerRange), length: NSMaxRange(range) - NSMaxRange(markerRange))
                    storage.addAttribute(.foregroundColor, value: PlatformColor.secondaryLabelColor, range: content)
                }
                // `- ! text`: the character and its space are hidden, and the line coloured.
                if let (character, color) = listHighlight(after: markerRange, in: range, text: text) {
                    storage.addAttribute(.pointHidden, value: true, range: character)
                    storage.addAttribute(.pointListHighlight, value: color, range: range)
                }
            }
            return

        case .codeBlock:
            let style = paragraphStyle {
                $0.firstLineHeadIndent = 12
                $0.headIndent = 12
                $0.tailIndent = -12
                $0.paragraphSpacing = 0
            }
            storage.addAttributes([.font: theme.mono, .paragraphStyle: style, .pointBlock: BlockDecoration.code,
                                   .pointLineHeight: CGFloat(1.15)], range: range)
            // The fences are hidden once the block is closed. While it isn't (it's being
            // written), its opening fence shows as typed, ```` ```list ```` say.
            guard token.syntax.count == 2 else { return }
            for fence in token.syntax {
                collapseLine(fence, storage: storage, text: text)
            }
            return

        case .thematicBreak:
            storage.addAttribute(.pointRule, value: true, range: range)

        case .table:
            // Drawn as a table once its cells are styled (see `layOutTable`), if it is a
            // well-formed one; otherwise left as Markdown.
            if !theme.rendersTables || MarkdownTable.lines(in: text, range: range) == nil {
                storage.addAttribute(.font, value: theme.mono, range: range)
            }

        case .footnoteDefinition:
            storage.addAttributes([
                .font: PlatformFont.systemFont(ofSize: theme.bodySize - 2),
                .foregroundColor: PlatformColor.secondaryLabelColor,
            ], range: range)

        case .strong:
            addTrait(PlatformTraits.bold, in: range, storage: storage)
        case .emphasis:
            addTrait(PlatformTraits.italic, in: range, storage: storage)
        case .strikethrough:
            storage.addAttribute(.strikethroughStyle, value: NSUnderlineStyle.single.rawValue, range: range)
        case .highlight:
            // Drawn by the layout manager, with rounded corners.
            storage.addAttribute(.pointRoundedBackground, value: PlatformColor.systemYellow.withAlphaComponent(0.35), range: range)
        case .code:
            let size = (storage.attribute(.font, at: range.location, effectiveRange: nil) as? PlatformFont)?.pointSize ?? theme.bodySize
            storage.addAttributes([
                .font: PlatformFont.monospacedSystemFont(ofSize: size * 0.88, weight: .regular),
                .pointRoundedBackground: PlatformColor.textColor.withAlphaComponent(0.07),
            ], range: range)
        case .link(let destination), .image(let destination):
            storage.addAttributes(pointing([.foregroundColor: PlatformColor.linkColor]), range: range)
            if Self.isWebAddress(destination), let close = token.syntax.last, close.location > range.location {
                markWebLink(at: close.location - 1, storage: storage) // The last letter of the link text.
            }
        case .url:
            storage.addAttributes(pointing([.foregroundColor: PlatformColor.linkColor]), range: range)
            markWebLink(at: NSMaxRange(range) - 1, storage: storage)
        case .wikiLink, .embed:
            let exists = linkExists(token, in: text) ?? true
            let color = exists ? PlatformColor.linkColor : PlatformColor.linkColor.withAlphaComponent(0.5)
            storage.addAttributes(pointing([.foregroundColor: color]), range: range)
            if !exists { storage.addAttribute(.pointMissingLink, value: true, range: range) }
        case .tag:
            // Drawn as a pill by the layout manager, with a little room on each side for it.
            storage.addAttributes(pointing([.pointTag: true]), range: range)
            // (As a word alone, it needs no room for that.)
            storage.addAttribute(.foregroundColor, value: ChipLook.tag, range: range)
            if theme.typography.tagShape == .word { break }
            if range.location > 0, text.character(at: range.location - 1) != 10 {
                storage.addAttribute(.kern, value: theme.tagSpace, range: NSRange(location: range.location - 1, length: 1))
            } else if theme.keepsTagsInsideMargin {
                let style = paragraphStyle { $0.firstLineHeadIndent = theme.tagSpace }
                storage.addAttribute(.paragraphStyle, value: style, range: text.lineRange(for: NSRange(location: range.location, length: 0)))
            }
            storage.addAttribute(.kern, value: theme.tagSpace, range: NSRange(location: NSMaxRange(range) - 1, length: 1))
        case .footnoteReference:
            storage.addAttributes([
                .font: PlatformFont.systemFont(ofSize: theme.bodySize * 0.75),
                .baselineOffset: theme.bodySize * 0.35,
                .foregroundColor: PlatformColor.linkColor,
            ], range: range)
        case .escape:
            break
        }

        for marker in token.syntax {
            storage.addAttribute(.pointHidden, value: true, range: marker)
        }
    }

    static func isWebAddress(_ destination: String) -> Bool {
        guard let scheme = URL(string: destination)?.scheme?.lowercased() else { return false }
        return ["http", "https", "mailto"].contains(scheme)
    }

    /// Makes room after a link's last letter for the arrow symbol, which the layout manager draws.
    private func markWebLink(at index: Int, storage: NSTextStorage) {
        guard index >= 0, index < storage.length else { return }
        let font = storage.attribute(.font, at: index, effectiveRange: nil) as? PlatformFont ?? theme.body
        storage.addAttributes([.pointWebLink: true, .kern: theme.webLinkSpace(for: font)], range: NSRange(location: index, length: 1))
    }

    private func paragraphStyle(_ configure: (NSMutableParagraphStyle) -> Void) -> NSParagraphStyle {
        let style = baseParagraphStyle.mutableCopy() as! NSMutableParagraphStyle
        configure(style)
        return style
    }

    // MARK: Tables

    /// Lays a table out as a grid, drawn by a view over it (see `TableGridView`), without a
    /// character changing. Its Markdown is hidden, and its first line is made as tall as the
    /// grid, its others a sliver, so the text after it starts below the grid. Each cell's text
    /// keeps its formatting here, for the grid to show; the grid's geometry (`TableDecoration`)
    /// is worked out here too, measuring each cell as the grid lays it out.
    func layOutTable(_ range: NSRange, storage: NSTextStorage, text: NSString) {
        guard theme.rendersTables, let lines = MarkdownTable.lines(in: text, range: range) else { return }
        let rows = lines.filter { !$0.isDelimiter }
        let table = MarkdownTable(lines: lines, text: text)
        let alignments = table.alignments
        let columns = alignments.count
        let padding = theme.tableCellPadding

        for cell in rows[0].cells {
            addTrait(PlatformTraits.bold, in: cell, storage: storage)
        }
        // `\|` is a pipe in a cell, even in code, where other escapes show.
        for row in rows {
            for cell in row.cells where cell.length > 1 {
                for k in cell.location..<(NSMaxRange(cell) - 1) where text.character(at: k) == 92 && text.character(at: k + 1) == 124 {
                    storage.addAttribute(.pointHidden, value: true, range: NSRange(location: k, length: 1))
                }
            }
        }
        // Fonts with the emoji fallback put back, so cells measure as they're drawn.
        storage.fixAttributes(in: range)

        let widths = columnWidths(table, rows: rows, range: range, storage: storage)
        var edges: [CGFloat] = [0]
        for width in widths { edges.append((edges.last! + width + padding * 2).rounded()) }
        // Each row as tall as its tallest cell, wrapped in its column.
        let heights = rows.enumerated().map { r, row in
            let tallest = (0..<columns).map { column -> CGFloat in
                let cell = column < row.cells.count ? tableCellText(row.cells[column], in: storage, alignment: alignments[column])
                    : NSAttributedString()
                return tableMeasurer.height(of: cell, width: widths[column], theme: theme,
                                            emptyAttributes: emptyCellAttributes(header: r == 0))
            }.max() ?? 0
            return tallest + theme.tableRowPadding * 2
        }
        let decoration = TableDecoration(columnEdges: edges, columnWidths: widths, rowHeights: heights, alignments: alignments)
        storage.addAttribute(.pointBlock, value: BlockDecoration.table(decoration), range: range)

        // The first line holds the grid's height; the rest, the delimiter row's too, are slivers.
        var location = range.location
        var first = true
        while location < NSMaxRange(range) {
            let line = text.lineRange(for: NSRange(location: location, length: 0))
            let last = NSMaxRange(line) >= NSMaxRange(range)
            let height = first ? heights.reduce(0, +) : 0.1
            let style = paragraphStyle {
                $0.minimumLineHeight = height
                $0.maximumLineHeight = height
                $0.lineHeightMultiple = 1
                $0.paragraphSpacingBefore = 0
                if !last { $0.paragraphSpacing = 0 }
            }
            storage.addAttribute(.paragraphStyle, value: style, range: line)
            first = false
            guard NSMaxRange(line) > location else { break }
            location = NSMaxRange(line)
        }
    }

    /// How wide each column's text is: as wide as its widest cell, unless the table is wider
    /// than the text, when the widest columns give up room until it fits. While the table is
    /// typed in, they stay as they were.
    private func columnWidths(_ table: MarkdownTable, rows: [MarkdownTable.Line], range: NSRange, storage: NSTextStorage) -> [CGFloat] {
        let columns = table.columnCount
        let narrowest = theme.bodySize * 2
        let room = theme.textWidth - theme.tableCellPadding * 2 * CGFloat(columns)
        if let held = heldTableWidths, held.table == range.location, held.widths.count == columns {
            return held.widths
        }
        let measured = rows.map { row in row.cells.map { visibleWidth(of: $0, in: storage) } }
        var widths = (0..<columns).map { column in
            max(narrowest, measured.compactMap { column < $0.count ? $0[column] : nil }.max() ?? 0)
        }
        guard widths.reduce(0, +) > room else { return widths }
        // Columns narrower than an equal share keep their width; the rest share what's left.
        var left = max(room, narrowest * CGFloat(columns))
        var open = Set(widths.indices)
        while !open.isEmpty {
            let share = left / CGFloat(open.count)
            let narrow = open.filter { widths[$0] <= share }
            guard !narrow.isEmpty else {
                for column in open { widths[column] = share.rounded(.down) }
                break
            }
            for column in narrow {
                left -= widths[column]
                open.remove(column)
            }
        }
        return widths
    }

    /// A table cell's text as its grid shows it: as styled in the note, aligned as its column is.
    func tableCellText(_ range: NSRange, in storage: NSAttributedString, alignment: MarkdownTable.Alignment) -> NSAttributedString {
        let text = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: range))
        let all = NSRange(location: 0, length: text.length)
        text.removeAttribute(.pointBlock, range: all)
        text.addAttribute(.paragraphStyle, value: tableCellParagraphStyle(alignment), range: all)
        return text
    }

    func tableCellParagraphStyle(_ alignment: MarkdownTable.Alignment) -> NSParagraphStyle {
        paragraphStyle {
            $0.paragraphSpacing = 0
            $0.alignment = switch alignment {
            case .center: .center
            case .right: .right
            case .none, .left: .natural
            }
        }
    }

    /// What an empty cell is measured with, and what's typed into one starts with.
    func emptyCellAttributes(header: Bool) -> [NSAttributedString.Key: Any] {
        var attributes = baseAttributes
        if header { attributes[.font] = theme.body.adding(PlatformTraits.bold) }
        return attributes
    }

    /// How wide a stretch of text is, leaving out what's hidden.
    private func visibleWidth(of range: NSRange, in storage: NSTextStorage) -> CGFloat {
        guard range.length > 0 else { return 0 }
        let visible = NSMutableAttributedString()
        storage.enumerateAttribute(.pointHidden, in: range) { value, part, _ in
            if value == nil { visible.append(storage.attributedSubstring(from: part)) }
        }
        return visible.size().width.rounded(.up)
    }

    /// Where a note's body starts: after its frontmatter's closing line and the blank line
    /// under it, if there is one (the usual gap, which is hidden with the frontmatter, so
    /// nothing typed at the body's start goes into it). 0 with no frontmatter.
    public static func bodyStart(in text: NSString, tokens: [MarkdownToken]) -> Int {
        guard let token = tokens.first, token.kind == .frontmatter, token.range.length > 0 else { return 0 }
        if let blank = blankLineAfterFrontmatter(in: text, tokens: tokens) { return NSMaxRange(text.lineRange(for: blank)) }
        let last = min(NSMaxRange(token.range) - 1, text.length - 1)
        guard last >= 0 else { return 0 }
        return NSMaxRange(text.lineRange(for: NSRange(location: last, length: 0)))
    }

    /// The blank line straight under the frontmatter (its contents, without its line break),
    /// if there is one.
    static func blankLineAfterFrontmatter(in text: NSString, tokens: [MarkdownToken]) -> NSRange? {
        guard let token = tokens.first, token.kind == .frontmatter, token.range.length > 0 else { return nil }
        let last = min(NSMaxRange(token.range) - 1, text.length - 1)
        guard last >= 0 else { return nil }
        let next = NSMaxRange(text.lineRange(for: NSRange(location: last, length: 0)))
        guard next < text.length else { return nil }
        var start = 0, end = 0, contentsEnd = 0
        text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: next, length: 0))
        let line = NSRange(location: start, length: contentsEnd - start)
        guard text.substring(with: line).trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
        return line
    }

    /// Hides a whole line under a fold, as frontmatter is hidden.
    func hideLine(_ line: NSRange, storage: NSTextStorage, text: NSString) {
        collapseLine(line, storage: storage, text: text, height: 0.1)
        // Nothing drawn for it either: no bullet, checkbox, tag pill or block background.
        let full = text.lineRange(for: line)
        for key: NSAttributedString.Key in [.pointListMarker, .pointTag, .pointWebLink, .pointRule, .pointBlock, .pointImage, .pointBlockEmbed] {
            storage.removeAttribute(key, range: full)
        }
    }

    /// Hides a whole line, such as a code fence, leaving only a sliver of space.
    private func collapseLine(_ line: NSRange, storage: NSTextStorage, text: NSString, height: CGFloat = 6) {
        let full = text.lineRange(for: line) // Includes the line break, which sets the line's height.
        let style = paragraphStyle {
            $0.minimumLineHeight = height
            $0.maximumLineHeight = height
            $0.lineHeightMultiple = 1
            $0.paragraphSpacing = 0
            $0.paragraphSpacingBefore = 0
        }
        storage.addAttributes([.font: PlatformFont.systemFont(ofSize: 1), .paragraphStyle: style, .pointCollapsed: true], range: full)
        if line.length > 0 { storage.addAttribute(.pointHidden, value: true, range: line) }
    }

    private func addTrait(_ trait: PlatformFontTraits, in range: NSRange, storage: NSTextStorage) {
        guard range.length > 0 else { return }
        storage.enumerateAttribute(.font, in: range) { value, subrange, _ in
            let font = value as? PlatformFont ?? theme.body
            storage.addAttribute(.font, value: font.adding(trait), range: subrange)
        }
    }
}
