import Combine
import EditorKit
import IndexKit
import SwiftUI
import VaultKit

/// Everything related to a note, kept up to date: the notes sharing its topics or people (see
/// `Recall`), what links to it, and where it's mentioned without a link. One list, in one panel
/// (links and recall made one, 8 November 2026: see `RelatedNotes`).
@MainActor
final class Connections: ObservableObject {
    @Published private(set) var backlinks: [Backlink] = []
    @Published private(set) var mentions: [Mention] = []
    @Published private(set) var related = RelatedNotes.empty
    /// The line under the note's properties that opens the list, nil with nothing to show.
    @Published private(set) var readout: String?
    /// Whether what's shared leads the readout (it has an icon to say so).
    @Published private(set) var readoutIsRecall = false
    /// Links and unlinked mentions together.
    var count: Int { backlinks.count + mentions.count }
    private(set) var note: Note
    /// The newest earlier note with the same people (last time), and what's worth seeing again
    /// in it (see `RecallHighlights`): nil by topics, or with no earlier note.
    @Published private(set) var lastTime: RecallFindings.LastTime?
    /// Unticked to-dos across the earlier notes with the same people, newest first.
    @Published private(set) var stillOpen: [RecallHighlights.Carried] = []
    /// Unticked to-dos in the weekly notes naming the note's people or topics (see `WeeklyTodos`).
    @Published private(set) var weeklyOpen: [WeeklyTodos.Found] = []
    var openCount: Int { stillOpen.count + weeklyOpen.count }
    /// What a weekly note or a draft shows (see `WeekRecall`, `DraftRecall`).
    @Published private(set) var groups: [RecallGroup] = []
    /// Nothing at all to show for the note, now it's been asked.
    var isEmpty: Bool { isLoaded && related.isEmpty && mentions.isEmpty && lastTime == nil && groups.isEmpty }

    /// Apple Intelligence's summary of last time, once asked for (see `summariseLastTime()`).
    @Published private(set) var lastSummary: RecallSummary?
    @Published private(set) var isSummarising = false

    /// Summarises last time, if it hasn't been: as the panel shows it, not before.
    func summariseLastTime() async {
        guard let last = lastTime else { return }
        if let saved = RecallSummaries.shared.saved(for: last.text) {
            if saved != lastSummary { lastSummary = saved }
            return
        }
        guard RecallSummary.isAvailable, !isSummarising else { return }
        isSummarising = true
        let summary = await RecallSummaries.shared.summary(of: last.text)
        isSummarising = false
        // Still the same last time.
        if lastTime?.text == last.text { lastSummary = summary }
    }

    /// Whether it has been asked once, so the panel can say "Nothing related" rather than nothing.
    @Published private(set) var isLoaded = false
    /// Whether there's anything for the margin, for the page laid out around it.
    let marginContent = MarginContent()
    /// What to look for, as its frontmatter says (see `take(_:name:)`), and its own type.
    private var rules = RecallRules()
    var recall: Recall? { rules.recall }
    var draft: DraftRecall? { rules.draft }
    private(set) var ownType: String?
    /// What was found when it was last asked for.
    private var found = RecallFindings()
    private var placement = RelatedNotes.Placement.current
    private var isOff = LinksPlacement.current == .off
    private weak var model: VaultModel?
    private var refreshTask: Task<Void, Never>?
    /// Waiting for the vault to be read, for a note open as Point starts.
    private var untilScanned: AnyCancellable?

    init(note: Note, model: VaultModel) {
        self.note = note
        self.model = model
        NotificationCenter.default.addObserver(self, selector: #selector(vaultChanged), name: .pointFilesChanged, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(defaultsChanged), name: UserDefaults.didChangeNotification, object: nil)
    }

    /// The note was renamed: what's shown stays while it's asked for again.
    func renamed(to new: Note) {
        note = new
        refresh(after: 1.5) // The index follows after the rescan, as below.
    }

    @objc private func vaultChanged() {
        // The index updates after the rescan; give it a moment.
        refresh(after: 1.5)
    }

    @objc private func defaultsChanged() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let isOff = LinksPlacement.current == .off
            if isOff != self.isOff {
                self.isOff = isOff
                if !isOff { self.refresh() }
            }
            guard self.placement != RelatedNotes.Placement.current else { return }
            self.placement = RelatedNotes.Placement.current
            self.rebuild()
        }
    }

    /// Takes the note's frontmatter as it is now: what it shares can change as it's edited.
    func take(_ frontmatter: Frontmatter?, name: String) {
        guard let model else { return }
        let typeProperty = model.store.kinds.property
        let rules = model.store.recallRules(of: frontmatter, name: name)
        let ownType = frontmatter?.properties.first { $0.key.caseInsensitiveCompare(typeProperty) == .orderedSame }?
            .values.first?.trimmingCharacters(in: .whitespaces)
        let typeChanged = ownType != self.ownType
        self.ownType = ownType?.isEmpty == false ? ownType : nil
        if rules != self.rules {
            self.rules = rules
            // While it's being typed; the editor's first refresh, as it loads, comes sooner.
            refresh(after: 0.3)
        } else if typeChanged {
            rebuild()
        }
    }

    func refresh(after delay: Double = 0) {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
            // Turned off in Settings: nothing asked of the index.
            guard let self, !self.isOff, let model = self.model, let index = model.index, !Task.isCancelled else { return }
            let notes = model.notes
            // The note open as Point starts is shown before the vault's been read: what's
            // related to it is asked for once it has.
            guard !notes.isEmpty else {
                self.untilScanned = model.store.$notes.first { !$0.isEmpty }.receive(on: DispatchQueue.main)
                    .sink { [weak self] _ in self?.refresh() }
                return
            }
            let note = self.note, rules = self.rules, asked = Date()
            // As `VaultModel.note(_:)` finds them: one gone in the last scan may yet turn up elsewhere.
            var byID = model.store.notesByID
            byID.merge(model.store.notesGoingElsewhere) { now, _ in now }
            guard let found = await RecallFindings.gather(for: note, rules: rules, notes: notes, byID: byID, index: index,
                                                          kinds: model.store.kinds, reading: .all), !Task.isCancelled else { return }
            if rules.week != nil || rules.draft != nil {
                let counted = found.groups.isEmpty ? "none" : found.groups.map(\.counted).joined(separator: " · ")
                Trace.mark("groups \(note.name), with all that's related, in \(Int(Date().timeIntervalSince(asked) * 1000)) ms: \(counted)" + found.groups.map { group in
                    "\n    \(group.title): " + group.rows.prefix(6).map { $0.line?.text ?? "\($0.noteID) [\($0.why ?? "")]" }.joined(separator: " | ")
                }.joined())
            }
            self.found = found
            if found.groups != self.groups { self.groups = found.groups }
            if found.weeklyOpen != self.weeklyOpen { self.weeklyOpen = found.weeklyOpen }
            if found.lastTime != self.lastTime {
                if found.lastTime?.text != self.lastTime?.text { lastSummary = found.lastTime.flatMap { RecallSummaries.shared.saved(for: $0.text) } }
                self.lastTime = found.lastTime
            }
            if found.stillOpen != self.stillOpen { self.stillOpen = found.stillOpen }
            self.backlinks = found.backlinks
            self.mentions = found.mentions
            self.isLoaded = true
            self.rebuild()
        }
    }

    /// Ranks and groups what was found (quick: no lookups).
    private func rebuild() {
        guard let model else { return }
        let all = RelatedNotes(noteID: note.id, recall: recall, sharedIDs: found.sharedIDs, values: found.sharedValues,
                               title: { model.note($0)?.title }, name: { model.note($0)?.name },
                               typeProperty: model.store.kinds.property, backlinks: backlinks, type: nil, placement: placement)
        if all != related { related = all }
        let readout = found.readout(related: all, ownType: ownType)
        if readout != self.readout { self.readout = readout }
        readoutIsRecall = all.sharedTotal > 0
        if isLoaded {
            let hasContent = !(all.isEmpty && mentions.isEmpty && lastTime == nil && groups.isEmpty)
            if marginContent.isPresent != hasContent { marginContent.isPresent = hasContent }
        }
    }

    /// Opens a note linking here, at its first link to this note.
    func open(_ backlink: Backlink, inPane paneID: VaultModel.NotePane.ID) {
        guard let model else { return }
        if NSEvent.modifierFlags.contains(.command) {
            model.open(backlink.noteID, inPane: paneID, as: .newTab)
        } else if backlink.range.location != NSNotFound {
            model.open(backlink.noteID, revealing: backlink.range)
        } else {
            model.open(backlink.noteID, inPane: paneID, as: .here)
        }
    }

    /// Turns a mention in another note into a link to this one.
    func link(_ mention: Mention) {
        guard let source = model?.notes.first(where: { $0.id == mention.noteID }),
              let text = try? NoteReader.read(contentsOf: source.url),
              let linked = mention.linking(in: text, to: note.title),
              case .saved? = try? NoteWriter.write(linked, to: source.url, expecting: text, ifChanged: .report, keepingDate: true) else {
            NSSound.beep()
            return refresh()
        }
        found.mentions.removeAll { $0.id == mention.id }
        mentions = found.mentions
        rebuild()
        refresh(after: 1.5)
    }
}

extension RelatedNotes.Placement {
    /// Where a note that both shares something and links here shows, chosen in Settings › Notes.
    static let key = "relatedNotesPlacement"
    @MainActor static var current: Self { Self(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .shared }
    var title: String {
        switch self {
        case .shared: "By its tags"
        case .links: "As part of backlinks"
        }
    }
}

/// Where the related notes show, chosen in Settings › Notes.
enum LinksPlacement: String, CaseIterable, Identifiable {
    /// In the margin beside the text, where a side of the window has room for it (see
    /// `Widths.marginFits`); where it hasn't, the margin slides over the note from the right,
    /// opened from the readout under the properties. (Earlier "bottom" and "side" choices
    /// read as this.)
    case margin
    /// Not at all: no readout, no margin, and nothing asked of the index for them.
    case off
    var id: Self { self }
    var title: String {
        switch self {
        case .margin: "In the margin"
        case .off: "Do not show"
        }
    }
    static let key = "linksPlacement"
    @MainActor static var current: Self { Self(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? defaultValue }
    static let defaultValue = LinksPlacement.margin
    /// How far the word count sits in from the note's edges, and how much room the note leaves
    /// below its text for it.
    static let inset: CGFloat = 14
    static let roomBelowText: CGFloat = 36 + inset * 2
}

// MARK: The readout

/// Under a note's properties (or its title, without any), what's related to it: "4 earlier
/// meetings · last on 21 October", "23 notes on Org design", or with nothing shared, "12 links
/// (articles by this person, mentions, and meetings with this person)". Clicking it shows the
/// margin, or hides it. Nothing while there's nothing, or while the index is being asked.
struct RelatedReadout: View {
    @ObservedObject var connections: Connections
    @ObservedObject var model: VaultModel
    let paneID: VaultModel.NotePane.ID
    /// Alone under the title, not in the properties: spaced as they'd be.
    var standalone = false
    @AppStorage(LinksPlacement.key) private var placement = LinksPlacement.defaultValue
    @Environment(\.marginFits) private var marginFits

    var body: some View {
        if placement != .off, let readout = connections.readout {
            // Shows or hides the margin: beside the text, or over it where there's no room.
            let isShown = marginFits ? model.showsMargin(inPane: paneID) : model.marginOverNote == paneID
            Button {
                model.toggleMargin(inPane: paneID)
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: icon)
                        .frame(width: PropertiesStrip.chevronWidth)
                    Text(readout)
                        .lineLimit(1)
                }
                .foregroundStyle(.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(isShown ? "Hide the margin" : "Show the margin")
            .modifier(Standalone(isOn: standalone, columnWidth: model.store.textColumnWidth))
        }
    }

    private var icon: String {
        if !connections.groups.isEmpty { return connections.draft == nil ? "calendar" : "rectangle.stack" }
        guard connections.readoutIsRecall, let recall = connections.recall else { return "link" }
        return recall.basis == .topics ? "rectangle.stack" : "clock.arrow.circlepath"
    }

    /// Spaced as the properties are, under the title.
    struct Standalone: ViewModifier {
        let isOn: Bool
        let columnWidth: Double
        func body(content: Content) -> some View {
            if isOn {
                content
                    .padding(.top, 6)
                    .padding(.bottom, 4)
                    .padding(.leading, 5)
                    .frame(maxWidth: columnWidth, alignment: .leading)
                    .padding(.horizontal, 28)
                    .frame(maxWidth: .infinity)
            } else if LightLook.now.headerGap != nil {
                content.frame(height: LightLook.headerLine)
            } else {
                content.padding(.top, 4) // Set apart a little from the properties.
            }
        }
    }
}

// MARK: What lines are called

// MARK: The panels

enum RelatedPanel {
    static let animation = Animation.spring(duration: 0.3, bounce: 0)
    static let empty = "Nothing related to this note yet."
}

/// The width and animation of the panels beside a side of the window (your notes beside a
/// clip being read: `ReaderNotesSidePanel`).
enum SidePanel {
    static let widths: ClosedRange<CGFloat> = 240...640
    /// What the note keeps beside a panel, at least; past that, the panel narrows (to 200 at most).
    static let noteRoom: CGFloat = 320
    static let animation = RelatedPanel.animation
}

/// Whether a note has anything for its margin; nil until it's known. Apart from `Connections`,
/// so the page around the margin is laid out again only when this changes.
@MainActor final class MarginContent: ObservableObject {
    @Published var isPresent: Bool?
    /// For a page with no margin.
    static let none = MarginContent()
}

/// Lays a page out with room for the note's margin only if there's something in it. While a
/// note opening hasn't said, it's as it was for the last one: going between notes that both
/// have a margin (or both don't), the text stays put.
struct MarginRoom<Page: View>: View {
    @ObservedObject var content: MarginContent
    @ViewBuilder let page: (_ hasContent: Bool) -> Page
    @State private var last = true

    var body: some View {
        page(content.isPresent ?? last)
            .onAppear { if let isPresent = content.isPresent { last = isPresent } }
            .onChange(of: content.isPresent) { _, isPresent in if let isPresent { last = isPresent } }
    }
}

/// The margin as it comes and goes: it fades in once there's something in it, and out when it's
/// hidden or the next note has nothing. From one note with a margin to another, the first's
/// stays until the second's is ready, and one fades into the other.
struct MarginPanel: View {
    let connections: Connections?
    let paneID: VaultModel.NotePane.ID
    let edgeInset: CGFloat
    @ObservedObject private var content: MarginContent
    @State private var shown: Connections?

    init(connections: Connections?, paneID: VaultModel.NotePane.ID, edgeInset: CGFloat) {
        self.connections = connections
        self.paneID = paneID
        self.edgeInset = edgeInset
        content = connections?.marginContent ?? .none
    }

    private struct Asked: Equatable {
        var id: ObjectIdentifier?
        var isPresent: Bool?
    }

    var body: some View {
        ZStack {
            if let shown {
                RelatedMargin(connections: shown, paneID: paneID, edgeInset: edgeInset)
                    .id(ObjectIdentifier(shown))
                    .transition(.opacity)
            }
        }
        .onChange(of: Asked(id: connections.map(ObjectIdentifier.init), isPresent: content.isPresent), initial: true) { _, now in
            guard let connections else { return show(nil) }
            // Not known yet: as it was.
            if let isPresent = now.isPresent { show(isPresent ? connections : nil) }
        }
    }

    private func show(_ next: Connections?) {
        guard next !== shown else { return }
        withAnimation(.easeInOut(duration: SidebarSplitController.duration)) { shown = next }
    }
}

/// The margin beside a note's text: what Point knows about the note (last time, still open,
/// the related notes), in a box of its own floating over the right of the note's page, below
/// its top bar. The note runs on beneath it to the window's edge (its text kept clear: see
/// `MarkdownTextView.trailingReserve`), so the note's scroll bar is at the edge as ever, and
/// the box, as tall as what's in it up to the page's height, scrolls on its own inside.
/// Shown only where the side has room for it beside the text (see `PaneView`); elsewhere it
/// slides over the note when asked for (see `MarginOverNote`).
struct RelatedMargin: View {
    @ObservedObject var connections: Connections
    let paneID: VaultModel.NotePane.ID
    /// Its room in from the page's right edge: the same as the text's from its left, the text
    /// and margin centred together.
    let edgeInset: CGFloat
    @EnvironmentObject private var model: VaultModel

    /// The least room either side of the text and margin (the editor's `minimumSideInset`).
    static let minimumSide: CGFloat = 28
    /// The room the note's text keeps clear for it, at the right of its text.
    @MainActor static var reserve: CGFloat {
        CGFloat(Widths.shared.margin + Widths.shared.marginGap)
    }

    var body: some View {
        GeometryReader { geometry in
            if !connections.isEmpty {
                MarginBox(connections: connections, paneID: paneID, width: CGFloat(Widths.shared.margin),
                          room: max(geometry.size.height - model.topBarHeight - 24, 80), closesOnHover: true) {
                    // Hidden for every note (in a split, on this side), until shown again (the
                    // readout under the properties, or View › Show Margin).
                    model.toggleMargin(inPane: paneID)
                }
                .shadow(color: .black.opacity(0.06), radius: 3, y: 1)
                .padding(.top, model.topBarHeight + 12)
                .padding(.trailing, edgeInset)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
        }
    }
}

/// The margin's box: as tall as what's in it, up to `room`, then it scrolls.
private struct MarginBox: View {
    @ObservedObject var connections: Connections
    let paneID: VaultModel.NotePane.ID
    let width: CGFloat
    let room: CGFloat
    /// Whether its close button shows only with the pointer over it.
    let closesOnHover: Bool
    let close: () -> Void
    /// What's in it, measured, so the box is no taller than that.
    @State private var contentHeight: CGFloat = 0
    @State private var isHovering = false

    var body: some View {
        ScrollView(.vertical) {
            Group {
                if connections.isEmpty {
                    Text(RelatedPanel.empty)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.trailing, 20) // Clear of the close button.
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    MarginList(connections: connections, paneID: paneID)
                }
            }
            .padding(14)
            .background(GeometryReader { content in
                Color.clear.preference(key: MarginHeightKey.self, value: content.size.height)
            })
        }
        .onPreferenceChange(MarginHeightKey.self) { contentHeight = $0 }
        // Nothing to scroll to: it stays still, with no bar.
        .scrollDisabled(contentHeight <= room)
        .scrollIndicators(contentHeight <= room ? .never : .automatic)
        .frame(width: width, height: min(max(contentHeight.rounded(.up), 1), room))
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(nsColor: .pointPanel)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(alignment: .topTrailing) {
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .withoutFocusRing()
            .help("Hide the margin")
            .opacity(isHovering || !closesOnHover ? 1 : 0)
            .padding(6)
        }
        .onHover { isHovering = $0 }
    }
}

/// The margin where a side has no room for it beside the text: the same box, sliding over the
/// note from its right, opened by the readout under the properties or View › Show Margin. A click on the note beside it,
/// Escape, or going to another note puts it away.
struct MarginOverNote: View {
    let connections: Connections?
    let paneID: VaultModel.NotePane.ID
    @EnvironmentObject private var model: VaultModel
    @State private var escapeMonitor: Any?

    private var isShown: Bool { connections != nil && model.marginOverNote == paneID }

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .topTrailing) {
                if isShown, let connections {
                    Color.black.opacity(0.06)
                        .contentShape(Rectangle())
                        .onTapGesture { model.marginOverNote = nil }
                        // A tab let go over it goes nowhere, not to the note beneath.
                        .background(TabDropArea.blocking)
                        .transition(.opacity)
                    MarginBox(connections: connections, paneID: paneID,
                              width: min(CGFloat(Widths.shared.margin), geometry.size.width - 40),
                              room: max(geometry.size.height - model.topBarHeight - 8, 80), closesOnHover: false) {
                        model.marginOverNote = nil
                    }
                    .shadow(color: .black.opacity(0.16), radius: 15, x: -8)
                    .padding(.top, model.topBarHeight)
                    .padding(.trailing, 8)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                    .onAppear(perform: watchEscape)
                    .onDisappear {
                        if let escapeMonitor { NSEvent.removeMonitor(escapeMonitor) }
                        escapeMonitor = nil
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        }
        .clipped()
        .animation(.spring(duration: 0.28, bounce: 0.05), value: isShown)
    }

    /// Escape puts it away, even from the note's text (it covers it), but not from a sheet or
    /// the palette.
    private func watchEscape() {
        guard escapeMonitor == nil else { return }
        escapeMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [model, paneID] event in
            guard event.keyCode == 53,
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask).subtracting([.function, .numericPad]).isEmpty,
                  model.marginOverNote == paneID, !model.isPaletteShown,
                  let window = model.window, event.window === window, window.attachedSheet == nil else { return event }
            model.marginOverNote = nil
            return nil
        }
    }
}

private struct MarginHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}

/// What the margin lists, compactly: under small grey headings, last time (its summary in a
/// tinted box, then lines found by rules), still open (each with where it's from), then the
/// related notes, one line each with its date at the right. At most four of each, then "Show all".
struct MarginList: View {
    @ObservedObject var connections: Connections
    let paneID: VaultModel.NotePane.ID
    @EnvironmentObject private var model: VaultModel
    /// Groups showing every line, not only the first few.
    @State private var showingAll: Set<String> = []
    @State private var showsSources = false

    static let shown = 4

    var body: some View {
        let related = connections.related
        VStack(alignment: .leading, spacing: 18) {
            if let last = connections.lastTime { lastTime(last) }
            if connections.openCount > 0 { stillOpen }
            ForEach(connections.groups) { group in
                if group.rows.contains(where: { $0.line != nil }) {
                    openLines(group.title, key: group.title, items: group.rows.compactMap { row in
                        guard let line = row.line else { return nil }
                        let from = model.note(row.noteID)?.title ?? ""
                        return (id: row.id, text: line.text, from: RelatedLabels.from(from, line.kind) ?? "",
                                open: { model.open(row.noteID, revealing: line.range) })
                    })
                } else {
                    section(group.title, count: group.rows.count, key: group.title,
                            why: Dictionary(group.rows.compactMap { row in row.why.map { (row.id, $0) } }, uniquingKeysWith: { first, _ in first }),
                            rows: group.rows.map { row in
                        (id: row.id, title: model.note(row.noteID)?.title ?? row.noteID, date: row.day.flatMap(Recall.dayDate),
                         open: { open(row.noteID) })
                    })
                }
            }
            ForEach(related.tiers) { tier in
                section(tier.heading, count: tier.notes.count, key: "shared \(tier.sharedCount)",
                        rows: tier.notes.map { shared in
                            (id: shared.id.description, title: shared.title, date: shared.date, open: { open(shared.noteID) })
                        })
            }
            ForEach(related.links.groups) { group in
                section(RelatedLabels.capitalized(RelatedNotes.phrase(for: group, ownType: connections.ownType)),
                        count: group.backlinks.count, key: "links \(group.relation.label)",
                        rows: group.backlinks.map { backlink in
                            (id: backlink.id.description, title: backlink.title, date: backlink.date,
                             open: { connections.open(backlink, inPane: paneID) })
                        })
            }
            if !connections.mentions.isEmpty {
                section("Unlinked mentions", count: connections.mentions.count, key: "mentions",
                        rows: connections.mentions.map { mention in
                            (id: mention.id.description, title: mention.title, date: nil,
                             open: { model.open(mention.noteID, revealing: mention.range) })
                        }, link: { id in
                            if let mention = connections.mentions.first(where: { $0.id.description == id }) { connections.link(mention) }
                        })
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Sections

    @ViewBuilder
    private func lastTime(_ last: RecallFindings.LastTime) -> some View {
        let summary = connections.lastSummary?.points ?? []
        let found = last.highlights.lines.filter { line in
            !summary.contains { $0.location == line.range.location }
        }
        VStack(alignment: .leading, spacing: 6) {
            heading(last.heading)
                .task(id: last.text) { await connections.summariseLastTime() }
            if connections.isSummarising {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Summarising…")
                }
                .foregroundStyle(.secondary)
            }
            if !summary.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("Summary", systemImage: "apple.intelligence")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.tint)
                    ForEach(summary, id: \.id) { point in
                        lineButton(point.text, context: showsSources ? point.source : nil) {
                            if let range = point.range { model.open(last.id, revealing: range) } else { open(last.id) }
                        }
                    }
                    Button(showsSources ? "Hide the lines it used" : "Show the lines it used") { showsSources.toggle() }
                        .buttonStyle(.link)
                        .font(.caption)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.07)))
            }
            let all = showingAll.contains("last time")
            ForEach(all ? found : Array(found.prefix(rowsShown(of: found.count, limit: Self.shown))), id: \.id) { line in
                lineButton(line.text, context: RelatedLabels.label(line.kind)) { model.open(last.id, revealing: line.range) }
            }
            showAll("last time", count: found.count)
            if summary.isEmpty, found.isEmpty, !connections.isSummarising {
                Button("Open it") { open(last.id) }
                    .buttonStyle(.link)
            }
        }
    }

    private var stillOpen: some View {
        let weekly = connections.weeklyOpen.map { found in
            let week = model.note(found.item.noteID)?.title ?? "Weekly note"
            return (id: found.id, text: found.item.text, from: week,
                    open: { model.open(found.item.noteID, revealing: found.item.range) })
        }
        let meetings = connections.stillOpen.map { carried in
            let from = model.note(carried.noteID).flatMap { note in Recall.day(note.name).map { "From " + Recall.shown(day: $0) } ?? note.title } ?? ""
            return (id: carried.id, text: carried.line.text, from: RelatedLabels.from(from, carried.line.kind) ?? "",
                    open: { model.open(carried.noteID, revealing: carried.line.range) })
        }
        return openLines("Still open", key: "still open", items: weekly + meetings)
    }

    /// Things to do from other notes under a heading, each with where it's from.
    private func openLines(_ title: String, key: String, items: [(id: String, text: String, from: String, open: () -> Void)]) -> some View {
        let all = showingAll.contains(key)
        return VStack(alignment: .leading, spacing: 6) {
            heading(title, count: items.count)
            ForEach(all ? items : Array(items.prefix(rowsShown(of: items.count, limit: Self.shown))), id: \.id) { item in
                Button(action: item.open) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "circle")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(RelatedLabels.shown(item.text)).lineLimit(3)
                            Text(item.from)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .withoutFocusRing()
                .help("Open the note at this line")
            }
            showAll(key, count: items.count)
        }
    }

    /// Notes under a heading, one line each: the title, its date at the right; and below, why
    /// it's there, for those (by ID) whose heading doesn't say.
    private func section(_ title: String, count: Int, key: String, why: [String: String] = [:],
                         rows: [(id: String, title: String, date: Date?, open: () -> Void)], link: ((String) -> Void)? = nil) -> some View {
        let all = showingAll.contains(key)
        return VStack(alignment: .leading, spacing: 2) {
            heading(title, count: count)
                .padding(.bottom, 2)
            ForEach(all ? rows : Array(rows.prefix(rowsShown(of: rows.count, limit: Self.shown))), id: \.id) { row in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                Button(action: row.open) {
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(row.title)
                                .lineLimit(1)
                                .truncationMode(.tail)
                            Spacer(minLength: 4)
                            if let date = row.date {
                                Text(date, format: Self.dateFormat(date))
                                    .font(.caption)
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                                    .fixedSize()
                            }
                        }
                        if let why = why[row.id] {
                            Text(why)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                                .padding(.bottom, 3)
                        }
                    }
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .withoutFocusRing()
                .help("Open “\(row.title)” (⌘-click: in a new tab)")
                    if let link {
                        Button("Link") { link(row.id) }
                            .buttonStyle(.link)
                            .font(.caption)
                            .withoutFocusRing()
                            .help("Turn this mention into a link")
                    }
                }
            }
            showAll(key, count: rows.count)
        }
    }

    // MARK: Pieces

    private func heading(_ title: String, count: Int? = nil) -> some View {
        Text(count.map { "\(title) · \($0.formatted())" } ?? title)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .lineLimit(2)
    }

    private func lineButton(_ text: String, context: String?, open: @escaping () -> Void) -> some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 1) {
                Text(RelatedLabels.shown(text)).lineLimit(4)
                if let context, !context.isEmpty {
                    Text(context)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .withoutFocusRing()
        .help("Open the note at this line")
    }

    @ViewBuilder
    private func showAll(_ key: String, count: Int) -> some View {
        if count > rowsShown(of: count, limit: Self.shown) {
            let all = showingAll.contains(key)
            Button(all ? "Show fewer" : "Show all \(count.formatted())") {
                if all { showingAll.remove(key) } else { showingAll.insert(key) }
            }
            .buttonStyle(.link)
            .font(.caption)
        }
    }

    private func open(_ id: Note.ID) {
        model.open(id, inPane: paneID, as: NSEvent.modifierFlags.contains(.command) ? .newTab : .here)
    }

    /// "4 Dec", or with the year for an earlier year: "4 Dec 2024".
    static func dateFormat(_ date: Date) -> Date.FormatStyle {
        Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year)
            ? .dateTime.day().month(.abbreviated) : .dateTime.day().month(.abbreviated).year()
    }
}

/// Glass on macOS 26, a material before: behind the word count.
struct LinksGlass<S: Shape>: ViewModifier {
    let shape: S
    let isInteractive: Bool

    func body(content: Content) -> some View {
        if #available(macOS 26, *) {
            content.glassEffect(isInteractive ? .regular.interactive() : .regular, in: shape)
        } else {
            content.background(.regularMaterial, in: shape)
                .shadow(color: .black.opacity(isInteractive ? 0 : 0.15), radius: 12, y: 4)
        }
    }
}

private extension View {
    /// No focus ring, from macOS 14 (before that, buttons in a panel like this don't show one).
    @ViewBuilder func withoutFocusRing() -> some View {
        if #available(macOS 14, *) { focusEffectDisabled() } else { self }
    }
}
