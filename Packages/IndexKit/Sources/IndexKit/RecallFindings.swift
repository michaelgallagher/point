import Foundation
import Synchronization
import VaultKit

/// What a note's frontmatter and name say to look for beside it: each rule nil where it
/// doesn't apply. When they change, what's found has to be asked for again.
public struct RecallRules: Equatable, Sendable {
    /// What it shares with other notes.
    public var recall: Recall?
    /// How last time is chosen.
    public var lastTime: RecallLastTime?
    /// The week it's the note of, or the draft it is, if either.
    public var week: WeekRecall?
    public var draft: DraftRecall?

    /// Nothing to look for but links.
    public init() {}

    /// - Parameter personProperties: those of Point's person kind, or `people`.
    public init(frontmatter: Frontmatter?, name: String, typeProperty: String = "type", personProperties: [String] = ["people"]) {
        week = WeekRecall(frontmatter: frontmatter, name: name, typeProperty: typeProperty)
        draft = DraftRecall(frontmatter: frontmatter, name: name, typeProperty: typeProperty)
        // A draft has its own groups, by kind, in place of everything on its topics in one.
        guard draft == nil else { return }
        recall = Recall(frontmatter: frontmatter, name: name, typeProperty: typeProperty, personProperties: personProperties)
        lastTime = RecallLastTime(frontmatter: frontmatter, name: name, typeProperty: typeProperty, personProperties: personProperties)
    }
}

extension Note {
    /// The name recall knows a note by: its title, with the day its file's name starts with if the
    /// title doesn't start with one. (By file name, meetings with one title would be told apart by the
    /// numbers after it, `Design group 2`.)
    public var datedTitle: String {
        guard title != name, Recall.day(title) == nil, let day = Recall.day(name) else { return title }
        return day + " " + title
    }
}

/// Everything Point knows of beside a note, asked of the index and read from the notes' files:
/// the Mac's margin, and the same on the iPhone. `gather` finds it, off the main thread;
/// `RelatedNotes` then ranks and groups what's shared and what links here.
public struct RecallFindings: Equatable, Sendable {
    /// The earlier note most like this one, and what's worth seeing again in it.
    public struct LastTime: Equatable, Sendable {
        public var id: Note.ID
        public var day: String?
        public var highlights: RecallHighlights
        /// Its text, to summarise.
        public var text: String
        /// Whether it's the same meeting (by title or people), so truly last time; else only
        /// the earlier note most like this one, called by its title.
        public var isSameMeeting: Bool
        /// Its title without its day.
        public var title: String

        /// "Last time · 14 December", or "Steering group · 18 September".
        public var heading: String { heading() }
        func heading(now: Date = Date()) -> String {
            (isSameMeeting ? "Last time" : title) + (day.map { " · " + Recall.shown(day: $0, now: now) } ?? "")
        }

        /// In the line under the properties: "Last time 14 December", "Before: Steering group, 18 September".
        public func readout(now: Date = Date()) -> String {
            let when = day.map { Recall.shown(day: $0, now: now) }
            return isSameMeeting ? "Last time" + (when.map { " " + $0 } ?? "") : "Before: " + title + (when.map { ", " + $0 } ?? "")
        }
    }

    /// Which notes' files may be read.
    public enum Reading: Sendable {
        /// Any: one iCloud hasn't downloaded is waited for.
        case all
        /// Only those on the device: the others are left out, and listed in `notDownloaded`.
        case downloaded
    }

    public var backlinks: [Backlink] = []
    public var mentions: [Mention] = []
    /// What the recall's query found, newest first, and the values `RelatedNotes` needs of them.
    public var sharedIDs: [Note.ID] = []
    public var sharedValues: [Note.ID: [String: [String]]] = [:]
    public var lastTime: LastTime?
    /// Unticked to-dos across the earlier notes with the same people, newest first.
    public var stillOpen: [RecallHighlights.Carried] = []
    /// Unticked to-dos in the weekly notes naming the note's people or topics (see `WeeklyTodos`).
    public var weeklyOpen: [WeeklyTodos.Found] = []
    /// What a weekly note or a draft shows (see `WeekRecall`, `DraftRecall`).
    public var groups: [RecallGroup] = []
    /// The notes that would have been read, but aren't on the device: what's in them is missing
    /// here. If the note that's last time is one, there's no last time, rather than an older one.
    public var notDownloaded: Set<Note.ID> = []

    public init() {}

    public var openCount: Int { stillOpen.count + weeklyOpen.count }

    /// How many earlier notes are read for what's still open: the newest.
    public static let notesReadForOpen = 20

    /// The line under the note's properties: "Last time 14 December · 2 still open · 4 earlier
    /// meetings". What's most use comes first, as a narrow window cuts its end off. Nil with
    /// nothing to show.
    /// - Parameter related: everything related, not narrowed to a type.
    public func readout(related: RelatedNotes, ownType: String?, now: Date = Date()) -> String? {
        let counted = groups.isEmpty ? nil : groups.map(\.counted).joined(separator: " · ")
        let last = lastTime?.readout(now: now)
        let rest = counted ?? related.readout(ownType: ownType, unlinkedMentions: mentions.count, showsLastDay: last == nil, now: now)
        guard rest != nil || last != nil else { return nil }
        let open = openCount > 0 ? "\(openCount.formatted()) still open" : nil
        let parts = counted == nil && last != nil ? [last, open, rest] : [rest, open]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }

    /// The same for the iPhone, short enough to go beside the note's other buttons: "Last 14 Dec
    /// · 2 open". An earlier note that isn't the same meeting is only "Earlier 18 Sep": the sheet
    /// it opens names it. Of a weekly note's or a draft's groups, only the first is counted.
    public func shortReadout(related: RelatedNotes, ownType: String?, now: Date = Date()) -> String? {
        let open = openCount > 0 ? "\(openCount.formatted()) open" : nil
        guard groups.isEmpty, let lastTime else {
            let rest = groups.isEmpty ? related.readout(ownType: ownType, unlinkedMentions: mentions.count, now: now) : groups.first?.counted
            let parts = [open, rest].compactMap { $0 }
            return parts.isEmpty ? nil : parts.joined(separator: " · ")
        }
        let when = lastTime.day.map { Recall.shown(day: $0, now: now, isShort: true) }
        let last = lastTime.isSameMeeting ? when.map { "Last " + $0 } ?? "Last time" : when.map { "Earlier " + $0 } ?? lastTime.title
        return [last, open].compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: Gathering

    /// Finds everything for a note. Nil if its task was cancelled part way: it stops at the
    /// next file or question of the index.
    /// - Parameters:
    ///   - notes: the vault's, and `byID` the same by ID, if they're already to hand.
    ///   - kinds: the vault's, for its type property and which types are read.
    ///   - includesMentions: whether to look for where it's mentioned without a link, which
    ///     reads up to 200 files.
    @concurrent
    public static func gather(for note: Note, rules: RecallRules, notes: [Note], byID: [Note.ID: Note]? = nil, index: SearchIndex,
                              kinds: NoteKinds, reading: Reading, includesMentions: Bool = true) async -> RecallFindings? {
        guard !Task.isCancelled else { return nil }
        let gathering = Gathering(note: note, notes: notes, byID: byID ?? Dictionary(notes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }),
                                  index: index, kinds: kinds, files: Files(reading: reading))
        var found = RecallFindings()
        let files = gathering.files, typeProperty = kinds.property
        found.backlinks = (try? await index.backlinks(to: note, notes: notes, typeProperty: typeProperty, read: files.text)) ?? []
        guard !Task.isCancelled else { return nil }
        if includesMentions {
            found.mentions = (try? await index.unlinkedMentions(of: note, notes: notes, read: files.text)) ?? []
            guard !Task.isCancelled else { return nil }
        }
        if let recall = rules.recall {
            found.sharedIDs = await gathering.ids(recall.query).filter { $0 != note.id }
            // Room for the ones left out as links, with `RelatedNotes.Placement.links`.
            let ranked = Array(found.sharedIDs.prefix(RelatedNotes.sharedLimit + found.backlinks.count))
            found.sharedValues = (try? await index.propertyValues(RecallDetails.keys(for: recall, typeProperty: typeProperty), of: ranked)) ?? [:]
            guard !Task.isCancelled else { return nil }
        }
        if let rule = rules.lastTime {
            found.lastTime = await gathering.lastTime(rule)
            guard !Task.isCancelled else { return nil }
        }
        if let recall = rules.recall {
            // By people: what's still open in the earlier meetings with them.
            if recall.basis == .people {
                found.stillOpen = RecallHighlights.stillOpen(in: gathering.texts(of: found.sharedIDs.prefix(notesReadForOpen)))
            }
            found.weeklyOpen = await gathering.weeklyOpen(recall)
            guard !Task.isCancelled else { return nil }
        }
        if let week = rules.week {
            found.groups = await gathering.groups(for: week)
        } else if let draft = rules.draft {
            found.groups = await gathering.groups(for: draft)
        }
        guard !Task.isCancelled else { return nil }
        found.notDownloaded = files.notDownloaded
        return found
    }

    /// Reads notes' files, keeping to those it may, until its task is cancelled.
    private final class Files: Sendable {
        let reading: Reading
        private let missing = Mutex<Set<Note.ID>>([])
        var notDownloaded: Set<Note.ID> { missing.withLock { $0 } }

        init(reading: Reading) { self.reading = reading }

        @Sendable func text(of note: Note) -> String? { text(of: note, isOpen: false) }

        /// - Parameter isOpen: the note itself, which may have been downloaded to open it since
        ///   the vault was read.
        func text(of note: Note, isOpen: Bool) -> String? {
            guard !Task.isCancelled else { return nil }
            // The file is looked at too: iCloud may have taken it since the vault was read.
            if case .downloaded = reading, !(isOpen || note.isDownloaded) || !NoteReader.isOnDevice(note.url) {
                missing.withLock { _ = $0.insert(note.id) }
                return nil
            }
            return try? NoteReader.read(contentsOf: note.url)
        }
    }

    /// What's asked of the index and files for one note.
    private struct Gathering: Sendable {
        let note: Note
        let notes: [Note]
        let byID: [Note.ID: Note]
        let index: SearchIndex
        let kinds: NoteKinds
        let files: Files

        func ids(_ query: NoteQuery) async -> [Note.ID] { (try? await index.notes(matching: query)) ?? [] }
        func ids(ofType type: String) async -> Set<Note.ID> { Set(await ids(NoteQuery([.property(kinds.property, .equals(type))]))) }

        func texts(of ids: some Sequence<Note.ID>) -> [(id: Note.ID, text: String)] {
            ids.compactMap { id in byID[id].flatMap(files.text).map { (id: id, text: $0) } }
        }

        /// Notes with their titles, each with a day: if its title and name say none, its `date`.
        func named(_ notes: [Note]) async -> [(note: Note, name: String)] {
            let undated = notes.filter { Week.day(inName: $0.datedTitle) == nil }.map(\.id)
            let dates = undated.isEmpty ? [:] : (try? await index.propertyValues(["date"], of: undated)) ?? [:]
            return notes.map { note in
                (note, (dates[note.id]?["date"]?.lazy.compactMap(Recall.day).first.map { $0 + " " } ?? "") + note.datedTitle)
            }
        }

        /// The earlier note most like this one (see `RecallLastTime`), and its useful lines.
        func lastTime(_ rule: RecallLastTime) async -> LastTime? {
            var ids: [Note.ID] = []
            if let query = rule.query { ids = Array(await self.ids(query).prefix(RecallLastTime.weighed)) }
            let found = Set(ids)
            // Those with the same title, sharing nothing it says.
            ids += notes.filter { $0.id != note.id && !found.contains($0.id) && rule.mayHaveSameTitle($0.datedTitle) }.map(\.id)
            ids.removeAll { $0 == note.id }
            let values = (try? await index.propertyValues(rule.keys, of: ids)) ?? [:]
            guard let (best, isSame) = rule.pick(among: ids, name: { byID[$0]?.datedTitle }, values: values),
                  let bestNote = byID[best], let text = files.text(of: bestNote) else { return nil }
            let title = RecallLastTime.shownTitle(of: bestNote.title)
            return LastTime(id: best, day: values[best]?["date"]?.lazy.compactMap(Recall.day).first ?? Recall.day(bestNote.name),
                            highlights: RecallHighlights(text: text), text: text, isSameMeeting: isSame, title: title.isEmpty ? bestNote.title : title)
        }

        /// What's still open in the weekly notes about its people or topics.
        func weeklyOpen(_ recall: Recall) async -> [WeeklyTodos.Found] {
            let typed = await ids(ofType: WeeklyTodos.type)
            let weeks = WeeklyTodos.newestFirst(await named(notes.filter { $0.id != note.id && (typed.contains($0.id) || WeeklyTodos.isWeekly(name: $0.datedTitle)) })
                .map { (id: $0.note.id, name: $0.name, modified: $0.note.modified) })
            return WeeklyTodos.about(WeeklyTodos.open(in: texts(of: weeks.prefix(WeeklyTodos.weeksRead))),
                                     people: recall.basis == .people ? recall.names : [], topics: recall.basis == .topics ? recall.names : [])
        }

        /// What a weekly note shows: the weeks before it and its week's meetings.
        func groups(for recall: WeekRecall) async -> [RecallGroup] {
            let week = recall.week, typeProperty = kinds.property
            let weekly = await ids(ofType: WeeklyTodos.type)
            // Logs are of days and reviews too: only those named as a week's.
            let logs = await ids(ofType: WeeklyTodos.logType)
            let before = recall.before(await named(notes.filter { $0.id != note.id && (weekly.contains($0.id) || logs.contains($0.id) && WeeklyTodos.isWeekly(name: $0.datedTitle)) })
                .map { (id: $0.note.id, name: $0.name) }).prefix(WeeklyTodos.weeksRead)
            // By `date`, else the day the name starts with.
            let dated = await ids(NoteQuery([.property("date", .greaterOrEqual(week.monday)), .property("date", .less(week.next))]))
            let near = Set(dated).union(notes.lazy.filter { Recall.day($0.name).map(week.contains) ?? false }.map(\.id))
            let values = (try? await index.propertyValues(["date", typeProperty], of: Array(near))) ?? [:]
            let meetings = near.compactMap { id -> (note: Note, day: String)? in
                guard let found = byID[id], let row = values[id],
                      row[typeProperty.lowercased()]?.first?.caseInsensitiveCompare(WeekRecall.meetingType) == .orderedSame,
                      let day = row["date"]?.lazy.compactMap(Recall.day).first ?? Recall.day(found.name), week.contains(day) else { return nil }
                return (found, day)
            }.sorted { ($0.day, $0.note.name) < ($1.day, $1.note.name) }
            guard let text = files.text(of: note, isOpen: true) else { return [] }
            return WeekRecall.groups(text: text, before: texts(of: before), meetings: meetings.compactMap { found, day in
                files.text(of: found).map { (id: found.id, name: found.name, day: day, text: $0) }
            })
        }

        /// What a draft shows: the sources and notes directly related to it, each with why.
        func groups(for draft: DraftRecall) async -> [RecallGroup] {
            guard let text = files.text(of: note, isOpen: true) else { return [] }
            let typeProperty = kinds.property.lowercased()
            let body = (text as NSString).substring(from: RecallHighlights.bodyStart(of: text))
            let close = (try? await index.closest(to: body, of: note.id)) ?? []
            guard !Task.isCancelled else { return [] }
            let reads = kinds.kinds.filter { $0.read != nil }
            let readProperties = Set(reads.compactMap { $0.read?.lowercased() })
            let values = (try? await index.propertyValues(named: [typeProperty, "status", "tags", "date"] + readProperties)) ?? [:]
            // One close to it may have no properties at all.
            let candidates = Set(values.keys).union(close.map(\.id)).compactMap { id -> DraftRecall.Candidate? in
                guard let found = byID[id] else { return nil }
                let row = values[id] ?? [:]
                return DraftRecall.Candidate(id: id, name: found.name, type: row[typeProperty]?.first ?? "", status: row["status"]?.first ?? "",
                                             topics: (row["tags"] ?? []).compactMap(Recall.personName),
                                             day: row["date"]?.lazy.compactMap(Recall.day).first ?? Recall.day(found.name),
                                             read: readProperties.lazy.flatMap { row[$0] ?? [] }.compactMap(Recall.day).first)
            }
            return draft.groups(id: note.id, candidates: candidates, close: close, links: WeekRecall.links(in: text),
                                sourceTypes: Set(reads.map { $0.name.lowercased() }))
        }
    }
}
