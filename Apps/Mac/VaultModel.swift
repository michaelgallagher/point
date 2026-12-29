import AppKit
import Combine
import SwiftUI
import EditorKit
import IndexKit
import VaultKit

/// One window's view of the vault: the notes it shows (in panes and tabs), the folder it's browsing, its
/// search, history and sheets. Everything about the vault itself (notes, index, tags, file
/// operations, display settings) lives in the shared `VaultStore`; this model passes it through,
/// so views use one object.
@MainActor
final class VaultModel: ObservableObject {
    let store: VaultStore
    private var storeChanges: AnyCancellable?
    private var bookmarksHidden: AnyCancellable?
    private var sidebarListsHidden: AnyCancellable?

    init(store: VaultStore) {
        self.store = store
        // Redraw this window's views whenever the shared vault changes.
        storeChanges = store.objectWillChange.sink { [weak self] in self?.objectWillChange.send() }
        // Bookmarks taken out of the sidebar while showing them: back to all the notes.
        bookmarksHidden = store.$showsBookmarksInSidebar.sink { [weak self] shown in
            guard let self, !shown, place == .bookmarks else { return }
            place = browsingStyle == .twoColumns ? .everything : .allNotes
        }
        // Tags, Types or a property taken out of the sidebar while in them: back to the top.
        sidebarListsHidden = Publishers.CombineLatest3(store.$showsTagsInSidebar, store.$showsTypesInSidebar, store.$sidebarProperties)
            .sink { [weak self] tags, types, properties in
                guard let self else { return }
                let isHidden = switch place {
                case .tags, .tag: !tags
                case .types, .kind: !types
                case .property(let name), .propertyValue(let name, _):
                    !properties.contains { $0.caseInsensitiveCompare(name) == .orderedSame }
                case .properties: true
                default: false
                }
                if isHidden { place = browsingStyle == .twoColumns ? .everything : .allNotes }
            }
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(noteMoved(_:)), name: .pointNoteMoved, object: nil)
        center.addObserver(self, selector: #selector(folderMoved(_:)), name: .pointFolderMoved, object: nil)
        center.addObserver(self, selector: #selector(vaultOpened), name: .pointVaultOpened, object: nil)
        center.addObserver(self, selector: #selector(appWillTerminate), name: NSApplication.willTerminateNotification, object: nil)
    }

    // MARK: The vault, shared

    var root: URL? { store.root }
    var notes: [Note] { store.notes }
    var errorMessage: String? { store.errorMessage }
    var settings: ObsidianSettings { store.settings }
    var index: SearchIndex? { store.index }
    var tagsByNote: [Note.ID: [String]] { store.tagsByNote }
    var indexedTags: [Note.ID: [String]] { store.indexedTags }
    var tagTree: TagTree { store.tagTree }
    var pins: [SidebarPlace] { store.pins }
    var folderTree: FolderTree { store.folderTree }
    var folderNodes: [PlaceNode] { store.folderNodes }
    var tagNodes: [PlaceNode] { store.tagNodes }
    var templates: [(name: String, url: URL)] { store.templates }

    var sort: NoteSort { get { store.sort } set { if sortsByDay { store.placesByDay[place.key] = false }; store.sort = newValue } }
    let dayRowsCache = DayRowsCache()
    var listDateStyle: ListDateStyle { get { store.listDateStyle } set { store.listDateStyle = newValue } }
    var listDate: ListDate { get { store.listDate } set { store.listDate = newValue } }
    var showsTagsInList: Bool { get { store.showsTagsInList } set { store.showsTagsInList = newValue } }
    /// Markdown mode for the side being worked on: what the menus show and change.
    var showsMarkdown: Bool {
        get { panes.indices.contains(activePane) && panes[activePane].showsMarkdown }
        set { if panes.indices.contains(activePane) { panes[activePane].showsMarkdown = newValue } }
    }
    /// Markdown mode for a given side, for its editors and its own menu.
    func showsMarkdown(inPane id: NotePane.ID) -> Bool { paneIndex(id).map { panes[$0].showsMarkdown } ?? false }
    /// Unfolds the active note's properties, or folds them, with its type's.
    func toggleProperties() {
        guard panes.indices.contains(activePane) else { return }
        NotificationCenter.default.post(name: .pointToggleProperties, object: nil, userInfo: ["pane": panes[activePane].id])
    }
    func toggleMarkdown(inPane id: NotePane.ID) {
        if let p = paneIndex(id) { panes[p].showsMarkdown.toggle() }
    }
    var textScale: Double { get { store.textScale } set { store.textScale = newValue } }
    /// The layout chosen in Settings in a wide window, but always one column in a medium or
    /// narrow one (see `Widths`): two columns there would leave the note too little room.
    var browsingStyle: BrowsingStyle {
        get { layoutClass == .wide ? store.browsingStyle : .singleColumn }
        set { store.browsingStyle = newValue }
    }
    var tagOrder: TagOrder { get { store.tagOrder } set { store.tagOrder = newValue } }
    var sidebarDensity: SidebarDensity { get { store.sidebarDensity } set { store.sidebarDensity = newValue } }
    var sortedTagEntries: [TagTree.Entry] { store.sortedTagEntries }

    func chooseVault() { store.chooseVault() }
    func reload() async { await store.reload() }
    func refreshTags() { store.refreshTags() }
    func listTags(for id: Note.ID) -> [String] { store.listTags(for: id) }
    /// How a note's kind has it look in note lists: unread, or with values under its name.
    func listLook(for id: Note.ID) -> NoteKinds.ListLook? { store.listLooks[id] }
    /// What a note list shows under a note's name: its day, if it's given, its
    /// kind's detail, then its tags (when they're shown). Nil for a one-line row.
    func listSecondLine(for id: Note.ID, day: Date? = nil) -> String? {
        let day = day?.formatted(.dateTime.day().month(.abbreviated)) ?? ""
        let detail = store.showsDetailInList ? listLook(for: id)?.detail.joined(separator: ", ") ?? "" : ""
        let tags = showsTagsInList ? listTags(for: id).map { "#\($0)" }.joined(separator: " ") : ""
        let line = [day, detail, tags].filter { !$0.isEmpty }.joined(separator: "  ")
        return line.isEmpty ? nil : line
    }
    func notes(in place: SidebarPlace) -> [Note] { store.notes(in: place) }
    func subplaces(of place: SidebarPlace) -> [SidebarPlace] { store.subplaces(of: place) }
    func noteCount(of place: SidebarPlace) -> Int { store.noteCount(of: place) }
    func isPinned(_ place: SidebarPlace) -> Bool { store.isPinned(place) }
    func togglePin(_ place: SidebarPlace) { store.togglePin(place) }
    var bookmarkedNotes: [Note] { store.bookmarkedNotes }
    func isBookmarked(_ id: Note.ID) -> Bool { store.isBookmarked(id) }
    func toggleBookmark(_ id: Note.ID) { store.toggleBookmark(id) }
    func canMarkRead(_ id: Note.ID) -> Bool { store.canMarkRead(id) }
    func isUnread(_ id: Note.ID) -> Bool { store.isUnread(id) }
    /// Marks a note read if it's unread, and unread if it's read.
    func toggleRead(_ id: Note.ID) { store.setRead(id, store.isUnread(id)) }
    func titleSuggestions(for partial: String) -> [String] { store.titleSuggestions(for: partial) }
    func makeTextBigger() { store.makeTextBigger() }
    func makeTextSmaller() { store.makeTextSmaller() }
    func rename(_ note: Note, to title: String) {
        if store.unwrittenPage(of: note.id) != nil { rename(unwritten: note, to: title) } else { store.rename(note, to: title) }
    }
    func move(noteID: Note.ID, toFolder folder: String) { store.move(noteID: noteID, toFolder: folder) }
    func moveFolder(_ path: String, into parent: String) { store.moveFolder(path, into: parent) }
    var trashedNotes: [VaultTrash.Item] { store.trashedNotes }

    /// What a dragged sidebar row carries: a note's ID, or for a folder, this and its path.
    static let folderDragPrefix = "point-folder:"
    /// A saved filter being made or changed, or a place being given an icon (a sheet).
    @Published var editingSidebar: SidebarEdit?

    enum SidebarEdit: Identifiable {
        /// A filter to save: where it looks ("" for every note), and its terms.
        case newFilter(folder: String, terms: [String])
        case filter(String)
        /// A folder's, All notes' or Inbox's.
        case icon(SidebarPlace)

        var id: String {
            switch self {
            case .newFilter: "new"
            case .filter(let id): "filter:" + id
            case .icon(let place): "icon:" + place.key
            }
        }
    }

    /// Asks, then takes a saved filter out of the sidebar (its notes stay as they are).
    func removeSavedFilter(_ id: String) {
        guard let saved = store.savedFilter(id) else { return }
        let alert = NSAlert()
        alert.messageText = "Remove the filter “\(saved.name)”?"
        alert.informativeText = "The notes it finds stay as they are."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        alert.buttons[0].hasDestructiveAction = true
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let place = enclosing(.saved(id))
        guard store.changeSidebar("Couldn’t remove the filter", { $0.filters.removeAll { $0.id == id } }) else { return }
        if self.place == .saved(id) { browse(place) }
    }

    /// Saves a filter, and shows it, its folder unfolded.
    func saveFilter(named name: String, folder: String, atTop: Bool, terms: [String]) {
        let new = SidebarSettings.SavedFilter(name: name, folder: folder, atTop: atTop, terms: terms)
        guard store.changeSidebar("Couldn’t save the filter", { $0.filters.append(new) }) else { return }
        if var under = new.listedUnder {
            let key = "expandedSidebarFolders"
            var open = Set((UserDefaults.standard.string(forKey: key) ?? "").split(separator: "\n").map(String.init))
            while !under.isEmpty { open.insert(under); under = FolderTree.parent(of: under) }
            UserDefaults.standard.set(open.sorted().joined(separator: "\n"), forKey: key)
        }
        browse(.saved(new.id))
    }

    /// The places (by key) showing their older notes, in this window.
    @Published var showsOlder: Set<String> = []

    /// What a dragged saved filter carries: this and its ID.
    static let savedDragPrefix = "point-saved:"
    /// Anything else at the sidebar's top level, dragged to reorder it.
    static let placeDragPrefix = "point-place:"

    /// Notes for Move to Folder's sheet: one, or several picked in the list.
    struct NotesToMove: Identifiable {
        let id = UUID()
        let notes: [Note]
        init(_ notes: [Note]) { self.notes = notes }
    }

    /// Something dropped on a folder ("" is the vault root): a note or a folder goes inside.
    func drop(_ dragged: String, onFolder folder: String) {
        if dragged.hasPrefix(Self.folderDragPrefix) {
            moveFolder(String(dragged.dropFirst(Self.folderDragPrefix.count)), into: folder)
        } else {
            move(noteID: dragged, toFolder: folder)
        }
    }

    // MARK: Several notes picked in the list

    /// The notes picked in the list with ⌘- or ⇧-click, when there's more than one, in the
    /// list's order; empty otherwise. The open note stays as it was: these are what the list's
    /// menu, the File menu's note commands and a drag act on.
    @Published var listSelection: [Note.ID] = []

    /// What the note commands act on: the notes picked in the list, or the open note.
    var actedOn: [Note] {
        listSelection.count > 1 ? listSelection.compactMap { note($0) } : selectedNote.map { [$0] } ?? []
    }

    /// Marks every note that can be marked read read, or if they're all read already, unread.
    func toggleRead(_ ids: [Note.ID]) {
        let readable = ids.filter(canMarkRead)
        let read = readable.contains(where: isUnread)
        for id in readable where isUnread(id) != !read { store.setRead(id, read) }
    }

    /// Bookmarks them all, or if they're all bookmarked already, takes their bookmarks off.
    func toggleBookmarks(_ ids: [Note.ID]) {
        let adding = ids.contains { !isBookmarked($0) }
        for id in ids where isBookmarked(id) != adding { store.toggleBookmark(id) }
    }

    /// Moves notes to the trash, says so with Undo for a moment, and lets ⌘Z (Edit › Undo Move
    /// to Trash) put them back, each in the tabs it was showing in.
    func moveToTrash(_ notes: [Note]) {
        var trashed: [TrashedNote] = []
        for note in notes {
            let tabs = panes.flatMap(\.tabs).filter { $0.noteID == note.id }.map(\.id)
            // Only once it's gone: if it couldn't be moved, it stays open where it is.
            guard let name = store.moveToTrash(note) else { continue }
            // Tabs showing it go blank; histories forget it.
            for p in panes.indices {
                for t in panes[p].tabs.indices {
                    if panes[p].tabs[t].noteID == note.id { panes[p].tabs[t].noteID = nil }
                    panes[p].tabs[t].backStack.removeAll { $0 == note.id }
                    panes[p].tabs[t].forwardStack.removeAll { $0 == note.id }
                }
            }
            trashed.append(TrashedNote(name: name, title: note.title, tabs: tabs))
        }
        listSelection = []
        guard !trashed.isEmpty else { return }
        // One undo for all of them, from the notice or ⌘Z, whichever comes first.
        let undo = { [weak self] in
            guard let self else { return }
            putBack(trashed)
        }
        undoableTrash = (undo, edits)
        closedTab = nil
        store.undoTrash = undo
        let text = trashed.count == 1 ? "Moved “\(trashed[0].title)” to the trash"
            : "Moved \(trashed.count) notes to the trash"
        store.vaultChangeNotice = .init(text: text, canUndo: true, symbol: "trash", undoesTrash: true)
    }

    func moveToTrash(_ note: Note) { moveToTrash([note]) }

    /// A note moved to the trash: its name there, and the tabs it was showing in.
    private struct TrashedNote {
        let name: String
        let title: String
        let tabs: [NoteTab.ID]
    }

    /// Puts back the last notes moved to the trash; and the edits made here by then.
    private var undoableTrash: (undo: () -> Void, edits: Int)?

    /// Puts notes back from the trash, each into the tabs it showed in if they're still blank.
    private func putBack(_ trashed: [TrashedNote]) {
        store.undoTrash = nil
        undoableTrash = nil
        if store.vaultChangeNotice?.undoesTrash == true { store.vaultChangeNotice = nil }
        Task {
            let ids = await store.putBack(trashed: trashed.map(\.name))
            guard ids.count == trashed.count else { return }
            for (note, id) in zip(trashed, ids) {
                for p in panes.indices {
                    for t in panes[p].tabs.indices where note.tabs.contains(panes[p].tabs[t].id) && panes[p].tabs[t].noteID == nil {
                        panes[p].tabs[t].noteID = id
                    }
                }
            }
        }
    }

    /// Move to Trash from the File menu, or its shortcut (⌘⌫ unless changed): with the sidebar
    /// or note list in use, the notes picked there. Typed in a note or a field, ⌘⌫ stays the
    /// text's own (delete to the start of the line), and nowhere else does it trash anything:
    /// only the list's selection, never the note that happens to be open.
    func moveToTrashCommand() {
        let responder = NSApp.keyWindow?.firstResponder
        if let event = NSApp.currentEvent, event.type == .keyDown {
            let isCommandDelete = event.keyCode == 51 && event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command
            if let table = responder as? SidebarTableView {
                let ids = table.selectedNoteIDs?() ?? []
                guard !ids.isEmpty else { return NSSound.beep() }
                return moveToTrash(ids.compactMap { note($0) })
            }
            // In text, `TextKeepsCommandDelete` gave it to the text before the menu saw it.
            if isCommandDelete { return NSSound.beep() }
        }
        moveToTrash(actedOn)
    }

    func move(_ notes: [Note], toFolder folder: String) {
        for note in notes { move(noteID: note.id, toFolder: folder) }
        listSelection = []
    }


    /// Asks before opening a link that isn't a web page or email, naming the app it opens in.
    private static func confirmOpening(_ url: URL) -> Bool {
        guard let app = NSWorkspace.shared.urlForApplication(toOpen: url) else {
            NSSound.beep() // Nothing opens it.
            return false
        }
        let name = FileManager.default.displayName(atPath: app.path).replacingOccurrences(of: ".app", with: "")
        let alert = NSAlert()
        alert.messageText = "Open this link in \(name)?"
        alert.informativeText = url.absoluteString.count > 200 ? String(url.absoluteString.prefix(200)) + "…" : url.absoluteString
        alert.addButton(withTitle: "Open")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Clears which notes search puts first from having been opened and picked, once asked.
    func forgetSearchHistory() {
        let alert = NSAlert()
        alert.messageText = "Forget what search has learned?"
        alert.informativeText = "Search will stop putting the notes and commands you use most first, until it learns them again. Your notes aren’t changed."
        alert.addButton(withTitle: "Forget")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        store.forgetSearchHistory()
    }

    func showInFinder(_ note: Note) {
        NSWorkspace.shared.activateFileViewerSelecting([note.url])
    }

    // MARK: Panes and tabs

    /// One tab: a note (or none yet) and its own history.
    struct NoteTab: Identifiable, Equatable {
        let id = UUID()
        var noteID: Note.ID?
        /// The notes this tab showed before (and, after going back, after) its current one,
        /// for its back and forward arrows, ⌘[ and ⌘].
        var backStack: [Note.ID] = []
        var forwardStack: [Note.ID] = []
    }

    /// One side of the window: its tabs, one of them showing.
    struct NotePane: Identifiable, Equatable {
        let id = UUID()
        var tabs: [NoteTab]
        var current = 0
        /// Whether this side shows its notes as Markdown, as written. Each side has its own, so
        /// turning it on in one note of a split leaves the other as it was.
        var showsMarkdown = false

        init(tabs: [NoteTab] = [NoteTab()]) { self.tabs = tabs }

        var tab: NoteTab {
            get { tabs[current] }
            set { tabs[current] = newValue }
        }
    }

    /// The window's notes: one pane, or two side by side. Each note is open in at most one
    /// tab, so two editors never write the same file.
    @Published private(set) var panes = [NotePane()] {
        didSet {
            tracePanes()
            saveWindowState()
            noteRecentTab()
            if oldValue.count == 2, panes.count == 1 { noteSplitClosed(from: oldValue) }
            if oldValue.count == 1, panes.count == 2 { noteSplitOpened(from: oldValue) }
            // The note that was showing keeps its margin; the new side starts without one.
            if oldValue.count == 1, panes.count == 2 { splitMargins = store.showsMargin ? [oldValue[0].id] : [] }
            if oldValue.count != panes.count {
                firstSideResized(firstSideWidth) // Its threshold changed.
                if marginOverNote != nil { marginOverNote = nil }
            }
        }
    }

    /// How far the split's new right side starts from where it ends up, as it slides in: set
    /// as the split opens, read as the side's view is made (see `SlidingSide`).
    private(set) var sideSlideOffset: CGFloat?

    /// The split just opened: the note that was showing slides to its half (its text, if it
    /// stays on the left; all of it, if it moves to the right), and the new right side slides
    /// in from the window's edge.
    private func noteSplitOpened(from old: [NotePane]) {
        guard window?.isVisible == true, !stacksSplit else { return }
        let staysLeft = panes[0].id == old[0].id
        sideSlideOffset = sidebarSplit.slideForSplitOpening(leftStays: staysLeft)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.sideSlideOffset = nil }
    }

    /// The split just closed (a side closed, its last tab closed or moved, or merged into
    /// tabs): the note left showing slides across to fill the window, rather than jumping.
    private func noteSplitClosed(from old: [NotePane]) {
        guard window?.isVisible == true, !stacksSplit else { return }
        let left = panes[0]
        // The same side, or (merged into tabs) the side whose note is still showing.
        let wasOnRight = left.id == old[1].id || (left.id != old[0].id && old[1].tabs.contains { $0.id == left.tab.id })
        sidebarSplit.slideNotes(fromSideOnRight: wasOnRight)
    }
    /// The pane last clicked or typed in, which the list, palette and menus act on.
    @Published private(set) var activePane = 0 {
        didSet {
            tracePanes()
            saveWindowState()
            noteRecentTab()
        }
    }

    /// The tabs, most recently shown first, for ⌃Tab.
    private(set) var recentTabs: [NoteTab.ID] = []

    private func noteRecentTab() {
        // Skips the moment in the middle of a change (a tab removed, its side's current one
        // not yet moved back) when the indices don't line up.
        guard panes.indices.contains(activePane), panes[activePane].tabs.indices.contains(panes[activePane].current) else { return }
        let id = panes[activePane].tab.id
        guard recentTabs.first != id else { return }
        recentTabs.removeAll { $0 == id }
        recentTabs.insert(id, at: 0)
        if recentTabs.count > 100 { recentTabs.removeLast() }
    }

    // MARK: Opening as it was left

    /// What's kept of the window last used, so the app opens the way it was left: its tabs on
    /// each side, the tab showing on each, the side being worked on and the folder browsed.
    private struct SavedWindow: Codable {
        var tabs: [[Note.ID?]]
        var current: [Int]
        var activePane: Int
        var place: String
        /// Which sides of a split show the margin.
        var margins: [Bool]?
    }

    private var savedStateKey: String? { root.map { "windowState." + VaultStore.vaultKey($0) } }

    /// Saves this window's state, if it's the one in use (or the only one).
    func saveWindowState() {
        guard let key = savedStateKey, store.activeWindow == nil || store.activeWindow === self else { return }
        let saved = SavedWindow(tabs: panes.map { $0.tabs.map(\.noteID) }, current: panes.map(\.current),
                                activePane: activePane, place: place.key,
                                margins: isSplit ? panes.map { splitMargins.contains($0.id) } : nil)
        if let data = try? JSONEncoder().encode(saved) { UserDefaults.standard.set(data, forKey: key) }
    }

    /// Opens the window as the last one was left.
    func restoreWindowState() {
        guard let key = savedStateKey, let data = UserDefaults.standard.data(forKey: key),
              let saved = try? JSONDecoder().decode(SavedWindow.self, from: data), !saved.tabs.isEmpty else { return }
        var restored: [NotePane] = saved.tabs.prefix(2).enumerated().compactMap { index, ids in
            guard !ids.isEmpty else { return nil }
            var pane = NotePane(tabs: ids.map { NoteTab(noteID: $0) })
            pane.current = min(max(saved.current.indices.contains(index) ? saved.current[index] : 0, 0), ids.count - 1)
            return pane
        }
        if restored.isEmpty { restored = [NotePane()] }
        if let place = SidebarPlace(key: saved.place) {
            if case .saved(let id) = place {
                // Gone, if another device removed it: then where the window starts.
                if let filter = store.savedFilter(id) { self.place = place; filterTokens = filter.terms }
            } else {
                self.place = place
            }
        }
        panes = restored
        activePane = min(max(saved.activePane, 0), restored.count - 1)
        if isSplit {
            let shown = saved.margins ?? panes.indices.map { $0 == activePane && store.showsMargin }
            splitMargins = Set(zip(panes, shown).filter(\.1).map(\.0.id))
        }
    }

    private func tracePanes() {
        Trace.mark("panes: " + panes.enumerated().map { p, pane in
            (p == activePane ? "*" : "") + "[" + pane.tabs.enumerated().map { t, tab in
                (t == pane.current ? ">" : "") + (tab.noteID ?? "blank")
            }.joined(separator: ", ") + "]"
        }.joined(separator: " | "))
    }

    var isSplit: Bool { panes.count > 1 }
    /// Where each side is in the window, so the palettes can open over the side a note will
    /// open into. Not published: read as a palette appears, not something to redraw for.
    var paneFrames: [NotePane.ID: CGRect] = [:]
    /// Where notes opened now will go, in the window: the side being worked on.
    var targetPaneFrame: CGRect? {
        guard panes.indices.contains(activePane) else { return nil }
        return paneFrames[panes[activePane].id]
    }
    /// Opens a note in a new window. Set by the window, which can open others.
    var openWindowHandler: ((Note.ID?) -> Void)?
    /// A note just made with ⌘N in the Minimal layout, which offers templates while empty.
    @Published var freshNoteID: Note.ID?

    /// Where each tab was in each note it showed, kept as its editor goes (another tab
    /// chosen, or another note opened in it), to go back to the same place: by tab and note
    /// (see `placeKey`). For this run of the app only.
    var notePlaces: [String: NotePlace] = [:]

    struct NotePlace {
        var scroll: MarkdownTextView.ScrollAnchor?
        var selection: NSRange
    }

    static func placeKey(tab: NoteTab.ID, note: Note.ID) -> String { tab.uuidString + "|" + note }

    /// The note in the active pane's current tab. Setting it opens a note there, or moves to
    /// the tab where it's already open.
    var selection: Note.ID? {
        get { panes[activePane].tab.noteID }
        set {
            // A note opened: the list's several picked go back to the one.
            if !listSelection.isEmpty { listSelection = [] }
            show(newValue)
        }
    }

    var selectedNote: Note? {
        note(selection)
    }

    /// A note by its ID: one in the vault, or one gone in the last scan that may yet be found
    /// renamed elsewhere, so a window showing it keeps it open meanwhile. Before the first
    /// scan, one made from its file, so the tabs the window was left with open at once.
    func note(_ id: Note.ID?) -> Note? {
        id.flatMap { store.notesByID[$0] ?? store.notesGoingElsewhere[$0] ?? store.noteBeforeScan($0) }
    }

    /// The window's sidebar and notes, side by side; shows and hides the sidebar by widening
    /// and narrowing the window (see `SidebarSplitController`).
    lazy var sidebarSplit: SidebarSplitController = {
        let split = SidebarSplitController()
        // Only when it changes: set again (it's set already as a toggle by hand begins), every
        // view watching the window was laid out again in the slide's first frames, which
        // stalled it, and the window jumped a third of the way in its first frame.
        split.slidingChanged = { [weak self] sliding in
            guard let self, self.isSidebarSliding != sliding else { return }
            self.sidebarSlide.isSliding = sliding
            // Shown again: its layout now follows the window's width once more.
            if !sliding { self.updateWidthClass() }
        }
        split.sidebarWidthChanged = { [weak self] width in self?.sidebarWidth = width }
        split.notesSplitMinimums = { [weak self] in self?.notesSplitMinimums ?? (240, 240) }
        // Dragged closed or open: the sidebar's state follows, without resizing the window.
        split.collapsedByDragging = { [weak self] collapsed in
            guard let self, self.showsNoteList == collapsed else { return }
            self.setSidebarAutomatically(!collapsed)
        }
        split.onToggle = { [weak self] in self?.toggleNoteList() }
        return split
    }()

    /// The first side of the notes (the whole of them, unsplit) too narrow to spare the sidebar
    /// button's room, in its bar (see `TopBar.sidebarButtonHidingWidth`). As measured by that
    /// side's bar: shown or hidden by hand, the sidebar widens or narrows the window and the
    /// notes keep their width, so this holds through a slide.
    @Published private(set) var notesAreNarrow = false
    /// The sidebar button gone, while the sidebar's hidden in narrow notes.
    var hidesSidebarButtonForWidth: Bool { notesAreNarrow && !showsNoteList }

    /// A side's bar is narrow enough to give up its buttons: while the sidebar's hidden, below
    /// `TopBar.sidebarButtonHidingWidth`.
    func hidesBarButtons(sideWidth width: CGFloat) -> Bool {
        !showsNoteList && isNarrow(sideWidth: width)
    }

    /// Narrower than `TopBar.sidebarButtonHidingWidth`, a side of a split by its own width.
    func isNarrow(sideWidth width: CGFloat) -> Bool {
        width > 0 && width < TopBar.sidebarButtonHidingWidth
    }

    private var firstSideWidth: CGFloat = 0

    /// The first side's width, from its bar.
    func firstSideResized(_ width: CGFloat) {
        firstSideWidth = width
        let narrow = isNarrow(sideWidth: width)
        guard narrow != notesAreNarrow else { return }
        notesAreNarrow = narrow
        updateSidebarButton()
    }

    func updateSidebarButton() {
        sidebarSplit.fadesSidebarButton = hidesSidebarButtonForWidth
    }

    /// The width the sidebar shows at.
    @Published private(set) var sidebarWidth: CGFloat = 240

    /// Whether a split's sides go one above the other: the notes are too narrow for two side by side.
    var stacksSplit: Bool { Widths.shared.stacksSplit(in: sidebarSplit.notesWidth) }

    /// The narrowest each side of a split can be: the first wider while the sidebar's hidden,
    /// to leave its bar room beside the window buttons and the sidebar button.
    var notesSplitMinimums: (main: CGFloat, side: CGFloat) {
        let clearance = !showsNoteList ? windowButtonsInset + TopBar.sidebarButtonWidth - TopBar.buttonSpacing : 0
        return (240 + clearance, 240)
    }

    /// The narrowest the window can be: the notes' narrowest, plus the sidebar while it shows,
    /// unless narrowing the window hides it. Then the notes' narrowest alone: the sidebar hides
    /// before the notes would be narrower (see `windowResized`), and a window's minimum doesn't
    /// change partway through a drag of its edge, so the window stopped where the sidebar hid
    /// until the edge was let go and picked up again.
    var minimumWindowWidth: CGFloat {
        let hidesAsNarrowed = store.autoHidesSidebar && Widths.shared.collapsesAtNarrow
        return SidebarSplitController.minimumNotesWidth + (showsNoteList && !hidesAsNarrowed ? sidebarWidth : 0)
    }

    /// While the sidebar slides in or out (see `SidebarSplitController.slidingChanged`). Kept
    /// apart from the model, so only what uses it redraws when it changes: published here, every
    /// view watching the model was redrawn as a slide ended, holding up a frame for 30-80 ms.
    let sidebarSlide = SidebarSlide()
    var isSidebarSliding: Bool { sidebarSlide.isSliding }
    /// Counts the sidebar's toggles by hand, so a fallback for one leaves later ones alone.
    private var slideToggles = 0

    /// The window this model shows in.
    weak var window: NSWindow? {
        didSet {
            measureTopBar()
            // The look being tried changed: everything is drawn again, then the bar's height is
            // measured (the title bar takes its new one after this).
            lightnessWatch = Lightness.shared.changed.sink { [weak self] in
                self?.objectWillChange.send()
                DispatchQueue.main.async { self?.measureTopBar() }
            }
            actualSizeWatch = Lightness.shared.wantsActualSize.sink { [weak self] in self?.textScale = 1 }
            // Again once the window has its toolbar (the sidebar button's), which can come
            // after the window does and makes the top row taller.
            DispatchQueue.main.async { [weak self] in self?.measureTopBar() }
            if let resizeObserver { NotificationCenter.default.removeObserver(resizeObserver) }
            resizeObserver = nil
            if let window {
                lastWidth = window.frame.width
                updateWidthClass()
                resizeObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResizeNotification, object: window, queue: .main) { [weak self] _ in
                    MainActor.assumeIsolated { self?.windowResized() }
                }
            }
        }
    }

    // MARK: Width classes

    /// How wide the window is, as a class (see `Widths`): published only when it changes, so
    /// resizing redraws nothing until a threshold is crossed.
    @Published private(set) var widthClass: WidthClass = .wide
    /// The thresholds changing, in a debug build's Widths panel.
    private var widthsChanged: AnyCancellable?

    private func updateWidthClass() {
        if widthsChanged == nil {
            widthsChanged = Widths.shared.objectWillChange.sink { [weak self] _ in
                // After the change: objectWillChange comes before it.
                DispatchQueue.main.async { self?.updateWidthClass() }
            }
        }
        guard let window else { return }
        let found = Widths.shared.widthClass(forWindow: window.frame.width)
        if found != widthClass {
            Trace.mark("width class \(found.rawValue) at \(Int(window.frame.width))")
            widthClass = found
        }
        // The sidebar's layout follows only while it shows and isn't sliding in or out.
        if showsNoteList, !isSidebarSliding, layoutClass != found {
            Trace.mark("sidebar layout for \(found.rawValue)")
            layoutClass = found
        }
    }

    /// ⌘S, the menu, the palette and the sidebar button: shows or hides the sidebar, beside the
    /// note however narrow the window.
    func toggleNoteList() { showsNoteList.toggle() }

    /// The width class the sidebar is laid out for: the window's, but kept while the sidebar
    /// is hidden. Hiding it narrows the window by its width, often into the class below, and
    /// it then came back at that class's width (one column, not the two it had).
    @Published private(set) var layoutClass: WidthClass = .wide

    /// As the sidebar is about to be shown by hand: lays it out for the class the window will
    /// be once it's open, so it doesn't slide in as two columns and then become one. The
    /// window widens by the sidebar's width (as far as its screen allows), unless it can't
    /// resize (full screen), when the notes give up the room instead.
    private func layOutSidebarForShowing() {
        guard let window else { return }
        let width = window.frame.width
        let resizes = !window.styleMask.contains(.fullScreen)
        let room = window.screen?.visibleFrame.width ?? .greatestFiniteMagnitude
        func opened(_ style: BrowsingStyle) -> CGFloat { resizes ? min(width + style.savedSidebarWidth, room) : width }
        let found = Widths.shared.widthClass(forWindow: opened(.twoColumns)) == .wide
            ? .wide : Widths.shared.widthClass(forWindow: opened(.singleColumn))
        if found != layoutClass {
            Trace.mark("sidebar laid out for \(found.rawValue) before showing")
            layoutClass = found
        }
    }

    // MARK: Hiding the sidebar in a narrow window

    private var resizeObserver: NSObjectProtocol?
    private var lastWidth: CGFloat = 0
    /// The sidebar was hidden by narrowing the window, so widening it brings it back.
    private var sidebarAutoHidden = false
    private var isAutoToggling = false
    /// Whether the sidebar last showed or hid because the window crossed the set width, which
    /// doesn't resize the window (the person is resizing it). Kept until the next change, as
    /// the view reacts to the change after it's made.
    private(set) var lastToggleWasAutomatic = false

    private var lightnessWatch: AnyCancellable?, actualSizeWatch: AnyCancellable?

    /// The top bars' height and inset, from where the window buttons are.
    private func measureTopBar() {
        if let height = TopBar.height(for: window), height != topBarHeight {
            Trace.mark("top bar height \(height)")
            topBarHeight = height
        }
        if let inset = TopBar.windowButtonsInset(for: window), inset != windowButtonsInset { windowButtonsInset = inset }
    }

    /// Hides the sidebar as the window narrows past the set width, and shows it again as it
    /// widens past it, if narrowing hid it. Only on crossing the width, so showing or hiding
    /// it by hand in between sticks.
    private func windowResized() {
        measureTopBar()
        updateWidthClass()
        guard let window else { return }
        // Where a window becomes narrow (`Widths.medium`), or the narrowest the window can be
        // with the sidebar if that's wider (the window can't narrow past it): narrowed to it,
        // the sidebar hides.
        let width = window.frame.width
        let limit = max(CGFloat(Widths.shared.medium), SidebarSplitController.minimumNotesWidth + sidebarWidth)
        defer { lastWidth = width }
        // Not while the window is resizing itself to show or hide the sidebar.
        guard store.autoHidesSidebar, Widths.shared.collapsesAtNarrow, !sidebarSplit.isResizing else { return }
        // Shown by hand in a window already narrower than that, it hides once the window's
        // narrowed past what it and the notes need.
        let isTooNarrow = width < lastWidth && width < SidebarSplitController.minimumNotesWidth + sidebarWidth
        if (lastWidth > limit && width <= limit) || isTooNarrow, showsNoteList {
            setSidebarAutomatically(false)
            sidebarAutoHidden = true
        } else if lastWidth <= limit, width > limit, sidebarAutoHidden {
            setSidebarAutomatically(true)
        }
    }

    private func setSidebarAutomatically(_ shown: Bool) {
        Trace.mark("sidebar \(shown ? "shown" : "hidden") automatically")
        isAutoToggling = true
        showsNoteList = shown
        isAutoToggling = false
    }
    /// The height of the bars along the window's top, lined up with its window buttons.
    @Published private(set) var topBarHeight: CGFloat = 38
    /// How far in from the window's left edge the top bar's contents start, clear of the
    /// window buttons.
    @Published private(set) var windowButtonsInset: CGFloat = 92

    /// Where a note is open, if it is.
    private func location(of id: Note.ID) -> (pane: Int, tab: Int)? {
        for p in panes.indices {
            if let t = panes[p].tabs.firstIndex(where: { $0.noteID == id }) { return (p, t) }
        }
        return nil
    }

    /// Opens a note in the active tab (recording it in the tab's history), unless it's already
    /// open on this side, or showing on the other, in which case that tab comes forward. A
    /// note in a tab behind on the other side moves here: a note is open in one place only.
    private func show(_ id: Note.ID?) {
        let old = selection
        guard id != old else { return }
        if let id { store.noteOpened(id) }
        if let id, let (p, t) = location(of: id) {
            if p == activePane || panes[p].current == t {
                activePane = p
                panes[p].current = t
                // Left for a note open in another tab: a new note is named from its first line
                // now, as on leaving it any other way (it stayed "2026-10-27 1253"). Kept if
                // it's empty, as its tab still holds it.
                if let old { store.finishUntitledNote(old, removingIfEmpty: false) }
                return
            }
            // Not the other side's current tab, so that side keeps showing the same one.
            _ = Self.remove(t, from: &panes[p])
        }
        // The tab's history: the note it showed goes on its back list, and its forward list
        // empties, as in a browser. (Bringing another tab forward isn't history: that tab's
        // note doesn't change.)
        var tab = panes[activePane].tab
        if let old {
            tab.backStack.append(old)
            if tab.backStack.count > 200 { tab.backStack.removeFirst() }
        }
        tab.forwardStack.removeAll()
        tab.noteID = id
        panes[activePane].tab = tab
        if let old { store.finishUntitledNote(old) }
    }

    /// Makes a pane the active one (when its note gets the keyboard, or it's clicked).
    func activate(pane id: NotePane.ID) {
        guard let index = panes.firstIndex(where: { $0.id == id }), index != activePane else { return }
        activePane = index
    }

    func paneIndex(_ id: NotePane.ID) -> Int? { panes.firstIndex { $0.id == id } }

    /// The notes open in tabs, side by side and left to right.
    var openNoteIDs: [Note.ID] { panes.flatMap { $0.tabs.compactMap(\.noteID) } }

    /// Opens a note (or a blank tab) in a new tab of a pane, the active one unless given.
    func newTab(noteID: Note.ID? = nil, inPane pane: Int? = nil) {
        if let noteID { store.noteOpened(noteID) }
        if let noteID, let (p, t) = location(of: noteID) {
            activePane = p
            panes[p].current = t
            return
        }
        let p = pane ?? activePane
        let insertAt = panes[p].current + 1
        panes[p].tabs.insert(NoteTab(noteID: noteID), at: insertAt)
        panes[p].current = insertAt
        activePane = p
    }

    /// Every tab in the window, in number order: the left side's, then the right's. A tab's
    /// number is its place here, plus one, so closing a tab moves the ones after it down.
    var numberedTabs: [NoteTab] { panes.flatMap(\.tabs) }

    /// The number of the tab a note is open in.
    func tabNumber(of id: Note.ID) -> Int? {
        numberedTabs.firstIndex { $0.noteID == id }.map { $0 + 1 }
    }

    /// The number of a tab.
    func tabNumber(ofTab id: NoteTab.ID) -> Int? {
        numberedTabs.firstIndex { $0.id == id }.map { $0 + 1 }
    }

    /// ⌥⌘1 to ⌥⌘8: goes to the tab with that number. ⌥⌘9 (nil): goes to the last tab.
    func goToTab(number: Int?) {
        let tabs = numberedTabs
        let index = number.map { $0 - 1 } ?? tabs.count - 1
        guard tabs.indices.contains(index), let (p, t) = location(ofTab: tabs[index].id) else { return NSSound.beep() }
        selectTab(t, inPane: p)
    }

    /// The tab shown before this one (the most recent with a note, if asked), for flipping
    /// between two. Any other tab, if none has been shown yet.
    func previousTab(withNote: Bool = false) -> NoteTab? {
        let current = panes[activePane].tab.id
        let tabs = numberedTabs.filter { $0.id != current && (!withNote || $0.noteID != nil) }
        return recentTabs.lazy.compactMap { id in tabs.first { $0.id == id } }.first ?? tabs.first
    }

    /// Goes to the tab a note is open in, wherever it is (unlike `selection`, which moves a
    /// note from behind the other side into this one).
    func goToTab(of id: Note.ID) {
        if let (p, t) = location(of: id) { selectTab(t, inPane: p) }
    }

    /// Closes the tab a note is open in.
    func closeTab(of id: Note.ID) {
        if let (p, t) = location(of: id) { closeTab(t, inPane: p) }
    }

    /// ⌃⌘T: a new tab (a start page) on the other side, splitting the window if needed.
    func newTabOnOtherSide() {
        if isSplit { newTab(inPane: 1 - activePane) } else { toggleSplit() }
    }

    func selectTab(_ tab: Int, inPane pane: Int) {
        guard panes.indices.contains(pane), panes[pane].tabs.indices.contains(tab) else { return }
        activePane = pane
        panes[pane].current = tab
        // Looked at again: it's among the notes had open lately (the start page's suggestions).
        if let id = panes[pane].tab.noteID { store.noteOpened(id) }
    }

    /// Moves to the next (+1) or previous (-1) tab in the active pane.
    func cycleTab(_ step: Int) {
        let count = panes[activePane].tabs.count
        guard count > 1 else { return NSSound.beep() }
        panes[activePane].current = (panes[activePane].current + step + count) % count
        if let id = panes[activePane].tab.noteID { store.noteOpened(id) }
    }

    /// Closes a tab (the active one unless given). The last tab of a side closes that side;
    /// the window's very last tab closes the window.
    func closeTab(_ tab: Int? = nil, inPane pane: Int? = nil) {
        let p = pane ?? activePane
        let t = tab ?? panes[p].current
        guard panes.indices.contains(p), panes[p].tabs.indices.contains(t) else { return }
        if let id = panes[p].tabs[t].noteID { store.finishUntitledNote(id) }
        // Kept for ⌘Z, while closing it is the last thing done.
        let closing = panes[p].tabs[t], wasSplit = isSplit
        defer { closedTab = ClosedTab(tab: closing, pane: p, index: t, wasSplit: wasSplit, panesAfter: panes, edits: edits) }
        if panes[p].tabs.count == 1 {
            if isSplit {
                panes.remove(at: p)
                activePane = 0
            } else {
                window?.performClose(nil)
            }
            return
        }
        panes[p].tabs.remove(at: t)
        if panes[p].current >= t, panes[p].current > 0 { panes[p].current -= 1 }
        activePane = p
    }

    // MARK: Reopening a closed tab

    /// The tab last closed, and the window as closing it left it.
    private struct ClosedTab {
        let tab: NoteTab
        let pane: Int
        let index: Int
        let wasSplit: Bool
        let panesAfter: [NotePane]
        let edits: Int
    }
    private var closedTab: ClosedTab?
    /// Counts edits to notes in this window, so ⌘Z only reopens a tab if nothing was typed since.
    private var edits = 0

    func noteEdited() { edits += 1 }

    /// Whether closing a tab was the last thing done in this window: nothing typed, and no
    /// tab opened, closed, moved or switched to, since.
    var canReopenClosedTab: Bool {
        guard let closedTab else { return false }
        return closedTab.panesAfter == panes && closedTab.edits == edits
    }

    /// ⌘Z straight after closing a tab: puts it back where it was, with its history.
    @discardableResult func reopenClosedTab() -> Bool {
        guard canReopenClosedTab, let closed = closedTab else { return false }
        closedTab = nil
        if closed.wasSplit, !isSplit {
            // Its side closed with it: the side comes back.
            let side = min(closed.pane, panes.count)
            panes.insert(NotePane(tabs: [closed.tab]), at: side)
            activePane = side
        } else {
            let p = min(closed.pane, panes.count - 1)
            let index = min(closed.index, panes[p].tabs.count)
            panes[p].tabs.insert(closed.tab, at: index)
            panes[p].current = index
            activePane = p
        }
        return true
    }

    /// ⌘Z: a field being typed in undoes its own typing. Otherwise, the last thing done here is
    /// undone: a tab closed, notes moved to the trash, or typing in the note being worked on;
    /// and once that note has nothing more to undo, notes moved to the trash before it. False if
    /// there's nothing.
    func undo() -> Bool {
        if reopenClosedTab() { return true }
        if let field = Self.fieldWithOwnUndo, field.undoManager?.canUndo == true { return false }
        if let undoableTrash, undoableTrash.edits == edits {
            undoableTrash.undo()
            return true
        }
        if let history = historyInUse, history.canUndo, let view = history.view {
            view.undo(nil)
            return true
        }
        guard let undoableTrash else { return false }
        undoableTrash.undo()
        return true
    }

    /// ⇧⌘Z, for the note being worked on.
    func redo() -> Bool {
        if let field = Self.fieldWithOwnUndo, field.undoManager?.canRedo == true { return false }
        guard let history = historyInUse, history.canRedo, let view = history.view else { return false }
        view.redo(nil)
        return true
    }

    /// The text field, or other text that isn't a note, being typed in.
    private static var fieldWithOwnUndo: NSTextView? {
        guard let text = NSApp.keyWindow?.firstResponder as? NSTextView, !(text.undoManager is NoteHistory) else { return nil }
        return text
    }

    /// The undo of the note with the keyboard, or else the one on the side being worked on.
    private var historyInUse: NoteHistory? {
        if let history = NSApp.keyWindow?.firstResponder?.undoManager as? NoteHistory { return history }
        guard panes.indices.contains(activePane), let note = panes[activePane].tab.noteID else { return nil }
        return store.undoHistories.showing(note, in: panes[activePane].id)
    }

    /// Closes one side of a split, with its tabs.
    func closePane(_ pane: Int) {
        guard isSplit, panes.indices.contains(pane) else { return }
        for tab in panes[pane].tabs { if let id = tab.noteID { store.finishUntitledNote(id) } }
        panes.remove(at: pane)
        activePane = 0
    }

    func closeOtherTabs(_ tab: Int, inPane pane: Int) {
        guard panes.indices.contains(pane), panes[pane].tabs.indices.contains(tab) else { return }
        for other in panes[pane].tabs.indices where other != tab {
            if let id = panes[pane].tabs[other].noteID { store.finishUntitledNote(id) }
        }
        panes[pane].tabs = [panes[pane].tabs[tab]]
        panes[pane].current = 0
    }

    /// ⇧⌘S: splits the window, with an empty side that gets the next note picked; or, when
    /// already split, puts every note back into one side's tabs.
    func toggleSplit() {
        if isSplit { mergeIntoTabs() } else {
            panes.append(NotePane())
            activePane = 1
        }
    }

    /// Ends the split, keeping both sides' notes as tabs of one.
    func mergeIntoTabs() {
        guard isSplit else { return }
        let activeTabID = panes[activePane].tab.id
        var tabs = panes[0].tabs + panes[1].tabs
        // Drop empty tabs, unless that would leave none.
        let filled = tabs.filter { $0.noteID != nil }
        if !filled.isEmpty { tabs = filled }
        var merged = NotePane(tabs: tabs)
        merged.current = tabs.firstIndex { $0.id == activeTabID } ?? 0
        panes = [merged]
        activePane = 0
    }

    /// Moves a tab to the other side, splitting the window if it isn't already.
    func moveTabToOtherSide(_ tab: Int? = nil, inPane pane: Int? = nil) {
        let p = pane ?? activePane
        let t = tab ?? panes[p].current
        guard panes.indices.contains(p), panes[p].tabs.indices.contains(t) else { return }
        let moving = panes[p].tabs[t]
        if !isSplit {
            guard panes[0].tabs.count > 1 else { return NSSound.beep() } // Nothing would be left.
            panes[0].tabs.remove(at: t)
            panes[0].current = min(panes[0].current, panes[0].tabs.count - 1)
            panes.append(NotePane(tabs: [moving]))
            activePane = 1
            return
        }
        let other = 1 - p
        panes[p].tabs.remove(at: t)
        // Fill an empty tab on the other side rather than adding beside it.
        if panes[other].tab.noteID == nil {
            panes[other].tab = moving
        } else {
            panes[other].tabs.insert(moving, at: panes[other].current + 1)
            panes[other].current += 1
        }
        if panes[p].tabs.isEmpty {
            panes.remove(at: p)
            activePane = 0
        } else {
            panes[p].current = min(panes[p].current, panes[p].tabs.count - 1)
            activePane = other
        }
    }

    // MARK: Dragging tabs

    /// Where a tab is, by its ID.
    func location(ofTab id: NoteTab.ID) -> (pane: Int, tab: Int)? {
        for p in panes.indices {
            if let t = panes[p].tabs.firstIndex(where: { $0.id == id }) { return (p, t) }
        }
        return nil
    }

    /// Whether a dragged tab can make a split: only when the window isn't split yet.
    func canSplit(withTab id: NoteTab.ID) -> Bool {
        !isSplit && location(ofTab: id) != nil
    }

    /// A tab dropped on one half of an unsplit window's page: splits the window, with the
    /// tab alone on that side. If it was the only tab, the other side gets an empty one (a
    /// start page), as with ⇧⌘S.
    func split(withTab id: NoteTab.ID, onLeading: Bool) {
        guard canSplit(withTab: id), let (_, t) = location(ofTab: id) else { return }
        var source = panes[0]
        let moving = Self.remove(t, from: &source)
        if source.tabs.isEmpty { source = NotePane() }
        let side = NotePane(tabs: [moving])
        panes = onLeading ? [side, source] : [source, side]
        activePane = onLeading ? 0 : 1
    }

    /// A tab dropped among a side's tabs (`at` counts the tabs there before the drop). A side
    /// left with no tabs closes. It becomes the side's current tab unless `selects` is false
    /// and it stays on the same side (reordering in the tab menu doesn't change the note shown).
    func moveTab(_ id: NoteTab.ID, toPane target: Int, at index: Int, selects: Bool = true) {
        guard let (p, t) = location(ofTab: id), panes.indices.contains(target) else { return }
        var panes = panes
        let showing = panes[target].tab.id
        let moving = Self.remove(t, from: &panes[p])
        // The tab's own removal shifts the places after it along by one.
        let dest = min(p == target && index > t ? index - 1 : index, panes[target].tabs.count)
        panes[target].tabs.insert(moving, at: dest)
        panes[target].current = !selects && p == target ? panes[target].tabs.firstIndex { $0.id == showing } ?? dest : dest
        commitMove(panes, target: target)
    }

    /// A tab dropped on the other side's page: it becomes that side's current tab, taking
    /// the place of an empty one.
    func moveTab(_ id: NoteTab.ID, intoPane target: Int) {
        guard let (p, t) = location(ofTab: id), p != target, panes.indices.contains(target) else { return }
        var panes = panes
        let moving = Self.remove(t, from: &panes[p])
        if panes[target].tab.noteID == nil {
            panes[target].tab = moving
        } else {
            panes[target].tabs.insert(moving, at: panes[target].current + 1)
            panes[target].current += 1
        }
        commitMove(panes, target: target)
    }

    /// Takes a tab out of a pane, keeping the pane's current tab where it was (or its
    /// neighbour, if it was the one taken). May leave the pane without tabs.
    private static func remove(_ t: Int, from pane: inout NotePane) -> NoteTab {
        let tab = pane.tabs.remove(at: t)
        if pane.current > t { pane.current -= 1 }
        pane.current = max(0, min(pane.current, pane.tabs.count - 1))
        return tab
    }

    /// Shows the panes after a move in one go, closing a side left without tabs.
    private func commitMove(_ moved: [NotePane], target: Int) {
        var moved = moved
        var target = target
        if let empty = moved.firstIndex(where: { $0.tabs.isEmpty }) {
            moved.remove(at: empty)
            if empty < target { target -= 1 }
        }
        panes = moved
        activePane = target
    }

    /// Opens a note on the other side (splitting the window first if needed).
    func openToTheSide(_ id: Note.ID) {
        if let (p, t) = location(of: id) {
            activePane = p
            panes[p].current = t
            return
        }
        if !isSplit { panes.append(NotePane()) }
        activePane = 1 - activePane
        show(id)
    }

    /// Set when a note is picked in the list, so its editor leaves the keyboard there.
    private var keepsListFocus = false

    /// Opens a note picked in the list, leaving the keyboard in the list.
    func selectFromList(_ id: Note.ID) {
        guard selection != id else { return }
        keepsListFocus = true
        selection = id
    }

    /// A new note without a title, whose title takes the keyboard as it opens, rather than
    /// its text: set as it's made, and taken by its title field.
    var namingNoteID: Note.ID?

    /// Whether the editor opening now should leave the keyboard in the list (asked once).
    func consumeListFocus() -> Bool {
        defer { keepsListFocus = false }
        return keepsListFocus
    }

    // MARK: History

    /// The active tab's history, for the Back and Forward menu items.
    var backStack: [Note.ID] { panes[activePane].tab.backStack }
    var forwardStack: [Note.ID] { panes[activePane].tab.forwardStack }

    /// Whether a side's current tab has a note to go back (or forward) to: one that still
    /// exists and isn't the one showing. The arrows are off otherwise.
    func canTravel(back: Bool, inPane pane: Int) -> Bool {
        guard panes.indices.contains(pane) else { return false }
        let tab = panes[pane].tab
        let stack = back ? tab.backStack : tab.forwardStack
        return stack.contains { id in id != tab.noteID && canShow(id) }
    }

    /// A note moved or was renamed (perhaps from another window): keep showing it.
    @objc private func noteMoved(_ notification: Notification) {
        guard let old = notification.userInfo?["old"] as? String, let new = notification.userInfo?["new"] as? String else { return }
        for p in panes.indices {
            for t in panes[p].tabs.indices {
                var tab = panes[p].tabs[t]
                if tab.noteID == old { tab.noteID = new }
                tab.backStack = tab.backStack.map { $0 == old ? new : $0 }
                tab.forwardStack = tab.forwardStack.map { $0 == old ? new : $0 }
                panes[p].tabs[t] = tab
            }
        }
    }

    /// A folder moved: if this window is showing it (or a folder inside it), follow it.
    @objc private func folderMoved(_ notification: Notification) {
        guard let old = notification.userInfo?["old"] as? String, let new = notification.userInfo?["new"] as? String,
              case .folder(let shown) = place, shown == old || shown.hasPrefix(old + "/") else { return }
        place = .folder(new + shown.dropFirst(old.count))
    }

    @objc private func vaultOpened() {
        panes = [NotePane()]
        activePane = 0
        noteFilter = ""
        filterTokens = []
        place = .allNotes
    }

    @objc private func appWillTerminate() {
        for pane in panes { for tab in pane.tabs { if let id = tab.noteID { store.finishUntitledNote(id) } } }
    }

    func goBack() { travel(back: true) }
    func goForward() { travel(back: false) }

    /// Back or forward in one side's current tab (from its bar's arrows).
    func travel(back: Bool, inPane pane: Int) {
        guard panes.indices.contains(pane) else { return }
        activePane = pane
        travel(back: back)
    }

    /// Goes back (or forward) in the active tab's own history. A note is open in at most one
    /// tab, so if the note gone back to is open in another tab, it moves here, and that tab
    /// goes back a step itself (or, with nothing to go back to, becomes a start page).
    private func travel(back: Bool) {
        var panes = panes
        var tab = panes[activePane].tab
        while let id = back ? tab.backStack.popLast() : tab.forwardStack.popLast() {
            // Skip notes deleted since, and the one already showing.
            guard id != tab.noteID, canShow(id) else { continue }
            if let current = tab.noteID {
                if back { tab.forwardStack.append(current) } else { tab.backStack.append(current) }
            }
            if let (p, t) = location(of: id), !(p == activePane && t == panes[p].current) {
                var other = panes[p].tabs[t]
                other.noteID = nil
                while let previous = other.backStack.popLast() {
                    if previous != id, canShow(previous), location(of: previous) == nil, previous != tab.noteID {
                        other.noteID = previous
                        break
                    }
                }
                panes[p].tabs[t] = other
            }
            let old = tab.noteID
            tab.noteID = id
            panes[activePane].tab = tab
            self.panes = panes
            if let old { store.finishUntitledNote(old) }
            return
        }
        // Nothing (left) to go to: keep the stacks as tidied, and say so.
        panes[activePane].tab = tab
        self.panes = panes
        NSSound.beep()
    }

    /// Creates an untitled note in the folder being browsed (or the vault root) and opens it.
    /// `text` is what it starts with; with none given, it's what the folder starts notes with.
    func createNote(text: String? = nil, titled title: String? = nil) {
        var folder = ""
        if case .folder(let path) = place { folder = path }
        // In a saved filter: made to be found by it, as far as a new note can be.
        if case .saved(let id) = place, let saved = store.savedFilter(id), text == nil, title == nil {
            var list = FilterText.newNoteList(terms: saved.terms, folder: saved.folder ?? "")
            list.conditions = list.conditions.map { condition in
                let name = store.propertySummaries.first { $0.id == condition.subject.lowercased() }?.name ?? condition.subject
                return ListCondition(name, .is, store.writtenValue(condition.value, of: name))
            }
            return createNote(for: list)
        }
        createNote(text: text, titled: title, inFolder: folder)
    }

    /// Creates a note in a folder ("" for the vault root) and opens it, its name to type.
    /// Given no text, it starts from the folder's template, if it has one.
    func createNote(text: String? = nil, titled title: String? = nil, inFolder folder: String) {
        guard let id = store.createNote(text: text ?? store.startingText(inFolder: folder, titled: title), titled: title,
                                        inFolder: folder, fromFolderTemplate: text == nil) else { return }
        if title == nil { namingNoteID = id }
        // A new tab, unless this one is empty, and templates on offer until typing starts.
        freshNoteID = id
        if selection == nil { selection = id } else { newTab(noteID: id) }
    }

    /// Creates a list and opens it, its filters showing, to narrow it down from there: of a
    /// place's notes (a folder, tag, type or property value), named after it, or with no
    /// place given, of the one being browsed.
    func createList(of given: SidebarPlace? = nil) {
        let place = given ?? self.place
        var list = ListDefinition()
        switch place {
        case .folder(let path) where !path.isEmpty: list.folders = [path]
        case .tag(let tag): list.tags = [tag]
        case .kind(let property, let value), .propertyValue(let property, let value):
            list.conditions = [ListCondition(property, .is, value)]
        default: break
        }
        var properties = list.properties
        // A list of every note still needs its key, empty, to be a list.
        if properties.isEmpty { properties = [(ListDefinition.Key.conditions, [], true)] }
        let text = "---\n" + properties.map { Frontmatter.yaml(key: $0.key, values: $0.values, isList: $0.isList) }.joined() + "---\n"
        // In sentence case, whatever the tag's or value's own spelling: "Book list".
        let title = given.map { place -> String in let name = self.title(for: place); return name.prefix(1).uppercased() + name.dropFirst() + " list" }
        createNote(text: text, titled: title)
        freshNoteID = nil // A list, not a note waiting for a template.
        listOpeningFilters = selection
    }

    /// A list just made, whose filters open as it shows.
    @Published var listOpeningFilters: Note.ID?

    /// Opens today's daily note, creating it if needed.
    func openTodaysNote() {
        if let id = store.todaysNote() { selection = id }
    }

    /// Applies a template, filled in, to this window's note: its properties merged into the
    /// note's, its body at the cursor.
    func applyTemplate(at url: URL) {
        guard let id = selection else { return NSSound.beep() }
        applyTemplate(at: url, to: id)
    }

    /// Applies a template to any note: in its editor if it's open (at the cursor, one step to
    /// undo), otherwise to its file, its body at the top (see `Templates.applied`).
    func applyTemplate(at url: URL, to id: Note.ID) {
        guard let note = note(id), let template = try? NoteReader.read(contentsOf: url) else { return NSSound.beep() }
        let text = Templates.render(template, title: note.title, settings: settings)
        if EditorSession.editing(id) != nil {
            NotificationCenter.default.post(name: .pointApplyTemplate, object: self, userInfo: ["text": text, "noteID": id])
        } else {
            store.applyTemplate(text, toClosed: note)
        }
    }

    // MARK: Links

    /// Where a followed link opens, relative to the pane it was clicked in.
    enum LinkDestination { case here, newTab, otherSide }

    /// Follows a clicked link: notes open in the pane (missing ones are created, as in
    /// Obsidian), in a new tab, or on the other side; web addresses open in the browser.
    /// Opens a note scrolled to a place in it, selected (a link or mention found there).
    func open(_ id: Note.ID, revealing range: NSRange) {
        EditorSession.reveal(range, in: id)
        selection = id
    }

    /// Opens a note from one in a pane: there, in a new tab, or on the other side.
    func open(_ id: Note.ID, inPane paneID: NotePane.ID, as destination: LinkDestination) {
        if let pane = paneIndex(paneID) { activePane = pane }
        switch destination {
        case .here: selection = id
        case .newTab: newTab(noteID: id)
        case .otherSide: openToTheSide(id)
        }
    }

    func open(_ link: LinkTarget, from sourceID: Note.ID, inPane paneID: NotePane.ID, as destination: LinkDestination = .here) {
        let resolver = LinkResolver(notes: notes)
        func show(_ id: Note.ID) { open(id, inPane: paneID, as: destination) }
        // An image (its caption, under it, or a link to it) opens in the image's viewer. One
        // that isn't in the vault is never made a note.
        let imageTarget: String? = switch link {
        case .note(let target): target.split(separator: "|", maxSplits: 1).first.map(String.init)
        case .file(let destination): destination.removingPercentEncoding ?? destination
        default: nil
        }
        if let imageTarget, VaultImages.isImage((imageTarget as NSString).lastPathComponent) {
            if let image = store.resolveImage(imageTarget, from: sourceID) { show(image.path) } else { NSSound.beep() }
            return
        }
        switch link {
        case .note(let target):
            if let note = resolver.resolve(wikiTarget: target, from: sourceID) {
                show(note.id)
            } else if let person = store.personNames[TopicTree.name(in: "[[\(target)]]").lowercased()] {
                // A person with no note has a page all the same: no empty note is made.
                show(store.opened(Subject.person(person).pageID))
            } else if let id = store.createLinkedNote(named: target) {
                show(id)
            } else {
                NSSound.beep()
            }
        case .file(let destination):
            if let note = resolver.resolve(markdownDestination: destination, from: sourceID) {
                show(note.id)
            } else {
                NSSound.beep()
            }
        case .web(let url):
            if LinkTarget.opensWithoutAsking(url) || Self.confirmOpening(url) { NSWorkspace.shared.open(url) }
        case .tag(let tag):
            show(pageID(ofTag: tag))
        }
    }

    // MARK: Sheets

    /// The note being renamed, moved or tagged, while that sheet is showing.
    @Published var renaming: Note?
    /// A property, value or tag being renamed across the vault, while that sheet is showing.
    @Published var renamingAcrossVault: VaultStore.VaultRename?
    /// A change to the tags' tree asked for from a menu, to choose a tag for.
    @Published var editingTopics: TopicEdit?
    /// The note (or tag's page) a description is being added to, from its menu.
    @Published var describing: Note.ID?
    /// Whether the sheet listing the images no note shows is up.
    @Published var isShowingUnusedImages = false
    /// Where a new folder is being made, while the New Folder sheet is showing.
    @Published var creatingFolder: FolderRequest?

    struct FolderRequest: Identifiable {
        /// The folder it goes in ("" for the vault root).
        let parent: String
        var id: String { parent }
    }

    /// Asks for a new folder's name. It goes in `parent`, or the folder being browsed.
    func newFolder(in parent: String? = nil) {
        var folder = ""
        if case .folder(let path) = place { folder = path }
        creatingFolder = FolderRequest(parent: parent ?? folder)
    }

    /// Makes the folder and browses into it, so ⌘N then puts a note there.
    func createFolder(named name: String, in parent: String) {
        guard let path = store.createFolder(named: name, in: parent) else { return }
        browse(.folder(path))
    }
    /// The notes Move to Folder is asking where to put.
    @Published var moving: NotesToMove?
    @Published var tagging: Note?
    /// Whether the New Note from Template sheet is showing.
    @Published var isCreatingFromTemplate = false
    /// The note whose earlier versions are showing.
    @Published var showingVersions: Note?

    /// Shows a note's earlier versions, over the note itself.
    func showVersions(of note: Note) {
        if EditorSession.editing(note.id) == nil { selection = note.id }
        showingVersions = note
    }

    /// A new note of a kind, from one of its templates (its first, if not given), in the
    /// kind's folder (the vault root, if it has none), with `type` set to the kind.
    func createNote(kind: NoteKinds.Kind, template url: URL? = nil) {
        let url = url ?? store.templates(of: kind).first?.url
        let template = url.flatMap { try? NoteReader.read(contentsOf: $0) } ?? ""
        let text = store.kinds.text(for: kind, from: Templates.render(template, title: "", settings: settings))
        guard let id = store.createNote(text: text, inFolder: kind.folder ?? "") else { return NSSound.beep() }
        namingNoteID = id
        freshNoteID = nil
        if selection == nil { selection = id } else { newTab(noteID: id) }
    }

    /// A new note made to be in a list (see `ListNewNote`): in its folder, of its kind, from the
    /// kind's template that fits it best, with the values it asks for. Opened as New note opens
    /// one, its title to type; if it won't be in the list yet, a notice says what it needs.
    func createNote(for list: ListDefinition) {
        let new = ListNewNote(list: list, kinds: store.kinds)
        var rendered = ""
        if let kind = new.kind {
            let texts = store.templates(of: kind).map { (try? NoteReader.read(contentsOf: $0.url)) ?? "" }
            if let best = new.bestTemplate(among: texts) { rendered = Templates.render(texts[best], title: "", settings: settings) }
        }
        let text = new.text(from: rendered, kinds: store.kinds) { store.propertyTypes.type(forKey: $0) == .list }
        guard let id = store.createNote(text: text, inFolder: new.folder) else { return NSSound.beep() }
        namingNoteID = id
        freshNoteID = nil
        if selection == nil { selection = id } else { newTab(noteID: id) }
        if let needed = ListNewNote.unmet(list, text: text, folder: new.folder).first {
            store.vaultChangeNotice = .init(text: "Not in this list yet: it needs “\(needed.written)”", canUndo: false,
                                            symbol: "info.circle", isWarning: true)
        }
    }

    /// A new note that starts as a template, filled in (with the name given, if any, as its
    /// title), in the folder being browsed.
    func createNote(fromTemplate url: URL, titled title: String?) {
        guard let template = try? NoteReader.read(contentsOf: url) else { return NSSound.beep() }
        let name = title.map(NoteFiles.sanitizedTitle).flatMap { $0.isEmpty ? nil : $0 }
        createNote(text: Templates.render(template, title: name ?? "", settings: settings), titled: name)
        // Started from a template already: no offer of templates.
        freshNoteID = nil
    }
    /// The keyboard shortcuts sheet (⌘/).
    @Published var isShowingShortcuts = false

    // MARK: Links to notes

    /// The side of the window with its margin over the note, where there's no room for it beside
    /// the text (see `MarginOverNote`).
    @Published var marginOverNote: NotePane.ID?
    /// The sides with room for the margin beside the text, as each says (see `PaneView`).
    var sidesWithMarginRoom: Set<NotePane.ID> = []

    /// In a split, the sides showing the margin beside their text: each has its own, so showing
    /// it on one leaves the other as it was. A note on its own goes by `VaultStore.showsMargin`.
    @Published private var splitMargins: Set<NotePane.ID> = [] {
        didSet { if splitMargins != oldValue { saveWindowState() } }
    }

    /// Whether a side shows the margin beside its text, where it has room.
    func showsMargin(inPane pane: NotePane.ID) -> Bool { isSplit ? splitMargins.contains(pane) : store.showsMargin }

    /// Whether the margin shows, beside the note being worked on or over it: what the menus say.
    var isMarginVisible: Bool {
        let side = panes[activePane].id
        return sidesWithMarginRoom.contains(side) ? showsMargin(inPane: side) : marginOverNote == side
    }

    /// Shows or hides a side's margin: beside its text, or over it where there's no room.
    func toggleMargin(inPane pane: NotePane.ID? = nil) {
        let side = pane ?? panes[activePane].id
        if sidesWithMarginRoom.contains(side) {
            guard isSplit else { return store.showsMargin.toggle() }
            splitMargins.formSymmetricDifference([side])
            return
        }
        marginOverNote = marginOverNote == side ? nil : side
    }

    /// Each note's links, shared by its editor and its margin, so they're
    /// asked for once. The last few notes' are kept, for going back and forth.
    func connections(for note: Note) -> Connections {
        if let found = connectionsCache[note.id], found.note.name == note.name { return found }
        let made = Connections(note: note, model: self)
        connectionsCache[note.id] = made
        connectionsOrder.removeAll { $0 == note.id }
        connectionsOrder.append(note.id)
        while connectionsOrder.count > 12 { connectionsCache[connectionsOrder.removeFirst()] = nil }
        return made
    }
    private var connectionsCache: [Note.ID: Connections] = [:]
    private var connectionsOrder: [Note.ID] = []

    // MARK: Window

    /// Whether the sidebar is showing (⌘S hides and shows it).
    /// Remembered, so new windows open the way the last one was left: hiding the sidebar
    /// is how Point becomes a single, compact note.
    @Published var showsNoteList = UserDefaults.standard.object(forKey: "showsNoteList") == nil || UserDefaults.standard.bool(forKey: "showsNoteList") {
        didSet {
            UserDefaults.standard.set(showsNoteList, forKey: "showsNoteList")
            updateSidebarButton()
            lastToggleWasAutomatic = isAutoToggling
            if !isAutoToggling { sidebarAutoHidden = false } // Shown or hidden by hand.
            // Laid out for the width it will open to, before it's laid out for the change.
            if showsNoteList, !isAutoToggling { layOutSidebarForShowing() }
            // Sliding from now, before anything is laid out for the change (the split view says
            // when it has finished; in case it doesn't animate at all, not for long).
            if !isAutoToggling {
                sidebarSlide.isSliding = true
                slideToggles += 1
                let toggle = slideToggles
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
                    // Only for this toggle: not one made since, which may be sliding now.
                    guard let self, self.slideToggles == toggle, !self.sidebarSplit.isResizing else { return }
                    self.sidebarSlide.isSliding = false
                }
            }
        }
    }

    // MARK: Search

    /// Whether the command palette is showing.
    @Published var isPaletteShown = false {
        didSet {
            if !isPaletteShown { endTabSwitch() }
        }
    }
    /// Whether the palette searches and runs commands (Search Vault, ⌘E) or browses folders and
    /// tags (Browse Folders), and so on.
    @Published var paletteMode = PaletteMode.search
    /// Text to start the palette with, such as a tag clicked in a note.
    @Published var paletteSeed: String?
    /// Where browsing in the palette was left, and the note last opened from it, to start
    /// there next time.
    var browsePlace: SidebarPlace = .allNotes
    var browseNote: Note.ID?
    /// Search Vault or Browse Folders chosen while a start page is showing: the page switches
    /// to that mode.
    @Published private(set) var startPageRequest: (mode: PaletteMode, count: Int) = (.search, 0)

    /// Searching and commands (Search Vault, ⌘E), only commands (Run Command), browsing folders and tags (Browse Folders),
    /// only the open tabs (⌃Tab), or the folders to move the note to (Move Note).
    enum PaletteMode { case search, commands, browse, tabs, moveNote, applyTemplate }
    /// ⌃Tab pressed again while the tabs palette shows: it moves to the next tab down.
    @Published private(set) var paletteCycleRequest = 0
    /// The keys let go while the tabs palette shows: it goes to the tab highlighted.
    @Published private(set) var paletteCommitRequest = 0
    /// ⌃Tab presses before the tabs palette appeared, for it to move down by as it does.
    var tabSwitchSteps = 0
    /// The keys being held to switch tabs (⌃, unless Settings changed it), as with ⌘Tab.
    private var tabSwitchKeys: NSEvent.ModifierFlags = []
    private var tabSwitchMonitor: Any?
    /// How long ⌃Tab is held before the palette appears: let go sooner, and it just flips to
    /// the tab before, with nothing shown.
    private static let tabSwitchDelay = 0.12

    var isHoldingTabSwitch: Bool { !tabSwitchKeys.isEmpty }

    /// ⌃Tab with ⌃ held: letting go of it goes to the tab chosen.
    func beginTabSwitch(holding keys: NSEvent.ModifierFlags) {
        tabSwitchKeys = keys
        tabSwitchMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let flags = event.modifierFlags
            MainActor.assumeIsolated { self?.tabSwitchKeysChanged(flags) }
            return event
        }
        if isPaletteShown { return showTabSwitcher() }
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.tabSwitchDelay) { [weak self] in
            if self?.isHoldingTabSwitch == true { self?.showTabSwitcher() }
        }
    }

    func tabSwitchKeysChanged(_ flags: NSEvent.ModifierFlags) {
        guard isHoldingTabSwitch, flags.isDisjoint(with: tabSwitchKeys) else { return }
        let isShown = isPaletteShown && paletteMode == .tabs
        endTabSwitch()
        if isShown {
            paletteCommitRequest += 1
        } else if let tab = previousTab(), let (p, t) = location(ofTab: tab.id) {
            selectTab(t, inPane: p)
        } else {
            NSSound.beep()
        }
    }

    private func showTabSwitcher() {
        paletteMode = .tabs
        isPaletteShown = true
    }

    private func endTabSwitch() {
        tabSwitchKeys = []
        if let tabSwitchMonitor { NSEvent.removeMonitor(tabSwitchMonitor) }
        tabSwitchMonitor = nil
    }

    /// The palette, listing folders to move the note to.
    /// The palette, listing templates to apply to the note.
    func applyTemplateInPalette() {
        guard selectedNote != nil else { return NSSound.beep() }
        paletteMode = .applyTemplate
        isPaletteShown = true
    }

    func moveNoteInPalette() {
        guard selectedNote != nil else { return NSSound.beep() }
        paletteMode = .moveNote
        isPaletteShown = true
    }

    /// Shows the palette in a mode, or hides it if it's already showing that.
    func togglePalette(_ mode: PaletteMode) {
        if mode == .tabs {
            if isPaletteShown && paletteMode == .tabs {
                paletteCycleRequest += 1
            } else if isHoldingTabSwitch {
                // Pressed again before the palette appeared.
                tabSwitchSteps += 1
                showTabSwitcher()
            } else if openNoteIDs.isEmpty {
                NSSound.beep()
            } else {
                // From the menu or the palette, nothing is held: it stays open to type in.
                let held = NSEvent.modifierFlags.intersection([.command, .control, .option, .shift])
                if held.isEmpty { showTabSwitcher() } else { beginTabSwitch(holding: held) }
            }
            return
        }
        // On a start page, Search Vault and Browse Folders switch the page itself between
        // searching and browsing, rather than opening a palette on top of it. Run Command has no page.
        if selection == nil, !isPaletteShown, mode != .commands {
            startPageRequest = (mode, startPageRequest.count + 1)
            return
        }
        if isPaletteShown && paletteMode == mode {
            isPaletteShown = false
        } else {
            paletteMode = mode
            isPaletteShown = true
        }
    }
    /// Incremented to ask the sidebar's filter field to take focus.
    @Published private(set) var searchFocusRequest = 0

    /// Puts the cursor in the sidebar's filter field, showing the sidebar if it's hidden.
    func focusSearch() {
        if browsingStyle == .twoColumns, Self.filtersAtTop { setFilterTools(shown: true) }
        let wasHidden = !showsNoteList
        searchFocusRequest += 1
        // Asked again once the sidebar has slid in: a field on its way in doesn't take the keyboard.
        if wasHidden { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in self?.searchFocusRequest += 1 } }
    }

    /// Whether the two-column list's filters show, pinned under its top bar: the search
    /// field, and under it a row of chips. Hidden, what's filtering stays, and the
    /// bar's button is coloured. Its own object, watched by the notes column and its bar alone: a change
    /// here doesn't redraw the rest of the window, as one published by the model would.
    let filterTools = FilterToolsState()

    /// How many notes the two-column list shows (see `ListCountState`).
    let listCount = ListCountState()

    var showsFilterTools: Bool { filterTools.isShown }

    /// Shows or hides the row of filters, with the search field, sliding down or up: kept for
    /// next time.
    func setFilterTools(shown: Bool) {
        guard shown != showsFilterTools else { return }
        withAnimation(.easeInOut(duration: Self.filterToolsDuration)) {
            filterTools.isShown = shown
        }
    }

    /// Whether the two-column list's filter is at its top, behind the bar's button (unless
    /// `-filterAtTop NO` puts it back at the foot, always showing, to compare).
    static var filtersAtTop: Bool { UserDefaults.standard.object(forKey: "filterAtTop") as? Bool ?? true }

    /// How long the tools take to slide, and the list with them.
    static let filterToolsDuration: TimeInterval = 0.25

    /// Shows a folder (clicked in a side's path): in the sidebar if it's showing, otherwise in
    /// the palette, browsing it, with the note open there highlighted.
    func reveal(folder path: String) {
        if showsNoteList {
            browse(.folder(path))
            return
        }
        browseInPalette(.folder(path))
    }

    /// Opens the palette browsing `place`, the note being viewed highlighted if it's there.
    func browseInPalette(_ place: SidebarPlace) {
        browsePlace = place
        browseNote = nil
        isPaletteShown = false
        DispatchQueue.main.async { [weak self] in
            self?.paletteMode = .browse
            self?.isPaletteShown = true
        }
    }

    /// Opens a tag's page, for example picked in the palette.
    func search(tag: String) { openTag(tag) }

    // MARK: Browsing folders and tags

    /// Where the sidebar is: the top level, a folder or a tag.
    @Published var place: SidebarPlace = .allNotes {
        didSet { saveWindowState() }
    }

    /// What's typed in the sidebar's filter field: only what's listed whose name contains it
    /// stays (in two columns, the notes). Cleared on going to another place. Searching the
    /// whole vault is the palette's (⌘E). Kept in `filterTools`, watched by the list alone, so
    /// a keystroke doesn't redraw the rest of the window.
    var noteFilter: String {
        get { filterTools.text }
        set { if newValue != filterTools.text { filterTools.text = newValue } }
    }

    // MARK: Filter terms

    /// The terms in the filter field shown as tokens, each as written (`#work`,
    /// `topics:"service design"`, `-in:Archive`), before what's typed (`noteFilter`).
    /// Cleared, as the text is, on going to another place. In `filterTools`, as the text is.
    var filterTokens: [String] {
        get { filterTools.tokens }
        set {
            // `all:topics` goes with the last of the topics it was about.
            let kept = newValue.filter { term in
                guard let property = FilterText.propertyMatchingAll(term) else { return true }
                return newValue.contains { property == "tags" ? $0.hasPrefix("#") : FilterText.reading($0)?.property == property }
            }
            if kept != filterTools.tokens { filterTools.tokens = kept }
        }
    }

    /// Whether the vault has a property by this name (any case).
    func isProperty(_ name: String) -> Bool {
        store.isProperty(name)
    }

    /// The filter field, tokens and typed text, read: plain words for titles, and terms for
    /// what else notes must be. Read once until it, or the vault's properties, change.
    var filterText: FilterText {
        let text = (filterTokens + [noteFilter]).joined(separator: " ")
        let version = store.listVersion
        if let cached = filterTextCache, cached.text == text, cached.version == version { return cached.filter }
        let filter = store.filter(text)
        filterTextCache = (text, version, filter)
        return filter
    }

    private var filterTextCache: (text: String, version: Int, filter: FilterText)?

    /// Whether anything filters the list: tokens or text.
    var isFiltering: Bool { !filterTokens.isEmpty || !noteFilter.trimmingCharacters(in: .whitespaces).isEmpty }

    /// Adds a term as a token, unless it's there already; its opposite (`#work` for `-#work`)
    /// gives way to it.
    func addFilterToken(_ term: String) {
        filterTokens.removeAll { $0.lowercased() == FilterText.toggled(term).lowercased() }
        if !hasFilterToken(term) { filterTokens.append(term) }
    }

    /// Whether this term is a token already, whatever its case (`topics:design` is `topics:Design`).
    func hasFilterToken(_ term: String) -> Bool {
        filterTokens.contains { $0.lowercased() == term.lowercased() }
    }

    /// Adds a term, or takes it away if it's there: for the filter menu.
    func toggleFilterToken(_ term: String) {
        if hasFilterToken(term) { filterTokens.removeAll { $0.lowercased() == term.lowercased() } } else { addFilterToken(term) }
    }

    /// Takes the terms typed so far out of the text, as tokens: each once it's finished (a
    /// space after it, or Return when `finished`).
    func takeTypedTerms(finished: Bool = false) {
        let split = FilterText.splitting(noteFilter, finished: finished) { self.isProperty($0) }
        guard !split.terms.isEmpty else { return }
        split.terms.forEach(addFilterToken)
        noteFilter = split.rest
    }

    /// Makes a token of the words typed (Return), to type more to look for with them. False if
    /// there are none.
    func takeTypedWords() -> Bool {
        guard let term = FilterText.term(words: noteFilter) else { return false }
        addFilterToken(term)
        noteFilter = ""
        return true
    }

    /// Clears the field: tokens and text.
    func clearFilter() {
        filterTokens = []
        noteFilter = ""
    }

    /// How many things filter the list: each term, Only Unread, and any words typed.
    var appliedFilterCount: Int {
        filterTokens.count { FilterText.propertyMatchingAll($0) == nil } + (showsOnlyUnread ? 1 : 0) + (noteFilter.trimmingCharacters(in: .whitespaces).isEmpty ? 0 : 1)
    }

    /// Whether Clear has anything to do: in a saved filter, only once it's been changed.
    var canClearFilters: Bool { place.isSaved ? savedFilterChanged : isFiltering || showsOnlyUnread }

    /// Takes every filter away, Only Unread included; a saved filter goes back to how it was saved.
    func clearAllFilters() {
        if case .saved(let id) = place {
            noteFilter = ""
            filterTokens = store.savedFilter(id)?.terms ?? []
            return
        }
        clearFilter()
        if showsOnlyUnread { toggleOnlyUnread() }
    }

    /// The tags and values the notes here have, to suggest and offer: from the index, in
    /// the background, worked out again when the index or the place changes. Nil until the
    /// first answer.
    var filterFacets: FilterFacets? {
        // Asked again when the notes here change in number, as when they first load, as well
        // as when the index does.
        let place = place, scope = filterScope
        let key = place.key + "|" + String(scope.count), generation = store.indexGeneration
        let asking = key + "|" + String(generation)
        if facetsCache?.key != key || facetsCache?.generation != generation, let index = store.index, runningFacets != asking {
            runningFacets = asking
            // Every note: asked without naming them all.
            let ids = scope.count == notes.count ? nil : scope.map(\.id)
            Task {
                let started = Date()
                let facets = try? await index.facets(of: ids)
                Trace.mark("facets \(key): \(scope.count) notes in \(Int(Date().timeIntervalSince(started) * 1000)) ms")
                guard let facets, runningFacets == asking else { return }
                runningFacets = nil
                // The last answer stands for another place until its own comes.
                facetsCache = (key, generation, facets)
                if self.place == place { pickFilters(from: facets, among: scope.count) }
                objectWillChange.send()
            }
        }
        return facetsCache?.facets
    }

    private var facetsCache: (key: String, generation: Int, facets: FilterFacets)?
    private var runningFacets: String?

    /// What the filter field offers for the word being typed: values, tags, properties and
    /// times that match it, among the notes here. Picking one turns the word into its token.
    struct FilterSuggestion: Identifiable, Equatable {
        var term: String
        var label: String
        var symbol: String
        var count: Int?
        /// Filtering already: shown ticked, and picked again, taken away.
        var isPicked = false
        /// How many of the words typed it stands for, which go once it's picked.
        var words = 1
        var id: String { term }
    }

    func filterSuggestions(limit: Int = 8) -> [FilterSuggestion] {
        // (Finding a tag, the list below is what's found.)
        if listsArrangedTags { return [] }
        let text = noteFilter
        // In the field at the top with nothing typed: what's most used of each filter offered.
        if text.isEmpty, browsingStyle == .twoColumns, Self.filtersAtTop { return startingSuggestions(limit: limit) }
        let word = FilterText.tokens(text).last ?? ""
        let phrases = FilterText.phrases(endingIn: text)
        // After a space, only for plain words: there may be more of a name to come.
        guard let last = text.last, !last.isWhitespace || !phrases.isEmpty else { return [] }
        let negated = word.hasPrefix("-") && word.count > 1
        let body = negated ? String(word.dropFirst()) : word
        // A lone `#` or `@` lists the tags or the times.
        guard !body.isEmpty else { return [] }
        let facets = filterFacets ?? FilterFacets()
        // A box to tick, where they stay to pick several.
        let valueSymbol = browsingStyle == .twoColumns && Self.filtersAtTop ? "square" : "list.bullet"
        var found: [FilterSuggestion] = []
        func add(_ term: String, _ symbol: String, _ count: Int? = nil, words: Int = 1) {
            let term = negated ? "-" + term : term
            guard !found.contains(where: { $0.term.lowercased() == term.lowercased() }), !hasFilterToken(term) else { return }
            found.append(FilterSuggestion(term: term, label: FilterText.label(of: term), symbol: symbol, count: count, words: words))
        }
        func already(_ term: String) -> Bool { found.contains { $0.term.lowercased() == ((negated ? "-" : "") + term).lowercased() } }
        func tags(_ part: String, limit: Int) {
            facets.tags.compactMap { tag in FilterText.rank(tag.value, typed: part).map { ($0, tag) } }
                .sorted { $0.0 != $1.0 ? $0.0 < $1.0 : $0.1.count > $1.1.count }
                .prefix(limit).forEach { found in
                    // Listed already, as what notes are about.
                    guard !already(FilterText.term(property: TopicTree.property, is: found.1.value)) else { return }
                    add(FilterText.term(tag: found.1.value), "tag", found.1.count)
                }
        }
        func values(of properties: [FilterFacets.Property], _ part: String, limit: Int, words: Int = 1) {
            var all: [(rank: Int, property: String, value: FilterFacets.Value)] = []
            for property in properties where FilterText.canWrite(property: property.name) {
                for value in property.values {
                    if let rank = FilterText.rank(value.value, typed: part) { all.append((rank, property.name, value)) }
                }
            }
            all.sorted { $0.rank != $1.rank ? $0.rank < $1.rank : $0.value.count > $1.value.count }
                .prefix(limit).forEach { add(FilterText.term(property: $0.property, is: $0.value.value), valueSymbol, $0.value.count, words: words) }
        }
        if body.hasPrefix("#") {
            tags(String(body.dropFirst()), limit: limit)
        } else if let colon = body.firstIndex(of: ":"), let property = facets.property(String(body[..<colon])) {
            // `topics:ser`: that property's values.
            values(of: [property], String(body[body.index(after: colon)...]).replacingOccurrences(of: "\"", with: ""), limit: limit)
        } else if !body.contains(":") {
            let part = body.hasPrefix("@") ? String(body.dropFirst()) : body
            if !body.hasPrefix("@") {
                // The last words together first (`service design`), then fewer of them.
                for (phrase, words) in phrases where words > 1 { values(of: facets.properties, phrase, limit: 5, words: words) }
                values(of: facets.properties, part, limit: 5)
                tags(part, limit: 3)
                if tracksReading(place) {
                    if "unread".hasPrefix(part.lowercased()) { add("is:unread", "circle.fill") }
                    if "read".hasPrefix(part.lowercased()) { add("is:read", "circle") }
                }
                for property in facets.properties where FilterText.canWrite(property: property.name) && property.name.lowercased().hasPrefix(part.lowercased()) {
                    add("has:" + property.name.lowercased(), "list.bullet.rectangle", property.noteCount)
                }
            }
            for (term, label) in FilterText.editedTerms {
                let words = ["edited"] + label.lowercased().split(separator: " ").map(String.init) + [String(term.dropFirst())]
                if words.contains(where: { $0.hasPrefix(part.lowercased()) }) { add(term, "clock") }
            }
        }
        return Array(found.prefix(limit))
    }

    /// The most used values of each property offered here, a few of each, and any others picked,
    /// with those picked ticked.
    private func startingSuggestions(limit: Int) -> [FilterSuggestion] {
        guard let facets = filterFacets else { return [] }
        let offered = offeredFilters.compactMap { facets.property($0) }
        guard !offered.isEmpty else { return [] }
        return offered.flatMap { property in
            let most = max(2, limit / offered.count)
            return property.values.enumerated().compactMap { index, value -> FilterSuggestion? in
                let term = FilterText.term(property: property.name, is: value.value)
                let isPicked = hasFilterToken(term)
                guard index < most || isPicked else { return nil }
                return FilterSuggestion(term: term, label: FilterText.label(of: term), symbol: isPicked ? "checkmark.square.fill" : "square",
                                        count: value.count, isPicked: isPicked)
            }
        }
    }

    /// Picks a suggestion: the word being typed becomes its token.
    func pickFilterSuggestion(_ suggestion: FilterSuggestion) {
        var words = FilterText.tokens(noteFilter)
        words.removeLast(min(suggestion.words, words.count))
        if suggestion.isPicked { toggleFilterToken(suggestion.term) } else { addFilterToken(suggestion.term) }
        noteFilter = words.isEmpty ? "" : words.joined(separator: " ") + " "
    }

    /// The notes the filter's terms find, from the index (nil when it has no terms asked of
    /// the index). While a new answer is on its way, the last one stands, so the list doesn't
    /// flash empty as a term is typed.
    var filterMatches: Set<Note.ID>? {
        let filters = filterText.filters
        guard !filters.isEmpty else { return nil }
        let query = NoteQuery(filters, sort: [])
        if let ids = store.noteIDs(matching: query) {
            if filterMatchesCache?.query != query || filterMatchesCache?.count != ids.count || filterMatchesCache?.version != store.queryVersion {
                filterMatchesCache = (query, store.queryVersion, ids.count, Set(ids))
            }
        }
        return filterMatchesCache?.ids ?? []
    }

    /// Whether the index has yet to answer the filter for the first time: nothing found isn't
    /// "No matches" until it has.
    var isAwaitingMatches: Bool {
        let filters = filterText.filters
        if !filters.isEmpty, store.noteIDs(matching: NoteQuery(filters, sort: [])) == nil { return true }
        return filterText.text.map { store.noteIDs(matching: NoteQuery([$0], sort: [])) == nil } ?? false
    }

    /// The notes with the filter's plain words anywhere in them, from the index; empty with
    /// none. Those with them in their titles show at once, without waiting for it. While more
    /// is typed, or some taken back, the last answer stands until the new one comes.
    var wordMatches: Set<Note.ID> {
        let filter = filterText
        guard let text = filter.text else { return [] }
        let query = NoteQuery([text], sort: [])
        if let ids = store.noteIDs(matching: query) {
            if wordMatchesCache?.query != query || wordMatchesCache?.count != ids.count || wordMatchesCache?.version != store.queryVersion {
                wordMatchesCache = (query, filter.words, store.queryVersion, ids.count, Set(ids))
            }
        } else if let last = wordMatchesCache?.words, !last.hasPrefix(filter.words), !filter.words.hasPrefix(last) {
            return []
        }
        return wordMatchesCache?.ids ?? []
    }

    /// The notes here with the filter's plain words in their titles; empty with none. Worked
    /// out once for the words, the notes and the place.
    var titleMatches: Set<Note.ID> {
        let filter = filterText
        guard !filter.words.isEmpty else { return [] }
        let version = store.listVersion, place = place
        if let known = titleMatchesCache, known.words == filter.words, known.version == version, known.place == place { return known.ids }
        let test = filter.titleTest()
        let ids = Set(filterScope.lazy.filter { test(self.store.foldedTitle($0.title)) }.map(\.id))
        titleMatchesCache = (filter.words, version, place, ids)
        return ids
    }

    private var titleMatchesCache: (words: String, version: Int, place: SidebarPlace, ids: Set<Note.ID>)?
    private var wordMatchesCache: (query: NoteQuery, words: String, version: Int, count: Int, ids: Set<Note.ID>)?

    private var filterMatchesCache: (query: NoteQuery, version: Int, count: Int, ids: Set<Note.ID>)?

    // MARK: Only unread

    /// Whether a place has notes that say when they were read (their kind has `read`): it
    /// can show only the unread ones.
    func tracksReading(_ place: SidebarPlace) -> Bool {
        guard store.tracksReading else { return false }
        // Asked on every redraw: worked out once until the list changes.
        // (A place's notes can come from the index's answers, as a type's do.)
        let version = (store.listVersion, store.queryVersion)
        if readingCache.version != version { readingCache = (version, [:]) }
        if let known = readingCache.places[place.key] { return known }
        let tracks = (place.isSaved ? filterScope : notes(in: place)).contains { store.canMarkRead($0.id) }
        readingCache.places[place.key] = tracks
        return tracks
    }

    private var readingCache: (version: (Int, Int), places: [String: Bool]) = ((-1, -1), [:])

    /// Whether this place shows only its unread notes: turned on for it, and kept for it in
    /// this vault, until turned off.
    /// (A saved filter's is one of its terms instead.)
    var showsOnlyUnread: Bool { !place.isSaved && onlyUnreadPlaces.contains(place.key) && tracksReading(place) }

    func toggleOnlyUnread() {
        if place.isSaved { return toggleFilterToken("is:unread") }
        var places = onlyUnreadPlaces
        if places.contains(place.key) { places.remove(place.key) } else { places.insert(place.key) }
        objectWillChange.send()
        onlyUnreadCache = (root, places)
        if let key = onlyUnreadKey { UserDefaults.standard.set(places.sorted(), forKey: key) }
    }

    func unreadCount(in place: SidebarPlace) -> Int {
        // The looks read once: a published property, slow to read for each of thousands.
        let looks = store.listLooks
        return notes(in: place).count { looks[$0.id]?.isUnread == true }
    }

    private var onlyUnreadKey: String? { root.map { "onlyUnread." + VaultStore.vaultKey($0) } }
    private var onlyUnreadPlaces: Set<String> {
        if let cached = onlyUnreadCache, cached.root == root { return cached.places }
        let places = Set(onlyUnreadKey.flatMap { UserDefaults.standard.stringArray(forKey: $0) } ?? [])
        onlyUnreadCache = (root, places)
        return places
    }

    private var onlyUnreadCache: (root: URL?, places: Set<String>)?

    func browse(_ place: SidebarPlace) {
        Trace.mark("browse \(place.key)")
        noteFilter = ""
        // A saved filter's terms, to see and change.
        if case .saved(let id) = place { filterTokens = store.savedFilter(id)?.terms ?? [] } else { filterTokens = [] }
        if place == .trash { store.refreshTrash() } // Obsidian may have added to it.
        self.place = place
    }

    /// What a place is in: a saved filter, the folder it's listed under.
    func enclosing(_ place: SidebarPlace) -> SidebarPlace {
        guard case .saved(let id) = place else { return place.parent }
        return store.savedFilter(id)?.listedUnder.map { .folder($0) } ?? .allNotes
    }

    /// Back up to the enclosing folder or parent tag. In two columns, from a kind, tag or
    /// value at the top of its section, to the top: Tags, Types and a property's values aren't
    /// places of their own there, but sections of the tree.
    func goUp() {
        guard place != .allNotes else { return NSSound.beep() }
        let up = enclosing(place)
        let isSection = switch up {
        case .tags, .types, .property, .properties: true
        default: false
        }
        browse(browsingStyle == .twoColumns && isSection ? .allNotes : up)
    }

    /// Opens the previous (-1) or next (+1) note in the list showing (⌥⌘↑ / ⌥⌘↓).
    func selectAdjacentNote(_ offset: Int) {
        let content: SidebarTable.Content = browsingStyle == .twoColumns ? .notes : .everything
        let ids = sidebarRows(collapsed: [], content: content).compactMap(\.noteID)
        guard !ids.isEmpty else { return NSSound.beep() }
        guard let current = selection, let index = ids.firstIndex(of: current) else {
            selection = offset > 0 ? ids.first : ids.last
            return
        }
        let next = index + offset
        guard ids.indices.contains(next) else { return NSSound.beep() }
        selection = ids[next]
    }

    // MARK: Browsing styles

    enum ListDate: String { case edited, created }
    /// How the note list shows dates: beside each title, as headings over the notes (Today,
    /// October, December 2025…: see DayList.swift), or not at all.
    enum ListDateStyle: String, CaseIterable { case beside, groups, off }

    /// One list you move through, or folders and tags beside a list of notes.
    enum BrowsingStyle: String, CaseIterable, Identifiable {
        case singleColumn, twoColumns
        var id: String { rawValue }

        /// The sidebar's narrowest, starting and widest widths in this layout. Two columns
        /// start at half as wide again as one column, split 40/60 (see `ContentView.sidebar`).
        var sidebarWidths: (min: CGFloat, ideal: CGFloat, max: CGFloat) {
            self == .twoColumns ? (300, 360, 760) : (180, 240, 400)
        }
        /// Where the sidebar's width in this layout is kept.
        var sidebarWidthKey: String {
            self == .twoColumns ? "sidebarWidth.twoColumns" : "sidebarWidth.singleColumn"
        }
        /// The width the sidebar shows at in this layout, as last left (as `SidebarSplitController` reads it).
        var savedSidebarWidth: CGFloat {
            let saved = UserDefaults.standard.double(forKey: sidebarWidthKey), widths = sidebarWidths
            return min(max(saved > 0 ? saved : widths.ideal, widths.min), widths.max).rounded()
        }
    }

    enum TagOrder: String { case name, modified }
    /// How tightly the sidebar's rows are packed. The same heights in one column and in both
    /// columns of two, so the layouts match.
    enum SidebarDensity: String {
        case compact, comfortable

        /// A folder, tag or note without tags to show: the system's small and medium sidebar
        /// rows, which the two-column view's tree uses.
        var rowHeight: CGFloat { self == .compact ? 24 : 32 }
        /// A note with its tags on a second line.
        var twoLineHeight: CGFloat { self == .compact ? 38 : 48 }
        /// A section heading ("Folders", "Tags").
        var headerHeight: CGFloat { self == .compact ? 24 : 30 }
        /// A month, year or letter that's held at the top of the list: as tall as a list note's bar,
        /// headings and rows (see `ListTable.Metrics.page`).
        var heldHeadingHeight: CGFloat { self == .compact ? 24 : 32 }
        /// The line between sections, with room above it.
        var dividerHeight: CGFloat { self == .compact ? 11 : 19 }
    }

    /// A folder or tag in the two-column view's tree.
    struct PlaceNode: Identifiable, Hashable {
        let place: SidebarPlace
        let name: String
        /// Nil for a leaf, so the tree shows no disclosure triangle.
        var children: [PlaceNode]?
        var id: SidebarPlace { place }
    }
}

/// Whether the sidebar is sliding in or out (see `VaultModel.sidebarSlide`).
@MainActor
final class SidebarSlide: ObservableObject {
    @Published var isSliding = false
}

/// How many notes the two-column list shows, as its table last found: for the count in the
/// column's top bar. Its own object, so a new count redraws the bar alone.
@MainActor final class ListCountState: ObservableObject {
    @Published var shown: Int?
}

/// The list's filter: whether the two-column list's filters and search field show, and what's typed and picked
/// (see `VaultModel.filterTools`, `noteFilter` and `filterTokens`). Its own object, watched only
/// by the list and what's in its tools, so filtering doesn't redraw the rest of the window.
@MainActor final class FilterToolsState: ObservableObject {
    @Published var isShown = UserDefaults.standard.bool(forKey: "showsFilters") {
        didSet { UserDefaults.standard.set(isShown, forKey: "showsFilters") }
    }
    @Published var text = ""
    @Published var tokens: [String] = []
}

/// ⌘⌫ typed in a note, a title or a field deletes to the start of the line, as it always has,
/// though it's also Move to Trash's shortcut: the text has it before the menu does (a menu's
/// key equivalent comes first otherwise), so it never trashes the note being typed in.
@MainActor
enum TextKeepsCommandDelete {
    private static var monitor: Any?

    static func start() {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.keyCode == 51, event.modifierFlags.intersection([.command, .option, .control, .shift]) == .command,
                  let text = event.window?.firstResponder as? NSTextView, text.isEditable else { return event }
            text.keyDown(with: event)
            return nil
        }
    }
}
