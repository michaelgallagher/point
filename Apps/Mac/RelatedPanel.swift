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
        let values = (try? await index.propertyValues(named: [typeProperty, "status", "tags", "date"] + readProperties)) ?? [:]
        // One close to it may have no properties at all.
        let named = Set(values.keys).union(close.map(\.id)).compactMap { id in model.note(id).map { (note: $0, row: values[id] ?? [:]) } }
        return await Task.detached(priority: .userInitiated) {
            let candidates = named.map { found, row in
                DraftRecall.Candidate(id: found.id, name: found.name, type: row[typeProperty]?.first ?? "", status: row["status"]?.first ?? "",
                                      topics: (row["tags"] ?? []).compactMap(Recall.personName),
                                      day: row["date"]?.lazy.compactMap(Recall.day).first ?? Recall.day(found.name),
                                      read: readProperties.lazy.flatMap { row[$0] ?? [] }.compactMap(Recall.day).first)
            }
            return draft.groups(id: note.id, candidates: candidates, close: close, links: WeekRecall.links(in: text), sourceTypes: sourceTypes)
        }.value
    }

    /// Ranks and groups what was found (quick: no lookups).
    private func rebuild() {
        guard let model else { return }
        let all = RelatedNotes(noteID: note.id, recall: recall, sharedIDs: sharedIDs, values: sharedValues,
                               title: { model.note($0)?.title }, name: { model.note($0)?.name },
                               typeProperty: model.store.kinds.property, backlinks: backlinks, type: nil, placement: placement)
        if all != related { related = all }
        // "Last time 14 December · 2 still open · 4 earlier meetings": what's most use first, as
        // a narrow window cuts its end off.
        let rest = groupsReadout ?? all.readout(ownType: ownType, unlinkedMentions: mentions.count, showsLastDay: lastTimeReadout == nil)
        let open = openCount > 0 ? "\(openCount.formatted()) still open" : nil
        let parts = groupsReadout == nil && lastTimeReadout != nil ? [lastTimeReadout, open, rest] : [rest, open]
        let readout = rest == nil && lastTimeReadout == nil ? nil : parts.compactMap { $0 }.joined(separator: " · ")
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

enum RelatedLabels {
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
}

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
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(nsColor: .controlBackgroundColor)))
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
