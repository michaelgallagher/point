import ClipKit
import IndexKit
import SwiftUI
import VaultKit

/// Where the app can go: a note, or one of the lists of notes.
enum Route: Hashable {
    case note(Note.ID)
    case notes, bookmarks, recent, tags, types
    /// Every place, a folder unfolding to what's in it.
    case places
    /// A filter saved on the Mac, by its ID.
    case filter(String)
    /// Everyone the notes name, and one of them.
    case people
    case person(String)
    /// Every list note.
    case lists
    /// A kind's notes: those whose `type` is its name.
    case kind(String)
    case tag(String)
    case folder(String)
    case deleted
}

/// Home: the places pinned to it, then every place, a page of their own, then the notes last
/// opened on this phone. Settings at the top right. Along the bottom: the
/// search field, and New note. Every other list has Sort (where it can be sorted) at the top.
struct HomeScreen: View {
    @EnvironmentObject private var store: PhoneStore
    @ObservedObject private var quickActions = QuickActions.shared
    @State private var path: [Route] = []
    /// The note just made with New Note, which opens with the cursor in its title.
    @State private var newNote: Note.ID?
    @State private var showsSettings = false
    @State private var editsPins = false
    @State private var editsPlaces = false
    /// Whether the note being worked on has had its chance to reopen, once, at launch.
    @State private var hasResumed = false
    #if DEBUG
    @State private var hasMadeNote = false
    #endif
    /// New Folder: where it goes ("" for the top level), and the name being typed.
    @State private var newFolderParent: String?
    @State private var newFolderName = ""
    @State private var folderProblem: String?
    /// The folder being moved, while choosing where to.
    @State private var movingFolder: String?
    @State private var renamingFolder: String?
    @State private var renamedFolder = ""
    @State private var renameProblem: String?
    @State private var moveProblem: String?
    /// How many of the notes last opened home shows.
    static let recentOnHome = 5

    var body: some View {
        NavigationStack(path: $path) {
            home
                .pageTitle("Home")
                .navigationDestination(for: Route.self, destination: destination)
                .refreshable { await store.reload() }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button("Settings", systemImage: "gear") { showsSettings = true }
                    }
                }
                .pageBar(add { createNote() })
        }
        // The bars' search field, the same one from page to page, over them.
        .overlay { SearchCapsule() }
        // Search, over the bars and pages, opening out from the bar's field. Nothing under it moves.
        .overlay { SearchLayerHost() }
        .alert("New folder", isPresented: Binding(get: { newFolderParent != nil }, set: { if !$0 { newFolderParent = nil } })) {
            TextField("Name", text: $newFolderName)
            Button("Cancel", role: .cancel) {}
            Button("Create", action: createFolder)
        } message: {
            Text(newFolderParent.map { $0.isEmpty ? "In the vault root." : "Inside “\(($0 as NSString).lastPathComponent)”." } ?? "")
        }
        .alert("Couldn’t make the folder", isPresented: Binding(get: { folderProblem != nil }, set: { if !$0 { folderProblem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(folderProblem ?? "")
        }
        .alert("Couldn’t move the folder", isPresented: Binding(get: { moveProblem != nil }, set: { if !$0 { moveProblem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(moveProblem ?? "")
        }
        .alert("Rename folder", isPresented: Binding(get: { renamingFolder != nil }, set: { if !$0 { renamingFolder = nil } })) {
            TextField("Name", text: $renamedFolder)
            Button("Cancel", role: .cancel) {}
            Button("Rename", action: renameFolder)
        } message: {
            Text("Links to what’s in it will be updated.")
        }
        .alert("Couldn’t rename the folder", isPresented: Binding(get: { renameProblem != nil }, set: { if !$0 { renameProblem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(renameProblem ?? "")
        }
        .alert("Some things weren’t updated", isPresented: Binding(get: { store.folderProblem != nil }, set: { if !$0 { store.folderProblem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.folderProblem ?? "")
        }
        .sheet(isPresented: Binding(get: { movingFolder != nil }, set: { if !$0 { movingFolder = nil } })) {
            if let movingFolder {
                FolderPicker(title: "Move folder", current: FolderTree.parent(of: movingFolder), moving: movingFolder) { moveFolder(movingFolder, into: $0) }
                    .environmentObject(store)
            }
        }
        .alert("Couldn’t delete the note", isPresented: Binding(get: { store.trashProblem != nil }, set: { if !$0 { store.trashProblem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.trashProblem ?? "")
        }
        .confirmationDialog("Saved already?", isPresented: Binding(get: { store.clipQuestion != nil }, set: { shown in
            if !shown, let question = store.clipQuestion {
                store.clipQuestion = nil
                question.answer(.cancel)
            }
        }), titleVisibility: .visible, presenting: store.clipQuestion) { question in
            ForEach(question.matches) { match in
                Button("Open “\(match.title)”") {
                    store.clipQuestion = nil
                    question.answer(.open(match.id))
                }
            }
            Button("Clip anyway") {
                store.clipQuestion = nil
                question.answer(.clip)
            }
            Button("Cancel", role: .cancel) {
                store.clipQuestion = nil
                question.answer(.cancel)
            }
        } message: { question in
            Text("“\(question.title)” may be in your notes already:\n"
                 + question.matches.map { "“\($0.title)”: \($0.why.lowercased())" }.joined(separator: "\n"))
        }
        .alert("Couldn’t mark the note", isPresented: Binding(get: { store.listProblem != nil }, set: { if !$0 { store.listProblem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.listProblem ?? "")
        }
        .alert("Open this link?", isPresented: Binding(get: { store.linkToConfirm != nil }, set: { if !$0 { store.linkToConfirm = nil } }),
               presenting: store.linkToConfirm) { url in
            Button("Cancel", role: .cancel) {}
            Button("Open") { store.openConfirmed(url) }
        } message: { url in
            Text(url.absoluteString.count > 200 ? String(url.absoluteString.prefix(200)) + "…" : url.absoluteString)
        }
        .alert("No app opens this link", isPresented: $store.linkDidNotOpen) {
            Button("OK", role: .cancel) {}
        }
        .sheet(isPresented: $showsSettings) { SettingsScreen().environmentObject(store) }
        .sheet(isPresented: $editsPins) {
            NavigationStack {
                PinsEditor().toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { editsPins = false } }
                }
            }
            .environmentObject(store)
        }
        .sheet(isPresented: $editsPlaces) {
            NavigationStack {
                PlacesEditor().toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done", systemImage: "checkmark") { editsPlaces = false } }
                }
            }
            .environmentObject(store)
        }
        .onChange(of: quickActions.newNoteRequests) { _, _ in if quickActions.takeNewNote() { quickNote() } }
        // A note made from a list's "New book": opened as a new note is, its title to type.
        .onChange(of: store.openNewNote) { _, id in
            guard let id else { return }
            store.openNewNote = nil
            newNote = id
            path.append(.note(id))
        }
        .onChange(of: store.linkedRoute) { _, route in
            guard let route else { return }
            store.linkedRoute = nil
            go(to: route)
        }
        .onAppear { if quickActions.takeNewNote() { quickNote() } }
        .onChange(of: path) { _, path in
            if case .note? = path.last { SearchCapsulePlace.shared.isOnNote = true } else { SearchCapsulePlace.shared.isOnNote = false }
            // Home, or another note: that's the end of coming back to this one.
            guard let working = store.workingOn?.note.id else { return }
            if case .note(let id)? = path.last, store.currentID(id) == working { return }
            store.stopWorking()
        }
        .onChange(of: store.notes) { _, notes in
            if !hasResumed, !notes.isEmpty {
                hasResumed = true
                if path.isEmpty, let id = store.resumeWorking() { path = [.note(id)] }
            }
            // `-SpikeTypeTest YES` opens the long note by itself, to time typing in it.
            if UserDefaults.standard.bool(forKey: "SpikeTypeTest"), path.isEmpty,
               let long = notes.first(where: { $0.title == PhoneVault.longTitle }) {
                path = [.note(long.id)]
            }
            #if DEBUG
            // `-PhoneOpenNote "Folder/Note.md"` opens that note at launch, for trying it out, in
            // place of the note being worked on.
            // `-PhoneOpenTag design`, that tag's page; `-PhoneOpenTag ""`, the list of them.
            if let tag = UserDefaults.standard.string(forKey: "PhoneOpenTag"), path.isEmpty, !notes.isEmpty { path = tag.isEmpty ? [.tags] : [.tags, .tag(tag)] }
            // `-PhoneMarkInList "Folder/Note.md"` marks that note complete, as from a list; then, 2 seconds
            // apart, undoes that, and does it again.
            if let id = UserDefaults.standard.string(forKey: "PhoneMarkInList"), !notes.isEmpty, !hasMadeNote {
                hasMadeNote = true
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) { path = [] }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    // (One that's complete already is marked incomplete.)
                    if store.note(id).map(store.isRead) == true { store.markUnread(id) } else { store.markReadAndFile(id) }
                }
                // (`-PhoneThenOpen "Sources/Note.md"` opens it there in between.)
                if let id = UserDefaults.standard.string(forKey: "PhoneThenOpen") {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { path = [.note(id)] }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) { store.marks.undo() }
                DispatchQueue.main.asyncAfter(deadline: .now() + 6) { store.marks.redo() }
            }
            // `-PhoneMakeNote 3` makes a new note, as New note does, that many seconds after launch.
            if case let wait = UserDefaults.standard.double(forKey: "PhoneMakeNote"), wait > 0, !notes.isEmpty, !hasMadeNote {
                hasMadeNote = true
                DispatchQueue.main.asyncAfter(deadline: .now() + wait) {
                    // (With `-PhoneThenOpen "Folder/Note.md"`, opens that note instead.)
                    if let id = UserDefaults.standard.string(forKey: "PhoneThenOpen") { path.append(.note(id)) } else { createNote() }
                }
                // (And `-PhoneThenBack 2` goes back that many seconds later.)
                let back = UserDefaults.standard.double(forKey: "PhoneThenBack")
                if back > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + wait + back) { if !path.isEmpty { path.removeLast() } } }
            }
            // `-PhoneOpenPlaces YES`, all places; `-PhoneOpenFilter "With Sam"`, that saved filter.
            if UserDefaults.standard.bool(forKey: "PhoneOpenPlaces"), path.isEmpty, !notes.isEmpty { path = [.places] }
            if let name = UserDefaults.standard.string(forKey: "PhoneOpenFilter"), path.isEmpty, !notes.isEmpty,
               let filter = store.savedFilters.first(where: { $0.name == name }) { path = [.filter(filter.id)] }
            // `-PhoneOpenFolder Work`, that folder's page; `/`, all notes.
            if let folder = UserDefaults.standard.string(forKey: "PhoneOpenFolder"), path.isEmpty, !notes.isEmpty { path = [folder == "/" ? .notes : .folder(folder)] }
            // `-PhoneOpenPerson "Sam Lee"`, that person's page; `-PhoneOpenPerson ""`, the list of them.
            if let person = UserDefaults.standard.string(forKey: "PhoneOpenPerson"), path.isEmpty, !notes.isEmpty { path = person.isEmpty ? [.people] : [.people, .person(person)] }
            if let id = UserDefaults.standard.string(forKey: "PhoneOpenNote"), path.count < 2, path != [.note(id)], notes.contains(where: { $0.id == id }) {
                path = [.note(id)]
            }
            // (`-PhoneShowRelated YES` then opens its related notes: see `NoteSession`.)
            #endif
        }
    }

    /// The blue New note, making a note with `create`; a long press offers the kinds, and
    /// clipping a copied link.
    private func add(_ create: @escaping () -> Void) -> PageTool {
        .add(create, more: AnyView(KindsMenu(store: store) { createNote(kind: $0, template: $1) }))
    }

    private func newFolderButton(in parent: String) -> some View {
        Button("New folder", systemImage: "folder.badge.plus") {
            newFolderName = ""
            newFolderParent = parent
        }
    }

    private var home: some View {
        List {
            if store.hasScanned {
                let pins = store.pins
                if !pins.isEmpty {
                    Section {
                        ForEach(pins, id: \.self) { place in
                            PlaceLink(place: place).contextMenu {
                                PinButton(place: place)
                                Button("Edit pinned", systemImage: "arrow.up.arrow.down") { editsPins = true }
                            }
                        }
                    } header: {
                        HStack {
                            Text("Pinned")
                            Spacer()
                            Button("Edit") { editsPins = true }
                                .font(.body)
                                .accessibilityLabel("Edit pinned")
                        }
                    }
                }
                Section {
                    NavigationLink(value: Route.places) { PlaceRow(title: "All places", symbol: "list.bullet", count: nil) }
                }
                .listSectionSpacing(12)
            }
            let recent = store.recentlyOpened(limit: Self.recentOnHome, excluding: nil)
            if !recent.isEmpty {
                Section("Recent") {
                    ForEach(recent) { note in NoteLink(note: note) }
                    NavigationLink(value: Route.recent) {
                        Text("Show all").foregroundStyle(Color.accentColor)
                    }
                }
            }
        }
        .countsFilters()
        .task(id: [store.isReady ? 1 : 0, store.indexUpdates]) { store.keepPins() }
        // Which notes are lists, for Lists and to mark them: again as the index changes.
        .task(id: store.indexUpdates) { await store.loadLists() }
        // Not until the vault's been read: at launch, it showed for a moment before the notes.
        .overlay { if store.hasScanned, store.notes.isEmpty { ContentUnavailableView("No notes", systemImage: "doc.text",
            description: Text(PhoneVault.isOwnFolder ? "Copy notes into Point’s folder in the Files app, or choose your vault in Settings."
                              : "This folder has no notes yet. Choose another vault in Settings.")) } }
    }

    @ViewBuilder private func destination(_ route: Route) -> some View {
        switch route {
        case .note(let id):
            // By its ID now: renamed from its title, it keeps its screen.
            if let note = store.note(store.currentID(id)) {
                NoteScreen(note: note, store: store, isNew: id == newNote) { folder in createNote(in: folder) }
            }
        case .places:
            AllPlacesScreen { editsPlaces = true }.pageBar(add { createNote() }) {
                newFolderButton(in: "")
                Button("Choose places", systemImage: "checklist") { editsPlaces = true }
            }
        case .filter(let id):
            FolderScreen(place: .saved(id)).pageBar(add { store.createNote(inFilter: id) }, sorts: true) { PinButton(place: .filter(id)) }
        case .notes: FolderScreen(place: .all).pageBar(add { createNote() }, sorts: true) { newFolderButton(in: "") }.filterButton(.all)
        case .bookmarks: BookmarksScreen().pageBar(add { createNote() })
        case .recent: RecentScreen().pageBar(add { createNote() })
        case .people: PeopleScreen().pageBar(add { createNote() }) { PeopleMenu() }
        case .person(let name):
            PersonScreen(name: name).pageBar(add { createNote(text: Frontmatter.edit(adding: "people", values: [PropertyLinks.linked(name)], isList: true).1) }, sorts: true) {
                PinButton(place: .person(name))
            }
        case .tags: TagsScreen().pageBar(add { createNote() }) { TagsMenu() }
            .toolbar { ToolbarItem(placement: .topBarTrailing) { TagsOpenButton() } }
        case .types: TypesScreen().pageBar(add { createNote() })
        case .lists: ListsScreen().pageBar(add { createNote() }, sorts: true)
        case .kind(let name):
            // A kind whose notes are read has its own menu, for showing only the unread too.
            KindScreen(name: name).pageBar(add {
                if let kind = store.kinds.kind(named: name) { createNote(kind: kind) } else { createNote() }
            }, sorts: !store.tracksReading(kind: name))
        case .tag(let tag):
            TagScreen(tag: tag).pageBar(add { createNote(text: Frontmatter.edit(adding: "tags", values: [tag], isList: true).1) }, sorts: true) {
                PinButton(place: .tag(tag))
            }
        case .folder(""):
            FolderScreen(place: .inbox).pageBar(add { createNote() }, sorts: true) {
                newFolderButton(in: "")
                PinButton(place: .folder(""))
            }
            .filterButton(.inbox)
        case .folder(let folder):
            FolderScreen(place: .folder(folder)).pageBar(add { createNote(in: folder) }, sorts: true) {
                newFolderButton(in: folder)
                Button("Rename folder", systemImage: "pencil") {
                    renamedFolder = FolderTree.name(of: folder)
                    renamingFolder = folder
                }
                Button("Move folder", systemImage: "folder") { movingFolder = folder }
                PinButton(place: .folder(folder))
            }
            .filterButton(.folder(folder))
        case .deleted: DeletedNotesScreen()
        }
    }

    /// Back to a route if it's open already, or on to it.
    private func go(to route: Route) {
        if let index = path.firstIndex(of: route) {
            path.removeSubrange((index + 1)...)
        } else {
            path.append(route)
        }
    }

    private func createFolder() {
        guard let parent = newFolderParent else { return }
        newFolderParent = nil
        do {
            _ = try store.createFolder(named: newFolderName, in: parent)
        } catch {
            folderProblem = error.localizedDescription
        }
    }

    /// Moves a folder, and the page showing it with it.
    private func moveFolder(_ folder: String, into parent: String) {
        do {
            follow(folder, to: try store.moveFolder(folder, into: parent))
        } catch {
            moveProblem = error.localizedDescription
        }
    }

    /// Renames a folder, and the page showing it with it.
    private func renameFolder() {
        guard let folder = renamingFolder else { return }
        renamingFolder = nil
        do {
            follow(folder, to: try store.renameFolder(folder, to: renamedFolder))
        } catch {
            renameProblem = error.localizedDescription
        }
    }

    private func follow(_ folder: String, to new: String) {
        path = path.map { route in
            guard case .folder(let open) = route, open == folder || open.hasPrefix(folder + "/") else { return route }
            return .folder(new + open.dropFirst(folder.count))
        }
    }

    /// Makes a note and opens it, on top of the page you're on. A new note still untitled goes
    /// from under it: left, it may go altogether.
    /// Given no text, it starts from the folder's template, if it has one.
    private func createNote(in folder: String = "", text: String? = nil) {
        guard let id = store.createNote(in: folder, text: text ?? store.startingText(inFolder: folder)) else { return }
        PhoneVault.log("made \(id) with New note")
        newNote = id
        if case .note(let below)? = path.last, store.isUntitled(store.currentID(below)) { path.removeLast() }
        path.append(.note(id))
    }

    /// Makes a note of a kind and opens it, as New note does.
    private func createNote(kind: NoteKinds.Kind, template: URL? = nil) {
        guard let id = store.createNote(kind: kind, template: template) else { return }
        PhoneVault.log("made \(id) with New \(kind.name)")
        newNote = id
        path.append(.note(id))
    }

    /// Makes a note and opens it straight from home, from wherever you were.
    private func quickNote() {
        guard let id = store.createNote() else { return }
        PhoneVault.log("made \(id) with the icon's New note")
        newNote = id
        path = [.note(id)]
    }

    /// Today, Yesterday, or a date with only what it needs: 16 Dec, or 16 Dec 2025.
    static func day(for date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Today" }
        if calendar.isDateInYesterday(date) { return "Yesterday" }
        let day = Date.FormatStyle.dateTime.day().month(.abbreviated)
        return date.formatted(calendar.isDate(date, equalTo: Date(), toGranularity: .year) ? day : day.year())
    }

    /// Today's time, this week's day, or an older date, as on the Mac.
    static func label(for date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        if let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: date), to: calendar.startOfDay(for: Date())).day, days < 7 {
            return date.formatted(.dateTime.weekday(.wide))
        }
        return date.formatted(date: .numeric, time: .omitted)
    }
}

/// Bookmarks: Obsidian's, in its order. Drag to reorder; long-press to remove.
struct BookmarksScreen: View {
    @EnvironmentObject private var store: PhoneStore

    var body: some View {
        List {
            ForEach(store.bookmarks, id: \.path) { bookmark in
                if let note = store.note(bookmark.path) {
                    NoteLink(note: note, title: bookmark.title)
                }
            }
            .onMove(perform: store.moveBookmarks)
        }
        .pageTitle("Bookmarks")
        .overlay { if store.bookmarks.isEmpty { ContentUnavailableView("No bookmarks", systemImage: "bookmark",
            description: Text("Press and hold a note to bookmark it.")) } }
    }
}

/// Every note, the most recently edited or opened first, under date headings.
struct RecentScreen: View {
    @EnvironmentObject private var store: PhoneStore

    var body: some View {
        let groups = store.recentGroups
        List {
            ForEach(groups, id: \.label) { group in
                Section(group.label) {
                    ForEach(group.notes) { note in NoteLink(note: note) }
                }
            }
        }
        .pageTitle("Recent")
        .overlay { if groups.isEmpty { ContentUnavailableView("No notes", systemImage: "doc.text") } }
    }
}

/// Every list note, wherever it is, marked as one.
struct ListsScreen: View {
    @EnvironmentObject private var store: PhoneStore

    var body: some View {
        let notes = store.notes.filter { store.listNoteIDs.contains($0.id) }.sorted(by: store.sort)
        List { NoteSections(notes: notes) }
            .pageTitle("Lists")
            .task { await store.loadLists() }
            .overlay { if notes.isEmpty { ContentUnavailableView("No lists", systemImage: "list.bullet.rectangle.portrait") } }
    }
}

/// The vault's kinds of note (`.point/kinds.json`), each with how many notes are of it.
struct TypesScreen: View {
    @EnvironmentObject private var store: PhoneStore

    var body: some View {
        let counts = store.kindCounts
        List {
            ForEach(store.kinds.kinds) { kind in
                NavigationLink(value: Route.kind(kind.name)) {
                    PlaceRow(title: NoteKinds.plural(kind.name), symbol: kind.shownSymbol, count: counts[kind.name.lowercased()] ?? 0)
                }
                .pinMenu(.kind(kind.name))
            }
        }
        .pageTitle("Types")
        .task { await store.loadPropertyValues() }
        .overlay { if store.kinds.isEmpty { ContentUnavailableView("No types", systemImage: "square.grid.2x2",
            description: Text("Kinds of note are set in the vault’s .point/kinds.json.")) } }
    }
}

/// A kind's notes, in the chosen order.
struct KindScreen: View {
    @EnvironmentObject private var store: PhoneStore
    let name: String

    var body: some View {
        KindNotes(name: name, embeds: store.embeds)
    }
}

/// Watches the query, which runs in the background, and lists what it finds. A kind whose
/// notes say when they were read (the clip kind, or one with `read`) can show only what's not
/// yet read, chosen in its menu at the top right, with the order.
private struct KindNotes: View {
    @EnvironmentObject private var store: PhoneStore
    let name: String
    @ObservedObject var embeds: PhoneEmbeds
    /// Kept on the phone, for each kind.
    @AppStorage private var unreadOnly: Bool

    init(name: String, embeds: PhoneEmbeds) {
        self.name = name
        self.embeds = embeds
        // The clip kind's under the name it had when only clips could be read.
        let key = ["media", "clipping", "clippings", "clip"].contains(name.lowercased()) ? "mediaUnreadOnly" : "unreadOnly." + name.lowercased()
        _unreadOnly = AppStorage(wrappedValue: false, key)
    }

    var body: some View {
        let ids = embeds.noteIDs(matching: NoteQuery([.property(store.kinds.property, .equals(name))]))
        let found = Set(ids ?? [])
        let isClips = store.tracksReading(kind: name)
        let filters = unreadOnly && isClips
        let notes = store.notes.filter { found.contains($0.id) && !(filters && store.isRead($0)) }.sorted(by: store.sort)
        List {
            NoteSections(notes: notes)
        }
        .pageTitle(NoteKinds.plural(name))
        .overlay {
            if ids != nil, notes.isEmpty {
                ContentUnavailableView(filters ? "Nothing unread" : "No notes", systemImage: filters ? "checkmark.circle" : "doc.text")
            }
        }
        // Showing all or only the unread, and the order, in one menu at the top right, in
        // place of sorting's own; filled while it shows only the unread.
        .toolbar {
            if isClips {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("Show and sort", systemImage: unreadOnly ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle") {
                        Picker("Show", selection: $unreadOnly) {
                            Text("All").tag(false)
                            Text("Unread").tag(true)
                        }
                        .pickerStyle(.inline)
                        Picker("Sort by", selection: $store.sort) { SortOrders() }
                            .pickerStyle(.inline)
                    }
                    .menuOrder(.fixed)
                }
            }
        }
    }
}

/// A tag's page, as on the Mac: the way down to it, its name and what it's about, the tags nested
/// in it, as chips so they don't look like notes, the note with its name, the notes about it,
/// then those that only mention it.
struct TagScreen: View {
    @EnvironmentObject private var store: PhoneStore
    let tag: String
    /// Whether the mentions show: nil until it's said, for Point's own idea.
    @State private var opensMentions: Bool?
    @State private var showsAllMentions = false
    /// Kept as the list of tags is sorted.
    @AppStorage("tagSort") private var order = TagSort.name
    @Environment(\.dynamicTypeSize) private var typeSize
    /// How far down its name ends, in the list.
    @State private var titleEnd: CGFloat = 60
    /// How many mentions show until all are asked for.
    private static let folded = 5
    private static let corner: CGFloat = 28
    /// How far above and below its text a link in the path can be tapped.
    private static let reach: CGFloat = 12

    /// (No "Show all" for one more.)
    private func isCut(_ count: Int, showsAll: Bool) -> Bool { !showsAll && count > Self.folded + 1 }

    var body: some View {
        let tag = store.tagSpelling(tag), found = store.tagNotes(tag), nested = store.sorted(tags: store.tagTree.children(of: tag), by: order)
        let path = store.tagTree.path(to: tag), description = store.tagTree.description(of: tag)
        // (Most of what there is of a tag that's mentioned more than it's used.)
        let isOpen = opensMentions ?? (found.mentioning.count > found.about.count)
        let mentions = found.mentioning.sorted(by: store.sort)
        List {
            Section {
                VStack(alignment: .leading, spacing: 0) {
                    // (Over the name, which its links' room for a finger reaches into.)
                    way(path).padding(.top, -Self.reach).padding(.bottom, 2 - Self.reach).zIndex(1)
                    Text(tag)
                        .font(.largeTitle.bold())
                        // (A long name goes on to more lines, a little smaller if it must be.)
                        .lineLimit(typeSize.isAccessibilitySize ? nil : 3)
                        .minimumScaleFactor(0.75)
                        .accessibilityAddTraits(.isHeader)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { titleEnd = $0 + 24 }
                    if let description { Text(description).padding(.top, 6) }
                    if !nested.isEmpty { TagChips(tags: nested).padding(.top, 14) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .listRowBackground(Color.clear)
                // (In from the top and bottom of the row, whose round corners cut off what's in
                // them; the list's spacing takes the room back.)
                .listRowInsets(EdgeInsets(top: Self.corner, leading: 0, bottom: Self.corner, trailing: 0))
            }
            .listSectionSpacing(14 - Self.corner)
            if !found.named.isEmpty {
                Section { ForEach(found.named) { NoteLink(note: $0) } }
            }
            NoteSections(notes: found.about.sorted(by: store.sort))
            if !mentions.isEmpty {
                Section {
                    Button { opensMentions = !isOpen } label: {
                        HStack {
                            Text("Mentioned in").foregroundStyle(.primary)
                            Spacer()
                            Text("\(mentions.count)").foregroundStyle(.secondary).monospacedDigit()
                            Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                                .rotationEffect(.degrees(isOpen ? 90 : 0))
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint(isOpen ? "Hides them" : "Shows them")
                    if isOpen {
                        let isCut = isCut(mentions.count, showsAll: showsAllMentions)
                        ForEach(isCut ? Array(mentions.prefix(Self.folded)) : mentions) { NoteLink(note: $0) }
                        if isCut { Button("Show all \(mentions.count)") { showsAllMentions = true } }
                    }
                }
            }
        }
        .contentMargins(.top, 4 - Self.corner, for: .scrollContent)
        .modifier(SmallTitle(title: tag, after: titleEnd))
        .overlay {
            if found.about.isEmpty, found.mentioning.isEmpty, found.named.isEmpty, nested.isEmpty { ContentUnavailableView("No notes", systemImage: "tag") }
        }
    }

    /// What it's part of, from the top, each opening its page; for one that's in no other, the
    /// list of them all. On as many lines as it needs.
    private func way(_ path: [String]) -> some View {
        ChipFlow(gap: 0, lineGap: 4 - 2 * Self.reach) {
            if path.isEmpty {
                step("Tags", to: .tags).accessibilityHint("Opens the list of tags")
            }
            ForEach(Array(path.enumerated()), id: \.offset) { index, name in
                HStack(spacing: 6) {
                    step(name, to: .tag(name)).accessibilityHint("Opens the tag this one is in")
                    if index < path.count - 1 {
                        Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.tertiary).padding(.trailing, 6).accessibilityHidden(true)
                    }
                }
            }
        }
        .font(.subheadline)
    }

    private func step(_ name: String, to route: Route) -> some View {
        Button { store.linkedRoute = route } label: {
            Text(name)
                .foregroundStyle(Color.accentColor)
                .lineLimit(1)
                .padding(.vertical, Self.reach)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The notes in the vault's trash, the latest deleted first: put back, or deleted for good. The
/// Mac's Trash, and Obsidian's.
struct DeletedNotesScreen: View {
    @EnvironmentObject private var store: PhoneStore
    /// The note tapped, to put back or delete.
    @State private var chosen: VaultTrash.Item?
    @State private var confirmsDeleteAll = false

    var body: some View {
        List {
            Section {
                ForEach(store.deletedNotes) { item in
                    Button { chosen = item } label: { row(item) }
                        .foregroundStyle(.primary)
                        .swipeActions(edge: .leading) {
                            Button("Put back", systemImage: "arrow.uturn.backward") { store.restore(item) }
                                .tint(.accentColor)
                        }
                        .swipeActions(edge: .trailing) {
                            // Asks first: it's for good.
                            Button("Delete", systemImage: "trash") { chosen = item }
                                .tint(.red)
                        }
                }
            } footer: {
                if !store.deletedNotes.isEmpty {
                    Text("Notes stay here for \(PhoneStore.keepsDeletedNotesDays) days, then go for good. Notes deleted in Obsidian stay until they’re deleted here.")
                }
            }
        }
        .pageTitle("Deleted notes")
        .overlay { if store.deletedNotes.isEmpty { ContentUnavailableView("No deleted notes", systemImage: "trash") } }
        .onAppear { store.refreshTrash() }
        .confirmationDialog(chosen?.title ?? "", isPresented: Binding(get: { chosen != nil }, set: { if !$0 { chosen = nil } }),
                            titleVisibility: .visible, presenting: chosen) { item in
            Button("Put back") { store.restore(item) }
            Button("Delete now", role: .destructive) { store.deleteForever(item) }
        } message: { _ in
            Text("Deleting it now can’t be undone.")
        }
        .confirmationDialog("Delete the \(store.deletedNotes.count) deleted notes for good?", isPresented: $confirmsDeleteAll, titleVisibility: .visible) {
            Button("Delete all", role: .destructive) { store.deleteAllForever() }
        }
        .alert("Deleted notes", isPresented: Binding(get: { store.deletedNotesProblem != nil }, set: { if !$0 { store.deletedNotesProblem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(store.deletedNotesProblem ?? "")
        }
        .pageBar {
            Button("Delete all", systemImage: "trash", role: .destructive) { confirmsDeleteAll = true }
                .disabled(store.deletedNotes.isEmpty)
        }
    }

    /// Its title, where it was and when it was deleted.
    private func row(_ item: VaultTrash.Item) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(item.title)
            Text(subtitle(item))
                .font(.subheadline)
                .foregroundStyle(.secondary)
        }
    }

    private func subtitle(_ item: VaultTrash.Item) -> String {
        let when = HomeScreen.label(for: item.deleted)
        guard let folder = item.folder, !folder.isEmpty else { return when }
        return "\(when) · \((folder as NSString).lastPathComponent)"
    }
}

/// What a page's bottom bar has besides search: in a note, finding in it; on a list, New note.
enum PageTool {
    case none
    /// A note: Search, and at the right, `new`, New note; while reading, the tools for that between them. The menu, which is about this note, is at the top right.
    /// `filter`, for a list note, is a button left of the menu that opens its filters.
    case note(reading: SearchCapsulePlace.ReadingTools? = nil, new: (() -> Void)? = nil, filter: (() -> Void)? = nil)
    /// New note, at the bar's right, in the same place and glass as a note's. `more`, if
    /// given, is what a long press offers (new notes of each kind).
    case add(() -> Void, more: AnyView? = nil)
}

/// What every page has, as Apple's own apps have it. A list: the search field along the bottom,
/// with Search over the page while it's in use, and New note at its right; at the top right,
/// a menu of what can be done here, with sorting in it on a list of notes. A note: a search button that
/// opens Search, and New note, along the bottom, and the menu (finding in it, undo and redo
/// among its actions) at the top right, as on a list.
private struct PageBar<Actions: View>: ViewModifier {
    @EnvironmentObject private var search: PhoneSearch
    let tool: PageTool
    let sorts: Bool
    @ViewBuilder let actions: Actions
    private var hasActions: Bool { Actions.self != EmptyView.self }

    func body(content: Content) -> some View {
        switch tool {
        case .note(let reading, let new, let filter):
            // A note: a search button, as on the lists.
            content
                .toolbar {
                    if let filter {
                        ToolbarItem(placement: .topBarTrailing) { Button("Filters", systemImage: "line.3.horizontal.decrease", action: filter) }
                    }
                    ToolbarItem(placement: .topBarTrailing) { menu }
                    // Room for search's round button, and New note (and the tools for reading), all
                    // drawn over the bars (`SearchCapsule`): the lists' field shrinks into the
                    // button, and New note stays as it is.
                    ToolbarItem(placement: .bottomBar) {
                        SearchCapsuleRoom(kind: .button, newNote: new.map { .init(add: $0, reading: reading) })
                    }
                    .sharedBackgroundVisibility(.hidden)
                }
        case .none, .add:
            content
                // The page stays its size under the keyboard: shrunk, the rows below were left
                // undrawn, and showed blank as the keyboard went down.
                .ignoresSafeArea(.keyboard)
                // No scrim behind the search field and New note: the rows run under them, as
                // in Apple's own apps, and the glass is enough to set them apart.
                .scrollEdgeEffectHidden(true, for: .bottom)
                .toolbar {
                    if hasActions || sorts {
                        ToolbarItem(placement: .topBarTrailing) { topActions }
                    }
                    // Room for Point's own search field, not the system's, and New note at its
                    // right, both drawn over the bars (`SearchCapsule`): Search opens out from the
                    // field.
                    ToolbarItem(placement: .bottomBar) {
                        if case .add(let add, let more) = tool {
                            SearchCapsuleRoom(newNote: .init(add: add, more: more))
                        } else {
                            SearchCapsuleRoom()
                        }
                    }
                    .sharedBackgroundVisibility(.hidden)
                }
        }
    }

    /// What can be done here, at the top right: one thing alone is its own button (sorting, a
    /// menu of the orders), not hidden in a menu of one; more than one, the actions menu.
    private var topActions: some View {
        Group(subviews: actions) { subviews in
            if subviews.isEmpty {
                if sorts { SortMenu() }
            } else if subviews.count == 1, !sorts {
                subviews[0]
            } else {
                menu
            }
        }
    }

    /// (An ellipsis, not lines, which looked too like the filter button beside it.)
    private var menu: some View {
        Menu("Actions", systemImage: "ellipsis") {
            actions
            // Sorting goes in the menu, as in Apple's own apps, not a button of its own.
            if sorts {
                Section { SortPicker() }
            }
        }
            // In the order given, top to bottom: from the bottom bar, the system would turn it
            // over, putting the first item nearest the thumb.
            .menuOrder(.fixed)
    }
}

/// A page's large title, the page's own, at the top of its list and scrolling with it, and the
/// system's small title once it's scrolled away. The system's large title collapsed as Search
/// started, and the page jumped up with it; one of the page's own in the bar didn't slide with
/// the page on going in and back. This one is part of the page: it slides and fades with it.
private struct PageTitle: ViewModifier {
    let title: String
    /// Under the small title, in the accent colour: that the list's filtered.
    var note: String?
    /// How far the list has scrolled from the top.
    @State private var scrolled: CGFloat = 0

    /// The room the title takes above the list, as the system's did.
    static let height: CGFloat = 52
    /// Between it and what's first on the page.
    static let gap: CGFloat = 5

    func body(content: Content) -> some View {
        let showsSmallTitle = scrolled > Self.height - 12
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text(title).font(.headline)
                        if let note { Text(note).font(.caption2.weight(.semibold)).foregroundStyle(Color.accentColor) }
                    }
                        .lineLimit(1)
                        .accessibilityElement(children: .combine)
                        .opacity(showsSmallTitle ? 1 : 0)
                        .animation(.easeOut(duration: 0.2), value: showsSmallTitle)
                }
            }
            .contentMargins(.top, Self.height + Self.gap, for: .scrollContent)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { _, offset in
                scrolled = offset
            }
            .overlay(alignment: .topLeading) {
                Text(title)
                    .font(.largeTitle.bold())
                    .lineLimit(1)
                    .padding(.horizontal, 16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.bottom, 6)
                    .frame(height: Self.height, alignment: .bottomLeading)
                    .offset(y: -scrolled)
                    // Goes as it scrolls under the bar.
                    .opacity(1 - min(max(scrolled / (Self.height - 12), 0), 1))
                    .allowsHitTesting(false)
                    .accessibilityAddTraits(.isHeader)
            }
    }
}

/// The system's small title, once a page's own large one, in its list, has scrolled away.
private struct SmallTitle: ViewModifier {
    let title: String
    /// How far it scrolls first.
    let after: CGFloat
    @State private var isShown = false

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(title)
                        .font(.headline)
                        .lineLimit(1)
                        .opacity(isShown ? 1 : 0)
                        .animation(.easeOut(duration: 0.2), value: isShown)
                        .accessibilityHidden(!isShown)
                }
            }
            .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > after } action: { _, shown in isShown = shown }
    }
}

extension View {
    func pageTitle(_ title: String, note: String? = nil) -> some View { modifier(PageTitle(title: title, note: note)) }

    /// `tool` is what the bottom bar has besides search; `sorts`, whether the page lists notes
    /// to sort; `actions`, the menu of what can be done here.
    func pageBar<Actions: View>(_ tool: PageTool = .none, sorts: Bool = false, @ViewBuilder actions: () -> Actions) -> some View {
        modifier(PageBar(tool: tool, sorts: sorts, actions: actions))
    }

    func pageBar(_ tool: PageTool = .none, sorts: Bool = false) -> some View {
        modifier(PageBar(tool: tool, sorts: sorts) { EmptyView() })
    }
}

/// New note's long press: a note of each kind, and of each of a kind's templates; then Clip
/// copied link. Watches the store itself: the bar keeps the menu it was given as its page came
/// in, which at launch is before the vault's kinds are read.
private struct KindsMenu: View {
    @ObservedObject var store: PhoneStore
    let create: (NoteKinds.Kind, URL?) -> Void

    var body: some View {
        ForEach(store.kinds.offered) { kind in
            let templates = store.templates(of: kind)
            if templates.count > 1 {
                Menu(kind.name, systemImage: kind.shownSymbol) {
                    ForEach(templates, id: \.url) { template in
                        Button(template.label) { create(kind, template.url) }
                    }
                }
            } else {
                Button(kind.name, systemImage: kind.shownSymbol) { create(kind, nil) }
            }
        }
        Divider()
        Button("Clip copied link", systemImage: "scissors") { store.clipCopiedLink() }
    }
}

/// Where a note or a folder can move to: the top level, or any folder but the one it's in (and,
/// for a folder, not itself or anything inside it).
struct FolderPicker: View {
    @EnvironmentObject private var store: PhoneStore
    @Environment(\.dismiss) private var dismiss
    let title: String
    let current: String
    var moving: String?
    let pick: (String) -> Void

    var body: some View {
        NavigationStack {
            List {
                row("Vault root", folder: "", depth: 0)
                ForEach(tree(of: "", depth: 0), id: \.folder) { row(FolderTree.name(of: $0.folder), folder: $0.folder, depth: $0.depth) }
            }
            .listStyle(.plain)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", systemImage: "xmark") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Color(.systemBackground))
    }

    private func tree(of parent: String, depth: Int) -> [(folder: String, depth: Int)] {
        store.subfolders(of: parent).filter { $0 != moving }.flatMap { [($0, depth)] + tree(of: $0, depth: depth + 1) }
    }

    private func row(_ name: String, folder: String, depth: Int) -> some View {
        Button {
            pick(folder)
            dismiss()
        } label: {
            Label(name, systemImage: store.symbol(ofFolder: folder))
                .padding(.leading, CGFloat(depth) * 20)
        }
        .foregroundStyle(.primary)
        .disabled(folder == current)
    }
}

/// Notes in the chosen order: under date headings, or, sorted by title, together with each
/// note's date below its title.
struct NoteSections: View {
    @EnvironmentObject private var store: PhoneStore
    let notes: [Note]
    /// A folder's notes: the folder isn't said again under each.
    var inFolder = false

    var body: some View {
        if store.sort == .title {
            if !notes.isEmpty {
                Section {
                    ForEach(notes) { note in NoteLink(note: note, date: HomeScreen.label(for: note.modified), inFolder: inFolder) }
                }
            }
        } else {
            ForEach(NoteDateGroup.grouped(notes, by: store.sort), id: \.label) { group in
                Section(group.label) {
                    ForEach(group.notes) { note in NoteLink(note: note, inFolder: inFolder) }
                }
            }
        }
    }
}

/// How the note lists are sorted, as on the Mac: a submenu of the page's actions menu, showing the
/// current order under its name.
private struct SortPicker: View {
    @EnvironmentObject private var store: PhoneStore

    var body: some View {
        Picker(selection: $store.sort) {
            SortOrders()
        } label: {
            Label("Sort by", systemImage: "arrow.up.arrow.down")
        }
        .pickerStyle(.menu)
    }
}

/// Sorting as the page's only action: its own button, the orders straight under it.
private struct SortMenu: View {
    @EnvironmentObject private var store: PhoneStore

    var body: some View {
        Menu("Sort by", systemImage: "arrow.up.arrow.down") {
            Picker("Sort by", selection: $store.sort) { SortOrders() }
                .pickerStyle(.inline)
        }
        .menuOrder(.fixed)
    }
}

private struct SortOrders: View {
    var body: some View {
        Text("Date edited").tag(NoteSort.modified)
        Text("Date created").tag(NoteSort.created)
        Text("Title").tag(NoteSort.title)
    }
}

/// A note in a list: under its title, what it is or where (`PhoneStore.detail(of:)`), and the
/// date if given. A note that says when it was read (a clip, or a kind with `read`) has a
/// check at its right once read, and is marked read (a clip, filed in Sources too) or unread
/// with a swipe or on long-press, with a bookmark.
struct NoteLink: View {
    @EnvironmentObject private var store: PhoneStore
    let note: Note
    var title: String?
    var date: String?
    var inFolder = false

    var body: some View {
        let canRead = store.canMarkRead(note)
        let isRead = canRead && store.isRead(note)
        NavigationLink(value: Route.note(note.id)) {
            NoteRow(title: title ?? note.title,
                    detail: [store.detail(of: note, inFolder: inFolder), date].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "),
                    isList: store.listNoteIDs.contains(note.id), read: canRead ? isRead : nil)
        }
        .contextMenu {
            if canRead {
                if isRead {
                    Button("Mark incomplete", systemImage: "circle") { store.markUnread(note.id) }
                } else {
                    Button("Mark complete", systemImage: "checkmark.circle") { store.markReadAndFile(note.id) }
                }
            }
            let bookmarked = store.isBookmarked(note.id)
            Button(bookmarked ? "Remove bookmark" : "Bookmark", systemImage: bookmarked ? "bookmark.slash" : "bookmark") {
                store.toggleBookmark(note.id)
            }
        }
        .swipeActions(edge: .leading) {
            if canRead, !isRead || store.isWaiting(note) {
                Button(store.isWaiting(note) ? "Complete, to Sources" : "Complete", systemImage: "checkmark") {
                    store.markReadAndFile(note.id)
                }
                .tint(.green)
            } else if canRead {
                Button("Incomplete", systemImage: "circle") { store.markUnread(note.id) }
                    .tint(.blue)
            }
        }
    }
}

/// A place, or a type of note: its symbol, its name, and how many.
struct PlaceRow: View {
    let title: String
    let symbol: String
    let count: Int?
    /// The title and symbol's colour, if not the usual.
    var tint: Color?

    var body: some View {
        HStack {
            Label {
                Text(title).foregroundStyle(tint ?? .primary)
            } icon: {
                Image(systemName: symbol).foregroundStyle(tint ?? .accentColor)
            }
            Spacer()
            if let count {
                Text("\(count)")
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
        }
    }
}

struct FolderRow: View {
    @EnvironmentObject private var store: PhoneStore
    let folder: String

    var body: some View {
        PlaceRow(title: (folder as NSString).lastPathComponent, symbol: store.symbol(ofFolder: folder), count: store.noteCount(inFolder: folder))
    }
}

/// A note's title, as many lines as it needs, and anything to say below it.
struct NoteRow: View {
    let title: String
    var detail: String?
    /// A list note, marked "List" at the right.
    var isList = false
    /// A clip: whether it's been read, shown at the right, level with the middle of the row,
    /// as a check or an empty circle.
    var read: Bool?

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            // "List" level with the middle of the row, as the read mark is.
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                    if let detail, !detail.isEmpty {
                        Text(detail)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                }
                if isList {
                    Spacer(minLength: 8)
                    Text("List")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(Color(.tertiarySystemFill)))
                }
            }
            if let read {
                Spacer(minLength: 0)
                Image(systemName: read ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(read ? AnyShapeStyle(Color.green) : AnyShapeStyle(.tertiary))
                    .accessibilityLabel(read ? "Complete" : "Not complete")
            }
        }
    }
}
