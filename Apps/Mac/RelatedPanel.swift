import Combine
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
    /// The type the list is narrowed to, if any.
    @Published var type: String? { didSet { if type != oldValue { rebuild() } } }
    /// The list, narrowed to `type`.
    @Published private(set) var related = RelatedNotes.empty
    /// The line under the note's properties that opens the list, nil with nothing to show.
    @Published private(set) var readout: String?
    /// Whether what's shared leads the readout (it has an icon to say so).
    @Published private(set) var readoutIsRecall = false
    /// Links and unlinked mentions together.
    var count: Int { backlinks.count + mentions.count }
    let note: Note
    /// The newest earlier note with the same people (last time), and what's worth seeing again
    /// in it (see `RecallHighlights`): nil by topics, or with no earlier note.
    @Published private(set) var lastTime: LastTime?
    /// Unticked to-dos across the earlier notes with the same people, newest first.
    @Published private(set) var stillOpen: [RecallHighlights.Carried] = []
    /// Unticked to-dos in the weekly notes naming the note's people or topics (see `WeeklyTodos`).
    @Published private(set) var weeklyOpen: [WeeklyTodos.Found] = []
    var openCount: Int { stillOpen.count + weeklyOpen.count }
    /// What a weekly note or a draft shows (see `WeekRecall`, `DraftRecall`).
    @Published private(set) var groups: [RecallGroup] = []
    /// Those, as the readout says them.
    private var groupsReadout: String?
    /// Nothing at all to show for the note, now it's been asked.
    var isEmpty: Bool { isLoaded && related.isEmpty && mentions.isEmpty && lastTime == nil && groups.isEmpty }

    struct LastTime: Equatable {
        let id: Note.ID
        let day: String?
        let highlights: RecallHighlights
        /// Its text, to summarise.
        let text: String
        /// Whether it's the same meeting (by title or people), so truly last time; else only
        /// the earlier note most like this one, called by its title.
        let isSameMeeting: Bool
        /// Its title without its day.
        let title: String

        /// "Last time · 14 December", or "Steering group · 18 September".
        var heading: String {
            (isSameMeeting ? "Last time" : title) + (day.map { " · " + Recall.shown(day: $0) } ?? "")
        }

        /// In the line under the properties: "Last time 14 December", "Before: Steering group, 18 September".
        var readout: String {
            let when = day.map { Recall.shown(day: $0) }
            return isSameMeeting ? "Last time" + (when.map { " " + $0 } ?? "") : "Before: " + title + (when.map { ", " + $0 } ?? "")
        }
    }

    /// Apple Intelligence's summary of last time, once asked for (see `summariseLastTime()`).
    @Published private(set) var lastSummary: RecallSummary?
    /// Last time, as the readout says it.
    private var lastTimeReadout: String?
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

    /// How many earlier notes are read for what's still open: the newest.
    static let notesReadForOpen = 20

    /// Whether it has been asked once, so the panel can say "Nothing related" rather than nothing.
    @Published private(set) var isLoaded = false
    /// Whether there's anything for the margin, for the page laid out around it.
    let marginContent = MarginContent()
    /// What it shares, as its frontmatter says (see `take(_:name:)`), and its own type.
    private(set) var recall: Recall?
    /// How last time is chosen, as its frontmatter says.
    private var lastTimeRule: RecallLastTime?
    /// The week it's the note of, or the draft it is, if either.
    private var week: WeekRecall?
    private(set) var draft: DraftRecall?
    private(set) var ownType: String?
    /// What the recall's query found, newest first, and their values.
    private var sharedIDs: [Note.ID] = []
    private var sharedValues: [Note.ID: [String: [String]]] = [:]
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
        let week = WeekRecall(frontmatter: frontmatter, name: name, typeProperty: typeProperty)
        let draft = DraftRecall(frontmatter: frontmatter, name: name, typeProperty: typeProperty)
        // A draft has its own groups, by kind, in place of everything on its topics in one.
        let recall = draft == nil ? model.store.recall(of: frontmatter, name: name) : nil
        let lastTimeRule = draft == nil ? model.store.lastTime(of: frontmatter, name: name) : nil
        let ownType = frontmatter?.properties.first { $0.key.caseInsensitiveCompare(typeProperty) == .orderedSame }?
            .values.first?.trimmingCharacters(in: .whitespaces)
        let typeChanged = ownType != self.ownType
        self.ownType = ownType?.isEmpty == false ? ownType : nil
        if recall != self.recall || lastTimeRule != self.lastTimeRule || week != self.week || draft != self.draft {
            self.week = week
            self.draft = draft
            self.recall = recall
            self.lastTimeRule = lastTimeRule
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
            let note = self.note
            let typeProperty = model.store.kinds.property
            let backlinks = (try? await index.backlinks(to: note, notes: notes, typeProperty: typeProperty)) ?? []
            let mentions = (try? await index.unlinkedMentions(of: note, notes: notes)) ?? []
            var sharedIDs: [Note.ID] = []
            var sharedValues: [Note.ID: [String: [String]]] = [:]
            if let recall = self.recall {
                sharedIDs = ((try? await index.notes(matching: recall.query)) ?? []).filter { $0 != note.id }
                // Room for the ones left out as links, with `placement` `.links`.
                let ranked = Array(sharedIDs.prefix(RelatedNotes.sharedLimit + backlinks.count))
                sharedValues = (try? await index.propertyValues(RecallDetails.keys(for: recall, typeProperty: typeProperty), of: ranked)) ?? [:]
            }
            // Last time: the earlier note most like this one (see `RecallLastTime`), and its
            // useful lines, read from its file (off the main thread).
            var lastTime: LastTime?
            if let rule = self.lastTimeRule {
                var ids: [Note.ID] = []
                if let query = rule.query { ids = Array(((try? await index.notes(matching: query)) ?? []).prefix(RecallLastTime.weighed)) }
                let found = Set(ids)
                // Those with the same title, sharing nothing it says.
                ids += await Task.detached(priority: .userInitiated) {
                    notes.filter { $0.id != note.id && !found.contains($0.id) && rule.mayHaveSameTitle($0.name) }.map(\.id)
                }.value
                ids.removeAll { $0 == note.id }
                let values = (try? await index.propertyValues(rule.keys, of: ids)) ?? [:]
                if let (best, isSame) = rule.pick(among: ids, name: { model.note($0)?.name }, values: values),
                   let bestNote = model.note(best) {
                    let url = bestNote.url
                    let text = await Task.detached(priority: .userInitiated) { try? NoteReader.read(contentsOf: url) }.value
                    if let text {
                        let day = values[best]?["date"]?.lazy.compactMap(Recall.day).first ?? model.note(best).flatMap { Recall.day($0.name) }
                        let title = RecallLastTime.shownTitle(of: bestNote.title)
                        lastTime = LastTime(id: best, day: day, highlights: RecallHighlights(text: text), text: text,
                                            isSameMeeting: isSame, title: title.isEmpty ? bestNote.title : title)
                    }
                }
            }
            // By people: what's still open in the earlier meetings with them.
            var stillOpen: [RecallHighlights.Carried] = []
            if self.recall?.basis == .people, !sharedIDs.isEmpty {
                let files = sharedIDs.prefix(Self.notesReadForOpen).compactMap { id in model.note(id).map { (id, $0.url) } }
                let texts = await Task.detached(priority: .userInitiated) {
                    files.compactMap { id, url in (try? NoteReader.read(contentsOf: url)).map { (id: id, text: $0) } }
                }.value
                stillOpen = RecallHighlights.stillOpen(in: texts)
            }
            // What's still open in the weekly notes about its people or topics.
            var weeklyOpen: [WeeklyTodos.Found] = []
            if let recall = self.recall {
                let typed = Set((try? await index.notes(matching: NoteQuery([.property(typeProperty, .equals(WeeklyTodos.type))]))) ?? [])
                let weeks = WeeklyTodos.newestFirst(notes.filter { $0.id != note.id && (typed.contains($0.id) || WeeklyTodos.isWeekly(name: $0.name)) }
                    .map { (id: $0.id, name: $0.name, modified: $0.modified) })
                let files = weeks.prefix(WeeklyTodos.weeksRead).compactMap { id in model.note(id).map { (id, $0.url) } }
                let people = recall.basis == .people ? recall.names : []
                let topics = recall.basis == .topics ? recall.names : []
                weeklyOpen = await Task.detached(priority: .userInitiated) {
                    let texts = files.compactMap { id, url in (try? NoteReader.read(contentsOf: url)).map { (id: id, text: $0) } }
                    return WeeklyTodos.about(WeeklyTodos.open(in: texts), people: people, topics: topics)
                }.value
            }
            var groups: [RecallGroup] = []
            let asked = Date()
            if let week = self.week {
                groups = await self.groups(for: week, model: model, index: index)
            } else if let draft = self.draft {
                groups = await self.groups(for: draft, model: model, index: index)
            }
            let groupsReadout = groups.isEmpty ? nil : groups.map(\.counted).joined(separator: " · ")
            guard !Task.isCancelled else { return }
            if self.week != nil || self.draft != nil {
                Trace.mark("groups \(note.name) in \(Int(Date().timeIntervalSince(asked) * 1000)) ms: \(groupsReadout ?? "none")" + groups.map { group in
                    "\n    \(group.title): " + group.rows.prefix(6).map { $0.line?.text ?? "\($0.noteID) [\($0.why ?? "")]" }.joined(separator: " | ")
                }.joined())
            }
            if groups != self.groups { self.groups = groups }
            self.groupsReadout = groupsReadout
            if weeklyOpen != self.weeklyOpen { self.weeklyOpen = weeklyOpen }
            if lastTime != self.lastTime {
                if lastTime?.text != self.lastTime?.text { lastSummary = lastTime.flatMap { RecallSummaries.shared.saved(for: $0.text) } }
                self.lastTime = lastTime
            }
            self.lastTimeReadout = lastTime?.readout
            if stillOpen != self.stillOpen { self.stillOpen = stillOpen }
            self.backlinks = backlinks
            self.mentions = mentions
            self.sharedIDs = sharedIDs
            self.sharedValues = sharedValues
            self.isLoaded = true
            self.rebuild()
        }
    }

    /// What a weekly note shows: the weeks before it and its week's meetings, read from their files.
    private func groups(for recall: WeekRecall, model: VaultModel, index: SearchIndex) async -> [RecallGroup] {
        let note = self.note, notes = model.notes, week = recall.week
        let typeProperty = model.store.kinds.property
        let weekly = Set((try? await index.notes(matching: NoteQuery([.property(typeProperty, .equals(WeeklyTodos.type))]))) ?? [])
        let before = recall.before(notes.filter { $0.id != note.id && weekly.contains($0.id) }.map { (id: $0.id, name: $0.name) })
            .prefix(WeeklyTodos.weeksRead).compactMap { id in model.note(id).map { (id, $0.url) } }
        // By `date`, else the day the name starts with.
        let dated = (try? await index.notes(matching: NoteQuery([.property("date", .greaterOrEqual(week.monday)), .property("date", .less(week.next))]))) ?? []
        let near = Set(dated).union(notes.lazy.filter { Recall.day($0.name).map(week.contains) ?? false }.map(\.id))
        let values = (try? await index.propertyValues(["date", typeProperty], of: Array(near))) ?? [:]
        let meetings = near.compactMap { id -> (Note, String)? in
            guard let found = model.note(id), let row = values[id],
                  row[typeProperty.lowercased()]?.first?.caseInsensitiveCompare(WeekRecall.meetingType) == .orderedSame,
                  let day = row["date"]?.lazy.compactMap(Recall.day).first ?? Recall.day(found.name), week.contains(day) else { return nil }
            return (found, day)
        }.sorted { ($0.1, $0.0.name) < ($1.1, $1.0.name) }
        return await Task.detached(priority: .userInitiated) {
            guard let text = try? NoteReader.read(contentsOf: note.url) else { return [] }
            return WeekRecall.groups(
                text: text,
                before: before.compactMap { id, url in (try? NoteReader.read(contentsOf: url)).map { (id: id, text: $0) } },
                meetings: meetings.compactMap { found, day in
                    (try? NoteReader.read(contentsOf: found.url)).map { (id: found.id, name: found.name, day: day, text: $0) }
                })
        }.value
    }

    /// What a draft shows: the sources and notes directly related to it, each with why.
    private func groups(for draft: DraftRecall, model: VaultModel, index: SearchIndex) async -> [RecallGroup] {
        let note = self.note, typeProperty = model.store.kinds.property.lowercased()
        let text = await Task.detached(priority: .userInitiated) { try? NoteReader.read(contentsOf: note.url) }.value
        guard let text else { return [] }
        let body = (text as NSString).substring(from: RecallHighlights.bodyStart(of: text))
        let close = (try? await index.closest(to: body, of: note.id)) ?? []
        let reads = model.store.kinds.kinds.filter { $0.read != nil }
        let sourceTypes = Set(reads.map { $0.name.lowercased() })
        let readProperties = Set(reads.compactMap { $0.read?.lowercased() })
        let values = (try? await index.propertyValues(named: [typeProperty, "status", "topics", "date"] + readProperties)) ?? [:]
        // One close to it may have no properties at all.
        let named = Set(values.keys).union(close.map(\.id)).compactMap { id in model.note(id).map { (note: $0, row: values[id] ?? [:]) } }
        return await Task.detached(priority: .userInitiated) {
            let candidates = named.map { found, row in
                DraftRecall.Candidate(id: found.id, name: found.name, type: row[typeProperty]?.first ?? "", status: row["status"]?.first ?? "",
                                      topics: (row["topics"] ?? []).compactMap(Recall.personName),
                                      day: row["date"]?.lazy.compactMap(Recall.day).first ?? Recall.day(found.name),
                                      read: readProperties.lazy.flatMap { row[$0] ?? [] }.compactMap(Recall.day).first)
            }
            return draft.groups(id: note.id, candidates: candidates, close: close, links: WeekRecall.links(in: text), sourceTypes: sourceTypes)
        }.value
    }

    /// Ranks and groups what was found (quick: no lookups).
    private func rebuild() {
        guard let model else { return }
        let make = { [note, recall, sharedIDs, sharedValues, backlinks, placement] (type: String?) in
            RelatedNotes(noteID: note.id, recall: recall, sharedIDs: sharedIDs, values: sharedValues,
                         title: { model.note($0)?.title }, name: { model.note($0)?.name },
                         typeProperty: model.store.kinds.property, backlinks: backlinks, type: type, placement: placement)
        }
        let all = make(nil)
        if let type, !all.types.contains(where: { $0.type.caseInsensitiveCompare(type) == .orderedSame }) {
            self.type = nil // Rebuilds again.
            return
        }
        let related = type == nil ? all : make(type)
        if related != self.related { self.related = related }
        // "Last time 14 December · 4 earlier meetings · 2 still open".
        var readout = all.readout(ownType: ownType, unlinkedMentions: mentions.count, showsLastDay: lastTimeReadout == nil)
        if let last = lastTimeReadout {
            readout = ([last] + (readout.map { [$0] } ?? [])).joined(separator: " · ")
        }
        if let groupsReadout { readout = groupsReadout }
        if let shown = readout, openCount > 0 { readout = shown + " · \(openCount.formatted()) still open" }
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
        mentions.removeAll { $0.id == mention.id }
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
        case .shared: "As part of topics"
        case .links: "As part of backlinks"
        }
    }
}

/// Where the related notes show, chosen in Settings › Notes.
enum LinksPlacement: String, CaseIterable, Identifiable {
    /// In the margin beside the text, where a side of the window has room for it (see
    /// `Widths.marginFits`); where it hasn't, in a panel sliding up over the note's bottom,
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
    /// Whether the panel is open, in every window, until closed.
    static let sidePanelKey = "showsLinksPanel"
    static let sidePanelWidthKey = "linksPanelWidth"
    /// The sliding panel's height, as last dragged.
    static let stripHeightKey = "linksStripHeight"
    static let defaultStripHeight: Double = 360
    /// How far the word count sits in from the note's edges, and how much room the note leaves
    /// below its text for it.
    static let inset: CGFloat = 14
    static let roomBelowText: CGFloat = 36 + inset * 2
}

// MARK: The readout

/// A bookmarked note says so, as a line like the properties' and the links': a filled bookmark
/// in the icon column, then "Bookmarked". Its menu removes the bookmark.
struct BookmarkReadout: View {
    @ObservedObject var store: VaultStore
    let note: Note.ID
    /// Alone under the title, not in the properties: spaced as they'd be.
    var standalone = false

    var body: some View {
        if store.isBookmarked(note) {
            HStack(spacing: 4) {
                Image(systemName: "bookmark.fill")
                    .font(.caption)
                    .frame(width: PropertiesStrip.chevronWidth)
                Text("Bookmarked")
                    .lineLimit(1)
            }
            .foregroundStyle(.secondary)
            .contentShape(Rectangle())
            .contextMenu {
                Button("Remove Bookmark") { store.toggleBookmark(note) }
            }
            .accessibilityElement(children: .combine)
            .modifier(RelatedReadout.Standalone(isOn: standalone, columnWidth: store.textColumnWidth))
        }
    }
}

/// Under a note's properties (or its title, without any), what's related to it: "4 earlier
/// meetings · last on 21 October", "23 notes on Org design", or with nothing shared, "12 links
/// (articles by this person, mentions, and meetings with this person)". Clicking it opens the
/// panel, or closes it. Nothing while there's nothing, or while the index is being asked.
struct RelatedReadout: View {
    @ObservedObject var connections: Connections
    @ObservedObject var model: VaultModel
    let paneID: VaultModel.NotePane.ID
    /// Alone under the title, not in the properties: spaced as they'd be.
    var standalone = false
    @AppStorage(LinksPlacement.key) private var placement = LinksPlacement.defaultValue
    @Environment(\.marginFits) private var marginFits

    var body: some View {
        if placement != .off, let readout = connections.readout, marginFits {
            // Showing or hiding the margin beside.
            let isShown = model.store.showsMargin
            Button {
                model.store.showsMargin.toggle()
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
        } else if placement != .off, let readout = connections.readout {
            let isOpen = model.isLinksPanelOpen(paneID)
            Button {
                withAnimation(RelatedPanel.animation) { model.setLinksPanelOpen(!isOpen, for: paneID) }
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
            .help(isOpen ? "Hide related notes" : "Show related notes")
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
                    .padding(.bottom, 12)
                    .padding(.leading, 5)
                    .frame(maxWidth: columnWidth, alignment: .leading)
                    .padding(.horizontal, 28)
                    .frame(maxWidth: .infinity)
            } else {
                content
            }
        }
    }
}

// MARK: The list

/// The notes related to one: first those sharing its topics or people, most shared first,
/// newest first in each; then those linking to it, grouped by what they are to it (articles by
/// this person, meetings with them…), newest first; then mentions that aren't links yet. Each
/// group folds.
struct RelatedList: View {
    @ObservedObject var connections: Connections
    let paneID: VaultModel.NotePane.ID
    /// Whether the type chips are in the list (at the side), not beside the panel's title.
    var showsChips = false
    @EnvironmentObject private var model: VaultModel
    @State private var folded: Set<String> = []
    /// Groups showing every line, not only the first few.
    @State private var showingAll: Set<String> = []
    /// Whether the summary shows the line each point came from.
    @State private var showsSources = false

    /// How many lines a group of last time's or still open shows before "Show all".
    static let linesShown = 4

    var body: some View {
        let related = connections.related
        let ownType = connections.ownType
        LazyVStack(alignment: .leading, spacing: 1) {
            if showsChips, !related.types.isEmpty {
                TypeChips(types: related.types, selection: $connections.type)
                    .padding(.horizontal, 8)
                    .padding(.bottom, 6)
            }
            if connections.type == nil {
                if let last = connections.lastTime {
                    let title = last.heading
                    let summary = (connections.lastSummary?.points ?? []).map { point in
                        (id: "summary " + point.id, text: point.text, context: point.source,
                         open: { if let range = point.range { model.open(last.id, revealing: range) } else { open(last.id) } })
                    }
                    let found = last.highlights.lines.filter { line in
                        // Not again, when the summary has it.
                        !(connections.lastSummary?.points.contains { $0.location == line.range.location } ?? false)
                    }.map { line in
                        (id: line.id.description, text: line.text, context: Self.label(line.kind),
                         open: { model.open(last.id, revealing: line.range) })
                    }
                    if !summary.isEmpty || !found.isEmpty || connections.isSummarising {
                        lines(title, key: "last time", items: found, summary: summary, isSummarising: connections.isSummarising)
                    } else {
                        Color.clear.frame(height: 0)
                            .task(id: last.text) { await connections.summariseLastTime() }
                    }
                }
                if connections.openCount > 0 {
                    // The weekly notes' first: that's where to-dos are kept.
                    let weekly = connections.weeklyOpen.map { found in
                        let week = model.note(found.item.noteID)?.title ?? "Weekly note"
                        let from = week + (found.match == .firstName ? " · by first name" : "")
                        return (id: found.id, text: found.item.text, context: Optional(from),
                                open: { model.open(found.item.noteID, revealing: found.item.range) })
                    }
                    let meetings = connections.stillOpen.map { carried in
                        let from = model.note(carried.noteID).flatMap { note in Recall.day(note.name).map { "From " + Recall.shown(day: $0) } ?? "From " + note.title }
                        return (id: carried.id, text: carried.line.text, context: Self.from(from, carried.line.kind),
                                open: { model.open(carried.noteID, revealing: carried.line.range) })
                    }
                    lines("Still open", key: "still open", items: weekly + meetings)
                }
            }
            if connections.type == nil {
                ForEach(connections.groups) { group in
                    lines(group.title, key: group.title, items: group.rows.map { row in
                        let title = model.note(row.noteID)?.title ?? row.noteID
                        let day = row.day.map { Recall.shown(day: $0) }
                        return (id: row.id, text: row.line?.text ?? title,
                                context: row.line.map { Self.from(title, $0.kind) } ?? [day, row.why].compactMap { $0 }.joined(separator: " · "),
                                open: { if let line = row.line { model.open(row.noteID, revealing: line.range) } else { open(row.noteID) } })
                    })
                }
            }
            ForEach(related.tiers) { tier in
                let key = "shared \(tier.sharedCount)"
                heading(tier.heading, count: tier.notes.count, key: key)
                if !folded.contains(key) {
                    // Which of them, unless it's all or there's only one.
                    let showsNames = tier.sharedCount < (related.recall?.names.count ?? 0)
                    ForEach(tier.notes) { shared in
                        ConnectionRow(title: shared.title, type: connections.type == nil ? shared.type : nil, date: shared.date,
                                      context: showsNames ? shared.names.joined(separator: " · ") : nil) {
                            open(shared.noteID)
                        }
                    }
                }
            }
            if related.sharedBeyondLimit > 0 {
                Text("And \(related.sharedBeyondLimit.formatted()) more, sharing less")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
            }
            ForEach(related.links.groups) { group in
                let key = "links \(group.relation.label)"
                heading(Self.capitalized(RelatedNotes.phrase(for: group, ownType: ownType)),
                        count: group.backlinks.count, key: key)
                if !folded.contains(key) {
                    ForEach(group.backlinks) { backlink in
                        ConnectionRow(title: backlink.title, type: connections.type == nil ? backlink.type : nil, date: backlink.date,
                                      context: group.relation == .mentioned ? backlink.context : nil) {
                            connections.open(backlink, inPane: paneID)
                        }
                    }
                }
            }
            if connections.type == nil, !connections.mentions.isEmpty {
                heading("Unlinked mentions", count: connections.mentions.count, key: "mentions")
                if !folded.contains("mentions") {
                    ForEach(connections.mentions) { mention in
                        ConnectionRow(title: mention.title, context: mention.context, onOpen: {
                            model.open(mention.noteID, revealing: mention.range)
                        }, onLink: { connections.link(mention) })
                    }
                }
            }
        }
        .padding(.horizontal, 8)
        .padding(.bottom, 10)
    }

    private func open(_ id: Note.ID) {
        model.open(id, inPane: paneID, as: NSEvent.modifierFlags.contains(.command) ? .newTab : .here)
    }

    /// Lines from earlier notes under a heading: the first few, then "Show all". Each opens its
    /// note at the line.
    @ViewBuilder
    private func lines(_ title: String, key: String, items: [(id: String, text: String, context: String?, open: () -> Void)],
                       summary: [(id: String, text: String, context: String?, open: () -> Void)] = [],
                       isSummarising: Bool = false) -> some View {
        heading(title, count: summary.count + items.count, key: key)
            .task(id: title) { if key == "last time" { await connections.summariseLastTime() } }
        if !folded.contains(key) {
            if isSummarising {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("Summarising…")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            }
            if !summary.isEmpty {
                // Apple Intelligence's: tinted and marked, each with the line it came from.
                VStack(alignment: .leading, spacing: 1) {
                    Label("Summary", systemImage: "apple.intelligence")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.tint)
                        .padding(.horizontal, 8)
                        .padding(.top, 4)
                    ForEach(summary, id: \.id) { point in
                        ConnectionRow(title: point.text, context: showsSources ? point.context : nil, isLine: true, onOpen: point.open)
                    }
                    Button(showsSources ? "Hide the lines it used" : "Show the lines it used") { showsSources.toggle() }
                        .buttonStyle(.link)
                        .font(.callout)
                        .padding(.horizontal, 8)
                        .padding(.bottom, 4)
                }
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.accentColor.opacity(0.07)))
                .padding(.bottom, 4)
            }
            let all = showingAll.contains(key)
            ForEach(all ? items : Array(items.prefix(Self.linesShown)), id: \.id) { item in
                ConnectionRow(title: item.text, context: item.context, isLine: true, onOpen: item.open)
            }
            if items.count > Self.linesShown {
                Button(all ? "Show fewer" : "Show all \(items.count.formatted())") {
                    if all { showingAll.remove(key) } else { showingAll.insert(key) }
                }
                .buttonStyle(.link)
                .font(.callout)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
            }
        }
    }

    /// What a line is, under it: decisions and to-dos say so; lines under a next-steps heading
    /// need nothing.
    static func label(_ kind: RecallHighlights.Kind) -> String? {
        switch kind {
        case .open, .marked: "To do"
        case .question: "Question"
        case .inProgress: "In progress"
        case .decision: "Decided"
        case .action: nil
        }
    }

    /// Where an open item is from, and what it is if not a to-do: "From 3 December · Question".
    static func from(_ from: String?, _ kind: RecallHighlights.Kind) -> String? {
        let what = kind == .question || kind == .inProgress ? label(kind) : nil
        let parts = [from, what].compactMap { $0 }.filter { !$0.isEmpty }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func capitalized(_ text: String) -> String { text.prefix(1).uppercased() + text.dropFirst() }

    /// A group's heading, bold and as big as the panel's title, folding it on a click.
    private func heading(_ title: String, count: Int, key: String) -> some View {
        let isFolded = folded.contains(key)
        return Button {
            if isFolded { folded.remove(key) } else { folded.insert(key) }
        } label: {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Text(count.formatted())
                    .font(.callout)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.tertiary)
                    .rotationEffect(.degrees(isFolded ? -90 : 0))
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.top, 12)
            .padding(.bottom, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .withoutFocusRing()
        .help(isFolded ? "Show these" : "Hide these")
    }
}

/// The types among a note's related notes, with how many of each, to narrow them to one; All
/// first. They wrap onto as many lines as they need.
struct TypeChips: View {
    let types: [(type: String, count: Int)]
    @Binding var selection: String?

    var body: some View {
        FlowLayout(spacing: 5) {
            chip("All", count: nil, isOn: selection == nil) { selection = nil }
            ForEach(types, id: \.type) { item in
                chip(item.type, count: item.count, isOn: selection?.caseInsensitiveCompare(item.type) == .orderedSame) {
                    selection = selection?.caseInsensitiveCompare(item.type) == .orderedSame ? nil : item.type
                }
            }
        }
    }

    private func chip(_ title: String, count: Int?, isOn: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Text(title)
                if let count { Text("\(count)").monospacedDigit().foregroundStyle(isOn ? .primary : .secondary) }
            }
            .font(.caption)
            .padding(.horizontal, 8)
            .frame(height: 22)
            .background(Capsule().fill(isOn ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.06)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .withoutFocusRing()
    }
}

/// Lays its views out in rows, wrapping to the next row when one is full.
private struct FlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let rows = rows(width: proposal.width ?? .infinity, subviews: subviews)
        let width = rows.map { $0.last.map { $0.x + $0.size.width } ?? 0 }.max() ?? 0
        let height = rows.last.flatMap { row in row.map { $0.y + $0.size.height }.max() } ?? 0
        return CGSize(width: min(proposal.width ?? width, width), height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for row in rows(width: bounds.width, subviews: subviews) {
            for item in row {
                subviews[item.index].place(at: CGPoint(x: bounds.minX + item.x, y: bounds.minY + item.y), proposal: ProposedViewSize(item.size))
            }
        }
    }

    private func rows(width: CGFloat, subviews: Subviews) -> [[(index: Int, x: CGFloat, y: CGFloat, size: CGSize)]] {
        var rows: [[(index: Int, x: CGFloat, y: CGFloat, size: CGSize)]] = [[]]
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0
        for (index, subview) in subviews.enumerated() {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
                rows.append([])
            }
            rows[rows.count - 1].append((index, x, y, size))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return rows
    }
}

// MARK: The panels

enum RelatedPanel {
    static let animation = Animation.spring(duration: 0.3, bounce: 0)
    static let title = "Related notes"
    static let empty = "Nothing related to this note yet."
}

/// A one-pixel line in the separator colour, as under the window's bars (a `Divider` is a
/// point, so darker).
private struct Hairline: View {
    @Environment(\.displayScale) private var displayScale
    var body: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(height: 1 / max(displayScale, 1))
            .frame(maxWidth: .infinity)
    }
}

/// The list scrolling under a header that gets a hairline once it has: the list's top is
/// tracked in the scroll view's space.
private struct ScrollingList<Content: View>: View {
    @Binding var isScrolled: Bool
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                GeometryReader { geometry in
                    Color.clear.preference(key: ScrolledKey.self, value: geometry.frame(in: .named("related")).minY < -1)
                }
                .frame(height: 0)
                content
            }
        }
        .coordinateSpace(name: "related")
        .onPreferenceChange(ScrolledKey.self) { isScrolled = $0 }
    }

}

private struct ScrolledKey: PreferenceKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// The panel sliding up over the note's bottom, across its width, the list no wider than the
/// note's text and lined up with it. The note above scrolls as ever (and has room at its end
/// to scroll clear of it). Its top edge drags to make it taller or shorter. It stays open from
/// note to note until closed: the close button, Escape or the readout.
struct RelatedSlideUp: View {
    @ObservedObject var connections: Connections
    let paneID: VaultModel.NotePane.ID
    @EnvironmentObject private var model: VaultModel
    @Environment(\.topBarCover) private var topBarCover
    @AppStorage(LinksPlacement.stripHeightKey) private var storedHeight = LinksPlacement.defaultStripHeight
    @State private var dragHeight: CGFloat?
    @State private var dragStart: CGFloat?
    @State private var isScrolled = false
    /// Whether it's there at all (also while sliding away), and whether it's up. It slides as
    /// one, by its own animation: opened from the note's header (a view of its own, which
    /// doesn't animate), a transition moved only the list, and nothing moved on the way out.
    @State private var isPresent = false
    @State private var isUp = false

    var body: some View {
        GeometryReader { geometry in
            let room = Self.room(in: geometry.size.height, topBarCover: topBarCover)
            let height = min(dragHeight ?? CGFloat(storedHeight), room)
            ZStack(alignment: .bottom) {
                if isPresent {
                    panel(height: height, room: room)
                        // A tab let go over the panel goes nowhere, not to the note beneath.
                        .background { if isUp { TabDropArea.blocking } }
                        .offset(y: isUp ? 0 : height + 2)
                        .allowsHitTesting(isUp)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .clipped()
        }
        // Open already, from note to note: there at once.
        .onAppear {
            isPresent = wantsOpen
            isUp = wantsOpen
            #if DEBUG
            if UserDefaults.standard.bool(forKey: "PointShowLinks") { model.setLinksPanelOpen(true, for: paneID) }
            #endif
        }
        .onChange(of: wantsOpen) { open in
            if open {
                isPresent = true
                // Laid out below first, then up.
                DispatchQueue.main.async { withAnimation(RelatedPanel.animation) { isUp = true } }
            } else {
                withAnimation(RelatedPanel.animation) { isUp = false }
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { if !wantsOpen { isPresent = false } }
            }
        }
    }

    /// Out of the way for a note with nothing related (it has no readout to close it with);
    /// back for the next one that has.
    private var wantsOpen: Bool { model.isLinksPanelOpen(paneID) && !connections.isEmpty }

    /// The tallest it gets: the note keeps a little at the top.
    static func room(in height: CGFloat, topBarCover: CGFloat) -> CGFloat { max(height - topBarCover - 24, 120) }

    private var columnWidth: CGFloat { CGFloat(model.store.textColumnWidth) }

    private func panel(height: CGFloat, room: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topTrailing) {
                // In the note's column, as the list is. The chips beside the title while they
                // fit on its line; narrower, on rows of their own below it.
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 12) {
                        title
                        chips.fixedSize()
                        Spacer(minLength: 0)
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        title
                        chips
                    }
                    .padding(.bottom, 4)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal, 16) // Lined up with the rows' text, and the note's.
                .modifier(Column(width: columnWidth, trailingRoom: 40))
                BarButton("Close", systemImage: "xmark", help: "Close related notes (Escape)") {
                    model.setLinksPanelOpen(false, for: paneID)
                }
                .modifier(EscapeCloses(isOn: isUp))
                .padding(.trailing, TopBar.edgeInset)
            }
            .padding(.top, 10)
            // As wide as the list, a hairline as the bars' is.
            Hairline()
                .padding(.horizontal, 11)
                .modifier(Column(width: columnWidth, trailingRoom: 0))
                .opacity(isScrolled ? 1 : 0)
            ScrollingList(isScrolled: $isScrolled) {
                RelatedList(connections: connections, paneID: paneID)
                    .modifier(Column(width: columnWidth, trailingRoom: 0))
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: height, alignment: .top)
        .background(Color(nsColor: .textBackgroundColor))
        .overlay(alignment: .top) { edge(height: height, room: room) }
    }

    private var title: some View {
        Text(RelatedPanel.title)
            .font(.headline)
            .lineLimit(1)
            .fixedSize()
            .frame(height: 28)
    }

    @ViewBuilder private var chips: some View {
        if !connections.related.types.isEmpty {
            TypeChips(types: connections.related.types, selection: $connections.type)
        }
    }

    /// Escape closes it while it's up (not while it's sliding away, or Escape would be taken
    /// from the note).
    private struct EscapeCloses: ViewModifier {
        let isOn: Bool
        func body(content: Content) -> some View {
            if isOn { content.keyboardShortcut(.cancelAction) } else { content }
        }
    }

    /// No wider than the note's text, lined up with it (the rows' text with the note's: they're
    /// inset 16 from their highlight, the text 5 from its column, in 28).
    private struct Column: ViewModifier {
        let width: CGFloat
        let trailingRoom: CGFloat
        func body(content: Content) -> some View {
            // The close button's room inside the column, so it stays centred with the note.
            content
                .padding(.trailing, trailingRoom)
                .frame(maxWidth: width + 22, alignment: .leading)
                .padding(.horizontal, 28 - 11)
                .frame(maxWidth: .infinity)
        }
    }

    /// The hairline along its top, which drags.
    private func edge(height: CGFloat, room: CGFloat) -> some View {
        Divider()
            .frame(maxWidth: .infinity)
            .overlay {
                Color.clear
                    .frame(height: 8)
                    .contentShape(Rectangle())
                    .onHover { inside in if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() } }
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { drag in
                            let start = dragStart ?? height
                            dragStart = start
                            dragHeight = min(max(start - drag.translation.height, 140), room)
                        }
                        .onEnded { _ in
                            if let dragHeight { storedHeight = Double(dragHeight) }
                            dragHeight = nil
                            dragStart = nil
                        })
            }
    }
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
            .onChange(of: content.isPresent) { if let isPresent = $0 { last = isPresent } }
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
/// Shown only where the side has room for it beside the text (see `PaneView`); elsewhere the
/// readout under the properties opens the related notes sliding up over the note.
struct RelatedMargin: View {
    @ObservedObject var connections: Connections
    let paneID: VaultModel.NotePane.ID
    /// Its room in from the page's right edge: the same as the text's from its left, the text
    /// and margin centred together.
    let edgeInset: CGFloat
    @EnvironmentObject private var model: VaultModel
    @ObservedObject private var widths = Widths.shared
    /// What's in it, measured, so the box is no taller than that.
    @State private var contentHeight: CGFloat = 0
    @State private var isHovering = false

    /// The least room either side of the text and margin (the editor's `minimumSideInset`).
    static let minimumSide: CGFloat = 28
    /// The room the note's text keeps clear for it, at the right of its text.
    @MainActor static var reserve: CGFloat {
        CGFloat(Widths.shared.margin + Widths.shared.marginGap)
    }

    var body: some View {
        GeometryReader { geometry in
            if !connections.isEmpty {
                let room = max(geometry.size.height - model.topBarHeight - 24, 80)
                ScrollView(.vertical) {
                    MarginList(connections: connections, paneID: paneID)
                        .padding(14)
                        .background(GeometryReader { content in
                            Color.clear.preference(key: MarginHeightKey.self, value: content.size.height)
                        })
                }
                .onPreferenceChange(MarginHeightKey.self) { contentHeight = $0 }
                // Nothing to scroll to: it stays still, with no bar.
                .scrollDisabled(contentHeight <= room)
                .scrollIndicators(contentHeight <= room ? .never : .automatic)
                .frame(width: CGFloat(widths.margin), height: min(max(contentHeight.rounded(.up), 1), room))
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                // Closing it hides the margin for every note, until shown again (the readout
                // under the properties, or View › Show Margin).
                .overlay(alignment: .topTrailing) {
                    Button {
                        model.store.showsMargin = false
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .frame(width: 20, height: 20)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .withoutFocusRing()
                    .help("Hide the margin")
                    .opacity(isHovering ? 1 : 0)
                    .padding(6)
                }
                .onHover { isHovering = $0 }
                .shadow(color: .black.opacity(0.06), radius: 3, y: 1)
                .padding(.top, model.topBarHeight + 12)
                .padding(.trailing, edgeInset)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
            }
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
                        return (id: row.id, text: line.text, from: RelatedList.from(from, line.kind) ?? "",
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
                section(RelatedList.capitalized(RelatedNotes.phrase(for: group, ownType: connections.ownType)),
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
                        })
            }
        }
        .font(.callout)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Sections

    @ViewBuilder
    private func lastTime(_ last: Connections.LastTime) -> some View {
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
            ForEach(all ? found : Array(found.prefix(Self.shown)), id: \.id) { line in
                lineButton(line.text, context: RelatedList.label(line.kind)) { model.open(last.id, revealing: line.range) }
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
            return (id: carried.id, text: carried.line.text, from: RelatedList.from(from, carried.line.kind) ?? "",
                    open: { model.open(carried.noteID, revealing: carried.line.range) })
        }
        return openLines("Still open", key: "still open", items: weekly + meetings)
    }

    /// Things to do from other notes under a heading, each with where it's from.
    private func openLines(_ title: String, key: String, items: [(id: String, text: String, from: String, open: () -> Void)]) -> some View {
        let all = showingAll.contains(key)
        return VStack(alignment: .leading, spacing: 6) {
            heading(title, count: items.count)
            ForEach(all ? items : Array(items.prefix(Self.shown)), id: \.id) { item in
                Button(action: item.open) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Image(systemName: "circle")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(item.text).lineLimit(3)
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
                         rows: [(id: String, title: String, date: Date?, open: () -> Void)]) -> some View {
        let all = showingAll.contains(key)
        return VStack(alignment: .leading, spacing: 2) {
            heading(title, count: count)
                .padding(.bottom, 2)
            ForEach(all ? rows : Array(rows.prefix(Self.shown)), id: \.id) { row in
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
                Text(text).lineLimit(4)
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
        if count > Self.shown {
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

/// A related note: its title, type and date on one line; below, for a mention in the text the
/// line it's on, for a note sharing some topics or people which.
private struct ConnectionRow: View {
    let title: String
    var type: String?
    var date: Date?
    var context: String?
    /// A line from a note, not a note's title: plain weight, and it opens the note at the line.
    var isLine = false
    let onOpen: () -> Void
    var onLink: (() -> Void)?
    @State private var isHovering = false

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button(action: onOpen) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(title)
                            .fontWeight(isLine ? .regular : .medium)
                            .lineLimit(isLine ? 3 : 2)
                        Spacer(minLength: 4)
                        // The type and date whole, the title wrapping instead.
                        if let type {
                            Text(type)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .fixedSize()
                        }
                        if let date {
                            Text(date, format: .dateTime.day().month(.abbreviated).year())
                                .font(.caption)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                    if let context, !context.isEmpty {
                        Text(context)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .withoutFocusRing() // No ring on the first row as the panel opens.
            .help(isLine ? "Open the note at this line" : "Open “\(title)” (⌘-click: in a new tab)")
            if let onLink {
                Button("Link", action: onLink)
                    .controlSize(.small)
                    .withoutFocusRing()
                    .help("Turn this mention into a link")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 6).fill(isHovering ? TopBar.selectedTabColor : .clear))
        .onHover { isHovering = $0 }
        .font(.callout)
    }
}

private extension View {
    /// No focus ring, from macOS 14 (before that, buttons in a panel like this don't show one).
    @ViewBuilder func withoutFocusRing() -> some View {
        if #available(macOS 14, *) { focusEffectDisabled() } else { self }
    }
}
