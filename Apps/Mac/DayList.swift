import EditorKit
import IndexKit
import SwiftUI
import VaultKit

// The note list with its dates in groups: under months (and today and yesterday) that stay at its
// top as it scrolls, with a little space between one day's notes and the next's. A list with few
// notes to a month has years instead, and no such spaces.

/// A date's heading: as a section's label, without its arrow (it doesn't fold).
struct DateGroupLabel: View {
    var label = ""
    /// In a list by day, a month: the size of the place's name above the list, a little less
    /// bold and in grey, so the notes stand out more, and midway between the lines above and below it when it's held at the top.
    var isMonth = false

    private var isLarge: Bool { isMonth && label != SidebarRow.foundInTitles && label != SidebarRow.foundInText }

    var body: some View {
        HStack(spacing: 6) {
            if label == SidebarRow.bookmarked { BookmarkRibbon().accessibilityHidden(true) }
            Text(label)
                .lineLimit(1)
        }
            .font((isLarge ? Font.body : .subheadline).weight(.semibold))
            // The grey of a list note's headings: `.secondary` is a paler one here.
            .foregroundStyle(isLarge ? AnyShapeStyle(Color(nsColor: .secondaryLabelColor)) : AnyShapeStyle(.secondary))
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isMonth ? .leading : .bottomLeading)
            // Centred by its line's box, it reads low: this centres its capitals and figures.
            .offset(y: isLarge ? -0.5 : 0)
            .padding(.horizontal, 8)
            .padding(.bottom, isMonth ? 0 : 5)
            .accessibilityAddTraits(.isHeader)
    }
}

/// The line above a month in the list: the same as the one it has when held at the top (as wide,
/// as thin, and just above its room), so there's only ever one to see as it gets there.
struct MonthLine: View {
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(height: 1 / displayScale)
            .padding(.top, SidebarTable.Coordinator.groupLineRoom - 1 / displayScale)
    }
}

/// The month held at the top of a list by day as it scrolls (or the letter, in People from A to Z), so it's always clear where in the
/// list this is: a band with a line above it and below. The next month's row, moving up, pushes
/// the whole band out under the top bar, then takes its place. It's drawn above the list's blur,
/// which is as tall as the band is (see `BarEdgeScrollView.heldHeight`); its own row is hidden
/// meanwhile, or it'd show blurred behind.
final class HeldHeading: NSView {
    private let label = PassthroughHostingView(rootView: DateGroupLabel())
    /// The line at its top, under the bar. (The one at its foot is the scroll view's.)
    private let line = Hairline()
    private weak var hiddenCell: NSView?
    /// How far a month is scrolled past its place as the line under it comes up.
    private static let lineFade: CGFloat = 12

    override var isFlipped: Bool { true }

    /// Over a folder's bookmarks, some of their band's colour, which the bar's wash pales.
    private var isOverBookmarks = false { didSet { if isOverBookmarks != oldValue { needsDisplay = true } } }

    override func draw(_ dirtyRect: NSRect) {
        guard isOverBookmarks else { return }
        BookmarkLook.band.withAlphaComponent(BarEdgeScrollView.edgeWashOpacity).setFill()
        bounds.fill(using: .sourceOver)
    }

    init() {
        super.init(frame: .zero)
        clipsToBounds = true
        isHidden = true
        label.sizingOptions = []
        // The rows' own headings are what VoiceOver reads.
        label.setAccessibilityHidden(true)
        addSubview(label)
        addSubview(line)
    }

    private final class Hairline: NSView {
        override func draw(_ dirtyRect: NSRect) {
            NSColor.separatorColor.setFill()
            bounds.fill(using: .sourceOver)
        }
    }

    required init?(coder: NSCoder) { fatalError() }

    /// A click on it isn't one on the note beneath.
    override func hitTest(_ point: NSPoint) -> NSView? {
        let point = convert(point, from: superview)
        return !isHidden && bounds.contains(point) ? self : nil
    }
    override func mouseDown(with event: NSEvent) {}

    /// The rows with a heading to hold, and the first of any others that come after notes (a
    /// section's label, say), which end it.
    static func rows(in rows: [SidebarRow]) -> [Int] {
        var isOther = false
        return rows.indices.filter { index in
            switch rows[index] {
            case .dateGroup:
                isOther = false
                return true
            case .note, .person, .dayBreak, .older, .count: return false
            default:
                defer { isOther = true }
                return !isOther
            }
        }
    }

    func update(headings: [Int], rows: [SidebarRow], height: CGFloat, table: NSTableView, scrollView: BarEdgeScrollView) {
        let inset = scrollView.contentInsets.top, top = scrollView.contentView.bounds.minY + inset
        // How far down from the bar a heading is: its words, at the foot of its row, under any line.
        func place(_ row: Int) -> CGFloat { table.rect(ofRow: row).maxY - height - top }
        // The last that has reached the top (they're in order).
        var low = 0, high = headings.count
        while low < high {
            let middle = (low + high) / 2
            if place(headings[middle]) < 0 { low = middle + 1 } else { high = middle }
        }
        guard low > 0, case .dateGroup(let name, _) = rows[headings[low - 1]] else { return letGo(scrollView) }
        // As much of the band as the next leaves room for.
        let room = low < headings.count ? min(height, place(headings[low])) : height
        guard room > 0 else { return letGo(scrollView) }
        if superview !== scrollView { scrollView.hold(self) }
        let bounds = scrollView.bounds
        // The line at its top is one device pixel, as the one at its foot is, and the bar's last:
        // where the line above the month was as it came up.
        let pixel = 1 / (scrollView.window?.backingScaleFactor ?? 2)
        set(self, NSRect(x: 0, y: scrollView.isFlipped ? inset - pixel : bounds.height - inset - room, width: bounds.width, height: room + pixel))
        set(line, NSRect(x: 0, y: 0, width: bounds.width, height: pixel))
        isOverBookmarks = name == SidebarRow.bookmarked
        if label.rootView.label != name { label.rootView = DateGroupLabel(label: name, isMonth: true) }
        set(label, NSRect(x: SidebarTableView.rowInset, y: pixel + room - height, width: max(0, bounds.width - SidebarTableView.rowInset * 2), height: height))
        isHidden = false
        // The lines come up as the notes start to go under: the month's own row has none below.
        let shown = min(1, -place(headings[low - 1]) / Self.lineFade)
        if line.alphaValue != 1 || low == 1 { line.alphaValue = low == 1 ? shown : 1 }
        hide(table.view(atColumn: 0, row: headings[low - 1], makeIfNecessary: false))
        scrollView.heldLineOpacity = shown
        scrollView.heldHeight = room
    }

    private func letGo(_ scrollView: BarEdgeScrollView) {
        isHidden = true
        hide(nil)
        scrollView.heldHeight = 0
    }

    private func set(_ view: NSView, _ frame: NSRect) {
        if view.frame != frame { view.frame = frame }
    }

    private func hide(_ cell: NSView?) {
        if hiddenCell !== cell { hiddenCell?.alphaValue = 1 }
        if let cell, cell.alphaValue != 0 { cell.alphaValue = 0 }
        hiddenCell = cell
    }
}

/// The rows last made for a list by day, while what they're made from is the same: they're
/// asked for each time the window changes.
@MainActor final class DayRowsCache {
    struct Key: Equatable {
        let version: Int, sort: NoteSort, byDay: Bool, today: Date, notes: [Note.ID], whole: [Note.ID]?
    }
    /// The last few: a list can be in parts (found in titles and in text; recent and older).
    var made: [(key: Key, rows: [SidebarRow])] = []
}

extension SidebarRow {
    static let foundInTitles = "In titles", foundInText = "In text"
    /// Over a folder's bookmarked notes, when they're listed first.
    static let bookmarked = "Bookmarks"
}

extension VaultStore {
    /// What a place's notes are sorted by, if by day: chosen there, else for the places of
    /// types whose notes are about a day (meetings, logs, daily and weekly notes).
    func sortsByDay(_ place: SidebarPlace) -> Bool {
        guard listDateStyle == .groups else { return false }
        if let chosen = placesByDay[place.key] { return chosen }
        func isDated(_ name: String) -> Bool { NoteNames.datedTypes.contains(name.lowercased()) }
        switch place {
        case .kind(_, let name): return isDated(name)
        case .folder(let path):
            return kinds.kinds.contains { isDated($0.name) && $0.folder?.caseInsensitiveCompare(path) == .orderedSame }
                || path.split(separator: "/").last?.lowercased() == "meetings"
        default: return false
        }
    }
}

extension VaultModel {
    /// Whether the notes here are sorted by the day they're about.
    var sortsByDay: Bool { store.sortsByDay(place) }

    func sortByDay() {
        store.placesByDay[place.key] = true
    }

    /// Whether the list here is by day, under months.
    var showsDays: Bool {
        listDateStyle == .groups && place != .recent && place != .tags && place != .trash && (sortsByDay || sort != .title)
    }

    /// The date a note is listed by: its day (its `date`, else the one its name starts with), or
    /// when it was edited or made.
    var listedDate: (Note) -> Date? {
        if sortsByDay {
            let days = store.daysByNote
            return { days[$0.id] ?? DayGroups.day(ofTitle: $0.title) }
        }
        return sort == .created ? { $0.created } : { $0.modified }
    }

    /// The notes' rows, under their headings: months, with a break between one day and the next;
    /// or years, if the list has few notes to a month. `whole` is the list they're part of, if
    /// it's in parts, so they all have the same.
    func dayRows(_ notes: [Note], of whole: [Note]? = nil) -> [SidebarRow] {
        let byDay = sortsByDay
        let key = DayRowsCache.Key(version: store.listVersion, sort: sort, byDay: byDay, today: Calendar.current.startOfDay(for: Date()), notes: notes.map(\.id), whole: whole?.map(\.id))
        if let known = dayRowsCache.made.first(where: { $0.key == key }) { return known.rows }
        let date = listedDate, byYear = DayGroups.suitsYears(whole ?? notes, date: date)
        let sections = DayGroups.grouped(byDay ? DayGroups.sorted(notes, day: date) : notes, showsUpcoming: byDay, byYear: byYear, date: date)
        var rows: [SidebarRow] = []
        rows.reserveCapacity(notes.count * 2)
        for section in sections {
            rows.append(.dateGroup(section.label, first: section.days[0].notes[0].id))
            for (index, day) in section.days.enumerated() {
                if index > 0, !byYear { rows.append(.dayBreak(first: day.notes[0].id)) }
                for note in day.notes { rows.append(.note(note.id)) }
            }
        }
        dayRowsCache.made = [(key, rows)] + dayRowsCache.made.prefix(3)
        return rows
    }

    /// The day to show under a note's title, in a list by day: for one whose title doesn't start
    /// with a date, unless its heading says it (Today, Yesterday). What it comes from is read
    /// once, for all the rows.
    var dayUnderTitle: (Note) -> Date? {
        guard showsDays else { return { _ in nil } }
        let date = listedDate, calendar = Calendar.current, today = calendar.startOfDay(for: Date()), byDay = sortsByDay
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? .distantFuture
        return { note in
            guard let day = date(note), day < yesterday || (byDay && day >= tomorrow), !DayGroups.startsWithDay(note.title) else { return nil }
            return day
        }
    }

    /// What the notes are sorted by, after how many there are ("26 notes, by date edited"), unless
    /// something filters them: there isn't room for both.
    var sortedByLabel: String {
        guard listDateStyle == .groups, place != .trash, place != .recent, place != .types, place != .tags else { return "" }
        return ", by " + (sortsByDay ? "day" : sort == .modified ? "date edited" : sort == .created ? "date created" : "title")
    }

    /// The ways to sort the notes here, for a menu; by day, only with that list on.
    var sortChoices: [(title: String, isOn: Bool, choose: @MainActor (VaultModel) -> Void)] {
        let byDay = sortsByDay
        var choices: [(title: String, isOn: Bool, choose: @MainActor (VaultModel) -> Void)] = []
        if listDateStyle == .groups { choices.append(("Day", byDay, { $0.sortByDay() })) }
        for (title, sort) in [("Date Edited", NoteSort.modified), ("Date Created", .created), ("Title", .title)] {
            choices.append((title, !byDay && self.sort == sort, { $0.sort = sort }))
        }
        return choices
    }
}
