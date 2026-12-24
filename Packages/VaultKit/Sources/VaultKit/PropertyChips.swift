import Foundation

/// A note's properties as its header has them: a line of facts under the title (who, when,
/// where it's from), and its tags as chips. Both follow the note's own order, which is the full
/// list's too, so moving one there moves it here. What's kept for the record (`created`), the
/// type, what repeats the title and what's empty are only in the full list (`rest`).
public struct PropertyChips: Equatable, Sendable {
    public struct Chip: Equatable, Sendable, Identifiable {
        /// The note's own spelling, or the template's for one it lacks.
        public var key: String
        /// Nil when the note doesn't have it.
        public var property: Frontmatter.Property?
        /// Has no value yet: shown faintly, as "+ people".
        public var isPrompt: Bool
        /// The same before and after it's given a value, so an open editor stays open.
        public var id: String { (property?.occurrence ?? 1) == 1 ? key.lowercased() : "\(key.lowercased()) \(property!.occurrence)" }

        public init(key: String, property: Frontmatter.Property?, isPrompt: Bool) {
            (self.key, self.property, self.isPrompt) = (key, property, isPrompt)
        }
    }

    public var facts: [Chip]
    /// The note's tags, or a prompt for them.
    public var tags: Chip?
    /// What the header leaves out, in the note's order.
    public var rest: [Frontmatter.Property]
    /// What its type expects and it doesn't have, to offer when adding one.
    public var missing: [String]

    /// All of them, in the order they're gone through.
    public var chips: [Chip] { facts + (tags.map { [$0] } ?? []) }

    /// Kept by Point and the clipper, or for finding the note, not read each time.
    static let recordKeeping: Set<String> = ["created", "updated", "modified", "cssclasses", "aliases", "alias"]
    static let mostPrompts = 3
    public static let tagsKey = "tags"
    /// A sentence or two, too long for the line of facts: shown on its own under the title.
    public static let description = "description"
    static let descriptions = [description, "tl;dr"]

    /// The property that's the line under the title: `description`, or else `tl;dr`.
    public static func description(in frontmatter: Frontmatter?) -> Frontmatter.Property? {
        descriptions.lazy.compactMap { key in frontmatter?.properties.first { $0.key.lowercased() == key } }.first
    }

    /// - Parameters:
    ///   - order: the type's properties, in its template's order.
    ///   - prompts: which of those to ask for: in place, for one the note has with nothing in
    ///     it, else among `missing`.
    ///   - typeKey: the property that says what type a note is.
    ///   - asks: asked for whether or not the note has them (a note with none, for its type).
    public init(_ frontmatter: Frontmatter, title: String, order: [String] = [], prompts: [String] = [], typeKey: String = "type", asks: [String] = []) {
        let wanted = Set((prompts + asks).map { $0.lowercased() })
        let present = Set(frontmatter.properties.map { $0.key.lowercased() })
        let descriptionKey = Self.description(in: frontmatter)?.key.lowercased()
        var facts = asks.filter { !present.contains($0.lowercased()) }.map { Chip(key: $0, property: nil, isPrompt: true) }
        var tags: Chip?, rest: [Frontmatter.Property] = [], asked = facts.count
        for property in frontmatter.properties {
            let key = property.key.lowercased(), isEmpty = Self.isEmpty(property)
            let isLeftOut = key == descriptionKey || (key == typeKey.lowercased() && !asks.contains { $0.lowercased() == key }) || Self.isRecord(property, title: title)
            if isLeftOut || (isEmpty && (!wanted.contains(key) || asked >= Self.mostPrompts)) || (key == Self.tagsKey && tags != nil) {
                rest.append(property)
                continue
            }
            if isEmpty { asked += 1 }
            let chip = Chip(key: property.key, property: property, isPrompt: isEmpty)
            if key == Self.tagsKey { tags = chip } else { facts.append(chip) }
        }
        (self.facts, self.tags, self.rest) = (facts, tags, rest)
        missing = order.filter { wanted.contains($0.lowercased()) && !present.contains($0.lowercased()) }
    }

    static func isEmpty(_ property: Frontmatter.Property) -> Bool {
        property.values.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty } && !isNested(property)
    }

    /// YAML inside YAML, which only the text can edit.
    static func isNested(_ property: Frontmatter.Property) -> Bool {
        !property.isList && property.values.isEmpty && property.range.length > property.key.utf16.count + 3
    }

    private static func isRecord(_ property: Frontmatter.Property, title: String) -> Bool {
        let key = property.key.lowercased()
        if recordKeeping.contains(key) || isNested(property) { return true }
        return key == "title" && property.values.first?.caseInsensitiveCompare(title) == .orderedSame
    }

    /// Where a property being added goes among a note's own, to keep the template's order: just
    /// after the nearest one the template has before it. Nil to leave it last.
    public static func place(for key: String, in frontmatter: Frontmatter, order: [String]) -> Int? {
        let order = order.map { $0.lowercased() }
        guard let own = order.firstIndex(of: key.lowercased()) else { return nil }
        let keys = frontmatter.properties.map { $0.key.lowercased() }
        for earlier in order[..<own].reversed() {
            if let index = keys.firstIndex(of: earlier) { return index + 1 }
        }
        return order[own...].contains(where: keys.contains) ? 0 : nil
    }
}

/// Keeps a note's `updated` date: set to now when the note's text (not only its properties)
/// is edited, in the way the date's already written. Only for a note that has the property.
public enum UpdatedStamp {
    static let names: Set<String> = ["updated", "modified"]
    /// A date with a time is kept to about this.
    static let freshness: TimeInterval = 5 * 60

    /// Whether a note's date is behind: cheap, so it can be asked at each keystroke.
    public static func isStale(_ frontmatter: Frontmatter?, now: Date = Date(), calendar: Calendar = .current) -> Bool {
        stale(frontmatter, now: now, calendar: calendar) != nil
    }

    /// The edit that brings the date up to now, if the text under the properties differs from
    /// `saved`. Nil when there's nothing to do.
    public static func edit(_ text: String, saved: String, now: Date = Date(), calendar: Calendar = .current) -> (NSRange, String)? {
        guard let frontmatter = Frontmatter.parse(text), let property = stale(frontmatter, now: now, calendar: calendar),
              let before = Frontmatter.parse(saved),
              (text as NSString).substring(from: NSMaxRange(frontmatter.range)) != (saved as NSString).substring(from: NSMaxRange(before.range))
        else { return nil }
        let value = property.values.first.flatMap { PropertyDate.parse($0, calendar: calendar) }
        return frontmatter.edit(setting: property.key, to: [PropertyDate.format(now, like: value, calendar: calendar)], isList: false)
    }

    private static func stale(_ frontmatter: Frontmatter?, now: Date, calendar: Calendar) -> Frontmatter.Property? {
        guard let property = frontmatter?.properties.first(where: { names.contains($0.key.lowercased()) }), !property.isList else { return nil }
        let written = property.values.first?.trimmingCharacters(in: .whitespaces) ?? ""
        if written.isEmpty { return property }
        // Something other than a date is left as it is.
        guard let value = PropertyDate.parse(written, calendar: calendar) else { return nil }
        if value.hasTime { return now.timeIntervalSince(value.date) > freshness ? property : nil }
        return value.date < calendar.startOfDay(for: now) ? property : nil
    }
}
