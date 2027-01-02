import AppKit
import EditorKit
import IndexKit
import VaultKit

extension Notification.Name {
    /// Posted by the vault model with the changed file URLs in `userInfo["urls"]`.
    static let pointFilesChanged = Notification.Name("PointFilesChanged")
    /// Asks every open note to save its edits now.
    static let pointSaveNow = Notification.Name("PointSaveNow")
    /// Asks the open note to insert `userInfo["text"]` at its cursor.
    static let pointInsertText = Notification.Name("PointInsertText")
    /// Asks note `userInfo["noteID"]` to apply the filled-in template `userInfo["text"]`
    /// (see `Templates.merge`).
    static let pointApplyTemplate = Notification.Name("PointApplyTemplate")
    /// Asks note `userInfo["note"]` to show the place waiting for it (see `EditorSession.reveal`).
    static let pointRevealRange = Notification.Name("PointRevealRange")
}

/// One open note: loading it, saving edits, and keeping it in step with changes made
/// elsewhere (Obsidian, iCloud) without ever silently losing anyone's text.
@MainActor
final class EditorSession: NSObject, ObservableObject {
    enum Conflict {
        /// The file changed on disk while there were unsaved edits here.
        case changedElsewhere(theirs: String)
        /// iCloud kept another device's version alongside this one.
        case iCloud(NSFileVersion)
    }

    @Published private(set) var conflict: Conflict?
    @Published private(set) var message: String?
    /// Why the last save failed, until one works. The edits are kept as a draft meanwhile.
    @Published private(set) var saveProblem: String?
    /// Whether it failed because the file's gone (deleted in another app, say), so it can be
    /// made again, if asked: it never is unasked.
    @Published private(set) var fileIsMissing = false
    /// Edits from an earlier time this note was open that couldn't be saved, to restore.
    @Published private(set) var recoveredDraft: NoteDrafts.Draft?
    @Published private(set) var isLoaded = false
    /// The note's properties, kept up to date as it changes.
    @Published private(set) var frontmatter: Frontmatter?

    /// The note it edits: another, at a new place, once it's renamed.
    @Published private(set) var note: Note
    private var initialText = ""
    /// Whether the note has no text at all (a new note), for offering templates.
    @Published private(set) var isEmpty = false
    private weak var textView: MarkdownTextView?

    /// The note's word count, while it's shown (View › Show Word Count): the text's words,
    /// not the properties', and the selection's when there is one.
    @Published private(set) var wordTally: WordCount.Tally?
    /// Whether to keep `wordTally` up to date. Off, nothing is counted.
    var countsWords = false {
        didSet {
            guard countsWords != oldValue else { return }
            if countsWords { recountWords(after: 0) } else { pendingCount?.cancel(); wordTally = nil }
        }
    }
    private var pendingCount: Task<Void, Never>?
    nonisolated(unsafe) private var selectionObserver: NSObjectProtocol?

    // MARK: Lists written in the note

    /// How many rows each `list` block shows, by which block of the note it is, if not the
    /// first 10 (`ListBlockEmbed.folded`): unfolded, while the note is open. Not written in
    /// the file.
    @Published private(set) var listBlockRows: [Int: Int] = [:]

    func rows(ofListBlock index: Int) -> Int { listBlockRows[index] ?? ListBlockEmbed.folded }

    /// How many notes each `list` block last found: its room while a change to it is looked up.
    private var listBlockCounts: [Int: Int] = [:]
    func lastCount(ofListBlock index: Int) -> Int? { listBlockCounts[index] }
    func setLastCount(_ count: Int, ofListBlock index: Int) { listBlockCounts[index] = count }

    /// How much taller each list in the note is than a row a line, as its text wraps, by what its
    /// widths are kept by; at the width, and by the one of the same list, that said so.
    private var wrapped: [String: (extra: CGFloat, width: CGFloat, drawing: UUID?)] = [:]
    /// What each list last was in any note's session, so a note opened again makes the right
    /// room at once.
    private static var lastWrapped: [String: CGFloat] = [:]
    private var willFitLists = false

    func wrappedExtra(ofList id: String) -> CGFloat { wrapped[id]?.extra ?? Self.lastWrapped[id] ?? 0 }

    /// A list drawn in the note says how much taller its rows are than a line each: its room in
    /// the text changes to fit. The same list embedded twice has one room, the narrowest's
    /// (`drawing` tells them apart), or the two would change it in turn for ever.
    func setWrappedExtra(_ extra: CGFloat, width: CGFloat, ofList id: String, drawing: UUID? = nil) {
        if let known = wrapped[id], known.drawing != drawing, width > known.width + 0.5 { return }
        let before = wrappedExtra(ofList: id)
        wrapped[id] = (extra, width, drawing)
        Self.lastWrapped[id] = extra
        guard !isReleased, abs(extra - before) > 0.5 else { return }
        objectWillChange.send()
        // Once for all the lists that change together.
        guard !willFitLists else { return }
        willFitLists = true
        DispatchQueue.main.async { [weak self] in
            self?.willFitLists = false
            self?.textView?.restyleAll()
        }
    }

    /// Shows `rows` of a `list` block, its room in the text changing to fit.
    func showRows(_ rows: Int, ofListBlock index: Int) {
        listBlockRows[index] = rows == ListBlockEmbed.folded ? nil : rows
        textView?.restyleAll()
    }

    /// Writes a changed list into the note's `index`th `list` block, as one undoable edit:
    /// only the keys that changed, as the block spells them (see `ListDefinition.blockBody`).
    func writeListBlock(_ changed: ListDefinition, at index: Int) {
        guard !isReleased, let textView, let range = textView.listBlockBody(at: index) else { return }
        let body = (textView.string as NSString).substring(with: range)
        guard let current = ListDefinition(block: body), changed != current else { return }
        textView.replaceListBlockBody(at: index, with: changed.blockBody(over: body), actionName: "Change List")
    }

    /// Puts `text` in place of the note's `index`th `list` block, its fences too, as one
    /// undoable edit: the list made into a table.
    func replaceListBlock(at index: Int, with text: String) {
        guard !isReleased, let textView else { return }
        textView.replaceListBlock(at: index, with: text, actionName: "Convert to Table")
    }

    /// Takes the note's `index`th `list` block out of it, as one undoable edit. The blocks after
    /// it stay unfolded as they were.
    func removeListBlock(at index: Int) {
        guard !isReleased, let textView else { return }
        let rows = listBlockRows, counts = listBlockCounts
        func movedUp(_ kept: [Int: Int]) -> [Int: Int] {
            Dictionary(uniqueKeysWithValues: kept.compactMap { $0.key == index ? nil : ($0.key > index ? $0.key - 1 : $0.key, $0.value) })
        }
        // (Before the edit: it styles the note, which asks for each block's room.)
        (listBlockRows, listBlockCounts) = (movedUp(rows), movedUp(counts))
        if !textView.removeListBlock(at: index) { (listBlockRows, listBlockCounts) = (rows, counts) }
    }

    /// Takes the embedded list `view` draws out of the note, as one undoable edit: its embed, not
    /// the list's own note.
    func removeEmbeddedList(drawnBy view: NSView) {
        guard !isReleased else { return }
        textView?.removeBlockEmbed(drawnBy: view)
    }

    #if DEBUG
    /// For `-PointEditListBlock` (see `DebugSnapshots`).
    func debugEditListBlock(_ step: String) {
        guard let textView else { return }
        if step == "insert" {
            textView.setSelectedRange(NSRange(location: (textView.string as NSString).length, length: 0))
            textView.insertListBlock(nil)
            return
        }
        guard let range = textView.listBlockBody(at: 0),
              var list = ListDefinition(block: (textView.string as NSString).substring(with: range)) else { return }
        if !list.conditions.isEmpty { list.conditions.removeFirst() }
        list.sort = [NoteQuery.Sort(.field(.title))]
        if list.columns.count > 1 { list.columns.swapAt(0, 1) }
        writeListBlock(list, at: 0)
        if step == "undo" { textView.undoManager?.undo() }
    }
    #endif

    deinit { selectionObserver.map(NotificationCenter.default.removeObserver) }
    /// The file's contents as last read or written, to tell our edits from other people's.
    private var onDisk: String?
    private var pendingSave: Task<Void, Never>?
    /// Set once the file has been renamed or deleted under this session: no more writes.
    private var isReleased = false
    /// Where edits that can't be saved are kept.
    private let drafts: NoteDrafts?
    /// What's folded in each note, so this one opens folded as it was left.
    private let folds: FoldMemory?
    /// Where the note's kept as it was before changes here.
    private let versions: VersionKeeper?
    /// The note's undo in this pane, from when it last showed.
    private let history: NoteHistory?
    /// When the note last changed here, since it opened.
    private var lastChange: Date?

    /// The open sessions, so the vault can have a note's edits saved before it moves the note,
    /// and stop them writing to it after.
    static let live = NSHashTable<EditorSession>.weakObjects()
    #if DEBUG
    var debugText: String? { textView?.string }
    var debugTextView: MarkdownTextView? { textView }
    #endif

    /// What a note with no file yet starts with (a topic's page): its file is made on the first
    /// save of anything more, and `onWritten` told.
    private var starter: String?
    private let onWritten: ((Note) -> Void)?

    init(note: Note, drafts: NoteDrafts? = nil, folds: FoldMemory? = nil, versions: VersionKeeper? = nil, history: NoteHistory? = nil, starter: String? = nil, onWritten: ((Note) -> Void)? = nil) {
        self.note = note
        self.starter = starter
        self.onWritten = onWritten
        self.drafts = drafts
        self.folds = folds
        self.versions = versions
        self.history = history
        super.init()
        Self.live.add(self)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(appWillResignActive), name: NSApplication.willResignActiveNotification, object: nil)
        center.addObserver(self, selector: #selector(filesChanged(_:)), name: .pointFilesChanged, object: nil)
        center.addObserver(self, selector: #selector(appWillResignActive), name: .pointSaveNow, object: nil)
        center.addObserver(self, selector: #selector(insertText(_:)), name: .pointInsertText, object: nil)
        center.addObserver(self, selector: #selector(applyTemplate(_:)), name: .pointApplyTemplate, object: nil)
        center.addObserver(self, selector: #selector(revealFromNotification(_:)), name: .pointRevealRange, object: nil)
        center.addObserver(self, selector: #selector(setPropertyFromNotification(_:)), name: .pointSetProperty, object: nil)
        center.addObserver(self, selector: #selector(writeListFromNotification(_:)), name: .pointWriteList, object: nil)
        center.addObserver(self, selector: #selector(addTagFromNotification(_:)), name: .pointAddTag, object: nil)
        center.addObserver(self, selector: #selector(editorCommand(_:)), name: .pointEditorCommand, object: nil)
    }

    // MARK: Loading

    func load() async {
        let place = note.url
        do {
            let text = try await read()
            initialText = text
            onDisk = text
            message = nil
            isLoaded = true
            textView?.load(text)
            takeUpUndo()
            restoreFolds()
            WebImageNotes.shared.note(note.id, in: text)
            applyPendingReveal()
            frontmatter = Frontmatter.parse(text)
            checkICloudConflicts()
            offerDraft(over: text)
        } catch where place != note.url {
            await load() // Renamed as it was being read: it's at its new name.
        } catch NoteReader.ReadError.notDownloaded {
            message = "Downloading from iCloud…" // The watcher reports the file when it arrives.
        } catch {
            message = error.localizedDescription
        }
    }

    /// The note shown again carries on with its undo.
    private func takeUpUndo() {
        guard isLoaded, let textView, let history else { return }
        textView.keepUndo(in: history)
        history.onLoss = { [weak self] text in
            guard let self else { return }
            versions?.keep(text, for: note.id)
        }
    }

    private func read() async throws -> String {
        if let starter { return starter }
        let note = note
        return try await Task.detached { try NoteReader.read(note) }.value
    }

    /// Shows the note in a text view, which takes the keyboard unless the note was picked
    /// in the list (which keeps it, so the arrow keys go on moving through notes).
    func attach(_ textView: MarkdownTextView, takesFocus: Bool = true) {
        self.textView = textView
        textView.load(initialText)
        takeUpUndo()
        restoreFolds()
        textView.onFoldsChange = { [weak self] in self?.keepFolds() }
        if isLoaded { applyPendingReveal() }
        isEmpty = initialText.isEmpty
        textView.onTextChange = { [weak self] _ in self?.textDidChange() }
        selectionObserver.map(NotificationCenter.default.removeObserver)
        selectionObserver = NotificationCenter.default.addObserver(forName: NSTextView.didChangeSelectionNotification,
                                                                   object: textView, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if self?.countsWords == true { self?.recountWords(after: 0.1) } }
        }
        if countsWords { recountWords(after: 0) }
        if takesFocus {
            DispatchQueue.main.async { textView.window?.makeFirstResponder(textView) }
        }
    }

    /// The note's text view, for reader mode's notes panel, which splices into it.
    var readerTextView: MarkdownTextView? { textView }
    /// Whether it's on screen. One left for another note can be kept for a while, and still hears
    /// commands meant for the note, which may be open again in a new one: it must do none of them.
    var isShowing: Bool { textView?.window != nil }
    /// Whether it does the note's commands: it's on screen, and its file is still there.
    private var takesCommands: Bool { isShowing && !isReleased }
    /// The note's text as it is now.
    var readerText: String? { textView?.string ?? (isLoaded ? initialText : nil) }

    /// Gives the text the keyboard (Return in the title, say).
    func focusText() {
        guard let textView else { return }
        textView.window?.makeFirstResponder(textView)
    }

    // MARK: Showing a place in the note

    /// A place to show: known, or found in the note's text once it's there (a search's match).
    enum Place {
        case range(NSRange)
        case match(SearchPlace)
    }

    /// Places to show in notes about to open, by note: taken as each one's text view arrives.
    private static var pendingReveals: [Note.ID: Place] = [:]

    /// Whether a place is waiting to be shown in note `id` as it opens.
    static func hasPendingReveal(in id: Note.ID) -> Bool { pendingReveals[id] != nil }

    /// Opens at `range` in note `id`: at once if it's open, or as soon as it opens.
    static func reveal(_ range: NSRange, in id: Note.ID) { reveal(.range(range), in: id) }

    static func reveal(_ place: Place, in id: Note.ID) {
        pendingReveals[id] = place
        NotificationCenter.default.post(name: .pointRevealRange, object: nil, userInfo: ["note": id])
    }

    /// The property holding a place just shown (a link in the frontmatter), highlighted for
    /// a moment, as the properties stand in for the frontmatter's text.
    @Published private(set) var revealedProperty: String?

    /// Whether this note's properties are unfolded into the card, for now, where its type's
    /// start folded.
    @Published var unfoldsProperties = false
    /// The row the card is to go to: a property, by its name or ID, or `addsProperty` for the last.
    @Published var askedProperty: String?
    /// The choice property whose choices are being edited, while that sheet shows.
    @Published var editingChoices: String?
    static let addsProperty = "+"

    /// Whether the properties are being opened or folded now, by hand: only then does their box
    /// grow or shrink, with the text below in step. (Not as notes are switched.)
    private(set) var isFoldingProperties = false
    private var foldings = 0
    static let foldingTime = 0.2

    /// Makes a change that opens the properties or folds them, animated unless motion's reduced.
    func foldingProperties(_ change: () -> Void) {
        if !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            isFoldingProperties = true
            foldings += 1
            let folding = foldings
            DispatchQueue.main.asyncAfter(deadline: .now() + Self.foldingTime + 0.1) { [weak self] in
                if self?.foldings == folding { self?.isFoldingProperties = false }
            }
        }
        change()
    }

    /// Unfolds the properties, at one of them.
    func unfoldProperties(at place: String?) {
        askedProperty = place
        guard !unfoldsProperties else { return }
        foldingProperties { unfoldsProperties = true }
    }

    /// Scrolls to the note's title. (Its text runs under the window's bar, so the top is above zero.)
    private func showTop() {
        guard let scrollView = textView?.enclosingScrollView else { return }
        scrollView.contentView.scroll(to: NSPoint(x: 0, y: -scrollView.contentInsets.top))
        scrollView.reflectScrolledClipView(scrollView.contentView)
    }

    /// The same from anywhere in the note (a command), with its top in sight.
    func addProperty() {
        showTop()
        unfoldProperties(at: Self.addsProperty)
    }

    /// Once the note's text is in its view (loading puts the cursor back at the top).
    private func applyPendingReveal() {
        guard textView != nil, let place = Self.pendingReveals.removeValue(forKey: note.id) else { return }
        show(place)
    }

    @objc private func revealFromNotification(_ notification: Notification) {
        guard notification.userInfo?["note"] as? Note.ID == note.id, isLoaded, isShowing,
              let place = Self.pendingReveals.removeValue(forKey: note.id) else { return }
        show(place)
    }

    private func show(_ place: Place) {
        switch place {
        case .range(let range): show(range)
        case .match(let match):
            guard let textView, let range = match.range(in: textView.string, from: textView.bodyStart) else { return }
            show(range, selects: false)
        }
    }

    /// Shows and highlights a place, once the note is on screen and still: it's hidden until
    /// its header has its height, which then moves the text, and a highlight on a hidden view,
    /// or one that scrolls, doesn't show. A place in hidden frontmatter highlights its property.
    private func show(_ range: NSRange, selects: Bool = true, tries: Int = 30) {
        guard let textView else { return }
        guard textView.window != nil, textView.alphaValue == 1 || tries == 0 else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.show(range, selects: selects, tries: tries - 1) }
            return
        }
        if range.location < textView.bodyStart {
            let key = Frontmatter.parse(textView.string)?.properties.first { NSLocationInRange(range.location, $0.range) }?.key
            showTop()
            revealedProperty = key
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                if self?.revealedProperty == key { self?.revealedProperty = nil }
            }
            return
        }
        // After the header's own animation (the properties opening or closing).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { textView.reveal(range, selects: selects) }
    }

    // MARK: Saving

    /// Seconds after the last keystroke before saving. Debug builds accept
    /// `-PointSaveDelay <seconds>`, to test what happens to unsaved edits.
    private static let saveDelay: Double = {
        #if DEBUG
        let value = UserDefaults.standard.double(forKey: "PointSaveDelay")
        if value > 0 { return value }
        #endif
        return 1
    }()

    private func textDidChange() {
        keepAsItWas()
        refreshFrontmatter()
        stampUpdated()
        if countsWords { recountWords(after: 0.3) }
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(Self.saveDelay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            // A folded line's text may have changed, which is how it's found again.
            self?.keepFolds()
            self?.save()
        }
    }

    /// The first change since the note opened, or after a while without any (it may be open for
    /// days), keeps the note as it was, to put back when undo can't.
    private func keepAsItWas() {
        let now = Date()
        defer { lastChange = now }
        guard lastChange.map({ now.timeIntervalSince($0) > 30 * 60 }) ?? true, starter == nil, let onDisk else { return }
        versions?.keep(onDisk, for: note.id)
    }

    /// Puts an earlier version back, as an edit, which undo takes back too; the note as it is
    /// now is kept as a version itself.
    func restore(_ version: NoteVersions.Version) {
        guard !isReleased, let textView, textView.string != version.text else { return }
        versions?.keep(textView.string, for: note.id)
        textView.readerSetText(version.text)
        save()
    }

    /// Brings the note's `updated` date up to now, if it has one, as its text is first edited.
    /// Written with the edit that caused it, so one undo takes back both.
    private func stampUpdated() {
        guard !isStamping, let textView, let onDisk, UpdatedStamp.isStale(frontmatter), !textView.hasMarkedText(),
              let undo = textView.undoManager, !undo.isUndoing, !undo.isRedoing,
              let edit = UpdatedStamp.edit(textView.string, saved: onDisk) else { return }
        // The editor may be about to set the cursor from where the text was: a date of another
        // length (an empty one filled in) waits until it has.
        guard (edit.1 as NSString).length == edit.0.length else {
            DispatchQueue.main.async { [weak self] in
                guard let self, let textView = self.textView, let onDisk = self.onDisk, !self.isReleased, !textView.hasMarkedText(),
                      let edit = UpdatedStamp.edit(textView.string, saved: onDisk) else { return }
                self.isStamping = true
                textView.history.joiningLastStep { textView.applyEdit(replacing: edit.0, with: edit.1) }
                self.isStamping = false
            }
            return
        }
        isStamping = true
        textView.applyEdit(replacing: edit.0, with: edit.1)
        isStamping = false
    }
    private var isStamping = false

    /// Folds the note as it was left (see `FoldMemory`).
    private func restoreFolds() {
        guard let textView, let marks = folds?.marks(for: note.id), !marks.isEmpty else { return }
        textView.restoreFolds(marks)
    }

    /// Remembers what's folded now.
    private func keepFolds() {
        guard let textView, let folds else { return }
        folds.keep(textView.foldMarks, for: note.id)
    }

    @objc private func appWillResignActive() { save() }

    /// Counts the words a moment after typing or selecting stops, so a long note doesn't
    /// slow typing down.
    private func recountWords(after delay: TimeInterval) {
        pendingCount?.cancel()
        pendingCount = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            guard !Task.isCancelled, let self, self.countsWords, let textView = self.textView else { return }
            // Counted away from the main thread, on a copy: a very long note takes a while.
            let text = textView.string
            let start = self.frontmatter.map { NSMaxRange($0.range) } ?? 0
            let selection = textView.selectedRange()
            let tally = await Task.detached(priority: .utility) { () -> WordCount.Tally in
                let text = text as NSString
                let body = NSRange(location: min(start, text.length), length: max(text.length - start, 0))
                let selected = selection.length > 0 ? WordCount.count(text, in: NSIntersectionRange(selection, body)) : nil
                return WordCount.Tally(total: WordCount.count(text, in: body), selected: selected)
            }.value
            guard !Task.isCancelled, self.countsWords else { return }
            if tally != self.wordTally { self.wordTally = tally }
        }
    }

    /// Saves unsaved edits, and says whether they're safely stored (or there were none). While
    /// a conflict is waiting for a decision, saves only when `leaving`, and then to a conflict
    /// copy, so the edits survive either way. A save that fails keeps the edits as a draft,
    /// outside the vault, and says so above the note until a save works.
    @discardableResult
    func save(leaving: Bool = false) -> Bool {
        pendingSave?.cancel()
        pendingSave = nil
        guard !isReleased, let textView, let onDisk else { return true }
        let text = textView.string
        guard text != onDisk else { return true }
        if conflict != nil, !leaving { return false }
        do {
            if starter != nil {
                try FileManager.default.createDirectory(at: note.url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try NoteWriter.recreate(text, at: note.url)
                starter = nil
                self.onDisk = text
                saveProblem = nil
                drafts?.remove(for: note.id)
                onWritten?(note)
                return true
            }
            switch try NoteWriter.write(text, to: note.url, expecting: onDisk, ifChanged: leaving ? .saveCopy : .report) {
            case .saved, .savedAsConflictCopy:
                self.onDisk = text
                WebImageNotes.shared.note(note.id, in: text)
                if saveProblem != nil { saveProblem = nil }
                fileIsMissing = false
                drafts?.remove(for: note.id)
                return true
            case .changedOnDisk(let theirs):
                conflict = .changedElsewhere(theirs: theirs)
                return false
            }
        } catch {
            PointLog.problem("couldn't save \(note.id): \(error.localizedDescription)")
            let kept = (try? drafts?.keep(text, for: note.id)) != nil
            fileIsMissing = (error as? NoteWriter.WriteError) == .missing
            saveProblem = (fileIsMissing ? "This note’s file was deleted or moved outside Point, so your changes weren’t saved."
                           : "Point couldn't save this note (\(error.localizedDescription)).")
                + (kept ? " They’re kept." : " Copy them somewhere safe.")
            return false
        }
    }

    /// Saves the edits in every editor of the file at `url`, before it's moved or deleted.
    /// False if any couldn't be saved (each says so, and keeps its edits as a draft).
    static func save(_ url: URL) -> Bool {
        sessions(of: url).reduce(true) { $1.save(leaving: true) && $0 }
    }

    /// Stops every editor of the file at `url` writing to it, once it's been moved or deleted
    /// (after `save(_:)`: nothing can be typed in between).
    static func release(_ url: URL) {
        sessions(of: url).forEach { $0.isReleased = true }
    }

    /// The file at `url` was renamed in Point (after `save(_:)`), and is now `new`: its editors
    /// carry on with it there, as they are, rather than new ones being made. What the rename
    /// itself wrote (its `title:`, the names of its images) is taken in around the cursor.
    /// All of it is done at once: nothing can be typed in between.
    static func renamed(_ url: URL, to new: Note) {
        for session in sessions(of: url) where !session.isReleased {
            let old = session.note.id
            session.note = new
            session.drafts?.move(from: old, to: new.id)
            session.takeRenamed()
        }
    }

    /// The notes as just read from the vault: an open one whose `title:` was changed in its
    /// properties goes by its new title.
    static func retitled(_ notes: [Note]) {
        let open = live.allObjects.filter { !$0.isReleased }
        guard !open.isEmpty else { return }
        let ids = Set(open.map(\.note.id))
        for note in notes where ids.contains(note.id) {
            for session in open where session.note.id == note.id && session.note.title != note.title {
                session.note = session.note.titled(note.title)
            }
        }
    }

    private func takeRenamed() {
        // (Not loaded yet: `load()` reads it at its new name.)
        guard isLoaded, let text = try? NoteReader.read(note) else { return }
        // Edits that clashed with the file's are in a conflict copy by now, as when leaving a note.
        conflict = nil
        WebImageNotes.shared.note(note.id, in: text)
        guard text != onDisk else { return }
        initialText = text
        onDisk = text
        textView?.reload(text)
        frontmatter = Frontmatter.parse(text)
        refreshFrontmatter()
    }

    /// The file at `url` was renamed or moved outside Point (on the iPhone, say), and is now
    /// `new`: its editors carry on with it there. Unsaved edits are saved to it at once, or,
    /// if the note's text changed too, kept in a conflict copy beside it, as when leaving a
    /// note; a draft kept from a save that failed meanwhile goes with it.
    static func follow(_ url: URL, to new: Note) {
        for session in sessions(of: url) where !session.isReleased {
            let old = session.note.id
            session.note = new
            session.drafts?.move(from: old, to: new.id)
            if session.fileIsMissing {
                session.fileIsMissing = false
                session.saveProblem = nil
            }
            session.save(leaving: true)
        }
    }

    /// The files open in an editor, by resolved path: each asks what to do with iCloud's
    /// conflict versions of its note itself.
    static func openPaths() -> Set<String> {
        Set(live.allObjects.filter { !$0.isReleased }.map { $0.note.url.resolvingSymlinksInPath().path })
    }

    /// The list a note is, as open in an editor (with edits not yet saved); nil if it isn't
    /// open, or isn't a list.
    static func list(of note: Note) -> ListDefinition? {
        sessions(of: note.url).lazy.compactMap { ListDefinition(frontmatter: $0.frontmatter) }.first
    }

    private static func sessions(of url: URL) -> [EditorSession] {
        let path = url.resolvingSymlinksInPath().path
        return live.allObjects.filter { $0.note.url.resolvingSymlinksInPath().path == path }
    }

    // MARK: Edits that couldn't be saved

    /// A draft kept from an earlier save that failed: offered if it differs from the note,
    /// forgotten if the note already holds it.
    private func offerDraft(over text: String) {
        guard let draft = drafts?.draft(for: note.id) else { return }
        if draft.text == text {
            drafts?.remove(for: note.id)
        } else {
            recoveredDraft = draft
        }
    }

    /// Puts the unsaved edits back in the note, and saves them.
    func restoreDraft() {
        guard let draft = recoveredDraft, let textView else { return }
        recoveredDraft = nil
        versions?.keep(textView.string, for: note.id)
        textView.readerSetText(draft.text)
        save()
    }

    func discardDraft() {
        recoveredDraft = nil
        drafts?.remove(for: note.id)
    }

    /// Tries a failed save again.
    func retrySave() { save() }

    /// Writes the note back where it was, after its file went: only when asked.
    func recreateFile() {
        guard let textView else { return }
        let text = textView.string
        do {
            try NoteWriter.recreate(text, at: note.url)
            onDisk = text
            saveProblem = nil
            fileIsMissing = false
            drafts?.remove(for: note.id)
        } catch {
            saveProblem = "Point couldn't write the note again (\(error.localizedDescription)). Your changes are kept."
        }
    }

    // MARK: Changes made elsewhere

    @objc private func filesChanged(_ notification: Notification) {
        guard let urls = notification.userInfo?["urls"] as? [URL] else { return }
        // `all`: changes may have gone unreported, so every open note checks its file.
        if notification.userInfo?["all"] as? Bool != true {
            let path = note.url.resolvingSymlinksInPath().path
            guard urls.contains(where: { $0.resolvingSymlinksInPath().path == path }) else { return }
        }
        Task { await diskChanged() }
    }

    func diskChanged() async {
        guard isLoaded else { return await load() }
        guard let theirs = try? await read() else { return } // Deleted or unreadable: keep what we have.
        checkICloudConflicts()
        guard theirs != onDisk, let textView else { return }
        if textView.string == onDisk || textView.string == theirs {
            // No unsaved edits here: just take the new version.
            textView.reload(theirs)
            onDisk = theirs
            refreshFrontmatter()
        } else {
            pendingSave?.cancel()
            conflict = .changedElsewhere(theirs: theirs)
        }
    }

    func keepMine() {
        guard case .changedElsewhere(let theirs) = conflict else { return }
        onDisk = theirs
        conflict = nil
        save()
    }

    func useTheirs() {
        guard case .changedElsewhere(let theirs) = conflict else { return }
        if let textView { versions?.keep(textView.string, for: note.id) }
        textView?.reload(theirs)
        onDisk = theirs
        conflict = nil
        refreshFrontmatter()
    }

    @objc private func insertText(_ notification: Notification) {
        guard takesCommands, let text = notification.userInfo?["text"] as? String, let textView,
              notification.userInfo?["noteID"] as? String == note.id else { return }
        textView.insertText(text, replacementRange: textView.selectedRange())
        textView.window?.makeFirstResponder(textView)
    }

    /// A template applied to this note: its properties merged into the note's (rather than a
    /// second block pasted at the cursor), and its body inserted at the cursor. One step to undo.
    @objc private func applyTemplate(_ notification: Notification) {
        guard takesCommands, let rendered = notification.userInfo?["text"] as? String, let textView,
              notification.userInfo?["noteID"] as? String == note.id else { return }
        let application = Templates.merge(rendered, into: textView.string)
        // The body goes at the cursor, or after the frontmatter if the cursor is in it.
        var at = textView.selectedRange()
        if let block = Frontmatter.parse(textView.string)?.range, at.location <= NSMaxRange(block) {
            let length = (textView.string as NSString).length
            let after = min(NSMaxRange(block) + 1, length)
            at = NSRange(location: after, length: 0)
        } else if at.length == 0 {
            at.location = textView.insertionPointForLines(at: at.location)
        }
        var body = application.body
        // At the start of a line with text on it, that text stays on a line of its own.
        let ns = textView.string as NSString
        if at.location < ns.length, at.location == textView.insertionPointForLines(at: at.location),
           ns.character(at: at.location) != 0x0A, !body.isEmpty, !body.hasSuffix("\n") { body += "\n" }
        textView.undoManager?.beginUndoGrouping()
        // The body first: it comes after the frontmatter, so the block's range stays right.
        if !body.isEmpty { textView.insertText(body, replacementRange: at) }
        if let range = application.frontmatterRange, let block = application.frontmatter,
           (textView.string as NSString).substring(with: range) != block {
            textView.insertText(block, replacementRange: range)
        }
        textView.undoManager?.endUndoGrouping()
        textView.window?.makeFirstResponder(textView)
    }

    // MARK: Web images

    /// The editor a note is open in, if it's open (on screen, not one left and still kept).
    static func editing(_ id: Note.ID) -> EditorSession? {
        live.allObjects.first { $0.note.id == id && $0.takesCommands }
    }

    /// The note's text as it is in the editor, unsaved edits and all.
    var text: String? { textView?.string }

    /// Makes edits to the note's text (each range in it as it is now) as one step to undo,
    /// keeping the cursor where it was in the text around them.
    func applyEdits(_ edits: [(range: NSRange, replacement: String)]) {
        guard !isReleased, let textView, !edits.isEmpty else { return }
        textView.undoManager?.beginUndoGrouping()
        for edit in edits.sorted(by: { $0.range.location > $1.range.location }) {
            textView.applyEdit(replacing: edit.range, with: edit.replacement)
        }
        textView.undoManager?.endUndoGrouping()
        textView.undoManager?.setActionName("Save Web Images")
    }

    // MARK: Commands from the palette

    /// A Format menu command chosen in the palette, for this note: the editor takes the
    /// keyboard back and does it to the selection it had.
    @objc private func editorCommand(_ notification: Notification) {
        guard takesCommands, let textView, notification.userInfo?["noteID"] as? String == note.id,
              let name = notification.userInfo?["action"] as? String else { return }
        textView.window?.makeFirstResponder(textView)
        NSApp.sendAction(NSSelectorFromString(name), to: textView, from: nil)
    }

    // MARK: Properties

    /// The properties as the text has them now, and whether there's any text: a new note isn't
    /// empty once it's named, so the templates it offered go.
    private func refreshFrontmatter() {
        guard let textView else { return }
        if textView.string.isEmpty != isEmpty { isEmpty = textView.string.isEmpty }
        let parsed = Frontmatter.parse(textView.string)
        if parsed != frontmatter { frontmatter = parsed }
    }

    /// Sets a property, as an undoable edit to the note's text.
    /// One the note lacks goes where `order`, its type's properties, has it, or last.
    func setProperty(_ key: String, to values: [String], isList: Bool, order: [String] = [], keepsEmpty: Bool = false) {
        guard let textView else { return }
        if let frontmatter, !order.isEmpty, !frontmatter.properties.contains(where: { $0.key == key }) {
            // Emptied before it was ever filled in: nothing to write.
            guard !values.isEmpty || keepsEmpty else { return }
            if let place = PropertyChips.place(for: key, in: frontmatter, order: order), place < frontmatter.properties.count {
                let ns = textView.string as NSString
                let added = frontmatter.edit(setting: key, to: values, isList: isList)
                let text = ns.replacingCharacters(in: added.0, with: added.1)
                if let after = Frontmatter.parse(text), let moved = after.edit(moving: key, to: place, in: text) {
                    // Both at once, as one edit of the whole block.
                    let whole = (text as NSString).replacingCharacters(in: moved.0, with: moved.1)
                    if let block = Frontmatter.parse(whole) {
                        textView.applyEdit(replacing: frontmatter.range, with: (whole as NSString).substring(with: block.range))
                        return
                    }
                }
            }
        }
        let edit = frontmatter?.edit(setting: key, to: values, isList: isList)
            ?? Frontmatter.edit(adding: key, values: values, isList: isList)
        // (As it is already: no step to undo.)
        if NSMaxRange(edit.0) <= (textView.string as NSString).length, (textView.string as NSString).substring(with: edit.0) == edit.1 { return }
        textView.applyEdit(replacing: edit.0, with: edit.1)
    }

    /// Sets several properties, and removes those set to nil, as one undoable edit.
    func setProperties(_ changes: [(key: String, values: [String]?, isList: Bool)]) {
        guard let textView, !changes.isEmpty else { return }
        textView.undoManager?.beginUndoGrouping()
        for change in changes {
            // Read again after each edit: the one before moved everything after it.
            let current = Frontmatter.parse(textView.string)
            if let values = change.values {
                let edit = current?.edit(setting: change.key, to: values, isList: change.isList)
                    ?? Frontmatter.edit(adding: change.key, values: values, isList: change.isList)
                textView.applyEdit(replacing: edit.0, with: edit.1)
            } else if let edit = current?.edit(removing: change.key) {
                textView.applyEdit(replacing: edit.0, with: edit.1)
            }
        }
        textView.undoManager?.endUndoGrouping()
    }

    /// Writes a changed list into the note's properties, as one undoable edit: only the
    /// properties that changed, by their names as the note spells them. A list with nothing
    /// left to choose by (no picked notes either) keeps an empty `list-where`, so it stays a
    /// list (of every note).
    func writeList(_ changed: ListDefinition) {
        guard changed != ListDefinition(frontmatter: frontmatter) else { return }
        setProperties(changed.propertyChanges(over: frontmatter))
    }

    @objc private func writeListFromNotification(_ notification: Notification) {
        guard takesCommands, notification.userInfo?["noteID"] as? String == note.id,
              let list = notification.userInfo?["list"] as? ListDefinition else { return }
        writeList(list)
    }

    @objc private func setPropertyFromNotification(_ notification: Notification) {
        guard takesCommands, let info = notification.userInfo, info["noteID"] as? String == note.id, let key = info["key"] as? String,
              let values = info["values"] as? [String], let isList = info["isList"] as? Bool else { return }
        setProperty(key, to: values, isList: isList)
    }

    /// Adds a tag to the note's `tags` property (creating it if needed), unless it's there.
    @objc private func addTagFromNotification(_ notification: Notification) {
        guard takesCommands, let tag = notification.userInfo?["tag"] as? String,
              notification.userInfo?["noteID"] as? String == note.id else { return }
        let existing = frontmatter?.properties.first { $0.key == "tags" }?.values ?? []
        guard !existing.contains(where: { $0.lowercased() == tag.lowercased() }) else { return }
        setProperty("tags", to: existing + [tag], isList: true)
    }

    func removeProperty(_ key: String) {
        guard let textView, let edit = frontmatter?.edit(removing: key) else { return }
        textView.applyEdit(replacing: edit.0, with: edit.1)
    }

    // MARK: iCloud conflicts

    private func checkICloudConflicts() {
        guard conflict == nil, let other = NSFileVersion.unresolvedConflictVersionsOfItem(at: note.url)?.first else { return }
        conflict = .iCloud(other)
    }

    func keepThisVersion() {
        resolveICloudConflicts()
    }

    func useOtherVersion() {
        guard case .iCloud(let other) = conflict else { return }
        do {
            try other.replaceItem(at: note.url, options: [])
            resolveICloudConflicts()
            Task {
                guard let text = try? await read() else { return }
                textView?.reload(text)
                onDisk = text
                refreshFrontmatter()
            }
        } catch {
            message = "Couldn't use the other version: \(error.localizedDescription)"
        }
    }

    func keepBothVersions() {
        guard case .iCloud(let other) = conflict else { return }
        do {
            let text = try NoteReader.read(contentsOf: other.url)
            _ = try NoteWriter.writeConflictCopy(text, beside: note.url)
            resolveICloudConflicts()
        } catch {
            message = "Couldn't keep both versions: \(error.localizedDescription)"
        }
    }

    private func resolveICloudConflicts() {
        for version in NSFileVersion.unresolvedConflictVersionsOfItem(at: note.url) ?? [] {
            version.isResolved = true
        }
        try? NSFileVersion.removeOtherVersionsOfItem(at: note.url)
        conflict = nil
    }
}
