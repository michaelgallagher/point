import AppKit
import ClipKit
import EditorKit
import IndexKit
import SwiftUI
import VaultKit

/// Shows and edits one note. The session behind it does the loading and saving.
struct NoteEditor: View {
    @EnvironmentObject private var model: VaultModel
    @Environment(\.topBarCover) private var topBarCover
    @Environment(\.isBelowOtherSide) private var isBelowOtherSide
    @StateObject private var session: EditorSession
    @ObservedObject private var connections: Connections
    @ObservedObject private var reader = Reader.shared
    /// For whether a clip's been read (Mark read, at its end).
    @ObservedObject private var store: VaultStore
    /// View › Show Word Count, kept by the store.
    @AppStorage("showsWordCount") private var showsWordCount = false
    /// The pane it's in, where links clicked in it open.
    let paneID: VaultModel.NotePane.ID
    /// The tab it's in, which keeps where it was in the note (see `VaultModel.notePlaces`).
    let tabID: VaultModel.NoteTab.ID?
    /// Whether to offer templates while the note is empty (a note just made).
    var offersTemplates = false
    init(note: Note, model: VaultModel, paneID: VaultModel.NotePane.ID, tabID: VaultModel.NoteTab.ID? = nil, offersTemplates: Bool = false) {
        self.paneID = paneID
        self.tabID = tabID
        self.offersTemplates = offersTemplates
        _session = StateObject(wrappedValue: EditorSession(note: note, drafts: model.store.drafts, folds: model.store.foldMemory,
                                                             versions: model.store.versions, history: model.store.undoHistories.history(for: note.id, in: paneID, of: model),
                                                             starter: model.store.unwrittenText(note.id), onWritten: { [weak store = model.store] in store?.wrote($0) }))
        connections = model.connections(for: note)
        store = model.store
    }

    var body: some View {
        page
            .overlay {
                WordCountLabel(tally: session.wordTally, alignment: .bottomTrailing)
            }
            // At the end of a clip not yet read (or waiting in the clippings folder): marking it
            // read, where reading ends.
            .overlay(alignment: .bottom) {
                if isReading, reader.atEnd.contains(session.note.id), let label = model.markReadLabel(session.note.id) {
                    MarkReadButton(label: label) { model.markReadAndFile(session.note.id) }
                        .padding(.bottom, 24)
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                }
            }
            .animation(.smooth(duration: 0.3), value: isReading && reader.atEnd.contains(session.note.id) && model.markReadLabel(session.note.id) != nil)
            .onAppear { session.countsWords = showsWordCount }
            .onChange(of: showsWordCount) { _, shows in session.countsWords = shows }
            .onReceive(session.$frontmatter) { connections.take($0, name: session.note.datedTitle) }
            .onChange(of: session.note.datedTitle) { _, name in connections.take(session.frontmatter, name: name) }
        .task {
            await session.load()
            if let text = session.readerText { reader.noteLoaded(session.note.id, text: text, kinds: model.store.kinds) }
            connections.refresh()
        }
        .onDisappear {
            // Closed with edits that couldn't be saved: they're kept, and offered next time.
            if !session.save(leaving: true) { model.store.reportUnsaved(session.note) }
        }
    }

    /// Whether the note shows for reading (a clip, not switched to editing).
    private var isReading: Bool {
        reader.isReading(session.note.id, showsMarkdown: model.showsMarkdown(inPane: paneID))
    }

    /// The note, and while it's read, itself handed up to the side for the notes panel
    /// beside it (`PaneView`).
    private var page: some View {
        text
            .preference(key: ReaderNotesSessionKey.self, value: isReading && session.isLoaded ? ReaderNotesSession(session: session) : nil)
    }

    private var text: some View {
        VStack(spacing: 0) {
            // Below the see-through top bars; only the text scrolls beneath them.
            Color.clear.frame(height: session.conflict != nil || session.message != nil
                              || session.saveProblem != nil || session.recoveredDraft != nil ? topBarCover : 0)
            if session.conflict != nil {
                ConflictBanner(session: session)
            }
            SaveBanner(session: session)
            if let message = session.message {
                Text(message)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if session.isLoaded {
                // The header (path, title, properties) is inside the editor, so it scrolls
                // away with the text instead of taking up room above it.
                EditorView(session: session, model: model, paneID: paneID, tabID: tabID, offersTemplates: offersTemplates,
                           showsMarkdown: model.showsMarkdown(inPane: paneID), showsInvisibles: model.store.showsInvisibles, textScale: model.textScale, typography: model.store.noteTypography,
                           textColumnWidth: model.store.textColumnWidth, isReading: isReading, readerSettings: reader.settings,
                           hidesNotes: isReading && reader.showsNotes,
                           barBelowTitleBar: isBelowOtherSide ? topBarCover : max(topBarCover - model.topBarHeight, 0),
                           bottomSpace: LinksPlacement.roomBelowText + (isReading && model.markReadLabel(session.note.id) != nil ? 72 : 0),
                           notesGeneration: store.notesGeneration)
            } else {
                Color.clear
            }
        }
    }
}

/// Above the text, scrolling with it: the note's title (its file name: most notes don't
/// start with a heading), above it the folders it's in, then its properties, and for a new
/// note, templates. A hairline always separates it from the text.
private struct NoteHeader: View {
    @ObservedObject var session: EditorSession
    @ObservedObject var model: VaultModel
    @ObservedObject private var reader = Reader.shared
    let paneID: VaultModel.NotePane.ID
    let offersTemplates: Bool
    /// Counts up as Tab leaves the title, for the chips to take the keyboard.
    @State private var chipEntries = 0
    private var showsChips: Bool {
        isBare || showsCardAlone || shownFrontmatter != nil && !model.showsMarkdown(inPane: paneID)
    }

    /// A property's being added to a note that shows none (an empty note, or a list with only its own).
    private var showsCardAlone: Bool {
        session.unfoldsProperties && shownFrontmatter == nil && !isBare && !model.showsMarkdown(inPane: paneID)
    }

    /// Whether the note's properties are the card, or folded into a line. Nil when it shows none.
    private var isUnfolded: Bool? {
        guard let shown = shownFrontmatter, !model.showsMarkdown(inPane: paneID) else { return nil }
        return session.unfoldsProperties || model.store.opensProperties(of: shown)
    }

    /// The arrow beside the title. A note unfolded only for now folds; else it's for its type.
    private func toggleProperties() {
        guard let isUnfolded else { return }
        let isOpen = model.store.opensProperties(of: shownFrontmatter)
        session.askedProperty = nil
        session.foldingProperties {
            session.unfoldsProperties = false
            if isUnfolded == isOpen { model.store.setOpensProperties(!isOpen, of: shownFrontmatter) }
        }
    }

    /// Adds a property from a command: in the card, which reading and Markdown don't have.
    private func addProperty() {
        if isReading { reader.toggleEditing(session.note.id) }
        if model.showsMarkdown(inPane: paneID) { model.toggleMarkdown(inPane: paneID) }
        session.addProperty()
    }

    /// Has no properties to show, so it's offered some. (Not an empty note, which is offered
    /// templates, nor a list, whose own are shown as the list.)
    private var isBare: Bool {
        shownFrontmatter == nil && !model.showsMarkdown(inPane: paneID) && !session.isEmpty && ListDefinition(frontmatter: session.frontmatter) == nil
    }

    /// Read, the header is the title and a byline (authors, site, date, minutes), in the
    /// reader's face: the properties are for editing.
    private var isReading: Bool { reader.isReading(session.note.id, showsMarkdown: model.showsMarkdown(inPane: paneID)) }

    var body: some View {
        Group {
            if isReading { readingHeader } else { writingHeader }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pointToggleProperties)) { note in
            // (One left and still kept hears this too: both would fold, or fold and unfold.)
            if session.isShowing, note.userInfo?["pane"] as? VaultModel.NotePane.ID == paneID { toggleProperties() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .pointAddProperty)) { note in
            // Only the side being worked on, in the window that asked.
            guard session.isShowing, note.object as AnyObject? === model, model.panes.indices.contains(model.activePane), model.panes[model.activePane].id == paneID,
                  model.selectedNote?.id == session.note.id else { return }
            addProperty()
        }
    }

    /// Whether the line above the title shows: the note's folders.
    private var showsPath: Bool { session.note.id.contains("/") }

    private var readingHeader: some View {
        VStack(alignment: .leading, spacing: 6) {
            if showsPath {
                PanePath(model: model, note: session.note)
                    .frame(height: 22)
                    .padding(.leading, -PanePath.padding)
            }
            TitleField(note: session.note, model: model, toText: { session.focusText() },
                       size: reader.settings.size * 1.6, isSerif: reader.settings.isSerif)
            Text(Reading.byline(of: session.frontmatter, minutes: reader.minutes(of: session.note.id)))
                .font(.system(size: 13 * model.textScale, design: reader.settings.isSerif ? .serif : .default))
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .padding(.top, showsPath ? 10 : 24)
        .padding(.bottom, 22)
        .padding(.leading, 5)
        .frame(maxWidth: reader.settings.width, alignment: .leading)
        .padding(.horizontal, 28)
        .frame(maxWidth: .infinity)
    }

    /// The note's day, if the line under the title shows it, for the title to leave it out
    /// (see `VaultStore.leavesDateOutOfHeadings`).
    private var dayBelow: String? {
        guard model.store.leavesDateOutOfHeadings, !model.showsMarkdown(inPane: paneID) else { return nil }
        return shownFrontmatter?.properties.first { $0.key.lowercased() == "date" }?.values.first
    }

    private var writingHeader: some View {
        let subject = model.store.subject(of: session.note), list = ListDefinition(frontmatter: session.frontmatter), isList = list != nil
        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 3) {
                // Where it is, above it: the folders, each a button (the first's text in line
                // with the title's, its hover shading reaching out to the left).
                if showsPath {
                    PanePath(model: model, note: session.note)
                        .frame(height: 22)
                        .padding(.leading, -PanePath.padding)
                }
                // Its file name, which can be edited here to rename the note.
                TitleField(note: session.note, model: model, toText: { session.focusText() }, dayBelow: dayBelow,
                           toNext: { if showsChips { chipEntries += 1 } else { session.focusText() } },
                           arrow: isUnfolded.map { isOpen in
                               PropertiesArrow(isOpen: isOpen, turns: session.isFoldingProperties, action: toggleProperties)
                           })
                if !model.showsMarkdown(inPane: paneID), model.describing == session.note.id || DescriptionField.property(of: session.frontmatter) != nil {
                    DescriptionField(session: session, model: model)
                        .padding(.top, 1)
                }
            }
            .padding(.top, showsPath ? 10 : 16)
            // (In Markdown mode the text is next, with its own room above it.)
            .padding(.bottom, model.showsMarkdown(inPane: paneID) ? 0 : !isBare && !isList && shownFrontmatter == nil ? 12 : 2)
            .padding(.leading, 5) // Lines up with the text, which is inset a little.
            .frame(maxWidth: model.store.textColumnWidth, alignment: .leading)
            .padding(.horizontal, 28)
            .frame(maxWidth: .infinity)
            // In Markdown mode the properties are in the text, as written, so not shown twice.
            if let frontmatter = shownFrontmatter, !model.showsMarkdown(inPane: paneID) {
                PropertiesStrip(frontmatter: frontmatter, session: session, paneID: paneID, entries: chipEntries)
            }
            if isBare || showsCardAlone {
                NoteProperties(frontmatter: shownFrontmatter ?? .none, session: session, store: model.store, entries: chipEntries, isBare: true)
                    .font(.body)
                    .padding(.top, 8)
                    .padding(.bottom, 8)
                    .padding(.leading, 5)
                    .frame(maxWidth: model.store.textColumnWidth, alignment: .leading)
                    .padding(.horizontal, 28)
                    .frame(maxWidth: .infinity)
            }
            if shownFrontmatter == nil || model.showsMarkdown(inPane: paneID) {
                if subject == nil { RelatedReadout(connections: model.connections(for: session.note), model: model, paneID: paneID, standalone: true) }
            }
            // After all that's about the note itself, and apart from it: its filters are the table's.
            if let list {
                ListPanel(list: list, session: session, model: model, store: model.store, paneID: paneID)
            }
            // (Until it has a title, as much as until it has any text.)
            if offersTemplates, session.isEmpty, NoteNames.isUntitled(session.note.name) {
                TemplateChoices(session: session)
            }
        }
    }
}

extension NoteHeader {
    /// The properties to show: all but its `title:`, which is the title above them.
    /// (None at all, if that's its only one.)
    var shownFrontmatter: Frontmatter? {
        guard let frontmatter = session.frontmatter else { return nil }
        // A list's own properties are shown as the list, under them, but its picked notes.
        let isList = ListDefinition(frontmatter: frontmatter) != nil
        let isTitled = NoteNames.title(in: frontmatter) != nil
        guard isTitled || isList else { return frontmatter }
        var shown = frontmatter
        shown.properties.removeAll { property in
            (isTitled && property.key.lowercased() == "title")
                || (isList && ListDefinition.isShownAsList(property.key))
        }
        return shown.properties.isEmpty ? nil : shown
    }
}

/// A note's title, editable: Return (or clicking away) renames the note, and its file, and
/// updates links to it; Escape puts the title back. A new note without a title opens with the
/// keyboard here, the field empty, and Return goes on to the text.
private struct TitleField: View {
    let note: Note
    @ObservedObject var model: VaultModel
    let toText: () -> Void
    /// The day shown below it: a title that starts with it shows without it, until it's edited.
    var dayBelow: String?
    /// Where Tab goes: the properties, or the text.
    var toNext: (() -> Void)?
    /// Just after the title: folds and unfolds the properties.
    var arrow: PropertiesArrow?
    /// Reading: the title's size before text scaling, and its face.
    var size: Double?
    var isSerif = false
    /// Whether the pointer's on the title's row, which offers a bookmark.
    @State private var isHovering = false
    @State private var draft = ""
    /// Whether what's in the field is the whole title, or an edit of it, not the title as shown.
    @State private var isWhole = false
    @FocusState private var isEditing: Bool

    private var shown: String { NoteNames.title(note.title, withoutDay: dayBelow) ?? note.title }

    private func rest() { (draft, isWhole) = (shown, false) }

    private var font: Font {
        // As set in Settings, at the window's zoom.
        .system(size: (size ?? LightLook.now.titleSize(in: model.store)) * model.textScale, weight: .semibold, design: isSerif ? .serif : .default)
    }

    /// How far a small symbol's middle is above the title's baseline, to be in the middle of its
    /// first line.
    private var middle: CGFloat { (size ?? LightLook.now.titleSize(in: model.store)) * model.textScale * 0.34 }

    var body: some View {
        // The bookmark's room is always kept, so bookmarking a note moves nothing.
        titleAndArrow
            .padding(.trailing, TitleBookmark.room)
            .overlay(alignment: .topTrailing) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    // (Only for its baseline: the title's first line, however many it has.)
                    Text(verbatim: " ").font(font).hidden().accessibilityHidden(true)
                    TitleBookmark(store: model.store, note: note.id, isOffered: isHovering && model.store.unwrittenPage(of: note.id) == nil)
                        .alignmentGuide(.firstTextBaseline) { [middle] in $0[VerticalAlignment.center] + middle }
                }
                .padding(.trailing, TitleBookmark.trailing)
            }
            .contentShape(Rectangle())
            .onHover { isHovering = $0 }
    }

    @ViewBuilder private var titleAndArrow: some View {
        if let arrow {
            // Its room is always kept, at the title's end; where it goes in that is by the title's
            // own width, drawn again unseen, as a field takes all there is.
            field
                .padding(.trailing, 24)
                .overlay(alignment: .topLeading) {
                    HStack(alignment: .firstTextBaseline, spacing: 2) {
                        Text(draft.isEmpty ? "Title" : draft).font(font).lineLimit(1).hidden().accessibilityHidden(true)
                        arrow.alignmentGuide(.firstTextBaseline) { [middle] in $0[VerticalAlignment.center] + middle }
                        Spacer(minLength: 0)
                    }
                }
        } else {
            field
        }
    }

    private var field: some View {
        TextField("Title", text: $draft, axis: .vertical)
            .textFieldStyle(.plain)
            .font(font)
            .lineLimit(1...3)
            .focused($isEditing)
            .onSubmit {
                commit()
                toText()
            }
            .onKeyPress(keys: [.tab]) { press in
                guard press.modifiers.isEmpty else { return .ignored }
                commit()
                (toNext ?? toText)()
                return .handled
            }
            .onExitCommand {
                rest()
                isEditing = false
            }
            .onChange(of: isEditing) { _, editing in
                if !editing {
                    commit()
                } else if !isWhole {
                    if draft == shown { draft = note.title }
                    isWhole = true
                }
            }
            .onAppear {
                rest()
                guard model.namingNoteID == note.id else { return }
                model.namingNoteID = nil
                draft = ""
                DispatchQueue.main.async { isEditing = true }
            }
            .onChange(of: shown) {
                if !isEditing { rest() }
            }
            .help("Rename")
    }

    private func commit() {
        // (As shown, without its day, it's not a new name.)
        guard isWhole else { return rest() }
        // Any title will do, on one line (pasted, it may be on several).
        let title = NoteNames.cleaned(draft)
        guard !title.isEmpty, title != note.title else {
            if isEditing { draft = note.title } else { rest() }
            return
        }
        model.rename(note, to: title)
    }
}

/// Measures the header, so the editor can put the text below it.
struct NoteHeaderHost: View {
    let session: EditorSession
    let model: VaultModel
    let paneID: VaultModel.NotePane.ID
    let offersTemplates: Bool
    let onHeight: (CGFloat) -> Void

    var body: some View {
        NoteHeader(session: session, model: model, paneID: paneID, offersTemplates: offersTemplates)
            .environmentObject(model)
            // No SwiftUI animation inside but the properties' box (`NoteProperties`): the editor moves the text and reveals the header
            // together (see `HeaderHeightAnimator`), and the two animating apart look like a jump.
            .transaction { $0.animation = nil }
            .fixedSize(horizontal: false, vertical: true)
            .background(GeometryReader { proxy in
                Color.clear.preference(key: HeaderHeight.self, value: proxy.size.height)
            })
            .onPreferenceChange(HeaderHeight.self) { height in
                DispatchQueue.main.async { onHeight(height) }
            }
            // From the top even when it's taller than its view, as a long list is until its height is
            // known: without the least height, it was centred, its top above the note's.
            .frame(maxWidth: .infinity, minHeight: 0, maxHeight: .infinity, alignment: .top)
            .coordinateSpace(name: Self.space)
    }

    /// Where things are in the header, from its top.
    nonisolated static let space = "noteHeader"
}

/// Moves the text down or up as the header grows or shrinks, in step with the header's own
/// animation (the properties opening or closing), rather than jumping to the new place.
@MainActor
private final class HeaderHeightAnimator: NSObject {
    private weak var textView: MarkdownTextView?
    private var timer: Timer?
    private var start: CGFloat = 0
    private var target: CGFloat = 0
    private var began: CFTimeInterval = 0
    /// The properties' open and close animation.
    private let duration: CFTimeInterval = 0.15

    init(textView: MarkdownTextView) {
        self.textView = textView
    }

    /// Straight there: a step of an animation of the header's own.
    func follow(_ height: CGFloat) {
        guard let textView else { return }
        timer?.invalidate()
        timer = nil
        textView.headerViewMinimumHeight = 0
        textView.headerHeight = height
    }

    func move(to height: CGFloat) {
        guard let textView else { return }
        timer?.invalidate()
        // The first measurement, and slight changes, go straight there.
        guard textView.headerHeight > 0, abs(height - textView.headerHeight) > 2 else {
            textView.headerHeight = height
            return
        }
        start = textView.headerHeight
        target = height
        began = CACurrentMediaTime()
        // The header keeps room for all of itself while the text moves.
        textView.headerViewMinimumHeight = max(start, target)
        timer = Timer.scheduledTimer(timeInterval: 1.0 / 120, target: self, selector: #selector(step),
                                     userInfo: nil, repeats: true)
    }

    @objc private func step() {
        guard let textView else { return timer?.invalidate() ?? () }
        let progress = min(1, (CACurrentMediaTime() - began) / duration)
        // Ease out, like SwiftUI's .easeOut.
        let eased = 1 - pow(1 - progress, 3)
        textView.headerHeight = start + (target - start) * eased
        if progress >= 1 {
            timer?.invalidate()
            timer = nil
            textView.headerViewMinimumHeight = 0
        }
    }
}

private struct HeaderHeight: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// Above a new, empty note: start from a template, or just type.
/// Under a new note's title while it's empty: its templates, listed as the new tab page lists
/// notes, to start from one with a click. (They were a row of glass buttons, cut short in a
/// narrow side.)
private struct TemplateChoices: View {
    @EnvironmentObject private var model: VaultModel
    @ObservedObject var session: EditorSession
    @State private var hovered: URL?
    @State private var listHovered = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Or make it a list, of every note to start with, its filters open to narrow it.
            PaletteSectionHeader(title: "Start as", isFirst: true)
            PaletteRow(item: .command(PaletteCommand(name: "A list of notes", shortcut: nil, symbol: "list.bullet.rectangle.portrait") {}),
                       isHighlighted: listHovered)
                .contentShape(Rectangle())
                .onHover { listHovered = $0 }
                .onTapGesture {
                    model.listOpeningFilters = session.note.id
                    session.writeList(ListDefinition())
                }
            if !model.templates.isEmpty {
                PaletteSectionHeader(title: "Or from a template", isFirst: false)
            }
            ForEach(model.templates, id: \.url) { template in
                PaletteRow(item: .template(template.name, template.url), isHighlighted: hovered == template.url)
                    .contentShape(Rectangle())
                    .onHover { inside in
                        if inside { hovered = template.url } else if hovered == template.url { hovered = nil }
                    }
                    .onTapGesture { model.applyTemplate(at: template.url) }
            }
            Text("or just type")
                .font(.callout)
                .foregroundStyle(.tertiary)
                .padding(.horizontal, 10)
                .padding(.top, 6)
        }
        // The rows' icons line up with the title above.
        .padding(.horizontal, 23)
        .padding(.vertical, 8)
        .frame(maxWidth: model.store.textColumnWidth + 46, alignment: .leading)
        .frame(maxWidth: .infinity)
    }
}

/// A save that failed (the edits kept meanwhile), or edits kept from an earlier one, to put back.
private struct SaveBanner: View {
    @ObservedObject var session: EditorSession

    var body: some View {
        if let problem = session.saveProblem {
            banner {
                Text(problem)
                Spacer()
                if session.fileIsMissing {
                    Button("Save it again") { session.recreateFile() }
                        .keyboardShortcut(.defaultAction)
                } else {
                    Button("Try again") { session.retrySave() }
                        .keyboardShortcut(.defaultAction)
                }
            }
        } else if let draft = session.recoveredDraft {
            banner {
                Text("Changes made \(draft.saved.formatted(date: .abbreviated, time: .shortened)) couldn’t be saved at the time.")
                Spacer()
                Button("Discard") { session.discardDraft() }
                Button("Restore them") { session.restoreDraft() }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func banner(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                content()
            }
            .font(.callout)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            Divider()
        }
        .background(.bar)
    }
}

private struct ConflictBanner: View {
    @ObservedObject var session: EditorSession

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                switch session.conflict {
                case .changedElsewhere?:
                    Text("This note was changed in another app while you were editing it.")
                    Spacer()
                    Button("Use theirs") { session.useTheirs() }
                    Button("Keep mine") { session.keepMine() }
                        .keyboardShortcut(.defaultAction)
                case .iCloud(let other)?:
                    Text("iCloud has another version of this note\(other.localizedNameOfSavingComputer.map { " from \($0)" } ?? "").")
                    Spacer()
                    Button("Keep both") { session.keepBothVersions() }
                    Button("Use other") { session.useOtherVersion() }
                    Button("Keep this") { session.keepThisVersion() }
                        .keyboardShortcut(.defaultAction)
                case nil:
                    EmptyView()
                }
            }
            .font(.callout)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            Divider()
        }
        .background(.bar)
    }
}

private struct EditorView: NSViewRepresentable {
    let session: EditorSession
    let model: VaultModel
    let paneID: VaultModel.NotePane.ID
    let tabID: VaultModel.NoteTab.ID?
    let offersTemplates: Bool
    /// Passed as a value, not read from the model, so SwiftUI updates the view when it changes.
    let showsMarkdown: Bool
    let showsInvisibles: Bool
    let textScale: Double
    let typography: Typography
    let textColumnWidth: Double
    /// Set for reading (see `Reader`), in the reader's settings.
    let isReading: Bool
    let readerSettings: Reader.Settings
    /// Your notes left out of the text, as the panel beside it shows them.
    let hidesNotes: Bool
    /// How far the top bars reach below the title bar, which the window insets the text from
    /// by itself.
    let barBelowTitleBar: CGFloat
    /// The room below the text, for the word count.
    let bottomSpace: CGFloat
    /// Goes up as notes and images come, go or are renamed: a value too, or links kept the
    /// colour they had until their line was edited.
    let notesGeneration: Int
    /// The room kept clear at the text's right for the margin laid over it.
    @Environment(\.marginReserve) private var marginReserve

    func makeNSView(context: Context) -> NSScrollView {
        let (scrollView, textView) = MarkdownTextView.makeScrollable()
        scrollView.additionalSafeAreaInsets.top = barBelowTitleBar
        textView.textScale = textScale
        textView.showsInvisibles = showsInvisibles
        textView.readingDivider = ReaderNotes.marker
        applyLook(to: textView)
        textView.extraBottomSpace = bottomSpace
        textView.trailingReserve = marginReserve
        // The keyboard stays in the list after picking a note there, and with two sides it
        // stays with the side being worked on (an editor on the other side, rebuilt when the
        // window splits, mustn't take it).
        let isActivePane = model.paneIndex(paneID) == model.activePane
        // Back where this tab left the note, unless it's opening at a place in it (a link's).
        let placeKey = tabID.map { VaultModel.placeKey(tab: $0, note: session.note.id) }
        let revealing = EditorSession.hasPendingReveal(in: session.note.id)
        var place = revealing ? nil : placeKey.flatMap { model.notePlaces[$0] }
        // Read before: back where the reading got to, on any Mac with this vault.
        if place == nil, !revealing, isReading, let kept = Reader.shared.places(for: model.store.root)?.place(for: session.note.id) {
            let location = Reading.location(of: kept, in: session.readerText ?? "")
            if location > 0 { place = VaultModel.NotePlace(scroll: MarkdownTextView.ScrollAnchor(index: location, offset: 0), selection: NSRange(location: location, length: 0)) }
        }
        // Until it's shown: the insertion point moves it before it has a place to be.
        var isShown = false
        context.coordinator.placeKey = placeKey
        context.coordinator.model = model
        context.coordinator.keepsReadingPlace(of: textView, note: session.note.id)
        // Add to Notes: the quote at the end of your notes, the text highlighted, as one edit,
        // and the notes open with the keyboard under the quote.
        textView.onAddToNotes = { [weak textView] quote, highlighted in
            guard let textView else { return }
            let notes = ReaderNotes.addingQuote(quote, to: ReaderNotes.notes(in: highlighted)).notes
            let text = ReaderNotes.settingNotes(notes, in: highlighted)
            // The cursor just after what was quoted, which everything added comes before.
            let end = NSMaxRange(textView.selectedRange()) + (text as NSString).length - (textView.string as NSString).length
            textView.readerSetText(text, select: NSRange(location: max(0, end), length: 0))
            withAnimation(.easeInOut(duration: 0.2)) { Reader.shared.showsNotes = true }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                NotificationCenter.default.post(name: .pointReaderNotesFocus, object: textView)
            }
        }
        // A new note's title takes the keyboard instead (`TitleField`).
        let isNaming = model.namingNoteID == session.note.id
        session.attach(textView, takesFocus: !model.consumeListFocus() && isActivePane && !isNaming)
        if let selection = place?.selection, NSMaxRange(selection) <= (textView.string as NSString).length {
            textView.setSelectedRange(selection)
        }
        // Hidden until the header's height is known, so the text doesn't show at the top for a
        // moment and then move down.
        textView.alphaValue = 0
        let header = InNoteHostingView(rootView: NoteHeaderHost(
            session: session, model: model, paneID: paneID, offersTemplates: offersTemplates,
            onHeight: { [weak textView, weak session, animator = HeaderHeightAnimator(textView: textView)] height in
                // The properties' box grows and shrinks itself: the text goes with it, step by step.
                if session?.isFoldingProperties == true { animator.follow(height) } else { animator.move(to: height) }
                // Scrolled back once the text is below the header, where it'll stay.
                if let scroll = place?.scroll {
                    textView?.scroll(to: scroll)
                } else if !isShown, !revealing {
                    textView?.scrollToTop()
                }
                place = nil
                isShown = true
                textView?.alphaValue = 1
            }
        ))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak textView] in textView?.alphaValue = 1 }
        header.sizingOptions = [] // The editor sizes it: the full width, at the height it reports.
        textView.headerView = header
        updateSubject(of: textView)
        // (By the session's note, which a rename changes.)
        textView.onOpenLink = { [weak model, weak session, paneID] link in session.map { model?.open(link, from: $0.note.id, inPane: paneID) } }
        textView.onOpenLinkInNewTab = { [weak model, weak session, paneID] link in session.map { model?.open(link, from: $0.note.id, inPane: paneID, as: .newTab) } }
        textView.onOpenLinkToSide = { [weak model, weak session, paneID] link in session.map { model?.open(link, from: $0.note.id, inPane: paneID, as: .otherSide) } }
        // Typing or clicking in a note makes its pane the one the list and menus act on.
        textView.onFocus = { [weak model, paneID] in
            DispatchQueue.main.async { model?.activate(pane: paneID) }
        }
        textView.completeNoteTitle = { [weak model] partial in model?.titleSuggestions(for: partial) ?? [] }
        // Linked by its name, labelled with its title if that's not the same.
        textView.linkTextForTitle = { [weak model] title in model?.store.linkText(forTitle: title) ?? title }
        // `@` and a name: a link to that person's note.
        textView.completePerson = { [weak model] partial in model?.store.peopleSuggestions(for: partial) ?? [] }
        // `#` and a letter or two: the tags it could be.
        textView.completeTag = { [weak model] partial in model?.store.tagSuggestions(for: partial) ?? [] }
        // Typing ends the chance to reopen a just-closed tab with ⌘Z.
        let onTextChange = textView.onTextChange
        textView.onTextChange = { [weak model] view in
            onTextChange?(view)
            model?.noteEdited()
        }
        // Links to notes that don't exist yet are fainter.
        textView.wikiLinkExists = { [weak model, weak session] target in
            guard let model, let session else { return true }
            return model.store.linkResolver.resolve(wikiTarget: target, from: session.note.id) != nil
        }
        // Images in the vault are shown above their embeds; pasted or dropped ones are saved
        // in the attachment folder, named after the note.
        textView.imageURL = { [weak model, weak session] target in
            guard let model, let session else { return nil }
            return model.store.imageURL(for: target, from: session.note.id)
        }
        // Lists embedded alone on a line show the notes they find, above the embed; lists
        // written in the note, as `list` blocks, in place of their lines.
        textView.blockEmbedHeight = { [weak model, weak session] embed in
            guard let model, let session else { return nil }
            switch embed {
            case .note(let target): return model.store.listEmbedHeight(target, from: session.note.id, metrics: ListInNote.metrics(model: model)) {
                session.wrappedExtra(ofList: ListEmbed.embedID($0))
            }
            case .list(let body, let index):
                // Until a changed list's notes are known, the room for those it found before.
                guard let (height, count) = model.store.listBlockHeight(body, rows: session.rows(ofListBlock: index),
                                                                         extra: session.wrappedExtra(ofList: ListBlockEmbed.listID(note: session.note.id, index: index)),
                                                                         metrics: ListInNote.metrics(model: model),
                                                                         lastCount: session.lastCount(ofListBlock: index)) else { return nil }
                if let count { session.setLastCount(count, ofListBlock: index) }
                return height
            }
        }
        func root(_ embed: BlockEmbed, in view: NSView, model: VaultModel, session: EditorSession) -> AnyView? {
            switch embed {
            case .note(let target):
                guard let id = model.store.embeddedListID(target, from: session.note.id) else { return nil }
                return AnyView(ListEmbed(listID: id, session: session, model: model, store: model.store, paneID: paneID, remove: { [weak view, weak session] in
                    if let view { session?.removeEmbeddedList(drawnBy: view) }
                }).environmentObject(model))
            case .list(let body, let index):
                guard let list = ListDefinition(block: body) else { return nil }
                return AnyView(ListBlockEmbed(list: list, index: index, session: session, model: model, store: model.store, paneID: paneID)
                    .environmentObject(model))
            }
        }
        textView.makeBlockEmbedView = { [weak model, weak session] embed in
            guard let model, let session else { return NSView() }
            let view = InNoteHostingView(rootView: AnyView(EmptyView()))
            guard let root = root(embed, in: view, model: model, session: session) else { return NSView() }
            view.rootView = root
            // The room the text made for it, not the size SwiftUI would make it.
            view.sizingOptions = []
            return view
        }
        // A list block's lines rewritten (its filters changed, say): the same view, given the
        // changed list, so it changes in place rather than being drawn again from nothing.
        textView.updateBlockEmbedView = { [weak model, weak session] view, embed in
            guard let model, let session, let view = view as? InNoteHostingView<AnyView>,
                  let root = root(embed, in: view, model: model, session: session) else { return }
            view.rootView = root
        }
        // A list put in with Insert List opens its filters, to say what it lists.
        textView.onListBlockInserted = { [weak model, weak session] index in
            guard let model, let session else { return }
            model.listOpeningFilters = ListBlockEmbed.listID(note: session.note.id, index: index)
        }
        textView.saveImage = { [weak model, weak session] data, type in
            guard let model, let session else { return nil }
            return model.store.saveImage(data, type: type, for: session.note)
        }
        // Typing `/` offers what can be put in there; those with a shortcut show it.
        textView.slashCommands = SlashCommand.all
        textView.slashShortcut = { id in
            let action: ShortcutAction? = switch id {
            case .list: .insertList
            case .table: .insertTable
            case .heading1: .heading1
            case .heading2: .heading2
            case .heading3: .heading3
            case .bulletList: .bulletList
            case .numberedList: .numberedList
            case .checklist: .checklist
            case .quote: .blockQuote
            case .template: .applyTemplate
            case .property: .addProperty
            default: nil
            }
            return action.flatMap { ShortcutStore.shared.label(for: $0) }
        }
        // The formatting menu shows each command's shortcut, as the Format menu has it.
        textView.formatShortcut = { action in
            let actions: [Selector: ShortcutAction] = [
                #selector(MarkdownTextView.toggleBold(_:)): .bold,
                #selector(MarkdownTextView.toggleItalic(_:)): .italic,
                #selector(MarkdownTextView.toggleHighlight(_:)): .highlight,
                #selector(MarkdownTextView.toggleStrikethrough(_:)): .strikethrough,
                #selector(MarkdownTextView.toggleCode(_:)): .inlineCode,
                #selector(MarkdownTextView.addLink(_:)): .addLink,
                #selector(MarkdownTextView.makeBodyText(_:)): .bodyText,
                #selector(MarkdownTextView.makeHeading1(_:)): .heading1,
                #selector(MarkdownTextView.makeHeading2(_:)): .heading2,
                #selector(MarkdownTextView.makeHeading3(_:)): .heading3,
                #selector(MarkdownTextView.toggleBulletList(_:)): .bulletList,
                #selector(MarkdownTextView.toggleNumberedList(_:)): .numberedList,
                #selector(MarkdownTextView.toggleChecklist(_:)): .checklist,
                #selector(MarkdownTextView.toggleBlockQuote(_:)): .blockQuote,
            ]
            return actions[action].flatMap { ShortcutStore.shared.label(for: $0) }
        }
        // The commands that need the vault: a template, a property, a link to a daily note.
        textView.performSlashCommand = { [weak model, weak textView] command in
            guard let model, let textView else { return false }
            switch command.id {
            case .template:
                model.applyTemplateInPalette()
            case .property:
                NotificationCenter.default.post(name: .pointAddProperty, object: model)
            case .todaysNote, .tomorrowsNote:
                guard let root = model.store.root else { return false }
                let day = command.id == .todaysNote ? Date() : Calendar.current.date(byAdding: .day, value: 1, to: Date())!
                let title = Templates.dailyNoteURL(for: day, in: root, settings: model.settings).deletingPathExtension().lastPathComponent
                textView.insertText("[[\(model.store.linkText(forTitle: title))]]", replacementRange: textView.selectedRange())
            default:
                return false
            }
            return true
        }
        // List items starting `! `, `? ` and so on are coloured, in the vault's colours.
        textView.listHighlights = model.settings.listCallouts.map {
            ($0.character, NSColor(srgbRed: CGFloat($0.red) / 255, green: CGFloat($0.green) / 255, blue: CGFloat($0.blue) / 255, alpha: 1))
        }
        context.coordinator.notesGeneration = model.store.notesGeneration
        context.coordinator.watchEmbeds(of: textView)
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? MarkdownTextView else { return }
        scrollView.additionalSafeAreaInsets.top = barBelowTitleBar
        textView.showsMarkdown = showsMarkdown
        textView.showsInvisibles = showsInvisibles
        textView.textScale = textScale
        applyLook(to: textView)
        textView.extraBottomSpace = bottomSpace
        // Renamed: where it's read to and left is kept by its new name, and its own notes listed.
        if context.coordinator.noteID != session.note.id {
            context.coordinator.noteID = session.note.id
            context.coordinator.placeKey = tabID.map { VaultModel.placeKey(tab: $0, note: session.note.id) }
            if textView.footerView != nil { (textView.footerView, textView.footerHeight) = (nil, 0) }
        }
        updateSubject(of: textView)
        if textView.trailingReserve != marginReserve {
            // The margin coming or going: the text is laid out where it'll be, once, and slides
            // there from where it was.
            let before = textView.textContainerOrigin.x
            textView.trailingReserve = marginReserve
            let moved = before - textView.textContainerOrigin.x
            if abs(moved) > 1, textView.window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
                // (An editor only just made drops this, and its text is simply in place.)
                textView.layer?.add(SidebarSplitController.slide(from: moved), forKey: "margin")
            }
            Trace.mark("margin room \(Int(marginReserve)), text slides from \(Int(moved)), layer \(textView.layer != nil)")
        }
        // A note added, renamed or removed can change which links lead anywhere.
        if context.coordinator.notesGeneration != notesGeneration {
            context.coordinator.notesGeneration = model.store.notesGeneration
            textView.refreshLinks()
        }
    }

    /// Below a person's own text, their notes; and where the text would be, while
    /// there's none, what it's for.
    private func updateSubject(of textView: MarkdownTextView) {
        guard !isReading, model.store.subject(of: session.note) != nil else {
            if textView.footerView != nil { (textView.footerView, textView.footerHeight) = (nil, 0) }
            return
        }
                guard textView.footerView == nil else { return }
        // Once the note itself is showing, so a long list doesn't hold it up.
        guard textView.headerHeight > 0 else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.02) { [weak textView] in
                if let textView, textView.window != nil { updateSubject(of: textView) }
            }
            return
        }
        let list = InNoteHostingView(rootView: SubjectNotesHost(model: model, note: session.note, paneID: paneID) { [weak textView] height in
            textView?.footerHeight = height
        })
        list.sizingOptions = []
        textView.footerView = list
        Trace.mark("notes listed below \(session.note.title)")
    }

    /// For reading (the reader's type, face and width, and no typing) or for writing.
    private func applyLook(to textView: MarkdownTextView) {
        // The line at the top stays there as the type changes.
        let anchor = textView.window != nil ? textView.scrollAnchor : nil
        let before = (textView.typography, textView.isSerif, textView.isReading)
        textView.setLook(reading: isReading, typography: isReading ? readerSettings.typography(from: typography) : typography,
                         isSerif: isReading && readerSettings.isSerif,
                         maxTextWidth: isReading ? readerSettings.width : textColumnWidth, hidesNotes: hidesNotes)
        if let anchor, before != (textView.typography, textView.isSerif, textView.isReading) {
            DispatchQueue.main.async { textView.scroll(to: anchor) }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    /// Keeps where the note was, for its tab to come back to.
    static func dismantleNSView(_ scrollView: NSScrollView, coordinator: Coordinator) {
        guard let textView = scrollView.documentView as? MarkdownTextView, let key = coordinator.placeKey else { return }
        coordinator.model?.notePlaces[key] = VaultModel.NotePlace(scroll: textView.scrollAnchor, selection: textView.selectedRange())
    }

    @MainActor
    final class Coordinator: NSObject {
        var notesGeneration = 0
        var placeKey: String?
        weak var model: VaultModel?
        private weak var textView: MarkdownTextView?

        /// Restyles the note when what it embeds changes (images loaded, lists finding more or
        /// fewer notes): SwiftUI doesn't update the editor for that on its own.
        func watchEmbeds(of textView: MarkdownTextView) {
            self.textView = textView
            NotificationCenter.default.removeObserver(self, name: .pointEmbedsChanged, object: nil)
            NotificationCenter.default.addObserver(self, selector: #selector(embedsChanged), name: .pointEmbedsChanged, object: nil)
        }

        private weak var readingView: MarkdownTextView?
        /// The note, by its ID now.
        var noteID: Note.ID?
        private var pendingPlace: Timer?

        /// While reading, where the note's been read to is kept once scrolling stops.
        func keepsReadingPlace(of textView: MarkdownTextView, note: Note.ID) {
            guard let clip = textView.enclosingScrollView?.contentView else { return }
            readingView = textView
            noteID = note
            clip.postsBoundsChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.boundsDidChangeNotification, object: clip)
            // A clip short enough to end on the first screen.
            textView.postsFrameChangedNotifications = true
            NotificationCenter.default.addObserver(self, selector: #selector(scrolled), name: NSView.frameDidChangeNotification, object: textView)
        }

        @objc private func scrolled() {
            guard let textView = readingView, textView.isReading else { return }
            // The end in sight, for Mark read: the text's last line, not the room past it.
            if let note = noteID, let clip = textView.enclosingScrollView?.contentView,
               let layoutManager = textView.layoutManager, let container = textView.textContainer {
                let textEnd = textView.textContainerOrigin.y + layoutManager.usedRect(for: container).maxY
                Reader.shared.setAtEnd(note, clip.bounds.maxY >= textEnd)
            }
            pendingPlace?.invalidate()
            pendingPlace = Timer.scheduledTimer(withTimeInterval: 0.6, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.keepReadingPlace() }
            }
        }

        private func keepReadingPlace() {
            guard let textView = readingView, textView.isReading, let note = noteID,
                  let places = Reader.shared.places(for: model?.store.root) else { return }
            places.keep(Reading.place(at: textView.scrollAnchor?.index ?? 0, in: textView.string), for: note)
        }

        @objc private func embedsChanged() {
            guard let textView, let model else { return }
            notesGeneration = model.store.notesGeneration
            textView.restyleAll()
        }
    }
}
