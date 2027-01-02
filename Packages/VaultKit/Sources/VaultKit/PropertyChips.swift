import Foundation

/// A note's properties as its header has them: a line of facts under the title (what it is, then
/// who, when, where it's from, in the note's own order), and its tags as chips. What's kept for
/// the record (`created`) and the title are left out (`rest`): the card, which is the line
/// unfolded, has them (`Card`). What's empty is never hidden: one or two are named, more are counted.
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
    /// How many are empty, when there are too many to name.
    public var emptyCount = 0
    /// The first of those, where the card opens for them.
    public var firstEmpty: String?
    /// What says the note's been read, when it hasn't: its own property, or the one to give it.
    public var unread: Chip?
    /// What the line leaves out, in the note's order.
    public var rest: [Frontmatter.Property]
    /// What its type expects and it doesn't have, to offer when adding one.
    public var missing: [String]

    /// All of them, in the order they're gone through.
    public var chips: [Chip] { facts + (tags.map { [$0] } ?? []) }

    /// Kept by Point and the clipper, or for finding the note, not read each time.
    static let recordKeeping: Set<String> = ["created", "updated", "modified", "cssclasses", "aliases", "alias"]
    /// The most empty properties to name, not count.
    static let mostNamed = 2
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
    ///   - prompts: which of those to offer when the note lacks them (`missing`).
    ///   - typeKey: the property that says what type a note is.
    ///   - asks: asked for whether or not the note has them (a note with none, for its type).
    ///   - readKey: the property that says a note of its type has been read: empty, it's `unread`,
    ///     not something to fill in.
    public init(_ frontmatter: Frontmatter, title: String, order: [String] = [], prompts: [String] = [], typeKey: String = "type", asks: [String] = [], readKey: String? = nil) {
        let wanted = Set((prompts + asks).map { $0.lowercased() })
        let present = Set(frontmatter.properties.map { $0.key.lowercased() })
        let descriptionID = Self.description(in: frontmatter)?.id, readKey = readKey?.lowercased()
        let empty = frontmatter.properties.filter { $0.id != descriptionID && $0.key.lowercased() != readKey && Self.isEmpty($0) }
        let namesEmpty = empty.count <= Self.mostNamed
        var facts = asks.filter { !present.contains($0.lowercased()) }.map { Chip(key: $0, property: nil, isPrompt: true) }
        var tags: Chip?, rest: [Frontmatter.Property] = []
        for property in frontmatter.properties {
            let key = property.key.lowercased(), isEmpty = Self.isEmpty(property)
            if key == readKey, isEmpty {
                unread = Chip(key: property.key, property: property, isPrompt: true)
                continue
            }
            let isLeftOut = property.id == descriptionID || (key == Self.tagsKey && tags != nil)
                || (isEmpty ? !namesEmpty : key == "title" || Self.isRecord(property))
            if isLeftOut {
                rest.append(property)
                continue
            }
            let chip = Chip(key: property.key, property: property, isPrompt: isEmpty)
            if key == Self.tagsKey { tags = chip } else if key == typeKey.lowercased(), property.occurrence == 1 { facts.insert(chip, at: 0) } else { facts.append(chip) }
        }
        if let readKey, !present.contains(readKey) { unread = Chip(key: readKey, property: nil, isPrompt: true) }
        if !namesEmpty { (emptyCount, firstEmpty) = (empty.count, empty.first?.id) }
        (self.facts, self.tags, self.rest) = (facts, tags, rest)
        missing = order.filter { wanted.contains($0.lowercased()) && !present.contains($0.lowercased()) }
    }

    public static func isEmpty(_ property: Frontmatter.Property) -> Bool {
        property.values.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty } && !isNested(property)
    }

    /// YAML inside YAML, which only the text can edit.
    public static func isNested(_ property: Frontmatter.Property) -> Bool {
        !property.isList && property.values.isEmpty && property.range.length > property.key.utf16.count + 3
    }

    private static func isRecord(_ property: Frontmatter.Property) -> Bool {
        recordKeeping.contains(property.key.lowercased()) || isNested(property)
    }

    /// All of a note's properties, as the card under its title has them, a row each: what the
    /// note is, then its own in the file's order, its dates in the order they happen.
    public struct Card: Equatable, Sendable {
        public var rows: [Frontmatter.Property] = []
        /// (Its description has a line of its own, under the title, and a `title` that's the
        /// note's own name says nothing new.)
        public init(_ frontmatter: Frontmatter, title: String, typeKey: String = "type") {
            let descriptionID = PropertyChips.description(in: frontmatter)?.id
            for property in PropertyChips.inOrder(frontmatter.properties, typeKey: typeKey) where property.id != descriptionID {
                let key = property.key.lowercased()
                if key == "title", property.values.first?.caseInsensitiveCompare(title) == .orderedSame { continue }
                rows.append(property)
            }
        }
    }

    /// The dates kept about a note, in the order they happen: made (`saved`, for some clips),
    /// read, then changed.
    static let dateOrder = ["created": 0, "saved": 0, "read": 1, "updated": 2, "modified": 2]

    /// Properties as they're listed: the type first, then the file's order, with the dates among them in the order they happen
    /// (`created`, `read`, `updated`), in the places the dates have.
    public static func inOrder(_ properties: [Frontmatter.Property], typeKey: String = "type") -> [Frontmatter.Property] {
        let places = properties.indices.filter { dateOrder[properties[$0].key.lowercased()] != nil }
        let sorted = places.sorted { a, b in
            (dateOrder[properties[a].key.lowercased()]!, a) < (dateOrder[properties[b].key.lowercased()]!, b)
        }
        var result = properties
        for (place, source) in zip(places, sorted) { result[place] = properties[source] }
        if let type = result.firstIndex(where: { $0.key.lowercased() == typeKey.lowercased() && $0.occurrence == 1 }) {
            result.insert(result.remove(at: type), at: 0)
        }
        return result
    }

    /// Where a date being added goes: as near to `wanted` as it can, after those that happen
    /// before it and before those that happen after. Nil for what isn't one of these dates.
    static func datePlace(for key: String, in frontmatter: Frontmatter, wanted: Int) -> Int? {
        guard let own = dateOrder[key.lowercased()] else { return nil }
        let ranks = frontmatter.properties.map { dateOrder[$0.key.lowercased()] }
        let first = ranks.lastIndex { $0.map { $0 < own } ?? false }.map { $0 + 1 } ?? 0
        let last = ranks.firstIndex { $0.map { $0 > own } ?? false } ?? ranks.count
        return max(first, min(wanted, last))
    }

    /// Where a property being added goes among a note's own, to keep the template's order: just
    /// after the nearest one the template has before it. Nil to leave it last. A date goes where
    /// it comes among the note's others, whatever the template's order.
    public static func place(for key: String, in frontmatter: Frontmatter, order: [String]) -> Int? {
        let wanted = templatePlace(for: key, in: frontmatter, order: order), count = frontmatter.properties.count
        guard let place = datePlace(for: key, in: frontmatter, wanted: wanted ?? count) else { return wanted }
        return place < count ? place : nil
    }

    private static func templatePlace(for key: String, in frontmatter: Frontmatter, order: [String]) -> Int? {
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

    /// The text with its date brought up to now, if what's under the properties differs from
    /// `saved`: for a change written straight to the file, not typed in an editor.
    public static func stamped(_ text: String, saved: String, now: Date = Date(), calendar: Calendar = .current) -> String {
        edit(text, saved: saved, now: now, calendar: calendar).map { (text as NSString).replacingCharacters(in: $0.0, with: $0.1) } ?? text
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
