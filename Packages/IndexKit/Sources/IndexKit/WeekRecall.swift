import Foundation
import VaultKit

/// A few of the margin's lines or notes under a heading of their own: what a weekly note or a
/// draft shows (see `WeekRecall`, `DraftRecall`).
public struct RecallGroup: Equatable, Sendable, Identifiable {
    public struct Row: Equatable, Sendable, Identifiable {
        public var noteID: Note.ID
        /// A line in the note, and where it is; nil for the note itself.
        public var line: RecallHighlights.Line?
        /// The note's day, `yyyy-MM-dd`.
        public var day: String?
        /// Why it's listed, if its heading doesn't say: "Both mention sidebar, Obsidian".
        public var why: String?
        public var id: String { noteID + (line.map { "#\($0.range.location)" } ?? "") }

        public init(noteID: Note.ID, line: RecallHighlights.Line? = nil, day: String? = nil, why: String? = nil) {
            self.noteID = noteID
            self.why = why
            self.line = line
            self.day = day
        }
    }

    public var title: String
    public var rows: [Row]
    /// How the readout counts them: "3 sources", "1 published post".
    public var singular: String
    public var plural: String
    public var id: String { title }

    public init(title: String, rows: [Row], singular: String, plural: String) {
        self.title = title
        self.rows = rows
        self.singular = singular
        self.plural = plural
    }

    public var counted: String { "\(rows.count.formatted()) \(rows.count == 1 ? singular : plural)" }
}

/// A week, Monday to Sunday, as `yyyy-MM-dd` days.
public struct Week: Equatable, Hashable, Sendable {
    public var monday: String
    /// The Monday after: the first day that isn't in it.
    public var next: String

    /// The week a day is in. With `planning`, a Saturday or Sunday is for the week after: a
    /// weekly note made at the weekend is for the week ahead.
    public init?(of day: String, planning: Bool = false) {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        guard let date = Recall.dayDate(day) else { return nil }
        // Sunday is 1: days since Monday, 0 to 6.
        let since = (calendar.component(.weekday, from: date) + 5) % 7
        let offset = planning && since >= 5 ? 7 - since : -since
        guard let monday = calendar.date(byAdding: .day, value: offset, to: date),
              let next = calendar.date(byAdding: .day, value: 7, to: monday) else { return nil }
        func text(_ date: Date) -> String {
            let parts = calendar.dateComponents([.year, .month, .day], from: date)
            return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
        }
        self.monday = text(monday)
        self.next = text(next)
    }

    public func contains(_ day: String) -> Bool { day >= monday && day < next }

    /// The last day a name gives: "2026-12-13-weeknote-2026-12-14" is for the 14th.
    public static func day(inName name: String) -> String? {
        name.matches(of: /\d{4}-\d{2}-\d{2}/).map { String($0.output) }.last { Recall.dayDate($0) != nil }
    }
}

/// What a weekly note shows beside it: what wasn't done in the weeks before, what came out of
/// the week's meetings, and any of those meetings it doesn't link to. Whatever the note
/// already has is left out.
public struct WeekRecall: Equatable, Sendable {
    public var week: Week
    public static let meetingType = "Meeting"

    /// Nil for a note that isn't a weekly note, by its type, or by its name if it has none (a
    /// post called "Weeknote" is a post).
    public init?(frontmatter: Frontmatter?, name: String, typeProperty: String = "type") {
        func values(_ key: String) -> [String] {
            frontmatter?.properties.filter { $0.key.caseInsensitiveCompare(key) == .orderedSame }.flatMap(\.values) ?? []
        }
        let type = values(typeProperty).first?.trimmingCharacters(in: .whitespaces) ?? ""
        guard type.isEmpty ? WeeklyTodos.isWeekly(name: name) : type.caseInsensitiveCompare(WeeklyTodos.type) == .orderedSame,
              let day = values("date").lazy.compactMap(Recall.day).first ?? Week.day(inName: name),
              let week = Week(of: day, planning: true) else { return nil }
        self.week = week
    }

    /// The weekly notes before this one, newest first, one for each week (a copy left by a
    /// sync conflict isn't another): none if there's a later one, as what was open going into
    /// a past week says little now.
    public func before(_ weeks: [(id: Note.ID, name: String)]) -> [Note.ID] {
        let dated = weeks.compactMap { note in
            Week.day(inName: note.name).flatMap { Week(of: $0, planning: true) }.map { (id: note.id, name: note.name, monday: $0.monday) }
        }
        guard !dated.contains(where: { $0.monday > week.monday }) else { return [] }
        var seen: Set<String> = [week.monday]
        return dated.sorted { $0.monday != $1.monday ? $0.monday > $1.monday : $0.name.count < $1.name.count }
            .filter { seen.insert($0.monday).inserted }.map(\.id)
    }

    /// - Parameters:
    ///   - text: the weekly note's own.
    ///   - before: the weekly notes before it, newest first.
    ///   - meetings: the week's meetings, in order.
    public static func groups(text: String, before: [(id: Note.ID, text: String)],
                              meetings: [(id: Note.ID, name: String, day: String, text: String)]) -> [RecallGroup] {
        var has = Set(WeeklyTodos.tasks(in: text).map { WeeklyTodos.key($0.text) })
        // Carried over as plain points too, in the week's plan: `- Call Sam`, `- ! Call Sam`.
        has.formUnion(text.components(separatedBy: .newlines).map {
            WeeklyTodos.key(RecallHighlights.withoutMarker($0.trimmingCharacters(in: .whitespaces)))
        })
        let left = WeeklyTodos.open(in: before, leavingOutStanding: true).filter { !has.contains(WeeklyTodos.key($0.text)) }
        has.formUnion(left.map { WeeklyTodos.key($0.text) })

        var fromMeetings: [RecallGroup.Row] = []
        for meeting in meetings {
            for line in RecallHighlights(text: meeting.text).lines
            where line.kind != .decision && has.insert(WeeklyTodos.key(line.text)).inserted {
                fromMeetings.append(.init(noteID: meeting.id, line: line, day: meeting.day))
            }
        }
        let linked = links(in: text)
        let unlinked = meetings.filter { !linked.contains($0.name.lowercased()) }
        return [
            RecallGroup(title: "Not done before this week", rows: left.map {
                .init(noteID: $0.noteID, line: .init(text: $0.text, kind: .open, range: $0.range))
            }, singular: "not done before", plural: "not done before"),
            RecallGroup(title: "From the week’s meetings", rows: fromMeetings,
                        singular: "from the week’s meetings", plural: "from the week’s meetings"),
            RecallGroup(title: "Meetings not linked here", rows: unlinked.map { .init(noteID: $0.id, day: $0.day) },
                        singular: "meeting not linked", plural: "meetings not linked"),
        ].filter { !$0.rows.isEmpty }
    }

    /// The names of the notes a text links to, in lower case, without folders.
    public static func links(in text: String) -> Set<String> {
        Set(text.matches(of: /\[\[([^\]|#]+)/).map { LinkName.normalised(String($0.output.1)) })
    }
}
