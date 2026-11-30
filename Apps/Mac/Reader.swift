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

    /// Notes that open for reading (clips), learned as each is opened.
    @Published private(set) var readable: Set<Note.ID> = []
    /// Readable notes switched to editing, until switched back (or the app quits).
    @Published private(set) var editing: Set<Note.ID> = []

    private static let settingsKey = "readerSettings"
    private static let notesKey = "readerShowsNotes"

    private init() {
        settings = UserDefaults.standard.data(forKey: Self.settingsKey).flatMap { try? JSONDecoder().decode(Settings.self, from: $0) } ?? Settings()
        showsNotes = UserDefaults.standard.bool(forKey: Self.notesKey)
    }

    private func save(_ value: some Encodable, as key: String) {
        UserDefaults.standard.set(try? JSONEncoder().encode(value), forKey: key)
    }

    /// Minutes to read each readable note, for its byline.
    private var minutes: [Note.ID: Int] = [:]

    func minutes(of id: Note.ID) -> Int { minutes[id] ?? 1 }

    /// A note's text read: whether it opens for reading (a clip, not new).
    func noteLoaded(_ id: Note.ID, text: String, kinds: NoteKinds) {
        let opens = !text.isEmpty && Reading.opensForReading(text, kinds: kinds)
        if opens { minutes[id] = Reading.minutes(toRead: text) }
        if opens != readable.contains(id) {
            if opens { readable.insert(id) } else { readable.remove(id) }
        }
    }

    func canRead(_ id: Note.ID?) -> Bool { id.map(readable.contains) ?? false }

    /// Whether the note shows for reading, in a side that shows the Markdown or doesn't.
    func isReading(_ id: Note.ID?, showsMarkdown: Bool) -> Bool {
        guard let id, readable.contains(id), !showsMarkdown else { return false }
        return !editing.contains(id)
    }

    /// Edit, or Done: back to reading.
    func toggleEditing(_ id: Note.ID) {
        if editing.contains(id) { editing.remove(id) } else { editing.insert(id) }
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
}

/// The reader's buttons at the end of a side's top bar, for a clip: Read, or while reading,
/// your notes, Aa and Edit.
struct ReaderBarButtons: View {
    @EnvironmentObject private var model: VaultModel
    @ObservedObject private var reader = Reader.shared
    let noteID: Note.ID
    let paneID: VaultModel.NotePane.ID

    var body: some View {
        if reader.canRead(noteID), !model.showsMarkdown(inPane: paneID) {
            if reader.isReading(noteID, showsMarkdown: false) {
                BarButton("Notes", systemImage: reader.showsNotes ? "note.text" : "note.text", help: reader.showsNotes ? "Hide your notes" : "Show your notes") {
                    withAnimation(.easeInOut(duration: 0.2)) { reader.showsNotes.toggle() }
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
struct ReaderNotesPanel: View {
    let session: EditorSession
    let topBarCover: CGFloat
    @AppStorage("readerNotesWidth") private var width = 320.0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Your notes")
                .font(.headline)
                .padding(.horizontal, 18)
                .padding(.top, topBarCover + 14)
                .padding(.bottom, 6)
            ReaderNotesEditor(session: session)
        }
        .frame(width: width)
        .background(.background.secondary)
        .overlay(alignment: .leading) {
            Rectangle().fill(.separator).frame(width: 1)
        }
    }
}

/// The notes panel's editor.
private struct ReaderNotesEditor: NSViewRepresentable {
    let session: EditorSession

    func makeNSView(context: Context) -> NSScrollView {
        let (scrollView, textView) = MarkdownTextView.makeScrollable()
        // Below the panel's own heading, not inset again for the title bar.
        scrollView.automaticallyAdjustsContentInsets = false
        scrollView.contentInsets = NSEdgeInsets()
        textView.typography = Reader.shared.settings.typography(from: Typography()).withBodySize(14)
        textView.maxTextWidth = 2000
        context.coordinator.attach(textView, to: session)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {}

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
