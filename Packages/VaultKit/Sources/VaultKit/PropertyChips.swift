import Foundation

/// A note's properties as the line of chips under its title: in the order its type's template
/// has them, with a prompt for one or two the type expects and the note lacks. What's kept for
/// the record (`created`, `updated`), what repeats the title and what's empty stay in the table.
public struct PropertyChips: Equatable, Sendable {
    public struct Chip: Equatable, Sendable, Identifiable {
        /// The note's own spelling, or the template's for one it lacks.
        public var key: String
        /// Nil when the note doesn't have it.
        public var property: Frontmatter.Property?
        /// Has no value yet: shown dashed, as "+ people".
        public var isPrompt: Bool
        /// The same before and after it's given a value, so an open editor stays open.
        public var id: String { (property?.occurrence ?? 1) == 1 ? key.lowercased() : "\(key.lowercased()) \(property!.occurrence)" }
    }

    public var chips: [Chip]
    /// How many of the note's properties aren't among the chips.
    public var others: Int

    /// Kept by Point and the clipper, not read each time.
    static let recordKeeping: Set<String> = ["created", "updated", "modified", "cssclasses"]
    static let mostPrompts = 3
    /// A sentence or two, too long for a chip: the Mac shows it as a line under the title.
    public static let description = "description"

    /// - Parameters:
    ///   - order: the type's properties, in its template's order.
    ///   - prompts: which of those to ask for when they're missing.
    public init(_ frontmatter: Frontmatter, title: String, order: [String] = [], prompts: [String] = []) {
        let places = Dictionary(order.enumerated().map { ($1.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })
        let wanted = Set(prompts.map { $0.lowercased() })
        var found: [(place: Int, chip: Chip)] = []
        for (index, property) in frontmatter.properties.enumerated() {
            let key = property.key.lowercased()
            let isEmpty = Self.isEmpty(property)
            if isEmpty ? !wanted.contains(key) : Self.isLeftOut(property, title: title) { continue }
            found.append((places[key] ?? order.count + index, Chip(key: property.key, property: property, isPrompt: isEmpty)))
        }
        let present = Set(frontmatter.properties.map { $0.key.lowercased() })
        for name in order where wanted.contains(name.lowercased()) && !present.contains(name.lowercased()) {
            found.append((places[name.lowercased()] ?? 0, Chip(key: name, property: nil, isPrompt: true)))
        }
        found.sort { $0.place < $1.place }
        var asked = 0
        chips = found.map(\.chip).filter { chip in
            guard chip.isPrompt else { return true }
            asked += 1
            return asked <= Self.mostPrompts
        }
        others = frontmatter.properties.count { $0.key.lowercased() != Self.description } - chips.filter { $0.property != nil }.count
    }

    static func isEmpty(_ property: Frontmatter.Property) -> Bool {
        property.values.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty } && !isNested(property)
    }

    /// YAML inside YAML, which only the text can edit.
    static func isNested(_ property: Frontmatter.Property) -> Bool {
        !property.isList && property.values.isEmpty && property.range.length > property.key.utf16.count + 3
    }

    private static func isLeftOut(_ property: Frontmatter.Property, title: String) -> Bool {
        let key = property.key.lowercased()
        if recordKeeping.contains(key) || key == description || isNested(property) { return true }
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
