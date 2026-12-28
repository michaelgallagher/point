import Foundation

/// The part of someone's name their family shares, to sort by: "Sam van der Berg" is under
/// "van der Berg". Read by the system's own parser, and checked, as it gets some backwards.
/// A guess: "Ann Cole Park" could be either's.
public struct SurnameReader {
    private let formatter = PersonNameComponentsFormatter()

    public init() {}

    /// Lower-case words that belong to the surname after them.
    private static let particles: Set<String> = [
        "af", "al", "bin", "da", "das", "de", "del", "della", "den", "der", "di", "do", "dos", "du", "el", "ibn", "la", "le", "ten", "ter", "van", "von", "zu",
    ]

    /// As it's written in the name; the whole name for someone with only one.
    public func surname(of name: String) -> String {
        if let family = formatter.personNameComponents(from: name)?.familyName, Self.ends(name, with: family) { return family }
        // The last word, with any "van" or "de" before it, leaving out a note after the name.
        let bare = name.prefix { !"(,".contains($0) }
        let words = bare.split(whereSeparator: \.isWhitespace)
        guard words.count > 1 else { return name }
        var start = words.count - 1
        while start > 1, Self.particles.contains(String(words[start - 1])) { start -= 1 }
        return String(bare[words[start].startIndex..<words[words.count - 1].endIndex])
    }

    /// Whether it's the last of the name, but for what can follow one ("Jr.", "(aka Jo)"); or
    /// first, where names are written that way ("Lee, Sam", "张伟").
    private static func ends(_ name: String, with family: String) -> Bool {
        guard !family.isEmpty, let range = name.range(of: family, options: .backwards) else { return false }
        if !name.contains(where: \.isWhitespace) { return true }
        let after = name[range.upperBound...].trimmingCharacters(in: .whitespaces)
        if after.isEmpty || after.hasPrefix(",") || after.hasPrefix("(") { return true }
        return ["jr", "sr", "ii", "iii", "iv", "phd", "obe", "mbe", "cbe"].contains(after.lowercased().filter { $0 != "." })
    }
}
