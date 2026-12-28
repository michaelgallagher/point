import Foundation

/// A note list by day: headings for today, yesterday and each month (or, in a list with few
/// notes to a month, each year), and under them the notes
/// of each day. For a list by day.
public enum DayGroups {
    public static let upcoming = "Upcoming", undated = "No date"

    /// Some of a list under one heading, its notes by day (nil for those with none).
    public struct Section {
        public let label: String
        public var days: [(day: Date?, notes: [Note])]
    }

    /// Under this many notes to a month, on average, a list has years for headings: months would
    /// be nearly as many as the notes, and drown them.
    static let fewestAMonth = 4

    /// Whether a list's headings are better as years than months: it has few notes to a month,
    /// and years would be fewer.
    public static func suitsYears(_ notes: [Note], calendar: Calendar = .current, date: (Note) -> Date?) -> Bool {
        var months: Set<Date> = [], years: Set<Int> = [], known: Range<Date>?, count = 0
        for note in notes {
            guard let date = date(note) else { continue }
            count += 1
            if known?.contains(date) == true { continue } // Mostly in order, so mostly the last one's.
            guard let month = calendar.dateInterval(of: .month, for: date) else { continue }
            known = month.start..<month.end
            if months.insert(month.start).inserted { years.insert(calendar.component(.year, from: date)) }
        }
        return count < months.count * fewestAMonth && years.count < months.count
    }

    /// Notes, in their order, under their headings and days: a new one starts wherever the day
    /// changes. A day after today is under Upcoming if `showsUpcoming`, else counts as today (a
    /// file's date ahead of the clock is a clock set wrong).
    public static func grouped(_ notes: [Note], showsUpcoming: Bool = false, byYear: Bool = false, now: Date = Date(), calendar: Calendar = .current,
                               date: (Note) -> Date?) -> [Section] {
        var sections: [Section] = []
        let today = calendar.startOfDay(for: now)
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: today) ?? .distantFuture
        let yesterday = calendar.date(byAdding: .day, value: -1, to: today) ?? today
        // The day and month (or year) last found, so notes in them needn't be looked up in the calendar
        // again (thousands of notes, each time the list is made).
        var dayRange: Range<Date>?, monthRange: Range<Date>?, monthLabel = ""
        for note in notes {
            guard var date = date(note) else {
                if sections.last?.label == undated {
                    sections[sections.count - 1].days[0].notes.append(note)
                } else {
                    sections.append(Section(label: undated, days: [(nil, [note])]))
                }
                dayRange = nil
                continue
            }
            if !showsUpcoming, date > now { date = now }
            if let dayRange, dayRange.contains(date) {
                let section = sections.count - 1
                sections[section].days[sections[section].days.count - 1].notes.append(note)
                continue
            }
            // One look in the calendar for each day: there can be hundreds.
            guard let found = calendar.dateInterval(of: .day, for: date) else { continue }
            let day = found.start
            dayRange = day..<found.end
            if monthRange?.contains(day) != true {
                monthRange = calendar.dateInterval(of: byYear ? .year : .month, for: day).map { $0.start..<$0.end }
                var format = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone)
                format = byYear ? format.year() : format.month(.wide)
                if !byYear, !calendar.isDate(day, equalTo: now, toGranularity: .year) { format = format.year() }
                monthLabel = day.formatted(format)
            }
            // With the month, wherever there may be more than one day.
            let label = switch day {
            case tomorrow...: "\(upcoming), \(monthLabel)"
            case today...: "Today"
            case yesterday...: "Yesterday"
            default: monthLabel
            }
            if sections.last?.label == label {
                sections[sections.count - 1].days.append((day, [note]))
            } else {
                sections.append(Section(label: label, days: [(day, [note])]))
            }
        }
        return sections
    }

    /// Notes by the day they're about, latest first; those with none last. In a day, the one
    /// made last comes first.
    public static func sorted(_ notes: [Note], calendar: Calendar = .current, day: (Note) -> Date?) -> [Note] {
        notes.map { note in (note: note, day: day(note).map { calendar.startOfDay(for: $0) } ?? .distantPast) }
            .sorted { a, b in
                if a.day != b.day { return a.day > b.day }
                if a.note.created != b.note.created { return a.note.created > b.note.created }
                return a.note.id < b.note.id
            }
            .map(\.note)
    }

    /// The day a title starts with (`2026-12-25 - Forms`), if it does.
    public static func day(ofTitle title: String, calendar: Calendar = .current) -> Date? {
        guard let (year, month, day) = writtenDay(title),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: day)),
              calendar.component(.day, from: date) == day else { return nil }
        return date
    }

    /// Whether a title starts with a day, without asking the calendar which: for every note in
    /// a list.
    public static func startsWithDay(_ title: String) -> Bool {
        guard let (_, month, day) = writtenDay(title) else { return false }
        return (1...12).contains(month) && (1...31).contains(day)
    }

    /// Read without a regular expression: asked of every title in a list.
    private static func writtenDay(_ title: String) -> (Int, Int, Int)? {
        var numbers = [0, 0, 0], part = 0, at = 0
        for byte in title.utf8 {
            let isDigit = byte >= 48 && byte <= 57
            if at == 10 { return isDigit ? nil : (numbers[0], numbers[1], numbers[2]) }
            if at == 4 || at == 7 {
                guard byte == 45 else { return nil }
                part += 1
            } else {
                guard isDigit else { return nil }
                numbers[part] = numbers[part] * 10 + Int(byte - 48)
            }
            at += 1
        }
        return at == 10 ? (numbers[0], numbers[1], numbers[2]) : nil
    }
}
