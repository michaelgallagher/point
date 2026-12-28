import Foundation

/// Whether a note's properties start as a card, with a row for each, or folded into a line, by
/// the note's type. A type starts open if it says so in the kinds file, or if its template has
/// many. Folding or unfolding one note's is remembered for its type, until how the type starts
/// changes.
public struct PropertyFolding: Codable, Equatable, Sendable {
    private struct Choice: Codable, Equatable, Sendable {
        var isOpen: Bool
        /// How the type started when it was chosen.
        var start: Bool
    }

    /// A type whose template has at least this many starts open.
    public static let many = 8

    /// The types that start open, in lowercase.
    private var open: Set<String> = []
    private var choices: [String: Choice] = [:]

    public init() {}

    private static func name(_ type: String) -> String { type.trimmingCharacters(in: .whitespaces).lowercased() }

    public func isOpen(_ type: String) -> Bool {
        let name = Self.name(type), start = open.contains(name)
        guard let choice = choices[name], choice.start == start else { return start }
        return choice.isOpen
    }

    public mutating func choose(_ isOpen: Bool, for type: String) {
        let name = Self.name(type), start = open.contains(name)
        choices[name] = isOpen == start ? nil : Choice(isOpen: isOpen, start: start)
    }

    /// Works out how each type starts, from the kinds file and its template's properties (by
    /// type, in lowercase).
    public mutating func setStarts(_ kinds: NoteKinds, templates: [String: [String]]) {
        open = Set(kinds.kinds.filter { kind in
            switch kind.properties?.trimmingCharacters(in: .whitespaces).lowercased() {
            case "open": true
            case "folded": false
            default: (templates[Self.name(kind.name)]?.count ?? 0) >= Self.many
            }
        }.map { Self.name($0.name) })
    }
}

/// A property as it's typed to add it: a name, or a name and its value (`published: 2019`), as in
/// the search field. A web address alone is the note's source.
public struct PropertyEntry: Equatable, Sendable {
    public var name: String
    /// Nil until there's a colon.
    public var value: String?

    public init(_ typed: String) {
        let typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        let lowered = typed.lowercased()
        if lowered.hasPrefix("http://") || lowered.hasPrefix("https://"), !typed.contains(where: \.isWhitespace) {
            (name, value) = ("source", typed)
        } else if let colon = typed.firstIndex(of: ":") {
            name = typed[..<colon].trimmingCharacters(in: .whitespaces)
            let rest = typed[typed.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            value = rest.isEmpty ? nil : rest
        } else {
            (name, value) = (typed, nil)
        }
    }

    /// The type a new name's value looks like.
    public static func type(of value: String) -> PropertyType {
        if Double(value) != nil { return .number }
        if ["true", "false"].contains(value.lowercased()) { return .checkbox }
        if let date = PropertyDate.parse(value) { return date.hasTime ? .datetime : .date }
        return .text
    }

    /// What's typed, as values of a type. Nil if it can't be one: a number that isn't.
    public static func values(_ value: String, as type: PropertyType, now: Date = Date()) -> [String]? {
        switch type {
        case .number: return Double(value) == nil ? nil : [value]
        case .checkbox: return ["true", "false"].contains(value.lowercased()) ? [value.lowercased()] : nil
        case .date, .datetime:
            if value.lowercased() == "today" { return [PropertyDate.format(now, like: PropertyDate.Value(date: now, hasTime: type == .datetime))] }
            return PropertyDate.parse(value) == nil ? nil : [value]
        case .list, .aliases, .tags:
            return value.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }
                .map { type == .tags && $0.hasPrefix("#") ? String($0.dropFirst()) : $0 }.filter { !$0.isEmpty }
        case .text: return [value]
        }
    }
}
