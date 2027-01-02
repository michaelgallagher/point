import AppKit
import ClipKit
import EditorKit
import SwiftUI
import VaultKit

/// Reader mode on the Mac (see plan/reader-mode.md): clips open for reading, set in the
/// reader's type, with your notes in a panel beside them. Which notes are being read, the
/// reader's settings and where each note was read to are kept here, for every window.
@MainActor
final class Reader: ObservableObject {
    static let shared = Reader()

    /// How notes are set for reading, from the Aa menu: the same for every note.
    struct Settings: Codable, Equatable {
        /// The body's size in points, at the standard text size (View › Bigger and Smaller
        /// still scale it).
        var size: Double = 18
        var isSerif = true
        /// The space a line takes, as a multiple of the type's size.
        var lineHeight: Double = 1.5
        /// The widest the text gets, in points.
        var width: Double = 620

        static let sizes: [Double] = [14, 15, 16, 17, 18, 20, 22, 24, 26]
        static let lineHeights: [Double] = [1.3, 1.4, 1.5, 1.6, 1.7, 1.8]
        static let widths: [(name: String, width: Double)] = [("Narrow", 540), ("Medium", 620), ("Wide", 720), ("Widest", 840)]

        /// The type for reading: `base` (Settings' typography) at the reader's size and line
        /// spacing, headings a little smaller against the text than when writing.
        func typography(from base: Typography) -> Typography {
            var typography = base
            typography.bodySize = size
            typography.lineHeight = lineHeight
            if typography.headings.count > 1 {
                typography.headings[0].size = 1.35
                typography.headings[1].size = 1.18
            }
            return typography
        }
    }

    @Published var settings: Settings {
        didSet { save(settings, as: Self.settingsKey) }
    }

    /// Whether your notes show beside the note being read, as last chosen.
    @Published var showsNotes: Bool {
        didSet { UserDefaults.standard.set(showsNotes, forKey: Self.notesKey) }
    }

    /// Notes that can be read (clips), learned as each is opened.
    @Published private(set) var readable: Set<Note.ID> = []
    /// Of those, the ones that open for reading: of a format chosen in Settings (Article, at
    /// first: see `ReaderFormats`). The rest open for editing, with Read in the top bar.
    @Published private(set) var opensReading: Set<Note.ID> = []
    /// Readable notes switched from how they open (to editing, or to reading), until switched
    /// back (or the app quits).
    @Published private(set) var switched: Set<Note.ID> = []
    /// Each clip opened, by its format, lowercased ("" for none): for choosing again which
    /// open for reading when the formats chosen change.
    private var clipFormats: [Note.ID: String] = [:]

    private static let settingsKey = "readerSettings"
    private static let notesKey = "readerShowsNotes"

    private init() {
        settings = UserDefaults.standard.data(forKey: Self.settingsKey).flatMap { try? JSONDecoder().decode(Settings.self, from: $0) } ?? Settings()
        showsNotes = UserDefaults.standard.bool(forKey: Self.notesKey)
        // The formats chosen in Settings: clips already opened open for reading or not by them.
        NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Reader.shared.formatsMayHaveChanged() }
        }
    }

    private func formatsMayHaveChanged() {
        let chosen = ReaderFormats.chosen
        let opens = Set(clipFormats.filter { chosen.contains($0.value) }.keys)
        if opens != opensReading { opensReading = opens }
    }

    private func save(_ value: some Encodable, as key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key)
    }

    /// Minutes to read each readable note, for its byline.
    private var minutes: [Note.ID: Int] = [:]

    func minutes(of id: Note.ID) -> Int { minutes[id] ?? 1 }

    /// A note's text read: whether it can be read (a clip, not new), and whether it opens for
    /// reading (of a format chosen).
    func noteLoaded(_ id: Note.ID, text: String, kinds: NoteKinds) {
        if !loaded.contains(id) { loaded.insert(id) }
        let format = text.isEmpty ? nil : Reading.clipFormat(text, kinds: kinds)
        clipFormats[id] = format
        if format != nil { minutes[id] = Reading.minutes(toRead: text) }
        if (format != nil) != readable.contains(id) {
            if format != nil { readable.insert(id) } else { readable.remove(id) }
        }
        let opens = format.map(ReaderFormats.chosen.contains) ?? false
        if opens != opensReading.contains(id) {
            if opens { opensReading.insert(id) } else { opensReading.remove(id) }
        }
    }

    /// A note renamed while it's open is read, or edited, as it was.
    func renamed(from old: Note.ID, to new: Note.ID) {
        guard old != new else { return }
        for notes in [\Reader.readable, \.opensReading, \.switched, \.loaded, \.atEnd] where self[keyPath: notes].contains(old) {
            self[keyPath: notes].remove(old)
            self[keyPath: notes].insert(new)
        }
        clipFormats[new] = clipFormats.removeValue(forKey: old)
        minutes[new] = minutes.removeValue(forKey: old)
    }

    /// Notes whose text has been read, so whether they open for reading is known. Until then
    /// a side keeps its notes panel as it was (open, moving from clip to clip).
    @Published private(set) var loaded: Set<Note.ID> = []

    func canRead(_ id: Note.ID?) -> Bool { id.map(readable.contains) ?? false }

    /// Whether the note shows for reading, in a side that shows the Markdown or doesn't.
    func isReading(_ id: Note.ID?, showsMarkdown: Bool) -> Bool {
        guard let id, readable.contains(id), !showsMarkdown else { return false }
        return opensReading.contains(id) != switched.contains(id)
    }

    /// Notes being read whose end is in sight: Mark read shows there.
    @Published private(set) var atEnd: Set<Note.ID> = []

    func setAtEnd(_ id: Note.ID, _ isAtEnd: Bool) {
        guard isAtEnd != atEnd.contains(id) else { return }
        if isAtEnd { atEnd.insert(id) } else { atEnd.remove(id) }
    }

    /// Edit, or Read: the note switched from how it opens, or back.
    func toggleEditing(_ id: Note.ID) {
        if switched.contains(id) { switched.remove(id) } else { switched.insert(id) }
    }

    // MARK: Where each note was read to

    private var places: ReadingPlaces?
    private var placesVault: URL?

    /// The places for the vault open, kept in the app's own storage, never in the vault.
    func places(for vault: URL?) -> ReadingPlaces? {
        guard let vault else { return nil }
        if placesVault != vault {
            let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("Point/Reading", isDirectory: true)
            places = ReadingPlaces(file: folder.appendingPathComponent("\(VaultStore.vaultKey(vault)).json"))
            placesVault = vault
        }
        return places
    }
}

extension VaultModel {
    private var activeNoteID: Note.ID? { panes.indices.contains(activePane) ? panes[activePane].tab.noteID : nil }
    private var activeShowsMarkdown: Bool { panes.indices.contains(activePane) && panes[activePane].showsMarkdown }

    /// View › Reader Mode: for a clip, in the side being worked on.
    var activeNoteCanBeRead: Bool { Reader.shared.canRead(activeNoteID) && !activeShowsMarkdown }
    var isReadingActiveNote: Bool { Reader.shared.isReading(activeNoteID, showsMarkdown: activeShowsMarkdown) }

    func toggleReaderMode() {
        guard activeNoteCanBeRead, let id = activeNoteID else { return }
        Reader.shared.toggleEditing(id)
    }

    /// The folder new clips go in.
    var clippingsFolder: String { Clipping.kind(in: store.kinds)?.folder ?? Clipping.defaultFolder }

    /// Whether a clip is waiting in the clippings folder, to be filed once read (not where new
    /// clips go straight to Sources).
    func isWaiting(_ id: Note.ID) -> Bool { Clipping.isWaiting(in: FolderTree.folder(of: id), clippings: clippingsFolder) }

    /// What marking a clip read is called: "Mark read", or from the clippings folder, "Mark
    /// read and move to Sources". Nil if it can't be marked, or it's read and filed.
    func markReadLabel(_ id: Note.ID) -> String? {
        guard canMarkRead(id) else { return nil }
        let unread = isUnread(id)
        if isWaiting(id) { return unread ? "Mark read and move to \(Clipping.readFolder)" : "Move to \(Clipping.readFolder)" }
        return unread ? "Mark read" : nil
    }

    /// Marks a clip read (its kind's `read` set to today), and files it in Sources if it's
    /// waiting in the clippings folder, as the iPhone does at the end of a clip.
    func markReadAndFile(_ id: Note.ID) {
        if isUnread(id) { store.setRead(id, true) }
        guard isWaiting(id), let root = store.root else { return }
        try? FileManager.default.createDirectory(at: root.appendingPathComponent(Clipping.readFolder), withIntermediateDirectories: true)
        move(noteID: id, toFolder: Clipping.readFolder)
    }
}

/// The reader's buttons at the end of a side's top bar, for a clip: Read, or while reading,
/// your notes, Aa and Edit.
struct ReaderBarButtons: View {
    @EnvironmentObject private var model: VaultModel
    @ObservedObject private var reader = Reader.shared
    /// For whether the clip's been read.
    @ObservedObject var store: VaultStore
    let noteID: Note.ID
    let paneID: VaultModel.NotePane.ID

    var body: some View {
        if reader.canRead(noteID), !model.showsMarkdown(inPane: paneID) {
            if reader.isReading(noteID, showsMarkdown: false) {
                BarButton("Notes", systemImage: reader.showsNotes ? "note.text" : "note.text", help: reader.showsNotes ? "Hide your notes" : "Show your notes") {
                    withAnimation(.easeInOut(duration: 0.2)) { reader.showsNotes.toggle() }
                }
                if model.canMarkRead(noteID) {
                    let unread = model.isUnread(noteID)
                    BarButton(unread ? "Mark read" : "Mark unread", systemImage: unread ? "checkmark.circle" : "checkmark.circle.fill",
                              help: unread ? (model.markReadLabel(noteID) ?? "Mark read") : "Mark unread") {
                        if unread { model.markReadAndFile(noteID) } else { model.toggleRead(noteID) }
                    }
                }
                BarMenu("Text", systemImage: "textformat.size", help: "Text size, face, spacing and width", menu: textMenu)
                BarButton("Edit", systemImage: "pencil", help: "Edit (⇧⌘R)") { reader.toggleEditing(noteID) }
            } else {
                BarButton("Read", systemImage: "book", help: "Read (⇧⌘R)") { reader.toggleEditing(noteID) }
            }
        }
    }

    private func textMenu() -> NSMenu {
        let menu = NSMenu()
        let settings = reader.settings
        func item(_ title: String, on: Bool, _ change: @escaping (inout Reader.Settings) -> Void) -> NSMenuItem {
            let item = BlockMenuItem(title) { change(&Reader.shared.settings) }
            item.state = on ? .on : .off
            return item
        }
        menu.addItem(item("Serif", on: settings.isSerif) { $0.isSerif = true })
        menu.addItem(item("Sans Serif", on: !settings.isSerif) { $0.isSerif = false })
        menu.addItem(.separator())
        let size = NSMenuItem(title: "Size", action: nil, keyEquivalent: "")
        size.submenu = NSMenu()
        for points in Reader.Settings.sizes {
            size.submenu?.addItem(item("\(Int(points)) pt", on: settings.size == points) { $0.size = points })
        }
        menu.addItem(size)
        let spacing = NSMenuItem(title: "Line Spacing", action: nil, keyEquivalent: "")
        spacing.submenu = NSMenu()
        for height in Reader.Settings.lineHeights {
            spacing.submenu?.addItem(item(String(format: "%.1f", height), on: abs(settings.lineHeight - height) < 0.01) { $0.lineHeight = height })
        }
        menu.addItem(spacing)
        let width = NSMenuItem(title: "Width", action: nil, keyEquivalent: "")
        width.submenu = NSMenu()
        for choice in Reader.Settings.widths {
            width.submenu?.addItem(item(choice.name, on: settings.width == choice.width) { $0.width = choice.width })
        }
        menu.addItem(width)
        menu.addItem(.separator())
        menu.addItem(item("Reset", on: false) { $0 = Reader.Settings() })
        return menu
    }
}

/// Your notes on a clip, beside it while reading: only what's between the properties and the
/// marker, in an editor of its own. Each change is spliced into the note (`ReaderNotes`), so
/// it saves, and undoes, with the note.
///
/// A panel at the right of a side of the window (see `SidePanel`),
/// which it makes narrower, top bar and all (see `PaneView`), running up to the window's top.
/// Its name level with the top bar, its close button where the bar's menu would be; the notes scroll up beneath it
/// and blur, as the note does under its bar. Its left edge drags to make it wider or narrower.
struct ReaderNotesSidePanel: View {
    /// The note's session, once it's loaded.
    let session: EditorSession?
    /// The width of the side it's on: it never takes the note below `SidePanel.noteRoom`.
    let roomBeside: CGFloat
    @EnvironmentObject private var model: VaultModel
    @AppStorage("readerNotesWidth") private var storedWidth = 320.0
    @State private var dragWidth: CGFloat?
    @State private var dragStart: CGFloat?

    private var widest: CGFloat {
        roomBeside > 0 ? max(200, min(SidePanel.widths.upperBound, roomBeside - SidePanel.noteRoom)) : SidePanel.widths.upperBound
    }

    var body: some View {
        let width = min(dragWidth ?? CGFloat(storedWidth), widest)
        // The header over the notes, not above them: from macOS 26 a scroll view reaches up under
        // the title bar's strip whatever's above it, and took the close button's clicks.
        ZStack(alignment: .top) {
            if let session {
                ReaderNotesEditor(session: session, topInset: model.topBarHeight)
                    .id(ObjectIdentifier(session))
            }
            HStack(spacing: TopBar.buttonSpacing) {
                Text("Notes")
                    .font(.headline)
                    .lineLimit(1)
                Spacer(minLength: 0)
                BarButton("Close", systemImage: "xmark", help: "Hide your notes") {
                    withAnimation(SidePanel.animation) { Reader.shared.showsNotes = false }
                }
            }
            .padding(.leading, 16)
            .padding(.trailing, TopBar.edgeInset)
            .frame(height: model.topBarHeight)
            .background(WindowDragArea())
            .background { if #unavailable(macOS 26) { Rectangle().fill(.bar) } }
        }
        .frame(width: width)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color(nsColor: .textBackgroundColor))
        .overlay(alignment: .leading) { edge(width: width) }
    }

    /// The hairline at its left, which drags.
    private func edge(width: CGFloat) -> some View {
        Divider()
            .frame(maxHeight: .infinity)
            .overlay {
                Color.clear
                    .frame(width: 8)
                    .contentShape(Rectangle())
                    .onHover { inside in if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() } }
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { drag in
                            let start = dragStart ?? width
                            dragStart = start
                            dragWidth = min(max(start - drag.translation.width, SidePanel.widths.lowerBound), min(SidePanel.widths.upperBound, widest))
                        }
                        .onEnded { _ in
                            if let dragWidth { storedWidth = Double(dragWidth) }
                            dragWidth = nil
                            dragStart = nil
                        })
            }
    }
}

/// The note being read in a side, handed up to it (`PaneView`) for the notes panel beside it.
struct ReaderNotesSession: Equatable {
    let session: EditorSession
    static func == (a: Self, b: Self) -> Bool { a.session === b.session }
}

struct ReaderNotesSessionKey: PreferenceKey {
    static var defaultValue: ReaderNotesSession? { nil }
    static func reduce(value: inout ReaderNotesSession?, nextValue: () -> ReaderNotesSession?) { value = value ?? nextValue() }
}

/// The notes panel's editor.
private struct ReaderNotesEditor: NSViewRepresentable {
    let session: EditorSession
    /// The header's height: the notes scroll up beneath it, and blur there.
    let topInset: CGFloat

    func makeNSView(context: Context) -> NSScrollView {
        let (scrollView, textView) = MarkdownTextView.makeScrollable()
        // Up to the window's top, under the header: inset for it, not the window's own.
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets(top: topInset, left: 0, bottom: 0, right: 0)
        textView.drawsBackground = false
        textView.typography = Reader.shared.settings.typography(from: Typography()).withBodySize(14)
        textView.maxTextWidth = 2000
        // Lined up with the panel's title, 16 points in (with the line's own padding).
        textView.minimumSideInset = 16 - (textView.textContainer?.lineFragmentPadding ?? 0)
        context.coordinator.attach(textView, to: session)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        if scrollView.contentInsets.top != topInset {
            scrollView.contentInsets = NSEdgeInsets(top: topInset, left: 0, bottom: 0, right: 0)
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    @MainActor
    final class Coordinator: NSObject {
        private weak var textView: MarkdownTextView?
        private weak var session: EditorSession?
        private var isSplicing = false

        func attach(_ textView: MarkdownTextView, to session: EditorSession) {
            self.textView = textView
            self.session = session
            textView.load(session.readerText.map(ReaderNotes.notes(in:)) ?? "")
            textView.onTextChange = { [weak self] _ in self?.splice() }
            NotificationCenter.default.addObserver(self, selector: #selector(noteChanged), name: NSText.didChangeNotification, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(focus), name: .pointReaderNotesFocus, object: nil)
        }

        /// Typing here: the note with these notes in place of its own.
        private func splice() {
            guard let textView, let main = session?.readerTextView else { return }
            isSplicing = true
            defer { isSplicing = false }
            main.readerSetText(ReaderNotes.settingNotes(textView.string, in: main.string))
        }

        /// The note changed some other way (Add to Notes, an undo, the file changed on disk):
        /// the notes shown again, unless they're being typed in.
        @objc private func noteChanged(_ notification: Notification) {
            guard !isSplicing, let textView, let main = session?.readerTextView, notification.object as? MarkdownTextView === main else { return }
            let notes = ReaderNotes.notes(in: main.string)
            guard notes != textView.string.trimmingCharacters(in: .newlines) else { return }
            textView.load(notes)
        }

        /// Add to Notes: the keyboard here, at the end, under the quote.
        @objc private func focus(_ notification: Notification) {
            guard let textView, let main = session?.readerTextView, notification.object as? MarkdownTextView === main else { return }
            let notes = ReaderNotes.notes(in: main.string)
            if notes != textView.string.trimmingCharacters(in: .newlines) || !textView.string.hasSuffix("\n\n") {
                textView.load(notes + "\n\n")
            }
            textView.window?.makeFirstResponder(textView)
            let end = (textView.string as NSString).length
            textView.setSelectedRange(NSRange(location: end, length: 0))
            textView.scrollRangeToVisible(NSRange(location: end, length: 0))
        }
    }
}

extension Notification.Name {
    /// Add to Notes in a note being read (the object): its notes panel takes the keyboard.
    static let pointReaderNotesFocus = Notification.Name("pointReaderNotesFocus")
}

private extension Typography {
    func withBodySize(_ size: Double) -> Typography {
        var typography = self
        typography.bodySize = size
        typography.lineHeight = 1.4
        return typography
    }
}

/// Mark read, at the end of a clip being read.
struct MarkReadButton: View {
    let label: String
    let action: () -> Void

    var body: some View {
        let button = Button(action: action) { Label(label, systemImage: "checkmark.circle") }
            .controlSize(.large)
            .tint(.green)
        if #available(macOS 26, *) {
            button.buttonStyle(.glassProminent)
        } else {
            button.buttonStyle(.borderedProminent)
        }
    }
}

extension VaultStore {
    /// The formats the vault's clips use, most used first, for Settings.
    func clipFormats() async -> [String] {
        guard let index, let values = try? await index.propertyValues(named: [kinds.property, ReaderFormats.property]) else { return [] }
        return ReaderFormats.used(in: values, kinds: kinds)
    }
}

/// Settings › Reader: which formats of clip open in reader mode (Article, at first). The others
/// open for editing, with Read in the top bar.
struct ReaderFormatsSettings: View {
    @EnvironmentObject private var store: VaultStore
    @AppStorage(ReaderFormats.key) private var stored = ReaderFormats.defaultValue
    @State private var choices = ReaderFormats.offered

    var body: some View {
        Section {
            ForEach(choices, id: \.self) { format in
                Toggle(format, isOn: Binding(get: { ReaderFormats.parse(stored).contains(format.lowercased()) },
                                             set: { stored = ReaderFormats.setting(format, on: $0, in: stored) }))
            }
        } header: {
            Text("Open in reader mode")
        } footer: {
            Text("Clips of these formats open for reading. Others open for editing, with Read in the top bar.")
        }
        .task { choices = ReaderFormats.choices(inVault: await store.clipFormats()) }
    }
}
