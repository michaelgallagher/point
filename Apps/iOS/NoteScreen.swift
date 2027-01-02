import ClipKit
import EditorKit
import IndexKit
import MarkdownKit
import PhotosUI
import QuickLook
import SwiftUI
import UniformTypeIdentifiers
import VaultKit

/// One note, filling the screen, in the shared editor, its title at the top (its file name, as
/// on the Mac: changing it renames the note), and below it, its properties and the notes linking
/// to it. Along the bottom, finding in it, Search (the map), and the actions: moving, bookmarking, sharing and
/// deleting it among them. While writing, hiding the keyboard is at the right of the format bar. A new note
/// opens with the cursor in its title. Opened with `-SpikeTypeTest`, what opening and typing
/// cost shows across the top (see the spike).
struct NoteScreen: View {
    @EnvironmentObject private var store: PhoneStore
    @StateObject private var session: NoteSession
    /// Images, for the one tapped to show full screen.
    @ObservedObject private var embeds: PhoneEmbeds
    @Environment(\.dismiss) private var dismiss
    @State private var confirmsDelete = false
    @State private var isDeleting = false
    @State private var showsMove = false
    @State private var showsVersions = false
    @State private var showsReaderControls = false
    /// Makes a note in the given folder.
    private let newNote: (String) -> Void

    init(note: Note, store: PhoneStore, isNew: Bool = false, newNote: @escaping (String) -> Void) {
        _session = StateObject(wrappedValue: NoteSession(note: note, store: store, isNew: isNew))
        _embeds = ObservedObject(wrappedValue: store.embeds)
        self.newNote = newNote
    }

    var body: some View {
        EditorView(session: session)
            // Under the top bar too, so the text scrolls beneath it, which shows through, as
            // the system's bars do (the text view keeps clear of them while still).
            .ignoresSafeArea(.container, edges: [.top, .bottom])
            .safeAreaInset(edge: .top, spacing: 0) { banners }
            // The reader's type and page: pointing down at its button, the first of the bar's three.
            .overlay(alignment: .bottom) {
                Color.clear
                    .frame(width: 44, height: 1)
                    .popover(isPresented: $showsReaderControls, arrowEdge: .bottom) {
                        ReaderControls(settings: $store.reader)
                    }
                    .offset(x: -SearchCapsulePlace.ReadingTools.width)
                    .allowsHitTesting(false)
            }
            // At the end of a clip not yet read (or waiting in Clippings): marking it read,
            // where reading ends, rather than in the bars.
            .overlay(alignment: .bottom) {
                if session.isReading, session.progress >= 0.995, let label = session.markReadLabel {
                    Button(label, systemImage: "checkmark.circle") { session.markReadAndFile() }
                        .buttonStyle(.glassProminent)
                        .tint(.green)
                        .padding(.bottom, 20)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.smooth(duration: 0.3), value: session.isReading && session.progress >= 0.995 && session.markReadLabel != nil)
            // The title is in the note itself.
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if session.isReading {
                    ToolbarItem(placement: .principal) {
                        ReadingProgress(title: session.note.title, progress: session.progress, minutesLeft: session.minutesLeft)
                    }
                }
                if !session.isReading, session.canRead {
                    ToolbarItem(placement: .topBarTrailing) {
                        // Done, back to reading; or for a clip that opens for editing (of a
                        // format not chosen in Settings), Read.
                        if session.opensForReading {
                            Button("Done") { session.doneEditing() }
                                .buttonStyle(.glassProminent)
                        } else {
                            Button("Read", systemImage: "book") { session.doneEditing() }
                        }
                    }
                }
            }
            .pageBar(.note(reading: session.isReading ? readingTools : nil,
                           new: { newNote(FolderTree.folder(of: session.note.id)) },
                           filter: session.isList ? { session.editList(block: nil) } : nil)) {
                // First, in a row: reading, finding in the note and marking it complete (the rest
                // are in the bar, and the highlights in Your notes: a third left no room for
                // "Mark complete"); writing, undo and redo
                // (also by shaking, three fingers, or the keyboard's own) and finding in the note.
                ControlGroup {
                    if session.isReading {
                        Button("Find in note", systemImage: "text.page.badge.magnifyingglass") { session.find("") }
                        if let label = session.markReadLabel {
                            // (Short, to fit in the row, if it's to be moved to Sources too.)
                            Button(label.hasPrefix("Mark") ? "Mark complete" : label, systemImage: "checkmark.circle") { session.markReadAndFile() }
                        } else if session.canMarkIncomplete {
                            Button("Mark incomplete", systemImage: "circle") { session.markIncomplete() }
                        }
                    } else {
                        Button("Undo", systemImage: "arrow.uturn.backward") { session.undo() }
                            .disabled(!session.canUndo)
                        Button("Redo", systemImage: "arrow.uturn.forward") { session.redo() }
                            .disabled(!session.canRedo)
                        Button("Find in note", systemImage: "text.page.badge.magnifyingglass") { session.find("") }
                    }
                }
                // For every note; with the Markdown showing, the properties are its text.
                Button("Properties", systemImage: "list.bullet.rectangle") { session.showsProperties = true }
                    .disabled(store.showsMarkdown)
                Button("Move note", systemImage: "folder") { showsMove = true }
                Button("Earlier versions", systemImage: "clock.arrow.circlepath") { showsVersions = true }
                // (Reading, it's in the row above.)
                if !session.isReading, let label = session.markReadLabel {
                    Button(label, systemImage: "checkmark.circle") { session.markReadAndFile() }
                }
                TemplateMenu(session: session)
                // Keeps its pictures from the web in the vault, when asked (never unasked).
                if session.hasWebImages || session.isSavingWebImages {
                    Button(session.isSavingWebImages ? "Saving web images…" : "Save web images", systemImage: "photo.badge.arrow.down") {
                        session.saveWebImages()
                    }
                    .disabled(session.isSavingWebImages)
                }
                Toggle("Show Markdown", systemImage: "chevron.left.forwardslash.chevron.right", isOn: $store.showsMarkdown)
                // Non-breaking and zero-width spaces from the web, which the find bar can't
                // be given: shown, and then gone through one by one or cleaned up all at once.
                // Not while reading, which never shows them.
                if !session.isReading {
                    Toggle("Show invisibles", systemImage: "paragraphsign", isOn: $store.showsInvisibles)
                    if store.showsInvisibles {
                        Button("Find next invisible", systemImage: "arrow.down") { session.findNextInvisibleCharacter() }
                        Button("Clean up invisibles", systemImage: "sparkles") { session.cleanUpInvisibleCharacters() }
                    }
                }
                // Otherwise in Properties, which the Markdown stands in for while it shows.
                if store.showsMarkdown {
                    let bookmarked = store.isBookmarked(session.note.id)
                    Button(bookmarked ? "Remove bookmark" : "Bookmark", systemImage: bookmarked ? "bookmark.slash" : "bookmark") {
                        store.toggleBookmark(session.note.id)
                    }
                }
                Button("Share", systemImage: "square.and.arrow.up") { session.share() }
                Divider()
                Button("Delete note", systemImage: "trash", role: .destructive) { confirmsDelete = true }
            }
            // A hardware keyboard leaves the format bar at the bottom, on top of this one.
            .toolbarVisibility(session.isWriting || session.barsHidden ? .hidden : .automatic, for: .bottomBar)
            // Search's button, drawn over the bars, goes with them.
            .onChange(of: session.isWriting || session.barsHidden, initial: true) { _, hidden in
                SearchCapsulePlace.shared.isNoteBarHidden = hidden
            }
            // Reading, the bars go as the text scrolls on, and come back as it scrolls back.
            .toolbarVisibility(session.barsHidden ? .hidden : .automatic, for: .navigationBar)
            .statusBarHidden(session.barsHidden)
            // Saved straight away: reading, a highlight needs the file as it shows.
            .sheet(isPresented: $showsVersions) {
                VersionsSheet(session: session)
            }
            .sheet(isPresented: $session.showsProperties, onDismiss: { session.save() }) {
                PropertiesSheet(session: session).environmentObject(store)
            }
            // The slash menu's Template: the vault's templates, to choose one.
            .confirmationDialog("Apply template", isPresented: $session.choosesTemplate, titleVisibility: .visible) {
                ForEach(store.templates, id: \.url) { template in
                    Button(template.name) { session.applyTemplate(at: template.url) }
                }
            }
            // The slash menu's Image: from the photo library or Files, saved in the vault.
            .confirmationDialog("Add image", isPresented: $session.choosesImageSource, titleVisibility: .visible) {
                Button("Photo library", systemImage: "photo.on.rectangle") { session.choosesPhotos = true }
                Button("Files", systemImage: "folder") { session.choosesImageFiles = true }
            }
            .photosPicker(isPresented: $session.choosesPhotos, selection: $session.chosenPhotos, matching: .images)
            .onChange(of: session.chosenPhotos) { _, items in session.addPhotos(items) }
            .fileImporter(isPresented: $session.choosesImageFiles, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
                session.addImageFiles((try? result.get()) ?? [])
            }
            .sheet(item: $session.editingList) { editing in
                ListFiltersSheet(list: editing.list) { session.write($0, for: editing) }
                    .environmentObject(store)
            }
            .sheet(isPresented: $session.showsNotes, onDismiss: { session.finishNotes() }) {
                NotesSheet(session: session).environmentObject(store)
            }
            #if DEBUG
            // `-PhoneSpeak YES` goes through the note as VoiceOver would, and writes what it's given to
            // `spoken.txt` in the app's documents.
            .task {
                guard UserDefaults.standard.bool(forKey: "PhoneSpeak") else { return }
                try? await Task.sleep(for: .seconds(2))
                await session.speakForChecking()
            }
            // `-PhoneShowTypography YES` opens an article's typography.
            .task {
                try? await Task.sleep(for: .seconds(2))
                guard session.isReading else { return }
                // `-PhoneOpenMenu YES` opens the note's menu, as a tap does.
                if UserDefaults.standard.bool(forKey: "PhoneOpenMenu"), let window = session.textView?.window {
                    func controls(in view: UIView) -> [UIControl] { ((view as? UIControl).map { [$0] } ?? []) + view.subviews.flatMap(controls) }
                    let place = { (control: UIControl) in control.convert(control.bounds, to: nil) }
                    // The one at the top right.
                    controls(in: window).filter { place($0).midY < 100 && place($0).minX > window.bounds.midX }
                        .max { place($0).midX < place($1).midX }?.performPrimaryAction()
                }
                if UserDefaults.standard.bool(forKey: "PhoneShowTypography") { showsReaderControls = true }
                // `-PhoneMarkRead YES` marks it complete, and `-PhoneUndoMark YES` undoes that 3 seconds
                // later, as a shake would.
                // (`-PhoneScrollTo 900` scrolls that far down first.)
                if case let y = UserDefaults.standard.double(forKey: "PhoneScrollTo"), y > 0 {
                    session.textView?.setContentOffset(CGPoint(x: 0, y: y), animated: false)
                    try? await Task.sleep(for: .seconds(1))
                }
                guard UserDefaults.standard.bool(forKey: "PhoneMarkRead") else { return }
                session.markReadAndFile()
                // `-PhoneMarkIncomplete YES` marks it incomplete again 2 seconds later.
                if UserDefaults.standard.bool(forKey: "PhoneMarkIncomplete") {
                    try? await Task.sleep(for: .seconds(2))
                    session.markIncomplete()
                }
                // `-PhoneClearRead YES` empties its read date, as the cross in its properties does.
                if UserDefaults.standard.bool(forKey: "PhoneClearRead") {
                    try? await Task.sleep(for: .seconds(1))
                    session.setProperty(Clipping.readProperty, to: [], isList: false)
                    session.save()
                }
                guard UserDefaults.standard.bool(forKey: "PhoneUndoMark") else { return }
                try? await Task.sleep(for: .seconds(3))
                store.marks.undo()
            }
            #endif
            .sheet(isPresented: $session.showsRelated) {
                RelatedSheet(session: session).environmentObject(store)
            }
            .sheet(isPresented: $showsMove) {
                FolderPicker(title: "Move note", current: FolderTree.folder(of: session.note.id)) { session.move(to: $0) }
                    .environmentObject(store)
            }
            .alert("Delete “\(session.note.title)”?", isPresented: $confirmsDelete) {
                Button("Cancel", role: .cancel) {}
                Button("Delete", role: .destructive) {
                    // Gone from the list once this screen has left, not while it's showing.
                    isDeleting = true
                    dismiss()
                }
            } message: {
                Text("It moves to Deleted notes, where you can put it back.")
            }
            // A tapped image, full screen, to zoom, share or save.
            .quickLookPreview($embeds.shownImage)
            .onAppear {
                session.observeUndo()
                store.openSession = session
                store.noteOpened(session.note.id)
                store.search.noteShowing = session.note.id
            }
            .onChange(of: store.showsMarkdown) { _, shows in session.showMarkdown(shows) }
            .onChange(of: store.showsInvisibles) { _, _ in session.showInvisibles() }
            .onChange(of: store.typography) { _, _ in session.applyReading() }
            .onChange(of: store.reader) { _, _ in session.applyReading() }
            // Bookmarked or not, here or on another device, or the note renamed.
            .onReceive(store.$bookmarks) { _ in DispatchQueue.main.async { session.updateMarks() } }
            .onReceive(session.$note) { _ in DispatchQueue.main.async { session.updateMarks() } }
            // The index has taken in changed notes: what links here may have changed.
            .onChange(of: store.indexUpdates) { _, _ in
                session.refreshRelated()
                session.refreshSuggestions()
            }
            // (As the app starts, a note can be open before it's known who anyone is.)
            .onChange(of: store.vaultPeople.people.count) { _, _ in session.refreshSuggestions() }
            // Opening its properties: by what's been written since.
            .onChange(of: session.showsProperties) { _, shows in if shows { session.refreshSuggestions(whileWriting: true) } }
            .onDisappear {
                session.stopObservingUndo()
                if store.search.noteShowing == session.note.id { store.search.noteShowing = nil }
                guard !isDeleting else { return session.moveToTrash() }
                session.keepPlace()
                // Left: its title taken, saved, then (if it has no title) named from its first
                // line, or removed if it's still empty.
                session.commitTitle()
                guard session.save(leaving: true) else { return }
                store.finishUntitled(session.note.id)
            }
    }

    /// What the bar has while reading, besides Search.
    private var readingTools: SearchCapsulePlace.ReadingTools {
        .init(typography: { showsReaderControls = true }, notes: { session.openNotes() }, edit: { session.edit() })
    }

    @ViewBuilder private var banners: some View {
        if let problem = session.titleProblem {
            Banner(text: problem) {
                Button("OK") { session.dismissTitleProblem() }
            }
        } else if let problem = session.saveProblem {
            Banner(text: problem) {
                if session.isShowingCopy {
                    Button("Try again") { session.open() }
                } else if session.fileIsMissing {
                    Button("Save it again") { session.recreateFile() }
                } else {
                    Button("Try again") { session.save() }
                }
            }
        } else if let notice = session.notice {
            Banner(text: notice) {
                Button("OK") { session.dismissNotice() }
            }
        } else if let draft = session.recoveredDraft {
            Banner(text: "Changes made \(draft.saved.formatted(date: .abbreviated, time: .shortened)) couldn’t be saved at the time.") {
                Button("Discard") { session.discardDraft() }
                Button("Restore") { session.restoreDraft() }
                    .fontWeight(.semibold)
            }
        } else if !session.timings.isEmpty {
            Text(session.timings)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .background(.bar)
        }
    }
}

/// The vault's templates, to apply one to a note. Off if the vault has none.
struct TemplateMenu: View {
    @EnvironmentObject private var store: PhoneStore
    let session: NoteSession

    var body: some View {
        Menu("Apply template", systemImage: "doc.text") {
            ForEach(store.templates, id: \.url) { template in
                Button(template.name) { session.applyTemplate(at: template.url) }
            }
        }
        .disabled(store.templates.isEmpty)
    }
}

/// Above the note: something went wrong, and what can be done.
private struct Banner<Actions: View>: View {
    let text: String
    @ViewBuilder let actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(text, systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline)
                .symbolRenderingMode(.multicolor)
            HStack(spacing: 16) {
                Spacer()
                actions
            }
            .font(.subheadline)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }
}

/// One open note: loading it, and saving as the Mac does, a second after typing stops and on
/// leaving or the app going to the background, never over a change made elsewhere. A save
/// that fails keeps the edits as a draft, outside the vault, and says so; they're offered back
/// when the note is next opened.
@MainActor
final class NoteSession: NSObject, ObservableObject, UITextViewDelegate {
    /// The note, renamed as its title is changed.
    @Published private(set) var note: Note
    let isNew: Bool
    private(set) var store: PhoneStore
    weak var textView: PhoneTextView?
    weak var titleField: TitleView?
    weak var header: NoteHeader?
    /// Held here too, as it's taken off the text view while reading.
    var formatBar: FormatBar?
    /// The note's frontmatter, as its text is now.
    @Published private(set) var frontmatter: Frontmatter?
    @Published var showsProperties = false
    /// Choosing a template to apply, from the slash menu.
    @Published var choosesTemplate = false
    /// The slash menu's Image: asking where from, then the photo library or Files.
    @Published var choosesImageSource = false
    @Published var choosesPhotos = false
    @Published var choosesImageFiles = false
    @Published var chosenPhotos: [PhotosPickerItem] = []
    /// Where the `/` was: the cursor moves while the keyboard's down.
    private var imageLocation: Int?
    /// The list whose filters are open: one written in the note, or the note's own.
    @Published var editingList: ListEditing?
    /// What's related to this note, as on the Mac (links and recall made one): the notes
    /// sharing its tags or people, most shared first, then those linking here, by relation.
    /// Narrowed to `relatedType` when one's chosen.
    @Published private(set) var related = RelatedNotes.empty
    @Published var relatedType: String? { didSet { if relatedType != oldValue { rebuildRelated() } } }
    /// Whether the related notes have been asked for once, so the sheet can say "Nothing related".
    @Published private(set) var relatedIsLoaded = false
    @Published var showsRelated = false
    /// What to look for, as its frontmatter and name say, and its own type.
    private var recallRules = RecallRules()
    private(set) var ownType: String?
    /// What was found when it was last asked for: last time, what's still open, and what
    /// `related` ranks and groups.
    @Published private(set) var found = RecallFindings()
    private var relatedTask: Task<Void, Never>?
    /// Writing in the note, when the format bar takes the bottom of the screen.
    @Published private(set) var isWriting = false
    /// A note for reading (see plan/reader-mode.md): one of the clip kind, opened set for
    /// reading, not editable until Edit.
    @Published private(set) var canRead = false
    @Published private(set) var isReading = false
    /// Whether it opened for reading (a clip of a format chosen in Settings), or can be read
    /// only when asked.
    @Published private(set) var opensForReading = false
    /// How far through it the reader is, and the minutes left.
    @Published private(set) var progress: Double = 0
    @Published private(set) var minutesLeft = 0
    private var minutesToRead = 1
    /// The note as read when the screen was made, for its first showing.
    private var firstRead: String?
    /// Reading, the bars (and the status bar) are out of the way, for the text alone.
    @Published private(set) var barsHidden = false
    private var scrolling: NSKeyValueObservation?
    private var pendingPlace: Task<Void, Never>?
    /// Marked read where reading ended: opened again, it starts at the top, unless the reader
    /// goes back into it first, when the place is kept as ever.
    private var startsOverNextTime = false
    /// Why a title couldn't be used (the name's taken, say), until dismissed.
    @Published private(set) var titleProblem: String?

    @Published private(set) var saveProblem: String?
    /// The note's file went (deleted, renamed or moved on another device) and wasn't found
    /// again: edits are kept as a draft, and can be saved again where it was.
    @Published private(set) var fileIsMissing = false
    /// Something to know that isn't a problem (writing carries on in a conflict copy), until dismissed.
    @Published private(set) var notice: String?
    /// Notes that appeared in the last read of the vault before this one: a rename can show its
    /// new name a read before the old one goes.
    private var appearedBefore: [Note] = []
    @Published private(set) var recoveredDraft: NoteDrafts.Draft?
    /// What opening and typing cost, shown only for the spike's typing test.
    @Published private(set) var timings = ""
    /// Whether the note might show pictures from the web (a quick look, as it was last read or
    /// saved), to offer to keep them in the vault; and whether they're being kept now.
    @Published private(set) var hasWebImages = false
    @Published private(set) var isSavingWebImages = false
    /// Whether there's an edit to undo, or one undone to do again.
    @Published private(set) var canUndo = false
    @Published private(set) var canRedo = false
    private var undoObservers: [NSObjectProtocol] = []
    /// Whether the note's been kept, as it was opened, since editing began here.
    private var keptAsOpened = false

    private var onDisk: String?
    private var pendingSave: Task<Void, Never>?
    /// The text before the first edit whose `updated` date waits until the note's left.
    private var textBeforeUndatedEdit: String?
    private let showsTimings = UserDefaults.standard.bool(forKey: "SpikeTypeTest")
    private var openedTimings = ""

    /// The list this note is, if it is one, shown under its title.
    private(set) var list: ListDefinition?
    @Published private(set) var isList = false
    /// What draws the lists embedded in it, and its own, kept while they show.
    private var listControllers: [UIHostingController<AnyView>] = []

    init(note: Note, store: PhoneStore, isNew: Bool) {
        self.note = note
        self.store = store
        self.isNew = isNew
        super.init()
        // Read now, not once the editor's made: a clip is set for reading before the screen
        // first draws, so its bars are right from the start (an item added to them later
        // wasn't grouped with the others).
        if !isNew, !Self.pretendsNotDownloaded(note), let text = try? NoteReader.read(note) {
            firstRead = text
            // Any clip can be read; one of a format chosen in Settings opens for reading.
            canRead = !store.showsMarkdown && Reading.clipFormat(text, kinds: store.kinds) != nil
            isReading = canRead && Reading.opensForReading(text, kinds: store.kinds)
            opensForReading = isReading
            // A list's filter button too.
            isList = ListDefinition(frontmatter: Frontmatter.parse(text)) != nil
        }
        NotificationCenter.default.addObserver(self, selector: #selector(embedsChanged), name: .phoneEmbedsChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(resignActive), name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(saveNow), name: .phoneSaveNow, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(vaultScanned(_:)), name: .phoneVaultScanned, object: store)
        NotificationCenter.default.addObserver(self, selector: #selector(editingChanged), name: UITextView.textDidBeginEditingNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(editingChanged), name: UITextView.textDidEndEditingNotification, object: nil)
    }

    /// An image arrived, or a list found more or fewer notes: the room for them is made again.
    @objc private func embedsChanged() {
        textView?.restyleEmbeds()
    }

    // MARK: Embeds

    func imageURL(_ target: String) -> URL? { store.embeds.imageURL(for: target, from: note.id) }

    func listEmbedHeight(_ target: String, width: CGFloat) -> CGFloat? { store.embeds.listEmbedHeight(target, from: note.id, width: width) }

    func showImage(_ url: URL) {
        hideKeyboard()
        store.embeds.shownImage = url
    }

    /// The view drawn for a list embedded in the note: its first ten notes, and "Show all".
    func makeEmbedView(_ target: String) -> UIView {
        guard let (id, list) = store.embeds.embeddedList(target, from: note.id) else { return UIView() }
        let store = store
        var view = PhoneListView(embeds: store.embeds, list: list, limit: PhoneListView.embedLimit, open: { opened in
            store.linkedRoute = .note(opened ?? id)
        }, onWidth: { [weak self] drawn in
            guard let width = self?.textView?.blockEmbedWidth else { return }
            store.embeds.drew(list, isBlock: false, width: width, drawn: drawn)
        })
        view.name = store.note(id)?.title
        return host(view)
    }

    // MARK: Lists written in the note

    /// How many rows each `list` block shows, while the note is open.
    private let listBlockRows = ListBlockRows()
    func rows(ofListBlock index: Int) -> Int { listBlockRows.rows(of: index) }

    func listBlockHeight(_ body: String, index: Int, width: CGFloat) -> CGFloat? {
        store.embeds.listBlockHeight(body, rows: rows(ofListBlock: index), width: width)
    }

    /// The view drawn in place of a `list` block's lines.
    func makeListBlockView(_ body: String, index: Int) -> UIView {
        guard let view = listBlockView(body, index: index) else { return UIView() }
        return host(view)
    }

    /// A `list` block's lines changed (on the Mac, say): its view shows the changed list.
    func updateListBlockView(_ view: UIView, body: String, index: Int) {
        guard let controller = listControllers.first(where: { $0.view === view }), let root = listBlockView(body, index: index) else { return }
        controller.rootView = AnyView(root.frame(maxHeight: .infinity, alignment: .top))
    }

    private func listBlockView(_ body: String, index: Int) -> PhoneListBlockView? {
        guard let list = ListDefinition(block: body) else { return nil }
        let store = store
        return PhoneListBlockView(embeds: store.embeds, list: list, index: index, rows: listBlockRows,
                                  open: { store.linkedRoute = .note($0) },
                                  unfold: { [weak self] rows in self?.showRows(rows, ofListBlock: index) },
                                  edit: { [weak self] in self?.editList(block: index) },
                                  newNote: (ListNewNote(list: list, kinds: store.kinds).buttonTitle, { [weak self] in
                                      self?.commitTitle()
                                      store.createNote(for: list)
                                  }),
                                  onWidth: { [weak self] drawn in
                                      guard let width = self?.textView?.blockEmbedWidth else { return }
                                      store.embeds.drew(list, isBlock: true, width: width, drawn: drawn)
                                  })
    }

    /// Shows `rows` of a `list` block, its room in the text changing to fit.
    private func showRows(_ rows: Int, ofListBlock index: Int) {
        listBlockRows.set(rows, of: index)
        textView?.restyleEmbeds()
    }

    /// A list being changed in the filters sheet: the note's `block`th `list` block, or (nil)
    /// the note's own list.
    struct ListEditing: Identifiable {
        let id = UUID()
        let list: ListDefinition
        let block: Int?
    }

    /// Opens the filters of the note's `index`th `list` block, or (nil) of the note's own list.
    /// The slash menu's commands that need the vault: a template, a property, a link to a
    /// daily note. False for the rest, which the editor does.
    func performSlash(_ command: SlashCommand) -> Bool {
        switch command.id {
        case .template:
            guard !store.templates.isEmpty else { return true }
            textView?.resignFirstResponder()
            choosesTemplate = true
        case .property:
            textView?.resignFirstResponder()
            showsProperties = true
        case .image:
            imageLocation = textView?.selectedRange.location
            textView?.resignFirstResponder()
            choosesImageSource = true
        case .todaysNote, .tomorrowsNote:
            let day = command.id == .todaysNote ? Date() : Calendar.current.date(byAdding: .day, value: 1, to: Date())!
            let title = Templates.dailyNoteURL(for: day, in: store.root, settings: store.settings).deletingPathExtension().lastPathComponent
            textView?.format { $0.inserting("[[\(self.store.linkText(forTitle: title))]]") }
        default:
            return false
        }
        return true
    }

    /// Photos chosen for the slash menu's Image, read and then put in.
    func addPhotos(_ items: [PhotosPickerItem]) {
        guard !items.isEmpty else { return }
        chosenPhotos = []
        Task { [weak self] in
            var images: [(data: Data, type: UTType?)] = []
            for item in items {
                if let data = try? await item.loadTransferable(type: Data.self) {
                    images.append((data, item.supportedContentTypes.first))
                }
            }
            self?.insertImages(images)
        }
    }

    /// Image files chosen in Files for the slash menu's Image.
    func addImageFiles(_ urls: [URL]) {
        let images = urls.compactMap { url -> (data: Data, type: UTType?)? in
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            return (try? Data(contentsOf: url)).map { ($0, UTType(filenameExtension: url.pathExtension)) }
        }
        insertImages(images)
    }

    /// Saves images in the vault, in the attachment folder as on the Mac, and embeds them at
    /// the cursor, on lines of their own, as one step to undo.
    func insertImages(_ images: [(data: Data, type: UTType?)]) {
        guard !images.isEmpty, let textView else { return }
        let root = store.root
        var names: [String] = []
        for image in images {
            do {
                let saved = try VaultImages.save(image.data, type: image.type, forNote: note, vault: root, setting: store.settings.attachmentFolder)
                store.embeds.images.append(saved)
                names.append(saved.name)
            } catch {
                notice = images.count == 1 ? "The image couldn’t be added." : "An image couldn’t be added."
            }
        }
        guard !names.isEmpty else { return }
        let embeds = names.map { "![[\($0)]]" }.joined(separator: "\n")
        textView.becomeFirstResponder()
        if let location = imageLocation, location <= (textView.text as NSString).length {
            textView.selectedRange = NSRange(location: location, length: 0)
        }
        imageLocation = nil
        textView.format { $0.insertingBlock(embeds, selecting: nil) }
    }

    func editList(block index: Int?) {
        guard let textView else { return }
        let list: ListDefinition?
        if let index {
            list = textView.listBlockBody(at: index).flatMap { ListDefinition(block: (textView.text as NSString).substring(with: $0)) }
        } else {
            list = ListDefinition(frontmatter: Frontmatter.parse(textView.text))
        }
        guard let list else { return }
        textView.resignFirstResponder()
        editingList = ListEditing(list: list, block: index)
    }

    /// Writes what the filters sheet changed, as one edit.
    func write(_ changed: ListDefinition, for editing: ListEditing) {
        if let block = editing.block { writeListBlock(changed, at: block) } else { writeList(changed) }
    }

    /// Writes a changed list into the note's `index`th `list` block, as one step to undo: its
    /// lines rewritten, keeping any the list doesn't read.
    func writeListBlock(_ changed: ListDefinition, at index: Int) {
        guard let textView, let range = textView.listBlockBody(at: index) else { return }
        let body = (textView.text as NSString).substring(with: range)
        guard let current = ListDefinition(block: body), changed != current else { return }
        textView.replaceListBlockBody(at: index, with: changed.blockBody(over: body), actionName: "Change List")
    }

    #if DEBUG
    /// `-PhoneEditList block|note`, with `-undo` after it to undo the edit too: changes the
    /// note's first `list` block, or its own list, as the filters would (its first condition
    /// taken away, sorted by title, its first two columns swapped), for trying the writing.
    private func debugEditList(_ step: String) {
        func changed(_ list: ListDefinition) -> ListDefinition {
            var list = list
            if !list.conditions.isEmpty { list.conditions.removeFirst() }
            list.sort = [NoteQuery.Sort(.field(.title))]
            if list.columns.count > 1 { list.columns.swapAt(0, 1) }
            return list
        }
        guard let textView else { return }
        if step.hasPrefix("block") {
            guard let range = textView.listBlockBody(at: 0),
                  let list = ListDefinition(block: (textView.text as NSString).substring(with: range)) else { return }
            writeListBlock(changed(list), at: 0)
        } else {
            guard let list = ListDefinition(frontmatter: Frontmatter.parse(textView.text)) else { return }
            writeList(changed(list))
        }
        if step.hasSuffix("-undo") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { textView.undoManager?.undo() }
        }
    }
    #endif

    /// Writes a changed list into the note's properties, if it's a list note, as one step to
    /// undo: only the properties that changed, by the note's spelling of them.
    func writeList(_ changed: ListDefinition) {
        guard let textView, let edit = changed.propertyEdit(in: textView.text) else { return }
        textView.applyAboveBody(edit.range, with: edit.replacement)
        textView.undoManager?.setActionName("Change List")
    }

    private func host(_ view: some View) -> UIView {
        // (From the top, should its room be a moment behind.)
        let controller = UIHostingController(rootView: AnyView(view.frame(maxHeight: .infinity, alignment: .top)))
        controller.sizingOptions = []
        controller.view.backgroundColor = .clear
        listControllers.append(controller)
        return controller.view
    }

    /// Shows the note's own results under its title, if it's a list, as its properties change.
    private func showList(_ changed: ListDefinition?) {
        guard changed != list else { return }
        list = changed
        if isList != (changed != nil) { isList = changed != nil }
        guard let header else { return }
        guard let changed else {
            header.list = nil
            return textView?.setNeedsLayout() ?? ()
        }
        let store = store
        var view = PhoneListView(embeds: store.embeds, list: changed, limit: 200, open: { opened in
            if let opened { store.linkedRoute = .note(opened) }
        }, onHeight: { [weak self] height in
            guard let self, let header = self.header, header.listHeight != height else { return }
            header.listHeight = height
            self.textView?.setNeedsLayout()
        }, edit: { [weak self] in self?.editList(block: nil) }, saysAll: true)
        // "New book": a note made to be in the list.
        view.newNote = (ListNewNote(list: changed, kinds: store.kinds).buttonTitle, { [weak self] in
            self?.commitTitle()
            store.createNote(for: self?.list ?? changed)
        })
        header.list = host(view)
        textView?.setNeedsLayout()
    }

    @objc private func editingChanged(_ notification: Notification) {
        guard let view = notification.object as? UITextView, view === textView || view === titleField else { return }
        isWriting = textView?.isFirstResponder == true || titleField?.isFirstResponder == true
        formatBar?.showsTools = textView?.isFirstResponder == true
    }

    /// Going to the background (the phone locked, another app): saved.
    @objc private func resignActive() {
        save()
        keepPlace()
        if let textView { store.noteCursor(textView.selectedRange.location) }
    }

    /// The vault is about to change: saved, into the vault it belongs to.
    @objc private func saveNow() { save() }

    /// The vault's been read again: a note that was downloading opens once it's here, and one
    /// changed elsewhere (on the Mac) is read again if it has no edits here. One with edits
    /// keeps them; saving them then puts them in a conflict copy, as before.
    @objc private func vaultScanned(_ notification: Notification) {
        let appeared = notification.userInfo?["appeared"] as? [Note] ?? []
        defer { appearedBefore = appeared }
        if isDownloading { return open() }
        // Renamed or moved on another device, and found by the store: followed.
        let current = store.currentID(note.id)
        if current != note.id, let moved = store.note(current), !FileManager.default.fileExists(atPath: note.url.path) {
            return follow(moved)
        }
        if let known = store.note(note.id), known.title != note.title, known.isDownloaded {
            // Retitled on another device (its `title:` is in the text).
            note = known
            if titleField?.isFirstResponder != true, !store.isUntitled(known.id) { titleField?.text = known.title }
        }
        if store.note(note.id) == nil, !FileManager.default.fileExists(atPath: note.url.path) {
            noteWentElsewhere(appeared: appeared + appearedBefore)
        } else {
            if fileIsMissing {
                // Back where it was.
                fileIsMissing = false
                saveProblem = nil
                save()
            }
            reloadIfUnedited()
        }
    }

    /// The note's file is gone. Renamed or moved on another device, it's followed: found by its
    /// text among the notes that have just appeared, edits and all. Otherwise it was deleted (or
    /// changed as well as moved), and that's said; edits are kept and can be saved again.
    private func noteWentElsewhere(appeared: [Note]) {
        guard let onDisk else { return }
        let name = note.url.lastPathComponent
        // Moved: the same name first. Then renamed, up to a sensible number of reads.
        let candidates = (appeared.filter { $0.url.lastPathComponent == name } + appeared.filter { $0.url.lastPathComponent != name })
            .filter { $0.isDownloaded && store.note($0.id) != nil }
            .prefix(20)
        if let found = candidates.first(where: { (try? NoteReader.read(contentsOf: $0.url)) == onDisk }) {
            store.noteMovedElsewhere(from: note.id, to: found)
            return follow(found)
        }
        guard !fileIsMissing else { return }
        fileIsMissing = true
        let edited = textView.map { $0.text != onDisk } ?? false
        if edited, let text = textView?.text { _ = try? store.drafts.keep(text, for: note.id) }
        saveProblem = "This note was deleted, renamed or moved on another device." + (edited ? " Your changes are kept." : "")
    }

    /// Carries on in the note where it is now, with anything typed meanwhile, and takes in
    /// any change made to it there.
    private func follow(_ moved: Note) {
        note = moved
        titleField?.text = store.isUntitled(moved.id) ? "" : moved.title
        fileIsMissing = false
        saveProblem = nil
        save()
        reloadIfUnedited()
    }

    /// Writes the note back where it was, after its file went: only when asked.
    func recreateFile() {
        guard let text = textView?.text else { return }
        do {
            try NoteWriter.recreate(text, at: note.url)
            onDisk = text
            saveProblem = nil
            fileIsMissing = false
            store.drafts.remove(for: note.id)
            store.refresh()
        } catch {
            saveProblem = "Point couldn’t write the note again (\(error.localizedDescription)). Your changes are kept."
        }
    }

    func dismissNotice() { notice = nil }

    /// Changed on another device since it was read here, the edits went to a conflict copy
    /// beside it. Writing carries on in the copy, so later saves don't each make another; the
    /// note itself has the other device's version.
    private func continueInCopy(_ copy: URL) {
        let original = note
        let folder = (original.id as NSString).deletingLastPathComponent
        let name = copy.deletingPathExtension().lastPathComponent
        note = Note(id: folder.isEmpty ? copy.lastPathComponent : "\(folder)/\(copy.lastPathComponent)", url: copy,
                    title: name, modified: Date(), created: Date(), isDownloaded: true)
        titleField?.text = name
        notice = "“\(original.title)” was changed on another device while you were writing. Your version is now a note of its own, “\(name)”, beside it."
        store.refresh()
    }

    /// Whether the note is still on its way from iCloud: shown as such, and not editable, so
    /// nothing typed into the empty page is lost.
    private var isDownloading = false
    /// The note couldn't be read, so it isn't editable, until it can.
    private var couldntRead = false
    /// Debug builds, `-PointPretendNotDownloaded "<note's path>"`: the note read as if iCloud had
    /// taken it off the phone, with no signal to bring it back.
    private static func pretendsNotDownloaded(_ note: Note) -> Bool {
        #if DEBUG
        UserDefaults.standard.string(forKey: "PointPretendNotDownloaded") == note.id
        #else
        false
        #endif
    }

    /// Showing the note's copy (`NoteCopies`), not the note: it isn't on the phone yet.
    @Published private(set) var isShowingCopy = false

    func open() {
        guard let textView else { return }
        let readStart = CACurrentMediaTime()
        let text: String
        do {
            // What was read as the screen was made, the first time.
            if let firstRead {
                text = firstRead
                self.firstRead = nil
            } else {
                if Self.pretendsNotDownloaded(note) { throw NoteReader.ReadError.notDownloaded }
                text = try NoteReader.read(note)
            }
        } catch {
            // A note that's gone from the vault isn't downloading.
            let isGone = store.hasScanned && store.note(note.id) == nil
            isDownloading = (error as? NoteReader.ReadError) == .notDownloaded && !isGone
            couldntRead = true
            textView.isEditable = false
            // Not on the phone, and copied before: its copy, to read (with no signal, it may
            // be a while coming). Not edited: the note itself is, once it's here.
            if isDownloading, !isShowingCopy, let copy = store.noteCopies.copy(of: note.id) {
                isShowingCopy = true
                textView.showsMarkdown = store.showsMarkdown
                showInvisibles()
                header?.showsProperties = !store.showsMarkdown
                textView.load(copy.text)
                titleField?.text = note.title
                PhoneVault.log("opened \(note.title) from its copy: not on the phone")
            }
            if isShowingCopy, let copy = store.noteCopies.copy(of: note.id) {
                let when = copy.modified.formatted(date: .abbreviated, time: .shortened)
                saveProblem = "This note isn’t on your phone yet, so this is a copy of it from \(when), to read. It can be edited once it’s downloaded."
            } else {
                saveProblem = isDownloading ? "This note is still downloading from iCloud."
                    : isGone ? "This note was deleted, renamed or moved on another device." : "Point couldn’t read this note."
            }
            return
        }
        if isDownloading || couldntRead {
            isDownloading = false
            couldntRead = false
            isShowingCopy = false
            saveProblem = nil
        }
        let read = (CACurrentMediaTime() - readStart) * 1000
        // A clip opens for reading, the first time it's opened here (not while the Markdown
        // shows, which is for fixing things).
        let firstOpen = onDisk == nil
        if firstOpen {
            canRead = !isNew && !store.showsMarkdown && Reading.clipFormat(text, kinds: store.kinds) != nil
            isReading = canRead && Reading.opensForReading(text, kinds: store.kinds)
            opensForReading = isReading
        }
        textView.showsMarkdown = store.showsMarkdown
        showInvisibles()
        header?.showsProperties = !store.showsMarkdown
        applyReading()
        textView.isEditable = !isReading
        let load = textView.load(text)
        if isReading { minutesToRead = Reading.minutes(toRead: text) }
        onDisk = text
        textBeforeUndatedEdit = nil
        noteWebImages(in: text)
        noteFrontmatter(of: text)
        // Made from a list it isn't in yet: what it needs.
        if firstOpen, let needs = store.takeListNotice(for: note.id) { notice = needs }
        #if DEBUG
        // `-PhoneTypeText "words"` types that at the end of the note, as the keyboard would, and
        // `-PhoneUndoAfter YES` then types more once it's saved, undoes
        // it all, redoes it, logging both, and leaves the note.
        if firstOpen, let typed = UserDefaults.standard.string(forKey: "PhoneTypeText") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak textView] in
                guard let textView else { return }
                textView.becomeFirstResponder()
                textView.selectedRange = NSRange(location: (textView.text as NSString).length, length: 0)
                guard UserDefaults.standard.bool(forKey: "PhoneUndoAfter") else { return typed.forEach { textView.insertText(String($0)) } }
                // (Characters inserted one by one from code aren't kept for undo.)
                if let end = textView.textRange(from: textView.endOfDocument, to: textView.endOfDocument) { textView.replace(end, withText: typed) }
                DispatchQueue.main.asyncAfter(deadline: .now() + 2) {
                    if let end = textView.textRange(from: textView.endOfDocument, to: textView.endOfDocument) { textView.replace(end, withText: " And more.") }
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + 4) {
                    // Every step there is, then as many redone.
                    var steps = 0
                    while textView.undoManager?.canUndo == true, steps < 20 { textView.undoManager?.undo(); steps += 1 }
                    PhoneVault.log("undid \(steps) steps, to: \(textView.text ?? "")")
                    for _ in 0..<steps { textView.undoManager?.redo() }
                    PhoneVault.log("redone, to: \(textView.text ?? "")")
                    // Then back to the list, as the note's left.
                    var next: UIResponder? = textView
                    while let responder = next, !(responder is UINavigationController) { next = responder.next }
                    (next as? UINavigationController)?.popViewController(animated: false)
                }
            }
        }
        // `-PhoneShowProperties YES` opens its properties.
        if firstOpen, UserDefaults.standard.bool(forKey: "PhoneShowProperties") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.showsProperties = true }
        }
        // `-PhoneAddSuggested 2` adds that many of what's suggested for it, one straight after another.
        if firstOpen, case let number = UserDefaults.standard.integer(forKey: "PhoneAddSuggested"), number > 0 {
            DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
                self?.suggestedProperties.prefix(number).forEach { self?.add($0) }
            }
        }
        // `-PhoneShowRelated YES` opens its related notes; `-PhoneOpenRecall YES`, last time at its first line.
        if firstOpen, UserDefaults.standard.bool(forKey: "PhoneShowRelated") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in self?.showsRelated = true }
        }
        if firstOpen, UserDefaults.standard.bool(forKey: "PhoneOpenRecall") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { [weak self] in
                guard let last = self?.found.lastTime else { return }
                self?.openRelated(last.id, at: last.highlights.lines.last?.range)
            }
        }
        if firstOpen, let step = UserDefaults.standard.string(forKey: "PhoneEditList") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.debugEditList(step) }
        }
        // `-PhoneListSheet note|0|1…` opens the filters of the note's own list, or of a block.
        if firstOpen, let which = UserDefaults.standard.string(forKey: "PhoneListSheet") {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in self?.editList(block: Int(which)) }
        }
        #endif
        if let draft = store.drafts.draft(for: note.id) {
            if draft.text == text { store.drafts.remove(for: note.id) } else { recoveredDraft = draft }
        }
        titleField?.text = store.isUntitled(note.id) ? "" : note.title
        // A new note: straight to typing its title. Come back to: straight back to typing.
        // Reading: back where the reader was.
        let resumed = store.resumeCursor(for: note.id)
        if isNew {
            focusTitle()
        } else if let place = store.revealRange(for: note.id, in: text), NSMaxRange(place) <= (text as NSString).length {
            // Opened from one of another note's backlinks, at the link to that note, or from
            // Search, at what it found. Once it's on screen, at its size.
            if isReading, firstOpen { observeScrolling() }
            DispatchQueue.main.async { [weak self] in
                self?.textView?.reveal(place)
                self?.updateProgress()
            }
        } else if isReading {
            if firstOpen { observeScrolling() }
            if firstOpen, let place = store.places.place(for: note.id) {
                let location = Reading.location(of: place, in: text)
                DispatchQueue.main.async { [weak self] in
                    self?.textView?.scroll(toTop: location)
                    self?.updateProgress()
                }
            }
        } else if let cursor = resumed {
            textView.placeCursor(at: cursor)
            textView.becomeFirstResponder()
        }
        refreshRelated()
        refreshSuggestions()
        openedTimings = "Read \(Int(read)) ms, shown \(Int(load)) ms (\(text.count / 1000)k characters)"
        if showsTimings {
            timings = openedTimings
            PhoneVault.log("opened \(note.title): \(openedTimings)")
            typeTest()
        }
    }

    func open(_ link: LinkTarget) { store.open(link, from: note.id) }

    /// Lets go of the keyboard, from the title or the note's text. Leaving the title hands the
    /// cursor to the note's text, its superview, so that's let go of as well.
    func hideKeyboard() {
        textView?.window?.endEditing(true)
        DispatchQueue.main.async { [weak self] in _ = self?.textView?.resignFirstResponder() }
    }

    // MARK: Reading

    /// Sets the note for reading (the reader's type, margins and page, the byline under the
    /// title) or for writing, as it is now.
    func applyReading() {
        guard let textView else { return }
        // What's at the top stays there as the type changes size.
        let top = isReading && textView.window != nil && textView.textStorage.length > 0 ? textView.topVisibleLocation : nil
        let reader = store.reader
        textView.typography = isReading ? reader.typography : store.typography
        textView.isSerif = isReading && reader.isSerif
        textView.dividerLine = isReading ? ReaderNotes.marker : nil
        showInvisibles()
        let margin: CGFloat = isReading ? reader.margin : 16
        updateEndRoom()
        if textView.textContainerInset.left != margin {
            textView.textContainerInset.left = margin
            textView.textContainerInset.right = margin
        }
        let page = isReading ? reader.page : .system
        textView.backgroundColor = page.background
        textView.overrideUserInterfaceStyle = page.style
        // Selecting while reading is for highlighting, not formatting.
        let accessory = isReading ? nil : formatBar
        if textView.inputAccessoryView !== accessory {
            textView.inputAccessoryView = accessory
            if textView.isFirstResponder { textView.reloadInputViews() }
        }
        titleField?.setReading(isReading, serif: reader.isSerif)
        header?.showReading(isReading ? Reading.byline(of: frontmatter, minutes: minutesToRead) : nil)
        updateMarks()
        textView.setNeedsLayout()
        if let top {
            textView.layoutIfNeeded()
            textView.scroll(toTop: top)
            updateProgress()
        }
    }

    /// Marks the invisible characters, if they're to show: never while reading, whose menu
    /// can't turn them off.
    func showInvisibles() { textView?.showsInvisibles = store.showsInvisibles && !isReading }

    /// Edit: the note as any other, editable, the cursor at the top of what was showing.
    func edit() {
        guard isReading, let textView else { return }
        keepPlace()
        let top = textView.topVisibleLocation
        isReading = false
        setBarsHidden(false)
        releaseInsets()
        applyReading()
        textView.isEditable = true
        textView.scroll(toTop: top)
        textView.selectedRange = NSRange(location: max(top, textView.bodyStart), length: 0)
        textView.becomeFirstResponder()
    }

    /// Done: saved, and set for reading again, where the editing was.
    func doneEditing() {
        guard canRead, !isReading, let textView else { return }
        save()
        hideKeyboard()
        let top = textView.topVisibleLocation
        isReading = true
        minutesToRead = Reading.minutes(toRead: textView.text)
        textView.isEditable = false
        applyReading()
        DispatchQueue.main.async { [weak self] in
            self?.textView?.scroll(toTop: top)
            self?.updateProgress()
        }
    }

    private func observeScrolling() {
        scrolling = textView?.observe(\.contentOffset, options: [.new]) { [weak self] _, _ in
            Task { @MainActor [weak self] in self?.scrolled() }
        }
    }

    private func scrolled() {
        guard isReading else { return }
        updateProgress()
        // Gone back into it after marking it read: its place counts again.
        if startsOverNextTime, textView?.isTracking == true, progress < 0.97 { startsOverNextTime = false }
        hideOrShowBars()
        // Kept once scrolling stops, not at every step.
        pendingPlace?.cancel()
        pendingPlace = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled else { return }
            self?.keepPlace()
        }
    }

    /// Scrolled on by hand, the bars go; scrolled back, or at the top or the end, they come
    /// back. Measured by the finger, as the offset jumps as the bars go.
    private func hideOrShowBars() {
        guard let textView else { return }
        let offset = textView.contentOffset.y
        let top = -textView.adjustedContentInset.top
        let end = textView.contentSize.height - textView.bounds.height + textView.adjustedContentInset.bottom
        if offset <= top + 20 || offset >= end - 4 { return setBarsHidden(false) }
        guard textView.isTracking else { return }
        // Well past a nudge either way: a short adjustment while reading leaves them be.
        let dragged = textView.panGestureRecognizer.translation(in: textView).y
        if dragged < -Self.hideDistance { setBarsHidden(true) } else if dragged > Self.showDistance { setBarsHidden(false) }
    }

    /// How far a drag goes on before the bars go, and back before they return, in points:
    /// coming back takes less, as wanting them is wanting them now.
    private static let hideDistance: CGFloat = 90
    private static let showDistance: CGFloat = 50

    func setBarsHidden(_ hidden: Bool) {
        guard hidden != barsHidden, isReading || !hidden else { return }
        if hidden { holdInsets() }
        withAnimation(.easeInOut(duration: hidden ? 0.25 : 0.18)) { barsHidden = hidden }
        // No fading at the edges, with nothing there to keep clear of.
        textView?.topEdgeEffect.isHidden = hidden
        textView?.bottomEdgeEffect.isHidden = hidden
    }

    /// The text view's own insets before they were held, while they are.
    private var heldInsets: UIEdgeInsets?

    /// Keeps the text's insets as they are with the bars showing, while they come and go: left
    /// to follow the safe area, they changed as the bars did, and the text moved under the finger.
    private func holdInsets() {
        guard heldInsets == nil, let textView else { return }
        heldInsets = textView.contentInset
        let insets = textView.adjustedContentInset
        textView.contentInsetAdjustmentBehavior = .never
        textView.contentInset = insets
    }

    /// The insets following the safe area again, for writing.
    private func releaseInsets() {
        guard let held = heldInsets, let textView else { return }
        heldInsets = nil
        textView.contentInsetAdjustmentBehavior = .automatic
        textView.contentInset = held
    }

    /// A double tap on the text while reading (not on a link or a selection) brings the bars
    /// back, or puts them away.
    func readerTapped() {
        guard isReading, let textView, textView.selectedRange.length == 0 else { return }
        setBarsHidden(!barsHidden)
    }

    private func updateProgress() {
        guard let textView else { return }
        let top = -textView.adjustedContentInset.top
        let end = textView.contentSize.height - textView.bounds.height + textView.adjustedContentInset.bottom
        let through = end > top ? (textView.contentOffset.y - top) / (end - top) : 1
        let clamped = min(max(Double(through), 0), 1)
        if abs(clamped - progress) > 0.002 || (clamped == 1) != (progress == 1) { progress = clamped }
        let left = clamped >= 0.995 ? 0 : max(1, Int((Double(minutesToRead) * (1 - clamped)).rounded(.up)))
        if left != minutesLeft { minutesLeft = left }
    }

    /// Shows the note as it is now (changed on another device, or your notes saved), while
    /// reading: the same paragraph stays at the top.
    private func showWhileReading(_ text: String) {
        guard let textView else { return }
        let place = Reading.place(at: textView.topVisibleLocation, in: textView.text)
        textView.load(text)
        onDisk = text
        minutesToRead = Reading.minutes(toRead: text)
        noteFrontmatter(of: text)
        header?.showReading(Reading.byline(of: frontmatter, minutes: minutesToRead))
        textView.layoutIfNeeded()
        textView.scroll(toTop: Reading.location(of: place, in: text))
        updateProgress()
    }

    // MARK: Undo, and earlier versions

    /// The first change here since the note was opened keeps it as it was, to put back later
    /// (Earlier versions), when undo can't reach it any more.
    private func keepAsOpened(before text: String) {
        guard !keptAsOpened, let onDisk, text != onDisk else { return }
        keptAsOpened = true
        try? store.versions.keep(onDisk, for: note.id)
    }

    /// Follows the note's undo, for the Undo and Redo buttons, while the note is showing.
    ///
    /// Not `.NSUndoManagerCheckpoint`: asking `canRedo` posts one, so `updateUndo` would set
    /// itself off again without end, and with a second note open, every note's observer
    /// answering every checkpoint, the work doubled each round until the app ran out of memory.
    func observeUndo() {
        stopObservingUndo()
        let names: [Notification.Name] = [.NSUndoManagerDidCloseUndoGroup, .NSUndoManagerDidUndoChange,
                                          .NSUndoManagerDidRedoChange]
        undoObservers = names.map {
            NotificationCenter.default.addObserver(forName: $0, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.updateUndo() }
            }
        }
        updateUndo()
    }

    func stopObservingUndo() {
        undoObservers.forEach(NotificationCenter.default.removeObserver)
        undoObservers = []
    }

    private func updateUndo() {
        let manager = textView?.undoManager
        let undo = manager?.canUndo ?? false, redo = manager?.canRedo ?? false
        if undo != canUndo { canUndo = undo }
        if redo != canRedo { canRedo = redo }
    }

    func undo() {
        textView?.undoManager?.undo()
        updateUndo()
    }

    func redo() {
        textView?.undoManager?.redo()
        updateUndo()
    }

    /// Selects the next odd invisible character (see `Invisibles`); a buzz if there's none.
    func findNextInvisibleCharacter() {
        guard let textView else { return }
        if !textView.findNextInvisibleCharacter() { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
    }

    /// Cleans up the odd invisible characters in the selection or the whole note, as one
    /// edit to undo; a buzz if there are none.
    func cleanUpInvisibleCharacters() {
        guard let textView else { return }
        if textView.cleanUpInvisibleCharacters() == 0 { UINotificationFeedbackGenerator().notificationOccurred(.warning) }
        updateUndo()
    }

    /// The note as it was, newest first.
    var earlierVersions: [NoteVersions.Version] { store.versions.versions(for: note.id) }
    /// The note's text as it is here now.
    var currentText: String? { textView?.text }

    /// Puts an earlier version back, keeping the note as it is now as a version too. Writing,
    /// as an edit, which Undo takes back; reading, written to the file and shown, as your
    /// notes are.
    func restore(_ version: NoteVersions.Version) {
        guard let textView, let current = textView.text, current != version.text else { return }
        try? store.versions.keep(current, for: note.id)
        if isReading {
            guard save(), let onDisk else { return }
            do {
                let outcome = try NoteWriter.write(version.text, to: note.url, expecting: onDisk, ifChanged: .saveCopy)
                if case .savedAsConflictCopy(let copy) = outcome { continueInCopy(copy) }
                showWhileReading(version.text)
                store.noteEdited(note.id)
            } catch {
                saveProblem = "Point couldn’t put that version back (\(error.localizedDescription))."
            }
        } else {
            textView.applyAboveBody(NSRange(location: 0, length: (current as NSString).length), with: version.text)
            save()
        }
        updateUndo()
    }

    // MARK: Marking read

    /// What marking this clip read is called, if it can be: "Mark complete", or from the clippings
    /// folder, "Mark complete and move to Sources". Nil for other notes, or a clip read and filed.
    var markReadLabel: String? {
        guard canRead else { return nil }
        let waiting = Clipping.isWaiting(in: FolderTree.folder(of: note.id), clippings: store.clippingsFolder)
        let read = hasReadDate
        if waiting { return read ? "Move to \(Clipping.readFolder)" : "Mark complete and move to \(Clipping.readFolder)" }
        return read ? nil : "Mark complete"
    }

    #if DEBUG
    /// What VoiceOver is given: each stop, what a double tap does to the first to-do and the first
    /// link, and what there is once it's being written in.
    func speakForChecking() async {
        guard let textView else { return }
        var lines: [String] = []
        func stops() -> [NSObject] { (textView.accessibilityElements ?? []).compactMap { $0 as? NSObject } }
        func describe(_ stop: NSObject) -> String {
            if stop is UIView { return "[view] \(type(of: stop))" }
            let traits: [(UIAccessibilityTraits, String)] = [(.header, "heading"), (.button, "button"), (.link, "link"), (.image, "image")]
            let named = traits.filter { stop.accessibilityTraits.contains($0.0) }.map(\.1)
            let frame = stop.accessibilityFrame
            return ([stop.accessibilityLabel ?? "(no label)", stop.accessibilityValue, named.isEmpty ? nil : named.joined(separator: "+"),
                     stop.accessibilityHint, stop.accessibilityCustomActions.map { "actions: " + $0.map(\.name).joined(separator: ", ") }] as [String?])
                .compactMap { $0 }.joined(separator: " | ") + " @ \(Int(frame.minY))+\(Int(frame.height))"
        }
        lines.append("One thing: \(textView.isAccessibilityElement)")
        lines += stops().map(describe)
        if let todo = stops().first(where: { $0.accessibilityValue == "Not done" }) {
            lines.append("TICK \(todo.accessibilityActivate()): " + describe(todo) + ", same stop: \(stops().contains { $0 === todo })")
        }
        if let last = stops().last(where: { !($0 is UIView) }) {
            last.accessibilityElementDidBecomeFocused()
            lines.append("LAST, in sight: " + describe(last) + ", scrolled to \(Int(textView.contentOffset.y)) of \(Int(textView.contentSize.height)), window \(Int(textView.bounds.height))")
        }
        if textView.isEditable, let text = stops().first(where: { $0.accessibilityHint == "Edits the note here." }) {
            lines.append("EDIT \(text.accessibilityActivate()) at \(textView.selectedRange.location), typing: \(textView.isFirstResponder), parts: \(stops().count)")
            lines.append("VALUE " + (textView.accessibilityValue ?? "none"))
            textView.insertText("New ")
            lines.append("TYPED " + (textView.accessibilityValue ?? "none").prefix(60))
            textView.resignFirstResponder()
            lines.append("DONE, typing: \(textView.isFirstResponder); " + (stops().first { !($0 is UIView) }.map(describe) ?? "none"))
        }
        let opened = textView.onOpenLink
        textView.onOpenLink = { lines.append("OPENED \($0)") }
        for action in stops().flatMap({ $0.accessibilityCustomActions ?? [] }) where action.name.hasPrefix("Open ") { _ = action.actionHandler?(action) }
        for link in stops() where !(link is UIView) && link.accessibilityTraits.contains(.link) { _ = link.accessibilityActivate() }
        textView.onOpenLink = opened
        lines.append("ROTOR \((textView.accessibilityCustomRotors ?? []).count)")
        try? lines.joined(separator: "\n").write(to: .documentsDirectory.appending(path: "spoken.txt"), atomically: true, encoding: .utf8)
    }
    #endif

    /// Whether it's an article that's been marked complete.
    var canMarkIncomplete: Bool { canRead && hasReadDate }

    /// Whether the note says when it was read (`read:`, filled in).
    private var hasReadDate: Bool {
        frontmatter?.properties.contains {
            $0.key.caseInsensitiveCompare(Clipping.readProperty) == .orderedSame && $0.values.contains { !$0.isEmpty }
        } ?? false
    }

    /// Shows, at the top, whether the note's been read (a clip, while reading) and is bookmarked.
    func updateMarks() {
        header?.showMarks(completed: canRead && hasReadDate, bookmarked: store.isBookmarked(note.id))
    }

    /// Room under the text for Mark read, at the end of a clip still to be marked.
    private func updateEndRoom() {
        guard let textView else { return }
        let below: CGFloat = isReading && markReadLabel != nil ? 96 : 40
        if textView.textContainerInset.bottom != below { textView.textContainerInset.bottom = below }
    }

    /// Sets `read` to today, if it isn't set, and files the clip in Sources if it's waiting in
    /// the clippings folder (not if it's in Sources already). A shake undoes it.
    func markReadAndFile() {
        commitTitle()
        guard save(), let onDisk else { return }
        let marked = Clipping.markingRead(onDisk)
        let stay = staysPut()
        guard write(marked, marking: true) else { return }
        var mark = CompletedMark(id: note.id, property: Clipping.readProperty, before: onDisk, after: marked, session: self)
        let folder = FolderTree.folder(of: note.id)
        let files = Clipping.isWaiting(in: folder, clippings: store.clippingsFolder)
        if files {
            try? FileManager.default.createDirectory(at: store.root.appendingPathComponent(Clipping.readFolder), withIntermediateDirectories: true)
            move(to: Clipping.readFolder)
            if FolderTree.folder(of: note.id) != folder { mark.filedFrom = folder }
            mark.id = note.id
        }
        if marked != onDisk || mark.filedFrom != nil { store.keepToUndo(mark) }
        store.show(.complete(filed: mark.filedFrom != nil))
        startsOverNextTime = true
        applyReading()
        stay()
        pendingPlace?.cancel()
        store.places.forget(note.id)
    }

    /// Empties `read`, leaving the article where it is. A shake undoes it.
    func markIncomplete() {
        commitTitle()
        guard save(), let onDisk else { return }
        let text = NoteKinds.markingUnread(onDisk, property: Clipping.readProperty), stay = staysPut()
        guard text != onDisk, write(text, marking: false) else { return }
        store.keepToUndo(incomplete: CompletedMark(id: note.id, property: Clipping.readProperty, before: onDisk, after: text, session: self))
        store.show(.incomplete)
        startsOverNextTime = false
        applyReading()
        stay()
        keepPlace()
    }

    /// Gives back the date it had before it was marked incomplete. False if it couldn't be.
    func undo(incomplete mark: CompletedMark) -> Bool {
        commitTitle()
        let stay = staysPut()
        guard save(), let onDisk, write(mark.completed(onDisk), marking: true) else { return false }
        applyReading()
        stay()
        return true
    }

    /// Keeps what's on the screen just where it is while the properties change, to the point: a
    /// paragraph brought to the top, as your notes do, jumped, and took the title away.
    private func staysPut() -> () -> Void {
        guard isReading, let textView, textView.window != nil else { return {} }
        let atTop = textView.contentOffset.y <= -textView.adjustedContentInset.top + 1
        let length = textView.textStorage.length, top = max(textView.topVisibleLocation, textView.bodyStart)
        let past = textView.scrolledPast(top)
        return { [weak self, weak textView] in
            guard let self, let textView else { return }
            textView.layoutIfNeeded()
            if atTop {
                textView.setContentOffset(CGPoint(x: textView.contentOffset.x, y: -textView.adjustedContentInset.top), animated: false)
            } else {
                // Only what's above it has changed in length.
                textView.scroll(toTop: top + textView.textStorage.length - length, past: past)
            }
            updateProgress()
        }
    }

    /// Whether it's on the screen, for undoing what was done to it here.
    var isShowing: Bool { textView?.window != nil }

    /// Puts the note back as it was before it was marked complete. Gives where it is then, or nil
    /// if it couldn't be.
    func undo(_ mark: CompletedMark) -> Note.ID? {
        commitTitle()
        let stay = staysPut()
        guard save(), let onDisk, write(mark.undone(onDisk), marking: false) else { return nil }
        if let folder = mark.filedFrom, FolderTree.folder(of: note.id) != folder { move(to: folder) }
        startsOverNextTime = false
        applyReading()
        stay()
        keepPlace()
        return note.id
    }

    /// Writes the note, marked complete or not, to the file as it is, then shows it, as your notes
    /// are. False if it couldn't be.
    private func write(_ text: String, marking: Bool) -> Bool {
        guard let textView, let onDisk else { return false }
        guard text != onDisk else { return true }
        do {
            let outcome = try NoteWriter.write(text, to: note.url, expecting: onDisk, ifChanged: .saveCopy)
            if case .savedAsConflictCopy(let copy) = outcome { continueInCopy(copy) }
            if isReading {
                showWhileReading(text)
            } else {
                let selection = textView.selectedRange, length = (text as NSString).length
                textView.load(text)
                self.onDisk = text
                noteFrontmatter(of: text)
                textView.selectedRange = NSRange(location: max(0, min(selection.location + length - (onDisk as NSString).length, length)), length: 0)
            }
            store.noteMarked(note.id, read: marking)
            store.noteEdited(note.id)
            return true
        } catch {
            saveProblem = "Point couldn’t mark this \(marking ? "complete" : "incomplete") (\(error.localizedDescription))."
            return false
        }
    }

    // MARK: Your notes

    /// Your notes as the sheet opened with them, or as last saved: if they're different on
    /// disk when saving, they were changed elsewhere meanwhile.
    private var notesBase: String?
    private var pendingNotes: (text: String, task: Task<Void, Never>)?
    @Published var showsNotes = false

    /// Your notes, as the file has them.
    var notes: String { ReaderNotes.notes(in: onDisk ?? "") }
    /// What the notes sheet opens with: your notes, or with a quote just added, a blank line
    /// under it for the cursor.
    private(set) var notesToEdit = ""

    func openNotes() {
        guard isReading, onDisk != nil else { return }
        notesBase = notes
        notesToEdit = notes
        showsNotes = true
    }

    /// Typed in the notes sheet: saved a second after typing stops.
    func notesChanged(_ text: String) {
        pendingNotes?.task.cancel()
        let task = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            self?.saveNotes(text)
        }
        pendingNotes = (text, task)
    }

    /// The sheet closed: what's waiting is saved now.
    func finishNotes() {
        if let pending = pendingNotes { saveNotes(pending.text) }
        notesBase = nil
        notesView = nil
    }

    /// Saves your notes into the file as it is on disk now: the properties and the saved text
    /// are whatever it holds, so a change synced from elsewhere while you wrote is kept. If your
    /// notes themselves were changed elsewhere meanwhile, yours go to a conflict copy, as typing
    /// in the editor does. Nothing changed, nothing's written (an old clip gets no marker).
    @discardableResult
    func saveNotes(_ typed: String) -> Bool {
        pendingNotes?.task.cancel()
        pendingNotes = nil
        guard let base = notesBase, let onDisk else { return true }
        let trimmed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed != base.trimmingCharacters(in: .whitespacesAndNewlines) else { return true }
        var spliced = ReaderNotes.settingNotes(typed, in: onDisk)
        do {
            let disk = try NoteReader.read(note)
            let expecting: String
            if ReaderNotes.notes(in: disk) == base {
                spliced = ReaderNotes.settingNotes(typed, in: disk)
                expecting = disk
            } else {
                // Your notes changed elsewhere too: written over what was read, which no longer
                // matches, so they go to a copy.
                expecting = onDisk
            }
            spliced = UpdatedStamp.stamped(spliced, saved: expecting)
            let outcome = try NoteWriter.write(spliced, to: note.url, expecting: expecting, ifChanged: .saveCopy)
            notesBase = ReaderNotes.notes(in: spliced)
            saveProblem = nil
            store.drafts.remove(for: note.id)
            if case .savedAsConflictCopy(let copy) = outcome { continueInCopy(copy) }
            showWhileReading(spliced)
            store.noteEdited(note.id)
            return true
        } catch {
            let kept = (try? store.drafts.keep(spliced, for: note.id)) != nil
            fileIsMissing = (error as? NoteWriter.WriteError) == .missing
            saveProblem = (fileIsMissing ? "This note was deleted, renamed or moved on another device, so your notes weren’t saved."
                : "Point couldn’t save your notes (\(error.localizedDescription)).")
                + (kept ? " They’re kept." : " Copy them somewhere safe.")
            return false
        }
    }

    // MARK: Highlights

    /// The notes sheet's editor while it's open, to take a quote added from the article.
    weak var notesView: PhoneTextView?

    /// The reader's edit menu over a selection: Highlight, Remove highlight (if it touches
    /// one) and Add to notes (from the saved text). Nothing while editing.
    func readerMenu(for range: NSRange) -> [UIMenuElement] {
        guard isReading, let onDisk, let textView, textView.text == onDisk else { return [] }
        let editing = MarkdownEditing(text: onDisk, selection: range)
        let marker = ReaderNotes.marker
        var actions: [UIMenuElement] = []
        if editing.highlightingSelection(skipping: marker) != nil {
            actions.append(UIAction(title: "Highlight", image: UIImage(systemName: "highlighter")) { [weak self] _ in
                self?.highlight(range)
            })
        }
        if editing.removingHighlights(skipping: marker) != nil {
            actions.append(UIAction(title: "Remove highlight", image: UIImage(systemName: "eraser")) { [weak self] _ in
                self?.removeHighlights(range)
            })
        }
        let inArticle = ReaderNotes.markerLine(in: onDisk).map { range.location > $0.location } ?? true
        if inArticle, range.length > 0, !editing.quotableSelection(skipping: marker).isEmpty {
            actions.append(UIAction(title: "Add to notes", image: UIImage(systemName: "text.badge.plus")) { [weak self] _ in
                self?.addToNotes(range)
            })
        }
        return actions
    }

    func highlight(_ range: NSRange) {
        writeWhileReading { text in
            MarkdownEditing(text: text, selection: range).highlightingSelection(skipping: ReaderNotes.marker)
                .map { (text as NSString).replacingCharacters(in: $0.range, with: $0.replacement) }
        }
    }

    func removeHighlights(_ range: NSRange) {
        writeWhileReading { text in
            MarkdownEditing(text: text, selection: range).removingHighlights(skipping: ReaderNotes.marker)
                .map { (text as NSString).replacingCharacters(in: $0.range, with: $0.replacement) }
        }
    }

    /// Quotes the selection at the end of your notes, highlights it in the article, in one
    /// write, and opens your notes there, for a comment under it.
    func addToNotes(_ range: NSRange) {
        // What's being typed in the sheet goes in first.
        if let pending = pendingNotes { saveNotes(pending.text) }
        var added: String?
        let wrote = writeWhileReading { text in
            let editing = MarkdownEditing(text: text, selection: range)
            let quote = editing.quotableSelection(skipping: ReaderNotes.marker)
            guard !quote.isEmpty else { return nil }
            let highlighted = editing.highlightingSelection(skipping: ReaderNotes.marker)
                .map { (text as NSString).replacingCharacters(in: $0.range, with: $0.replacement) } ?? text
            let notes = ReaderNotes.addingQuote(quote, to: ReaderNotes.notes(in: highlighted)).notes
            added = notes
            return ReaderNotes.settingNotes(notes, in: highlighted)
        }
        guard wrote, let added else { return }
        notesBase = ReaderNotes.notes(in: onDisk ?? "")
        if let notesView {
            notesView.load(added)
            notesView.placeCursor(at: (added as NSString).length)
        } else {
            notesToEdit = added
            showsNotes = true
        }
    }

    /// The note's highlights in the saved text, for the notes sheet's list.
    var highlights: [(range: NSRange, text: String)] { Self.highlights(in: savedText) }
    /// The note as it is on disk.
    var savedText: String { onDisk ?? "" }

    nonisolated static func highlights(in text: String) -> [(range: NSRange, text: String)] {
        let start = ReaderNotes.markerLine(in: text).map(NSMaxRange) ?? 0
        return MarkdownEditing.highlights(in: text, from: start, skipping: ReaderNotes.marker)
    }

    /// Goes to a highlight: its paragraph at the top of the screen.
    func go(to highlight: NSRange) {
        textView?.scroll(toTop: highlight.location)
        updateProgress()
        keepPlace()
    }

    /// Changes the note while reading, as `change` makes it from the file as shown, and writes
    /// it. Changed on another device since it was shown, it's shown as it is now and nothing's
    /// written: a selection made in the old version might not be the same words.
    @discardableResult
    private func writeWhileReading(_ change: (String) -> String?) -> Bool {
        guard isReading, let onDisk else { return false }
        do {
            let disk = try NoteReader.read(note)
            guard disk == onDisk else {
                showWhileReading(disk)
                notice = "This note was changed on another device, so it’s been read again. Try that again."
                return false
            }
            guard let changed = change(disk).map({ UpdatedStamp.stamped($0, saved: disk) }), changed != disk else { return false }
            let outcome = try NoteWriter.write(changed, to: note.url, expecting: disk, ifChanged: .saveCopy)
            saveProblem = nil
            if case .savedAsConflictCopy(let copy) = outcome { continueInCopy(copy) }
            showWhileReading(changed)
            store.noteEdited(note.id)
            return true
        } catch {
            fileIsMissing = (error as? NoteWriter.WriteError) == .missing
                || (error as? NoteReader.ReadError) != nil && store.hasScanned && store.note(note.id) == nil
            saveProblem = fileIsMissing ? "This note was deleted, renamed or moved on another device, so that wasn’t saved."
                : "Point couldn’t save that (\(error.localizedDescription))."
            return false
        }
    }

    /// Keeps where the reader is: the paragraph at the top of the screen.
    func keepPlace() {
        guard canRead, let textView, textView.textStorage.length > 0 else { return }
        pendingPlace?.cancel()
        if startsOverNextTime { return store.places.forget(note.id) }
        store.places.keep(Reading.place(at: textView.topVisibleLocation, in: textView.text), for: note.id)
    }

    /// Shows the raw Markdown, or the formatted note, as on the Mac. With the Markdown showing,
    /// the properties are edited as text, so their button goes.
    func showMarkdown(_ shows: Bool) {
        textView?.showsMarkdown = shows
        header?.showsProperties = !shows
        textView?.setNeedsLayout()
    }

    /// Asks the index what's related to the note: what links here, and what shares its tags
    /// or people (see `Recall`), then ranks and groups them (`RelatedNotes`), as the Mac does.
    func refreshRelated(after delay: Double = 0) {
        relatedTask?.cancel()
        let note = note, rules = recallRules
        relatedTask = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            guard let self, !Task.isCancelled else { return }
            // Only what's on the phone is read: a note iCloud would have to fetch could take minutes.
            guard let index = self.store.searchIndex,
                  let found = await RecallFindings.gather(for: note, rules: rules, notes: self.store.notes, index: index, kinds: self.store.kinds,
                                                          reading: .downloaded, includesMentions: false),
                  !Task.isCancelled, self.note == note, self.recallRules == rules else { return }
            if found != self.found { self.found = found }
            self.relatedIsLoaded = true
            self.rebuildRelated()
        }
    }

    /// Ranks and groups what was found (quick: no lookups), and updates the readout.
    private func rebuildRelated() {
        let store = store
        let make = { [note, recall = recallRules.recall, found] (type: String?) in
            RelatedNotes(noteID: note.id, recall: recall, sharedIDs: found.sharedIDs, values: found.sharedValues,
                         title: { store.note($0)?.title }, name: { store.note($0)?.name },
                         typeProperty: store.kinds.property, backlinks: found.backlinks, type: type)
        }
        let all = make(nil)
        if let type = relatedType, !all.types.contains(where: { $0.type.caseInsensitiveCompare(type) == .orderedSame }) {
            relatedType = nil // Rebuilds again.
            return
        }
        let narrowed = relatedType == nil ? all : make(relatedType)
        if narrowed != related { related = narrowed }
        let isByTopic = recallRules.recall?.basis == .topics || recallRules.draft != nil
        let isRecall = all.sharedTotal > 0 || found.lastTime != nil || found.openCount > 0 || !found.groups.isEmpty
        header?.showRelated(found.shortReadout(related: all, ownType: ownType), icon: isRecall ? (isByTopic ? "rectangle.stack" : "clock.arrow.circlepath") : "link")
        textView?.setNeedsLayout()
    }

    /// Opens a note from the related notes, at one of its lines if given.
    func openRelated(_ id: Note.ID, at line: NSRange? = nil) {
        showsRelated = false
        if let line { return store.open(id, at: line) }
        store.linkedRoute = .note(id)
    }

    /// Opens a note linking here, at its link, from the related notes.
    func open(_ backlink: Backlink) {
        showsRelated = false
        store.open(backlink)
    }

    /// Opens the system's find bar on the note, with `text` searched for.
    func find(_ text: String) {
        guard let interaction = textView?.findInteraction else { return }
        interaction.searchText = text
        interaction.presentFindNavigator(showingReplace: false)
    }

    /// What the format bar offers for a `[[link` or `#tag` being typed.
    func choices(for completion: MarkdownEditing.Completion) -> [String] {
        switch completion.kind {
        case .note: store.titleSuggestions(for: completion.partial).filter { $0 != note.title }
        case .tag: store.tagSuggestions(for: completion.partial)
        case .person: store.peopleSuggestions(for: completion.partial, in: .text)
        }
    }

    func changed(_ text: String) {
        guard let textView else { return }
        noteFrontmatter(of: text)
        if text != onDisk { store.noteEdited(note.id) }
        keepAsOpened(before: text)
        updateUndo()
        if showsTimings {
            timings = "\(openedTimings)\nLast keystroke \(String(format: "%.1f", textView.lastEditMilliseconds)) ms, slowest \(String(format: "%.1f", textView.slowestEditMilliseconds)) ms"
        }
        pendingSave?.cancel()
        pendingSave = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 1_000_000_000)
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    /// Saves unsaved edits, and says whether they're safely stored (or there were none). Changed
    /// elsewhere meanwhile, the edits go to a conflict copy beside the note, as on the Mac.
    ///
    /// Its `updated` date, if it has one, says so too, as on the Mac. An empty one is filled in
    /// only on `leaving`: before that, it would take away what there is to undo.
    @discardableResult
    func save(leaving: Bool = false) -> Bool {
        pendingSave?.cancel()
        guard let textView, let onDisk, var text = textView.text else { return true }
        if let (range, date) = UpdatedStamp.edit(text, saved: onDisk) {
            if textView.stampUpdated(range, with: date) { text = textView.text }
            else if textBeforeUndatedEdit == nil { textBeforeUndatedEdit = onDisk }
        }
        if leaving, let before = textBeforeUndatedEdit {
            textBeforeUndatedEdit = nil
            if let (range, date) = UpdatedStamp.edit(text, saved: before) {
                textView.fillInUpdated(range, with: date)
                text = textView.text
            }
        }
        guard text != onDisk else { return true }
        do {
            let outcome = try NoteWriter.write(text, to: note.url, expecting: onDisk, ifChanged: .saveCopy)
            self.onDisk = text
            noteWebImages(in: text)
            saveProblem = nil
            fileIsMissing = false
            store.drafts.remove(for: note.id)
            if case .savedAsConflictCopy(let copy) = outcome { continueInCopy(copy) }
            return true
        } catch {
            let kept = (try? store.drafts.keep(text, for: note.id)) != nil
            fileIsMissing = (error as? NoteWriter.WriteError) == .missing
            saveProblem = fileIsMissing
                ? "This note was deleted, renamed or moved on another device, so your changes weren’t saved."
                    + (kept ? " They’re kept." : " Copy them somewhere safe.")
                : "Point couldn’t save this note (\(error.localizedDescription))."
                    + (kept ? " Your changes are kept." : " Copy them somewhere safe.")
            return false
        }
    }

    /// Shares the note's file, as it is now, under the title as typed.
    /// The system's share sheet, for the note's file. Presented by UIKit itself: in a SwiftUI
    /// sheet it came up later, inside a sheet of SwiftUI's own.
    func share() {
        commitTitle()
        guard save(), let window = textView?.window, var presenter = window.rootViewController else { return }
        while let presented = presenter.presentedViewController { presenter = presented }
        let sheet = UIActivityViewController(activityItems: [note.url], applicationActivities: nil)
        presenter.present(sheet, animated: true)
    }

    /// Moves the note to the trash, with its latest edits. Those that can't be saved keep it here.
    func moveToTrash() {
        if save() { store.moveToTrash(note.id) } else { store.trashProblem = saveProblem }
    }

    /// Moves the note to `folder`, with its latest edits, and takes in any change that made to
    /// the note's own links.
    func move(to folder: String) {
        commitTitle()
        guard save() else { return }
        do {
            let moved = try store.move(note.id, toFolder: folder)
            note = moved.note
            Task { [weak self] in
                await moved.links.value
                self?.reloadIfUnedited()
            }
        } catch {
            titleProblem = "Point couldn’t move this note (\(error.localizedDescription))."
        }
    }

    /// Reads the note again if it's changed on disk and not here.
    private func reloadIfUnedited() {
        guard let textView, let onDisk, textView.text == onDisk, let text = try? NoteReader.read(note), text != onDisk else { return }
        if isReading { return showWhileReading(text) }
        let selection = textView.selectedRange
        textView.load(text)
        self.onDisk = text
        noteFrontmatter(of: text)
        // The cursor stays about where it was, if the text still reaches there.
        let length = (text as NSString).length
        textView.selectedRange = NSRange(location: min(selection.location, length), length: 0)
    }

    /// Applies a template, filled in, as on the Mac: its properties merged into the note's, and
    /// its body inserted at the cursor, or at the start if the cursor's yet to be placed. One step
    /// to undo.
    func applyTemplate(at url: URL) {
        commitTitle()
        guard let textView, let template = store.templateText(url) else { return }
        let title = store.isUntitled(note.id) ? "" : note.title
        let application = Templates.merge(Templates.render(template, title: title, settings: store.settings), into: textView.text)
        let text = textView.text as NSString
        let at = max(textView.selectedRange.location, textView.bodyStart)
        var body = application.body
        // Frontmatter with no line break after it: the body starts on a line of its own.
        if at > 0, at == textView.bodyStart, text.character(at: at - 1) != 10, !body.isEmpty { body = "\n" + body }
        // At the start of a line with text on it, that text stays on a line of its own.
        if at < text.length, at == text.lineRange(for: NSRange(location: at, length: 0)).location,
           text.character(at: at) != 10, !body.isEmpty, !body.hasSuffix("\n") { body += "\n" }
        textView.undoManager?.beginUndoGrouping()
        // The body first: it comes after the frontmatter, so the block's range stays right.
        if !body.isEmpty { textView.applyAboveBody(NSRange(location: at, length: 0), with: body) }
        if let range = application.frontmatterRange, let block = application.frontmatter, text.substring(with: range) != block {
            textView.applyAboveBody(range, with: block)
        }
        textView.undoManager?.endUndoGrouping()
    }

    // MARK: Web images

    private func noteWebImages(in text: String) {
        let has = WebImages.mightHaveAny(in: text)
        if has != hasWebImages { hasWebImages = has }
    }

    /// Keeps the note's pictures from the web in the vault, as on the Mac: all downloaded at
    /// once, each saved in the attachment folder named after the note, and the note pointed at
    /// the copies, as one step to undo, around anything typed meanwhile. Those that can't be
    /// downloaded stay as they were; a notice says how it went.
    func saveWebImages() {
        guard !isSavingWebImages, let textView else { return }
        commitTitle()
        let addresses = WebImages.find(in: textView.text).map(\.address)
        guard !addresses.isEmpty else {
            hasWebImages = false
            notice = "This note has no images from the web."
            return
        }
        isSavingWebImages = true
        let note = note, root = store.root, settings = store.settings
        let taken = Set(store.embeds.images.map { $0.name.lowercased() })
        let store = store
        Task { [weak self] in
            let downloads = await WebImages.download(addresses)
            var unique: [String] = []
            for address in addresses where !unique.contains(address) { unique.append(address) }
            let ready = unique.compactMap { address in (try? downloads[address]?.get()).map { (address, $0) } }
            let result = await Task.detached(priority: .userInitiated) {
                WebImages.save(ready, forNote: note, vault: root, setting: settings.attachmentFolder, taken: taken)
            }.value
            store.embeds.images += result.saved.values
            let style = WebImages.LinkStyle(settings: settings)
            guard let self, let textView = self.textView else {
                // The note was left meanwhile: pointed at them in its file, if it's as it was.
                _ = VaultChanges.apply("Saved web images", to: [note]) { text in
                    let edits = WebImages.edits(for: text, saved: result.saved, noteURL: note.url, root: root, style: style)
                    return edits.isEmpty ? nil : WebImages.applying(edits, to: text)
                }
                return
            }
            isSavingWebImages = false
            if !result.saved.isEmpty {
                let edits = WebImages.edits(for: textView.text, saved: result.saved, noteURL: self.note.url, root: root, style: style)
                textView.undoManager?.beginUndoGrouping()
                for edit in edits { textView.applyAboveBody(edit.range, with: edit.replacement) }
                textView.undoManager?.endUndoGrouping()
            }
            let count = unique.count, saved = result.saved.count
            let images = { (n: Int) in n == 1 ? "1 image" : "\(n) images" }
            notice = saved == count ? "Saved \(images(count)) in the vault."
                : saved == 0 ? (count == 1 ? "The image couldn’t be downloaded, so it’s still shown from the web."
                                : "None of the \(count) images could be downloaded, so they’re still shown from the web.")
                : "Saved \(saved) of \(images(count)) in the vault. \(count - saved == 1 ? "1 couldn’t be downloaded, so it’s" : "\(count - saved) couldn’t be downloaded, so they’re") still shown from the web."
        }
    }

    // MARK: Properties

    private func noteFrontmatter(of text: String) {
        let parsed = text.hasPrefix("---") ? Frontmatter.parse(text) : nil
        guard parsed != frontmatter || frontmatter == nil else { return }
        frontmatter = parsed
        showPropertyCount()
        if isReading {
            header?.showReading(Reading.byline(of: parsed, minutes: minutesToRead))
            updateEndRoom()
        }
        updateMarks()
        showList(ListDefinition(frontmatter: parsed))
        let typeProperty = store.kinds.property
        let type = parsed?.properties.first { $0.key.caseInsensitiveCompare(typeProperty) == .orderedSame }?
            .values.first?.trimmingCharacters(in: .whitespaces)
        let typeChanged = (type?.isEmpty == false ? type : nil) != ownType
        ownType = type?.isEmpty == false ? type : nil
        let changed = store.recallRules(of: parsed, name: note.datedTitle)
        if changed != recallRules {
            recallRules = changed
            // While it's typed (as the note opens, its loading asks at once, after this).
            refreshRelated(after: 0.3)
        } else if typeChanged {
            rebuildRelated()
        }
    }

    // MARK: Suggested properties

    /// Tags and people to offer in the properties sheet (see `PropertySuggestions`).
    @Published private var suggestions = PropertySuggestions()
    private var suggestionsTask: Task<Void, Never>?

    /// Those to offer now.
    var suggestedProperties: [PropertySuggestions.Offer] {
        isShowingCopy || couldntRead ? [] : suggestions.remaining(in: frontmatter)
    }

    private func showPropertyCount() {
        header?.showProperties(count: shownProperties.count, suggested: suggestedProperties.count)
    }

    /// Works out what to suggest, in the background. Not while the note's being written, unless
    /// asked to: the sparkle on the properties button could move the text.
    func refreshSuggestions(whileWriting: Bool = false) {
        guard let textView, !couldntRead, !isShowingCopy, whileWriting || !textView.isFirstResponder, let index = store.searchIndex else { return }
        let templates = store.settings.templatesFolder
        guard templates.isEmpty || !note.id.lowercased().hasPrefix(templates.lowercased() + "/") else { return }
        suggestionsTask?.cancel()
        let note = note, text: String = textView.text, before = suggestions, typeProperty = store.kinds.property
        let people = store.vaultPeople.people.filter(\.isMet).map { (name: $0.name, others: Array($0.names.dropFirst())) }
        let turnedDown = store.suggestionsTurnedDown(for: note.id)
        suggestionsTask = Task { [weak self] in
            let found = await Task.detached(priority: .utility) {
                try? await PropertySuggestions.gather(for: text, of: note, typeProperty: typeProperty, people: people,
                                                      turnedDown: turnedDown, keeping: before, in: index)
            }.value
            guard let self, !Task.isCancelled, let found, self.note.id == note.id, found != self.suggestions else { return }
            self.suggestions = found
            self.showPropertyCount()
            self.textView?.setNeedsLayout()
        }
    }

    /// Adds one to the note, after what its property has. (From the text as it is now, so two
    /// added one straight after the other are both kept.)
    func add(_ offer: PropertySuggestions.Offer) {
        guard let textView else { return }
        let value = offer.property == PropertySuggestions.people ? "[[\(store.linkText(forPerson: offer.name))]]" : offer.value
        let edit = PropertySuggestions.edit(adding: value, to: offer.property, in: textView.text)
        textView.applyAboveBody(edit.0, with: edit.1)
    }

    /// Never suggests it for this note again.
    func turnDown(_ offer: PropertySuggestions.Offer) {
        store.turnDownSuggestion(offer.id, for: note.id)
        suggestions.offers.removeAll { $0.id == offer.id }
        showPropertyCount()
    }

    /// The properties to show, as on the Mac and in its order: all but its `title:` (that's
    /// the title above them), and a list's own keys (shown as the list, under them) but its picked notes.
    var shownProperties: [Frontmatter.Property] {
        guard let frontmatter else { return [] }
        let isTitled = NoteNames.title(in: frontmatter) != nil
        let isList = ListDefinition(frontmatter: frontmatter) != nil
        return PropertyChips.inOrder(frontmatter.properties, typeKey: store.kinds.property).filter { property in
            !(isTitled && property.key.lowercased() == "title") && !(isList && ListDefinition.isShownAsList(property.key))
        }
    }

    func setProperty(_ key: String, to values: [String], isList: Bool) {
        let edit = frontmatter?.edit(setting: key, to: values, isList: isList)
            ?? Frontmatter.edit(adding: key, values: values, isList: isList)
        textView?.applyAboveBody(edit.0, with: edit.1)
    }

    func renameProperty(_ key: String, to newKey: String) {
        guard let textView, let edit = frontmatter?.edit(renaming: key, to: newKey, in: textView.text) else { return }
        textView.applyAboveBody(edit.0, with: edit.1)
    }

    func removeProperty(_ key: String) {
        guard let edit = frontmatter?.edit(removing: key) else { return }
        textView?.applyAboveBody(edit.0, with: edit.1)
    }

    // MARK: The title

    /// Puts the cursor in the title once it's on screen: opened from a menu, the note's still
    /// arriving when it's loaded, and the cursor ended up in the text instead. Not while its page
    /// is sliding in: the keyboard came in from the side with it, a flat dark grey until the page
    /// stopped, and carried the bar's search field up the screen.
    private func focusTitle(tries: Int = 20) {
        guard let field = titleField else { return }
        if field.window != nil {
            let controller = sequence(first: field as UIResponder, next: \.next).lazy.compactMap { $0 as? UIViewController }.first
            if let sliding = controller?.transitionCoordinator,
               sliding.animate(alongsideTransition: nil, completion: { [weak self] in if !$0.isCancelled { self?.focusTitle(tries: 0) } }) { return }
            if field.becomeFirstResponder() { return }
        }
        guard tries > 0 else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.focusTitle(tries: tries - 1) }
    }

    /// Return in the title: on to the note's text, at its start. A title is one line, however
    /// many it wraps to, so a pasted line break becomes a space.
    func textView(_ textView: UITextView, shouldChangeTextIn range: NSRange, replacementText text: String) -> Bool {
        if text == "\n" {
            commitTitle()
            self.textView?.becomeFirstResponder()
            self.textView?.moveToBodyStart()
            return false
        }
        guard text.rangeOfCharacter(from: .newlines) != nil else { return true }
        let line = text.components(separatedBy: .newlines).joined(separator: " ")
        textView.textStorage.replaceCharacters(in: range, with: line)
        textView.selectedRange = NSRange(location: range.location + (line as NSString).length, length: 0)
        textViewDidChange(textView)
        return false
    }

    /// The title grew or shrank by a line: the note's text moves to suit.
    func textViewDidChange(_ textView: UITextView) {
        titleField?.updatePlaceholder()
        header?.setNeedsLayout()
        self.textView?.setNeedsLayout()
    }

    func textViewDidEndEditing(_ textView: UITextView) { commitTitle() }

    /// Renames the note to the title typed, once its edits are saved. A title left empty
    /// goes back to the note's name (or, for a new note, waits: it's named from its first
    /// line when it's left).
    func commitTitle() {
        guard let field = titleField else { return }
        // Not readable yet (still downloading, or only its copy here): renaming reads the note,
        // which would wait on iCloud. Put back.
        guard !couldntRead else {
            field.text = note.title
            return
        }
        let typed = NoteNames.cleaned(field.text ?? "")
        let untitled = store.isUntitled(note.id)
        guard !typed.isEmpty else {
            if !untitled { field.text = note.title }
            return
        }
        guard typed != note.title || untitled else { return }
        // Saved first: a rename never leaves edits behind.
        guard save(), let textView, let naming = store.naming(typed, of: note, text: textView.text ?? "") else {
            field.text = untitled ? "" : note.title
            return
        }
        do {
            try store.rename(note, as: naming) { renamed in
                note = renamed
                // Its `title:`, set or taken out, goes in the text here and is saved with the rest.
                // Changed only on disk, the editor's next save found the file changed, and put
                // the note's text in a conflict copy.
                let text = textView.text ?? ""
                if naming.text != text {
                    let (range, replacement) = NoteNames.edit(from: text, to: naming.text)
                    textView.applyAboveBody(range, with: replacement)
                    save()
                }
            }
            field.text = note.title
        } catch {
            titleProblem = "Point couldn’t rename this note (\(error.localizedDescription))."
            field.text = untitled ? "" : note.title
        }
    }

    func dismissTitleProblem() { titleProblem = nil }

    func restoreDraft() {
        guard let draft = recoveredDraft, let textView else { return }
        recoveredDraft = nil
        textView.text = draft.text
        changed(draft.text)
        save()
    }

    func discardDraft() {
        recoveredDraft = nil
        store.drafts.remove(for: note.id)
    }

    /// `-SpikeTypeTest YES`: types 200 characters at the end of the note, one at a time, as the
    /// keyboard would, and logs what each cost.
    private func typeTest() {
        guard let textView else { return }
        let sentence = "Typing at a workshop, one word after another. "
        let characters = Array(String(repeating: sentence, count: 200 / sentence.count + 1).prefix(200))
        var times: [Double] = [], parses: [Double] = [], edits: [Double] = []
        textView.selectedRange = NSRange(location: (textView.text as NSString).length, length: 0)
        for (index, character) in characters.enumerated() {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5 + Double(index) * 0.03) { [weak self] in
                guard let self else { return }
                let start = CACurrentMediaTime()
                textView.insertText(String(character))
                // Laid out where the cursor is, as the screen needs it.
                textView.layoutManager.ensureLayout(forCharacterRange: NSRange(location: textView.selectedRange.location, length: 0))
                times.append((CACurrentMediaTime() - start) * 1000)
                parses.append(textView.lastParseMilliseconds)
                edits.append(textView.lastEditMilliseconds)
                guard times.count == characters.count else { return }
                let median = { (values: [Double]) in values.sorted()[values.count / 2] }
                let sorted = times.sorted()
                let summary = String(format: "typing 200 characters: median %.1f ms (parsing %.1f, restyling %.1f), 95th %.1f ms, slowest %.1f ms",
                                     median(times), median(parses), median(edits) - median(parses), sorted[190], sorted[199])
                PhoneVault.log("\(self.note.title): \(summary)")
                self.timings = "\(self.openedTimings)\n\(summary)"
            }
        }
    }
}

/// What's above a note's text: its title, and below that, side by side (or one under the other
/// when they don't fit), a button to its properties, saying how many there are, and one to its
/// related notes saying what they are, if it has any.
final class NoteHeader: UIView {
    let title = TitleView()
    var onProperties: (() -> Void)?
    var onRelated: (() -> Void)?
    var onRemoveBookmark: (() -> Void)?
    private let properties = NoteHeader.button()
    /// A bookmarked note: a filled bookmark, between the properties and what's related.
    private let bookmark = NoteHeader.button()
    private let related = NoteHeader.button()
    /// Read (a `read` date) and bookmarked: while reading, said on a line of their own under the
    /// byline; writing, the bookmark is a button.
    private var isCompleted = false
    private var isBookmarked = false
    private var bylineText: String?
    /// While reading: who wrote it, where, when, and how long it takes to read, in place of
    /// the buttons.
    private let byline = UILabel()
    private(set) var isReading = false
    private static let gap: CGFloat = 8
    /// Between the buttons, side by side.
    private static let between: CGFloat = 8
    /// Between the buttons and the note's text.
    private static let below: CGFloat = 12
    /// A list note's results, under the buttons, and how tall they are.
    var list: UIView? {
        didSet {
            oldValue?.removeFromSuperview()
            if let list { addSubview(list) }
            setNeedsLayout()
        }
    }
    var listHeight: CGFloat = 0 {
        didSet { setNeedsLayout() }
    }
    private static let listGap: CGFloat = 14
    /// The list's room, when there is one.
    private var listRoom: CGFloat { list == nil ? 0 : listHeight + Self.listGap }

    /// Off while the note's Markdown shows, when its properties are text like the rest.
    var showsProperties = true {
        didSet {
            properties.isHidden = !showsProperties
            setNeedsLayout()
        }
    }

    init() {
        super.init(frame: .zero)
        addSubview(title)
        addSubview(properties)
        addSubview(bookmark)
        addSubview(related)
        byline.font = .preferredFont(forTextStyle: .subheadline)
        byline.adjustsFontForContentSizeCategory = true
        byline.textColor = .secondaryLabel
        byline.numberOfLines = 0
        byline.isHidden = true
        // Reading, the byline stands for the properties: tapped, they open.
        byline.isUserInteractionEnabled = true
        byline.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(bylineTapped)))
        byline.accessibilityTraits = .button
        byline.accessibilityHint = "Shows the properties."
        addSubview(byline)
        properties.addAction(UIAction { [weak self] _ in self?.onProperties?() }, for: .touchUpInside)
        related.addAction(UIAction { [weak self] _ in self?.onRelated?() }, for: .touchUpInside)
        // Small, as the capsules' text is: at the text's own size, a symbol fills the capsule.
        bookmark.configuration?.image = UIImage(systemName: "bookmark.fill", withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption2, scale: .small))
        bookmark.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 10, bottom: 5, trailing: 10)
        bookmark.accessibilityLabel = "Bookmarked"
        bookmark.menu = UIMenu(children: [UIAction(title: "Remove bookmark", image: UIImage(systemName: "bookmark.slash")) { [weak self] _ in
            self?.onRemoveBookmark?()
        }])
        bookmark.showsMenuAsPrimaryAction = true
        bookmark.isHidden = true
        showProperties(count: 0)
        showRelated(nil, icon: "link")
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used") }

    @objc private func bylineTapped() { onProperties?() }

    /// A pale grey capsule.
    private static func button() -> UIButton {
        let button = UIButton(type: .system)
        var configuration = UIButton.Configuration.filled()
        configuration.baseBackgroundColor = .secondarySystemFill
        configuration.baseForegroundColor = .secondaryLabel
        configuration.cornerStyle = .capsule
        configuration.contentInsets = NSDirectionalEdgeInsets(top: 5, leading: 12, bottom: 5, trailing: 12)
        configuration.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
            var attributes = $0
            attributes.font = .preferredFont(forTextStyle: .footnote)
            return attributes
        }
        button.configuration = configuration
        button.titleLabel?.adjustsFontForContentSizeCategory = true
        return button
    }

    /// With a sparkle at its end if there are some to suggest, which are in the sheet it opens.
    func showProperties(count: Int, suggested: Int = 0) {
        let title = count == 0 ? "Add properties" : "\(count) \(count == 1 ? "property" : "properties")"
        var configuration = properties.configuration
        configuration?.title = title
        configuration?.image = suggested == 0 ? nil
            : UIImage(systemName: "sparkle", withConfiguration: UIImage.SymbolConfiguration(textStyle: .caption2))
        configuration?.imagePlacement = .trailing
        configuration?.imagePadding = 4
        configuration?.imageColorTransformer = UIConfigurationColorTransformer { _ in .tintColor }
        configuration?.contentInsets.trailing = suggested == 0 ? 12 : 9
        properties.configuration = configuration
        properties.accessibilityLabel = suggested == 0 ? title : "\(title), \(suggested) suggested"
        setNeedsLayout()
    }

    /// What's related, as `RecallFindings.shortReadout` says it: "Last 14 Dec · 2 open",
    /// "23 notes on Org design", or "4 links (articles by this person and mentions)". Nothing
    /// related (nil), and the button goes.
    func showRelated(_ readout: String?, icon: String) {
        var configuration = related.configuration
        configuration?.title = readout
        configuration?.image = UIImage(systemName: icon, withConfiguration: UIImage.SymbolConfiguration(textStyle: .footnote))
        configuration?.imagePadding = 4
        configuration?.titleLineBreakMode = .byWordWrapping // A long one wraps, at the phone's width.
        related.configuration = configuration
        related.accessibilityHint = "Shows the related notes."
        related.isHidden = readout == nil
        setNeedsLayout()
    }

    /// Reading, with this line under the title, or writing (nil), with the buttons.
    func showReading(_ line: String?) {
        isReading = line != nil
        bylineText = line
        byline.isHidden = line == nil
        for button in [properties, bookmark, related] { button.alpha = isReading ? 0 : 1 }
        showByline()
    }

    /// Whether the note's been read (reading, "Completed" under the byline) and is bookmarked.
    func showMarks(completed: Bool, bookmarked: Bool) {
        guard completed != isCompleted || bookmarked != isBookmarked else { return }
        isCompleted = completed
        isBookmarked = bookmarked
        bookmark.isHidden = !bookmarked
        showByline()
    }

    /// The byline, and under it, what's true of the note: completed, bookmarked.
    private func showByline() {
        guard let bylineText else {
            byline.attributedText = nil
            setNeedsLayout()
            return
        }
        let font = UIFont.preferredFont(forTextStyle: .subheadline)
        let text = NSMutableAttributedString(string: bylineText, attributes: [.font: font, .foregroundColor: UIColor.secondaryLabel])
        var marks: [NSAttributedString] = []
        if isCompleted { marks.append(Self.mark("checkmark.circle.fill", tint: .systemGreen, "Completed", font: font)) }
        if isBookmarked { marks.append(Self.mark("bookmark.fill", tint: .secondaryLabel, "Bookmarked", font: font)) }
        if !marks.isEmpty {
            let paragraph = NSMutableParagraphStyle()
            paragraph.paragraphSpacingBefore = 4
            let line = NSMutableAttributedString(string: "\n", attributes: [.font: font])
            for (index, mark) in marks.enumerated() {
                if index > 0 { line.append(NSAttributedString(string: "    ", attributes: [.font: font])) }
                line.append(mark)
            }
            line.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 1, length: line.length - 1))
            text.append(line)
        }
        byline.attributedText = text
        setNeedsLayout()
    }

    /// A symbol, then a word: "✓ Completed".
    private static func mark(_ symbol: String, tint: UIColor, _ word: String, font: UIFont) -> NSAttributedString {
        let image = UIImage(systemName: symbol, withConfiguration: UIImage.SymbolConfiguration(font: font))?
            .withTintColor(tint, renderingMode: .alwaysOriginal)
        let mark = NSMutableAttributedString(attachment: NSTextAttachment(image: image ?? UIImage()))
        mark.append(NSAttributedString(string: "\u{2009}" + word, attributes: [.font: font, .foregroundColor: UIColor.secondaryLabel]))
        return mark
    }

    /// The buttons showing, in order; none while reading.
    private var buttons: [UIButton] { isReading ? [] : [properties, bookmark, related].filter { !$0.isHidden } }

    private static let bylineGap: CGFloat = 6
    private func bylineHeight(width: CGFloat) -> CGFloat {
        isReading ? byline.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)).height + Self.bylineGap : 0
    }

    /// Where each button goes, below the title: along a line, onto the next when it doesn't fit,
    /// each no wider than the header.
    private func buttonFrames(width: CGFloat, top: CGFloat) -> [CGRect] {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y = top
        let sizes = buttons.map { $0.sizeThatFits(CGSize(width: width, height: .greatestFiniteMagnitude)) }
        // All as tall as the tallest: the bookmark's small symbol makes a shorter capsule.
        let height = sizes.map(\.height).max() ?? 0
        for size in sizes {
            // At least as wide as tall: the bookmark alone is a circle, not an upright oval.
            let fitted = min(max(size.width, height), width)
            if x > 0, x + fitted > width {
                x = 0
                y += height + Self.between
            }
            frames.append(CGRect(x: x, y: y, width: fitted, height: height))
            x += fitted + Self.between
        }
        return frames
    }

    override func sizeThatFits(_ size: CGSize) -> CGSize {
        let height = title.sizeThatFits(size).height + bylineHeight(width: size.width)
        let bottom = buttonFrames(width: size.width, top: height + Self.gap).map(\.maxY).max()
        return CGSize(width: size.width, height: (bottom.map { $0 + Self.below } ?? height + Self.below) + listRoom)
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let titleHeight = title.sizeThatFits(bounds.size).height
        title.frame = CGRect(x: 0, y: 0, width: bounds.width, height: titleHeight)
        let height = titleHeight + bylineHeight(width: bounds.width)
        if isReading {
            byline.frame = CGRect(x: 0, y: titleHeight + Self.bylineGap, width: bounds.width, height: height - titleHeight - Self.bylineGap)
        }
        for (button, frame) in zip(buttons, buttonFrames(width: bounds.width, top: height + Self.gap)) {
            button.frame = frame
        }
        if let list {
            let top = (buttons.map { $0.frame.maxY }.max() ?? height) + Self.listGap
            list.frame = CGRect(x: 0, y: top, width: bounds.width, height: listHeight)
        }
    }
}

/// A note's title: as many lines as it needs, scrolling with the note rather than by itself.
final class TitleView: UITextView {
    override var text: String! {
        didSet {
            updatePlaceholder()
            superview?.setNeedsLayout()
            superview?.superview?.setNeedsLayout()
        }
    }
    private let placeholder = UILabel()

    private static let writingFont = UIFontMetrics(forTextStyle: .title2).scaledFont(for: .systemFont(ofSize: 28, weight: .bold))

    /// Reading: the title can't be changed, and is set as the text is.
    func setReading(_ reading: Bool, serif: Bool) {
        isEditable = !reading
        let base = UIFont.systemFont(ofSize: 28, weight: .bold)
        let design = reading && serif ? base.fontDescriptor.withDesign(.serif).map { UIFont(descriptor: $0, size: 28) } ?? base : base
        font = UIFontMetrics(forTextStyle: .title2).scaledFont(for: design)
        placeholder.font = font
        superview?.setNeedsLayout()
    }

    init() {
        super.init(frame: .zero, textContainer: nil)
        font = Self.writingFont
        adjustsFontForContentSizeCategory = true
        accessibilityLabel = "Title"
        backgroundColor = .clear
        isScrollEnabled = false
        textContainerInset = .zero
        textContainer.lineFragmentPadding = 0
        returnKeyType = .next
        autocapitalizationType = .sentences
        placeholder.text = "Title"
        placeholder.font = font
        placeholder.adjustsFontForContentSizeCategory = true
        placeholder.textColor = .placeholderText
        addSubview(placeholder)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("Not used") }

    func updatePlaceholder() { placeholder.isHidden = !text.isEmpty }

    override func layoutSubviews() {
        super.layoutSubviews()
        placeholder.frame = bounds
    }
}

/// The shared editor, for a note's session.
struct EditorView: UIViewRepresentable {
    let session: NoteSession

    func makeUIView(context: Context) -> PhoneTextView {
        let textView = PhoneTextView()
        textView.accessibilityLabel = "Note"
        textView.listHighlights = session.store.listHighlights
        session.textView = textView
        // The title, at the top, scrolling with the text.
        let header = NoteHeader()
        let title = header.title
        title.delegate = session
        session.titleField = title
        session.header = header
        header.onProperties = { [weak session] in session?.showsProperties = true }
        header.onRelated = { [weak session] in session?.showsRelated = true }
        header.onRemoveBookmark = { [weak session] in
            guard let session else { return }
            session.store.toggleBookmark(session.note.id)
        }
        textView.header = header
        let bar = FormatBar(textView: textView)
        textView.inputAccessoryView = bar
        // The title has the bar too, for hiding the keyboard; its tools are hidden there.
        title.inputAccessoryView = bar
        bar.onHideKeyboard = { [weak session] in session?.hideKeyboard() }
        session.formatBar = bar
        bar.linkText = { [weak session] in session?.store.linkText(forTitle: $0) ?? $0 }
        bar.personLinkText = { [weak session] in session?.store.linkText(forPerson: $0) ?? $0 }
        textView.onCompletionChange = { [weak bar, weak session] completion in
            bar?.show(completion, choices: completion.flatMap { session?.choices(for: $0) } ?? [])
        }
        // A list just made by typing opens its filters, as Insert List does on the Mac.
        textView.onListBlockInserted = { [weak session] index in
            DispatchQueue.main.async { session?.editList(block: index) }
        }
        // Typing `/` offers what can be put in there, in the bar.
        textView.slashCommands = SlashCommand.all
        textView.onSlashMenuChange = { [weak bar] in bar?.showSlash($0, highlighted: $1) }
        textView.performSlashCommand = { [weak session] in session?.performSlash($0) ?? false }
        textView.onTextChange = { [weak session] in session?.changed($0) }
        textView.onOpenLink = { [weak session] in session?.open($0) }
        textView.editMenuActions = { [weak session] in session?.readerMenu(for: $0) ?? [] }
        textView.onPlainTap = { [weak session] in session?.readerTapped() }
        // Images and lists embedded in the note, drawn over it, as on the Mac; lists written in
        // the note, as `list` blocks, in place of their lines.
        textView.makeBlockEmbedView = { [weak session] embed in
            switch embed {
            case .note(let target): session?.makeEmbedView(target) ?? UIView()
            case .list(let body, let index): session?.makeListBlockView(body, index: index) ?? UIView()
            }
        }
        textView.updateBlockEmbedView = { [weak session] view, embed in
            guard case .list(let body, let index) = embed else { return }
            session?.updateListBlockView(view, body: body, index: index)
        }
        textView.blockEmbedHeight = { [weak session, weak textView] embed in
            guard let width = textView?.blockEmbedWidth else { return nil }
            return switch embed {
            case .note(let target): session?.listEmbedHeight(target, width: width)
            case .list(let body, let index): session?.listBlockHeight(body, index: index, width: width)
            }
        }
        textView.imageURL = { [weak session] in session?.imageURL($0) }
        textView.onOpenImage = { [weak session] in session?.showImage($0) }
        DispatchQueue.main.async { session.open() }
        return textView
    }

    func updateUIView(_ textView: PhoneTextView, context: Context) {}
}
