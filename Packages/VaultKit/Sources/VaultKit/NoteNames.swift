import Foundation

/// How notes are named: a note's title is its `title:` property if it has one, whoever named
/// it, and its file's name if it doesn't. Point names a file exactly as its note's title,
/// `Books - 2027.md`, and gives the note a `title:` only when its file can't be named that: a
/// title with a slash or a colon, say, or one another note has (`Books 2.md`, `title: Books`).
///
/// (From 6 November 2026 until 1 January 2027, Point named files with slugs of their titles,
/// `books-2027.md`, some with a day first. They keep their names, and their `title:`.)
public enum NoteNames {
    /// A title as typed, on one line, without spaces at its ends or doubled within it.
    public static func cleaned(_ title: String) -> String {
        title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }

    /// The name (without `.md`) a title gives its file: the title itself, or the nearest a file
    /// can have. Empty if nothing's left of it, or it'd be taken for a note with no title yet.
    public static func fileName(for title: String) -> String {
        var name = NoteFiles.sanitizedTitle(title)
        // `[[notes.md]]` is a link to `notes`.
        while name.lowercased().hasSuffix(".md") { name = String(name.dropLast(3)).trimmingCharacters(in: .whitespaces) }
        return isUntitled(name) ? "" : name
    }

    /// The title of a note with no `title:`: its file's name.
    public static func title(ofFileNamed name: String) -> String { isUntitled(name) ? "Untitled" : name }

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

    /// The day to put in the `date` of a note being given a title, so it's still known by its day:
    /// for a type in `datedTypes` with no `date`, whose title says no day. `name` is the name it
    /// has now, whose day it keeps; `made` is for one not named until now.
    static func dayToKeep(for title: String, text: String, typeProperty: String, name: String?, made: Date) -> String? {
        let properties = Frontmatter.parse(text)?.properties ?? []
        func value(_ key: String) -> String? {
            properties.first { $0.key.lowercased() == key.lowercased() }?.values.first?.trimmingCharacters(in: .whitespaces)
        }
        guard let type = value(typeProperty)?.lowercased(), datedTypes.contains(type), (value("date") ?? "").isEmpty,
              title.range(of: #"(?<!\d)\d{4}-\d{2}-\d{2}(?!\d)"#, options: .regularExpression) == nil else { return nil }
        if let name, let found = name.range(of: #"^\d{4}-\d{2}-\d{2}(?!\d)"#, options: .regularExpression) { return String(name[found]) }
        return name.map(isUntitled) ?? true ? day(made) : nil
    }

    /// A new note's name until it has a title: the day and the time it was made
    /// (`2026-11-10-untitled-213809`), so two devices making notes the same day don't pick the
    /// same name (counting up, each picked the first free one it knew of).
    public static func untitledName(created: Date, calendar: Calendar = .current) -> String {
        let time = calendar.dateComponents([.hour, .minute, .second], from: created)
        return day(created, calendar: calendar) + "-untitled-"
            + String(format: "%02d%02d%02d", time.hour ?? 0, time.minute ?? 0, time.second ?? 0)
    }

    /// Whether a name is one for a note with no title yet, however it's numbered
    /// (`-untitled-213809`, `-untitled-3`: the number only keeps names apart).
    public static func isUntitled(_ name: String) -> Bool {
        name.range(of: #"^\d{4}-\d{2}-\d{2}-untitled(-\d+)?( \d+)?$"#, options: .regularExpression) != nil
    }

    private static let pattern = try! NSRegularExpression(pattern: #"^(\d{4}-\d{2}-\d{2})-[a-z0-9]+(?:-[a-z0-9]+)*$"#)

    /// Whether a file name (without `.md`) is a day, then a slug, as Point once named notes.
    public static func isDated(_ name: String) -> Bool { day(of: name) != nil }

    private static let slugPattern = try! NSRegularExpression(pattern: #"^(?=.*[a-z])[a-z0-9]+(?:-[a-z0-9]+)*$"#)

    /// Whether a name is a slug, with a letter in it (so not a daily note, `2026-11-06`).
    public static func isSlug(_ name: String) -> Bool {
        slugPattern.firstMatch(in: name, range: NSRange(location: 0, length: (name as NSString).length)) != nil
    }

    /// The day in a name that's a day, then a slug.
    public static func day(of name: String) -> String? {
        let ns = name as NSString
        guard let match = pattern.firstMatch(in: name, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return ns.substring(with: match.range(at: 1))
    }

    /// The title to show for a note whose text isn't here yet (iCloud hasn't brought it), so it
    /// may have a `title:`: its name, or for a day and a slug, the slug in words.
    public static func fallbackTitle(for name: String) -> String {
        guard !isUntitled(name), let day = day(of: name) else { return title(ofFileNamed: name) }
        let words = name.dropFirst(day.count + 1).replacingOccurrences(of: "-", with: " ")
        return words.prefix(1).uppercased() + words.dropFirst()
    }

    /// A note's `title:` property, if it has one that says something: not one left empty, nor a
    /// template's, to be filled in (`{{title}}`).
    public static func title(in text: String) -> String? { Frontmatter.parse(text).flatMap(title(in:)) }

    public static func title(in frontmatter: Frontmatter) -> String? {
        guard let property = frontmatter.properties.first(where: { $0.key.lowercased() == "title" }), !property.isList,
              let value = property.values.first?.trimmingCharacters(in: .whitespaces), !value.isEmpty,
              !value.contains("{{"), !value.contains("<%"),
              // (Text on the lines after it, which isn't read.)
              value.range(of: #"^[|>][+-]?\d?$"#, options: .regularExpression) == nil else { return nil }
        return value
    }

    /// The title to show for the note named `name` at `url`: its `title:` (read from the file's
    /// start), else its name. A conflict copy, which has the note's own `title:` in it, is still
    /// called one (see `NoteWriter.conflictCopyURL`).
    public static func shownTitle(name: String, url: URL, isDownloaded: Bool = true) -> String {
        switch isDownloaded ? NoteStart.title(of: url) : .unknown {
        case .title(let title):
            title + (name.range(of: #" \(conflict \d{4}-\d{2}-\d{2} \d{6}\)( \d+)?$"#, options: .regularExpression).map { String(name[$0]) } ?? "")
        case .none: title(ofFileNamed: name)
        case .unknown: fallbackTitle(for: name)
        }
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

    /// A note's text without its `title:`, nor its frontmatter if that's all there was in it.
    public static func removingTitle(from text: String) -> String {
        var text = text
        while let frontmatter = Frontmatter.parse(text), let property = frontmatter.properties.first(where: { $0.key.lowercased() == "title" }) {
            let ns = text as NSString
            let rest = ns.replacingCharacters(in: property.range, with: "")
            guard frontmatter.properties.count == 1, let left = Frontmatter.parse(rest),
                  left.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                text = rest
                continue
            }
            // The line its closing `---` is on goes whole.
            return (rest as NSString).substring(from: NSMaxRange((rest as NSString).lineRange(for: NSRange(location: NSMaxRange(left.range) - 1, length: 0))))
        }
        return text
    }

    /// The one edit that makes `text` into `new`: what's between the ends they share.
    public static func edit(from text: String, to new: String) -> (NSRange, String) {
        let old = text as NSString, new = new as NSString
        let most = min(old.length, new.length)
        var start = 0, end = 0
        while start < most, old.character(at: start) == new.character(at: start) { start += 1 }
        while end < most - start, old.character(at: old.length - 1 - end) == new.character(at: new.length - 1 - end) { end += 1 }
        // Never through the middle of a character (an emoji's two halves, or a letter and its accent).
        if start > 0 {
            if start < old.length { start = min(start, old.rangeOfComposedCharacterSequence(at: start).location) }
            if start < new.length { start = min(start, new.rangeOfComposedCharacterSequence(at: start).location) }
        }
        func whole(_ text: NSString) -> Int {
            let at = text.length - end
            guard at > 0, at < text.length else { return end }
            let character = text.rangeOfComposedCharacterSequence(at: at)
            return character.location == at ? end : text.length - NSMaxRange(character)
        }
        end = min(whole(old), whole(new))
        return (NSRange(location: start, length: old.length - start - end),
                new.substring(with: NSRange(location: start, length: new.length - start - end)))
    }
}
