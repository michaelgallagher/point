import Foundation

/// Everyone the notes name, in order of their names, for a list with a letter beside each run
/// of them. What's plainly not someone's name (an organisation, a website, a number: the
/// authors of what's been read are often these) comes after, apart: never left out, as what
/// is one can only be guessed.
public struct PeopleIndex: Equatable, Sendable {
    public private(set) var people: [String] = []
    public private(set) var others: [String] = []
    /// The letters people's names start with, in order.
    public private(set) var letters: [String] = []

    public init() {}

    /// `known` are people whatever their names look like (each has a note that says so).
    public init(names: some Sequence<String>, known: Set<String> = []) {
        let known = Set(known.map { $0.lowercased() })
        var keyed: [(name: String, letter: String)] = []
        for name in names {
            if known.contains(name.lowercased()) || Self.looksLikeName(name) {
                keyed.append((name, Self.letter(of: name)))
            } else {
                others.append(name)
            }
        }
        // By letter first, so each letter is one run; those starting with no letter are last.
        keyed.sort {
            $0.letter != $1.letter ? $1.letter == Self.noLetter || ($0.letter != Self.noLetter && $0.letter < $1.letter)
                : $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
        people = keyed.map(\.name)
        for (_, letter) in keyed where letters.last != letter { letters.append(letter) }
        others.sort { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    public static let noLetter = "#"
    public static let alphabet = (65...90).map { String(UnicodeScalar($0)) }

    /// The letter a name is under: "É" under E, and anything but A to Z under "#".
    public static func letter(of name: String) -> String {
        guard let first = name.first(where: { !$0.isWhitespace }) else { return noLetter }
        let plain = String(first).folding(options: [.diacriticInsensitive, .widthInsensitive, .caseInsensitive], locale: nil).uppercased().prefix(1)
        return plain.first.map { ("A"..."Z").contains($0) } == true ? String(plain) : noLetter
    }

    /// The letter to go to for one that nobody's under: the next that somebody is, else the last.
    public func nearest(to letter: String) -> String? {
        if letters.contains(letter) { return letter }
        return letters.first { $0 != Self.noLetter && $0 > letter } ?? letters.last
    }

    /// Words that name an organisation, not a person.
    private static let institutions: Set<String> = [
        "agency", "association", "center", "centre", "college", "committee", "company", "council", "department", "design",
        "digital", "foundation", "government", "group", "inc", "institute", "labs", "limited", "llc", "ltd", "magazine",
        "ministry", "nhs", "office", "service", "services", "society", "studio", "studios", "systems", "team", "treasury",
        "trust", "university",
    ]

    /// Whether this could be what someone's called. Only what plainly isn't is turned away.
    static func looksLikeName(_ name: String) -> Bool {
        guard name.contains(where: \.isLetter), !name.contains(where: { $0.isNumber || "@/\\|".contains($0) }) else { return false }
        // A website: a dot with a word straight after it ("example.org", not "J.R. Lee").
        if name.range(of: #"\w\.\p{L}{2,}"#, options: .regularExpression) != nil { return false }
        let words = name.split { !$0.isLetter && $0 != "'" && $0 != "’" }.map(String.init)
        if words.count > 1, words[0].lowercased() == "the" { return false }
        // Initials alone may be someone's; three or more capitals are an organisation's.
        if words.count == 1, words[0].count > 2, words[0] == words[0].uppercased(), words[0] != words[0].lowercased() { return false }
        return !words.contains { institutions.contains($0.lowercased()) }
    }
}
