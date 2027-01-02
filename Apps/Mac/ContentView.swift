import EditorKit
import IndexKit
import SwiftUI
import VaultKit

struct ContentView: View {
    @EnvironmentObject private var model: VaultModel
    @EnvironmentObject private var store: VaultStore
    @ObservedObject private var widths = Widths.shared

    /// The sidebar and the notes, in the window's own split view (see `SidebarSplitController`).
    private var splitView: some View {
        SidebarSplitView(
            controller: model.sidebarSplit,
            sidebar: AnyView(sidebar.respectsReduceMotion().environmentObject(model).environmentObject(store).environmentObject(model.filterTools)),
            detail: AnyView(detail.respectsReduceMotion().environmentObject(model).environmentObject(store)),
            showsSidebar: model.showsNoteList
        )
        .ignoresSafeArea(.container, edges: .top)
    }

    /// Folders and tags beside notes, side by side inside one sidebar, so hiding, swiping and
    /// resizing move them together.
    private var sidebar: some View {
        // 40/60, the notes wider, kept as the sidebar widens or narrows. (HSplitView
        // gave any extra width to the tree, so it started at half.) The columns, and
        // the divider between them, run to the window's top, under the top bar.
        // Each column has its own top bar; the notes scroll up beneath theirs.
        SideBySide(key: "treeColumnFraction", fraction: 0.4, minimumWidths: (120, 180)) {
            // Scrolling up under its bar (the window buttons), softly blurred.
            PlaceTreeColumn()
                .background(Color(nsColor: .pointSidebar))
                .overlay(alignment: .top) { SidebarTopBar() }
        } side: { _ in
            NoteList(filterTools: model.filterTools)
                .overlay(alignment: .top) { NoteListTopBar(filterTools: model.filterTools, listCount: model.listCount) }
                // The notes in the page's colour, the tree alone in the sidebar's grey,
                // and a line between the notes and the note (which share a colour).
                .background(Color(nsColor: .pointPage))
                .overlay(alignment: .trailing) { HStack(spacing: 0) { Divider() } }
        }
        .ignoresSafeArea(.container, edges: .top)
    }

    /// The notes: one pane, or two side by side, each with its own tabs.
    private var detail: some View {
        Group {
            // One side or two, in the same view, so the left side's note stays as it is when
            // the right side closes (and can slide to its new place).
            // One above the other where the notes are too narrow for two.
            SideBySide(minimumWidths: model.notesSplitMinimums, showsSide: model.isSplit, sideDrawsDivider: true, stacks: widths.stacksSplit) {
                PaneView(paneID: model.panes[0].id)
            } side: { isStacked in
                if model.isSplit {
                    SlidingSide(slideOffset: model.sideSlideOffset, isStacked: isStacked,
                                content: PaneView(paneID: model.panes[1].id, isBelow: isStacked)
                                    .environmentObject(model).environmentObject(store))
                }
            }
        }
        .ignoresSafeArea(.container, edges: .top)
    }

    /// Shows or hides the sidebar. Shown or hidden by hand (⌘S, the sidebar button),
    /// the window widens or narrows by the sidebar's width so the notes keep theirs; in focus
    /// mode, when the window's width hid it, or where the window can't resize, the notes take
    /// the space instead.
    private func updateSidebar(resizingWindow: Bool) {
        model.sidebarSplit.setSidebar(shown: model.showsNoteList, resizingWindow: resizingWindow)
    }

    /// The note being worked on (in the active pane), else the vault's name.
    private var windowTitle: String {
        model.selectedNote?.title ?? model.root?.lastPathComponent ?? "Point"
    }

    var body: some View {
        Group {
            if model.root == nil {
                OpenVaultView()
            } else {
                Group {
                    splitView
                }
                .navigationTitle(windowTitle)
                // The window's toolbar holds only the system's sidebar button (the split view
                // controller adds it), which gives the top row its standard height and puts the
                // button where macOS does. No other toolbar items: an item, even an invisible
                // one, takes the clicks meant for the bars drawn in that row (the back and forward
                // arrows sat under one). The sidebar and each side draw their own bars there.
                .onChange(of: model.searchFocusRequest) {
                    if !model.showsNoteList { model.showsNoteList = true } // The filter needs the list.
                }
                // Shown or hidden by hand, the window widens or narrows instead of the notes.
                .onChange(of: model.showsNoteList) {
                    updateSidebar(resizingWindow: !model.lastToggleWasAutomatic)
                }
            }
        }
        // Minimal is meant to sit beside other windows, so it can be narrow.
        // With the sidebar hidden, a window is one compact note that can sit beside others.
        .modifier(WindowMinimum(model: model, slide: model.sidebarSlide))
        // After a rename or move: which notes' links were updated, for a moment.
        .overlay(alignment: .bottom) {
            if let update = store.linkUpdate {
                LinkUpdateNotice(update: update)
                    .id(update.id)
                    .padding(.bottom, 20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.3, bounce: 0.1), value: store.linkUpdate)
        // After a change across the vault: what changed, with Undo, for a moment.
        .overlay(alignment: .bottom) {
            if let notice = store.vaultChangeNotice {
                VaultChangeNoticeView(notice: notice)
                    .id(notice.id)
                    // Above the links updated, if a move changed some.
                    .padding(.bottom, store.linkUpdate == nil ? 20 : 62)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.3, bounce: 0.1), value: store.vaultChangeNotice)
        .overlay(alignment: .top) {
            if model.isPaletteShown {
                ZStack(alignment: .top) {
                    // Clicking outside the palette closes it.
                    Color.clear
                        .contentShape(Rectangle())
                        .ignoresSafeArea()
                        .onTapGesture { model.isPaletteShown = false }
                        // A tab let go over the palette goes nowhere.
                        .background(TabDropArea.blocking)
                    // Below the window's bar, in the middle of the window; with two sides, of the one a
                    // note will open into, inside the window however narrow that side is.
                    GeometryReader { geometry in
                        let window = geometry.frame(in: .global)
                        // As wide as it may be, but no wider than the side it's over (and never
                        // too narrow to use, unless the window is).
                        let pane = model.isSplit ? model.targetPaneFrame : nil
                        let side = pane?.width ?? window.width
                        let width = min(CommandPalette.widest, max(side - 20, min(360, window.width - 20)))
                        let middle = pane.map { $0.midX - window.minX } ?? window.width / 2
                        // A little way down the window (a tenth of it), clear of the bar; less in
                        // a window too short for that and all of the palette.
                        let room = window.maxY - model.topBarHeight - 10
                        let drop = max(min(window.maxY * 0.1, 120, room - CommandPalette.listHeight - CommandPalette.aroundList), 2)
                        CommandPalette(maxHeight: room - drop, maxWidth: width)
                            .frame(width: width)
                            .offset(x: max(min(middle - width / 2, window.width - width - 10), 10),
                                    y: model.topBarHeight + drop - window.minY)
                    }
                }
                .transition(.opacity)
            }
        }
        .sheet(item: $model.renaming) { note in
            RenameSheet(note: note)
        }
        .sheet(item: $model.renamingAcrossVault) { rename in
            RenameAcrossVaultSheet(rename: rename, store: model.store, model: model)
        }
        .sheet(item: $model.editingTopics) { edit in
            TopicChooser(edit: edit, isPopover: false)
        }
        .sheet(isPresented: $model.isShowingUnusedImages) {
            UnusedImagesSheet()
        }
        .sheet(item: $model.editingSidebar) { edit in
            switch edit {
            case .newFilter(let folder, let terms): SavedFilterSheet(saved: nil, folder: folder, terms: terms)
            case .filter(let id):
                if let saved = model.store.savedFilter(id) { SavedFilterSheet(saved: saved, folder: saved.folder ?? "", terms: saved.terms) }
            case .icon(let place): PlaceIconSheet(place: place)
            }
        }
        .sheet(item: $model.creatingFolder) { request in
            NewFolderSheet(parent: request.parent)
        }
        .sheet(item: $model.renamingFolder) { folder in
            RenameFolderSheet(path: folder.path)
        }
        .sheet(isPresented: $model.isCreatingFromTemplate) {
            TemplatePicker()
        }
        .sheet(isPresented: $model.isShowingShortcuts) {
            ShortcutsSheet()
        }
        .sheet(item: $model.moving) { moving in
            MoveSheet(notes: moving.notes)
        }
        .sheet(item: $model.tagging) { note in
            AddTagSheet(note: note)
        }
        .sheet(item: $model.showingVersions) { note in
            EarlierVersionsSheet(note: note)
        }
    }
}

private struct OpenVaultView: View {
    @EnvironmentObject private var model: VaultModel

    var body: some View {
        VStack(spacing: 12) {
            Text("Point")
                .font(.largeTitle.weight(.semibold))
            Text("Choose the folder that holds your notes.")
                .foregroundStyle(.secondary)
            if let message = model.errorMessage {
                Text(message)
                    .foregroundStyle(.red)
            }
            Button("Open vault…") { model.chooseVault() }
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                .padding(.top, 8)
        }
        .padding(40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The window's narrowest size: the notes' narrowest, plus the sidebar's width once it shows.
/// Not while it slides in: counted from the start, the window jumped to that width before the
/// slide began (the notes stretched to fill it), and the sidebar snapped to its full width at
/// the end. Only this watches the sliding, so nothing else redraws as it starts and stops.
private struct WindowMinimum: ViewModifier {
    @ObservedObject var model: VaultModel
    @ObservedObject var slide: SidebarSlide

    func body(content: Content) -> some View {
        content.frame(minWidth: slide.isSliding ? SidebarSplitController.minimumNotesWidth : model.minimumWindowWidth,
                      minHeight: 400)
    }
}

private struct NoteList: View {
    @EnvironmentObject private var model: VaultModel
    /// Whether the filter tools show at the top.
    @ObservedObject var filterTools: FilterToolsState
    @FocusState private var searchFocused: Bool
    /// The suggestion chosen with the arrow keys, if any.
    @State private var highlighted: Int?
    /// The list of filters to choose from, put away until the text changes.
    @State private var dismissed = false
    /// How wide the row of filters is, for the suggestions that take its place.
    @State private var filterRowWidth: CGFloat = 200
    /// The pinned controls' height, chips and all (not the suggestions, which float over the
    /// list): room the list leaves at its top.
    @State private var controlsHeight: CGFloat = topControlsGap + fieldHeight + topControlsPadding - topControlsGap + FilterChip.height + fieldPadding
    /// Whether the list shows anything but labels, as the table last found (see `browser`).
    @State private var listHasItems = true
    /// Escape, wherever the keyboard is, puts the tools away (see `watchEscape`).
    @State private var escapeMonitor: Any?
    @State private var letterJump = LetterJump()

    var body: some View {
        // Pinned at the top under the column's bar, with what's filtering as chips below. The
        // list scrolls on beneath, blurred (drawn by the list's scroll view).
        browser
            .overlay(alignment: .top) { topControls }
        // A turn later: the field may only now be appearing (⇧⌘F with the tools away).
        .onChange(of: model.searchFocusRequest) { DispatchQueue.main.async { searchFocused = true } }
        .onChange(of: searchFocused) {
            dismissed = false
            highlighted = nil
            filterTools.isTyping = searchFocused
        }
        .onAppear(perform: watchEscape)
        .onDisappear {
            if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
            escapeMonitor = nil
            filterTools.isTyping = false
        }
        .overlay {
            if let message = model.errorMessage {
                Text(message)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding()
            }
        }
    }

    /// While the filters show, Escape clears them wherever the keyboard is: in the list, the
    /// tree, or nowhere in particular. What's typed first, then the rest. Not while typing: in the field, Escape cancels
    /// what's typed (see `FilterField`), and a note's text or a property being edited keeps its own Escape.
    /// Nor with a sheet up, and anything else Escape stands for (a button's Cancel or Done) is
    /// done first, instead.
    private func watchEscape() {
        guard escapeMonitor == nil else { return }
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [model] event in
            guard event.keyCode == 53,
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.function, .numericPad]).isEmpty,
                  model.showsFilterTools, model.canClearFilters, let window = model.window, event.window === window,
                  window.attachedSheet == nil, !(window.firstResponder is NSText) else { return event }
            if window.performKeyEquivalent(with: event) { return nil }
            if model.noteFilter.isEmpty { model.clearAllFilters() } else { model.noteFilter = "" }
            return nil
        }
    }

    /// The filter field's height, its corners and the space around it: shaped like the tabs'
    /// rail and a selected sidebar row (see `TopBar.controlHeight`).
    private static var fieldHeight: CGFloat { TopBar.controlHeight }
    private static let fieldPadding: CGFloat = 10
    /// The room above the field (the bar above has its own) and below it.
    private static let topControlsGap: CGFloat = 2
    private static let topControlsPadding: CGFloat = topControlsGap + 8

    private var suggestions: [VaultModel.FilterSuggestion] {
        guard searchFocused, !dismissed else { return [] }
        let found = model.filterSuggestions()
        return model.isChoosingFilter ? found : FilterSuggestionChips.fitting(found, in: filterRowWidth)
    }

    private func pick(_ suggestion: VaultModel.FilterSuggestion) {
        model.pickFilterSuggestion(suggestion)
        searchFocused = true // Ready for more.
    }

    /// The field, and ⋯ beside it. (A row of filters is below, and sort is in the column's bar.)
    private func controlsRow(suggestions: [VaultModel.FilterSuggestion]) -> some View {
        HStack(alignment: .bottom, spacing: TopBar.buttonSpacing) {
            FilterField(isFocused: $searchFocused, height: Self.fieldHeight, suggestions: suggestions,
                        isList: model.isChoosingFilter, highlighted: $highlighted, dismissed: $dismissed, pick: pick)
            if !model.listsArrangedTags { FilterOptionsButton() }
        }
        // In line with the chips and the title above.
        .padding(.leading, NoteListTopBar.titleInset)
        .padding(.trailing, Self.fieldPadding)
    }

    /// The controls pinned at the top: the search field, then the filters as chips (where
    /// suggestions for plain words show too, covering no notes), and, while a filter's being
    /// chosen, the list of them opening down from the field over the notes. That list is in the
    /// same stack, so it grows to hold them (glass reaching outside its view isn't drawn), but
    /// only the controls and chips are measured for the room the list leaves.
    private var topControls: some View {
        let suggestions = suggestions
        return VStack(spacing: 0) {
            if showsTopControls {
                topTools(suggestions: suggestions)
                    // Down out of the bar, and back up into it.
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        // Clipped at the bar's foot, so they slide from under it rather than over the name.
        .clipped()
        .padding(.top, model.topBarHeight)
    }

    /// Whether the filters are pinned at the top: behind the bar's button. The trash has none.
    private var showsTopControls: Bool { model.listsArrangedTags || filterTools.isShown && model.place != .trash }

    private func topTools(suggestions: [VaultModel.FilterSuggestion]) -> some View {
        let isList = model.isChoosingFilter
        return ZStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 0) {
                controlsRow(suggestions: suggestions)
                    .padding(.top, Self.topControlsGap)
                    .padding(.bottom, Self.topControlsPadding - Self.topControlsGap)
                // (Inbox has none to offer.)
                if FilterRow.isShown(for: model) {
                    FilterRow(suggestions: isList ? [] : suggestions, highlighted: highlighted, pick: pick) { filterRowWidth = $0 }
                        .padding(.leading, NoteListTopBar.titleInset)
                        .padding(.trailing, Self.fieldPadding)
                        .padding(.bottom, Self.fieldPadding)
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { controlsHeight = $0 }
            if isList, !suggestions.isEmpty {
                FilterSuggestionList(suggestions: suggestions, highlighted: $highlighted, pick: pick)
                    .padding(.leading, NoteListTopBar.titleInset)
                    .padding(.trailing, Self.fieldPadding)
                    .padding(.top, Self.topControlsGap + Self.fieldHeight + 4)
                    // Room for its shadow, or the clip below cuts it off in a line.
                    .padding(.bottom, 40)
            }
        }
    }

    /// Whether the list shows places rather than notes: the lists of tags and types.
    private var listsPlaces: Bool { model.place == .types || model.place == .tags }

    /// The notes in the current place.
    private var browser: some View {
        SidebarTable(model: model, content: .notes, topInset: showsTopControls ? controlsHeight : 0,
                     onHasItems: { listHasItems = $0 }, onNoteCount: { [listCount = model.listCount] in listCount.shown = $0 },
                     filter: filterTools.tokens + [filterTools.text], letterJump: letterJump)
            .overlay(alignment: .trailing) {
                if model.showsPeopleLetters {
                    // Clear of the bar and filters above the list.
                    LetterScrubber(people: model.store.peopleIndex.lettered(by: model.store.peopleSort)) { letterJump.go?($0) }
                        .padding(.top, model.topBarHeight + (showsTopControls ? controlsHeight : 0) + 6)
                        .padding(.bottom, 6)
                }
            }
            .overlay {
                if model.isFiltering || model.place.isSaved {
                    if !listHasItems, !model.isAwaitingMatches {
                        Text("No matches")
                            .foregroundStyle(.secondary)
                    }
                } else if model.place == .trash ? model.store.trashedNotes.isEmpty : model.notes(in: model.place).isEmpty, model.store.images(in: model.place).isEmpty, !listsPlaces || model.subplaces(of: model.place).isEmpty {
                    if let message = emptyMessage {
                        Text(message)
                            .foregroundStyle(.secondary)
                    }
                } else if model.showsOnlyUnread, !listHasItems {
                    Text("No unread notes")
                        .foregroundStyle(.secondary)
                }
            }
    }
}

extension NoteList {
    /// What an empty place says, or nothing while the index is still being asked.
    fileprivate var emptyMessage: String? {
        switch model.place {
        case .tag: return "No notes have this tag."
        case .properties: return "No notes have properties."
        case .types: return "No notes have a type."
        case .tags: return model.isFiltering ? "No tags found." : "No notes have tags."
        case .trash: return "The trash is empty."
        case .lists: return "No notes are lists."
        case .property, .propertyValue, .kind:
            guard let query = model.place.query, model.store.noteIDs(matching: query) != nil else { return nil }
            if case .property = model.place { return "No notes have this property." }
            if case .kind = model.place { return "No notes are of this type." }
            return "No notes have this value."
        case .inbox, .allNotes: return "Nothing in Inbox."
        case .folder(let path) where model.store.noteCount(of: .folder(path)) > 0: return "Its notes are in the folders inside it."
        default: return "This folder has no notes."
        }
    }
}

/// Empties the trash, after asking: the notes in it go for good.
struct EmptyTrashButton: View {
    @EnvironmentObject private var model: VaultModel
    @State private var isConfirming = false

    var body: some View {
        Button("Empty") { isConfirming = true }
            .buttonStyle(.borderless)
            .disabled(model.trashedNotes.isEmpty)
            .help("Delete every note in the trash now")
            .confirmationDialog("Delete the \(model.trashedNotes.count) notes in the trash for good?", isPresented: $isConfirming) {
                Button("Empty trash", role: .destructive) { model.store.emptyTrash() }
            } message: {
                Text("This can't be undone.")
            }
    }
}

extension SidebarPlace {
    var isTag: Bool {
        if case .tag = self { return true }
        return false
    }

    /// "Work", "Projects" or "work/imprint" (a tag without its "#": its symbol says it's a tag).
    var title: String {
        switch self {
        case .allNotes: "All notes"
        case .folder(let path): FolderTree.name(of: path)
        case .tag(let tag): tag
        case .everything: "All notes"
        case .bookmarks: "Bookmarks"
        case .trash: "Trash"
        case .properties: "Properties"
        case .property(let name): name
        case .propertyValue(_, let value): PropertyValueText.shown(value)
        case .types: "Types"
        case .tags: "Tags"
        case .kind(_, let name): NoteKinds.plural(name)
        case .lists: "Lists"
        case .recent: "Recent"
        case .saved: "Filter"
        case .inbox: "Inbox"
        }
    }

    /// The last part only: "imprint" for work/imprint, under its parent in the tag list.
    var shortName: String {
        switch self {
        case .tag(let tag): tag.split(separator: "/").last.map(String.init) ?? tag
        default: title
        }
    }
}

/// The filter field, at the top of the note list: what's typed, looked for in titles and text, with
/// what's filtering as chips below it (see `FilterRow`). Return or ↓ opens the first note found and
/// moves to the list, leaving what's typed. Filters the words could mean are suggested in the
/// row below (Tab goes to them), or listed under the field while one's being chosen (`#`,
/// `status:`: ↓ goes to them); picking one makes it a chip. Terms typed in full (`#work`,
/// `has:read`) become chips at a space. Escape cancels.
private struct FilterField: View {
    @EnvironmentObject private var model: VaultModel
    /// The filter's text and terms (see `FilterToolsState`): watched here, not through the model.
    @EnvironmentObject private var filterTools: FilterToolsState
    var isFocused: FocusState<Bool>.Binding
    /// The sidebar's row height, so the field is as tall as a selected row.
    let height: CGFloat
    /// What the word being typed could mean (worked out by the list, which draws them).
    let suggestions: [VaultModel.FilterSuggestion]
    /// Whether they're listed under the field, not in the row of filters.
    let isList: Bool
    /// The suggestion chosen with the keys, if any.
    @Binding var highlighted: Int?
    /// The list put away until the text changes.
    @Binding var dismissed: Bool
    let pick: (VaultModel.FilterSuggestion) -> Void

    /// On to the notes found.
    private func finish() {
        model.takeTypedTerms(finished: true)
        filterTools.openTopNote?()
    }

    private func pickHighlighted() -> KeyPress.Result {
        guard let highlighted, suggestions.indices.contains(highlighted) else { return .ignored }
        pick(suggestions[highlighted])
        return .handled
    }

    /// Tab: along the suggestions in the row, then on to the notes. From the list of filters,
    /// picks the one highlighted, or moves on. ⇧Tab goes back along the row.
    private func tab(back: Bool) -> KeyPress.Result {
        guard !model.noteFilter.isEmpty else { return .ignored }
        if back {
            guard !isList, let at = highlighted else { return .ignored }
            highlighted = at == 0 ? nil : at - 1
            return .handled
        }
        if isList {
            if pickHighlighted() == .handled { return .handled }
        } else if (highlighted ?? -1) + 1 < suggestions.count {
            highlighted = (highlighted ?? -1) + 1
            return .handled
        }
        finish()
        return .handled
    }

    var body: some View {
        field
        .help("Search titles and text. Return opens the first note found.")
        // Backspace in an empty field takes the last token away. (The text field takes the
        // key before `onKeyPress` would see it.)
        .onAppear {
            deleteMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [model] event in
                guard event.keyCode == 51, isFocused.wrappedValue, model.noteFilter.isEmpty, !model.filterTokens.isEmpty,
                      event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty else { return event }
                model.filterTokens.removeLast()
                return nil
            }
        }
        .onDisappear {
            if let deleteMonitor { NSEvent.removeMonitor(deleteMonitor) }
            deleteMonitor = nil
        }
    }

    private var field: some View {
        let suggestions = suggestions
        return HStack(spacing: 4) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .padding(.trailing, 2)
            TextField(model.listsArrangedTags ? "Find a tag" : "Search", text: $model.noteFilter)
                .textFieldStyle(.plain)
                .focused(isFocused)
                .frame(minWidth: 40)
                .onSubmit(finish)
                .onKeyPress(.downArrow) {
                    guard isList, !suggestions.isEmpty else { finish(); return .handled }
                    highlighted = min((highlighted ?? -1) + 1, suggestions.count - 1)
                    return .handled
                }
                .onKeyPress(.upArrow) {
                    guard isList, !suggestions.isEmpty else { return .ignored }
                    // Up from the top puts the list away.
                    if let current = highlighted, current > 0 { highlighted = current - 1 } else { (highlighted, dismissed) = (nil, true) }
                    return .handled
                }
                .onKeyPress(.return) { pickHighlighted() }
                .onKeyPress(keys: [.tab, KeyEquivalent("\u{19}")]) { tab(back: $0.modifiers.contains(.shift) || $0.key != .tab) }
                .onKeyPress(.escape) {
                    if isList, !suggestions.isEmpty {
                        (highlighted, dismissed) = (nil, true)
                    } else {
                        // Cancels the search. (What's picked stays, in the chips below.)
                        model.noteFilter = ""
                        filterTools.takeKeyboard?()
                    }
                    return .handled
                }
                .onChange(of: model.noteFilter) {
                    highlighted = nil
                    dismissed = false
                    model.takeTypedTerms()
                }
            // Only what's typed: each chip has its ×, and Clear is at the end of their row.
            if !model.noteFilter.isEmpty {
                Button {
                    model.noteFilter = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.tertiary)
                .help("Clear text")
            }
        }
        .padding(.leading, 10)
        .padding(.trailing, 8)
        .frame(height: height)
        .background(Color.primary.opacity(LightLook.now.fillsSearchField ? 0.06 : 0), in: RoundedRectangle(cornerRadius: TopBar.controlCornerRadius, style: .continuous))
    }

    @State private var deleteMonitor: Any?
}

/// One chip: its name (a click offers Leave Out or Include, and Remove, for a term), and ×.
struct FilterChip: View {
    @EnvironmentObject private var model: VaultModel
    /// The filter's text and terms (see `FilterToolsState`): watched here, not through the model.
    @EnvironmentObject private var filterTools: FilterToolsState
    let label: String
    let negated: Bool
    let help: String
    /// The term it stands for; nil for Only Unread, which is the place's, not a term.
    var term: String?
    let remove: () -> Void
    @State private var anchor = MenuAnchor.Holder()
    @State private var isHovering = false

    static let height = LightLook.chipHeight
    /// Between lines of filters: a point more than between filters on a line (6), to look the same.
    nonisolated static let lineSpacing: CGFloat = 7

    init(label: String, negated: Bool, help: String, remove: @escaping () -> Void) {
        self.label = label
        self.negated = negated
        self.help = help
        self.remove = remove
    }

    init(term: String) {
        self.label = FilterText.label(of: term)
        self.negated = term.hasPrefix("-")
        self.help = negated ? "Notes without this. Click to include it." : "Click to leave these out"
        self.term = term
        self.remove = {}
    }

    var body: some View {
        HStack(spacing: 2) {
            Text(label)
                .lineLimit(1)
                .truncationMode(.middle)
                .raisedInChip()
                .padding(.leading, chipInset(8))
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                .background(MenuAnchor(holder: anchor))
                .onTapGesture { showMenu() }
                .help(help)
            if LightLook.now.isOneShape {
                ChipRemove(help: "Remove", isBlue: !negated, action: removeIt)
            } else {
                Button(action: removeIt) {
                    Image(systemName: "xmark")
                        .font(.system(size: 9, weight: .semibold))
                        .frame(width: 18, height: Self.height)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Remove")
                .padding(.trailing, 2)
            }
        }
        .font(.callout)
        .frame(height: Self.height)
        .foregroundStyle(negated ? AnyShapeStyle(.secondary) : AnyShapeStyle(Color.accentColor))
        .background { FilterFace(isFaint: negated, isLit: isHovering) }
        .onHover { isHovering = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(label)
        .accessibilityAction(named: "Remove") { removeIt() }
    }

    private func removeIt() {
        if let term { model.filterTokens.removeAll { $0 == term } } else { remove() }
    }

    private func showMenu() {
        guard let view = anchor.view else { return }
        let menu = NSMenu()
        if let term {
            menu.addItem(BlockMenuItem(term.hasPrefix("-") ? "Include" : "Leave Out") {
                model.turnFilterRound(term)
            })
        }
        menu.addItem(BlockMenuItem("Remove") { removeIt() })
        // Below the chip: the list is beneath.
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: -4), in: view)
    }
}

/// Lays its views out in rows, left to right, starting a new row when the next doesn't fit;
/// one wider than a row gets the row's width (and shortens).
struct ChipFlowLayout: Layout {
    var spacing: CGFloat = 6
    var lineSpacing: CGFloat = 6

    private struct Placed { var index: Int; var origin: CGPoint; var width: CGFloat }

    private func arrange(width: CGFloat, subviews: Subviews) -> (placed: [Placed], size: CGSize) {
        var placed: [Placed] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, widest: CGFloat = 0
        for (index, view) in subviews.enumerated() {
            let ideal = view.sizeThatFits(.unspecified)
            // Too long for a line, one may have a shorter form (a filter by many values).
            let w = ideal.width <= width ? ideal.width : min(view.sizeThatFits(ProposedViewSize(width: width, height: nil)).width, width)
            if x > 0, x + w > width {
                x = 0
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            placed.append(Placed(index: index, origin: CGPoint(x: x, y: y), width: w))
            x += w + spacing
            widest = max(widest, x - spacing)
            rowHeight = max(rowHeight, ideal.height)
        }
        return (placed, CGSize(width: widest, height: placed.isEmpty ? 0 : y + rowHeight))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let result = arrange(width: proposal.width ?? .infinity, subviews: subviews)
        return CGSize(width: proposal.width ?? result.size.width, height: result.size.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for item in arrange(width: bounds.width, subviews: subviews).placed {
            subviews[item.index].place(at: CGPoint(x: bounds.minX + item.origin.x, y: bounds.minY + item.origin.y),
                                       anchor: .topLeading, proposal: ProposedViewSize(width: item.width, height: nil))
        }
    }
}

/// The filters that match one being typed (`#gar`, `status:`), under the field.
private struct FilterSuggestionList: View {
    let suggestions: [VaultModel.FilterSuggestion]
    @Binding var highlighted: Int?
    let pick: (VaultModel.FilterSuggestion) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(suggestions.enumerated()), id: \.element.id) { index, suggestion in
                let isOn = highlighted == index
                HStack(spacing: 8) {
                    Image(systemName: suggestion.symbol)
                        .frame(width: 16)
                        .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                    Text(suggestion.label)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer(minLength: 8)
                    if let count = suggestion.count {
                        Text(count.formatted())
                            .monospacedDigit()
                            .foregroundStyle(isOn ? AnyShapeStyle(.white.opacity(0.8)) : AnyShapeStyle(.tertiary))
                    }
                }
                .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.primary))
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(isOn ? Color.accentColor : .clear, in: RoundedRectangle(cornerRadius: menuCorner(7), style: .continuous))
                .contentShape(Rectangle())
                .lightsWhenPointedAt(index, $highlighted)
                .onTapGesture { pick(suggestion) }
                .accessibilityAddTraits(.isButton)
            }
        }
        .padding(5)
        .frame(maxWidth: .infinity, alignment: .leading)
        // Floating over the list as a menu does, so in glass as menus are.
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: Corners.panel(12, inset: 5, ofRows: true), style: .continuous))
    }
}

private struct RenameSheet: View {
    @EnvironmentObject private var model: VaultModel
    @Environment(\.dismiss) private var dismiss
    let note: Note
    @State private var title = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rename note")
                .font(.headline)
            TextField("Name", text: $title)
                .frame(idealWidth: 320, maxWidth: .infinity)
                .onSubmit(rename)
            Text("Links to this note will be updated.")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Rename", action: rename)
                    .keyboardShortcut(.defaultAction)
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .onAppear { title = note.title }
    }

    private func rename() {
        model.rename(note, to: title)
        dismiss()
    }
}

/// Renames a property, a value or a tag in every note that has it.
/// The images no note shows, found from the index: each can be shown in the Finder, and all
/// moved to the Trash, from where the Finder can put them back.
private struct UnusedImagesSheet: View {
    @EnvironmentObject private var model: VaultModel
    @Environment(\.dismiss) private var dismiss
    @State private var images: [VaultImage]?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Unused images")
                .font(.headline)
            Group {
                if let images, images.isEmpty {
                    Text("Every image in the vault is shown in a note.")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let images {
                    List(images) { image in
                        HStack {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(image.name)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text((image.path as NSString).deletingLastPathComponent.isEmpty ? "Top of the vault" : (image.path as NSString).deletingLastPathComponent)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([image.url]) }
                                .buttonStyle(.link)
                        }
                    }
                    .listStyle(.bordered(alternatesRowBackgrounds: true))
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(width: 440, height: 280)
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 440, alignment: .leading)
            HStack {
                Spacer()
                Button("Close", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Move to Trash") {
                    if let images { model.store.trashUnusedImages(images) }
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(images?.isEmpty ?? true)
            }
        }
        .padding(20)
        .task { images = await model.store.unusedImages() }
    }

    private var detail: String {
        guard let images, !images.isEmpty else { return "No note embeds or links to these." }
        let count = images.count == 1 ? "This image isn’t" : "These \(images.count) images aren’t"
        return "\(count) embedded or linked in any note. Moved to the Trash, they can be put back from the Finder."
    }
}

/// Renames a tag or property, or changes a value, in every note: from the sidebar, or a
/// property from Settings (with no window to follow it in).
struct RenameAcrossVaultSheet: View {
    @Environment(\.dismiss) private var dismiss
    let rename: VaultStore.VaultRename
    let store: VaultStore
    var model: VaultModel?
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(heading)
                .font(.headline)
            TextField("Name", text: $name)
                .frame(idealWidth: 320, maxWidth: .infinity)
                .onSubmit(apply)
            Text(detail)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(idealWidth: 320, maxWidth: .infinity, alignment: .leading)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button(isValue ? "Change" : "Rename", action: apply)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || name == rename.current)
            }
        }
        .padding(20)
        .onAppear { name = rename.current }
    }

    private var isValue: Bool {
        if case .value = rename { return true }
        return false
    }

    private var heading: String {
        switch rename {
        case .property: "Rename property"
        case .value(let name, _): "Change value of \(name)"
        case .tag: "Rename tag"
        }
    }

    private var place: SidebarPlace {
        switch rename {
        case .property(let name): .property(name)
        case .value(let name, let value): .propertyValue(name, value)
        case .tag(let tag): .tag(tag)
        }
    }

    private var detail: String {
        let count = store.noteCount(of: place)
        let notes = count == 1 ? "1 note" : "\(count) notes"
        return switch rename {
        case .property: "Renamed in \(notes). Their values stay as they are."
        case .value: "Changed in \(notes)."
        case .tag: "Renamed in \(notes). Tags nested in it stay there."
        }
    }

    private func apply() {
        let new = name.trimmingCharacters(in: .whitespaces)
        guard !new.isEmpty, new != rename.current else { return }
        dismiss()
        store.rename(rename, to: new)
        // Listed in the sidebar: listed by its new name.
        if case .property(let old) = rename, store.showsInSidebar(property: old) {
            store.sidebarProperties = store.sidebarProperties.map { $0.caseInsensitiveCompare(old) == .orderedSame ? new : $0 }
        }
        // Still browsing what was renamed: follow it to its new name.
        guard let model else { return }
        switch (rename, model.place) {
        case (.property(let old), .property(let current)) where old == current: model.browse(.property(new))
        case (.value(let property, let old), .propertyValue(let name, let current)) where old == current && property == name:
            model.browse(.propertyValue(property, new))
        case (.tag(let old), .tag(let current)) where old.lowercased() == current.lowercased(): model.browse(.tag(new))
        default: break
        }
    }
}

private struct RenameFolderSheet: View {
    @EnvironmentObject private var model: VaultModel
    @Environment(\.dismiss) private var dismiss
    let path: String
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Rename folder")
                .font(.headline)
            TextField("Name", text: $name)
                .frame(idealWidth: 320, maxWidth: .infinity)
                .onSubmit(rename)
            Text("Links to what’s in it will be updated.")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Rename", action: rename)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!canRename)
            }
        }
        .padding(20)
        .onAppear { name = FolderTree.name(of: path) }
    }

    private var canRename: Bool {
        let new = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return !new.isEmpty && new != FolderTree.name(of: path)
    }

    private func rename() {
        guard canRename else { return }
        dismiss()
        model.renameFolder(path, to: name)
    }
}

private struct NewFolderSheet: View {
    @EnvironmentObject private var model: VaultModel
    @Environment(\.dismiss) private var dismiss
    let parent: String
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New folder")
                .font(.headline)
            TextField("Name", text: $name)
                .frame(idealWidth: 320, maxWidth: .infinity)
                .onSubmit(create)
            Text("In " + ([model.root?.lastPathComponent ?? "Vault"] + parent.split(separator: "/").map(String.init)).joined(separator: " › "))
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Create", action: create)
                    .keyboardShortcut(.defaultAction)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
    }

    private func create() {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return }
        model.createFolder(named: name, in: parent)
        dismiss()
    }
}

/// Choosing a template to start a new note from, with a name. (Applying one to a note is
/// done in the palette.)
private struct TemplatePicker: View {
    @EnvironmentObject private var model: VaultModel
    @Environment(\.dismiss) private var dismiss
    @State private var selection: URL?
    @State private var name = ""

    /// The sheet's width; everything in it spans it, inside even margins.
    private static let width: CGFloat = 400
    private static let margin: CGFloat = 20

    var body: some View {
        let templates = model.templates
        let density = model.sidebarDensity
        VStack(alignment: .leading, spacing: 14) {
            Text("New note from template")
                .font(.headline)
            if templates.isEmpty {
                Text(model.settings.templatesFolder.isEmpty
                     ? "No templates folder is set. Choose one in Settings, under Templates."
                     : "There are no templates in “\(model.settings.templatesFolder)”.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                // As the sidebar's list: its row size (compact or comfortable) and its selection.
                List(templates, id: \.url, selection: $selection) { template in
                    Label(template.name, systemImage: "doc.text")
                }
                .listStyle(.sidebar)
                .scrollContentBackground(.hidden)
                .environment(\.sidebarRowSize, density == .compact ? .small : .medium)
                .contextMenu(forSelectionType: URL.self, menu: { _ in }, primaryAction: { _ in choose() })
                // As tall as its rows, up to about eight; then it scrolls.
                .frame(height: min(CGFloat(templates.count), 8) * density.rowHeight + 16)
                .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.quaternary.opacity(0.5)))
                .onAppear { selection = templates.first?.url }
                TextField("Name (or leave it to the first line)", text: $name)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(choose)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Create", action: choose)
                    .keyboardShortcut(.defaultAction)
                    .disabled(selection == nil)
            }
        }
        .padding(Self.margin)
        .frame(width: Self.width)
    }

    private func choose() {
        guard let selection else { return }
        dismiss()
        model.createNote(fromTemplate: selection, titled: name)
    }
}


/// Chooses a folder to move a note into.
private struct MoveSheet: View {
    @EnvironmentObject private var model: VaultModel
    @Environment(\.dismiss) private var dismiss
    let notes: [Note]
    @State private var filter = ""
    @State private var selection: String?

    /// Every folder ("" is the vault root), filtered as you type, except the one the notes
    /// are all in already.
    private var folders: [String] {
        let all = [""] + model.folderTree.noteCounts.keys.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        let current = Set(notes.map { FolderTree.folder(of: $0.id) })
        return all.filter { !(current.count == 1 && current.contains($0)) && (filter.isEmpty || $0.localizedCaseInsensitiveContains(filter)) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(notes.count == 1 ? "Move “\(notes[0].title)”" : "Move \(notes.count) notes")
                .font(.headline)
            TextField("Filter folders", text: $filter)
            // The rows' edges on the field's, their icons where its text starts.
            List(folders, id: \.self, selection: $selection) { folder in
                Label(folder.isEmpty ? "Vault (top level)" : folder, systemImage: "folder")
                    .lineLimit(1)
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .frame(height: 260)
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("Move", action: move)
                    .keyboardShortcut(.defaultAction)
                    .disabled(selection == nil)
            }
        }
        .padding(20)
        .frame(width: 400)
        .onChange(of: filter) { selection = folders.first }
    }

    private func move() {
        guard let selection else { return }
        dismiss()
        model.move(notes, toFolder: selection)
    }
}

/// "Updated links in 12 notes", after a rename or move. Click it to see which (each opens);
/// it goes after a few seconds, unless the pointer is on it or it's open.
private struct LinkUpdateNotice: View {
    @EnvironmentObject private var model: VaultModel
    @EnvironmentObject private var store: VaultStore
    let update: VaultStore.LinkUpdate
    @State private var isShowingNotes = false
    @State private var isHovering = false

    var body: some View {
        Button { isShowingNotes.toggle() } label: {
            Label(text, systemImage: "link")
                .padding(.horizontal, 14)
                .padding(.vertical, 7)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .modifier(NoticeBackground())
        .onHover { isHovering = $0 }
        .help("Show the notes")
        .popover(isPresented: $isShowingNotes, arrowEdge: .top) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(update.notes, id: \.self) { id in
                    Button(model.note(id)?.title ?? (id as NSString).deletingPathExtension) {
                        model.selection = id
                        isShowingNotes = false
                    }
                    .buttonStyle(.link)
                    .padding(.vertical, 2)
                }
            }
            .padding(12)
            .frame(minWidth: 220, maxHeight: 360, alignment: .topLeading)
        }
        .task(id: update.id) { await dismissLater() }
    }

    private var text: String {
        update.notes.count == 1 ? "Updated the link in 1 note" : "Updated links in \(update.notes.count) notes"
    }

    private func dismissLater() async {
        try? await Task.sleep(nanoseconds: 4_000_000_000)
        while isHovering || isShowingNotes {
            try? await Task.sleep(nanoseconds: 500_000_000)
            if Task.isCancelled { return }
        }
        if store.linkUpdate?.id == update.id { store.linkUpdate = nil }
    }
}

/// "Renamed #work to #job in 12 notes", with Undo; it goes after a few seconds, unless the
/// pointer is on it.
private struct VaultChangeNoticeView: View {
    @EnvironmentObject private var store: VaultStore
    let notice: VaultStore.VaultChangeNotice
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 10) {
            if notice.isWorking {
                ProgressView().controlSize(.small)
                Text(notice.text)
            } else {
                Label(notice.text, systemImage: notice.symbol)
            }
            if notice.undoesTrash, notice.canUndo, let undo = store.undoTrash {
                Button("Undo") { undo() }
                    .buttonStyle(.link)
            } else if notice.undoesMove, notice.canUndo {
                if let undo = store.undoMove {
                    Button("Undo") { undo() }
                        .buttonStyle(.link)
                }
            } else if notice.undoesTopics, notice.canUndo {
                Button("Undo") { store.undoTopicChange() }
                    .buttonStyle(.link)
            } else if !notice.undoesTrash, notice.canUndo, store.lastVaultChange != nil {
                Button("Undo") { store.undoLastVaultChange() }
                    .buttonStyle(.link)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .modifier(NoticeBackground())
        .onHover { isHovering = $0 }
        .task(id: notice.id) {
            if notice.isWorking { return } // Replaced when the work is done.
            try? await Task.sleep(nanoseconds: notice.isWarning ? 10_000_000_000 : notice.canUndo ? 8_000_000_000 : 3_000_000_000)
            while isHovering {
                try? await Task.sleep(nanoseconds: 500_000_000)
                if Task.isCancelled { return }
            }
            if store.vaultChangeNotice?.id == notice.id { store.vaultChangeNotice = nil }
        }
    }
}

/// Glass on macOS 26, a material before.
private struct NoticeBackground: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.glassEffect(.regular.interactive(), in: .capsule)
        } else {
            content.background(.regularMaterial, in: Capsule())
                .shadow(color: .black.opacity(0.12), radius: 8, y: 2)
        }
    }
}

/// The `#tag` words in a search, which filter its results by tag.
enum SearchTags {
    static func tags(in query: String) -> [String] {
        query.split(whereSeparator: \.isWhitespace).filter { $0.hasPrefix("#") && $0.count > 1 }.map { String($0.dropFirst()) }
    }

    static func removing(_ tag: String, from query: String) -> String {
        query.split(whereSeparator: \.isWhitespace).filter { $0 != "#" + tag }.joined(separator: " ")
    }
}

/// A property value as the sidebar names it: a link without its brackets.
enum PropertyValueText {
    static func shown(_ value: String) -> String {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("[["), trimmed.hasSuffix("]]"), trimmed.count > 4 else { return trimmed.isEmpty ? "Empty" : trimmed }
        let inside = String(trimmed.dropFirst(2).dropLast(2))
        return inside.split(separator: "|", maxSplits: 1).last.map(String.init) ?? inside
    }
}
