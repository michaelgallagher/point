import Foundation

/// How a list of tags is sorted. Nested tags stay under theirs: each level's sorted by itself.
public enum TagSort: String, CaseIterable, Sendable {
    case name
    /// Those with the most notes first.
    case notes
    /// The one whose notes were edited last first.
    case edited

    /// Tags in order; any two alike in it, by name.
    /// - Parameters:
    ///   - counts: how many notes each has, by its name in lower case.
    ///   - newest: when a note of each was last edited, likewise.
    public func sorted(_ tags: [String], counts: [String: Int], newest: [String: Date]) -> [String] {
        func byName(_ a: String, _ b: String) -> Bool { a.localizedStandardCompare(b) == .orderedAscending }
        switch self {
        case .name: return tags.sorted(by: byName)
        case .notes: return Self.sorted(tags, by: { counts[$0] ?? 0 }, then: byName)
        case .edited: return Self.sorted(tags, by: { newest[$0] ?? .distantPast }, then: byName)
        }
    }

    private static func sorted<Value: Comparable>(_ tags: [String], by value: (String) -> Value, then: (String, String) -> Bool) -> [String] {
        tags.map { ($0, value($0.lowercased())) }.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : then($0.0, $1.0) }.map(\.0)
    }
}

extension TopicTree {
    /// When a note about each tag, or anything nested in it, was last edited, by the tag's name
    /// in lower case.
    public func newest(ofNotes notes: some Sequence<([String], Date)>) -> [String: Date] {
        var newest: [String: Date] = [:], known: [String: [String]] = [:]
        for (tags, date) in notes {
            for tag in tags {
                let key = tag.lowercased()
                let all = known[key] ?? [key] + above(key).map { $0.lowercased() }
                known[key] = all
                for tag in all where date > newest[tag] ?? .distantPast { newest[tag] = date }
            }
        }
        return newest
    }
}
