import Foundation

/// How a list of people is sorted.
public enum PeopleSort: String, Sendable, CaseIterable {
    /// Those in the most notes first.
    case mentions
    case name
    case surname
}

/// Names in order, under the letters they start with (or their surnames do).
public struct LetteredNames: Equatable, Sendable {
    public private(set) var names: [String] = []
    /// The letters with someone under them, in order.
    public private(set) var letters: [String] = []
    /// Where in `names` each letter's first is.
    public private(set) var starts: [String: Int] = [:]

    init() {}

    /// `key` is what a name is under; those with the same are in order of their whole names.
    init(_ all: [String], by key: (String) -> String) {
        var keyed = all.map { name in
            let key = key(name)
            return (name: name, key: key, letter: PeopleIndex.letter(of: key))
        }
        let none = PeopleIndex.noLetter
        // By letter first, so each letter is one run; those starting with no letter are last.
        keyed.sort {
            if $0.letter != $1.letter { return $1.letter == none || ($0.letter != none && $0.letter < $1.letter) }
            let order = $0.key.localizedStandardCompare($1.key)
            return (order == .orderedSame ? $0.name.localizedStandardCompare($1.name) : order) == .orderedAscending
        }
        names = keyed.map(\.name)
        for (at, person) in keyed.enumerated() where letters.last != person.letter {
            letters.append(person.letter)
            starts[person.letter] = at
        }
    }

    public func names(under letter: String) -> ArraySlice<String> {
        guard let start = starts[letter] else { return [] }
        let next = letters.firstIndex(of: letter).map { $0 + 1 } ?? letters.count
        return names[start..<(next < letters.count ? starts[letters[next]] ?? names.count : names.count)]
    }

    /// The letter to go to for one that nobody's under: the next that somebody is, else the last.
    public func nearest(to letter: String) -> String? {
        if letters.contains(letter) { return letter }
        return letters.first { $0 != PeopleIndex.noLetter && $0 > letter } ?? letters.last
    }
}

/// Everyone the notes name, in order of their names or surnames, or of how many notes name
/// them. What's plainly not someone's name (an organisation, a website, a number: the
/// authors of what's been read are often these) comes after, apart: never left out, as what
/// is one can only be guessed.
public struct PeopleIndex: Equatable, Sendable {
    private var byName = LetteredNames()
    private var bySurname = LetteredNames()
    private var byMentions: [String] = []
    private var othersByName: [String] = []
    private var othersByMentions: [String] = []
    /// People's surnames, by their names.
    public private(set) var surnames: [String: String] = [:]

    public init() {}

    /// `known` are people whatever their names look like (each has a note that says so);
    /// `mentions` is how many notes name each, by their names in lower case. `surnames` are
    /// those read before, as reading them is most of the work.
    public init(names: some Sequence<String>, known: Set<String> = [], mentions: [String: Int] = [:], surnames read: [String: String] = [:]) {
        let known = Set(known.map { $0.lowercased() }), reader = SurnameReader()
        var people: [String] = [], others: [String] = []
        for name in names {
            if known.contains(name.lowercased()) || Self.looksLikeName(name) {
                people.append(name)
                surnames[name] = read[name] ?? reader.surname(of: name)
            } else {
                others.append(name)
            }
        }
        byName = LetteredNames(people) { $0 }
        let surnames = surnames
        bySurname = LetteredNames(people) { surnames[$0] ?? $0 }
        othersByName = others.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        // Those named as often stay in order of their names.
        func mostMentioned(_ names: [String]) -> [String] {
            names.enumerated().map { (name: $1, at: $0, count: mentions[$1.lowercased()] ?? 0) }
                .sorted { $0.count != $1.count ? $0.count > $1.count : $0.at < $1.at }.map(\.name)
        }
        (byMentions, othersByMentions) = (mostMentioned(byName.names), mostMentioned(othersByName))
    }

    /// Everyone `VaultPeople` found, in order.
    public init(_ everyone: VaultPeople, surnames: [String: String] = [:]) {
        self.init(names: everyone.people.map(\.name), known: Set(everyone.people.filter(\.isSomeone).map(\.name)),
                  mentions: Dictionary(everyone.people.map { ($0.id, $0.count) }, uniquingKeysWith: max), surnames: surnames)
    }

    /// Everyone, by name.
    public var people: [String] { byName.names }

    public func people(by sort: PeopleSort) -> [String] { sort == .mentions ? byMentions : lettered(by: sort).names }
    /// (Those that are no one's have no surnames.)
    public func others(by sort: PeopleSort) -> [String] { sort == .mentions ? othersByMentions : othersByName }
    /// People under their letters: by surname, or else by name.
    public func lettered(by sort: PeopleSort) -> LetteredNames { sort == .surname ? bySurname : byName }

    public static let noLetter = "#"
    public static let alphabet = (65...90).map { String(UnicodeScalar($0)) }

    /// The letter a name is under: "É" under E, and anything but A to Z under "#".
    public static func letter(of name: String) -> String {
        guard let first = name.first(where: { !$0.isWhitespace }) else { return noLetter }
        let plain = String(first).folding(options: [.diacriticInsensitive, .widthInsensitive, .caseInsensitive], locale: nil).uppercased().prefix(1)
        return plain.first.map { ("A"..."Z").contains($0) } == true ? String(plain) : noLetter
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
        // A title, put where the author goes.
        if words.count > 6 { return false }
        // Initials alone may be someone's; three or more capitals are an organisation's.
        if words.count == 1, words[0].count > 2, words[0] == words[0].uppercased(), words[0] != words[0].lowercased() { return false }
        return !words.contains { institutions.contains($0.lowercased()) }
    }
}
