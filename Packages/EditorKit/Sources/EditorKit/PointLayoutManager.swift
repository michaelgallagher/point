#if os(macOS)
import AppKit
#else
import UIKit
#endif
import MarkdownKit

/// Lays out note text with Markdown markers hidden, and draws what replaces them:
/// bullets, checkboxes, quote bars, callout and code backgrounds, and rules.
final class PointLayoutManager: NSLayoutManager, NSLayoutManagerDelegate {
    var theme = EditorTheme()
    /// Called when some of the layout is thrown away, to lay it all out again.
    var onInvalidateLayout: (() -> Void)?

    // The delegate's `layoutManagerDidInvalidateLayout` isn't called for every change (not a
    // new width, after layout is complete), so these are watched instead.
    override func invalidateLayout(forCharacterRange charRange: NSRange, actualCharacterRange actualCharRange: NSRangePointer?) {
        super.invalidateLayout(forCharacterRange: charRange, actualCharacterRange: actualCharRange)
        onInvalidateLayout?()
    }

    override func textContainerChangedGeometry(_ container: NSTextContainer) {
        super.textContainerChangedGeometry(container)
        onInvalidateLayout?()
    }

    /// Marks spaces, tabs and line breaks faintly, and odd invisible characters loudly (see
    /// `Invisibles`). Only drawing changes, not layout.
    var showsInvisibles = false {
        didSet {
            guard showsInvisibles != oldValue, let storage = textStorage else { return }
            invalidateDisplay(forCharacterRange: NSRange(location: 0, length: storage.length))
        }
    }

    override init() {
        super.init()
        delegate = self
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        delegate = self
    }

    // MARK: Hiding markers

    /// Hidden characters become zero-width control glyphs: still in the text, never drawn,
    /// and (unlike null glyphs) still placed on their own line, so cursor movement and
    /// hit-testing stay on the right line.
    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldGenerateGlyphs glyphs: UnsafePointer<CGGlyph>,
        properties: UnsafePointer<NSLayoutManager.GlyphProperty>,
        characterIndexes: UnsafePointer<Int>,
        font: PlatformFont,
        forGlyphRange glyphRange: NSRange
    ) -> Int {
        guard let storage = layoutManager.textStorage else { return 0 }
        var modified: [NSLayoutManager.GlyphProperty]?
        var hiddenRun = NSRange(location: NSNotFound, length: 0)
        for i in 0..<glyphRange.length {
            let index = characterIndexes[i]
            if !NSLocationInRange(index, hiddenRun) {
                guard let run = Self.hiddenRun(at: index, in: storage) else {
                    hiddenRun = NSRange(location: NSNotFound, length: 0)
                    continue
                }
                hiddenRun = run
            }
            if modified == nil {
                modified = Array(UnsafeBufferPointer(start: properties, count: glyphRange.length))
            }
            modified![i] = .controlCharacter
        }
        guard let modified else { return 0 }
        modified.withUnsafeBufferPointer {
            layoutManager.setGlyphs(glyphs, properties: $0.baseAddress!, characterIndexes: characterIndexes, font: font, forGlyphRange: glyphRange)
        }
        return glyphRange.length
    }

    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldUse action: NSLayoutManager.ControlCharacterAction,
        forControlCharacterAt charIndex: Int
    ) -> NSLayoutManager.ControlCharacterAction {
        guard let storage = layoutManager.textStorage, Self.hiddenRun(at: charIndex, in: storage) != nil,
              // A table's line breaks still end its lines, which hold its height.
              action != .paragraphBreak, action != .lineBreak else {
            return action
        }
        return .zeroAdvancement
    }

    /// The hidden stretch a character is in: a marker, or a table, whose grid is drawn by a
    /// view over it (see `TableGridView`).
    static func hiddenRun(at index: Int, in storage: NSTextStorage) -> NSRange? {
        var run = NSRange()
        if storage.attribute(.pointHidden, at: index, effectiveRange: &run) != nil { return run }
        if case .table? = storage.attribute(.pointBlock, at: index, effectiveRange: &run) as? BlockDecoration { return run }
        return nil
    }

    /// Adds the theme's extra line height half above and half below the text, so
    /// selections and backgrounds sit evenly around it.
    func layoutManager(
        _ layoutManager: NSLayoutManager,
        shouldSetLineFragmentRect lineFragmentRect: UnsafeMutablePointer<CGRect>,
        lineFragmentUsedRect: UnsafeMutablePointer<CGRect>,
        baselineOffset: UnsafeMutablePointer<CGFloat>,
        in textContainer: NSTextContainer,
        forGlyphRange glyphRange: NSRange
    ) -> Bool {
        guard let storage = layoutManager.textStorage, glyphRange.length > 0 else { return false }
        let characters = layoutManager.characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
        guard characters.location < storage.length else { return false }
        if let style = storage.attribute(.paragraphStyle, at: characters.location, effectiveRange: nil) as? NSParagraphStyle,
           style.maximumLineHeight > 0 {
            return false // A collapsed line, such as a code fence, keeps its sliver of height.
        }
        let multiple = storage.attribute(.pointLineHeight, at: characters.location, effectiveRange: nil) as? CGFloat
            ?? theme.lineHeightMultiple
        var tallest: CGFloat = 0
        // Text raised off the baseline (a footnote's number) makes the line taller by as much
        // as it reaches above the rest. The line keeps the height it has without it instead,
        // and the raised text sits in the room between lines.
        var isRaised = false, natural: CGFloat = 0, naturalBaseline: CGFloat = 0
        storage.enumerateAttributes(in: characters) { attributes, _, _ in
            guard let font = attributes[.font] as? PlatformFont else { return }
            tallest = max(tallest, font.ascender - font.descender)
            if (attributes[.baselineOffset] as? CGFloat ?? 0) > 0 {
                isRaised = true
            } else {
                #if canImport(AppKit)
                natural = max(natural, layoutManager.defaultLineHeight(for: font))
                naturalBaseline = max(naturalBaseline, layoutManager.defaultBaselineOffset(for: font))
                #else
                natural = max(natural, font.lineHeight)
                naturalBaseline = max(naturalBaseline, font.ascender)
                #endif
            }
        }
        if isRaised, natural > 0, lineFragmentRect.pointee.height > natural {
            let excess = lineFragmentRect.pointee.height - natural
            lineFragmentRect.pointee.size.height = natural
            lineFragmentUsedRect.pointee.size.height = max(lineFragmentUsedRect.pointee.height - excess, 0)
            baselineOffset.pointee = naturalBaseline
        } else {
            isRaised = false
        }
        let extra = (tallest * (multiple - 1)).rounded()
        guard extra > 0 else { return isRaised }
        lineFragmentRect.pointee.size.height += extra
        lineFragmentUsedRect.pointee.size.height += extra
        baselineOffset.pointee += extra / 2
        return true
    }

    /// The empty line after the note's last line break takes that line's paragraph style. After
    /// a table or another collapsed line, that's a sliver, which would leave the cursor there
    /// invisible, so the line is given the height of a line of body text.
    override func setExtraLineFragmentRect(_ fragmentRect: CGRect, usedRect: CGRect, textContainer container: NSTextContainer) {
        guard let storage = textStorage, storage.length > 0, fragmentRect.width > 0,
              let style = storage.attribute(.paragraphStyle, at: storage.length - 1, effectiveRange: nil) as? NSParagraphStyle,
              style.maximumLineHeight > 0 else {
            return super.setExtraLineFragmentRect(fragmentRect, usedRect: usedRect, textContainer: container)
        }
        let font = theme.body
        let height = (font.ascender - font.descender + font.leading).rounded(.up) + ((font.ascender - font.descender) * (theme.lineHeightMultiple - 1)).rounded()
        guard fragmentRect.height < height else {
            return super.setExtraLineFragmentRect(fragmentRect, usedRect: usedRect, textContainer: container)
        }
        var fragment = fragmentRect, used = usedRect
        fragment.size.height = height
        used.size.height = height
        super.setExtraLineFragmentRect(fragment, usedRect: used, textContainer: container)
    }

    // MARK: Drawing

    override func drawGlyphs(forGlyphRange glyphsToShow: NSRange, at origin: CGPoint) {
        super.drawGlyphs(forGlyphRange: glyphsToShow, at: origin)
        if showsInvisibles { drawInvisibles(forGlyphRange: glyphsToShow, at: origin) }
    }

    /// Show Invisibles' marks: a dot for a space, an arrow for a tab, ¬ for a line break, all
    /// faint; and in a stronger colour, a ring for any other space, a diamond under the text
    /// for a zero-width character, and ¬ for a Unicode line separator. Hidden Markdown, a
    /// table's text and collapsed lines get none. Drawn as shapes, all in four fills and
    /// strokes, so a screenful of spaces costs next to nothing.
    private func drawInvisibles(forGlyphRange glyphs: NSRange, at origin: CGPoint) {
        guard let storage = textStorage, storage.length > 0, glyphs.length > 0 else { return }
        let text = storage.string as NSString
        let characters = characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
        let faintFill = PlatformBezierPath(), faintStroke = PlatformBezierPath()
        let loudFill = PlatformBezierPath(), loudStroke = PlatformBezierPath()
        var strokeWidth: CGFloat = 1

        // Run caches, so each attribute is looked up once a run, not once a character.
        var hiddenUntil = -1, isHidden = false
        var fontUntil = -1, font = theme.body
        var lineGlyphs = NSRange(location: NSNotFound, length: 0), line = CGRect.zero

        for index in characters.location..<NSMaxRange(characters) {
            guard let kind = Invisibles.kind(at: index, in: text) else { continue }
            if index >= hiddenUntil {
                var hiddenRange = NSRange(), blockRange = NSRange(), styleRange = NSRange()
                let hidden = storage.attribute(.pointHidden, at: index, effectiveRange: &hiddenRange) != nil
                var isTable = false
                if case .table? = storage.attribute(.pointBlock, at: index, effectiveRange: &blockRange) as? BlockDecoration { isTable = true }
                // A collapsed line (a code fence, a folded line) keeps only a sliver of height.
                let style = storage.attribute(.paragraphStyle, at: index, effectiveRange: &styleRange) as? NSParagraphStyle
                let isCollapsed = (style?.maximumLineHeight ?? 0) > 0
                isHidden = hidden || isTable || isCollapsed
                hiddenUntil = min(NSMaxRange(hiddenRange), NSMaxRange(blockRange), NSMaxRange(styleRange))
            }
            if isHidden { continue }
            if index >= fontUntil {
                var range = NSRange()
                font = storage.attribute(.font, at: index, effectiveRange: &range) as? PlatformFont ?? theme.body
                fontUntil = NSMaxRange(range)
            }
            let glyph = glyphIndexForCharacter(at: index)
            guard glyph < numberOfGlyphs else { continue }
            if !NSLocationInRange(glyph, lineGlyphs) {
                line = lineFragmentRect(forGlyphAt: glyph, effectiveRange: &lineGlyphs)
            }
            let place = location(forGlyphAt: glyph)
            let x = origin.x + line.minX + place.x
            let baseline = origin.y + line.minY + place.y
            let size = font.pointSize
            let middle = baseline - font.xHeight / 2
            strokeWidth = max(1, (size * 0.06).rounded())
            // The room the character takes: to the next glyph on the line.
            var advance = size * 0.25
            if glyph + 1 < NSMaxRange(lineGlyphs) {
                let next = location(forGlyphAt: glyph + 1).x - place.x
                if next > 0 { advance = next }
            }

            switch kind {
            case .space:
                let d = max(1.5, size * 0.12)
                faintFill.append(PlatformBezierPath(ovalIn: CGRect(x: x + advance / 2 - d / 2, y: middle - d / 2, width: d, height: d)))
            case .oddSpace:
                let d = max(3, size * 0.26)
                loudStroke.append(PlatformBezierPath(ovalIn: CGRect(x: x + advance / 2 - d / 2, y: middle - d / 2, width: d, height: d)))
            case .tab:
                let inset = size * 0.12
                let left = x + inset, right = x + max(min(advance, size * 1.2) - inset, inset + size * 0.3)
                let head = size * 0.18
                faintStroke.move(to: CGPoint(x: left, y: middle))
                faintStroke.line(to: CGPoint(x: right, y: middle))
                faintStroke.move(to: CGPoint(x: right - head, y: middle - head))
                faintStroke.line(to: CGPoint(x: right, y: middle))
                faintStroke.line(to: CGPoint(x: right - head, y: middle + head))
            case .lineBreak, .oddBreak:
                let path = kind == .lineBreak ? faintStroke : loudStroke
                let left = x + size * 0.12, right = left + size * 0.38
                let top = baseline - font.xHeight * 0.7
                path.move(to: CGPoint(x: left, y: top))
                path.line(to: CGPoint(x: right, y: top))
                path.line(to: CGPoint(x: right, y: top + font.xHeight * 0.4))
            case .zeroWidth:
                // Below the line, between the letters it sits between, so it's never taken
                // for the cursor.
                let r = max(2.5, size * 0.16), y = baseline + r * 1.4
                let diamond = PlatformBezierPath()
                diamond.move(to: CGPoint(x: x, y: y - r))
                diamond.line(to: CGPoint(x: x + r, y: y))
                diamond.line(to: CGPoint(x: x, y: y + r))
                diamond.line(to: CGPoint(x: x - r, y: y))
                diamond.close()
                loudFill.append(diamond)
            }
        }

        let faint = PlatformColor.tertiaryLabelColor, loud = PlatformColor.systemOrange
        faint.setFill(); faintFill.fill()
        loud.setFill(); loudFill.fill()
        for (path, color) in [(faintStroke, faint), (loudStroke, loud)] {
            path.lineWidth = strokeWidth
            path.lineCapStyle = .round
            path.lineJoinStyle = .round
            color.setStroke()
            path.stroke()
        }
    }

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: CGPoint) {
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        guard let storage = textStorage, let container = textContainers.first else { return }
        let characters = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        let everything = NSRange(location: 0, length: storage.length)

        storage.enumerateAttribute(.pointNotesBox, in: characters) { value, range, stop in
            guard value != nil else { return }
            var full = NSRange()
            _ = storage.attribute(.pointNotesBox, at: range.location, longestEffectiveRange: &full, in: everything)
            drawNotesBox(for: full, container: container, origin: origin)
            stop.pointee = true
        }

        var drawnBlocks = Set<Int>()
        storage.enumerateAttribute(.pointBlock, in: characters) { value, range, _ in
            guard let block = value as? BlockDecoration else { return }
            var full = NSRange()
            _ = storage.attribute(.pointBlock, at: range.location, longestEffectiveRange: &full, in: everything)
            guard drawnBlocks.insert(full.location).inserted else { return }
            if case .table = block { return } // Drawn by its grid view.
            draw(block, rect: rect(forCharacters: full, in: container, origin: origin), range: full, storage: storage)
        }

        storage.enumerateAttribute(.pointListHighlight, in: characters) { value, range, _ in
            guard let color = value as? PlatformColor else { return }
            // Item by item: two in a row with the same colour are still two.
            let text = storage.string as NSString
            var location = range.location
            while location < NSMaxRange(range) {
                let line = text.lineRange(for: NSRange(location: location, length: 0))
                drawListHighlight(color, for: NSIntersectionRange(line, range), storage: storage, container: container, origin: origin)
                location = NSMaxRange(line)
            }
        }

        drawListGuides(in: characters, storage: storage, container: container, origin: origin)

        storage.enumerateAttribute(.pointListMarker, in: characters) { value, range, _ in
            guard let decoration = value as? ListMarkerDecoration else { return }
            draw(decoration, at: range.location, storage: storage, container: container, origin: origin)
        }

        storage.enumerateAttribute(.pointRoundedBackground, in: characters) { value, range, _ in
            guard let color = value as? PlatformColor else { return }
            drawRoundedBackground(color, for: range, storage: storage, container: container, origin: origin)
        }

        storage.enumerateAttribute(.pointTag, in: characters) { value, range, _ in
            guard value != nil else { return }
            drawTagPill(for: range, storage: storage, container: container, origin: origin)
        }

        storage.enumerateAttribute(.pointWebLink, in: characters) { value, range, _ in
            guard value != nil else { return }
            drawWebLinkSymbol(after: range.location, storage: storage, container: container, origin: origin)
        }

        storage.enumerateAttribute(.pointRule, in: characters) { value, range, _ in
            guard value != nil else { return }
            let line = lineRect(containing: range.location, storage: storage)
            let padding = container.lineFragmentPadding
            let y = (origin.y + line.midY).rounded() + 0.5
            PlatformColor.separatorColor.setStroke()
            let path = PlatformBezierPath()
            path.move(to: CGPoint(x: origin.x + line.minX + padding, y: y))
            path.line(to: CGPoint(x: origin.x + line.maxX - padding, y: y))
            path.lineWidth = 1
            path.stroke()
        }
    }

    /// Reader mode's your notes: a softly tinted box, its outside lined up with the article's
    /// text and the notes inset inside it (`MarkdownStyler.notesInset`), labelled at its top,
    /// in the room the first paragraph leaves above itself.
    private func drawNotesBox(for range: NSRange, container: NSTextContainer, origin: CGPoint) {
        let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        guard glyphs.length > 0 else { return }
        let first = lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
        let last = lineFragmentUsedRect(forGlyphAt: NSMaxRange(glyphs) - 1, effectiveRange: nil)
        let padding = container.lineFragmentPadding
        // Its outside on the text's edges, as wide as the article; the notes inset within it.
        let left = origin.x + padding, right = origin.x + container.size.width - padding
        let top = origin.y + first.minY + 2
        let bottom = origin.y + last.maxY + 16
        let box = CGRect(x: left, y: top, width: right - left, height: bottom - top)
        PlatformColor.textColor.withAlphaComponent(0.055).setFill()
        PlatformBezierPath(roundedRect: box, xRadius: 12, yRadius: 12).fill()
        let font = PlatformFont.systemFont(ofSize: max(11, theme.bodySize * 0.62), weight: .semibold)
        let label = NSAttributedString(string: "NOTES", attributes: [
            .font: font, .foregroundColor: PlatformColor.secondaryLabelColor, .kern: 0.6,
        ])
        label.draw(at: CGPoint(x: left + MarkdownStyler.notesInset, y: top + 11))
    }

    /// How far your notes are inset in their box, at a character: none outside it.
    private func notesInset(at index: Int, storage: NSTextStorage) -> CGFloat {
        guard index < storage.length, storage.attribute(.pointNotesBox, at: index, effectiveRange: nil) != nil else { return 0 }
        return MarkdownStyler.notesInset
    }

    /// The top and height of anything drawn behind text, on the line it's in, so an item's
    /// highlight, a highlight, a tag and code are all one height, level with each other. Around
    /// the capitals, with a little more room below them (letters' tails need it), and short of
    /// the line's own height, so two on lines in a row never touch.
    private func markSpan(atGlyph glyph: Int, storage: NSTextStorage, origin: CGPoint) -> (top: CGFloat, height: CGFloat) {
        var glyphs = NSRange()
        let line = lineFragmentRect(forGlyphAt: glyph, effectiveRange: &glyphs)
        // By the line's largest text, not the marked text's own: code is a little smaller.
        var font = theme.body
        storage.enumerateAttribute(.font, in: characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)) { value, _, _ in
            if let other = value as? PlatformFont, other.pointSize > font.pointSize { font = other }
        }
        let multiple = storage.attribute(.pointLineHeight, at: characterIndexForGlyph(at: glyph), effectiveRange: nil) as? CGFloat ?? theme.lineHeightMultiple
        let text = font.ascender - font.descender
        let lineHeight = (text + font.leading).rounded(.up) + (text * (multiple - 1)).rounded()
        let height = min((text * 1.15).rounded(), lineHeight - 2)
        // (The line's baseline: a glyph raised off it, in a footnote's number, is put back.)
        let raised = storage.attribute(.baselineOffset, at: characterIndexForGlyph(at: glyph), effectiveRange: nil) as? CGFloat ?? 0
        let baseline = origin.y + line.minY + location(forGlyphAt: glyph).y + raised
        return ((baseline - (font.capHeight + height) / 2 + 0.5).rounded(), height)
    }
    /// The corners of a mark on the text. (A tag, which can be clicked, has a chip's.)
    private static let markCorner: CGFloat = 5

    /// A highlighted list item's background: its colour, faint, from just before its marker to
    /// the end of the text column, on each line the item takes.
    private func drawListHighlight(_ color: PlatformColor, for range: NSRange, storage: NSTextStorage, container: NSTextContainer, origin: CGPoint) {
        // The item's marker is where its text starts: at its line's start, or after `> ` in a quote.
        let start = (storage.string as NSString).lineRange(for: NSRange(location: range.location, length: 0)).location
        guard let decoration = (storage.attribute(.pointListMarker, at: start, effectiveRange: nil)
                                ?? storage.attribute(.pointListMarker, at: range.location, effectiveRange: nil)) as? ListMarkerDecoration else { return }
        let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        guard glyphs.length > 0 else { return }
        var bounds = CGRect.null
        enumerateLineFragments(forGlyphRange: glyphs) { line, _, _, _, _ in bounds = bounds.union(line) }
        guard !bounds.isNull else { return }
        let left = container.lineFragmentPadding + notesInset(at: range.location, storage: storage) + decoration.inset + theme.indentPerLevel * CGFloat(decoration.level) - 4
        // Lowered to centre on the letters: the line has the font's room above its capitals
        // as well as the line height's, so the whole line's rect sat high on the text.
        let font = storage.attribute(.font, at: range.location, effectiveRange: nil) as? PlatformFont ?? theme.body
        let lowered = ((font.ascender - font.capHeight) / 2).rounded()
        let rect = CGRect(x: origin.x + left, y: origin.y + bounds.minY + lowered,
                          width: bounds.maxX - container.lineFragmentPadding - notesInset(at: range.location, storage: storage) - left + 4, height: bounds.height)
        color.withAlphaComponent(0.14).setFill()
        if theme.typography.hasEvenMarks {
            let first = markSpan(atGlyph: glyphs.location, storage: storage, origin: origin)
            let last = markSpan(atGlyph: NSMaxRange(glyphs) - 1, storage: storage, origin: origin)
            let box = CGRect(x: rect.minX, y: first.top, width: rect.width, height: last.top + last.height - first.top)
            PlatformBezierPath(roundedRect: box, xRadius: Self.markCorner, yRadius: Self.markCorner).fill()
            return
        }
        PlatformBezierPath(roundedRect: rect.insetBy(dx: 0, dy: 1), xRadius: 5, yRadius: 5).fill()
    }

    /// A highlight's or inline code's background: around the text's own height, not the whole
    /// line, with slightly rounded corners, on each line it covers.
    private func drawRoundedBackground(_ color: PlatformColor, for range: NSRange, storage: NSTextStorage, container: NSTextContainer, origin: CGPoint) {
        let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        guard glyphs.length > 0 else { return }
        color.setFill()
        enumerateLineFragments(forGlyphRange: glyphs) { [self] line, _, _, lineGlyphs, _ in
            let part = NSIntersectionRange(glyphs, lineGlyphs)
            guard part.length > 0 else { return }
            let bounds = boundingRect(forGlyphRange: part, in: container)
            guard bounds.width > 0.5 else { return }
            if theme.typography.hasEvenMarks {
                let span = markSpan(atGlyph: part.location, storage: storage, origin: origin)
                let box = CGRect(x: origin.x + bounds.minX - 2, y: span.top, width: bounds.width + 4, height: span.height)
                PlatformBezierPath(roundedRect: box, xRadius: Self.markCorner, yRadius: Self.markCorner).fill()
                return
            }
            let character = characterIndexForGlyph(at: part.location)
            let font = storage.attribute(.font, at: min(character, storage.length - 1), effectiveRange: nil) as? PlatformFont ?? theme.body
            let baseline = origin.y + line.minY + location(forGlyphAt: part.location).y
            // From a little above the capitals to a little below the descenders: the font's
            // ascender, which it ran from, leaves more room above the letters than below, so
            // the colour sat high on them.
            let top = baseline - font.capHeight - 3.5, bottom = baseline - font.descender + 2
            let rect = CGRect(x: origin.x + bounds.minX - 2, y: top.rounded(), width: bounds.width + 4, height: (bottom - top).rounded())
            PlatformBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3).fill()
        }
    }

    /// A tag's background: fully rounded, in the system highlight colour.
    private func drawTagPill(for range: NSRange, storage: NSTextStorage, container: NSTextContainer, origin: CGPoint) {
        guard theme.typography.tagShape != .word else { return }
        let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        guard glyphs.length > 0 else { return }
        let font = storage.attribute(.font, at: range.location, effectiveRange: nil) as? PlatformFont ?? theme.body
        // A tag has no spaces, so it never wraps: one line, one pill.
        let line = lineFragmentRect(forGlyphAt: glyphs.location, effectiveRange: nil)
        let bounds = boundingRect(forGlyphRange: glyphs, in: container)
        let baseline = origin.y + line.minY + location(forGlyphAt: glyphs.location).y
        let height = (font.ascender - font.descender + theme.tagRise * 2).rounded()
        // The glyphs' bounds include the space added after the tag's last letter; leave it out.
        let trailing = storage.attribute(.kern, at: NSMaxRange(range) - 1, effectiveRange: nil) as? CGFloat ?? 0
        let rect = CGRect(x: origin.x + bounds.minX - theme.tagSpace, y: baseline - font.ascender - theme.tagRise,
                          width: bounds.width - trailing + theme.tagSpace * 2, height: height)
        if theme.typography.tagShape == .chip {
            // Its outline kept inside it, and on whole points, so it's sharp. Around the letters
            // evenly: the font leaves more room above its capitals than below its baseline.
            var top = (baseline - font.capHeight - 4).rounded(), bottom = (baseline - font.descender + 1).rounded()
            if theme.typography.hasEvenMarks {
                let span = markSpan(atGlyph: glyphs.location, storage: storage, origin: origin)
                top = span.top
                bottom = span.top + span.height
            }
            let box = CGRect(x: (rect.minX + 1).rounded(), y: top, width: (rect.width - 2).rounded(), height: bottom - top)
            let corner = ChipLook.cornerRadius(height: box.height)
            ChipLook.fill.setFill()
            PlatformBezierPath(roundedRect: box, xRadius: corner, yRadius: corner).fill()
            ChipLook.outline.setStroke()
            let outline = PlatformBezierPath(roundedRect: box.insetBy(dx: 0.5, dy: 0.5), xRadius: corner - 0.5, yRadius: corner - 0.5)
            outline.lineWidth = 1
            outline.stroke()
            return
        }
        // The highlight colour, a quarter of the way towards the page colour, so pills stay light.
        let fill = PlatformColor.selectedTextBackgroundColor.blended(withFraction: 0.25, of: .textBackgroundColor) ?? .selectedTextBackgroundColor
        fill.setFill()
        PlatformBezierPath(roundedRect: rect, xRadius: height / 2, yRadius: height / 2).fill()
    }

    /// The `arrow.up.right.circle` symbol in the space made after a web link's last letter.
    private func drawWebLinkSymbol(after index: Int, storage: NSTextStorage, container: NSTextContainer, origin: CGPoint) {
        let glyph = glyphIndexForCharacter(at: index)
        let font = storage.attribute(.font, at: index, effectiveRange: nil) as? PlatformFont ?? theme.body
        let line = lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        let letter = boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
        // The symbol sits at the end of the letter's advance, which includes the added space.
        var end = letter.maxX
        if glyph + 1 < numberOfGlyphs, lineFragmentRect(forGlyphAt: glyph + 1, effectiveRange: nil).minY == line.minY {
            end = line.minX + location(forGlyphAt: glyph + 1).x
        }
        let size = theme.webLinkSymbolSize(for: font)
        let baseline = origin.y + line.minY + location(forGlyphAt: glyph).y
        let rect = CGRect(x: origin.x + end - size - 1, y: baseline - font.capHeight / 2 - size / 2, width: size, height: size)
        symbolImage("arrow.up.right.circle", pointSize: size, colors: [.linkColor], description: "Web link")?.drawFlipped(in: rect)
    }

    /// The line fragment holding the character at `index`.
    ///
    /// Measured from the line's first visible glyph (or its line break), because hidden
    /// glyphs at the start of a line are reported as part of the line before.
    func lineRect(containing index: Int, storage: NSTextStorage) -> CGRect {
        guard storage.length > 0 else { return extraLineFragmentRect }
        let text = storage.string as NSString
        var start = 0, end = 0, contentsEnd = 0
        text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: min(index, text.length), length: 0))
        var k = start
        while k < contentsEnd, storage.attribute(.pointHidden, at: k, effectiveRange: nil) != nil { k += 1 }
        if k >= text.length {
            // A fully hidden last line with no line break: fall back to its first glyph.
            k = min(start, text.length - 1)
        }
        return lineFragmentRect(forGlyphAt: glyphIndexForCharacter(at: k), effectiveRange: nil)
    }

    /// The last line fragment of the line holding `index`: where a line that wraps ends, which
    /// `lineRect(containing:storage:)` (its first fragment) isn't.
    func lastLineRect(containing index: Int, storage: NSTextStorage) -> CGRect {
        guard storage.length > 0 else { return extraLineFragmentRect }
        let text = storage.string as NSString
        var start = 0, end = 0, contentsEnd = 0
        text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: min(index, text.length), length: 0))
        var k = contentsEnd - 1
        while k >= start, storage.attribute(.pointHidden, at: k, effectiveRange: nil) != nil { k -= 1 }
        guard k >= start else { return lineRect(containing: index, storage: storage) }
        return lineFragmentRect(forGlyphAt: glyphIndexForCharacter(at: k), effectiveRange: nil)
    }

    /// The first visible character on the line holding `index`, or nil if the line is all hidden.
    func firstVisibleCharacter(onLineOf index: Int, storage: NSTextStorage) -> Int? {
        let text = storage.string as NSString
        var start = 0, end = 0, contentsEnd = 0
        text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: min(index, text.length), length: 0))
        var k = start
        while k < contentsEnd, storage.attribute(.pointHidden, at: k, effectiveRange: nil) != nil { k += 1 }
        return k < contentsEnd ? k : nil
    }

    /// The full-width rectangle covering the lines of a character range.
    private func rect(forCharacters range: NSRange, in container: NSTextContainer, origin: CGPoint) -> CGRect {
        guard range.length > 0, let storage = textStorage else { return .zero }
        let first = lineRect(containing: range.location, storage: storage)
        let last = lastLineRect(containing: NSMaxRange(range) - 1, storage: storage)
        let padding = container.lineFragmentPadding
        // Without any room its first paragraph asks above it, or its last below more than
        // usual (reader mode's notes make room for their label, and below their box).
        let before = (storage.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle)?.paragraphSpacingBefore ?? 0
        let after = max(theme.paragraphSpacing,
                        (storage.attribute(.paragraphStyle, at: NSMaxRange(range) - 1, effectiveRange: nil) as? NSParagraphStyle)?.paragraphSpacing ?? 0)
        let inset = notesInset(at: range.location, storage: storage)
        return CGRect(
            x: origin.x + first.minX + padding + inset,
            y: origin.y + first.minY + before,
            width: first.width - padding * 2 - inset * 2,
            height: last.maxY - first.minY - before - after
        )
    }

    private func draw(_ block: BlockDecoration, rect: CGRect, range: NSRange, storage: NSTextStorage) {
        guard rect.height > 0 else { return }
        switch block {
        case .quote:
            PlatformColor.labelColor.setFill() // Black, or white in dark mode.
            PlatformBezierPath(roundedRect: CGRect(x: rect.minX + 2, y: rect.minY, width: 3, height: rect.height), xRadius: 1.5, yRadius: 1.5).fill()
        case .callout(let type):
            let color = theme.calloutColor(type)
            color.withAlphaComponent(0.1).setFill()
            PlatformBezierPath(roundedRect: rect.insetBy(dx: 0, dy: -2), xRadius: 6, yRadius: 6).fill()
            color.setFill()
            PlatformBezierPath(roundedRect: CGRect(x: rect.minX + 2, y: rect.minY + 2, width: 3, height: rect.height - 4), xRadius: 1.5, yRadius: 1.5).fill()
            // With no title of its own, a callout is titled by its type, as in Obsidian.
            if firstVisibleCharacter(onLineOf: range.location, storage: storage) == nil {
                let font = PlatformFont.systemFont(ofSize: theme.bodySize, weight: .bold)
                let label = type.prefix(1).uppercased() + type.dropFirst()
                let baseline = rect.minY + location(forGlyphAt: glyphIndexForCharacter(at: range.location)).y
                (label as NSString).draw(at: CGPoint(x: rect.minX + 16, y: baseline - font.ascender),
                                         withAttributes: [.font: font, .foregroundColor: color])
            }
        case .code:
            PlatformColor.textColor.withAlphaComponent(0.05).setFill()
            PlatformBezierPath(roundedRect: rect, xRadius: 6, yRadius: 6).fill()
        case .table:
            break // Drawn by its grid view.
        }
    }

    private func draw(_ decoration: ListMarkerDecoration, at index: Int, storage: NSTextStorage, container: NSTextContainer, origin: CGPoint) {
        let line = lineRect(containing: index, storage: storage)
        let font = textFont(near: index, storage: storage)
        let baseline: CGFloat
        if let visible = firstVisibleCharacter(onLineOf: index, storage: storage) {
            baseline = origin.y + line.minY + location(forGlyphAt: glyphIndexForCharacter(at: visible)).y
        } else {
            // An empty item: its hidden marker glyphs still sit on the baseline.
            baseline = origin.y + line.minY + location(forGlyphAt: glyphIndexForCharacter(at: index)).y
        }
        let x = origin.x + container.lineFragmentPadding + notesInset(at: index, storage: storage) + decoration.inset + theme.indentPerLevel * CGFloat(decoration.level)

        switch decoration.marker {
        case .bullet:
            // A highlighted item's bullet is in its colour.
            let highlight = storage.attribute(.pointListHighlight, at: index, effectiveRange: nil) as? PlatformColor
            if theme.typography.bullet == .dash {
                // In the body's own weight, though the item may start in bold; centred where a dot
                // is, so the line under an item with others nested in it still meets its middle.
                let dash = "–" as NSString
                let attributes: [NSAttributedString.Key: Any] = [.font: theme.body, .foregroundColor: highlight ?? PlatformColor.secondaryLabelColor]
                dash.draw(at: CGPoint(x: x + theme.markerAxis - dash.size(withAttributes: attributes).width / 2, y: baseline - theme.body.ascender), withAttributes: attributes)
                break
            }
            (highlight ?? PlatformColor.textColor).setFill()
            PlatformBezierPath(ovalIn: bulletRect(x: x, baseline: baseline, font: font)).fill()
        case .ordered(let number):
            let label = "\(number)." as NSString
            let attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: PlatformColor.secondaryLabelColor]
            let width = label.size(withAttributes: attributes).width
            label.draw(at: CGPoint(x: x + theme.markerWidth - 6 - width, y: baseline - font.ascender), withAttributes: attributes)
        case .task(let done):
            let rect = checkboxRect(x: x, baseline: baseline, font: font)
            let color: PlatformColor = done ? .controlAccentColor : .tertiaryLabelColor
            let name = done ? "checkmark.circle.fill" : "circle"
            symbolImage(name, pointSize: rect.height, colors: [done ? .white : color, color], description: done ? "Done" : "To do")?
                .drawFlipped(in: rect)
        }
    }

    // MARK: List guides

    /// A thin vertical line under each list item that has items nested beneath it, centred
    /// on its marker, so a sub-list reads as belonging to the item above it. It starts the
    /// same distance below the item's marker as it stops above the next marker down (the
    /// next item after the nested ones, or where one would be when the list ends there).
    private func drawListGuides(in visible: NSRange, storage: NSTextStorage, container: NSTextContainer, origin: CGPoint) {
        // Every item in the note, as a nested item can start above what's being drawn.
        var items: [(index: Int, decoration: ListMarkerDecoration)] = []
        storage.enumerateAttribute(.pointListMarker, in: NSRange(location: 0, length: storage.length)) { value, range, _ in
            if let decoration = value as? ListMarkerDecoration { items.append((range.location, decoration)) }
        }
        guard items.count > 1 else { return }
        let text = storage.string as NSString
        let gap: CGFloat = 4
        PlatformColor.separatorColor.setFill()
        for (i, item) in items.enumerated() {
            // The items after it nested deeper, up to the next at its level or above, or a
            // paragraph that ends the list.
            var last: Int?
            var j = i + 1
            while j < items.count, items[j].decoration.level > item.decoration.level,
                  Self.onlyContinues(text, from: items[j - 1].index, to: items[j].index) {
                last = j
                j += 1
            }
            guard let last else { continue }
            let lastLine = text.lineRange(for: NSRange(location: items[last].index, length: 0))
            let span = NSRange(location: item.index, length: NSMaxRange(lastLine) - item.index)
            guard NSIntersectionRange(span, visible).length > 0 || NSLocationInRange(visible.location, span) else { continue }

            let marker = markerRect(for: item, storage: storage, container: container, origin: origin)
            let top = marker.maxY + gap
            let bottom: CGFloat
            if j < items.count, items[j].decoration.level <= item.decoration.level,
               Self.onlyContinues(text, from: items[last].index, to: items[j].index) {
                // The next item, at this item's level: stop as far above its marker.
                bottom = markerRect(for: items[j], storage: storage, container: container, origin: origin).minY - gap
            } else {
                // The list ends: stop where this item's marker would be on the line after.
                let lastRect = lastLineRect(containing: max(NSMaxRange(lastLine) - 1, items[last].index), storage: storage)
                let itemLine = lineRect(containing: item.index, storage: storage)
                bottom = origin.y + lastRect.maxY + (marker.minY - (origin.y + itemLine.minY)) - gap
            }
            guard bottom > top else { continue }
            let width: CGFloat = 1
            PlatformBezierPath(rect: CGRect(x: (marker.midX - width / 2).rounded(), y: top.rounded(), width: width, height: (bottom - top).rounded())).fill()
        }
    }

    /// Where the list item's marker on the line at `index` is drawn, in the view.
    func listMarkerRect(at index: Int, decoration: ListMarkerDecoration, storage: NSTextStorage,
                        container: NSTextContainer, origin: CGPoint) -> CGRect {
        markerRect(for: (index, decoration), storage: storage, container: container, origin: origin)
    }

    /// Where an item's marker is drawn, in the view.
    private func markerRect(for item: (index: Int, decoration: ListMarkerDecoration), storage: NSTextStorage,
                            container: NSTextContainer, origin: CGPoint) -> CGRect {
        let line = lineRect(containing: item.index, storage: storage)
        let font = textFont(near: item.index, storage: storage)
        let first = firstVisibleCharacter(onLineOf: item.index, storage: storage) ?? item.index
        let baseline = origin.y + line.minY + location(forGlyphAt: glyphIndexForCharacter(at: first)).y
        let x = origin.x + container.lineFragmentPadding + notesInset(at: item.index, storage: storage) + item.decoration.inset + theme.indentPerLevel * CGFloat(item.decoration.level)
        return markerRect(item.decoration.marker, x: x, baseline: baseline, font: font)
    }

    /// Whether only an item's own continuation lies between two items' lines: lines indented
    /// under the item, with blank lines among them, not a paragraph that ends the list. An
    /// empty line just above the next item separates the two, so a guide stops before it.
    private static func onlyContinues(_ text: NSString, from previous: Int, to next: Int) -> Bool {
        let previousLine = text.lineRange(for: NSRange(location: previous, length: 0))
        let nextLine = text.lineRange(for: NSRange(location: next, length: 0))
        var position = NSMaxRange(previousLine)
        var lastWasBlank = false
        while position < nextLine.location {
            let line = text.lineRange(for: NSRange(location: position, length: 0))
            let content = text.substring(with: line)
            lastWasBlank = content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if !lastWasBlank, !(content.hasPrefix(" ") || content.hasPrefix("\t")) { return false }
            position = NSMaxRange(line)
        }
        return !lastWasBlank
    }

    func checkboxRect(x: CGFloat, baseline: CGFloat, font: PlatformFont) -> CGRect {
        let size = (font.pointSize * 1.05).rounded()
        return CGRect(x: x + theme.markerAxis - size / 2, y: baseline - font.capHeight / 2 - size / 2, width: size, height: size)
    }

    /// A bullet's dot: centred on the same axis as a checkbox, at the middle of the x-height.
    func bulletRect(x: CGFloat, baseline: CGFloat, font: PlatformFont) -> CGRect {
        let size: CGFloat = 5
        return CGRect(x: x + theme.markerAxis - size / 2, y: baseline - font.xHeight / 2 - size / 2, width: size, height: size)
    }

    /// Where a list item's marker is drawn, for its line's baseline and font.
    func markerRect(_ marker: ListMarker, x: CGFloat, baseline: CGFloat, font: PlatformFont) -> CGRect {
        switch marker {
        case .bullet: return bulletRect(x: x, baseline: baseline, font: font)
        case .task: return checkboxRect(x: x, baseline: baseline, font: font)
        case .ordered(let number):
            // The number, right-aligned before the text, from its cap height to the baseline.
            let width = ("\(number)." as NSString).size(withAttributes: [.font: font]).width
            return CGRect(x: x + theme.markerWidth - 6 - width, y: baseline - font.capHeight, width: width, height: font.capHeight)
        }
    }

    /// The font of the first visible character on a line, for sizing its marker.
    func textFont(near index: Int, storage: NSTextStorage) -> PlatformFont {
        let line = (storage.string as NSString).lineRange(for: NSRange(location: index, length: 0))
        var k = index
        while k < NSMaxRange(line), storage.attribute(.pointHidden, at: k, effectiveRange: nil) != nil { k += 1 }
        let at = min(k, max(storage.length - 1, 0))
        return storage.length > 0 ? (storage.attribute(.font, at: at, effectiveRange: nil) as? PlatformFont ?? theme.body) : theme.body
    }
}
