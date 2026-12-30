import Foundation

/// How notes made by Point are named: the name you see is their `title:` property, and the
/// file is named from the title, `questions-about-my-vault.md`. A meeting, weekly note or daily
/// note has its day first, `2026-11-06-design-group.md`, which sorts them in any app, unless its
/// title says a day already. (Until 22 December 2026 every name had the day the note was made;
/// those notes keep theirs.)
///
/// Only notes named this way take their title from `title:`. Every other note's title is its
/// file name, as before, even if it has a `title:` property (many notes clipped from the web
/// do, and their names mustn't change).
public enum NoteNames {
    /// A title as it goes in a file name: lowercase plain letters and digits joined by hyphens.
    /// Accents and other scripts become plain letters (`Café` gives `cafe`, `東京` gives
    /// `dong-jing`), emoji and punctuation go. Long titles stay long. Empty if nothing's left.
    public static func slug(_ title: String) -> String {
        // Other scripts to Latin letters, then to plain ones (é to e, ß to ss, Œ to OE).
        let latin = title.applyingTransform(.toLatin, reverse: false) ?? title
        let plain = latin.applyingTransform(StringTransform("Latin-ASCII"), reverse: false)
            ?? latin.applyingTransform(.stripDiacritics, reverse: false) ?? latin
        var slug = ""
        var pendingHyphen = false
        for scalar in plain.lowercased().unicodeScalars {
            // Plain letters and digits only; anything else (spaces, punctuation, emoji) parts words.
            if scalar.isASCII, CharacterSet.alphanumerics.contains(scalar) {
                if pendingHyphen, !slug.isEmpty { slug.append("-") }
                pendingHyphen = false
                slug.unicodeScalars.append(scalar)
            } else if scalar == "'" || scalar == "’" {
                continue // "Mike's" is "mikes", not "mike-s".
            } else {
                pendingHyphen = true
            }
        }
        return slug
    }

    /// The day part of a name: `2026-11-06`.
    public static func day(_ date: Date, calendar: Calendar = .current) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    /// A title without the day it starts with ("Sam Lee" for "2026-11-06 - Sam Lee"), when
    /// that's the day its `date` property says too. Nil when it's to be left whole: no day
    /// first, another day, or nothing after it.
    public static func title(_ title: String, withoutDay date: String?) -> String? {
        guard let date, let written = date.range(of: #"^\s*\d{4}-\d{2}-\d{2}(?!\d)"#, options: .regularExpression) else { return nil }
        let day = date[written].trimmingCharacters(in: .whitespaces)
        guard title.hasPrefix(day), let end = title.range(of: #"^.{10}(\s*[-–—:,]\s+|\s+)(?=[^\s\-–—:,])"#, options: .regularExpression) else { return nil }
        return String(title[end.upperBound...])
    }

    /// The types whose names have their day first.
    public static let datedTypes: Set<String> = ["meeting", "log", "weekly note", "daily note"]

    /// A new note's name (without `.md`) for its title and text: the title alone, or with a day
    /// first for a type in `datedTypes` (the day its `date` says, else the day it was made).
    public static func name(for title: String, text: String = "", typeProperty: String = "type", created: Date, calendar: Calendar = .current) -> String {
        name(for: title, day: namingDay(of: text, typeProperty: typeProperty, made: day(created, calendar: calendar)), made: day(created, calendar: calendar))
    }

    /// The day to go first in a note's name, if its type has one.
    private static func namingDay(of text: String, typeProperty: String, made: String) -> String? {
        let properties = Frontmatter.parse(text)?.properties ?? []
        func value(_ key: String) -> String? {
            properties.first { $0.key.lowercased() == key.lowercased() }?.values.first?.trimmingCharacters(in: .whitespaces)
        }
        guard let type = value(typeProperty)?.lowercased(), datedTypes.contains(type) else { return nil }
        guard let date = value("date"), let found = date.range(of: #"^\d{4}-\d{2}-\d{2}(?!\d)"#, options: .regularExpression) else { return made }
        return String(date[found])
    }

    /// `day` first, unless the title says a day itself. A title that leaves nothing to know the
    /// name by as one Point made (only emoji or numbers) has the day it was made.
    private static func name(for title: String, day: String?, made: String) -> String {
        let slug = slug(title)
        if slug.isEmpty { return made + "-untitled" }
        if slug.range(of: #"(^|-)\d{4}-\d{2}-\d{2}(-|$)"#, options: .regularExpression) != nil { return slug }
        if let day { return day + "-" + slug }
        return isSlug(slug) ? slug : made + "-" + slug
    }

    /// A new note's name until it has a title: the day and the time it was made
    /// (`2026-11-10-untitled-213809`), so two devices making notes the same day don't pick the
    /// same name (counting up, each picked the first free one it knew of).
    public static func untitledName(created: Date, calendar: Calendar = .current) -> String {
        let time = calendar.dateComponents([.hour, .minute, .second], from: created)
        return day(created, calendar: calendar) + "-untitled-"
            + String(format: "%02d%02d%02d", time.hour ?? 0, time.minute ?? 0, time.second ?? 0)
    }

    /// The name of a note Point named once it has another title: `2026-11-06-old` retitled
    /// "New" becomes `2026-11-06-new`, and `old`, `new`. One untitled until now is named as a
    /// new note is, by its `text`.
    public static func renamed(_ name: String, to title: String, text: String = "", typeProperty: String = "type", now: Date = Date()) -> String {
        let day = day(of: name), made = day ?? self.day(now)
        guard isUntitled(name) else { return self.name(for: title, day: day, made: made) }
        return self.name(for: title, day: namingDay(of: text, typeProperty: typeProperty, made: made), made: made)
    }

    /// Whether a name is one for a note with no title yet, however it's numbered
    /// (`-untitled-213809`, `-untitled-3`: the number only keeps names apart).
    static func isUntitled(_ name: String) -> Bool {
        guard let day = day(of: name) else { return false }
        return name.dropFirst(day.count + 1).range(of: #"^untitled(-\d+)?$"#, options: .regularExpression) != nil
    }

    private static let pattern = try! NSRegularExpression(pattern: #"^(\d{4}-\d{2}-\d{2})-[a-z0-9]+(?:-[a-z0-9]+)*$"#)

    /// Whether a file name (without `.md`) is one Point gave a note: a day, then a slug.
    public static func isDated(_ name: String) -> Bool { day(of: name) != nil }

    private static let slugPattern = try! NSRegularExpression(pattern: #"^(?=.*[a-z])[a-z0-9]+(?:-[a-z0-9]+)*$"#)

    /// Whether a name could be one Point made without a day: a slug, with a letter in it (so not
    /// a daily note, `2026-11-06`). Whether it is depends on its title: see `says`.
    public static func isSlug(_ name: String) -> Bool {
        slugPattern.firstMatch(in: name, range: NSRange(location: 0, length: (name as NSString).length)) != nil
    }

    /// Whether a name is one made from this title, with a day or a number to keep it apart or not.
    public static func says(_ name: String, _ title: String) -> Bool {
        let slug = slug(title)
        guard !slug.isEmpty else { return false }
        for name in [name, day(of: name).map { String(name.dropFirst($0.count + 1)) }].compactMap({ $0 }) {
            if name == slug { return true }
            if name.hasPrefix(slug + "-"), name.dropFirst(slug.count + 1).allSatisfy({ ("0"..."9").contains($0) }) { return true }
        }
        return false
    }

    /// Whether Point named a note, so its title is its `title:`, not its file name: a day and a
    /// slug, or a slug made from its title.
    public static func isPointNamed(_ name: String, title: String?) -> Bool {
        isDated(name) || (isSlug(name) && title.map { says(name, $0) } == true)
    }

    /// Whether Point named a note, given its text.
    public static func isPointNamed(_ name: String, text: String) -> Bool {
        isDated(name) || (isSlug(name) && isPointNamed(name, title: title(in: text)))
    }

    /// The day a Point-named note was made, from its name.
    public static func day(of name: String) -> String? {
        let ns = name as NSString
        guard let match = pattern.firstMatch(in: name, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return ns.substring(with: match.range(at: 1))
    }

    /// The title to show for a Point-named note whose `title:` can't be read (not downloaded
    /// yet, say): its name without the day, in words.
    public static func fallbackTitle(for name: String) -> String {
        guard let day = day(of: name) else { return name }
        if isUntitled(name) { return "Untitled" }
        let words = name.dropFirst(day.count + 1).replacingOccurrences(of: "-", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// A note's `title:` property, if it has one that isn't empty.
    public static func title(in text: String) -> String? {
        guard let property = Frontmatter.parse(text)?.properties.first(where: { $0.key.lowercased() == "title" }),
              let value = property.values.first?.trimmingCharacters(in: .whitespaces), !value.isEmpty else { return nil }
        return value
    }

    /// The title to show for the note named `name` at `url`: for a Point-named note, its
    /// `title:` (read from the file's start), else its name.
    public static func shownTitle(name: String, url: URL, isDownloaded: Bool = true) -> String {
        guard isDated(name) else {
            // A name without a day is Point's only if its title says the same.
            guard isSlug(name), isDownloaded, let text = readStart(of: url), let title = title(in: text), says(name, title) else { return name }
            return title
        }
        guard isDownloaded, let text = readStart(of: url), let title = title(in: text) else { return fallbackTitle(for: name) }
        return title
    }

    /// The start of a file, enough for its frontmatter.
    private static func readStart(of url: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        guard let data = try? handle.read(upToCount: 16_384) else { return nil }
        return String(decoding: data, as: UTF8.self)
    }

    /// The edit that sets a note's `title:`: the value changed where it is, or the property
    /// added first in its frontmatter, or frontmatter made for it.
    public static func edit(settingTitle title: String, in text: String) -> (NSRange, String) {
        let value = title.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "\n", with: " ")
        guard let frontmatter = Frontmatter.parse(text) else {
            return (NSRange(location: 0, length: 0), "---\n" + Frontmatter.yaml(key: "title", values: [value], isList: false) + "---\n")
        }
        if let existing = frontmatter.properties.first(where: { $0.key.lowercased() == "title" }) {
            return frontmatter.edit(setting: existing.key, to: [value], isList: false)
        }
        // First, just after the opening `---`.
        let ns = text as NSString
        let opening = ns.lineRange(for: NSRange(location: frontmatter.range.location, length: 0))
        return (NSRange(location: NSMaxRange(opening), length: 0), Frontmatter.yaml(key: "title", values: [value], isList: false))
    }

    /// A note's text with its `title:` set.
    public static func settingTitle(_ title: String, in text: String) -> String {
        let (range, replacement) = edit(settingTitle: title, in: text)
        return (text as NSString).replacingCharacters(in: range, with: replacement)
    }
}
