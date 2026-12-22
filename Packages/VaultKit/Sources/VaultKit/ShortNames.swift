import Foundation

/// People's names cut short to show in little room: "Sam Lee" as "Sam L". Two people it would
/// call the same keep their full names, as does anything that isn't plainly a person's name
/// (one word, "Design team", "App SLT").
public struct ShortNames: Equatable, Sendable {
    /// Short names more than one person would have, lowercased.
    private let shared: Set<String>

    /// `people` is everyone they could be mixed up with.
    public init(people: some Sequence<String> = []) {
        var names: [String: Set<String>] = [:]
        for name in people {
            guard let short = Self.short(name) else { continue }
            names[Self.folded(short), default: []].insert(Self.folded(name))
        }
        shared = Set(names.filter { $0.value.count > 1 }.keys)
    }

    public func shown(_ name: String) -> String {
        guard let short = Self.short(name), !shared.contains(Self.folded(short)) else { return name }
        return short
    }

    private static func folded(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespaces).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// Small words within a surname ("Ana de la Cruz").
    private static let particles: Set<String> = ["de", "da", "do", "dos", "del", "della", "di", "la", "le", "van", "von", "der", "den", "ten", "bin", "al", "el", "y"]

    /// First name and the last one's initial; nil for what isn't plainly a person's name.
    static func short(_ name: String) -> String? {
        let words = name.split(whereSeparator: \.isWhitespace)
        guard (2...5).contains(words.count), let first = words.first, let last = words.last, let initial = last.first else { return nil }
        for (index, word) in words.enumerated() {
            if index > 0, index < words.count - 1, particles.contains(word.lowercased()) { continue }
            guard let start = word.first, start.isUppercase,
                  word.allSatisfy({ $0.isLetter || "'’-.".contains($0) }),
                  // Capitals throughout are an acronym; one letter is an initial.
                  word.count == 1 || word.contains(where: \.isLowercase) else { return nil }
        }
        return "\(first) \(initial)"
    }
}
