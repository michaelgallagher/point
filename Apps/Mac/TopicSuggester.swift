import Foundation
import IndexKit
import VaultKit

/// The tags suggested for a note, worked out in the background as it opens, and again as its
/// topics are edited. Not as it's typed in: the chips above the text would move it.
@MainActor final class TopicSuggester: ObservableObject {
    static let property = TopicTree.property

    @Published private(set) var suggestions: [TopicSuggestion] = []
    /// Whether the note had no topics when these were worked out. Only then are they offered
    /// unasked, and they stay as one is taken, for the other.
    @Published private(set) var isUntold = false
    private var turnedDown: Set<String> = []

    /// Those to offer beside the note's chips: the surest, for a note with no topics of its own.
    func offered(having: [String]) -> [TopicSuggestion] {
        let having = Set(having.map { $0.lowercased() })
        // One of its own choosing says it's been thought about.
        guard isUntold, having.isSubset(of: Set(suggestions.map(\.id))) else { return [] }
        return suggestions.filter { $0.score >= TopicSuggestion.sure }.prefix(2).filter { !having.contains($0.id) }
    }

    /// Those to list while the topics are edited.
    func listed(having: [String]) -> [TopicSuggestion] {
        let having = Set(having.map { $0.lowercased() })
        return Array(suggestions.filter { !having.contains($0.id) }.prefix(4))
    }

    func work(out session: EditorSession, store: VaultStore) async {
        guard session.isLoaded, let index = store.index, let text = session.readerText else { return }
        let note = session.note, frontmatter = session.frontmatter
        // A template's topics are for the notes made from it.
        let templates = store.settings.templatesFolder
        guard templates.isEmpty || !note.id.lowercased().hasPrefix(templates.lowercased() + "/") else { return suggestions = [] }
        let type = frontmatter?.properties.first { store.isNoteTypeProperty($0.key) }?.values.first?.trimmingCharacters(in: .whitespaces) ?? ""
        let having = Self.topics(in: frontmatter)
        turnedDown = Set(Self.kept(store)[note.id] ?? [])
        let typeProperty = store.kinds.property
        let start = Date()
        let found = await Task.detached(priority: .utility) { () -> [TopicSuggestion]? in
            guard (try? await index.usesTopics(type: type, typeProperty: typeProperty, property: Self.property)) == true else { return [] }
            let body = (text as NSString).substring(from: RecallHighlights.bodyStart(of: text))
            return try? await index.topicSuggestions(for: body, title: note.title, of: note.id, having: having, property: Self.property)
        }.value
        guard !Task.isCancelled, let found else { return }
        let new = found.filter { !turnedDown.contains($0.id) }
        if isUntold != having.isEmpty { isUntold = having.isEmpty }
        if suggestions != new { suggestions = new }
        Trace.mark("topics suggested in \(Int(Date().timeIntervalSince(start) * 1000)) ms: \(new.count), \(offered(having: having).count) offered")
    }

    /// Never suggests a topic for this note again.
    func turnDown(_ suggestion: TopicSuggestion, for id: Note.ID, store: VaultStore) {
        turnedDown.insert(suggestion.id)
        suggestions.removeAll { $0.id == suggestion.id }
        guard let key = Self.key(store) else { return }
        var kept = Self.kept(store)
        kept[id] = turnedDown.sorted()
        UserDefaults.standard.set(kept, forKey: key)
    }

    /// A note's topics by name.
    static func topics(in frontmatter: Frontmatter?) -> [String] {
        guard let property = frontmatter?.properties.first(where: { $0.key.lowercased() == property }) else { return [] }
        return PropertyValue.items(of: property, as: .list).compactMap(Recall.personName)
    }

    /// Adds a topic to a note's, in its place among its type's properties.
    static func add(_ suggestion: TopicSuggestion, to session: EditorSession, order: [String]) {
        let property = session.frontmatter?.properties.first { $0.key.lowercased() == Self.property }
        let values = property.map { PropertyValue.items(of: $0, as: .list) }?.filter { !$0.isEmpty } ?? []
        session.setProperty(property?.key ?? Self.property, to: values + [suggestion.value], isList: true, order: order)
    }

    private static func key(_ store: VaultStore) -> String? { store.root.map { "topicsTurnedDown." + VaultStore.vaultKey($0) } }
    private static func kept(_ store: VaultStore) -> [String: [String]] {
        key(store).flatMap { UserDefaults.standard.dictionary(forKey: $0) as? [String: [String]] } ?? [:]
    }
}

/// The people a note's title names, offered beside its facts while it has nobody in `people`.
/// Worked out in the background, as the tags are.
@MainActor final class PeopleSuggester: ObservableObject {
    static let property = "people"

    @Published private var names: [String] = []
    /// Whether the note had nobody when these were worked out: they stay as one's taken, for
    /// the others.
    private var isUntold = false

    func offered(having: [String]) -> [String] {
        let having = Set(having.map { $0.lowercased() })
        guard isUntold, having.isSubset(of: Set(names.map { $0.lowercased() })) else { return [] }
        return names.filter { !having.contains($0.lowercased()) }
    }

    func work(out session: EditorSession, store: VaultStore) async {
        guard session.isLoaded, let index = store.index else { return }
        let note = session.note, frontmatter = session.frontmatter, templates = store.settings.templatesFolder
        let isTemplate = !templates.isEmpty && note.id.lowercased().hasPrefix(templates.lowercased() + "/")
        isUntold = Self.people(in: frontmatter).isEmpty
        guard isUntold, !isTemplate else { return names = [] }
        // (At launch, a note can be open before it's known who anyone is.)
        while !store.knowsTags {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
        }
        let type = frontmatter?.properties.first { store.isNoteTypeProperty($0.key) }?.values.first?.trimmingCharacters(in: .whitespaces) ?? ""
        let typeProperty = store.kinds.property, people = store.vaultPeople.people.filter(\.isMet).map { (name: $0.name, others: Array($0.names.dropFirst())) }, turnedDown = Set(Self.kept(store)[note.id] ?? [])
        let found = await Task.detached(priority: .utility) { () -> [String] in
            // Only where people are said as a rule: in a meeting, not a source about someone.
            guard (try? await index.usesTopics(type: type, typeProperty: typeProperty, property: Self.property)) == true else { return [] }
            return PeopleSuggestions.named(in: note.title, people: people).filter { !turnedDown.contains($0.lowercased()) }
        }.value
        guard !Task.isCancelled else { return }
        // (Not the note's own person, nor half a room.)
        let new = Array(found.filter { $0.caseInsensitiveCompare(note.title) != .orderedSame }.prefix(4))
        if new != names { names = new }
    }

    /// Never suggests them for this note again.
    func turnDown(_ name: String, for id: Note.ID, store: VaultStore) {
        names.removeAll { $0 == name }
        guard let key = Self.key(store) else { return }
        var kept = Self.kept(store)
        kept[id] = Set(kept[id] ?? []).union([name.lowercased()]).sorted()
        UserDefaults.standard.set(kept, forKey: key)
    }

    static func people(in frontmatter: Frontmatter?) -> [String] {
        guard let property = frontmatter?.properties.first(where: { $0.key.lowercased() == property }) else { return [] }
        return PropertyValue.items(of: property, as: .list).map(TopicTree.name(in:)).filter { !$0.isEmpty }
    }

    static func add(_ name: String, to session: EditorSession, store: VaultStore, order: [String]) {
        let property = session.frontmatter?.properties.first { $0.key.lowercased() == Self.property }
        let values = property.map { PropertyValue.items(of: $0, as: .list) }?.filter { !$0.isEmpty } ?? []
        session.setProperty(property?.key ?? Self.property, to: values + ["[[\(store.linkText(forTitle: name))]]"], isList: true, order: order)
    }

    private static func key(_ store: VaultStore) -> String? { store.root.map { "peopleTurnedDown." + VaultStore.vaultKey($0) } }
    private static func kept(_ store: VaultStore) -> [String: [String]] {
        key(store).flatMap { UserDefaults.standard.dictionary(forKey: $0) as? [String: [String]] } ?? [:]
    }
}

extension TopicSuggestion {
    var why: String {
        let alike = of == 1 ? "the note most like this one has it" : "\(notes) of the \(of) notes most like this one have it"
        return "Add “\(name)” to this note’s tags: \(alike)"
    }
}
