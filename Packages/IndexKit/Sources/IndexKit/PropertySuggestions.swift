import Foundation
import VaultKit

/// What the iPhone suggests adding to a note's properties: a tag or two, for a note with none,
/// and the people its title names, for one with nobody in `people`. By the Mac's rules (its
/// `TopicSuggester` and `PeopleSuggester`). Only ever offered: nothing is written until one's
/// picked.
public struct PropertySuggestions: Equatable, Sendable {
    public struct Offer: Hashable, Sendable, Identifiable {
        /// What it would be added to: `tags` or `people`.
        public let property: String
        public let name: String
        /// A tag as the vault's notes write it. (A person's link is the app's to write.)
        public let value: String
        public var id: String { property + ": " + name.lowercased() }

        public init(property: String, name: String, value: String) {
            self.property = property
            self.name = name
            self.value = value
        }
    }

    public static let tags = TopicTree.property, people = "people"
    /// The most tags to offer, and people: not half a room.
    static let mostTags = 2, mostPeople = 4

    /// As worked out for the note when it had none: see `remaining`.
    public var offers: [Offer]

    public init(offers: [Offer] = []) { self.offers = offers }

    /// Those still to offer, going by what the note has now. They stay as one's taken, for the
    /// others; one of the note's own choosing says it's been thought about.
    public func remaining(in frontmatter: Frontmatter?) -> [Offer] {
        [Self.people, Self.tags].flatMap { property in
            let offered = offers.filter { $0.property == property }
            let having = Set(Self.names(property, in: frontmatter).map { $0.lowercased() })
            guard having.isSubset(of: Set(offered.map { $0.name.lowercased() })) else { return [Offer]() }
            return offered.filter { !having.contains($0.name.lowercased()) }
        }
    }

    /// Who or what a note's `tags` or `people` has, by name.
    public static func names(_ property: String, in frontmatter: Frontmatter?) -> [String] {
        items(property, in: frontmatter).compactMap(Recall.personName)
    }

    /// Its values as they're written, however the note has them: on one line too (`tags: a b`, or
    /// with commas), less any `#`. (A link to a note can have spaces in it.)
    private static func items(_ property: String, in frontmatter: Frontmatter?) -> [String] {
        guard let found = frontmatter?.properties.first(where: { $0.key.lowercased() == property }) else { return [] }
        let values = found.isList ? found.values : found.values.flatMap { value in
            value.split { $0 == "," || property == tags && $0 == " " && !value.contains("[[") }.map(String.init)
        }
        return values.map { $0.trimmingCharacters(in: .whitespaces) }
            .map { !found.isList && property == tags && $0.hasPrefix("#") ? String($0.dropFirst()) : $0 }
            .filter { !$0.isEmpty }
    }

    /// The edit that adds `value` to a property of a note's text, after what it has.
    public static func edit(adding value: String, to property: String, in text: String) -> (NSRange, String) {
        let frontmatter = text.hasPrefix("---") ? Frontmatter.parse(text) : nil
        let key = frontmatter?.properties.first { $0.key.lowercased() == property }?.key ?? property
        let values = items(property, in: frontmatter) + [value]
        return frontmatter?.edit(setting: key, to: values, isList: true) ?? Frontmatter.edit(adding: key, values: values, isList: true)
    }

    /// Works them out for a note, as it's written now.
    /// - Parameters:
    ///   - before: those offered already, which stay for a property that's had one added.
    ///   - known: the people to look for in the title, each with any other names they go by.
    public static func gather(for text: String, of note: Note, typeProperty: String, people known: [(name: String, others: [String])],
                              turnedDown: Set<String>, keeping before: PropertySuggestions, in index: SearchIndex) async throws -> PropertySuggestions {
        let frontmatter = text.hasPrefix("---") ? Frontmatter.parse(text) : nil
        let type = frontmatter?.properties.first { $0.key.caseInsensitiveCompare(typeProperty) == .orderedSame }?
            .values.first?.trimmingCharacters(in: .whitespaces) ?? ""
        var offers: [Offer] = []
        if !names(people, in: frontmatter).isEmpty {
            offers += before.offers.filter { $0.property == people }
        } else if try await index.usesTopics(type: type, typeProperty: typeProperty, property: people) {
            // (Not the note's own person.)
            offers += PeopleSuggestions.named(in: note.title, people: known)
                .filter { $0.caseInsensitiveCompare(note.title) != .orderedSame }.prefix(mostPeople)
                .map { Offer(property: people, name: $0, value: $0) }
        }
        if !names(tags, in: frontmatter).isEmpty {
            offers += before.offers.filter { $0.property == tags }
        } else if try await index.usesTopics(type: type, typeProperty: typeProperty, property: tags) {
            let body = (text as NSString).substring(from: RecallHighlights.bodyStart(of: text))
            offers += try await index.topicSuggestions(for: body, title: note.title, of: note.id, property: tags)
                .filter { $0.score >= TopicSuggestion.sure }.prefix(mostTags)
                .map { Offer(property: tags, name: $0.name, value: $0.value) }
        }
        return PropertySuggestions(offers: offers.filter { !turnedDown.contains($0.id) })
    }
}
