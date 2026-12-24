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

extension TopicSuggestion {
    var why: String {
        let alike = of == 1 ? "the note most like this one has it" : "\(notes) of the \(of) notes most like this one have it"
        return "Add “\(name)” to this note’s tags: \(alike)"
    }
}
