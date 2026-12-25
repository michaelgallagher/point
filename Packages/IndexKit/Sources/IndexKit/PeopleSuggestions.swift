import Foundation

/// People a note's title names ("1:1 with Sam Lee"), to offer for its `people`. Only ever
/// offered: nothing is written until one's picked.
public enum PeopleSuggestions {
    /// The people named in a title, in its order, as `people` spells them.
    ///
    /// A full name counts wherever it is. A first name counts if only one person has it, and
    /// it's written as a name, with a capital ("may" isn't May).
    /// - Parameter people: everyone known, each with any other names they go by.
    public static func named(in title: String, people: [(name: String, others: [String])]) -> [String] {
        let words = Self.words(title)
        guard !words.isEmpty else { return [] }
        var byFirst: [String: [(words: [String], name: String)]] = [:], firstNames: [String: Set<String>] = [:]
        for person in people {
            for name in [person.name] + person.others {
                let parts = Self.words(name).map(\.key)
                guard let first = parts.first else { continue }
                firstNames[first, default: []].insert(person.name)
                if parts.count > 1 { byFirst[first, default: []].append((parts, person.name)) }
            }
        }
        var found: [String] = [], at = 0
        while at < words.count {
            // The longest name that starts here.
            let full = (byFirst[words[at].key] ?? []).filter { name in
                at + name.words.count <= words.count && zip(name.words, words[at...]).allSatisfy { $0 == $1.key }
            }.max { $0.words.count < $1.words.count }
            if let full {
                if !found.contains(full.name) { found.append(full.name) }
                at += full.words.count
                continue
            }
            if words[at].isCapital, words[at].key.count > 1, let having = firstNames[words[at].key], having.count == 1, let name = having.first,
               // Followed by another surname, it's someone else ("Sam Smith", with only Sam Lee known).
               !(at + 1 < words.count && words[at + 1].isCapital && words[at + 1].follows), !found.contains(name) {
                found.append(name)
            }
            at += 1
        }
        return found
    }

    /// Words, without case or accents; whether each has a capital, and whether only a space is
    /// between it and the one before.
    private static func words(_ text: String) -> [(key: String, isCapital: Bool, follows: Bool)] {
        var words: [(key: String, isCapital: Bool, follows: Bool)] = [], word = "", between = "-"
        func end() {
            guard !word.isEmpty else { return }
            // (Sam's is Sam.)
            for ending in ["’s", "'s"] where word.lowercased().hasSuffix(ending) { word.removeLast(2) }
            if !word.isEmpty {
                words.append((word.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).replacingOccurrences(of: "’", with: "'"),
                              word.first?.isUppercase == true, between == " "))
            }
            word = ""
            between = ""
        }
        for character in text {
            if character.isLetter || (!word.isEmpty && ("'’".contains(character) || character.isNumber)) { word.append(character) } else {
                end()
                between.append(character)
            }
        }
        end()
        return words
    }
}
