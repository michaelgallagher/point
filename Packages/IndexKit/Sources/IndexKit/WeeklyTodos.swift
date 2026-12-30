import Foundation

/// The to-dos still open in the weekly notes, and which of them are about the people or
/// topics of a note: what's still open with someone, when to-dos are kept in the weekly note
/// rather than in each meeting.
///
/// A to-do copied from week to week is one item, as the newest weekly note that has it says:
/// ticked there, it's done, however many older weeks still show it unticked.
public enum WeeklyTodos {
    /// The type a weekly note has, if it has one.
    public static let type = "Weekly note"
    /// The type of any record of a stretch of time: a day, a week, a review. A weekly note can
    /// have it instead, and is told from the others by its name.
    public static let logType = "Log"
    /// How many weekly notes are read, newest first.
    public static let weeksRead = recentWeeks

    /// Whether a note is a weekly note by its name: "Weeknote - 2026-12-14", "2026-12-14 - Weekly
    /// note". (By type, it's one the index finds.)
    public static func isWeekly(name: String) -> Bool {
        let name = name.lowercased()
        return name.contains("weeknote") || name.contains("weekly note") || name.contains("week note")
    }

    /// Whether a note is a weekly note, by its type, or by its name if it's a log or has no type
    /// (a post called "Weeknote" is a post).
    public static func isWeekly(name: String, type: String) -> Bool {
        let type = type.trimmingCharacters(in: .whitespaces)
        if type.isEmpty || type.caseInsensitiveCompare(logType) == .orderedSame { return isWeekly(name: name) }
        return type.caseInsensitiveCompare(Self.type) == .orderedSame
    }

    /// Weekly notes newest first: by the day in their name, else when they were changed.
    public static func newestFirst(_ notes: [(id: String, name: String, modified: Date)]) -> [String] {
        func date(_ note: (id: String, name: String, modified: Date)) -> Date {
            note.name.firstMatch(of: /\d{4}-\d{2}-\d{2}/).flatMap { Recall.dayDate(String($0.output)) } ?? note.modified
        }
        return notes.map { ($0.id, date($0)) }.sorted { $0.1 > $1.1 }.map(\.0)
    }

    /// An open to-do, where the newest weekly note that has it has it.
    public struct Item: Equatable, Sendable, Identifiable {
        public var noteID: String
        public var text: String
        /// Its line in that note (UTF-16), to open the note at it.
        public var range: NSRange
        public var id: String { noteID + "#\(range.location)" }
    }

    /// How an item names someone or something.
    public enum Match: Equatable, Sendable {
        /// A link, `[[Sam Lee]]`, or the whole name.
        case named
        /// A first name only ("Talk to Sam"): likely, not certain.
        case firstName
    }

    public struct Found: Equatable, Sendable, Identifiable {
        public var item: Item
        public var match: Match
        public var id: String { item.id }
    }

    /// How many of the newest weekly notes an item must be in to be open: one left behind
    /// before them, unticked, was dropped rather than done.
    public static let recentWeeks = 4

    /// The open items, from weekly notes given newest first: those in the `recent` newest,
    /// newest first, then in the order written. One written more than once in a week (planned,
    /// then under its day) is done if any of them is ticked.
    ///
    /// Leaving out the standing ones: those ticked in an earlier week and back again, as a
    /// template's are ("Tidy the inbox"), aren't left over from anything.
    public static func open(in weeks: [(id: String, text: String)], recent: Int = recentWeeks,
                            leavingOutStanding: Bool = false) -> [Item] {
        var decided = Set<String>()
        var open: [(key: String, item: Item)] = []
        var standing = Set<String>()
        // Older weeks can't add an open item, only tell which items were ticked; none needed past these.
        for week in weeks.prefix(recent) {
            let tasks = tasks(in: week.text).map { (key: key($0.text), task: $0) }
            let done = Set(tasks.filter(\.task.done).map(\.key))
            standing.formUnion(done.intersection(decided))
            for (key, task) in tasks where decided.insert(key).inserted && !done.contains(key) {
                open.append((key, Item(noteID: week.id, text: RecallHighlights.mark(task.text)?.text ?? task.text, range: task.range)))
            }
        }
        return open.filter { !leavingOutStanding || !standing.contains($0.key) }.map(\.item)
    }

    /// For telling one item from another, whatever its mark: "~ Call Sam" is "Call Sam".
    static func key(_ text: String) -> String {
        RecallHighlights.normalised(RecallHighlights.mark(text)?.text ?? text)
    }

    /// The items naming any of `names` (people or topics, as their notes are named): by a
    /// link or the whole name, or, for people, by first name alone (a likely match).
    public static func about(_ items: [Item], people: [String] = [], topics: [String] = []) -> [Found] {
        let whole = (people + topics).filter { !$0.isEmpty }
        // By first name only for what looks like a person's name, "Sam Lee", not a group's,
        // "Ops SLT"; and only as a name is written, capitalised ("Sam", not "sam").
        let firstNames = people.compactMap { name -> String? in
            let words = name.split(separator: " ")
            guard (2...3).contains(words.count),
                  words.allSatisfy({ $0.first?.isUppercase == true && $0.dropFirst().contains(where: \.isLowercase) }),
                  let first = words.first, first.count >= 3 else { return nil }
            return String(first)
        }
        return items.compactMap { item in
            if whole.contains(where: { names(item.text, $0) }) { return Found(item: item, match: .named) }
            if firstNames.contains(where: { contains(item.text, word: $0, matchingCase: true) }) { return Found(item: item, match: .firstName) }
            return nil
        }
    }

    /// Whether the text links to the name or has it whole, as words.
    static func names(_ text: String, _ name: String) -> Bool {
        let lower = text.lowercased(), name = name.lowercased()
        for end in ["]]", "|", "#"] where lower.contains("[[" + name + end) { return true }
        return contains(text, word: name)
    }

    /// Whether the text has the words, not inside others ("Sam" isn't in "Samples").
    static func contains(_ text: String, word: String, matchingCase: Bool = false) -> Bool {
        // A plain search, checking the letters either side: quick enough for every to-do of a
        // year's weekly notes against every name, as a note opens.
        var searched = text.startIndex..<text.endIndex
        while let found = text.range(of: word, options: matchingCase ? [] : .caseInsensitive, range: searched) {
            let before = found.lowerBound > text.startIndex ? text[text.index(before: found.lowerBound)] : " "
            let after = found.upperBound < text.endIndex ? text[found.upperBound] : " "
            if !before.isLetter, !before.isNumber, !after.isLetter, !after.isNumber { return true }
            searched = found.upperBound..<text.endIndex
        }
        return false
    }

    /// Each to-do in a text: whether it's ticked, its text, and its line.
    static func tasks(in text: String) -> [(done: Bool, text: String, range: NSRange)] {
        let ns = text as NSString
        var found: [(Bool, String, NSRange)] = []
        var location = RecallHighlights.bodyStart(of: text)
        var inCode = false
        while location < ns.length {
            let lineRange = ns.lineRange(for: NSRange(location: location, length: 0))
            location = NSMaxRange(lineRange)
            var line = ns.substring(with: lineRange)
            while line.hasSuffix("\n") || line.hasSuffix("\r") { line.removeLast() }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") { inCode.toggle(); continue }
            guard !inCode, let task = RecallHighlights.task(trimmed), !task.text.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
            found.append((task.done, task.text.trimmingCharacters(in: .whitespaces), NSRange(location: lineRange.location, length: (line as NSString).length)))
        }
        return found
    }
}
