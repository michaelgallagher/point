import AppKit
import EditorKit
import IndexKit
import SwiftUI
import VaultKit

@main
struct PointApp: App {
    /// The vault, shared by every window and tab.
    @StateObject private var store = VaultStore()
    /// Takes `point://clip` links from the browser extension.
    @NSApplicationDelegateAdaptor private var appDelegate: PointAppDelegate

    init() {
        // Point has its own tabs, inside each side of a window; no window tabs.
        NSWindow.allowsAutomaticWindowTabbing = false
        DispatchQueue.main.async { AppIcon.applyChosen() }
    }

    var body: some Scene {
        // Each window has its own notes (in panes and tabs), folder, search and history.
        WindowGroup(id: "main", for: TabRequest.self) { $request in
            WindowRoot(store: store, request: request)
        } defaultValue: {
            TabRequest()
        }
        .windowStyle(.hiddenTitleBar)
        // No window for a `point://` link: SwiftUI otherwise opens one for each, which becomes
        // the active window, so a clip landed alone in a new window. The app delegate takes
        // the links instead, and the clip opens in a tab of the window already open.
        .handlesExternalEvents(matching: [])
        .commands {
            AppCommands(store: store)
            FormatCommands()
            #if DEBUG
            CommandMenu("Debug") {
                Button("Tune Bar Blur…") { BarBlurTuner.show() }
                Button("Widths…") { WidthsTuner.show() }
                Divider()
                Button("Lightness…") { LightnessTuner.show() }
                Button("Switch Between the Lighter Look and the One Before") { Lightness.shared.isOn.toggle() }
                    .keyboardShortcut("l", modifiers: [.control, .option, .command])
            }
            #endif
        }
        Settings {
            SettingsView()
                .environmentObject(store)
        }
    }
}

/// What a new window should show. Unique each time, so asking for a note in a new window
/// always opens one rather than finding an older window that once showed it.
struct TabRequest: Codable, Hashable {
    var id = UUID()
    var noteID: String?
}

/// One window: its own model, over the shared store.
struct WindowRoot: View {
    let store: VaultStore
    let request: TabRequest
    @StateObject private var model: VaultModel
    @Environment(\.openWindow) private var openWindow

    init(store: VaultStore, request: TabRequest) {
        self.store = store
        self.request = request
        _model = StateObject(wrappedValue: VaultModel(store: store))
    }

    var body: some View {
        ContentView()
            .respectsReduceMotion()
            .environmentObject(model)
            .environmentObject(store)
            .focusedSceneObject(model)
            .background(WindowTabbing(
                onAttach: { [weak model] window in model?.window = window },
                onBecomeKey: { [weak store, weak model] in store?.activeWindow = model }
            ))
            .onAppear { [store] in
                model.openWindowHandler = { noteID in openWindow(id: "main", value: TabRequest(noteID: noteID)) }
                if ClipInbox.shared.handler == nil {
                    ClipInbox.shared.handler = { [weak store] request in store?.clip(request) }
                }
                #if DEBUG
                DebugSnapshots.runIfAsked(for: model)
                #endif
                if let noteID = request.noteID, model.selection == nil {
                    model.selection = noteID
                } else if request.noteID == nil, store.claimWindowRestore() {
                    model.restoreWindowState()
                }
            }
    }
}

/// Reports the window, and when it comes to the front. Point keeps its own tabs, inside
/// each side of a window, so macOS's window tabs are turned off.
private struct WindowTabbing: NSViewRepresentable {
    let onAttach: (NSWindow) -> Void
    let onBecomeKey: () -> Void

    func makeNSView(context: Context) -> TabbingView {
        let view = TabbingView()
        view.onAttach = onAttach
        view.onBecomeKey = onBecomeKey
        return view
    }

    func updateNSView(_ view: TabbingView, context: Context) {
        view.onAttach = onAttach
        view.onBecomeKey = onBecomeKey
    }

    final class TabbingView: NSView {
        var onAttach: ((NSWindow) -> Void)?
        var onBecomeKey: (() -> Void)?
        private var observer: NSObjectProtocol?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window else { return }
            onAttach?(window)
            window.tabbingMode = .disallowed
            if let observer { NotificationCenter.default.removeObserver(observer) }
            observer = NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: window, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.onBecomeKey?()
                }
            }
            if window.isKeyWindow { onBecomeKey?() }
        }
    }
}

/// The app's menus. Note and window commands act on the window in front.
struct AppCommands: Commands {
    @ObservedObject var store: VaultStore
    @FocusedObject private var model: VaultModel?
    @Environment(\.openWindow) private var openWindow
    /// Each command's shortcut, as set in Settings (or its default).
    @ObservedObject private var shortcuts = ShortcutStore.shared
    /// Which notes have pictures from the web, to offer to keep them.
    @ObservedObject private var webImages = WebImageNotes.shared

    /// A binding to a property of the front window's model.
    private func bind<Value>(_ keyPath: ReferenceWritableKeyPath<VaultModel, Value>, _ fallback: Value) -> Binding<Value> {
        Binding(get: { model?[keyPath: keyPath] ?? fallback }, set: { model?[keyPath: keyPath] = $0 })
    }

    var body: some Commands {
        // Undoes the last thing done in the window (see `VaultModel.undo`), or as usual, in
        // whatever has the keyboard.
        CommandGroup(replacing: .undoRedo) {
            Button((model?.canReopenClosedTab ?? false) ? "Undo Close Tab" : "Undo") {
                if model?.undo() != true {
                    NSApp.sendAction(NSSelectorFromString("undo:"), to: nil, from: nil)
                }
            }
            .keyboardShortcut("z")
            Button("Redo") {
                if model?.redo() != true { NSApp.sendAction(NSSelectorFromString("redo:"), to: nil, from: nil) }
            }
                .keyboardShortcut("z", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .newItem) {
            Button("New Note") { model?.createNote() }
                .shortcut(.newNote, in: shortcuts)
                .disabled(model == nil || store.root == nil)
            Button("New Note from Template…") { model?.isCreatingFromTemplate = true }
                .shortcut(.newNoteFromTemplate, in: shortcuts)
                .disabled(model == nil || store.root == nil)
            // A list of whatever's being browsed, opening with its filters to narrow it.
            Button("New List") { model?.createList() }
                .shortcut(.newList, in: shortcuts)
                .disabled(model == nil || store.root == nil)
            // The vault's kinds of note (`.point/kinds.json`); one with several templates
            // offers each.
            if !store.kinds.offered.isEmpty {
                Menu("New Note of Kind") {
                    ForEach(store.kinds.offered) { kind in
                        let templates = store.templates(of: kind)
                        if templates.count > 1 {
                            Menu(kind.name) {
                                ForEach(templates, id: \.url) { template in
                                    Button(template.label) { model?.createNote(kind: kind, template: template.url) }
                                }
                            }
                        } else {
                            Button(kind.name) { model?.createNote(kind: kind) }
                        }
                    }
                }
                .disabled(model == nil || store.root == nil)
            }
            Button("New Folder…") { model?.newFolder() }
                .shortcut(.newFolder, in: shortcuts)
                .disabled(model == nil || store.root == nil)
            Button("New Tab") { model?.newTab() }
                .shortcut(.newTab, in: shortcuts)
                .disabled(model == nil)
            Button("New Tab on Other Side") { model?.newTabOnOtherSide() }
                .shortcut(.newTabOnOtherSide, in: shortcuts)
                .disabled(model == nil)
            Button("New Window") { openWindow(id: "main", value: TabRequest()) }
                .shortcut(.newWindow, in: shortcuts)
            // No shortcut for now: ⇧⌘T shows the tab list.
            Button("Today's Note") { model?.openTodaysNote() }
                .shortcut(.todaysNote, in: shortcuts)
                .disabled(model == nil || store.root == nil)
            Button("Apply Template…") { model?.applyTemplateInPalette() }
                .shortcut(.applyTemplate, in: shortcuts)
                .disabled(model?.selectedNote == nil)
            Button("Open Vault…") { store.chooseVault() }
                .shortcut(.openVault, in: shortcuts)
            Divider()
            // In a note window, closes a tab; in any other window (Settings), closes that.
            Button("Close Tab") {
                if let model, NSApp.keyWindow == nil || NSApp.keyWindow === model.window {
                    model.closeTab()
                } else {
                    NSApp.keyWindow?.performClose(nil)
                }
            }
            .shortcut(.closeTab, in: shortcuts)
            Divider()
            Button("Rename Note…") { model?.renaming = model?.selectedNote }
                .shortcut(.renameNote, in: shortcuts)
                .disabled(model?.selectedNote == nil)
            // These act on the notes picked in the list, when there are several.
            Button("Move to Folder…") { if let model, !model.actedOn.isEmpty { model.moving = .init(model.actedOn) } }
                .shortcut(.moveToFolder, in: shortcuts)
                .disabled(model?.actedOn.isEmpty != false)
            Button("Add Tag…") { model?.tagging = model?.selectedNote }
                .shortcut(.addTag, in: shortcuts)
                .disabled(model?.selectedNote == nil)
            Button("Earlier Versions…") { if let model, let note = model.selectedNote { model.showVersions(of: note) } }
                .disabled(model?.selectedNote == nil)
            // Keeps the note's pictures from the web in the vault, when asked (never unasked).
            Button(webImages.saving.contains(model?.selectedNote?.id ?? "") ? "Saving Web Images…" : "Save Web Images to Vault") {
                if let model, let note = model.selectedNote { store.saveWebImages(in: note) }
            }
            .shortcut(.saveWebImages, in: shortcuts)
            .disabled(!webImages.canSave(model?.selectedNote?.id))
            // For a note whose kind says when it was read (Media, say): as Mail does.
            let ids = model?.actedOn.map(\.id) ?? []
            let several = ids.count > 1
            Button(model.map { m in ids.filter(m.canMarkRead).contains(where: m.isUnread) } == false ? "Mark as Unread" : "Mark as Read") {
                model?.toggleRead(ids)
            }
            .shortcut(.toggleRead, in: shortcuts)
            .disabled(model.map { m in ids.contains(where: m.canMarkRead) } != true)
            Button(model.map { m in !ids.isEmpty && ids.allSatisfy(m.isBookmarked) } == true
                   ? (several ? "Remove Bookmarks" : "Remove Bookmark") : (several ? "Add Bookmarks" : "Add Bookmark")) {
                model?.toggleBookmarks(ids)
            }
            .shortcut(.toggleBookmark, in: shortcuts)
            .disabled(ids.isEmpty)
            Button("Show in Finder") { if let model, let note = model.selectedNote { model.showInFinder(note) } }
                .shortcut(.showInFinder, in: shortcuts)
                .disabled(model?.selectedNote == nil)
            Button("Move to Trash") { model?.moveToTrashCommand() }
                .shortcut(.moveToTrash, in: shortcuts)
                .disabled(model?.actedOn.isEmpty != false)
        }
        // No divider first: the menu already has one between groups, and two showed a gap.
        CommandGroup(after: .textEditing) {
            // One palette in every layout: ⌘E, Search Vault, to find notes, folders and tags and run
            // commands. Run Command (only commands) and Browse Folders open it a particular way,
            // with no keys of their own unless set in Settings.
            // (The shortcut IDs keep their old names, so shortcuts changed in Settings stay put.)
            Button("Search Vault") { model?.togglePalette(.search) }
                .shortcut(.explorer, in: shortcuts)
                .disabled(model == nil || store.root == nil)
            // Only commands, for when it's an action you want and notes would be in the way.
            Button("Run Command…") { model?.togglePalette(.commands) }
                .shortcut(.runCommand, in: shortcuts)
                .disabled(model == nil || store.root == nil)
            Button("Browse Folders") { model?.togglePalette(.browse) }
                .shortcut(.searchVault, in: shortcuts)
                .disabled(model == nil || store.root == nil)
            // The sidebar's own filter field (there's no sidebar in Minimal).
            Button("Filter List") { model?.focusSearch() }
                .shortcut(.searchInList, in: shortcuts)
                .disabled(model == nil || store.root == nil)
            Button("Find in Note") { FindInNote.show() }
                .shortcut(.findInNote, in: shortcuts)
            Button("Find Next") { FindInNote.perform(.nextMatch) }
                .shortcut(.findNext, in: shortcuts)
            Button("Find Previous") { FindInNote.perform(.previousMatch) }
                .shortcut(.findPrevious, in: shortcuts)
            // The odd ones (non-breaking and zero-width spaces, from the web), which the find
            // bar can't be given; tabs and line breaks are in its Insert Pattern menu. Finding
            // one shows them all, as the selection alone shows nothing.
            Button(ShortcutAction.findInvisible.title) {
                store.showsInvisibles = true
                NSApp.sendAction(#selector(MarkdownTextView.findNextInvisibleCharacter(_:)), to: nil, from: nil)
            }
            .shortcut(.findInvisible, in: shortcuts)
            Button(ShortcutAction.cleanUpInvisibles.title) {
                NSApp.sendAction(#selector(MarkdownTextView.cleanUpInvisibleCharacters(_:)), to: nil, from: nil)
            }
            .shortcut(.cleanUpInvisibles, in: shortcuts)
        }
        CommandGroup(after: .help) {
            Button("Keyboard Shortcuts") { model?.isShowingShortcuts = true }
                .shortcut(.keyboardShortcuts, in: shortcuts)
                .disabled(model == nil)
        }
        CommandMenu("Go") {
            Button("Enclosing Folder") { model?.goUp() }
                .shortcut(.enclosingFolder, in: shortcuts)
                .disabled(model == nil || model?.place == .allNotes)
            Button("Top Level") { model?.browse(.allNotes) }
                .shortcut(.topLevel, in: shortcuts)
                .disabled(model == nil)
            Divider()
            Button("Back") { model?.goBack() }
                .shortcut(.back, in: shortcuts)
                .disabled(!(model.map { $0.canTravel(back: true, inPane: $0.activePane) } ?? false))
            Button("Forward") { model?.goForward() }
                .shortcut(.forward, in: shortcuts)
                .disabled(!(model.map { $0.canTravel(back: false, inPane: $0.activePane) } ?? false))
        }
        CommandGroup(after: .toolbar) {
            Picker("Sort Notes By", selection: $store.sort) {
                Text("Date Edited").tag(NoteSort.modified)
                Text("Date Created").tag(NoteSort.created)
                Text("Title").tag(NoteSort.title)
            }
            Picker("Sort People By", selection: $store.peopleSort) {
                Text("Most Mentioned").tag(PeopleSort.mentions)
                Text("Name").tag(PeopleSort.name)
                Text("Surname").tag(PeopleSort.surname)
            }
            Picker("Sort Folders and Tags By", selection: $store.tagOrder) {
                Text("Name").tag(VaultModel.TagOrder.name)
                Text("Date Modified").tag(VaultModel.TagOrder.modified)
            }
            Divider()
            Picker("Dates in List", selection: $store.listDateStyle) {
                Text("In Groups").tag(VaultModel.ListDateStyle.groups)
                Text("Beside Titles").tag(VaultModel.ListDateStyle.beside)
                Text("Hidden").tag(VaultModel.ListDateStyle.off)
            }
            Picker("Date Shown in List", selection: $store.listDate) {
                Text("Date Edited").tag(VaultModel.ListDate.edited)
                Text("Date Created").tag(VaultModel.ListDate.created)
            }
            .disabled(store.listDateStyle != .beside)
            Toggle("Show Tags in List", isOn: $store.showsTagsInList)
            Divider()
            Button((model?.showsNoteList ?? true) ? "Hide Note List" : "Show Note List") { model?.toggleNoteList() }
                .shortcut(.toggleNoteList, in: shortcuts)
                .disabled(model == nil)
            Button((model?.isMarginVisible ?? store.showsMargin) ? "Hide Margin" : "Show Margin") {
                if let model { model.toggleMargin() } else { store.showsMargin.toggle() }
            }
            Button("Bigger Text") { store.makeTextBigger() }
                .shortcut(.biggerText, in: shortcuts)
            Button("Smaller Text") { store.makeTextSmaller() }
                .shortcut(.smallerText, in: shortcuts)
            Button("Actual Size") { store.textScale = 1 }
                .shortcut(.actualSize, in: shortcuts)
            Divider()
            Button((model?.isSplit ?? false) ? "Merge Split into Tabs" : "Split") { model?.toggleSplit() }
                .shortcut(.split, in: shortcuts)
                .disabled(model == nil)
            Button((model?.isSplit ?? false) ? "Move Tab to Other Side" : "Move Tab to New Split") { model?.moveTabToOtherSide() }
                .shortcut(.moveTabToOtherSide, in: shortcuts)
                .disabled(model == nil)
            Button("Show Next Tab") { model?.cycleTab(1) }
                .shortcut(.nextTab, in: shortcuts)
                .disabled(model == nil)
            Button("Show Previous Tab") { model?.cycleTab(-1) }
                .shortcut(.previousTab, in: shortcuts)
                .disabled(model == nil)
            Button("Switch to Tab…") { model?.togglePalette(.tabs) }
                .shortcut(.switchToTab, in: shortcuts)
                .disabled(model == nil || store.root == nil)
            Menu("Go to Tab") {
                ForEach(ShortcutAction.tabCommands) { action in
                    Button(action.title) { model?.goToTab(number: action.tabNumber) }
                        .shortcut(action, in: shortcuts)
                        .disabled(model == nil)
                }
            }
            Divider()
            // Under its title: a row for each, or folded into a line.
            Button("Show or Fold Properties") { model?.toggleProperties() }
                .shortcut(.showProperties, in: shortcuts)
                .disabled(model?.selectedNote == nil)
            // For the side being worked on: the other side of a split keeps its own.
            Toggle("Show Markdown", isOn: bind(\.showsMarkdown, false))
                .shortcut(.showMarkdown, in: shortcuts)
                .disabled(model == nil)
            // For every note: spaces, tabs and line breaks faintly, odd characters in colour.
            Toggle("Show Invisibles", isOn: $store.showsInvisibles)
                .shortcut(.showInvisibles, in: shortcuts)
            // A clip reads, or is edited (see `Reader`).
            Toggle("Reader Mode", isOn: Binding(get: { model?.isReadingActiveNote ?? false }, set: { _ in model?.toggleReaderMode() }))
                .shortcut(.readerMode, in: shortcuts)
                .disabled(!(model?.activeNoteCanBeRead ?? false))
            Toggle("Show Word Count", isOn: $store.showsWordCount)
            Divider()
            Button("Reload Notes") { Task { await store.reload() } }
                .shortcut(.reloadNotes, in: shortcuts)
                .disabled(store.root == nil)
            Divider()
        }
    }
}

/// The find bar in the note being edited: opening it, and the next and previous match.
enum FindInNote {
    @MainActor static func show() { perform(.showFindInterface) }

    /// Sent to the note whose find bar has the keyboard, as its search field isn't in the text's
    /// responder chain (so ⌘G typed in the field would go nowhere); otherwise to the note being
    /// typed in, which finds what was last searched for.
    @MainActor static func perform(_ action: NSTextFinder.Action) {
        let item = NSMenuItem()
        item.tag = action.rawValue
        if let text = textShowingFindBar() {
            text.performTextFinderAction(item)
        } else {
            NSApp.sendAction(#selector(NSResponder.performTextFinderAction(_:)), to: nil, from: item)
        }
    }

    /// The text whose find bar holds the keyboard: up from the field being typed in to the
    /// scroll view showing the bar.
    @MainActor private static func textShowingFindBar() -> NSTextView? {
        var view = NSApp.keyWindow?.firstResponder as? NSView
        while let current = view {
            if let scroll = current as? NSScrollView, scroll.isFindBarVisible,
               let text = scroll.documentView as? NSTextView {
                return text
            }
            view = current.superview
        }
        return nil
    }
}
