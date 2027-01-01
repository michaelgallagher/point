#if canImport(AppKit)
import AppKit
import CoreImage
import UniformTypeIdentifiers
import MarkdownKit

/// The note editor: plain Markdown text, displayed as rich text with the markers hidden.
///
/// The text storage always holds exactly the Markdown that is on disk. Styling only
/// changes attributes, so `string` can be saved as-is without any conversion.
public final class MarkdownTextView: NSTextView, @preconcurrency NSTextStorageDelegate {
    /// The parsed structure of the current text, kept up to date on every edit.
    public private(set) var tokens: [MarkdownToken] = [] {
        didSet { blockTokens = Dictionary(tokens.filter(\.isBlock).map { ($0.range.location, $0) }, uniquingKeysWith: { first, _ in first }) }
    }
    /// The block (heading, list item and so on) starting at each place, for quick lookups.
    private(set) var blockTokens: [Int: MarkdownToken] = [:]
    /// Called after every change the user makes to the text.
    public var onTextChange: ((MarkdownTextView) -> Void)?
    /// Called when a link is clicked.
    public var onOpenLink: ((LinkTarget) -> Void)?
    /// Called when a link is ⌘-clicked, to open it in a new tab.
    public var onOpenLinkInNewTab: ((LinkTarget) -> Void)?
    /// Called when a link is ⌥⌘-clicked, to open it beside this note.
    public var onOpenLinkToSide: ((LinkTarget) -> Void)?
    /// Called when the view takes the keyboard (clicked into, or tabbed to).
    public var onFocus: (() -> Void)?

    public override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted {
            leftTableCell()
            onFocus?()
        }
        return accepted
    }
    /// Note titles to suggest while a `[[wikilink]]` is typed, best first.
    public var completeNoteTitle: ((String) -> [String])?
    /// What goes in a link for a title picked from `completeNoteTitle` (a note's name and the
    /// title as its label, `name|Title`, say). Nil: the title itself.
    public var linkTextForTitle: ((String) -> String)?
    /// People (their notes' titles) for an `@mention` being typed: picking one writes a link
    /// to their note, `[[Name]]`. Nil: `@` is just a character.
    public var completePerson: ((String) -> [String])?
    /// Tags for a `#tag` being typed, best first, without their `#`.
    public var completeTag: ((String) -> [String])?

    var styler = MarkdownStyler()

    /// Folded headings and list items, by where their lines start (see +Folding).
    var folds: Set<Int> = [] {
        didSet { if folds != oldValue, !isSettingFolds { onFoldsChange?() } }
    }
    /// Set while folds are cleared or put back for a note being loaded, which isn't a change
    /// to remember.
    var isSettingFolds = false
    /// Called when a heading or list item is folded or unfolded, by hand or by an edit
    /// reaching into it, so the app can remember the folds (see `foldMarks`).
    public var onFoldsChange: (() -> Void)?
    /// What each fold hid when last applied, to tell whether an edit reaches into it.
    var appliedFoldRanges: [Int: NSRange] = [:]
    /// The foldable line under the pointer, whose arrow shows.
    var hoveredFoldLine: Int?
    /// The table under the pointer, whose controls show (see +TableControls).
    var tableHover: TableHover?
    /// A table's row, column or column edge being dragged.
    var tableDrag: TableDrag?
    /// The row or column being dragged, lifted off the table under the pointer.
    var tableDragGhost: TableDragGhostView?
    /// The grids drawn over tables, in the order of the tables (see +TableGrid).
    var tableGrids: [TableGridView] = []
    /// The views drawing embedded images, in the order of the images (see +Images).
    var imageViews: [ImageEmbedView] = []
    /// The views drawing embedded blocks, in order, with what each embeds (see +Images).
    var blockEmbedViews: [(target: BlockEmbed, view: NSView)] = []
    /// Whether the pointer is over one of the app's views in the text, not the text.
    var isPointerOverSubview = false
    var isTableSyncQueued = false
    var isSyncingTables = false
    /// Set while the note's selection is moved to follow a table cell's.
    var isMirroringCellSelection = false
    /// Set while the cursor moves up or down, should it arrive in a table: which way it came,
    /// and where it was across.
    var tableEntry: (fromAbove: Bool, x: CGFloat)?
    /// Styles toggled at the cursor with nothing to wrap, for what's typed there next.
    var heldMarkers: HeldMarkers?

    /// The cursors (and selections) besides the main one (see +Cursors).
    var extraSelections: [NSRange] = []
    /// Set while the cursors themselves move the selection, so it doesn't count as the
    /// selection changing some other way (which goes back to one cursor).
    var isApplyingToCursors = false

    /// Where the table last typed in starts, to write it out neatly once the cursor leaves it
    /// (see +Tables).
    var editedTableStart: Int?
    /// Set while a table is written out, which isn't typing in it.
    var isRewritingTable = false
    /// Where the last edit to the text was.
    private var lastEditLocation = 0

    /// How big the text is, relative to the chosen size (⌘+ / ⌘−).
    public var textScale: CGFloat {
        get { styler.theme.scale }
        set {
            let scale = min(max(newValue, 0.6), 2.5)
            guard scale != styler.theme.scale else { return }
            styler.theme.scale = scale
            themeChanged()
        }
    }

    /// The body's size and line height, and each heading's size and style (from Settings).
    public var typography: Typography {
        get { styler.theme.typography }
        set {
            guard newValue != styler.theme.typography else { return }
            styler.theme.typography = newValue
            themeChanged()
        }
    }

    /// Reader mode's marker, a line of its own between your notes and the saved text, drawn as
    /// a rule while reading (see `isReading`).
    public var readingDivider: String?
    /// Add to Notes while reading: the selection quoted, and the whole text with it highlighted.
    public var onAddToNotes: ((_ quote: String, _ highlighted: String) -> Void)?
    var readingFlag = false

    /// The widest the text column gets; wider views centre it (from Settings).
    public var maxTextWidth: CGFloat {
        get { styler.theme.maxTextWidth }
        set {
            guard newValue != styler.theme.maxTextWidth else { return }
            styler.theme.maxTextWidth = newValue
            pointLayoutManager?.theme = styler.theme
            updateInsets()
        }
    }

    func themeChanged() {
        pointLayoutManager?.theme = styler.theme
        typingAttributes = styler.baseAttributes
        restyleAll()
    }

    /// Whether a wikilink's target is a note that exists; links to notes that don't exist yet
    /// are fainter. Set by the app, which knows the vault.
    public var wikiLinkExists: ((String) -> Bool)? {
        didSet {
            styler.wikiLinkExists = wikiLinkExists
            restyleAll()
        }
    }

    /// Where the image an embed names is, if it's in the vault; images it finds are shown above
    /// their embeds. Set by the app, which knows the vault.
    public var imageURL: ((String) -> URL?)? {
        didSet {
            styler.imageURL = imageURL
            restyleAll()
        }
    }

    /// How tall a block the app draws (`BlockEmbed`: an embed of a note alone on its line, or
    /// a `list` block) is, if it draws one; and the view that draws it. Set by the app, which
    /// knows the vault.
    public var blockEmbedHeight: ((BlockEmbed) -> CGFloat?)? {
        didSet {
            styler.blockEmbedHeight = blockEmbedHeight
            restyleAll()
        }
    }
    public var makeBlockEmbedView: ((BlockEmbed) -> NSView)?
    /// Tells a view made by `makeBlockEmbedView` that what it draws has changed: a `list`
    /// block's lines rewritten. The view stays, so what it shows changes in place.
    public var updateBlockEmbedView: ((NSView, BlockEmbed) -> Void)?
    /// Called when Insert List has put in a `list` block, with which block of the note it is.
    public var onListBlockInserted: ((Int) -> Void)?
    /// What typing `/` offers (see +SlashMenu), in order. None: `/` is just a character.
    public var slashCommands: [SlashCommand] = []
    /// A command's shortcut, to show beside it in the slash menu.
    public var slashShortcut: ((SlashCommand.ID) -> String?)?
    /// A formatting command's shortcut, by the action its menu item sends, to show beside it in
    /// the formatting menu (see +FormatMenu).
    public var formatShortcut: ((Selector) -> String?)?
    /// Does a slash command the editor can't do itself (a template, a property, a daily note),
    /// the `/` and what was typed after it gone. False: the editor does it, if it can.
    public var performSlashCommand: ((SlashCommand) -> Bool)?
    /// The popup showing, if it is: slash commands, notes, tags or people (see +Popup).
    var popup: EditorPopup?
    /// Where what the popup was for starts, when Escape closed it: it stays closed for that.
    var dismissedPopup: Int?

    /// Saves an image pasted or dropped into the note (its data, and its kind if known) and
    /// returns the name to embed it by, or nil if it couldn't be saved. Without it, images
    /// paste as the text view would.
    public var saveImage: ((Data, UTType?) -> String?)?

    /// Characters that highlight a list item when they start it (`- ! Important`, as the List
    /// Callouts plugin for Obsidian does), with their colours. Set by the app, from the vault.
    public var listHighlights: [(character: Character, color: NSColor)] = [] {
        didSet {
            styler.listHighlights = Dictionary(listHighlights.map { ($0.character, $0.color) }, uniquingKeysWith: { first, _ in first })
            restyleAll()
        }
    }

    /// Restyles the lines whose links lead somewhere now and didn't before, or the other way
    /// round. For when notes or images come, go or are renamed, which can happen while typing:
    /// restyling all of a long note each time could be felt.
    public func refreshLinks() {
        // (Raw Markdown shows every link the same.)
        guard let storage = textStorage, storage.length > 0, !styler.showsMarkdown else { return }
        let text = storage.string as NSString
        let changed = tokens.filter { token in
            guard token.range.length > 0, NSMaxRange(token.range) <= text.length, let exists = styler.linkExists(token, in: text) else { return false }
            return exists == (storage.attribute(.pointMissingLink, at: token.range.location, effectiveRange: nil) != nil)
        }
        guard !changed.isEmpty else { return }
        // Many at once (the vault just read): quicker together.
        guard changed.count <= 20 else { return restyleAll() }
        storage.beginEditing()
        for token in changed { styler.style(storage, range: token.range, tokens: tokens) }
        applyFolds()
        storage.endEditing()
    }

    /// Restyles the whole note, for example when what it embeds changes.
    public func restyleAll() {
        guard let storage = textStorage, storage.length > 0 else { return }
        storage.beginEditing()
        styler.style(storage, range: NSRange(location: 0, length: storage.length), tokens: tokens)
        applyFolds()
        storage.endEditing()
    }

    /// Shows the raw Markdown instead of formatted text, for fixing anything odd.
    public var showsMarkdown: Bool {
        get { styler.showsMarkdown }
        set {
            guard newValue != styler.showsMarkdown, let storage = textStorage else { return }
            styler.showsMarkdown = newValue
            storage.beginEditing()
            styler.style(storage, range: NSRange(location: 0, length: storage.length), tokens: tokens)
            applyFolds()
            storage.endEditing()
            setSelectionDirectly(selectedRange())
        }
    }
    /// The text view doesn't own a custom text system, so it is kept alive here.
    private var ownedStorage: NSTextStorage?

    /// The note's undo: its own, not the window's, and kept by the app while the note's out of
    /// sight (`keepUndo(in:)`).
    public private(set) var history = NoteHistory()
    public override var undoManager: UndoManager? { history }

    /// The note loaded takes up its undo from when it last showed.
    public func keepUndo(in history: NoteHistory) {
        self.history = history
        history.show(in: self)
    }

    /// Shows where an undo or redo changed the text.
    func showUndone(_ selection: NSRange) {
        heldMarkers = nil
        setSelectionDirectly(selection)
        scrollRangeToVisible(selection)
    }

    public override func breakUndoCoalescing() {
        super.breakUndoCoalescing()
        history.breakTyping()
    }

    /// Makes a change typed by hand, which carries on the undo step before it if it follows on.
    private func typing(_ change: () -> Void) {
        let was = (history.isTyping, history.isComposing)
        history.isTyping = true
        history.isComposing = hasMarkedText()
        change()
        (history.isTyping, history.isComposing) = was
    }

    public override func setMarkedText(_ string: Any, selectedRange: NSRange, replacementRange: NSRange) {
        typing { super.setMarkedText(string, selectedRange: selectedRange, replacementRange: replacementRange) }
    }
    private var isAdjustingSelection = false

    var pointLayoutManager: PointLayoutManager? { layoutManager as? PointLayoutManager }

    /// An editor inside a scroll view, ready to put in a window.
    public static func makeScrollable() -> (NSScrollView, MarkdownTextView) {
        let textView = MarkdownTextView(markdown: ())
        let scrollView = BarEdgeScrollView()
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.documentView = textView
        return (scrollView, textView)
    }

    /// Builds the TextKit 1 text system by hand so the custom layout manager can hide markers.
    convenience init(markdown: Void) {
        let storage = NSTextStorage()
        let layoutManager = PointLayoutManager()
        // Lay out only what is on screen, so long notes open instantly.
        layoutManager.allowsNonContiguousLayout = true
        storage.addLayoutManager(layoutManager)
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        layoutManager.addTextContainer(container)
        self.init(frame: NSRect(x: 0, y: 0, width: 600, height: 400), textContainer: container)
        ownedStorage = storage
        storage.delegate = self
        layoutManager.onInvalidateLayout = { [weak self] in
            self?.completeLayoutGradually()
            self?.scheduleTableSync()
        }
        configure()
    }

    private func configure() {
        isRichText = false
        importsGraphics = false
        allowsUndo = false // Its own instead: see `history`.
        history.show(in: self)
        // Markdown is plain text: substitutions would corrupt it (`---` must not become an em dash).
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticLinkDetectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isContinuousSpellCheckingEnabled = true
        usesFindBar = true
        isIncrementalSearchingEnabled = true
        drawsBackground = true
        backgroundColor = .textBackgroundColor
        typingAttributes = styler.baseAttributes
        styler.theme.rendersTables = true
        styler.theme.rendersImages = true
        isVerticallyResizable = true
        isHorizontallyResizable = false
        autoresizingMask = [.width]
        minSize = .zero
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        updateInsets()
    }

    /// Replaces the whole text, for example when opening a note. Not undoable.
    public func load(_ markdown: String) {
        guard let storage = textStorage else { return }
        isSettingFolds = true
        folds = []
        isSettingFolds = false
        appliedFoldRanges = [:]
        editedTableStart = nil
        // Undo starts afresh, leaving the last note's as it was.
        history = NoteHistory()
        history.view = self
        history.outside {
            storage.setAttributedString(NSAttributedString(string: markdown, attributes: styler.baseAttributes))
        }
        history.start(with: markdown)
        // Start at the first visible text, never inside hidden frontmatter or markers.
        setSelectionDirectly(NSRange(location: snappedLocation(0, forward: true), length: 0))
        scrollToBeginningOfDocument(nil)
        completeLayoutGradually()
        syncTableViews()
    }

    /// Which load the gradual layout belongs to, so a newer note's text stops an older run.
    private var layoutRun = 0
    /// Whether the gradual layout is still going, so the rest of the note is a guess.
    private var isCompletingLayout = false
    /// Whether a run is about to start, so asking again in the meantime doesn't start another.
    private var isLayoutQueued = false
    private var scrollObserver: NSObjectProtocol?

    /// Lays out the rest of the note, a piece at a time, after it opens, and again whenever
    /// its layout is thrown away (the column's width changing, the text restyled). Only
    /// what's on screen is laid out then (so long notes open instantly), which leaves the
    /// note's full height a guess, and a fast scroll could stop at the guessed end.
    private func completeLayoutGradually() {
        // Once per turn of the run loop, however many times the layout is thrown away in it
        // (each keystroke does, for its own line).
        guard !isLayoutQueued else { return }
        isLayoutQueued = true
        layoutRun += 1
        let run = layoutRun
        isCompletingLayout = true
        func step(from start: Int) {
            DispatchQueue.main.async { [weak self] in
                guard let self, run == self.layoutRun else { return }
                isLayoutQueued = false
                guard let layoutManager, let storage = textStorage, start < storage.length else {
                    isCompletingLayout = false
                    return
                }
                let end = min(start + 20_000, storage.length)
                layoutManager.ensureLayout(forCharacterRange: NSRange(location: start, length: end - start))
                step(from: end)
            }
        }
        step(from: 0)
    }

    /// While the rest of a note is still being laid out, scrolling lays out everything up to
    /// what's showing (and a little past it), so the note's height is right where it is
    /// scrolled to, instead of a guess that jumps when the layout catches up.
    public override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        if let scrollObserver { NotificationCenter.default.removeObserver(scrollObserver) }
        scrollObserver = nil
        guard let clip = superview as? NSClipView else { return }
        clip.postsBoundsChangedNotifications = true
        scrollObserver = NotificationCenter.default.addObserver(forName: NSView.boundsDidChangeNotification, object: clip, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.layOutThroughVisibleText() }
        }
    }

    private func layOutThroughVisibleText() {
        guard isCompletingLayout, let layoutManager, let container = textContainer, let storage = textStorage, storage.length > 0 else { return }
        let origin = textContainerOrigin
        let bottom = NSPoint(x: container.lineFragmentPadding + 1, y: visibleRect.maxY - origin.y)
        let index = layoutManager.characterIndexForPoint(bottom, in: container)
        let end = min(index + 2_000, storage.length)
        layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: end))
    }

    /// Swaps in a newer version of the text (for example, edited in Obsidian), replacing only
    /// what differs so the cursor and scroll position stay where they were. Undo carries on
    /// around it, but for what it wrote over.
    public func reload(_ markdown: String) {
        guard let storage = textStorage, markdown != string else { return }
        let old = string as NSString, new = markdown as NSString
        var prefix = 0
        while prefix < old.length, prefix < new.length, old.character(at: prefix) == new.character(at: prefix) { prefix += 1 }
        var suffix = 0
        while suffix < old.length - prefix, suffix < new.length - prefix,
              old.character(at: old.length - 1 - suffix) == new.character(at: new.length - 1 - suffix) { suffix += 1 }
        let changed = NSRange(location: prefix, length: old.length - prefix - suffix)
        let replacement = new.substring(with: NSRange(location: prefix, length: new.length - prefix - suffix))
        let delta = (replacement as NSString).length - changed.length

        func map(_ index: Int) -> Int {
            if index <= changed.location { return index }
            if index >= NSMaxRange(changed) { return index + delta }
            return changed.location + (replacement as NSString).length
        }
        let selection = selectedRange()
        history.outside { storage.replaceCharacters(in: changed, with: replacement) }
        let start = map(selection.location), end = map(NSMaxRange(selection))
        setSelectionDirectly(NSRange(location: start, length: end - start))
    }

    public override func didChangeText() {
        super.didChangeText()
        noteTableEdit(at: lastEditLocation)
        onTextChange?(self)
        updatePopup()
    }

    // MARK: Layout

    /// Keeps the text in a readable column, centred in wide windows. When the width changes
    /// (the window resized, the sidebar shown or hidden), the text rewraps: the line at the
    /// top stays at the top, instead of the note scrolling by however much the text above it
    /// grew or shrank.
    public override func setFrameSize(_ newSize: NSSize) {
        let anchor = newSize.width != frame.width && !isRestoringAnchor ? scrollAnchor : nil
        super.setFrameSize(newSize)
        updateInsets()
        scheduleTableSync()
        layoutHeader()
        layoutFooter()
        if let anchor { scroll(to: anchor) }
    }

    /// At the end of a live resize (the window dragged, or the sidebar sliding, which resizes
    /// the window), AppKit scrolls back to what it had in sight when it began, worked out from
    /// the layout then, which was partly a guess: by a line or more, or with the cursor out of
    /// sight, all the way back to it. The line at the top stays instead, or with the header in
    /// sight, the place it was scrolled to.
    public override func viewDidEndLiveResize() {
        let anchor = scrollAnchor
        let scrollView = enclosingScrollView
        let origin = scrollView?.contentView.bounds.origin
        super.viewDidEndLiveResize()
        if let anchor {
            scroll(to: anchor)
        } else if let scrollView, let origin, origin != scrollView.contentView.bounds.origin {
            scrollView.contentView.scroll(to: origin)
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }
    }

    /// A place in the note to scroll back to: the character on the first line showing below
    /// the top bars, and how far that line is scrolled up past them.
    public struct ScrollAnchor: Equatable, Sendable {
        public var index: Int
        public var offset: CGFloat
        public init(index: Int, offset: CGFloat) {
            self.index = index
            self.offset = offset
        }
    }

    private var isRestoringAnchor = false

    /// Where the note is scrolled to, or nil at the top (with the header, or some of it, in sight).
    public var scrollAnchor: ScrollAnchor? {
        guard let scrollView = enclosingScrollView, let layoutManager, let container = textContainer,
              let storage = textStorage, storage.length > 0 else { return nil }
        let origin = textContainerOrigin
        let top = scrollView.contentView.bounds.minY + scrollView.contentInsets.top - origin.y
        guard top > 0 else { return nil }
        // Everything above laid out, so the line found is the one really there.
        layoutManager.ensureLayout(forBoundingRect: NSRect(x: 0, y: 0, width: container.size.width, height: top + 1), in: container)
        let glyph = layoutManager.glyphIndex(for: NSPoint(x: container.lineFragmentPadding, y: top), in: container)
        let line = layoutManager.lineFragmentRect(forGlyphAt: glyph, effectiveRange: nil)
        return ScrollAnchor(index: layoutManager.characterIndexForGlyph(at: glyph), offset: max(0, top - line.minY))
    }

    /// Scrolls to the very top, below any bars over it.
    public func scrollToTop() {
        guard let scrollView = enclosingScrollView else { return }
        let clip = scrollView.contentView
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: -scrollView.contentInsets.top))
        scrollView.reflectScrolledClipView(clip)
    }

    /// Scrolls so `anchor`'s line is back at the top, as far past it as it was.
    public func scroll(to anchor: ScrollAnchor) {
        guard let scrollView = enclosingScrollView, let layoutManager, let storage = textStorage, storage.length > 0 else { return }
        isRestoringAnchor = true
        defer { isRestoringAnchor = false }
        let index = min(max(anchor.index, 0), storage.length - 1)
        // Everything up to it laid out, so its place (and the note's height) is real, not a guess.
        layoutManager.ensureLayout(forCharacterRange: NSRange(location: 0, length: index + 1))
        sizeToFit()
        let line = layoutManager.lineFragmentRect(forGlyphAt: layoutManager.glyphIndexForCharacter(at: index), effectiveRange: nil)
        let y = textContainerOrigin.y + line.minY + min(anchor.offset, line.height) - scrollView.contentInsets.top
        let clip = scrollView.contentView
        let bounds = clip.constrainBoundsRect(NSRect(origin: NSPoint(x: clip.bounds.minX, y: y), size: clip.bounds.size))
        guard bounds.origin != clip.bounds.origin else { return }
        clip.scroll(to: bounds.origin)
        scrollView.reflectScrolledClipView(clip)
    }

    // MARK: Fold arrows

    public override func drawBackground(in rect: NSRect) {
        super.drawBackground(in: rect)
        drawExtraSelections(in: rect)
        drawFoldArrows(in: rect)
        drawTableControls(in: rect)
    }

    public override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        drawExtraInsertionPoints(in: dirtyRect)
        drawFormatMenuCaret(in: dirtyRect)
    }

    public override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if !trackingAreas.contains(where: { $0.owner === self && $0.userInfo?["folds"] != nil }) {
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect],
                                           owner: self, userInfo: ["folds": true]))
        }
    }

    public override func mouseMoved(with event: NSEvent) {
        // Only while the pointer is over the text itself. Mouse moves come to the text view
        // wherever the pointer is (it has the keyboard), and its I-beam replaced the resize
        // pointer over a divider beside it, which then could hardly be found.
        if let hit = window?.contentView?.superview?.hitTest(event.locationInWindow), hit !== self {
            // Over a view of the app's in the text (the header, a list embedded): its own
            // pointers show (a pointing hand over a link), not the text's I-beam.
            if hit.isDescendant(of: self), !isPointerOverSubview {
                isPointerOverSubview = true
                NSCursor.arrow.set()
            }
            updateHoveredFoldLine(at: nil)
            updateTableHover(at: nil)
            if !hit.isDescendant(of: self) { isPointerOverSubview = false }
            return
        }
        isPointerOverSubview = false
        super.mouseMoved(with: event)
        keepIBeamWithOption(event)
        updateHoveredFoldLine(at: convert(event.locationInWindow, from: nil))
        updateTableHover(at: convert(event.locationInWindow, from: nil))
    }

    /// Every part redrawn reaches a little past what was asked, to whole pixels. A selection or
    /// a list highlight taken away asked for its lines to be redrawn, whose edges fall between
    /// pixels (lines are a fraction of a point tall): the pixel rows at the edges were only
    /// partly drawn again, leaving thin lines of the old colour one line apart, until something
    /// else redrew them.
    public override func setNeedsDisplay(_ rect: NSRect, avoidAdditionalLayout flag: Bool) {
        guard !rect.isEmpty else { return super.setNeedsDisplay(rect, avoidAdditionalLayout: flag) }
        super.setNeedsDisplay(NSIntegralRectWithOptions(rect.insetBy(dx: -1, dy: -2), .alignAllEdgesOutward), avoidAdditionalLayout: flag)
    }

    /// With ⌥ held, the text view shows a crosshair, for dragging out a block of columns; in
    /// Point ⌥-click adds a cursor, so the pointer stays the I-beam.
    public override func flagsChanged(with event: NSEvent) {
        super.flagsChanged(with: event)
        keepIBeamWithOption(event)
    }

    private func keepIBeamWithOption(_ event: NSEvent) {
        guard event.modifierFlags.contains(.option), NSCursor.current == NSCursor.crosshair, !isPointerOverSubview,
              let window, visibleRect.contains(convert(window.mouseLocationOutsideOfEventStream, from: nil)) else { return }
        NSCursor.iBeam.set()
    }

    public override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        updateHoveredFoldLine(at: nil)
        updateTableHover(at: nil)
    }

    // MARK: Header

    /// A view above the text that scrolls with it, such as the note's title and properties.
    /// Its owner reports its height through `headerHeight`.
    public var headerView: NSView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let headerView {
                headerClip.addSubview(headerView)
                if headerClip.superview == nil { addSubview(headerClip) }
            }
            layoutHeader()
        }
    }

    /// Holds the header and shows only `headerHeight` of it, so while the header's contents
    /// open or close, what's revealed grows or shrinks with the text moving below it.
    private let headerClip: NSView = {
        let view = FlippedView()
        view.wantsLayer = true
        view.layer?.masksToBounds = true
        return view
    }()

    /// The header's height. The text starts below it.
    public var headerHeight: CGFloat = 0 {
        didSet {
            guard headerHeight != oldValue else { return }
            layoutHeader()
            sizeToFit()
            scheduleTableSync() // The text moved, and its tables with it.
            needsDisplay = true
            updateInsertionPointStateAndRestartTimer(true)
        }
    }

    /// A height the header view keeps even while `headerHeight` is smaller, so its contents
    /// aren't squeezed while the text below animates to a new place.
    public var headerViewMinimumHeight: CGFloat = 0 {
        didSet { layoutHeader() }
    }

    /// The text's origin, moved down below the header.
    public override var textContainerOrigin: NSPoint {
        let origin = super.textContainerOrigin
        // Left by half the room kept at the right (`trailingReserve`): the inset is the same on
        // both sides, so half the reserve on each narrows the text by all of it, and this puts
        // the room at the right.
        return NSPoint(x: origin.x - trailingReserve / 2, y: origin.y + headerHeight)
    }

    /// Room below the text, past its margin, for something floating over the bottom of the
    /// note (the links button), so the last line can scroll clear of it.
    public var extraBottomSpace: CGFloat = 0 {
        didSet {
            guard extraBottomSpace != oldValue else { return }
            sizeToFit()
        }
    }

    // MARK: Footer

    /// A view below the text that scrolls with it, such as a topic's list of notes. Its owner
    /// reports its height through `footerHeight`.
    public var footerView: NSView? {
        didSet {
            guard footerView !== oldValue else { return }
            oldValue?.removeFromSuperview()
            if let footerView { addSubview(footerView) }
            layoutFooter()
        }
    }

    public var footerHeight: CGFloat = 0 {
        didSet {
            guard footerHeight != oldValue else { return }
            updateScrollPastEnd()
            sizeToFit()
            layoutFooter()
        }
    }

    /// Where the text ends, with the margin below it, as the view was last sized to fit.
    private var textHeight: CGFloat = 0

    func layoutFooter() {
        let end = headerHeight + textHeight
        if let footerView {
            let frame = NSRect(x: 0, y: end, width: max(bounds.width - trailingReserve, 1), height: max(footerHeight, 1))
            if footerView.frame != frame { footerView.frame = frame }
        }
    }

    /// Makes room for the header and footer (and any space below) when the view grows or
    /// shrinks to fit its text.
    public override func setConstrainedFrameSize(_ desiredSize: NSSize) {
        textHeight = desiredSize.height
        super.setConstrainedFrameSize(NSSize(width: desiredSize.width,
                                             height: desiredSize.height + headerHeight + footerHeight + extraBottomSpace + scrollPastEndSpace))
        layoutFooter()
    }

    /// Room past the end of the text, as in Zed: the note scrolls on until its last line is at
    /// the top of the view, so what's being read at the end needn't stay at the bottom of the
    /// window. A click in it goes to the end of the text, as a click below text does.
    private(set) var scrollPastEndSpace: CGFloat = 0

    /// Sizes the room past the end to the view's height (less the top bars, the margin and a
    /// line): from the scroll view's `tile`, as the window or its bars change size.
    func updateScrollPastEnd() {
        guard let scrollView = enclosingScrollView, scrollView.documentView === self else { return }
        let visible = scrollView.contentView.bounds.height - scrollView.contentInsets.top - scrollView.contentInsets.bottom
        let line = layoutManager?.defaultLineHeight(for: font ?? .systemFont(ofSize: NSFont.systemFontSize)) ?? 20
        let space = max(0, (visible - textContainerInset.height - extraBottomSpace - footerHeight - line).rounded())
        guard space != scrollPastEndSpace else { return }
        scrollPastEndSpace = space
        sizeToFit()
    }

    /// Selects a range and scrolls it into the middle of the view, with the system's brief
    /// highlight, as Find does: for opening a note at a link or mention in it. Without
    /// `selects`, the cursor goes just before it instead, so typing doesn't replace it.
    public func reveal(_ range: NSRange, selects: Bool = true) {
        guard NSMaxRange(range) <= (string as NSString).length else { return }
        unfold(toShow: range.location)
        setSelectedRange(selects ? range : NSRange(location: range.location, length: 0))
        layoutManager?.ensureLayout(forCharacterRange: range)
        if let layoutManager, let textContainer {
            let glyphs = layoutManager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            var rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
            rect.origin.x += textContainerOrigin.x
            rect.origin.y += textContainerOrigin.y
            let visible = enclosingScrollView?.contentView.bounds.height ?? bounds.height
            scrollToVisible(rect.insetBy(dx: 0, dy: -max(0, (visible - rect.height) / 2)))
        }
        showFindIndicator(for: range)
    }

    private func layoutHeader() {
        // Clear of the room kept at the right, so the title and properties line up with the text.
        headerClip.frame = NSRect(x: 0, y: 0, width: max(bounds.width - trailingReserve, 1), height: max(headerHeight, 1))
        // Always taller than its contents can be: a SwiftUI view in a frame shorter than itself
        // is re-centred for a moment when its contents grow, which flashes. The clip shows
        // only `headerHeight` of it.
        headerView?.frame = NSRect(x: 0, y: 0, width: max(bounds.width - trailingReserve, 1), height: max(headerHeight, headerViewMinimumHeight, 1, 2000))
    }

    /// The least room either side of the text (a narrow panel's text lines up with its title).
    public var minimumSideInset: CGFloat = 28 {
        didSet { if minimumSideInset != oldValue { updateInsets() } }
    }

    /// Room kept clear at the right of the view, for something laid over it (the Mac's margin):
    /// the text, and the header above it, are laid out in the rest, while the view (and its
    /// scroll bar) still runs to the edge.
    public var trailingReserve: CGFloat = 0 {
        didSet {
            guard trailingReserve != oldValue else { return }
            updateInsets()
            invalidateTextContainerOrigin()
            layoutHeader()
            needsDisplay = true
        }
    }

    private func updateInsets() {
        let room = frame.width - trailingReserve
        let side = max(minimumSideInset, ((room - styler.theme.maxTextWidth) / 2).rounded()) + trailingReserve / 2
        if textContainerInset.width != side {
            textContainerInset = NSSize(width: side, height: 28)
            scheduleTableSync()
        }
        // Tables are narrowed to fit the text, so they're laid out again when it changes width.
        // Not when a scroll bar comes or goes, though: a table that then grew or shrank could
        // bring it back or take it away again, and so on.
        var available = frame.width
        if let scrollView = enclosingScrollView, scrollView.scrollerStyle == .legacy {
            available = scrollView.frame.width - NSScroller.scrollerWidth(for: .regular, scrollerStyle: .legacy)
        }
        available -= trailingReserve
        let tableSide = max(28, ((available - styler.theme.maxTextWidth) / 2).rounded())
        let width = available - tableSide * 2 - (textContainer?.lineFragmentPadding ?? 0) * 2
        if width != styler.theme.textWidth {
            styler.theme.textWidth = width
            restyleTables()
        }
    }

    func restyleTables() {
        let images = imageURL == nil ? [] : tokens.filter { MarkdownStyler.imageEmbed($0, in: string as NSString) != nil }
        guard let storage = textStorage, tokens.contains(where: { $0.kind == .table }) || !images.isEmpty else { return }
        storage.beginEditing()
        for token in tokens where token.kind == .table {
            styler.style(storage, range: token.range, tokens: tokens)
        }
        // Images are narrowed to fit the text too.
        for token in images {
            styler.style(storage, range: token.range, tokens: tokens)
        }
        applyFolds()
        storage.endEditing()
    }

    // MARK: Restyling

    public func textStorage(
        _ textStorage: NSTextStorage,
        didProcessEditing editedMask: NSTextStorageEditActions,
        range editedRange: NSRange,
        changeInLength delta: Int
    ) {
        scheduleTableSync()
        guard editedMask.contains(.editedCharacters) else { return }
        if history.view === self { history.storageChanged(textStorage.string as NSString, range: editedRange, delta: delta) }
        lastEditLocation = editedRange.location
        if let start = editedTableStart, editedRange.location < start {
            editedTableStart = start + delta
        }
        let old = tokens
        tokens = MarkdownParser.parse(textStorage.string)
        // Folds move with the text; one the edit reached into opens, and everything restyles.
        if updateFolds(edited: editedRange, delta: delta, hiddenBefore: appliedFoldRanges) {
            styler.style(textStorage, range: NSRange(location: 0, length: textStorage.length), tokens: tokens)
        }
        defer { applyFolds() }

        var range = editedRange
        if structureChanged(from: old, to: tokens, editedRange: editedRange, delta: delta) {
            range = NSRange(location: 0, length: textStorage.length)
        } else {
            // Multi-line blocks the edit touched may have changed shape; restyle all of them.
            let before = NSRange(location: editedRange.location, length: max(0, editedRange.length - delta))
            for token in old where token.isMultiLineBlock && NSIntersectionRange(token.range, before).length > 0 || token.isMultiLineBlock && NSLocationInRange(before.location, token.range) {
                let shifted = NSRange(location: token.range.location, length: max(0, token.range.length + delta))
                range = NSUnionRange(range, NSIntersectionRange(shifted, NSRange(location: 0, length: textStorage.length)))
            }
        }
        styler.style(textStorage, range: range, tokens: tokens)
    }

    /// Whether code blocks or frontmatter changed, which can restyle everything after them.
    private func structureChanged(from old: [MarkdownToken], to new: [MarkdownToken], editedRange: NSRange, delta: Int) -> Bool {
        func spans(_ tokens: [MarkdownToken], shiftingAfter edit: Int?) -> [NSRange] {
            tokens.filter(\.changesFollowingText).map { token in
                guard let edit, token.range.location > edit else { return token.range }
                return NSRange(location: token.range.location + delta, length: token.range.length)
            }
        }
        let before = spans(old, shiftingAfter: editedRange.location)
        let after = spans(new, shiftingAfter: nil)
        guard before.count == after.count else { return true }
        for (a, b) in zip(before, after) where a.location != b.location {
            return true
        }
        return false
    }

    // MARK: Cursor movement around hidden markers

    /// Keeps the insertion point out of hidden markers, so every arrow press visibly moves it.
    public override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting: Bool) {
        defer {
            if !stillSelecting {
                neatenTableIfLeft()
                followSelectionIntoTable()
                updatePopup()
            }
        }
        // Never into hidden frontmatter: what's selected can be deleted.
        let start = bodyStart
        let ranges = start == 0 ? ranges : ranges.map { value -> NSValue in
            let range = value.rangeValue
            guard range.length > 0, range.location < start else { return value }
            return NSValue(range: NSRange(location: start, length: max(NSMaxRange(range) - start, 0)))
        }
        // Held styles are for typing where they were chosen; moving lets them go.
        if let held = heldMarkers, ranges.map(\.rangeValue) != [NSRange(location: held.location, length: 0)] { heldMarkers = nil }
        // Moved some other way (a click, undo, find): back to one cursor.
        if !isApplyingToCursors, hasMultipleCursors { collapseCursors() }
        guard !isAdjustingSelection, !stillSelecting, ranges.count == 1, ranges[0].rangeValue.length == 0 else {
            super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelecting)
            return
        }
        let location = ranges[0].rangeValue.location
        let forward = location >= selectedRange().location
        var snapped = snappedLocation(location, forward: forward)
        // A click puts the cursor inside a link's end only when it's on the link's text, not
        // anywhere to its right, which caught clicks meant for after it.
        if let close = wikiLinkEnding(at: snapped)?.syntax.last, let event = NSApp.currentEvent,
           [.leftMouseDown, .leftMouseUp, .leftMouseDragged].contains(event.type),
           isPastText(endingAt: close.location, event: event) {
            snapped = NSMaxRange(close)
        }
        super.setSelectedRanges([NSValue(range: NSRange(location: snapped, length: 0))], affinity: affinity, stillSelecting: false)
        showLinkBeingTyped()
    }

    /// Whether a mouse event is to the right of the character before `end`.
    private func isPastText(endingAt end: Int, event: NSEvent) -> Bool {
        guard event.window === window, end > 0, let layoutManager, let textContainer else { return false }
        let glyphs = layoutManager.glyphRange(forCharacterRange: NSRange(location: end - 1, length: 1), actualCharacterRange: nil)
        let rect = layoutManager.boundingRect(forGlyphRange: glyphs, in: textContainer)
        return convert(event.locationInWindow, from: nil).x > rect.maxX + textContainerOrigin.x
    }

    // MARK: Typing at the end of a wikilink

    /// The wikilink whose hidden `]]` starts at `location`, so that the cursor there is at the
    /// end of its text, inside it.
    func wikiLinkEnding(at location: Int) -> MarkdownToken? {
        guard !styler.showsMarkdown else { return nil }
        return tokens.first { token in
            guard case .wikiLink = token.kind, let close = token.syntax.last else { return false }
            return close.location == location && close.length == 2
        }
    }

    /// The link the cursor is inside the end of, shaded so it's clear that typing goes on
    /// with it (just after it, which looks the same, typing doesn't).
    private var shadedLink: NSRange?

    private func showLinkBeingTyped() {
        let selection = selectedRange()
        let link = selection.length == 0 ? wikiLinkEnding(at: selection.location) : nil
        let visible = link.flatMap { token -> NSRange? in
            guard let open = token.syntax.first, let close = token.syntax.last else { return nil }
            return NSRange(location: NSMaxRange(open), length: close.location - NSMaxRange(open))
        }
        guard visible != shadedLink, let layoutManager else { return }
        if let shadedLink, NSMaxRange(shadedLink) <= (string as NSString).length {
            layoutManager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: shadedLink)
        }
        if let visible {
            layoutManager.addTemporaryAttribute(.backgroundColor, value: NSColor.linkColor.withAlphaComponent(0.12), forCharacterRange: visible)
        }
        shadedLink = visible
    }

    // MARK: Protecting the properties

    /// Where the note's body starts while its frontmatter is hidden (its properties are edited
    /// in the strip above the note, not as text), else 0. Nothing above it can be selected, so
    /// Select All then Delete clears the body and leaves the properties.
    public var bodyStart: Int {
        styler.showsMarkdown ? 0 : MarkdownStyler.bodyStart(in: string as NSString, tokens: tokens)
    }

    /// The body only, while the frontmatter is hidden.
    public override func selectAll(_ sender: Any?) {
        let start = bodyStart
        guard start > 0 else { return super.selectAll(sender) }
        setSelectedRange(NSRange(location: start, length: (string as NSString).length - start))
    }

    /// Where text put in "at the cursor" as whole lines (a template's body) should go: the start
    /// of the cursor's line when only hidden markers come before the cursor on it (the cursor
    /// rests after a heading's "# "), else the cursor.
    public func insertionPointForLines(at location: Int) -> Int {
        let start = lineStart(of: location)
        return (start..<location).allSatisfy(isHidden) ? start : location
    }

    func isHidden(_ index: Int) -> Bool {
        guard let storage = textStorage, index >= 0, index < storage.length else { return false }
        return storage.attribute(.pointHidden, at: index, effectiveRange: nil) != nil
    }

    /// The hidden run containing the character at `index`, limited to its line.
    func hiddenRun(at index: Int) -> NSRange? {
        guard let storage = textStorage, isHidden(index) else { return nil }
        let line = (storage.string as NSString).lineRange(for: NSRange(location: index, length: 0))
        var run = NSRange()
        _ = storage.attribute(.pointHidden, at: index, longestEffectiveRange: &run, in: line)
        return run
    }

    /// The line holding `index`, as a range without its line break, if it is collapsed: a
    /// code fence or frontmatter line, which the cursor never stops on. (An empty list item is
    /// also all hidden, but it is a real line to type on, so it isn't collapsed.)
    func collapsedLine(containing index: Int) -> NSRange? {
        guard let storage = textStorage, index >= 0, index <= storage.length else { return nil }
        let text = string as NSString
        var start = 0, end = 0, contentsEnd = 0
        text.getLineStart(&start, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: index, length: 0))
        guard start < text.length, storage.attribute(.pointCollapsed, at: start, effectiveRange: nil) != nil else { return nil }
        return NSRange(location: start, length: contentsEnd - start)
    }

    func snappedLocation(_ location: Int, forward: Bool) -> Int {
        let text = string as NSString
        // Collapsed lines (code fences, frontmatter) are skipped entirely, however many.
        guard var line = collapsedLine(containing: location) else {
            return snappedToMarkers(location, forward: forward)
        }
        var forward = forward
        while true {
            if !forward, line.location == 0 { forward = true } // Nothing visible above: go down.
            let next = forward ? min(NSMaxRange(text.lineRange(for: line)), text.length) : line.location - 1
            guard let following = collapsedLine(containing: next), following != line else {
                return snappedToMarkers(next, forward: forward)
            }
            line = following
        }
    }

    /// Keeps the cursor out of hidden markers on an ordinary line.
    private func snappedToMarkers(_ location: Int, forward: Bool) -> Int {
        // The hidden run the location is at the start of, inside, or at the end of.
        guard let run = hiddenRun(at: location) ?? hiddenRun(at: location - 1) else { return location }

        // Markers that start a line (`- `, `# `, `> `): the cursor belongs after them. Left
        // from there goes straight to the previous line rather than to an invisible stop.
        // Inline markers after them (`==`, `**`, or only those, starting the line) have a stop
        // before them too, as they do mid-line, so there's a way to type before them.
        if run.location == lineStart(of: run.location) {
            let blockEnd = inlineMarkersStart(in: run) ?? NSMaxRange(run)
            let previous = selectedRange().location
            if blockEnd < NSMaxRange(run) {
                if location > blockEnd, location < NSMaxRange(run) { return forward ? NSMaxRange(run) : blockEnd }
                if location == NSMaxRange(run) { return location }
            }
            if !forward, previous == blockEnd, location < previous, run.location > 0 {
                return run.location - 1
            }
            return blockEnd
        }

        // The end of a wikilink's text, just before its hidden `]]`, is a stop of its own:
        // typing there goes on with the link. One more press steps out, after the `]]`.
        if location == run.location, wikiLinkEnding(at: location) != nil { return location }
        if location == NSMaxRange(run), wikiLinkEnding(at: run.location) != nil { return location }

        // Inline markers (`**`, `[[`): never stop inside them, so every press visibly moves.
        if forward, isHidden(location) { return NSMaxRange(run) }
        if !forward, isHidden(location - 1) { return run.location }
        return location
    }

    /// Where the inline markers (`==`, `**`, `[[`) start, in a hidden run starting a line,
    /// after any block markers (`- `, `# `) there; nil if it has none.
    private func inlineMarkersStart(in run: NSRange) -> Int? {
        var start: Int?
        for token in tokens where !token.isBlock {
            for marker in token.syntax where marker.length > 0 && NSLocationInRange(marker.location, run) {
                start = min(start ?? marker.location, marker.location)
            }
        }
        return start
    }

    // MARK: Deleting around hidden markers

    public override func deleteBackward(_ sender: Any?) { typing { deleteBackwardAroundMarkers(sender) } }

    private func deleteBackwardAroundMarkers(_ sender: Any?) {
        let selection = selectedRange()
        guard selection.length == 0 else {
            if deleteInTable(selection) { return }
            expandSelectionToWholeTokens()
            super.deleteBackward(sender)
            return
        }
        let location = selection.location
        guard location > 0 else { return super.deleteBackward(sender) }
        // Not into the frontmatter's last line, which would join the body to it.
        if location == bodyStart { return }
        if keepsTableShape(deletingBackwardFrom: location) { return }

        if let run = hiddenRun(at: location - 1) {
            if run.location == lineStart(of: run.location), collapsedLine(containing: run.location) == nil {
                // Backspace at the start of a heading, list item or quote removes its formatting:
                // only the line's own markers, not inline ones after them (`==`), which would
                // leave the span they open without its start.
                let blockEnd = inlineMarkersStart(in: run) ?? NSMaxRange(run)
                if blockEnd > run.location {
                    replace(NSRange(location: run.location, length: blockEnd - run.location), with: "")
                    return
                }
                // Inline markers alone: joins the line to the one before, as at any line's start.
                if run.location == 0 { return }
                setSelectionDirectly(NSRange(location: run.location, length: 0))
                return super.deleteBackward(sender)
            }
            // Otherwise delete the visible character before the markers, not a marker.
            setSelectionDirectly(NSRange(location: run.location, length: 0))
            if run.location == 0 { return }
        } else if (string as NSString).character(at: location - 1) == 10, location >= 2,
                  collapsedLine(containing: location - 2) != nil {
            // Never merge a line into a hidden code fence.
            return
        }
        super.deleteBackward(sender)
    }

    public override func deleteForward(_ sender: Any?) { typing { deleteForwardAroundMarkers(sender) } }

    private func deleteForwardAroundMarkers(_ sender: Any?) {
        let selection = selectedRange()
        guard selection.length == 0 else {
            if deleteInTable(selection) { return }
            expandSelectionToWholeTokens()
            super.deleteForward(sender)
            return
        }
        if keepsTableShape(deletingForwardFrom: selection.location) { return }
        if let run = hiddenRun(at: selection.location) {
            if collapsedLine(containing: run.location) != nil { return }
            setSelectionDirectly(NSRange(location: NSMaxRange(run), length: 0))
        }
        super.deleteForward(sender)
    }

    public override func insertText(_ string: Any, replacementRange: NSRange) {
        typing { insertTyped(string, replacementRange: replacementRange) }
    }

    private func insertTyped(_ string: Any, replacementRange: NSRange) {
        // Typed with several cursors: at each of them.
        if hasMultipleCursors, !isApplyingToCursors, replacementRange.location == NSNotFound, !hasMarkedText() {
            performAtEachCursor { self.insertText(string, replacementRange: replacementRange) }
            return
        }
        // In a table: over a selection across cells, only their text goes; and a pipe or line
        // break typed or pasted is escaped, or made a space, so it can't split a cell or the row.
        var string = string
        if replacementRange.location == NSNotFound, let text = (string as? String) ?? (string as? NSAttributedString)?.string,
           typeForStyles(text, at: selectedRange()) {
            showLinkBeingTyped()
            return
        }
        // Typed just after a table's last pipe (at the end of the note, say): on the line below
        // the table, not as a new cell.
        if replacementRange.location == NSNotFound, !hasMarkedText(), selectedRange().length == 0,
           let (token, _) = renderedTable(at: selectedRange().location), selectedRange().location == NSMaxRange(token.range) {
            moveBelowTable(token.range)
        }
        let target = replacementRange.location == NSNotFound ? selectedRange() : replacementRange
        if !hasMarkedText(), let text = (string as? String) ?? (string as? NSAttributedString)?.string,
           renderedTable(at: target.location) != nil {
            if replacementRange.location == NSNotFound, deleteInTable(target, inserting: text) { return }
            if text.contains("|") || text.contains(where: \.isNewline) { string = MarkdownTable.cellText(text) }
        }
        if replacementRange.location == NSNotFound, selectedRange().length > 0 {
            expandSelectionToWholeTokens()
        }
        // The cursor stays just after what's typed, even before a hidden marker: the first
        // letter typed in an empty `**` pair hides the pair, and the rest goes inside it too.
        isAdjustingSelection = true
        super.insertText(string, replacementRange: replacementRange)
        isAdjustingSelection = false
        showLinkBeingTyped()
    }

    /// Cut works with nothing selected, cutting the line (see `cutWholeLine`): the text view
    /// turned it off then, so ⌘X did nothing.
    public override func validateUserInterfaceItem(_ item: NSValidatedUserInterfaceItem) -> Bool {
        if item.action == #selector(cut(_:)), selectedRange().length == 0 {
            return isEditable && (string as NSString).length > 0
        }
        return super.validateUserInterfaceItem(item)
    }

    public override func cut(_ sender: Any?) {
        let selection = selectedRange()
        if renderedTable(at: selection.location) != nil, selection.length > 0 {
            copy(sender)
            if deleteInTable(selection) { return }
            expandSelectionToWholeTokens()
            return super.deleteBackward(sender)
        }
        if cutWholeLine() { return }
        expandSelectionToWholeTokens()
        super.cut(sender)
    }

    /// If a selection covers all the visible text of a formatted span, takes its hidden
    /// markers too, so deleting `bold` doesn't leave a stray `****` behind.
    func expandSelectionToWholeTokens() {
        var selection = selectedRange()
        guard selection.length > 0 else { return }
        for token in tokens where token.syntax.count >= 2 && !token.isBlock {
            let open = token.syntax[0], close = token.syntax[token.syntax.count - 1]
            let inner = NSRange(location: NSMaxRange(open), length: max(0, close.location - NSMaxRange(open)))
            if selection.location <= inner.location, NSMaxRange(selection) >= NSMaxRange(inner),
               NSIntersectionRange(selection, token.range).length > 0 || inner.length == 0 {
                selection = NSUnionRange(selection, token.range)
            }
        }
        setSelectionDirectly(selection)
    }

    // MARK: Helpers

    /// Selects a range as it is, not moved on from hidden markers, but never a cursor above the
    /// body: typed there, text went in before the opening `---`, which was then no longer
    /// frontmatter (a new note, just named, lost its title).
    func setSelectionDirectly(_ range: NSRange) {
        var range = range
        let start = bodyStart
        if range.length == 0, range.location < start { range.location = snappedLocation(start, forward: true) }
        isAdjustingSelection = true
        setSelectedRange(range)
        isAdjustingSelection = false
    }

    func lineStart(of index: Int) -> Int {
        (string as NSString).lineRange(for: NSRange(location: index, length: 0)).location
    }

    /// Replaces a range as one undoable edit, keeping the selection on the same text.
    /// For edits made outside the text, such as from a properties panel.
    public func applyEdit(replacing range: NSRange, with replacement: String) {
        let delta = (replacement as NSString).length - range.length
        func map(_ index: Int) -> Int {
            if index <= range.location { return index }
            return index >= NSMaxRange(range) ? index + delta : range.location
        }
        let selection = selectedRange()
        let start = map(selection.location), end = map(NSMaxRange(selection))
        replace(range, with: replacement, select: NSRange(location: start, length: end - start))
    }

    /// Replaces text as an undoable user edit.
    @discardableResult
    func replace(_ range: NSRange, with replacement: String, select: NSRange? = nil) -> Bool {
        guard let storage = textStorage, shouldChangeText(in: range, replacementString: replacement) else { return false }
        storage.replaceCharacters(in: range, with: replacement)
        didChangeText()
        let selected = select ?? NSRange(location: range.location + (replacement as NSString).length, length: 0)
        setSelectionDirectly(selected)
        history.selected(selectedRange())
        return true
    }
}


/// A view whose origin is at its top left, like the text view's: what it clips is cut from the bottom.
private final class FlippedView: NSView {
    override var isFlipped: Bool { true }
}

/// The editor's scroll view, and the sidebar's lists'. Where the window's top
/// bars cover its top (its top content inset), it blurs the text scrolling beneath them under a light wash of
/// the page's colour, with a one-pixel hairline at the edge, like the system's scroll edge
/// effect; both show only once the text has scrolled under the bars. The blur is a Core
/// Image filter on what's behind a view inside the scroll view, above the text. (The
/// system's own effect needs a title bar that isn't transparent, which takes the top bars'
/// clicks and drops; a blur from outside the scroll view doesn't pick up the text; and a
/// within-window material either hides the text or, faded, shows it unblurred.)
///
/// Where something floats over its foot (its bottom content inset), the system's soft style
/// instead: the same blur, fading out upwards, with no line, once there's more beneath.
/// With `softTop`, the top's the soft style too: fading out downwards, with no wash or line.
public final class BarEdgeScrollView: NSScrollView {
    /// How much the text under the bars is blurred, and how strongly the page's colour is
    /// washed over it: shared with what's drawn as the bars are (a list note's bar and
    /// headings, held at the top as it scrolls), so they match. Changed, every view drawn so
    /// takes the change at once (for tuning them by eye, in a debug build).
    public static var edgeBlurRadius: CGFloat = 10 {
        didSet { NotificationCenter.default.post(name: edgeLookChanged, object: nil) }
    }
    public static var edgeWashOpacity: CGFloat = 0.6 {
        didSet { NotificationCenter.default.post(name: edgeLookChanged, object: nil) }
    }
    public static let edgeLookChanged = Notification.Name("BarEdgeScrollView.edgeLookChanged")

    /// The blur under the bars, at `edgeBlurRadius`.
    public static func edgeBlurFilters() -> [CIFilter] {
        guard let blur = CIFilter(name: "CIGaussianBlur") else { return [] }
        blur.setValue(edgeBlurRadius, forKey: kCIInputRadiusKey)
        return [blur]
    }
    private var observesEdgeLook = false

    @objc private func edgeLookChanged() {
        edgeBlur.backgroundFilters = Self.edgeBlurFilters()
        updateEdge(animated: false)
    }
    /// The find bar closed (Escape, Done) while it had the keyboard: the keyboard goes back to
    /// this text, not wherever AppKit puts it next (in a split, the other side's note).
    private var findBarHadKeyboard = false
    public override var isFindBarVisible: Bool {
        willSet {
            guard isFindBarVisible, !newValue, let findBar = findBarView,
                  let responder = window?.firstResponder else { findBarHadKeyboard = false; return }
            // Typing in its field is the field editor, whose delegate is the field.
            let view = (responder as? NSText)?.delegate as? NSView ?? responder as? NSView
            findBarHadKeyboard = view?.isDescendant(of: findBar) == true
        }
        didSet {
            guard findBarHadKeyboard, !isFindBarVisible, let text = documentView as? NSTextView else { return }
            findBarHadKeyboard = false
            window?.makeFirstResponder(text)
            // And again once AppKit has finished closing the bar, which can move it after.
            DispatchQueue.main.async { [weak self, weak text] in
                guard let text, let window = self?.window, window.firstResponder !== text else { return }
                window.makeFirstResponder(text)
            }
        }
    }

    /// The soft style at the top as well (the two-column tree, on the sidebar's material, under
    /// the window buttons): the blur alone, fading below the inset, with no line.
    public var softTop = false {
        didSet {
            guard softTop != oldValue else { return }
            if softTop {
                let fade = CAGradientLayer()
                fade.colors = [NSColor.clear.cgColor, NSColor.black.cgColor, NSColor.black.cgColor]
                fade.locations = [0, 0.45, 1]
                fade.startPoint = CGPoint(x: 0.5, y: 0)
                fade.endPoint = CGPoint(x: 0.5, y: 1)
                edgeBlur.layer?.mask = fade
            } else {
                edgeBlur.layer?.mask = nil
            }
            tile()
        }
    }
    /// The colour washed over the blur at the foot; nil for none (on the sidebar's material).
    public var footWash: NSColor? = .textBackgroundColor {
        didSet { updateEdge(animated: false) }
    }
    /// Room under the top inset for something held there as the document scrolls (a list's
    /// heading): the blur reaches down behind it, and the line is under it.
    public var heldHeight: CGFloat = 0 {
        didSet { if heldHeight != oldValue { tileEdge() } }
    }
    /// Puts what's held in place: over the blur, and under the line at its foot, so any colour
    /// it has doesn't cover the line.
    public func hold(_ view: NSView) {
        if edgeLine.superview === self {
            addSubview(view, positioned: .below, relativeTo: edgeLine)
        } else {
            addSubview(view)
        }
    }
    /// How strong the line under what's held is, up to 1.
    public var heldLineOpacity: CGFloat = 1 {
        didSet { if heldLineOpacity != oldValue { updateEdge(animated: true) } }
    }
    /// Called as the document scrolls, and when the view is laid out.
    public var onScroll: (() -> Void)?
    /// How far above the inset the foot's blur reaches, as it fades.
    private static let footFade: CGFloat = 16
    private let edgeBlur: NSView = {
        let view = NSView()
        view.wantsLayer = true
        view.layerUsesCoreImageFilters = true
        view.layer?.masksToBounds = true // Otherwise the filter reaches the whole page.
        view.backgroundFilters = BarEdgeScrollView.edgeBlurFilters()
        view.alphaValue = 0
        return view
    }()
    private let edgeLine: NSView = {
        let line = NSView()
        line.wantsLayer = true
        line.alphaValue = 0
        return line
    }()

    private let footBlur: NSView = {
        let view = NSView()
        view.wantsLayer = true
        view.layerUsesCoreImageFilters = true
        view.layer?.masksToBounds = true
        if let blur = CIFilter(name: "CIGaussianBlur") {
            blur.setValue(8, forKey: kCIInputRadiusKey)
            view.backgroundFilters = [blur]
        }
        // Soft: whole at the foot, fading to nothing above the floating control.
        let fade = CAGradientLayer()
        fade.colors = [NSColor.black.cgColor, NSColor.black.cgColor, NSColor.clear.cgColor]
        fade.locations = [0, 0.55, 1]
        fade.startPoint = CGPoint(x: 0.5, y: 0)
        fade.endPoint = CGPoint(x: 0.5, y: 1)
        view.layer?.mask = fade
        view.alphaValue = 0
        return view
    }()

    private var isScrolledUnder = false
    private var hasMoreBeneath = false
    private var topInset: CGFloat = 0

    /// Text at the very top stays there as the inset changes, rather than ending up under
    /// the bars.
    private func keepAtTop() {
        guard contentInsets.top != topInset else { return }
        let wasAtTop = contentView.bounds.minY <= -topInset + 0.5
        topInset = contentInsets.top
        guard wasAtTop else { return }
        contentView.scroll(to: NSPoint(x: contentView.bounds.minX, y: -topInset))
        reflectScrolledClipView(contentView)
    }

    /// At the very top, it stays there as it's resized (its header growing or shrinking as it
    /// wraps, its height halved as a split goes one above the other).
    public override func setFrameSize(_ newSize: NSSize) {
        let wasAtTop = contentView.bounds.minY <= -contentInsets.top + 0.5
        super.setFrameSize(newSize)
        guard wasAtTop, documentView is MarkdownTextView, contentView.bounds.minY > -contentInsets.top + 0.5 else { return }
        contentView.scroll(to: NSPoint(x: contentView.bounds.minX, y: -contentInsets.top))
        reflectScrolledClipView(contentView)
    }

    public override func tile() {
        super.tile()
        if !observesEdgeLook {
            observesEdgeLook = true
            NotificationCenter.default.addObserver(self, selector: #selector(edgeLookChanged), name: Self.edgeLookChanged, object: nil)
        }
        (documentView as? MarkdownTextView)?.updateScrollPastEnd()
        keepAtTop()
        tileFoot()
        tileEdge()
        updateEdge(animated: false)
        onScroll?()
    }

    private func tileEdge() {
        let height = contentInsets.top + heldHeight
        guard height > 0 else {
            edgeBlur.removeFromSuperview()
            edgeLine.removeFromSuperview()
            return
        }
        if edgeBlur.superview == nil {
            addSubview(edgeBlur, positioned: .above, relativeTo: contentView)
            addSubview(edgeLine, positioned: .above, relativeTo: edgeBlur)
        }
        // Soft, the blur reaches a little below the inset as it fades.
        let blurHeight = softTop ? min(height + Self.footFade, bounds.height) : height
        edgeBlur.frame = NSRect(x: 0, y: isFlipped ? 0 : bounds.height - blurHeight, width: bounds.width, height: blurHeight)
        if softTop {
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            edgeBlur.layer?.mask?.frame = edgeBlur.bounds
            CATransaction.commit()
        }
        let top = isFlipped ? 0 : bounds.height - height
        // One device pixel, as the system draws its hairlines.
        let pixel = 1 / (window?.backingScaleFactor ?? 2)
        edgeLine.frame = NSRect(x: 0, y: isFlipped ? height - pixel : top, width: bounds.width, height: pixel)
        updateEdge(animated: true)
    }

    private func tileFoot() {
        let inset = contentInsets.bottom
        guard inset > 0 else { return footBlur.removeFromSuperview() }
        if footBlur.superview == nil { addSubview(footBlur, positioned: .above, relativeTo: contentView) }
        let height = min(inset + Self.footFade, bounds.height)
        footBlur.frame = NSRect(x: 0, y: isFlipped ? bounds.height - height : 0, width: bounds.width, height: height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        footBlur.layer?.mask?.frame = footBlur.bounds
        CATransaction.commit()
        updateFoot(animated: false)
    }

    public override func reflectScrolledClipView(_ clipView: NSClipView) {
        super.reflectScrolledClipView(clipView)
        onScroll?()
        updateEdge(animated: true)
        updateFoot(animated: true)
    }

    /// Shows the foot's blur while there's more of the document beneath the floating control.
    private func updateFoot(animated: Bool) {
        guard footBlur.superview != nil else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            footBlur.layer?.backgroundColor = footWash?.withAlphaComponent(0.45).cgColor
        }
        let documentHeight = documentView?.frame.height ?? 0
        let more = documentHeight > contentView.bounds.maxY - contentInsets.bottom + 0.5
        guard more != hasMoreBeneath || !animated else { return }
        hasMoreBeneath = more
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                footBlur.animator().alphaValue = more ? 1 : 0
            }
        } else {
            footBlur.alphaValue = more ? 1 : 0
        }
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateEdge(animated: false)
        updateFoot(animated: false)
    }

    /// Shows the blur and the line once the text has scrolled under the bars (the clip view's
    /// origin is past where the inset starts it), and hides them at the top.
    private func updateEdge(animated: Bool) {
        guard edgeBlur.superview != nil else { return }
        effectiveAppearance.performAsCurrentDrawingAppearance {
            // The page's colour over the blur, so the bar's controls stay readable.
            edgeBlur.layer?.backgroundColor = softTop || (heldHeight > 0 && footWash == nil) ? nil : NSColor.textBackgroundColor.withAlphaComponent(Self.edgeWashOpacity).cgColor
            edgeLine.layer?.backgroundColor = softTop ? nil : NSColor.separatorColor.cgColor
            if heldHeight > 0, heldLineOpacity < 1, let line = edgeLine.layer?.backgroundColor {
                edgeLine.layer?.backgroundColor = line.copy(alpha: line.alpha * heldLineOpacity)
            }
        }
        let scrolled = contentView.bounds.minY > -contentInsets.top + 0.5
        guard scrolled != isScrolledUnder || !animated else { return }
        isScrolledUnder = scrolled
        let blur: CGFloat = scrolled ? 1 : 0, line: CGFloat = scrolled ? 1 : 0
        if animated {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.15
                edgeBlur.animator().alphaValue = blur
                edgeLine.animator().alphaValue = line
            }
        } else {
            edgeBlur.alphaValue = blur
            edgeLine.alphaValue = line
        }
    }
}
#endif
